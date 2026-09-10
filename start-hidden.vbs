Option Explicit

Dim shell, fileSystem, installDirectory, powershell, quote, command
Set shell = CreateObject("WScript.Shell")
Set fileSystem = CreateObject("Scripting.FileSystemObject")

installDirectory = fileSystem.GetParentFolderName(WScript.ScriptFullName)
powershell = shell.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")
quote = Chr(34)
command = quote & powershell & quote _
    & " -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File " _
    & quote & installDirectory & "\ssh-image-paste.ps1" & quote _
    & " -ConfigPath " & quote & installDirectory & "\config.json" & quote

If WScript.Arguments.Named.Exists("debug") Then
    WScript.Echo command
    WScript.Quit 0
End If

shell.Run command, 0, False
