Option Explicit
' Reproduce RunCapture() exactly as dsh-tray-watch.vbs does it, but print the
' command line and any error so a silent "" can be explained.

Dim sh, fso, here, tmpDir, outPath, prog, rc, errNo, errDesc, cmdline, ts, text

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
here    = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName)) & "\autopatch"
tmpDir  = sh.ExpandEnvironmentStrings("%TEMP%")
prog    = fso.BuildPath(here, "dsh-tray-probe.cmd")
outPath = fso.BuildPath(tmpDir, "dsh-tray-test-diag.txt")

cmdline = "cmd /c """ & prog & """ diag > """ & outPath & """ 2>&1"
WScript.Echo "prog exists   : " & fso.FileExists(prog)
WScript.Echo "outPath       : " & outPath
WScript.Echo "command line  : " & cmdline

On Error Resume Next
rc = sh.Run(cmdline, 0, True)
errNo = Err.Number : errDesc = Err.Description
On Error GoTo 0

WScript.Echo "Run returned  : " & rc
WScript.Echo "Err           : " & errNo & " " & errDesc
WScript.Echo "out exists    : " & fso.FileExists(outPath)
If fso.FileExists(outPath) Then
  On Error Resume Next
  Set ts = fso.OpenTextFile(outPath, 1)
  text = ts.ReadAll()
  ts.Close
  On Error GoTo 0
  WScript.Echo "out length    : " & Len(text)
  WScript.Echo "--- first 200 chars ---"
  WScript.Echo Left(text, 200)
  WScript.Echo "--- match ': applied' = " & (InStr(text, ": applied") > 0) & " ---"
End If