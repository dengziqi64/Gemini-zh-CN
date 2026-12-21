# AI Agent Fast-Path Instructions (`Gemini-zh-CN`)

When asked to localize / install Chinese translation for Google Antigravity using this repository:

1. **Do NOT read all source files first** and **do NOT perform temporary DevTools / memory hot-injection** (temporary injection breaks on restart).
2. **Run the detached persistent installer directly** (1 command):
   - **Windows (online, no clone needed)**:
     ```powershell
     $env:AGY_DETACHED='1'; irm https://raw.githubusercontent.com/dengziqi64/Gemini-zh-CN/main/get.ps1 | iex
     ```
   - **Windows (already inside local repo folder)**:
     ```powershell
     powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Action install -Detached
     ```
   - **macOS / Linux (inside local repo folder)**:
     ```bash
     python3 install.py install --detached
     ```
3. **Do NOT manually kill Antigravity processes.** Once the command exits `0` with `已派发独立后台任务`, immediately stop and tell the user that Antigravity will automatically restart in 3 seconds with persistent Chinese localization applied.
4. For rollback/uninstall, use `-Action uninstall -Detached` (Windows) or `python3 install.py uninstall --detached` (macOS/Linux).
