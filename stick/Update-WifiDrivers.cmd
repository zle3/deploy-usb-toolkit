@echo off
rem Runs Update-WifiDrivers.ps1 (next to this file) without typing the execution policy. Arguments go to the script:
rem   Update-WifiDrivers.cmd             find Wi-Fi gaps, then download, verify and unpack the Lenovo drivers that fill them
rem   Update-WifiDrivers.cmd -ListOnly   report only
rem Double-click: the window stays open at the end.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" %*
set "RC=%errorlevel%"
echo(%cmdcmdline%| findstr /i /c:"%~nx0" >nul && pause
exit /b %RC%
