#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Gemini-zh-CN 跨平台持久化汉化安装器（Windows / macOS / Linux，兼容 Python 3.9+，零第三方依赖）

用法：
  python3 install.py install              # 安装或客户端更新后一键恢复汉化
  python3 install.py install --detached   # 脱钩延迟后台安装（供 Antigravity 内置 AI 自动执行并重启）
  python3 install.py status               # 查看当前汉化状态
  python3 install.py uninstall            # 一键还原纯净官方原版
  python3 install.py install --dir "/path/to/Antigravity/resources"
"""

from __future__ import annotations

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
import time
import urllib.request
from pathlib import Path

BOOTSTRAP_MARKER = ".zh_cn_bootstrap.json"
CUSTOM_BOOTSTRAP_MARKER = ".custom_bootstrap.json"
BACKUP_NAME = "app.asar.official.bak"
ORIG_ASAR_NAME = "_app.asar"
DEFAULT_REPO_RAW = "https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main"
FALLBACK_CDN_RAW = "https://cdn.jsdelivr.net/gh/dengziqi64/Gemini-zh-CN@main"
REQUIRED_ASSETS = ("full_i18n_data.json", "i18n_runner.js", "bootstrap_index.js")

_ACTIVE_LOG_FILE: Path | None = None


def log_msg(level: str, msg: str):
    line = f"[{level}] {msg}"
    if _ACTIVE_LOG_FILE is not None:
        try:
            ts = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
            with _ACTIVE_LOG_FILE.open("a", encoding="utf-8") as lf:
                lf.write(f"[{ts}] {line}\n")
        except Exception:
            pass
    stream = sys.stderr if level == "FAIL" else sys.stdout
    print(line, file=stream, flush=True)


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

    for attempt in range(1, 7):
        try:
            os.replace(tmp_path, out_path)
            return
        except OSError:
            if attempt >= 6:
                raise
            time.sleep(0.3)


def check_dir_writable(res_dir: Path):
    probe = res_dir / f".zh_cn_write_test_{os.getpid()}.tmp"
    try:
        probe.write_text("ok", encoding="utf-8")
        probe.unlink(missing_ok=True)
    except Exception as exc:
        raise RuntimeError(
            f"当前没有目录写入权限：{res_dir}\n"
            f"若安装在系统目录（如 Program Files / /Applications / /opt），请以管理员/sudo 权限运行。\n"
            f"详情：{exc}"
        ) from exc


def assert_safe_bootstrap_target(res_dir: Path) -> bool:
    app_asar = res_dir / "app.asar"
    orig_asar = res_dir / ORIG_ASAR_NAME
    cur_hdr, _ = read_asar_meta(app_asar)
    files = cur_hdr.get("files", {})
    if BOOTSTRAP_MARKER in files:
        return True
    if CUSTOM_BOOTSTRAP_MARKER in files:
        raise RuntimeError(
            f"检测到第三方/自定义引导层（{CUSTOM_BOOTSTRAP_MARKER}，例如动态壁纸定制版）。"
            f"为防止覆盖您的原包与定制配置，已自动中止。"
        )
    if orig_asar.is_file() and app_asar.stat().st_size < 524288:
        raise RuntimeError(
            f"检测到已存在 {ORIG_ASAR_NAME} 且当前 app.asar 体积异常偏小（{app_asar.stat().st_size} 字节），"
            f"疑似第三方引导层。为保护官方原包备份，已自动中止。"
        )
    return False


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
    mirrors = [repo_base.rstrip("/")]
    if mirrors[0] != FALLBACK_CDN_RAW:
        mirrors.append(FALLBACK_CDN_RAW)

    log_msg("INFO", "本地未找到完整词库文件，正在下载汉化资源...")
    last_exc: Exception | None = None
    for base in mirrors:
        try:
            for name in REQUIRED_ASSETS:
                url = f"{base}/{name}"
                req = urllib.request.Request(url, headers={"User-Agent": "Gemini-zh-CN-Installer/1.0"})
                with urllib.request.urlopen(req, timeout=12) as resp:
                    (tmp_dir / name).write_bytes(resp.read())
            log_msg(" OK ", f"汉化资源下载完成（源：{base}）")
            return tmp_dir, True
        except Exception as exc:
            last_exc = exc
            log_msg("WARN", f"下载源失败（{base}）：{exc}")

    shutil.rmtree(tmp_dir, ignore_errors=True)
    raise RuntimeError(f"所有下载源均失败：{last_exc}") from last_exc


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
    log_msg(" OK ", "已通过 Node.js 静态语法门禁校验（node --check）")


def _get_target_antigravity_pids_win(res_dir: Path) -> list[int]:
    app_root = str(res_dir.parent.resolve()).rstrip("\\/").lower()
    ps_cmd = (
        "Get-Process -Name Antigravity -ErrorAction SilentlyContinue | ForEach-Object { "
        "try { if ($_.Path) { Write-Output ($_.Id.ToString() + '|' + $_.Path) } } catch {} }"
    )
    try:
        r = subprocess.run(
            ["powershell.exe", "-NoProfile", "-Command", ps_cmd],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=8,
        )
    except Exception:
        return []
    pids: list[int] = []
    for line in (r.stdout or "").splitlines():
        if "|" not in line:
            continue
        pid_s, exe_p = line.split("|", 1)
        try:
            exe_parent = str(Path(exe_p.strip()).parent.resolve()).rstrip("\\/").lower()
            if exe_parent == app_root:
                pids.append(int(pid_s.strip()))
        except Exception:
            continue
    return pids


def stop_antigravity(res_dir: Path, force: bool) -> bool:
    sys_name = platform.system()
    if sys_name == "Windows":
        pids = _get_target_antigravity_pids_win(res_dir)
        if not pids:
            return False
        if not force:
            raise RuntimeError(
                f"检测到目标目录下的 Antigravity.exe 正在运行（共 {len(pids)} 个进程，会占用 app.asar）。"
                "请彻底退出客户端（含托盘图标）后重试，或追加 --force / --detached 参数自动关闭并重启。"
            )
        log_msg("INFO", f"正在结束目标目录下的 Antigravity 进程（共 {len(pids)} 个）...")
        for pid in pids:
            subprocess.run(["taskkill", "/PID", str(pid), "/F"], capture_output=True)
        for _ in range(20):
            if not _get_target_antigravity_pids_win(res_dir):
                break
            time.sleep(0.25)
        time.sleep(0.4)
        log_msg(" OK ", "已彻底结束 Antigravity 残留进程")
        return True

    if sys_name == "Darwin":
        app_bundle = res_dir.parent.parent
        match_str = str(app_bundle / "Contents" / "MacOS") if app_bundle.name.endswith(".app") else "Antigravity.app/Contents/MacOS"
        check = subprocess.run(["pgrep", "-f", match_str], capture_output=True)
        if check.returncode != 0:
            return False
        if not force:
            log_msg("WARN", "检测到 Antigravity 正在运行，写入完成后请按 Cmd+Q 彻底退出并重新打开。")
            return True
        log_msg("INFO", "正在关闭正在运行的 Antigravity...")
        subprocess.run(["osascript", "-e", 'tell application "Antigravity" to quit'], capture_output=True)
        time.sleep(1.0)
        if subprocess.run(["pgrep", "-f", match_str], capture_output=True).returncode == 0:
            subprocess.run(["pkill", "-f", match_str], capture_output=True)
            time.sleep(0.8)
        log_msg(" OK ", "已关闭 Antigravity 进程")
        return True

    # Linux
    check = subprocess.run(["pgrep", "-f", str(res_dir.parent)], capture_output=True)
    if check.returncode != 0:
        return False
    if force:
        subprocess.run(["pkill", "-f", str(res_dir.parent)], capture_output=True)
        time.sleep(0.8)
    else:
        log_msg("WARN", "检测到 Antigravity 正在运行，写入完成后请彻底退出并重新启动。")
    return True


def start_antigravity(res_dir: Path):
    sys_name = platform.system()
    if sys_name == "Windows":
        exe = res_dir.parent / "Antigravity.exe"
        if exe.is_file():
            log_msg("INFO", "正在重新启动 Antigravity...")
            subprocess.Popen([str(exe)], cwd=str(res_dir.parent), close_fds=True)
            log_msg(" OK ", "已拉起 Antigravity，汉化将持久生效！")
        else:
            log_msg("WARN", f"未找到 {exe}，请手动启动 Antigravity。")
    elif sys_name == "Darwin":
        app_bundle = res_dir.parent.parent
        target = str(app_bundle) if app_bundle.name.endswith(".app") else "Antigravity"
        log_msg("INFO", f"正在重新启动 {target}...")
        subprocess.Popen(["open", "-a", target], start_new_session=True, close_fds=True)
        log_msg(" OK ", "已拉起 Antigravity，汉化将持久生效！")
    else:
        for cand in (res_dir.parent / "antigravity", res_dir.parent / "Antigravity"):
            if cand.is_file() and os.access(cand, os.X_OK):
                log_msg("INFO", f"正在重新启动 {cand}...")
                subprocess.Popen([str(cand)], cwd=str(res_dir.parent), start_new_session=True, close_fds=True)
                log_msg(" OK ", "已拉起 Antigravity，汉化将持久生效！")
                return
        log_msg("INFO", "请手动重新启动 Antigravity 客户端。")


def spawn_detached_action(
    action: str,
    res_dir: Path,
    assets_dir: Path | None,
    delay: int,
    no_restart: bool,
    log_file: str | None,
):
    stage_dir = Path(tempfile.mkdtemp(prefix="gemini-zh-cn-stage-"))
    shutil.copy2(Path(__file__).resolve(), stage_dir / "install.py")
    if action == "install" and assets_dir is not None:
        for name in REQUIRED_ASSETS:
            shutil.copy2(assets_dir / name, stage_dir / name)

    log_path = Path(log_file) if log_file else (Path(tempfile.gettempdir()) / "gemini-zh-cn-install.log")
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text("", encoding="utf-8")

    cmd = [
        sys.executable,
        str(stage_dir / "install.py"),
        action,
        "--dir",
        str(res_dir),
        "--force",
        "--detached-worker",
        "--delay",
        str(max(1, delay)),
        "--log-file",
        str(log_path),
        "--cleanup-dir",
        str(stage_dir),
    ]
    if no_restart:
        cmd.append("--no-restart")

    popen_kwargs: dict = {
        "stdin": subprocess.DEVNULL,
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
        "close_fds": True,
    }
    if platform.system() == "Windows":
        popen_kwargs["creationflags"] = (
            getattr(subprocess, "DETACHED_PROCESS", 0x00000008)
            | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x00000200)
        )
    else:
        popen_kwargs["start_new_session"] = True

    proc = subprocess.Popen(cmd, **popen_kwargs)
    log_msg(" OK ", "=======================================================")
    log_msg(" OK ", f"已派发独立后台任务（PID={proc.pid}），将在 {max(1, delay)} 秒后自动执行：")
    log_msg(" OK ", "  关闭 Antigravity -> 写入持久化汉化并校验 -> 自动重启")
    log_msg("INFO", f"执行日志：{log_path}")
    log_msg("INFO", "提示：日后客户端官方更新若变回英文，对反重力说一声「更新了，用 Gemini-zh-CN 恢复汉化」即可恢复。")
    log_msg(" OK ", "=======================================================")


def cmd_status(res_dir: Path):
    app_asar = res_dir / "app.asar"
    orig_asar = res_dir / ORIG_ASAR_NAME
    bak_asar = res_dir / BACKUP_NAME
    hdr, _ = read_asar_meta(app_asar)
    pkg = json.loads(read_asar_top_file(app_asar, "package.json") or "{}")
    ver = pkg.get("version", "未知")
    files = hdr.get("files", {})
    is_boot = BOOTSTRAP_MARKER in files
    is_custom = CUSTOM_BOOTSTRAP_MARKER in files

    log_msg("INFO", f"客户端目录：{res_dir}")
    if is_boot:
        log_msg(" OK ", f"汉化状态：已持久化安装（双层 ASAR 引导，适配版本 v{ver}）")
        log_msg("INFO", f"官方原包 (_app.asar)：{'正常' if orig_asar.is_file() else '缺失'}")
        log_msg("INFO", f"官方备份 ({BACKUP_NAME})：{'正常' if bak_asar.is_file() else '缺失'}")
        log_msg("INFO", f"词库 (i18n_data.json)：{'正常' if (res_dir / 'i18n_data.json').is_file() else '缺失'}")
        log_msg("INFO", f"引擎 (i18n_runner.js)：{'正常' if (res_dir / 'i18n_runner.js').is_file() else '缺失'}")
    elif is_custom:
        log_msg("WARN", f"汉化状态：检测到第三方/自定义引导层（{CUSTOM_BOOTSTRAP_MARKER}，v{ver}），本工具不会覆盖该引导层。")
    else:
        log_msg("WARN", f"汉化状态：当前为纯净官方原版（v{ver}）—— 未安装或已被自动更新覆盖。")


def cmd_install(res_dir: Path, args: argparse.Namespace):
    check_dir_writable(res_dir)
    is_boot = assert_safe_bootstrap_target(res_dir)

    assets_dir, is_temp = resolve_assets(args.repo_base)
    try:
        src_data = assets_dir / "full_i18n_data.json"
        src_runner = assets_dir / "i18n_runner.js"
        src_boot = assets_dir / "bootstrap_index.js"

        data_obj = json.loads(src_data.read_text(encoding="utf-8"))
        exact_count = len(data_obj.get("exact", {}))
        if exact_count < 100:
            raise RuntimeError(f"词库文件异常：exact 词条数过少（{exact_count}）")
        check_js_syntax([src_runner, src_boot])

        if args.detached and not args.detached_worker:
            spawn_detached_action("install", res_dir, assets_dir, args.delay, args.no_restart, args.log_file)
            return

        stop_antigravity(res_dir, force=(args.force or args.detached_worker))

        app_asar = res_dir / "app.asar"
        orig_asar = res_dir / ORIG_ASAR_NAME
        bak_asar = res_dir / BACKUP_NAME
        dst_data = res_dir / "i18n_data.json"
        dst_runner = res_dir / "i18n_runner.js"

        is_boot = assert_safe_bootstrap_target(res_dir)

        if not is_boot:
            log_msg("INFO", "检测到官方原版 app.asar，正在备份原件并建立双层引导...")
            shutil.copy2(app_asar, bak_asar)
            shutil.copy2(app_asar, orig_asar)
            log_msg(" OK ", f"已备份官方原包：{BACKUP_NAME}")
        else:
            log_msg("INFO", "检测到已安装双层引导，正在刷新词库与引导层...")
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
                log_msg("WARN", "写入失败，已自动回滚到官方原版 app.asar。")
            raise

        post_pkg = json.loads(read_asar_top_file(app_asar, "package.json") or "{}")
        if post_pkg.get("version") != app_ver:
            raise RuntimeError("最终回读校验失败：版本号不匹配")

        log_msg(" OK ", f"Antigravity 持久化汉化安装成功！适配版本：v{app_ver} ｜ 精确词条：{exact_count} 条")
        log_msg("INFO", "提示：日后客户端官方更新若变回英文，对反重力说一声「更新了，用 Gemini-zh-CN 恢复汉化」（或重新运行本工具）即可自动恢复。")
        if (args.force or args.detached_worker) and not args.no_restart:
            start_antigravity(res_dir)
        else:
            log_msg("INFO", "请彻底退出 Antigravity（含后台托盘 / Command+Q）后重新打开即可生效。")
    finally:
        if is_temp:
            shutil.rmtree(assets_dir, ignore_errors=True)


def cmd_uninstall(res_dir: Path, args: argparse.Namespace):
    check_dir_writable(res_dir)
    app_asar = res_dir / "app.asar"
    orig_asar = res_dir / ORIG_ASAR_NAME
    bak_asar = res_dir / BACKUP_NAME
    hdr, _ = read_asar_meta(app_asar)
    files = hdr.get("files", {})
    if CUSTOM_BOOTSTRAP_MARKER in files:
        raise RuntimeError(f"检测到第三方/自定义引导层（{CUSTOM_BOOTSTRAP_MARKER}），本卸载器不会改动该引导层。")

    if args.detached and not args.detached_worker:
        spawn_detached_action("uninstall", res_dir, None, args.delay, args.no_restart, args.log_file)
        return

    stop_antigravity(res_dir, force=(args.force or args.detached_worker))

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
        log_msg(" OK ", "已还原官方原版 app.asar")
    else:
        log_msg("INFO", "当前已是官方原版，正在清理残留文件...")

    for f in (orig_asar, bak_asar, res_dir / "i18n_data.json", res_dir / "i18n_runner.js"):
        if f.is_file():
            f.unlink()
            log_msg("INFO", f"已移除：{f.name}")

    log_msg(" OK ", "卸载还原完成！")
    if (args.force or args.detached_worker) and not args.no_restart:
        start_antigravity(res_dir)
    else:
        log_msg("INFO", "请彻底重启 Antigravity。")


def main():
    global _ACTIVE_LOG_FILE
    parser = argparse.ArgumentParser(description="Antigravity 持久化汉化工具 (Gemini-zh-CN)")
    parser.add_argument("action", nargs="?", default="install", choices=["install", "uninstall", "status"])
    parser.add_argument("--dir", dest="resources_dir", default=None, help="手动指定 Antigravity 安装目录或 resources 目录")
    parser.add_argument("--repo-base", default=DEFAULT_REPO_RAW, help="远程资源基础 URL")
    parser.add_argument("--force", action="store_true", help="自动关闭运行中的 Antigravity 并安装后重启")
    parser.add_argument("--detached", action="store_true", help="脱钩延迟后台执行（专为 Antigravity 内置 AI 自动安装设计）")
    parser.add_argument("--delay", type=int, default=3, help="脱钩模式延迟执行秒数（默认 3 秒）")
    parser.add_argument("--no-restart", action="store_true", help="完成后不自动重启 Antigravity")
    parser.add_argument("--log-file", default=None, help="脱钩模式日志文件路径")
    parser.add_argument("--detached-worker", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--cleanup-dir", default=None, help=argparse.SUPPRESS)
    args = parser.parse_args()

    if args.detached_worker and args.log_file:
        _ACTIVE_LOG_FILE = Path(args.log_file)

    try:
        if args.detached_worker:
            delay = max(1, args.delay)
            log_msg("INFO", f"脱钩后台任务已启动，等待 {delay} 秒后执行 {args.action}...")
            time.sleep(delay)

        res_dir = find_resources_dir(args.resources_dir)
        if args.action == "status":
            cmd_status(res_dir)
        elif args.action == "install":
            cmd_install(res_dir, args)
        elif args.action == "uninstall":
            cmd_uninstall(res_dir, args)
    except Exception as exc:
        log_msg("FAIL", str(exc))
        sys.exit(1)
    finally:
        if args.detached_worker and args.cleanup_dir:
            try:
                tmp_root = Path(tempfile.gettempdir()).resolve()
                clean_p = Path(args.cleanup_dir).resolve()
                if str(clean_p).startswith(str(tmp_root)) and clean_p.name.startswith("gemini-zh-cn-"):
                    shutil.rmtree(clean_p, ignore_errors=True)
            except Exception:
                pass


if __name__ == "__main__":
    main()
