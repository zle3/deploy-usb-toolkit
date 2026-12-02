@echo off
rem Lab equipment: install Windows updates and vendor driver/software updates, unattended. No BIOS or firmware. Never prompts, never restarts.
rem Run it already elevated or as SYSTEM (deployment tool, scheduled task). Works from any folder or share.
rem Exit codes: 0 done, 3010 done but a restart is needed (not done), 1 a step failed, 2 another run active, 5 not elevated.
setlocal
rem fltmc only succeeds in an elevated prompt (also as SYSTEM).
fltmc >nul 2>&1
if errorlevel 1 (
	echo Run-LabUpdate: not elevated. Run as administrator or SYSTEM. Nothing was done.
	exit /b 5
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-Workstation.ps1" -Lab
exit /b %errorlevel%
