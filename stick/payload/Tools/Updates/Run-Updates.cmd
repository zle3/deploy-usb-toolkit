@echo off
rem Post-deploy updates: vendor BIOS/drivers/firmware (HP, Lenovo, Dell) + Windows Update, with a progress window.
rem Double-click to run. Asks for admin rights (UAC). Copies the suite to C:\it-repo first; also works when run from there.
rem Extra arguments go to Update-Workstation.ps1, e.g.:  Run-Updates.cmd -Automatic   (no BIOS)
setlocal
rem fltmc only succeeds in an elevated prompt.
fltmc >nul 2>&1
if errorlevel 1 (
	if "%~1"=="" (
		powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
	) else (
		powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%*' -Verb RunAs"
	)
	exit /b
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Minimized -File "%~dp0Update-Workstation.ps1" %*
exit /b %errorlevel%
