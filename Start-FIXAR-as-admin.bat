@echo off
setlocal
rem Starts FIXAR as administrator (fixes that need admin). Windows will ask for admin rights.
rem FIXAR asks before every fix and runs nothing without a yes.
rem A ' in the folder name would end the quoted PowerShell text below, so it is doubled.
set "FIXAR_DIR=%~dp0"
set "FIXAR_DIR=%FIXAR_DIR:'=''%"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%FIXAR_DIR%fixar\FIXAR.ps1\" -Lang en'"
