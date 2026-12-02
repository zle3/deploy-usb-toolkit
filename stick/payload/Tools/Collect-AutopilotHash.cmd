@echo off
rem Adds this PC's Windows Autopilot hardware hash to Autopilot\AutopilotHashes-<today>.csv on this USB. Nothing is kept on the PC.
rem For PCs imaged before the hash step existed, or when the USB was not plugged in at first boot.
net session >nul 2>&1 || (powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Updates\Save-AutopilotHash.ps1"
pause
