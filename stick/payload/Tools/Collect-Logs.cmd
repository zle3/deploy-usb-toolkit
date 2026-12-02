@echo off
rem Copies this PC's logs to drop\Logs\<serial>\ on this USB: C:\it-repo\Logs, the Windows Setup script logs
rem (Specialize.log, FirstLogon.log) and Panther setupact/setuperr. Only new or changed files are copied.
rem Never copies Wifi.xml, answer files (unattend*.xml) or Autopilot files. See Updates\Save-LogsToUsb.ps1.
net session >nul 2>&1 || (powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Updates\Save-LogsToUsb.ps1" -UsbRoot %~d0 -Source Collect-Logs.cmd -Text
pause
