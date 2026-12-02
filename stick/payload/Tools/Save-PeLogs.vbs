' Copies WinPE's setup logs to drop\Logs\<serial>\winpe\<yyyyMMdd-HHmmss>\ on this USB (the drive this script is on):
'   X:\Windows\Panther\setupact.log, setuperr.log   Windows Setup in WinPE
'   X:\Windows\Logs\DISM\dism.log                   disk image apply, driver add, time zone
'   X:\Windows\INF\setupapi.dev.log                 drivers WinPE loaded from $WinPEDriver$ (drvload)
' Only these named .log files are copied; never W:\Windows\Panther (it holds unattend.xml) or any .xml.
' <serial> is Win32_BIOS SerialNumber made safe for a folder name, the same rule as Save-LogsToUsb.ps1 (letters,
' digits, . - _; anything else becomes _); an empty or placeholder serial gives "unknown-serial".
' Writes <serial>\device.txt if it is not there yet (New-DeployStick.ps1 moves only folders that have one).
' pe-info.txt and device.txt name the deploy stick: "Stick ID" from Tools\stick-id.txt next to this script (written
' by New-DeployStick.ps1), or "unknown" when that file is missing.
' Called by pe.cmd after imaging, and from pe.cmd's :fail before its pause, so failed imaging leaves its logs too.
' Optional arguments (for tests; pe.cmd passes none): 1 = Windows folder to read (default X:\Windows),
' 2 = drop folder to write (default <this USB>\drop).
' Never stops deployment: any error just ends the script.
Option Explicit
On Error Resume Next
Dim fso, sh, wmi, o, serial, maker, model, biosver, re, folder, win, drop, dir, stamp, n, src, i, f, copied, stick

Function Pad(v)
  Pad = Right("0" & v, 2)
End Function
Sub MakeDir(p)
  If p = "" Then Exit Sub
  If Not fso.FolderExists(p) Then
    MakeDir fso.GetParentFolderName(p)
    fso.CreateFolder p
  End If
End Sub

Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
win = "X:\Windows"
drop = fso.BuildPath(fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName)), "drop")
If WScript.Arguments.Count > 0 Then win = WScript.Arguments(0)
If WScript.Arguments.Count > 1 Then drop = WScript.Arguments(1)

stick = ""
f = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "stick-id.txt")
If fso.FileExists(f) Then
  Set o = fso.OpenTextFile(f, 1)
  If Not o.AtEndOfStream Then stick = o.ReadLine
  o.Close
End If
Set re = New RegExp
re.Pattern = "[^A-Za-z0-9._-]"
re.Global = True
stick = Left(re.Replace(stick, ""), 16)
If stick = "" Then stick = "unknown"

Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each o In wmi.ExecQuery("SELECT SerialNumber, SMBIOSBIOSVersion FROM Win32_BIOS")
  If Not IsNull(o.SerialNumber) Then serial = Trim(o.SerialNumber)
  If Not IsNull(o.SMBIOSBIOSVersion) Then biosver = Trim(o.SMBIOSBIOSVersion)
Next
For Each o In wmi.ExecQuery("SELECT Manufacturer, Model FROM Win32_ComputerSystem")
  If Not IsNull(o.Manufacturer) Then maker = Trim(o.Manufacturer)
  If Not IsNull(o.Model) Then model = Trim(o.Model)
Next

Set re = New RegExp
re.IgnoreCase = True
re.Pattern = "^(0+|none|n/?a|default string|to be filled by o\.?e\.?m\.?|system serial number|not specified|not applicable|chassis serial number)$"
folder = ""
If serial <> "" And Not re.Test(serial) Then
  re.Pattern = "[^A-Za-z0-9._-]"
  re.Global = True
  folder = re.Replace(serial, "_")
  re.Pattern = "^[._]+|[._]+$"
  folder = re.Replace(folder, "")
  folder = Left(folder, 64)
End If
If folder = "" Then folder = "unknown-serial"

n = Now
stamp = Year(n) & Pad(Month(n)) & Pad(Day(n)) & "-" & Pad(Hour(n)) & Pad(Minute(n)) & Pad(Second(n))
dir = fso.BuildPath(drop, "Logs\" & folder & "\winpe\" & stamp)
MakeDir dir
If Not fso.FolderExists(dir) Then WScript.Quit 0

copied = 0
src = Array("Panther\setupact.log", "Panther\setuperr.log", "Logs\DISM\dism.log", "INF\setupapi.dev.log")
For i = 0 To UBound(src)
  f = fso.BuildPath(win, src(i))
  If fso.FileExists(f) Then
    Err.Clear
    fso.CopyFile f, fso.BuildPath(dir, fso.GetFileName(f)), True
    ' A log still open for writing (setupact.log) may refuse CopyFile; type reads it with sharing.
    If Err.Number <> 0 Then
      Err.Clear
      sh.Run "cmd.exe /c type """ & f & """ > """ & fso.BuildPath(dir, fso.GetFileName(f)) & """", 0, True
    End If
    If fso.FileExists(fso.BuildPath(dir, fso.GetFileName(f))) Then copied = copied + 1
  End If
Next

Set o = fso.CreateTextFile(fso.BuildPath(dir, "pe-info.txt"), True)
o.WriteLine "Serial: " & serial
o.WriteLine "Manufacturer: " & maker
o.WriteLine "Model: " & model
o.WriteLine "BIOS version: " & biosver
o.WriteLine "Stick ID: " & stick
o.WriteLine "Copied: " & Year(n) & "-" & Pad(Month(n)) & "-" & Pad(Day(n)) & " " & Pad(Hour(n)) & ":" & Pad(Minute(n)) & ":" & Pad(Second(n)) & " by WinPE (Save-PeLogs.vbs), " & copied & " log(s)"
o.Close
f = fso.BuildPath(drop, "Logs\" & folder & "\device.txt")
If Not fso.FileExists(f) Then
  Set o = fso.CreateTextFile(f, False)
  o.WriteLine "Serial: " & serial
  o.WriteLine "Folder: " & folder
  o.WriteLine "Manufacturer: " & maker
  o.WriteLine "Model: " & model
  o.WriteLine "BIOS version: " & biosver
  o.WriteLine "Stick ID: " & stick
  o.WriteLine "Last copy: " & Year(n) & "-" & Pad(Month(n)) & "-" & Pad(Day(n)) & " " & Pad(Hour(n)) & ":" & Pad(Minute(n)) & ":" & Pad(Second(n)) & " by WinPE (Save-PeLogs.vbs)"
  o.Close
End If
WScript.Echo "WinPE logs (" & copied & ") saved to " & dir
