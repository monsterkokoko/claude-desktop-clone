' Runs Open-ClaudeLink.ps1 fully hidden (no PowerShell console flash).
' Registered by Setup.ps1 as the claude:// link handler; the .ps1 is expected
' to live next to this .vbs file.
'
' Usage:  wscript.exe open-link.vbs "<claude://link>"

Set args = WScript.Arguments
If args.Count < 1 Then WScript.Quit 1

url = args(0)
' The link is pasted into a command line below, so only accept plain
' claude:// links without quotes or whitespace (the .ps1 checks again).
If LCase(Left(url, 9)) <> "claude://" Then WScript.Quit 1
If InStr(url, """") > 0 Or InStr(url, " ") > 0 Or InStr(url, vbTab) > 0 Then WScript.Quit 1

Set fso = CreateObject("Scripting.FileSystemObject")
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = fso.BuildPath(scriptDir, "Open-ClaudeLink.ps1")

Set sh = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File """ & ps1 & """ -Url """ & url & """"

' 0 = hidden window, False = don't wait.
sh.Run cmd, 0, False
