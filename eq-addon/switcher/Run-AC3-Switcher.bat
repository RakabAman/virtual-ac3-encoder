@echo off
rem Starts the tray app (script form) with no console window.
rem Add -Quiet to start in the tray only: Run-AC3-Switcher.bat -Quiet
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0AC3-Switcher.ps1" %*
