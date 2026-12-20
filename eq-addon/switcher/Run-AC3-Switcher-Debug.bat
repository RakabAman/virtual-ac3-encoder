@echo off
rem Same as Run-AC3-Switcher.bat but keeps this console open so errors are visible.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0AC3-Switcher.ps1" %*
echo.
echo The switcher has exited.
pause
