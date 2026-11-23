' dsh-tray-restart auto-heal watcher.
'
' Why this exists: a DeepSeek Harness update replaces resources\app.asar
' wholesale and silently drops the tray "Restart" patch. The Startup-folder
' launcher only runs at LOGON, so an update that arrives while the machine
' stays logged in is never repaired until the user logs in again - which in
' practice can be days. rc.2 -> rc.3 sat broken for 26 hours on 2026-11-14/15
' for exactly this reason.
'
' This watcher closes that gap. Every WATCH_INTERVAL seconds it compares
' app.asar's size+mtime against the fingerprint recorded after the last
' successful patch. Only when they differ (the file was replaced) does it hand
' off to autopatch.cmd, and only while DSH is closed - app.asar cannot be
' replaced while the app holds it open, and killing DSH under the user is not
' this script's job.
'
' Cost when nothing changed: two filesystem stats per interval.
'
' Started at logon by dsh-tray-autopatch.vbs. Safe to stop at any time.
'
' 2026-11-19: the two probes below used WScript.Shell.Exec + StdOut.ReadAll().
' Under the wscript GUI host that pair can return an empty string without an
' error, so PatchApplied() was permanently False and watch-state.txt was never
' written - the watcher spun every 90 s and did nothing, forever. Both probes
' now run the child through a temp file with Run(..., True) and read the file,
' which behaves the same in both hosts.

Option Explicit

Const WATCH_INTERVAL = 90       ' seconds between checks
Const STARTUP_GRACE  = 45       ' let the logon burst settle first

Dim sh, fso, here, repo, cmd, statePath, asarPath, tmpDir, nodeExe

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here      = fso.GetParentFolderName(WScript.ScriptFullName)
repo      = fso.GetParentFolderName(here)          ' repository root
cmd       = fso.BuildPath(here, "dsh-tray-autopatch.cmd")
statePath = fso.BuildPath(here, "watch-state.txt")
asarPath  = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & _
            "\Programs\DeepSeek Harness\resources\app.asar"
tmpDir    = sh.ExpandEnvironmentStrings("%TEMP%")

nodeExe = "C:\Program Files\nodejs\node.exe"
If Not fso.FileExists(nodeExe) Then nodeExe = "node"

If Not fso.FileExists(cmd) Then WScript.Quit 0
If Not fso.FileExists(asarPath) Then WScript.Quit 0

' --- single instance -----------------------------------------------------
' Until 2026-11-20 every logon started TWO watchers: the Startup shortcut
' launched this file, and the dsh-tray-watch scheduled task launched it again.
' Both then raced on watch-state.txt - one wrote the baseline the other never
' read, and after an upgrade either could decide the replacement was already
' handled and skip the repair. The duplicate had to be killed by hand twice.
'
' FileSystemObject has no exclusive-open, and counting matching processes
' cannot tell "me" from "the other one" (a simultaneous pair both see two).
' CreateFolder is the one atomic primitive it does expose: exactly one caller
' can create a given directory. So the lock is a directory.
'
' Liveness is a heartbeat FILE inside it, rewritten every loop. It cannot be
' the directory's own mtime: in VBScript Folder.DateLastModified is read-only
' and assigning to it fails silently (verified 2026-11-20 - the lock sat at its
' creation time for three minutes while the watcher looped happily, which would
' have let a second instance age it out as stale after LOCK_STALE_SECONDS and
' reintroduce the duplicate).
'
' The heartbeat alone is NOT enough across a reboot (found 2026-11-23). Windows
' restarted at 20:11:28; the lock file survived with a heartbeat from 20:09:47,
' so at logon the new instance saw a heartbeat only ~2 minutes old, concluded
' the old watcher was alive, and quit. Nothing else starts the watcher, so it
' stayed dead for 2.5 hours and was only noticed by hand. That is the whole
' failure mode: a lock can outlive the process that made it, and elapsed time
' cannot tell "crashed a moment ago" from "the machine just came back".
'
' So the lock also records the owner's pid. Before trusting the heartbeat, ask
' whether that pid is a live wscript. If it is not, the lock is a corpse -
' delete it immediately, no waiting for a timeout. The heartbeat stays as a
' second line of defence for the case where a pid was reused by an unrelated
' process while the real watcher hangs.
Const LOCK_STALE_SECONDS = 300
Dim lockDir, heartbeat, ownerFile, lockOk, lockAge, ownerPid, ownerAlive
lockDir   = fso.BuildPath(sh.ExpandEnvironmentStrings("%TEMP%"), "dsh-tray-watch.lock")
heartbeat = fso.BuildPath(lockDir, "heartbeat")
ownerFile = fso.BuildPath(lockDir, "pid")
lockOk    = False

On Error Resume Next
fso.CreateFolder lockDir
If Err.Number = 0 Then
  lockOk = True
Else
  Err.Clear
  ' Somebody (or something that used to be somebody) holds it. Two tests,
  ' cheapest and most decisive first.
  ownerPid   = ReadPid(ownerFile)
  ownerAlive = PidIsWatcher(ownerPid)

  If Not ownerAlive Then
    ' The owner is gone - crashed, was killed, or the machine rebooted. Take
    ' the lock over right away; a stale lock must never outlive its process.
    fso.DeleteFolder lockDir, True
    fso.CreateFolder lockDir
    If Err.Number = 0 Then lockOk = True
  Else
    ' Owner is alive. Only break in if its heartbeat has stopped, which means
    ' it is wedged rather than working.
    lockAge = -1
    If fso.FileExists(heartbeat) Then
      lockAge = DateDiff("s", fso.GetFile(heartbeat).DateLastModified, Now)
    ElseIf Err.Number = 0 Then
      lockAge = DateDiff("s", fso.GetFolder(lockDir).DateLastModified, Now)
    End If
    If Err.Number = 0 And lockAge > LOCK_STALE_SECONDS Then
      fso.DeleteFolder lockDir, True
      fso.CreateFolder lockDir
      If Err.Number = 0 Then lockOk = True
    End If
  End If
  Err.Clear
End If
On Error GoTo 0

If lockOk Then
  ' Record our own pid so the next candidate can tell corpse from live owner.
  On Error Resume Next
  WriteOwnPid ownerFile
  Err.Clear
  On Error GoTo 0
End If

If Not lockOk Then WScript.Quit 0

' Do not compete with the logon burst (Clash, Hindsight proxy, DSH itself).
WScript.Sleep STARTUP_GRACE * 1000

Do
  Dim fp, last, applied, running
  fp   = Fingerprint(asarPath)
  last = ReadState()

  If fp <> "" Then
    ' Three cases:
    '   * no state yet  -> establish a baseline, provided the patch is healthy
    '   * same as state -> nothing was replaced, nothing to do (the common path)
    '   * differs       -> the bundle was replaced; repair it while DSH is closed
    If last = "" Then
      applied = PatchApplied()
      Log "baseline: state file empty, applied=" & CStr(applied) & " fp=" & fp
      If applied Then WriteState fp
    ElseIf fp <> last Then
      ' Only repair with DSH down: app.asar is locked while it runs, and we do
      ' not kill a live app. The next tick retries once it exits.
      running = IsDshRunning()
      Log "changed: fp=" & fp & " last=" & last & " dshRunning=" & CStr(running)
      If Not running Then
        sh.Run "cmd /c """ & cmd & """", 0, True
        ' Record the fingerprint only when the patch really is applied, so a
        ' failed repair is retried instead of being marked done.
        If PatchApplied() Then WriteState fp
      End If
    End If
  End If

  ' Keep the single-instance lock young, so a crashed watcher's leftover lock
  ' is aged out by the next one instead of blocking it forever.
  RefreshLock

  WScript.Sleep WATCH_INTERVAL * 1000
Loop

' --- helpers -----------------------------------------------------------

' Bump the lock's heartbeat so a crashed watcher's leftover lock can be aged
' out by the next one. The heartbeat is a file, not the directory mtime:
' Folder.DateLastModified is read-only in VBScript and assignment fails
' silently.
Sub RefreshLock()
  Dim ts
  On Error Resume Next
  Set ts = fso.CreateTextFile(heartbeat, True)
  If Err.Number = 0 Then
    ts.Write Now
    ts.Close
  End If
  Err.Clear
  On Error GoTo 0
End Sub

' One line per tick, so a watcher that has stopped doing its job can be told
' apart from one that is working and finding nothing to do.
Sub Log(message)
  Dim ts
  On Error Resume Next
  Set ts = fso.OpenTextFile(fso.BuildPath(here, "watch-debug.log"), 8, True)
  If Err.Number = 0 Then
    ts.WriteLine "[" & Now & "] " & message
    ts.Close
  End If
  On Error GoTo 0
End Sub

' "<size>|<mtime>" is enough to detect a wholesale replacement.
Function Fingerprint(p)
  Dim f
  Fingerprint = ""
  On Error Resume Next
  Set f = fso.GetFile(p)
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  Fingerprint = f.Size & "|" & f.DateLastModified
  On Error GoTo 0
End Function

Function ReadState()
  Dim ts
  ReadState = ""
  If Not fso.FileExists(statePath) Then Exit Function
  On Error Resume Next
  Set ts = fso.OpenTextFile(statePath, 1)
  If Err.Number = 0 Then ReadState = Trim(ts.ReadAll())
  ts.Close
  On Error GoTo 0
End Function

Sub WriteState(value)
  Dim ts
  On Error Resume Next
  Set ts = fso.CreateTextFile(statePath, True)
  If Err.Number = 0 Then ts.Write value
  ts.Close
  On Error GoTo 0
End Sub

' --- lock bookkeeping ----------------------------------------------------

' Read the pid recorded in the lock, or "" if there is none / it is garbage.
Function ReadPid(path)
  Dim ts, text
  ReadPid = ""
  If Not fso.FileExists(path) Then Exit Function
  On Error Resume Next
  Set ts = fso.OpenTextFile(path, 1)
  If Err.Number = 0 Then
    text = Trim(ts.ReadAll())
    ts.Close
    If IsNumeric(text) Then ReadPid = text
  End If
  Err.Clear
  On Error GoTo 0
End Function

' Does `pid` belong to a live wscript whose command line runs this watcher?
'
' The command-line match matters: without it a recycled pid belonging to some
' unrelated wscript would look like a live owner and the lock would never be
' reclaimed. VBScript cannot ask for its own pid, so this query is how both the
' "who am I" and the "is the owner real" questions get answered.
Function PidIsWatcher(pid)
  Dim svc, items, p
  PidIsWatcher = False
  If pid = "" Then Exit Function
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\cimv2")
  If Err.Number <> 0 Then
    Err.Clear
    ' WMI unavailable: assume the owner is real, so we do not steal a live lock.
    PidIsWatcher = True
    Exit Function
  End If
  Set items = svc.ExecQuery("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='wscript.exe'")
  If Err.Number <> 0 Then
    Err.Clear
    PidIsWatcher = True
    Exit Function
  End If
  For Each p In items
    If CStr(p.ProcessId) = CStr(pid) Then
      If InStr(1, p.CommandLine, "dsh-tray-watch.vbs", 1) > 0 Then PidIsWatcher = True
      Exit For
    End If
  Next
  Err.Clear
  On Error GoTo 0
End Function

' Stamp the lock with this watcher's pid so the next candidate can decide
' whether the owner is alive without waiting out a timeout.
'
' VBScript exposes no own-pid property, so find the wscript whose command line
' names this script and whose start time is the newest - our own process is
' the last such one created. Raced by a simultaneous sibling this could pick
' the wrong pid, and the consequence is only a spurious stale-lock takeover,
' which the CreateFolder test then rejects anyway.
Sub WriteOwnPid(path)
  Dim svc, items, p, bestPid, bestTime, ts
  bestPid = ""
  bestTime = ""
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\cimv2")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Sub
  End If
  Set items = svc.ExecQuery("SELECT ProcessId, CommandLine, CreationDate FROM Win32_Process WHERE Name='wscript.exe'")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Sub
  End If
  For Each p In items
    If InStr(1, p.CommandLine, "dsh-tray-watch.vbs", 1) > 0 Then
      ' CreationDate is a WMI datetime string; comparing it as a string picks
      ' the newest correctly because the format is fixed-width and ordered.
      If CStr(p.CreationDate) > CStr(bestTime) Then
        bestPid = p.ProcessId
        bestTime = p.CreationDate
      End If
    End If
  Next
  If bestPid <> "" Then
    Set ts = fso.CreateTextFile(path, True)
    If Err.Number = 0 Then
      ts.Write CStr(bestPid)
      ts.Close
    End If
  End If
  Err.Clear
  On Error GoTo 0
End Sub

' Run `dsh-tray-probe.cmd <mode>` to completion and return its output.
'
' Run(..., True) plus a temp file, not Exec().StdOut.ReadAll(): under the
' wscript GUI host the Exec/StdOut pair can come back empty with no error, and
' every probe then reads as False forever. The probe lives in its own .cmd so
' this file never has to quote "C:\Program Files\nodejs\node.exe" itself.
' The probe path sits next to this script and contains no spaces, so a single
' pair of quotes is enough for cmd.
Function RunCapture(mode, tag)
  Dim outPath, ts, text, rc, prog
  RunCapture = ""
  prog    = fso.BuildPath(here, "dsh-tray-probe.cmd")
  outPath = fso.BuildPath(tmpDir, "dsh-tray-watch-" & tag & ".txt")
  If Not fso.FileExists(prog) Then Exit Function
  On Error Resume Next
  ' The whole command needs its OWN outer pair of quotes: with a bare
  ' `cmd /c "prog" args > out`, cmd's quote stripping eats the redirection and
  ' the child never runs (Run returns non-zero, no output file appears). That
  ' silently produced an empty capture - and therefore "not patched" - every
  ' single tick.
  rc = sh.Run("cmd /c """"" & prog & """ " & mode & " > """ & outPath & """ 2>&1""", 0, True)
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
  RunCapture = RunCapture & vbCrLf & "[exit=" & rc & "]"
End Function

' Ask the patch tool itself rather than guessing from file dates.
Function PatchApplied()
  Dim out
  PatchApplied = False
  out = RunCapture("diag", "diag")
  ' diag prints "state   : <state>" with padding; match the value, not the
  ' spacing, so a future column change cannot make this silently false.
  If InStr(out, ": applied") > 0 Then PatchApplied = True
End Function

Function IsDshRunning()
  Dim out
  IsDshRunning = False
  out = RunCapture("running", "tasklist")
  If InStr(out, "DeepSeek Harness.exe") > 0 Then IsDshRunning = True
End Function