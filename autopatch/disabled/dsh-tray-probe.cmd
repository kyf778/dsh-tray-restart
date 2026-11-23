@echo off
rem dsh-tray-restart probe helper.
rem
rem Exists so the watcher never has to build a command line around
rem "C:\Program Files\nodejs\node.exe" - that path has a space in it, and the
rem old WScript.Shell.Exec expression for it was one quoting bug away from
rem returning nothing at all (which is exactly how the watcher spent weeks
rem reporting "not patched" and never repairing anything).
rem
rem   dsh-tray-probe.cmd diag     -> node index.js diag
rem   dsh-tray-probe.cmd running  -> tasklist line for DeepSeek Harness, if any
setlocal
set "HERE=%~dp0"
set "REPO=%HERE%.."
set "NODE=C:\Program Files\nodejs\node.exe"
if not exist "%NODE%" set "NODE=node"

if /i "%~1"=="running" goto :running
if /i "%~1"=="diag" goto :diag
echo usage: %~nx0 ^<diag^|running^>
exit /b 64

:diag
"%NODE%" "%REPO%\index.js" diag
exit /b %ERRORLEVEL%

:running
"%SystemRoot%\System32\tasklist.exe" /FI "IMAGENAME eq DeepSeek Harness.exe" /NH
exit /b 0