' Appends this PC to SerialNumbers.csv next to this script (same columns as GetSerial.bat).
' Called by pe.cmd in Setup's WinPE, which has cscript.exe and WMI but no PowerShell.
' ComputerName is the name FirstLogon.ps1 will give the PC: serial, letters and digits only, max 15 chars.
Option Explicit
Dim fso, csv, wmi, o, serial, maker, model, name, re, n, f
Set fso = CreateObject("Scripting.FileSystemObject")
csv = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "SerialNumbers.csv")
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each o In wmi.ExecQuery("SELECT SerialNumber FROM Win32_BIOS")
  If Not IsNull(o.SerialNumber) Then serial = Trim(o.SerialNumber)
Next
For Each o In wmi.ExecQuery("SELECT Manufacturer, Model FROM Win32_ComputerSystem")
  If Not IsNull(o.Manufacturer) Then maker = Trim(o.Manufacturer)
  If Not IsNull(o.Model) Then model = Trim(o.Model)
Next
Set re = New RegExp
re.Pattern = "[^A-Za-z0-9]"
re.Global = True
name = Left(re.Replace(serial, ""), 15)

Function Pad(v)
  Pad = Right("0" & v, 2)
End Function
Function Q(v)
  Q = """" & Replace(v, """", """""") & """"
End Function

n = Now
If Not fso.FileExists(csv) Then
  Set f = fso.CreateTextFile(csv)
  f.WriteLine """Date"",""ComputerName"",""Manufacturer"",""Model"",""SerialNumber"""
  f.Close
End If
Set f = fso.OpenTextFile(csv, 8)
f.WriteLine Join(Array( _
  Q(Year(n) & "-" & Pad(Month(n)) & "-" & Pad(Day(n)) & " " & Pad(Hour(n)) & ":" & Pad(Minute(n)) & ":" & Pad(Second(n))), _
  Q(name), Q(maker), Q(model), Q(serial)), ",")
f.Close
WScript.Echo "Serial " & serial & " logged to " & csv
