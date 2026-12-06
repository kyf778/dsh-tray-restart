@echo off
rem ---------------------------------------------------------------------------
rem  nightwatch-cancel.cmd  --  stop the babysitter, keep the PC running.
rem  Also aborts a shutdown that is already counting down.
rem ---------------------------------------------------------------------------
setlocal
cd /d "%~dp0"

echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0nightwatch.ps1" -Cancel

echo.
echo   Aborting any shutdown already in progress...
shutdown /a
if errorlevel 1 (
  echo   No shutdown countdown was running.
)

echo.
ping -n 5 127.0.0.1 >nul
