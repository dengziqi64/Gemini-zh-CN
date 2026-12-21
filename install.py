#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Gemini-zh-CN 跨平台持久化汉化安装器（Windows / macOS / Linux，零第三方依赖）

用法：
  python3 install.py install     # 安装或客户端更新后一键恢复汉化
  python3 install.py status      # 查看当前汉化状态
  python3 install.py uninstall   # 一键还原纯净官方原版
  python3 install.py install --dir "/path/to/Antigravity/resources"
"""

import argparse
import datetime
import json
import os
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

BOOTSTRAP_MARKER = ".zh_cn_bootstrap.json"
BACKUP_NAME = "app.asar.official.bak"
ORIG_ASAR_NAME = "_app.asar"
DEFAULT_REPO_RAW = "https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main"
REQUIRED_ASSETS = ("full_i18n_data.json", "i18n_runner.js", "bootstrap_index.js")


def read_asar_meta(asar_path: Path):
    with asar_path.open("rb") as f:
        prefix = f.read(16)
        if len(prefix) < 16:
            raise RuntimeError(f"ASAR 文件头损坏：{asar_path}")
        _u0, header_size, _inner, json_size = struct.unpack("<IIII", prefix)
        if json_size == 0 or json_size > 50 * 1024 * 1024:
            raise RuntimeError(f"ASAR JSON 头异常（size={json_size}）：{asar_path}")
        header = json.loads(f.read(json_size).decode("utf-8"))
        payload_base = 8 + header_size
    return header, payload_base


def read_asar_top_file(asar_path: Path, filename: str):
    header, payload_base = read_asar_meta(asar_path)
    files = header.get("files", {})
    if filename not in files:
        return None
    node = files[filename]
    offset = int(node["offset"])
    size = int(node["size"])
    with asar_path.open("rb") as f:
        f.seek(payload_base + offset)
        return f.read(size).decode("utf-8")


def write_bootstrap_asar(out_path: Path, file_bytes_map: dict):
    keys = sorted(file_bytes_map.keys())
    header = {"files": {}}
    payload_parts = []
    offset = 0
    for k in keys:
        data = file_bytes_map[k]
        header["files"][k] = {"size": len(data), "offset": str(offset)}
        payload_parts.append(data)
        offset += len(data)

    payload = b"".join(payload_parts)
    header_json = json.dumps(header, separators=(",", ":")).encode("utf-8")
    json_len = len(header_json)
    pad_len = (4 - ((4 + json_len) % 4)) % 4
    inner_size = 4 + json_len + pad_len
    header_size = 4 + inner_size

    tmp_path = out_path.with_suffix(".asar.tmp")
    with tmp_path.open("wb") as f:
        f.write(struct.pack("<IIII", 4, header_size, inner_size, json_len))
        f.write(header_json)
        if pad_len:
            f.write(b"\x00" * pad_len)
        f.write(payload)

    verify_hdr, _ = read_asar_meta(tmp_path)
    for k in keys:
        if k not in verify_hdr.get("files", {}):
            tmp_path.unlink(missing_ok=True)
            raise RuntimeError(f"ASAR 回读校验失败：缺少条目 {k}")

    os.replace(tmp_path, out_path)


def find_resources_dir(hint: str | None) -> Path:
    if hint:
        p = Path(hint).expanduser().resolve()
        if (p / "app.asar").is_file():
            return p
        for sub in (p / "resources", p / "Contents" / "Resources"):
            if (sub / "app.asar").is_file():
                return sub
        raise RuntimeError(f"指定目录未找到 app.asar：{hint}")

    sys_name = platform.system()
    candidates: list[Path] = []
    if sys_name == "Windows":
        local = Path(os.environ.get("LOCALAPPDATA", ""))
        pf = Path(os.environ.get("ProgramFiles", ""))
        candidates.extend([
            local / "Programs" / "antigravity" / "resources",
            local / "Programs" / "Antigravity" / "resources",
            pf / "Antigravity" / "resources",
            local / "antigravity" / "resources",
        ])
    elif sys_name == "Darwin":
        candidates.extend([
            Path("/Applications/Antigravity.app/Contents/Resources"),
            Path.home() / "Applications" / "Antigravity.app" / "Contents" / "Resources",
        ])
    else:
        candidates.extend([
            Path("/opt/Antigravity/resources"),
            Path("/usr/lib/antigravity/resources"),
            Path("/usr/share/antigravity/resources"),
        ])

    for cand in candidates:
        if cand and (cand / "app.asar").is_file():
            return cand

    raise RuntimeError("未能自动找到 Antigravity 安装目录，请使用 --dir 参数手动指定 resources 目录。")


def resolve_assets(repo_base: str):
    script_dir = Path(__file__).resolve().parent
    if all((script_dir / name).is_file() for name in REQUIRED_ASSETS):
        return script_dir, False

    tmp_dir = Path(tempfile.mkdtemp(prefix="gemini-zh-cn-"))
    print("[INFO] 本地未找到完整词库文件，正在从 GitHub 下载...")
    try:
        for name in REQUIRED_ASSETS:
            url = f"{repo_base.rstrip('/')}/{name}"
            urllib.request.urlretrieve(url, tmp_dir / name)
    except Exception as exc:
        shutil.rmtree(tmp_dir, ignore_errors=True)
        raise RuntimeError(f"下载汉化资源失败：{exc}") from exc
    return tmp_dir, True


def check_js_syntax(files: list[Path]):
    node = shutil.which("node")
    if not node:
        return
    try:
        probe = subprocess.run([node, "--version"], capture_output=True, text=True, timeout=5)
        if probe.returncode != 0 or not probe.stdout.strip().startswith("v"):
            return
    except Exception:
        return
    for f in files:
        res = subprocess.run([node, "--check", str(f)], capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"JS 语法校验失败（{f.name}）：{res.stderr}")
    print("[ OK ] 已通过 Node.js 静态语法门禁校验（node --check）")


def cmd_status(res_dir: Path):
    app_asar = res_dir / "app.asar"
    orig_asar = res_dir / ORIG_ASAR_NAME
    bak_asar = res_dir / BACKUP_NAME
    hdr, _ = read_asar_meta(app_asar)
    pkg = json.loads(read_asar_top_file(app_asar, "package.json") or "{}")
    ver = pkg.get("version", "未知")
    is_boot = BOOTSTRAP_MARKER in hdr.get("files", {})

    print(f"[INFO] 客户端目录：{res_dir}")
    if is_boot:
        print(f"[ OK ] 汉化状态：已持久化安装（双层 ASAR 引导，适配版本 v{ver}）")
        print(f"[INFO] 官方原包 (_app.asar)：{'正常' if orig_asar.is_file() else '缺失'}")
        print(f"[INFO] 官方备份 ({BACKUP_NAME})：{'正常' if bak_asar.is_file() else '缺失'}")
        print(f"[INFO] 词库 (i18n_data.json)：{'正常' if (res_dir / 'i18n_data.json').is_file() else '缺失'}")
        print(f"[INFO] 引擎 (i18n_runner.js)：{'正常' if (res_dir / 'i18n_runner.js').is_file() else '缺失'}")
    else:
        print(f"[WARN] 汉化状态：当前为纯净官方原版（v{ver}）—— 未安装或已被自动更新覆盖。")


def cmd_install(res_dir: Path, repo_base: str):
    assets_dir, is_temp = resolve_assets(repo_base)
    try:
        src_data = assets_dir / "full_i18n_data.json"
        src_runner = assets_dir / "i18n_runner.js"
        src_boot = assets_dir / "bootstrap_index.js"

        data_obj = json.loads(src_data.read_text(encoding="utf-8"))
        exact_count = len(data_obj.get("exact", {}))
        if exact_count < 100:
            raise RuntimeError(f"词库文件异常：exact 词条数过少（{exact_count}）")
        check_js_syntax([src_runner, src_boot])

        app_asar = res_dir / "app.asar"
        orig_asar = res_dir / ORIG_ASAR_NAME
        bak_asar = res_dir / BACKUP_NAME
        dst_data = res_dir / "i18n_data.json"
        dst_runner = res_dir / "i18n_runner.js"

        cur_hdr, _ = read_asar_meta(app_asar)
        is_boot = BOOTSTRAP_MARKER in cur_hdr.get("files", {})

        if not is_boot:
            print("[INFO] 检测到官方原版 app.asar，正在备份原件并建立双层引导...")
            shutil.copy2(app_asar, bak_asar)
            shutil.copy2(app_asar, orig_asar)
            print(f"[ OK ] 已备份官方原包：{BACKUP_NAME}")
        else:
            print("[INFO] 检测到已安装双层引导，正在刷新词库与引导层...")
            if not orig_asar.is_file():
                if bak_asar.is_file():
                    shutil.copy2(bak_asar, orig_asar)
                else:
                    raise RuntimeError("未找到 _app.asar 且无官方备份，请重装官方客户端后再运行。")

        orig_pkg = json.loads(read_asar_top_file(orig_asar, "package.json") or "{}")
        app_ver = orig_pkg.get("version", "0.0.0")
        prod_name = orig_pkg.get("productName", "Antigravity")
        pkg_name = orig_pkg.get("name", "antigravity")

        shutil.copy2(src_data, dst_data)
        shutil.copy2(src_runner, dst_runner)

        manifest = json.dumps(
            {
                "name": pkg_name,
                "productName": prod_name,
                "version": app_ver,
                "private": True,
                "main": "index.js",
            },
            indent=2,
        ).encode("utf-8")

        marker = json.dumps(
            {
                "schemaVersion": 1,
                "project": "Gemini-zh-CN",
                "antigravityVersion": app_ver,
                "installedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            },
            indent=2,
        ).encode("utf-8")

        try:
            write_bootstrap_asar(
                app_asar,
                {
                    "package.json": manifest,
                    BOOTSTRAP_MARKER: marker,
                    "index.js": src_boot.read_bytes(),
                },
            )
        except Exception:
            if bak_asar.is_file():
                shutil.copy2(bak_asar, app_asar)
                print("[WARN] 写入失败，已自动回滚到官方原版 app.asar。")
            raise

        print(f"[ OK ] Antigravity 持久化汉化安装成功！适配版本：v{app_ver} ｜ 精确词条：{exact_count} 条")
        print("[INFO] 请彻底退出 Antigravity（含后台托盘 / Command+Q）后重新打开即可生效。")
    finally:
        if is_temp:
            shutil.rmtree(assets_dir, ignore_errors=True)


def cmd_uninstall(res_dir: Path):
    app_asar = res_dir / "app.asar"
    orig_asar = res_dir / ORIG_ASAR_NAME
    bak_asar = res_dir / BACKUP_NAME
    hdr, _ = read_asar_meta(app_asar)
    is_boot = BOOTSTRAP_MARKER in hdr.get("files", {})

    if is_boot:
        src = orig_asar if orig_asar.is_file() else (bak_asar if bak_asar.is_file() else None)
        if src is None:
            raise RuntimeError("未找到官方原包或备份，无法自动还原。")
        src_hdr, _ = read_asar_meta(src)
        if BOOTSTRAP_MARKER in src_hdr.get("files", {}):
            raise RuntimeError("备份异常，中止还原。")
        shutil.copy2(src, app_asar)
        print("[ OK ] 已还原官方原版 app.asar")
    else:
        print("[INFO] 当前已是官方原版，正在清理残留文件...")

    for f in (orig_asar, bak_asar, res_dir / "i18n_data.json", res_dir / "i18n_runner.js"):
        if f.is_file():
            f.unlink()
            print(f"[INFO] 已移除：{f.name}")

    print("[ OK ] 卸载还原完成！请彻底重启 Antigravity。")


def main():
    parser = argparse.ArgumentParser(description="Antigravity 持久化汉化工具 (Gemini-zh-CN)")
    parser.add_argument("action", nargs="?", default="install", choices=["install", "uninstall", "status"])
    parser.add_argument("--dir", dest="resources_dir", default=None, help="手动指定 Antigravity 安装目录或 resources 目录")
    parser.add_argument("--repo-base", default=DEFAULT_REPO_RAW, help="远程资源基础 URL")
    args = parser.parse_args()

    try:
        res_dir = find_resources_dir(args.resources_dir)
        if args.action == "status":
            cmd_status(res_dir)
        elif args.action == "install":
            cmd_install(res_dir, args.repo_base)
        elif args.action == "uninstall":
            cmd_uninstall(res_dir)
    except Exception as exc:
        print(f"[FAIL] {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
