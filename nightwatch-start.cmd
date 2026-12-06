@echo off
rem ---------------------------------------------------------------------------
rem  nightwatch-start.cmd   --  double-click to start the one-night babysitter.
rem
rem  It waits until every DeepSeek Harness session stops working, then shuts the
rem  PC down. Nothing is registered, nothing survives the shutdown.
rem
rem  Abort before it fires :  nightwatch-cancel.cmd   (or: shutdown /a)
rem  See what it is doing  :  nightwatch-status.cmd
rem ---------------------------------------------------------------------------
setlocal
cd /d "%~dp0"

echo.
echo   Starting the DSH night watch...
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0nightwatch.ps1" -Detach

echo.
echo   Started. It will shut the PC down once every session has stopped working.
echo     cancel : nightwatch-cancel.cmd
echo     status : nightwatch-status.cmd
echo.
ping -n 6 127.0.0.1 >nul
