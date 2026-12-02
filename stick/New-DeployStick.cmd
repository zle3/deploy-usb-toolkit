@echo off
rem Runs New-DeployStick.ps1 (next to this file) without typing the execution policy. Arguments go to the script:
rem   New-DeployStick.cmd -Serial <USB disk serial>                     refresh scripts/tools (no admin)
rem   New-DeployStick.cmd -Serial <USB disk serial> -IsoPath <Win11.iso>  wipe and rebuild (asks for admin rights, UAC)
rem   add -Mode domain or -Mode autopilot to pick the answer file (default: site.ini [stick-modes], else domain)
rem Double-click: asks for the serial, and the window stays open at the end.
setlocal
set "NDS_ARGS=%*"
echo(%*| findstr /i /c:"-IsoPath" >nul || goto :run_here
net session >nul 2>&1 && goto :run_here
rem -IsoPath without admin rights: start an elevated PowerShell that stays open to show the result.
powershell.exe -NoProfile -Command "Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList ( '-NoProfile -ExecutionPolicy Bypass -NoExit -File \"%~dpn0.ps1\" ' + $env:NDS_ARGS )"
exit /b
:run_here
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" %*
set "RC=%errorlevel%"
echo(%cmdcmdline%| findstr /i /c:"%~nx0" >nul && pause
exit /b %RC%
