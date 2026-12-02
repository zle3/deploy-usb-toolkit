@echo off
rem Lab maintenance window: all Windows and vendor updates INCLUDING BIOS and firmware (BitLocker suspended, no battery check), no prompts,
rem then ONE restart with a 60 second notice, only if a restart is needed. For planned maintenance, not the timed update.
rem Run it already elevated or as SYSTEM. Works from any folder or share.
rem Exit codes: 0 done, no restart needed; 3010 restart scheduled; 1 a step failed; 2 another run active; 5 not elevated.
setlocal
fltmc >nul 2>&1
if errorlevel 1 (
	echo Run-LabMaintenance: not elevated. Run as administrator or SYSTEM. Nothing was done.
	exit /b 5
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-Workstation.ps1" -Lab -Reboot
exit /b %errorlevel%
