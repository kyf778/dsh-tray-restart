' dsh-tray-autopatch-tick silent wrapper.
'
' Why this exists: the tick was scheduled as `cmd.exe /c autopatch.cmd`
' directly. A scheduled task whose action is cmd.exe allocates a console
' window every time it fires, and with LogonType=Interactive that window
' appears on the user's desktop - a black box every 15 minutes that ran for
' a few hundred milliseconds and exited with code 3 (DSH is running, nothing
' to do). Setting Settings.Hidden does not help: the flag hides the TASK, not
' the console the child process creates. SW_HIDE alone is also not enough -
' Windows can still flash a console for a moment before the hide takes effect.
'
' So this file decides BEFORE spawning anything:
'
'   * watcher not running -> start it (this is what makes the hourly task a
'                            real recovery path, not just a repair check; see
'                            2026-11-23 below)
'   * DSH running         -> quit 3 immediately. Nothing to repair (app.asar is
'                           locked while the app holds it open), and no child
'                           process is created at all, so not even a hidden
'                           console exists to flash.
'   * patch already good  -> quit 0, again without spawning anything
'   * otherwise           -> run autopatch.cmd hidden (this is the only path
'                           that needs a child, i.e. the moment right after a
'                           DSH upgrade while the app is closed)
'
' Net effect on a normal day: this task is a process query, two filesystem
' stats, and exits.
'
' 2026-11-23: the machine rebooted at 20:11 with a lock file left over from
' 20:09. At logon the fresh watcher saw a heartbeat under the 300 s stale
' threshold, decided the previous watcher was still alive, and quit - so the
' watcher stayed dead for 2.5 hours and nothing else was going to start it.
' The pid check in dsh-tray-watch.vbs fixes the wrong decision; starting the
' watcher here fixes the "nothing else will start it" half, which is why this
' task is no longer only a repair check.

Option Explicit

Dim sh, fso, here, cmdPath, repo, asarPath, rc, watchPath

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here    = fso.GetParentFolderName(WScript.ScriptFullName)
cmdPath = fso.BuildPath(here, "dsh-tray-autopatch.cmd")
repo    = fso.GetParentFolderName(here)

watchPath = fso.BuildPath(here, "dsh-tray-watch.vbs")

asarPath = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & _
           "\Programs\DeepSeek Harness\resources\app.asar"

If Not fso.FileExists(cmdPath) Then WScript.Quit 2
If Not fso.FileExists(asarPath) Then WScript.Quit 2

' --- 0. is the watcher alive? if not, start it ---------------------------
' Checked first and unconditionally: a dead watcher means no auto-heal at all,
' and DSH running does not make that any less true. Starting it is invisible
' (wscript, hidden) so it costs the user nothing.
If fso.FileExists(watchPath) Then
  If Not WatcherRunning() Then
    On Error Resume Next
    sh.Run "wscript.exe //nologo """ & watchPath & """", 0, False
    Err.Clear
    On Error GoTo 0
  End If
End If

' --- 1. a running app cannot be patched: exit before creating any child ----
If IsDshRunning() Then WScript.Quit 3

' --- 2. already patched: nothing to do -----------------------------------
If PatchApplied() Then WScript.Quit 0

' --- 3. actually needs a repair -----------------------------------------
' Window mode 0 + bWaitOnReturn = True: hidden, and this script waits so the
' scheduled task's LastTaskResult still reflects autopatch's own exit code.
On Error Resume Next
rc = sh.Run("cmd /c """"" & cmdPath & """ > nul 2>&1""", 0, True)
If Err.Number <> 0 Then
  Err.Clear
  WScript.Quit 1
End If
On Error GoTo 0

WScript.Quit rc

' --- helpers -------------------------------------------------------------

' Is a wscript running this watcher? Same WMI query dsh-tray-watch.vbs uses
' for its pid check, and for the same reason: querying the process table
' spawns nothing, whereas tasklist needs a cmd child of its own.
Function WatcherRunning()
  Dim svc, items, p
  WatcherRunning = False
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\cimv2")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  Set items = svc.ExecQuery("SELECT CommandLine FROM Win32_Process WHERE Name='wscript.exe'")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  For Each p In items
    If InStr(1, p.CommandLine, "dsh-tray-watch.vbs", 1) > 0 Then
      WatcherRunning = True
      Exit For
    End If
  Next
  Err.Clear
  On Error GoTo 0
End Function

' Run a command to completion and return its merged output.
' Run(..., True) + a temp file, because Exec().StdOut.ReadAll() can come back
' empty under the wscript GUI host and silently turn every probe into False.
Function RunCapture(cmdLine, tag)
  Dim outPath, ts, text, rc2
  RunCapture = ""
  outPath = fso.BuildPath(sh.ExpandEnvironmentStrings("%TEMP%"), "dsh-tray-tick-" & tag & ".txt")
  On Error Resume Next
  rc2 = sh.Run(cmdLine & " > """ & outPath & """ 2>&1", 0, True)
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  If fso.FileExists(outPath) Then
    Set ts = fso.OpenTextFile(outPath, 1)
    If Err.Number = 0 Then
      text = ts.ReadAll()
      ts.Close
      RunCapture = text
    End If
  End If
  On Error GoTo 0
  RunCapture = RunCapture & vbCrLf & "[exit=" & rc2 & "]"
End Function

Function IsDshRunning()
  ' WMI, not `tasklist`: querying the process table through
  ' WbemScripting spawns nothing at all, so this check cannot produce a
  ' console even for an instant. `tasklist` needs a cmd child, which is one
  ' visible-window risk too many for something that fires every 15 minutes.
  Dim svc, items
  IsDshRunning = False
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\cimv2")
  If Err.Number <> 0 Then
    Err.Clear
    ' WMI unavailable: report "running" so the caller stays out of the way
    ' rather than patching a live install out from under the app.
    IsDshRunning = True
    Exit Function
  End If
  Set items = svc.ExecQuery("SELECT ProcessId FROM Win32_Process WHERE Name='DeepSeek Harness.exe'")
  If Err.Number = 0 Then
    If items.Count > 0 Then IsDshRunning = True
  Else
    Err.Clear
    IsDshRunning = True
  End If
  On Error GoTo 0
End Function

' Ask the patch tool itself, through the probe batch so this file never has to
' quote "C:\Program Files\nodejs\node.exe" itself.
Function PatchApplied()
  Dim out, prog
  PatchApplied = False
  prog = fso.BuildPath(here, "dsh-tray-probe.cmd")
  If Not fso.FileExists(prog) Then Exit Function
  out = RunCapture("cmd /c """"" & prog & """ diag""", "diag")
  If InStr(out, ": applied") > 0 Then PatchApplied = True
End Function