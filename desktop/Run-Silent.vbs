Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")
scriptDir = FSO.GetParentFolderName(WScript.ScriptFullName)
exePath = FSO.BuildPath(scriptDir, "NearBind.exe")
serverPath = FSO.BuildPath(scriptDir, "server.js")

If FSO.FileExists(exePath) Then
    WshShell.Run """" & exePath & """ --app-window", 0, False
ElseIf FSO.FileExists(serverPath) Then
    WshShell.Run "cmd /c cd /d """ & scriptDir & """ && node server.js", 0, False
Else
    MsgBox "NearBind.exe was not found. Rebuild or reinstall NearBind.", vbExclamation, "NearBind"
End If
