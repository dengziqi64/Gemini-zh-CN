@echo off
chcp 65001 >nul
title Antigravity 持久化汉化一键安装工具 (Gemini-zh-CN)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Action install
echo.
pause
