' Exit code 0 if the file given was last written less than 72 hours ago (WinPE clock), else 1.
' pe.cmd uses it on C:\it-repo\FirstBoot.pending: a PC whose first-boot updates are unfinished is not
' re-imaged for 3 days after imaging. After that, or if this check cannot run, the PC is imaged as usual.
Option Explicit
Dim fso, hours
Set fso = CreateObject("Scripting.FileSystemObject")
If WScript.Arguments.Count < 1 Then WScript.Quit 1
If Not fso.FileExists(WScript.Arguments(0)) Then WScript.Quit 1
hours = DateDiff("h", fso.GetFile(WScript.Arguments(0)).DateLastModified, Now)
WScript.Echo WScript.Arguments(0) & " is " & hours & " hours old."
If hours >= 0 And hours < 72 Then WScript.Quit 0
WScript.Quit 1
