' Appends this PC's network adapters to NetHardware.csv next to this script:
'   PCI: every class 02 device (Wi-Fi, Ethernet). Kind = Wireless / Ethernet / Network.
'   USB: USB Wi-Fi dongles often report a vendor-specific class (USB\Class_FF) and only become a Net device once a
'   driver loads, so a USB device (DeviceID USB\...) is logged when one of these is true:
'     - it is in the Net setup class (a driver loaded): Kind = "USB Wireless" (name has Wireless, Wi-Fi, WiFi, WLAN or
'       802.11) or "USB Network" (other, e.g. a USB Ethernet adapter);
'     - it has no driver (Device Manager error 28) and a vendor-specific class (USB\Class_FF): Kind = "USB (no driver)".
'       This may be a Wi-Fi dongle, or another vendor device such as a fingerprint reader. Other driverless USB devices
'       (Bluetooth, cameras, card readers, which WinPE has no drivers for) are not logged, to keep the noise low;
'     - it is Realtek's "driver CD" mode (USB\VID_0BDA&PID_1A2B, a small "RTK Driver Storage" disk holding the vendor
'       installer): Kind = "USB (driver CD)". Realtek dongles such as the TP-Link Archer TX20U Plus start in this mode
'       and show their real Wi-Fi ID only after the disk is ejected.
' Called by pe.cmd in Setup's WinPE after imaging, so Driver shows whether $WinPEDriver$ had a driver for it:
' "yes" = driver loaded, "no (code N)" = Device Manager error N (28 = no driver). Update-WifiDrivers.ps1 reads these
' rows (moved to device-records by New-DeployStick) to find hardware the stick does not cover yet.
' Optional argument: a different CSV path (for tests; pe.cmd passes none).
' Never stops deployment: any error just ends the script.
Option Explicit
On Error Resume Next
Dim fso, csv, wmi, o, serial, maker, model, ids, cids, hw, all, kind, drv, f, n, stamp, rows, i, nm

Function Pad(v)
  Pad = Right("0" & v, 2)
End Function
Function Q(v)
  Q = """" & Replace(v, """", """""") & """"
End Function
Function JoinIds(a)
  JoinIds = ""
  If IsArray(a) Then JoinIds = Join(a, "|")
End Function
Sub WriteRow(dev, k)
  all = UCase(JoinIds(dev.HardwareID))
  hw = all
  If InStr(hw, "|") > 0 Then hw = Left(hw, InStr(hw, "|") - 1)
  drv = "yes"
  If dev.ConfigManagerErrorCode <> 0 Then drv = "no (code " & dev.ConfigManagerErrorCode & ")"
  If Not fso.FileExists(csv) Then
    Set f = fso.CreateTextFile(csv)
    f.WriteLine """Date"",""SerialNumber"",""Manufacturer"",""Model"",""Kind"",""Name"",""HardwareID"",""Driver"",""AllHardwareIDs"""
    f.Close
  End If
  Set f = fso.OpenTextFile(csv, 8)
  f.WriteLine Join(Array(Q(stamp), Q(serial), Q(maker), Q(model), Q(k), Q("" & dev.Name), Q(hw), Q(drv), Q(all)), ",")
  f.Close
  rows = rows + 1
End Sub

Set fso = CreateObject("Scripting.FileSystemObject")
csv = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "NetHardware.csv")
If WScript.Arguments.Count > 0 Then csv = WScript.Arguments(0)
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each o In wmi.ExecQuery("SELECT SerialNumber FROM Win32_BIOS")
  If Not IsNull(o.SerialNumber) Then serial = Trim(o.SerialNumber)
Next
For Each o In wmi.ExecQuery("SELECT Manufacturer, Model FROM Win32_ComputerSystem")
  If Not IsNull(o.Manufacturer) Then maker = Trim(o.Manufacturer)
  If Not IsNull(o.Model) Then model = Trim(o.Model)
Next
n = Now
stamp = Year(n) & "-" & Pad(Month(n)) & "-" & Pad(Day(n)) & " " & Pad(Hour(n)) & ":" & Pad(Minute(n)) & ":" & Pad(Second(n))

rows = 0
For Each o In wmi.ExecQuery("SELECT Name, HardwareID, CompatibleID, ConfigManagerErrorCode FROM Win32_PnPEntity WHERE DeviceID LIKE 'PCI\\%'")
  cids = UCase(JoinIds(o.CompatibleID))
  If InStr(cids, "PCI\CC_02") > 0 Then
    kind = "Network"
    If InStr(cids, "PCI\CC_0280") > 0 Then kind = "Wireless"
    If InStr(cids, "PCI\CC_0200") > 0 Then kind = "Ethernet"
    WriteRow o, kind
  End If
Next
For Each o In wmi.ExecQuery("SELECT Name, HardwareID, CompatibleID, ClassGuid, ConfigManagerErrorCode FROM Win32_PnPEntity WHERE DeviceID LIKE 'USB\\%'")
  kind = ""
  cids = UCase(JoinIds(o.CompatibleID))
  all = UCase(JoinIds(o.HardwareID))
  If LCase("" & o.ClassGuid) = "{4d36e972-e325-11ce-bfc1-08002be10318}" Then
    nm = UCase("" & o.Name)
    kind = "USB Network"
    If InStr(nm, "WIRELESS") > 0 Or InStr(nm, "WI-FI") > 0 Or InStr(nm, "WIFI") > 0 Or InStr(nm, "WLAN") > 0 Or InStr(nm, "802.11") > 0 Then kind = "USB Wireless"
  ElseIf InStr(all, "USB\VID_0BDA&PID_1A2B") > 0 Then
    kind = "USB (driver CD)"
  ElseIf o.ConfigManagerErrorCode = 28 And InStr(cids, "USB\CLASS_FF") > 0 Then
    kind = "USB (no driver)"
  End If
  If kind <> "" Then WriteRow o, kind
Next
WScript.Echo rows & " network adapter(s) logged to " & csv
