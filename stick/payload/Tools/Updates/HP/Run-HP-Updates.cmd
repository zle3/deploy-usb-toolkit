@echo off
rem HP BIOS, driver and firmware updates only (HP Image Assistant), no Windows Update. Double-click; asks for admin rights (UAC).
rem Runs ..\Run-Updates.cmd -SkipWindowsUpdate (the full suite: signature checks, progress window, logs in C:\it-repo\Logs).
rem Extra arguments are passed on, e.g.:  Run-HP-Updates.cmd -Automatic   (no BIOS)
powershell.exe -NoProfile -Command "if( ( Get-CimInstance -ClassName 'Win32_ComputerSystem' ).Manufacturer -notmatch '^(HP|Hewlett)' ) { exit 1 }"
if errorlevel 1 (
	echo This PC is not made by HP. Use the launcher in the folder for its manufacturer, or ..\Run-Updates.cmd.
	pause
	exit /b 1
)
call "%~dp0..\Run-Updates.cmd" -SkipWindowsUpdate %*
