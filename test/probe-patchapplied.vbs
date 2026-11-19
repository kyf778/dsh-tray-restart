Option Explicit
' Harness for the watcher's PatchApplied() probe: runs the EXACT expression
' dsh-tray-watch.vbs uses and reports what came back, so a silent false can be
' told apart from "the patch really is absent".

Dim sh, fso, repo, exec, out, errNo, errDesc

Set sh  = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
repo = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName))

On Error Resume Next
Set exec = sh.Exec("cmd /c """"C:\Program Files\nodejs\node.exe"" """ & _
                   repo & "\index.js"" diag 2>&1""")
errNo = Err.Number : errDesc = Err.Description
On Error GoTo 0

If errNo <> 0 Then
  WScript.Echo "Exec failed: " & errNo & " " & errDesc
  WScript.Quit 1
End If

out = exec.StdOut.ReadAll()
WScript.Echo "--- raw stdout (" & Len(out) & " chars) ---"
WScript.Echo out
WScript.Echo "--- match ': applied' = " & (InStr(out, ": applied") > 0) & " ---"