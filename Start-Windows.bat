@echo off
chcp 65001 >nul
title DUBAR
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\Dubar.ps1" -Lang en
echo.
pause
