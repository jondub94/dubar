@echo off
setlocal
rem Startar FIXAR som administrator (fixar som kraver admin). Windows fragar efter adminrattigheter.
rem FIXAR fragar innan varje fix och kor ingenting utan ett ja.
rem En ' i mappnamnet skulle avsluta PowerShell-texten nedan, darfor dubbleras den.
set "FIXAR_DIR=%~dp0"
set "FIXAR_DIR=%FIXAR_DIR:'=''%"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%FIXAR_DIR%fixar\FIXAR.ps1\" -Lang sv'"
