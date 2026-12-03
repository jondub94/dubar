@echo off
setlocal
rem Starts DUBAR as administrator (more checks). Windows will ask for admin rights.
rem A ' in the folder name would end the quoted PowerShell text below, so it is doubled.
set "DUBAR_DIR=%~dp0"
set "DUBAR_DIR=%DUBAR_DIR:'=''%"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%DUBAR_DIR%windows\Dubar.ps1\" -Lang en'"
