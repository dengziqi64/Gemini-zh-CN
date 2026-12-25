# Google Antigravity 简体中文持久化汉化包 (`Gemini-zh-CN`)

> [!NOTE]
> **归档声明（2026-12-25）**：Google Antigravity 官方自 **`v2.43.0` / `v2.43.1`** 起已原生内置多语言支持（在 **Settings → Appearance → Language** 中直接选择 **Chinese (Simplified)** 即可）。本仓库功成身退，仅作历史版本与技术纪念归档，不再继续维护；若你已升级至 `v2.43.1+`，直接使用官方内置中文即可（曾安装本汉化包的用户可直接运行卸载还原脚本切回官方原版）。

零依赖、双层 ASAR 持久化汉化方案：重启 / F5 刷新不失效、亮暗主题原生兼容、下拉菜单不假死，支持 **Antigravity AI 自动脱钩安装**与 **Windows 一键双击**。

---

## 快速安装（任选一种）

### 方式一：让 Antigravity（反重力 AI）自己全自动安装（最省事）

打开英文版 Antigravity，直接把下面这段话发给它，最多点一次允许执行命令，3 秒后客户端会自动重启成持久化中文版：

```text
请使用 https://github.com/dengziqi64/Gemini-zh-CN 为本机 Antigravity 客户端安装持久化简体中文汉化（禁止做临时 DevTools/内存热注入）：
1. Windows 直接在 PowerShell 运行：
   $env:AGY_DETACHED='1'; irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/get.ps1 | iex
   （若 raw.githubusercontent.com 不可达，可下载仓库 ZIP 解压后运行：powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action install -Detached）
2. macOS / Linux 克隆或下载仓库后运行：
   python3 install.py install --detached
3. 以上命令采用脱钩延迟模式：前台校验完毕后会派生独立后台进程并在 3 秒后自动关闭客户端、写入汉化并重新启动。请勿手动强杀 Antigravity，也不要修改我的全局规则文件；命令返回成功后直接告知我“3 秒后将自动重启完成汉化；以后客户端更新若变回英文，只需说一声‘更新了，用 Gemini-zh-CN 恢复汉化’即可恢复”。
```

---

### 方式二：Windows 一键双击安装（小白离线推荐）

1. 点击本仓库右上角绿色 **`Code`** 按钮 → **`Download ZIP`**，下载并**完整解压**到本地文件夹（不要直接在压缩包窗口里双击）；
2. 双击运行 **`一键安装汉化.bat`**（若 Antigravity 安装在 `C:\Program Files\` 下，请右键选择「以管理员身份运行」）；
3. 若提示 Antigravity 正在运行，按回车自动彻底关闭（含系统托盘残留进程）并写入汉化，脚本会自动重新拉起客户端。

> 卸载还原：双击 **`一键卸载还原.bat`** 即可 1 秒恢复纯净官方原版。  
> 更新恢复：日后客户端官方更新若变回英文，只需对 Antigravity 说一声 **「更新了，用 Gemini-zh-CN 恢复汉化」**（或再双击一次 **`一键安装汉化.bat`**）即可自动适配新版并恢复。

---

### 方式三：Windows PowerShell 一行在线安装（免手动下载）

按 `Win + X` 打开 **终端 / PowerShell**，直接粘贴运行（纯 ASCII 无 BOM 入口，兼容 Windows PowerShell 5.1 与 PowerShell 7+）：

```powershell
irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/get.ps1 | iex
```

> 内置并发极速下载与 **jsDelivr CDN 自动回退**；若网络完全受限，可改用上方「方式二」下载 ZIP 解压后双击运行。

常用参数（本地目录可直接传 `install.ps1` 参数）：

```powershell
# 查看当前汉化状态
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action status

# 卸载并还原官方原版
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action uninstall

# 非默认安装目录
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action install -ResourcesDir "你的安装路径\resources"
```

---

### 方式四：macOS / Linux（纯 Python 3.9+ 标准库，零依赖）

```bash
git clone https://github.com/dengziqi64/Gemini-zh-CN.git
cd Gemini-zh-CN

# 安装（或客户端更新后一键恢复）
python3 install.py install

# 若由 Antigravity 内置 AI 执行，使用脱钩延迟重启模式
python3 install.py install --detached

# 查看状态
python3 install.py status

# 卸载并还原官方原版
python3 install.py uninstall
```

> **macOS 提示**：
> 1. 兼容 macOS 系统自带 Python 3.9+，无需额外安装依赖；
> 2. 安装后请彻底退出 Antigravity（按 `Cmd + Q`）再重新打开（使用 `--detached` 会自动退出并重开）；
> 3. 修改 `/Applications/Antigravity.app/Contents/Resources/app.asar` 后，在部分开启严格 Gatekeeper / Apple Silicon 签名校验的 macOS 环境上，若提示应用已损坏或无法打开，可运行 `codesign --force --deep --sign - /Applications/Antigravity.app` 重签，或执行 `python3 install.py uninstall` 还原原版。

---

## 核心特性

- **零环境依赖（Windows 开箱即用）**：基于 Windows 原生 PowerShell 5.1 与自研 ASAR 打包器，**无需安装 Node.js、Python 或任何第三方包**，解压双击即可完成。
- **真正持久化，重启 / F5 刷新不失效**：采用「官方原包 `_app.asar` + 极薄引导层 `app.asar`」双层引导机制，通过主进程 `app.on('web-contents-created')` 全生命周期挂载，不改动原包体积与 `app.asar.unpacked`，安全可靠。
- **支持 Antigravity AI 自助脱钩安装（`-Detached` / `--detached`）**：前台完成目录、权限、词库与语法校验后，派生独立脱钩进程延迟 3 秒再关闭客户端、写入汉化并自动重启，不卡回车、不因提前杀进程而中断。
- **亮色 / 暗色主题原生兼容**：纯翻译注入，不强行覆盖主题样式或标题栏按钮颜色。
- **2,631 条精确词条 + 123 条反向映射 + 284 条动态规则**：覆盖菜单栏（含 `&` 快捷键匹配）、常规/模型设置、额度与思考强度提示、MCP/插件面板、远程智能体与环境变量、语音录制、SSH 主机、Swarm 蜂群协作等（已适配至 Antigravity v2.43+）。
- **防误伤 & 防卡死**：严格隔离代码块、终端、编辑器、聊天正文、命令行与路径；内置受控组件反向映射（`Map.prototype` 桥接），杜绝下拉菜单假死；`MutationObserver` 采用 `Set` 去重 + `requestAnimationFrame` 批处理、精简初始扫描并支持受保护的 `characterData` 原地文本刷新，热合并同步刷新动态正则规则，无输入卡顿。
- **权限预检、自动备份与防误覆盖保护**：写前校验目录权限（不会白关软件），自动备份官方原包为 `app.asar.official.bak`，检测第三方/自定义引导层（`.custom_bootstrap.json`）自动中止防误覆，失败自动回滚，支持一键彻底还原。

---

## 常见问题（FAQ）

<details>
<summary><b>1. 为什么以前自己让 AI 汉化，重启一次就消失了，或者 AI 装一半就闪退断线？</b></summary>

最常见有四个原因：
1. **只做了临时内存注入**：AI 仅通过调试端口往当前页面注入脚本，没有持久化写入 `resources/app.asar`，关掉重开自然没了；
2. **AI 在软件内部强杀主进程**：Windows 上必须先关闭 Antigravity 才能替换 `app.asar`，AI 直接杀进程会导致自己断线甚至没来得及写入；
3. **官方自动更新覆盖**：Antigravity 后台自动更新后会用新版官方 `app.asar` 覆盖旧包；
4. **托盘假退出导致文件占用**：只点右上角 `X` 时客户端缩在系统托盘未退出，替换 `app.asar` 被占用或旧进程被直接唤醒。

本仓库的 `install.ps1` / `install.py` 采用**双层 ASAR 引导 + 脱钩延迟后台执行（`-Detached` / `--detached`） + 彻底退出残留进程 + 回读校验**，可根治上述问题。
</details>

<details>
<summary><b>2. Antigravity 官方自动更新后变回英文怎么办？</b></summary>

重新双击一次 **`一键安装汉化.bat`**，或直接对 Antigravity 说一声 **「更新了，用 Gemini-zh-CN 恢复汉化」**（也可再跑一次 PowerShell / `python3 install.py install`），即可在几秒内自动适配新版并恢复汉化，同时把官方备份同步更新到最新官方版本。
</details>

<details>
<summary><b>3. 会不会把客户端改崩？怎么还原？</b></summary>

- 不会修改官方原包内部逻辑，也不会动 `app.asar.unpacked`；
- 写入前自动校验目录写权限、词库与 JS 语法，自动备份 `app.asar.official.bak` 并做回读校验，任一环节异常会自动回滚；
- 若客户端已安装自定义引导层（`.custom_bootstrap.json`），会自动中止防止误覆；
- 随时运行 **`一键卸载还原.bat`** 或 `python3 install.py uninstall` 即可 100% 恢复官方原样。
</details>

---

## 目录结构

```text
Gemini-zh-CN/
├── AGENTS.md              # AI 智能体极速执行指南（免翻源码，一步脱钩安装）
├── get.ps1                # Windows 纯 ASCII 无 BOM 远程并发入口（含 jsDelivr CDN 回退）
├── 一键安装汉化.bat       # Windows 零依赖双击安装 / 更新恢复
├── 一键卸载还原.bat       # Windows 一键还原官方原版
├── install.ps1            # Windows PowerShell 5.1 核心安装器（纯原生，支持 -Detached）
├── install.py             # macOS / Linux / Windows 跨平台 Python 3.9+ 安装器（支持 --detached）
├── bootstrap_index.js     # 双层 ASAR 主进程引导脚本（全生命周期挂载 + 菜单汉化）
├── i18n_runner.js         # 渲染层高性能 DOM 实时汉化引擎（亮暗主题通用）
├── full_i18n_data.json    # 全量简体中文词库（2,631 条精确词条、123 条反向映射与 284 条动态规则）
└── README.md
```
