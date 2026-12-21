@echo off
chcp 65001 >nul
title Antigravity 汉化一键卸载还原工具 (Gemini-zh-CN)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Action uninstall
echo.
pause
