@echo off
setlocal
rem Startar DUBAR som administrator (fler kontroller). Windows fragar efter adminrattigheter.
rem En ' i mappnamnet skulle avsluta PowerShell-texten nedan, darfor dubbleras den.
set "DUBAR_DIR=%~dp0"
set "DUBAR_DIR=%DUBAR_DIR:'=''%"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%DUBAR_DIR%windows\Dubar.ps1\" -Lang sv'"
