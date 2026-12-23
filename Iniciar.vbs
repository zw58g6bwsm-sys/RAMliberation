Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("Shell.Application")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & scriptDir & "\RAMliberation.ps1"""
shell.ShellExecute "powershell", cmd, scriptDir, "runas", 0
