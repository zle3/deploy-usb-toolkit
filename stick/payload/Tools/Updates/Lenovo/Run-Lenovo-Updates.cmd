@echo off
rem Lenovo BIOS, driver and firmware updates only (Thin Installer + Get-LnvUpdates.ps1), no Windows Update. Double-click; asks for admin rights (UAC).
rem Runs ..\Run-Updates.cmd -SkipWindowsUpdate (the full suite: signature checks, progress window, logs in C:\it-repo\Logs).
rem Extra arguments are passed on, e.g.:  Run-Lenovo-Updates.cmd -Automatic   (no BIOS)
powershell.exe -NoProfile -Command "if( ( Get-CimInstance -ClassName 'Win32_ComputerSystem' ).Manufacturer -notmatch 'Lenovo' ) { exit 1 }"
if errorlevel 1 (
	echo This PC is not made by Lenovo. Use the launcher in the folder for its manufacturer, or ..\Run-Updates.cmd.
	pause
	exit /b 1
)
call "%~dp0..\Run-Updates.cmd" -SkipWindowsUpdate %*
