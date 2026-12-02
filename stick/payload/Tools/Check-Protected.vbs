' Decides whether pe.cmd may image this PC. Called by pe.cmd in Setup's WinPE (cscript and WMI, no PowerShell)
' before diskpart. Prints exactly one line on stdout:
'   CLEAR                  the list was read, WMI answered, and this PC is not on it: imaging may go on.
'   PROTECTED: <why>       this PC is on the list: pe.cmd stops and never touches the disk.
'   ERROR: <reason>        anything else (list missing, unreadable or empty; WMI not answering): pe.cmd stops too.
' List: Protected-PCs.txt next to this script. One entry per line: a serial, or UUID=<guid>. # comments and blank
' lines are ignored. Case and whitespace are ignored on both sides.
' A serial entry matches serial S only when it equals S, or "S" & S, or starts with "1S" and ends with S (Lenovo
' label code 1S<type><serial>; only for serials of 6 characters or more). Never a prefix or "contains" match.
' Placeholder or empty serials (To be filled by O.E.M., Default string, 0, ...) never match on serial; the UUID is
' still compared. With neither a usable serial nor a UUID the answer is ERROR.
' Test only (pe.cmd passes nothing): /list:<path> /serial:<value> /uuid:<value> replace the list path and the WMI
' values. A /serial or /uuid given skips WMI for that value.
Option Explicit
Dim fso, args, listPath, serial, uuid, haveSerial, haveUuid, wmi, o, entries, n, line, e, ser, uid, verdict, ts, head
Set fso = CreateObject("Scripting.FileSystemObject")
Set args = WScript.Arguments.Named

Sub Done(text)
  Dim re
  Set re = New RegExp
  re.Pattern = "[^A-Za-z0-9 .,:;_=/\\+#@\-]"
  re.Global = True
  ' Only characters that are safe inside pe.cmd's if/echo lines.
  WScript.Echo re.Replace(text, "_")
  WScript.Quit 0
End Sub

Function Norm(v)
  Dim re
  Set re = New RegExp
  re.Pattern = "\s"
  re.Global = True
  Norm = UCase(re.Replace(CStr(v), ""))
End Function

Function IsPlaceholder(s)
  Dim re
  Set re = New RegExp
  re.Pattern = "^(0+|X+|F+|TOBEFILLEDBYO\.?E\.?M\.?|DEFAULTSTRING|SYSTEMSERIALNUMBER|CHASSISSERIALNUMBER|SERIALNUMBER|NONE|N/?A|NOTAPPLICABLE|NOTSPECIFIED|INVALID|UNKNOWN|123456789|1234567890)$"
  IsPlaceholder = (s = "") Or re.Test(s)
End Function

' 1. The list.
If args.Exists("list") Then listPath = args("list") Else listPath = fso.BuildPath(fso.GetParentFolderName(WScript.ScriptFullName), "Protected-PCs.txt")
If Not fso.FileExists(listPath) Then Done "ERROR: protected-PC list not found: " & listPath
On Error Resume Next
' Notepad may save as UTF-16 (BOM FF FE); read that as Unicode, anything else as ANSI.
Set ts = fso.OpenTextFile(listPath, 1, False, 0)
head = ""
If Not ts.AtEndOfStream Then head = ts.Read(2)
ts.Close
If head = Chr(255) & Chr(254) Then Set ts = fso.OpenTextFile(listPath, 1, False, -1) Else Set ts = fso.OpenTextFile(listPath, 1, False, 0)
If Err.Number <> 0 Then Done "ERROR: cannot read protected-PC list " & listPath & " (" & Err.Description & ")"
Set entries = CreateObject("Scripting.Dictionary")
Do While Not ts.AtEndOfStream
  line = ts.ReadLine
  If Err.Number <> 0 Then Done "ERROR: cannot read protected-PC list " & listPath & " (" & Err.Description & ")"
  ' UTF-8 BOM read as ANSI, or a stray U+FEFF.
  If Left(line, 3) = Chr(239) & Chr(187) & Chr(191) Then line = Mid(line, 4)
  line = Replace(line, ChrW(&HFEFF), "")
  e = Norm(line)
  If e <> "" And Left(e, 1) <> "#" Then
    If Left(e, 5) = "UUID=" Then e = "UUID=" & Replace(Replace(Mid(e, 6), "{", ""), "}", "")
    If e <> "UUID=" Then entries(e) = True
  End If
Loop
ts.Close
If Err.Number <> 0 Then Done "ERROR: cannot read protected-PC list " & listPath & " (" & Err.Description & ")"
On Error GoTo 0
If entries.Count = 0 Then Done "ERROR: protected-PC list has no entries: " & listPath

' 2. This PC.
haveSerial = args.Exists("serial")
haveUuid = args.Exists("uuid")
If haveSerial Then serial = args("serial")
If haveUuid Then uuid = args("uuid")
If Not haveSerial Or Not haveUuid Then
  On Error Resume Next
  Set wmi = GetObject("winmgmts:\\.\root\cimv2")
  If Err.Number <> 0 Then Done "ERROR: WMI not available (" & Err.Description & ")"
  If Not haveSerial Then
    For Each o In wmi.ExecQuery("SELECT SerialNumber FROM Win32_BIOS")
      If Not IsNull(o.SerialNumber) Then serial = o.SerialNumber: haveSerial = True
    Next
    Err.Clear
  End If
  If Not haveUuid Then
    For Each o In wmi.ExecQuery("SELECT UUID FROM Win32_ComputerSystemProduct")
      If Not IsNull(o.UUID) Then uuid = o.UUID: haveUuid = True
    Next
    Err.Clear
  End If
  On Error GoTo 0
  If Not haveSerial And Not haveUuid Then Done "ERROR: WMI returned neither a BIOS serial nor a UUID"
End If
ser = Norm(serial)
If IsPlaceholder(ser) Then ser = ""
uid = Replace(Replace(Norm(uuid), "{", ""), "}", "")
If uid = "UUID=" Then uid = ""
If ser = "" And uid = "" Then Done "ERROR: no usable serial (" & Trim(CStr(serial)) & ") and no UUID"

' 3. Match.
verdict = ""
For Each e In entries.Keys
  If Left(e, 5) = "UUID=" Then
    If uid <> "" And Mid(e, 6) = uid Then verdict = "UUID " & uid & " is on the list"
  ElseIf ser <> "" Then
    If e = ser Or e = "S" & ser Then
      verdict = "serial " & ser & " is on the list (" & e & ")"
    ElseIf Len(ser) >= 6 And Len(e) > Len(ser) + 2 And Left(e, 2) = "1S" And Right(e, Len(ser)) = ser Then
      verdict = "serial " & ser & " is on the list (" & e & ")"
    End If
  End If
  If verdict <> "" Then Exit For
Next
If verdict <> "" Then Done "PROTECTED: " & verdict
Done "CLEAR"
