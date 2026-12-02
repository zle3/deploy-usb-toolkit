@echo off
rem Quick copy of the update-script logs (C:\it-repo\Logs: Update-*.log with the WUTIME lines the ETA reads, transcripts, summaries)
rem to <USB>\drop\Logs\<serial>\. No admin needed (Panther logs are skipped when unreadable). Only new or changed files are copied.
rem Same engine as Collect-Logs.cmd (Updates\Save-LogsToUsb.ps1). Never copies Wifi.xml, answer files or Autopilot files.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Updates\Save-LogsToUsb.ps1" -UsbRoot %~d0 -Source Collect-UpdateLogs.cmd -Text
pause
