<#
Autopilot mode, audit mode step: run by the answer file's auditUser pass as
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File <USB>\Tools\Autopilot-Capture.ps1
0. Finds its own USB from $PSScriptRoot.
1. Network and drivers: runs Updates\Update-Workstation.ps1 -Lab -SkipWindowsUpdate -RepoPath <temp dir> (add -WindowsUpdate
   to this script to drop -SkipWindowsUpdate). Lab mode is headless and never restarts; it waits up to 5 minutes for the
   network (continues without it), then runs the vendor driver step (no BIOS). A failure or timeout is logged and ignored.
   A pending restart is only logged: sysprep /oobe /shutdown finishes the installs at the next boot. The Wi-Fi profile
   that specialize imported stays in Windows for the end user's OOBE. The temp dir is deleted afterwards.
2. Runs Updates\Save-AutopilotHash.ps1 -NoMarker and checks it worked (exit code, and the hash file on the USB exists
   and is not empty). The hash goes to the USB only; it is never written to the PC and never printed or logged.
3. On success: deletes the Panther unattend files (so Reseal=Audit does not loop on every boot) and any Wifi.xml left on
   C:, then runs sysprep /oobe /shutdown /quiet.
4. On failure: does not run sysprep. Shows a message: run <USB>\Tools\Collect-AutopilotHash.cmd, then sysprep by hand.
Log: <USB>\drop\Logs\<serial>\autopilot-capture.log (no hash, never on C:).
#>
param( [switch] $WindowsUpdate )
$ErrorActionPreference = 'Stop';
$usb = ( Split-Path -Path $PSScriptRoot -Qualifier ) + '\';
$serial = 'unknown';
try { $serial = ( Get-CimInstance -ClassName 'Win32_BIOS' ).SerialNumber.Trim(); } catch { }
$folder = ( $serial -replace '[^A-Za-z0-9._-]', '_' ).Trim( '._' );
if( -not $folder -or $folder.Length -gt 64 ) { $folder = if( $env:COMPUTERNAME ) { $env:COMPUTERNAME } else { 'unknown' }; }
$logFile = Join-Path -Path $usb -ChildPath "drop\Logs\$folder\autopilot-capture.log";
function Write-Log( [string] $Message ) {
	try {
		New-Item -Path ( Split-Path -Path $logFile -Parent ) -ItemType 'Directory' -Force | Out-Null;
		Add-Content -LiteralPath $logFile -Value "$( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ) $Message" -Encoding 'ASCII';
	} catch { }
}
function Stop-WithMessage( [string] $Reason ) {
	Write-Log "FAILED: $Reason. Sysprep not run.";
	Write-Host '';
	Write-Host "AUTOPILOT CAPTURE FAILED: $Reason" -ForegroundColor 'Red';
	Write-Host "Sysprep was NOT run. Run $usb`Tools\Collect-AutopilotHash.cmd, then run sysprep by hand:";
	Write-Host '  C:\Windows\System32\Sysprep\sysprep.exe /oobe /shutdown';
	Write-Host 'Also delete C:\Windows\Panther\unattend*.xml first, or audit mode repeats on every boot.';
	exit 1;
}
Write-Log "Autopilot capture started (serial $serial).";
# Step 1: network wait and vendor drivers, through Update-Workstation.ps1 in lab mode (no window, no restart, no hash,
# no BIOS). Staged in a temp dir, not C:\it-repo. Never stops the run; the hash is what matters.
$uw = Join-Path -Path $PSScriptRoot -ChildPath 'Updates\Update-Workstation.ps1';
$stage = Join-Path -Path $env:WINDIR -ChildPath 'Temp\it-repo-audit';
try {
	if( -not ( Test-Path -LiteralPath $uw ) ) { throw 'Update-Workstation.ps1 not found on the USB'; }
	$uwArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$uw`" -Lab -RepoPath `"$stage`"";
	if( -not $WindowsUpdate ) { $uwArgs += ' -SkipWindowsUpdate'; }
	Write-Log "Running Update-Workstation.ps1 -Lab$( if( -not $WindowsUpdate ) { ' -SkipWindowsUpdate' } ) (network wait, vendor drivers).";
	Write-Host 'Installing drivers (waits up to 5 minutes for the network first). Please wait.';
	$proc = Start-Process -FilePath "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $uwArgs -WindowStyle 'Hidden' -PassThru;
	if( -not $proc.WaitForExit( 90 * 60 * 1000 ) ) { try { $proc.Kill(); } catch { } Write-Log 'WARN: driver step timed out after 90 minutes and was stopped.'; }
	else {
		switch( $proc.ExitCode ) {
			0 { Write-Log 'Driver step finished (exit 0).'; }
			3010 { Write-Log 'Driver step finished (exit 3010): a restart is pending; sysprep /shutdown completes the installs at the next boot.'; }
			default { Write-Log "WARN: driver step reported a problem (exit $( $proc.ExitCode )); continuing. See the Update log copied to the USB."; }
		}
	}
} catch {
	Write-Log "WARN: driver step error: $( $_.Exception.Message ). Continuing."
}
# Keep the driver logs on the USB (Save-LogsToUsb.ps1 never copies Wifi.xml, unattend or hash files), then drop the staging dir.
try { & ( Join-Path -Path $PSScriptRoot -ChildPath 'Updates\Save-LogsToUsb.ps1' ) -RepoPath $stage -UsbRoot $usb -Source 'Autopilot-Capture.ps1' | Out-Null; Write-Log 'Driver logs copied to the USB.'; }
catch { Write-Log "WARN: could not copy the driver logs: $( $_.Exception.Message )"; }
try { if( Test-Path -LiteralPath $stage ) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction 'Stop'; } }
catch { Write-Log "WARN: could not remove $stage ($( $_.Exception.Message ))."; }
try {
	$script = Join-Path -Path $PSScriptRoot -ChildPath 'Updates\Save-AutopilotHash.ps1';
	if( -not ( Test-Path -LiteralPath $script ) ) { Stop-WithMessage 'Save-AutopilotHash.ps1 not found on the USB'; }
	$out = @( & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $script -NoMarker 2>&1 );
	$code = $LASTEXITCODE;
	$line = ( $out | ForEach-Object { "$_" } | Where-Object { $_ -match '^Serial .* added to ' } | Select-Object -First 1 );
	Write-Log "Save-AutopilotHash.ps1 exit code $code.";
	if( $code -ne 0 ) { Stop-WithMessage "hash collection exited with code $code"; }
	$file = $null;
	if( $line -match ' added to (.+?) \(\d+ device' ) { $file = $Matches[1]; }
	if( -not $file ) { $file = Join-Path -Path $usb -ChildPath "Tools\Autopilot\AutopilotHashes-$( Get-Date -Format 'yyyy-MM-dd' ).csv"; }
	if( -not ( Test-Path -LiteralPath $file ) -or ( Get-Item -LiteralPath $file ).Length -eq 0 ) { Stop-WithMessage 'hash file missing or empty on the USB'; }
	Write-Log "Hash file present on the USB ($( Split-Path -Path $file -Leaf ))."; 
	if( $line ) { Write-Log $line; }
} catch {
	Stop-WithMessage "hash collection error: $( $_.Exception.Message )";
}
# Success: cleanup, then sysprep.
$paths = @( Get-ChildItem -Path "$env:WINDIR\Panther\unattend*.xml", "$env:WINDIR\System32\Sysprep\Panther\unattend*.xml" -ErrorAction 'SilentlyContinue' | ForEach-Object { $_.FullName } );
$paths += "$env:WINDIR\Setup\Scripts\Wifi.xml";
foreach( $p in $paths ) {
	if( Test-Path -LiteralPath $p ) {
		try { Remove-Item -LiteralPath $p -Force; Write-Log "Deleted $p."; }
		catch { Write-Log "WARN: could not delete $p ($( $_.Exception.Message ))."; }
	}
}
# The Panther unattend must be gone, or Reseal=Audit loops.
$left = @( Get-ChildItem -Path "$env:WINDIR\Panther\unattend*.xml", "$env:WINDIR\System32\Sysprep\Panther\unattend*.xml" -ErrorAction 'SilentlyContinue' );
if( $left.Count -gt 0 ) { Stop-WithMessage 'could not delete the Panther unattend file(s); sysprep would loop in audit mode'; }
Write-Log 'Running sysprep /oobe /shutdown /quiet.';
try { Start-Process -FilePath "$env:WINDIR\System32\Sysprep\sysprep.exe" -ArgumentList '/oobe', '/shutdown', '/quiet' -Wait; Write-Log 'sysprep returned.'; }
catch { Stop-WithMessage "sysprep did not start: $( $_.Exception.Message )"; }
