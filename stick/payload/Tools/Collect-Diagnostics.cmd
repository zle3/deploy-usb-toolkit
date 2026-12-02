@echo off
rem Collects troubleshooting logs (event logs, setup/CBS/DISM/Windows Update logs, device and driver lists, network summary,
rem battery report) into <USB>\drop\Logs\<serial>\collect\<time>\ on this USB. Run on a booted Windows PC.
rem Never collects the Autopilot hash, Wi-Fi keys or unattend*.xml. See Collect-Diagnostics.ps1.
net session >nul 2>&1 || (powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Collect-Diagnostics.ps1"
pause
