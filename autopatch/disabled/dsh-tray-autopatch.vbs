' dsh-tray-restart auto-heal launcher.
'
' Install:
'   1. Copy this file (and dsh-tray-watch.vbs + dsh-tray-autopatch.cmd) somewhere
'      that stays put - the repository checkout works.
'   2. Copy a SHORTCUT to this file into the Windows Startup folder
'      (shell:startup), or just copy the file itself.
'
' What it does at every logon: starts two things.
'
'   1. dsh-tray-watch.vbs - a long-lived watcher that notices when app.asar is
'      replaced by a DSH update and repairs the tray patch as soon as DSH is
'      closed. This is what keeps the tray entry alive across upgrades without
'      waiting for the next logon.
'   2. dsh-tray-autopatch.cmd - one immediate check, so a machine starting from
'      an unpatched state is fixed right away instead of after the watcher's
'      first interval.
'
' Both are safe to run concurrently and safe to delete: autopatch is idempotent
' and the watcher only ever calls it while DSH is closed.

Option Explicit

Dim sh, fso, here, cmdPath, watchPath, wscriptExe

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

' Resolve paths from this script's own location, so the checkout can live
' anywhere and nothing has to be edited when it moves.
here      = fso.GetParentFolderName(WScript.ScriptFullName)
cmdPath   = fso.BuildPath(here, "dsh-tray-autopatch.cmd")
watchPath = fso.BuildPath(here, "dsh-tray-watch.vbs")
wscriptExe = sh.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\wscript.exe"

' Hidden, detached, no console window for either one.
If fso.FileExists(watchPath) Then
  sh.Run """" & wscriptExe & """ //nologo """ & watchPath & """", 0, False
End If

If fso.FileExists(cmdPath) Then
  sh.Run "cmd /c """ & cmdPath & """", 0, False
End If

Set sh  = Nothing
Set fso = Nothing
