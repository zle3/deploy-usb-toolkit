@echo off
rem Adds this PC's Windows Autopilot hardware hash to Autopilot\AutopilotHashes-<today>.csv on this USB. Nothing is kept on the PC.
rem Fallback when the automatic capture failed (see drop\Logs\<serial>\autopilot-capture.log): at the first OOBE screen press
rem Shift+F10 and run <USB>\Tools\Collect-AutopilotHash.cmd. Then turn the PC off with: shutdown /s /t 0
net session >nul 2>&1 || (powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs" & exit /b)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Updates\Save-AutopilotHash.ps1"
pause
