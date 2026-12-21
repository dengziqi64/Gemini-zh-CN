# Google Antigravity 简体中文持久化汉化包 (`Gemini-zh-CN`)

专为 Google Antigravity 桌面客户端打造的**零依赖、双层 ASAR 持久化汉化方案**，解决常见“汉化后重启消失”“刷新变回英文”“暗色样式破坏浅色主题”“下拉菜单点不动”等痛点。

## 核心特性

- **零环境依赖（Windows 开箱即用）**：基于 Windows 原生 PowerShell 5.1 与自研 ASAR 打包器，**无需安装 Node.js、Python 或任何第三方包**，解压双击即可完成。
- **真正持久化，重启 / F5 刷新不失效**：采用「官方原包 `_app.asar` + 极薄引导层 `app.asar`」双层引导机制，通过主进程 `app.on('web-contents-created')` 全生命周期挂载，不改动原包体积与 `app.asar.unpacked`，安全可靠。
- **亮色 / 暗色主题原生兼容**：纯翻译注入，不强行覆盖主题样式或标题栏按钮颜色。
- **2,036+ 精确词条 + 动态规则**：覆盖菜单栏、常规/模型设置、额度与思考强度提示、MCP/插件面板、远程智能体与环境变量、语音录制、SSH 主机等（已适配至 Antigravity v2.42+）。
- **防误伤 & 防卡死**：严格隔离代码块、终端、编辑器、聊天正文、命令行与路径；内置受控组件反向映射（`Map.prototype` 桥接），杜绝下拉菜单假死；`MutationObserver` 采用 `requestAnimationFrame` 批处理，无输入卡顿。
- **自动备份 & 失败自动回滚**：安装前自动备份官方原包为 `app.asar.official.bak`，支持一键彻底还原官方原版。

---

## 快速安装（任选一种）

### 方式一：Windows 一键双击安装（小白最推荐）

1. 点击本仓库右上角绿色 **`Code`** 按钮 → **`Download ZIP`**，下载并解压到本地文件夹；
2. 双击运行 **`一键安装汉化.bat`**；
3. 若提示 Antigravity 正在运行，按回车自动彻底关闭（含系统托盘残留进程）并写入汉化，脚本会自动重新拉起客户端。

> 卸载还原：双击 **`一键卸载还原.bat`** 即可 1 秒恢复纯净官方原版。

---

### 方式二：Windows PowerShell 一行在线安装（免手动下载）

按 `Win + X` 打开 **终端 / PowerShell**，直接粘贴运行：

```powershell
irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/install.ps1 | iex
```

如需查看当前汉化状态或卸载还原（在仓库目录下执行）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action status
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action uninstall
```

> 若 Antigravity 安装在非默认目录，可追加参数：`-ResourcesDir "你的安装路径\resources"`。

---

### 方式三：macOS / Linux（纯 Python 3 标准库，零依赖）

```bash
git clone https://github.com/dengziqi64/Gemini-zh-CN.git
cd Gemini-zh-CN

# 安装（或客户端更新后一键恢复）
python3 install.py install

# 查看状态
python3 install.py status

# 卸载并还原官方原版
python3 install.py uninstall
```

> 安装后请**彻底退出** Antigravity（macOS 按 `Cmd + Q`，Windows 确保托盘已退出）再重新打开。

---

### 方式四：让 AI 帮你自动安装 / 排障（提示词）

如果你希望让 Antigravity 或其他 AI 帮你拉取并安装，直接复制下面这段即可（防止 AI 只做临时内存注入导致重启失效）：

```text
请帮我下载并使用 https://github.com/dengziqi64/Gemini-zh-CN 仓库对本机 Antigravity 客户端进行持久化汉化：
1. 不要做临时 DevTools/内存热注入（那样重启就会消失）；
2. Windows 直接运行仓库内的 `install.ps1 -Action install`，macOS/Linux 运行 `python3 install.py install`；
3. 若脚本提示客户端正在运行，请协助我彻底关闭所有 Antigravity 后台与托盘进程后再执行并重新启动；
4. 最后运行 `status` 确认已进入“双层 ASAR 引导”持久化状态。
```

---

## 常见问题（FAQ）

<details>
<summary><b>1. 为什么以前自己让 AI 汉化，重启一次就消失了？</b></summary>

最常见有三个原因：
1. **只做了临时内存注入**：AI 仅通过调试端口往当前页面注入了脚本，没有持久化写入 `resources/app.asar`，关掉重开自然没了；
2. **官方自动更新覆盖**：Antigravity 后台自动更新后会用新版官方 `app.asar` 覆盖旧包；
3. **托盘假退出导致文件占用**：只点右上角 `X` 时客户端缩在系统托盘未退出，替换 `app.asar` 被占用或旧进程直接被唤醒。

本仓库的 `install.ps1` / `install.py` 采用**双层 ASAR 引导 + 彻底退出残留进程 + 回读校验**，可根治上述问题。
</details>

<details>
<summary><b>2. Antigravity 官方自动更新后变回英文怎么办？</b></summary>

重新双击一次 **`一键安装汉化.bat`**（或再跑一次 PowerShell / `python3 install.py install`）即可在 1 秒内自动适配新版并恢复汉化，同时自动把官方备份同步更新到最新官方版本。
</details>

<details>
<summary><b>3. 会不会把客户端改崩？怎么还原？</b></summary>

- 不会修改官方原包内部逻辑，也不会动 `app.asar.unpacked`；
- 写入前自动备份 `app.asar.official.bak` 并做回读校验，任一环节异常会自动回滚；
- 随时运行 **`一键卸载还原.bat`** 或 `python3 install.py uninstall` 即可 100% 恢复官方原样。
</details>

---

## 目录结构

```text
Gemini-zh-CN/
├── 一键安装汉化.bat       # Windows 零依赖双击安装 / 更新恢复
├── 一键卸载还原.bat       # Windows 一键还原官方原版
├── install.ps1            # Windows PowerShell 5.1 核心安装器（纯原生，零依赖）
├── install.py             # macOS / Linux / Windows 跨平台 Python 3 安装器（零依赖）
├── bootstrap_index.js     # 双层 ASAR 主进程引导脚本（全生命周期挂载 + 菜单汉化）
├── i18n_runner.js         # 渲染层高性能 DOM 实时汉化引擎（亮暗主题通用）
├── full_i18n_data.json    # 全量简体中文词库（2,036+ 精确词条与规则）
└── README.md
```
