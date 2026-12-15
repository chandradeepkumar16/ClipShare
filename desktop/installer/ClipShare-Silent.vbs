Set WshShell = CreateObject("WScript.Shell")
appDir = CreateObject("Scripting.FileSystemObject").GetParentFolderName(WScript.ScriptFullName)
command = """" & appDir & "\NearBind.exe"""
If WScript.Arguments.Count > 0 Then command = command & " " & WScript.Arguments(0)
If WScript.Arguments.Count > 0 Then
    If WScript.Arguments(0) = "--notch-on-startup" Then command = command & " --notch-on-startup"
End If
WshShell.Run command, 0, False
