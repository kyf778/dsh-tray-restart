@echo off
rem ---------------------------------------------------------------------------
rem  nightwatch-status.cmd  --  see what the babysitter is doing right now.
rem ---------------------------------------------------------------------------
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0nightwatch.ps1" -Status
echo.
pause
