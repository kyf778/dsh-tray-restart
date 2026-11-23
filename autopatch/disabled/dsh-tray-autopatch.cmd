@echo off
rem dsh-tray-restart auto-heal - the REPAIR step.
rem
rem A DeepSeek Harness update replaces resources\app.asar wholesale, which
rem silently drops the tray patch. This script decides whether a repair is
rem needed and performs it. It is called by dsh-tray-watch.vbs (polling while
rem the session is live) and by dsh-tray-autopatch.vbs (once, at logon).
rem
rem Exit codes are the contract the watcher relies on:
rem   0  patched, or already patched      - nothing more to do
rem   2  repository missing              - misconfigured install
rem   3  DSH is running                  - try again later (app.asar is locked)
rem   4  partial patch                   - needs a human, do not retry
rem
rem It never touches a running app: app.asar cannot be renamed while the app
rem holds it open, and killing DSH under the user is not this script's job.
rem
rem Log: dsh-tray-autopatch.log next to this script.
rem All helpers are called by absolute path - a PATH containing Git's usr\bin
rem would otherwise shadow find.exe with GNU find.
setlocal
set "HERE=%~dp0"
set "REPO=%HERE%.."
set "LOG=%HERE%dsh-tray-autopatch.log"
set "TMPD=%TEMP%\dsh-tray-diag.txt"
set "SYS=%SystemRoot%\System32"
rem install.ps1 shells out to a bare "node"; make sure it resolves.
set "PATH=C:\Program Files\nodejs;%PATH%"
set "NODE=C:\Program Files\nodejs\node.exe"
if not exist "%NODE%" set "NODE=node"

if not exist "%REPO%\index.js" (
  echo [%DATE% %TIME%] repo missing at %REPO% - nothing done>>"%LOG%"
  exit /b 2
)

rem 1. a live app cannot be patched - report and let the caller retry later.
"%SYS%\tasklist.exe" /FI "IMAGENAME eq DeepSeek Harness.exe" /NH 2>nul | "%SYS%\findstr.exe" /C:"DeepSeek Harness.exe" >nul
if not errorlevel 1 (
  echo [%DATE% %TIME%] app is running - deferred>>"%LOG%"
  exit /b 3
)

rem 2. what state is the patch in?
"%NODE%" "%REPO%\index.js" diag >"%TMPD%" 2>&1
"%SYS%\findstr.exe" /R /C:"^state *: *applied" "%TMPD%" >nul
if not errorlevel 1 exit /b 0

"%SYS%\findstr.exe" /R /C:"^state *: *partial" "%TMPD%" >nul
if not errorlevel 1 (
  echo [%DATE% %TIME%] state=partial - left alone, needs manual attention>>"%LOG%"
  exit /b 4
)

echo ----- %DATE% %TIME% re-applying the tray patch ----->>"%LOG%"
type "%TMPD%" >>"%LOG%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO%\install.ps1" -Force -NoLaunch >>"%LOG%" 2>&1
echo [%DATE% %TIME%] install.ps1 exit=%ERRORLEVEL%>>"%LOG%"
"%NODE%" "%REPO%\index.js" diag >>"%LOG%" 2>&1
exit /b 0
