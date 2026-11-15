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

Option Explicit

Const WATCH_INTERVAL = 90       ' seconds between checks
Const STARTUP_GRACE  = 45       ' let the logon burst settle first

Dim sh, fso, here, repo, cmd, statePath, asarPath

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

here      = fso.GetParentFolderName(WScript.ScriptFullName)
repo      = fso.GetParentFolderName(here)          ' repository root
cmd       = fso.BuildPath(here, "dsh-tray-autopatch.cmd")
statePath = fso.BuildPath(here, "watch-state.txt")
asarPath  = sh.ExpandEnvironmentStrings("%LOCALAPPDATA%") & _
            "\Programs\DeepSeek Harness\resources\app.asar"

If Not fso.FileExists(cmd) Then WScript.Quit 0
If Not fso.FileExists(asarPath) Then WScript.Quit 0

' Do not compete with the logon burst (Clash, Hindsight proxy, DSH itself).
WScript.Sleep STARTUP_GRACE * 1000

Do
  Dim fp, last
  fp   = Fingerprint(asarPath)
  last = ReadState()

  If fp <> "" Then
    ' Three cases:
    '   * no state yet  -> establish a baseline, provided the patch is healthy
    '   * same as state -> nothing was replaced, nothing to do (the common path)
    '   * differs       -> the bundle was replaced; repair it while DSH is closed
    If last = "" Then
      If PatchApplied() Then WriteState fp
    ElseIf fp <> last Then
      ' Only repair with DSH down: app.asar is locked while it runs, and we do
      ' not kill a live app. The next tick retries once it exits.
      If Not IsDshRunning() Then
        sh.Run "cmd /c """ & cmd & """", 0, True
        ' Record the fingerprint only when the patch really is applied, so a
        ' failed repair is retried instead of being marked done.
        If PatchApplied() Then WriteState fp
      End If
    End If
  End If

  WScript.Sleep WATCH_INTERVAL * 1000
Loop

' --- helpers -----------------------------------------------------------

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

' Ask the patch tool itself rather than guessing from file dates.
Function PatchApplied()
  Dim exec, out
  PatchApplied = False
  On Error Resume Next
  Set exec = sh.Exec("cmd /c """"C:\Program Files\nodejs\node.exe"" """ & _
                     repo & "\index.js"" diag 2>&1""")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  out = exec.StdOut.ReadAll()
  On Error GoTo 0
  ' diag prints "state   : <state>" with padding; match the value, not the
  ' spacing, so a future column change cannot make this silently false.
  If InStr(out, ": applied") > 0 Then PatchApplied = True
End Function

Function IsDshRunning()
  Dim exec, out
  IsDshRunning = False
  On Error Resume Next
  Set exec = sh.Exec("%COMSPEC% /c tasklist /FI ""IMAGENAME eq DeepSeek Harness.exe"" /NH")
  If Err.Number <> 0 Then
    Err.Clear
    Exit Function
  End If
  out = exec.StdOut.ReadAll()
  On Error GoTo 0
  If InStr(out, "DeepSeek Harness.exe") > 0 Then IsDshRunning = True
End Function
