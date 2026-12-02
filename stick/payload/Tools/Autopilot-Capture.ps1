<#
Autopilot mode: run by the answer file's last specialize command (as SYSTEM, before the first OOBE screen) as
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File <USB>\Tools\Autopilot-Capture.ps1
No audit mode, no sysprep, no drivers or updates: the network drivers are already in from WinPE, and everything else
comes from the RMM after enrollment.
1. Finds its own USB from $PSScriptRoot.
2. Deletes C:\Windows\Setup\Scripts\Wifi.xml if present (specialize has already imported the Wi-Fi profile from it).
3. Runs Updates\Save-AutopilotHash.ps1 -NoMarker -UsbRoot <this USB>, retrying while the hash provider is not ready,
   and checks the hash file on the USB exists and is not empty. The hash goes to the USB only; it is never written to
   the PC and never printed or logged.
4. Never fails setup: it always exits 0. Setup goes on to the first OOBE screen either way. On failure the log says so,
   and the technician collects the hash at OOBE instead: Shift+F10, then <USB>\Tools\Collect-AutopilotHash.cmd.
Log: <USB>\drop\Logs\<serial>\autopilot-capture.log (no hash, never on C:).
#>
$ErrorActionPreference = 'Stop';
$usb = ( Split-Path -Path $PSScriptRoot -Qualifier ) + '\';
# Folder name for the serial, same rule as Save-LogsToUsb.ps1: placeholders fall back to the computer name.
$serial = '';
try { $serial = "$( ( Get-CimInstance -ClassName 'Win32_BIOS' ).SerialNumber )".Trim(); } catch { }
$folder = $null;
if( $serial -and $serial -notmatch '^(0+|none|n/?a|default string|to be filled by o\.?e\.?m\.?|system serial number|not specified|not applicable|chassis serial number)$' ) {
	$folder = ( $serial -replace '[^A-Za-z0-9._-]', '_' ).Trim( '._' );
	if( $folder.Length -gt 64 ) { $folder = $folder.Substring( 0, 64 ); }
}
if( -not $folder ) { $folder = if( $env:COMPUTERNAME ) { $env:COMPUTERNAME } else { 'unknown-serial' }; }
$logFile = Join-Path -Path $usb -ChildPath "drop\Logs\$folder\autopilot-capture.log";
function Write-Log( [string] $Message ) {
	try {
		New-Item -Path ( Split-Path -Path $logFile -Parent ) -ItemType 'Directory' -Force | Out-Null;
		Add-Content -LiteralPath $logFile -Value "$( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ) $Message" -Encoding 'ASCII';
	} catch { }
	Write-Host $Message;
}
Write-Log 'Autopilot capture started (specialize, before OOBE).';
# The Wi-Fi profile is already in Windows; the plain-text copy has no further use.
$wifiXml = "$env:WINDIR\Setup\Scripts\Wifi.xml";
if( Test-Path -LiteralPath $wifiXml ) {
	try { Remove-Item -LiteralPath $wifiXml -Force; Write-Log "Deleted $wifiXml."; }
	catch { Write-Log "WARN: could not delete $wifiXml ($( $_.Exception.Message ))."; }
}
$ok = $false;
$script = Join-Path -Path $PSScriptRoot -ChildPath 'Updates\Save-AutopilotHash.ps1';
if( -not ( Test-Path -LiteralPath $script ) ) { Write-Log 'FAILED: Save-AutopilotHash.ps1 not found on the USB.'; }
else {
	# The MDM hash provider can lag behind the rest of WMI this early in setup: up to 6 tries, 20 seconds apart.
	for( $try = 1; $try -le 6 -and -not $ok; $try++ ) {
		try {
			$out = @( & "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $script -NoMarker -UsbRoot $usb 2>&1 | ForEach-Object { "$_" } );
			$code = $LASTEXITCODE;
			$line = $out | Where-Object { $_ -match '^Serial .* added to ' } | Select-Object -First 1;
			if( $code -eq 0 -and $line -match ' added to (.+?) \(\d+ device' -and ( Test-Path -LiteralPath $Matches[1] ) -and ( Get-Item -LiteralPath $Matches[1] ).Length -gt 0 ) {
				$ok = $true;
				Write-Log "OK on try ${try}: hash saved to the USB ($( Split-Path -Path $Matches[1] -Leaf ))."
			} else {
				$why = ( $out | Where-Object { $_ } | Select-Object -Last 1 );
				Write-Log "Try ${try}: no hash yet (exit $code; $why).";
			}
		} catch { Write-Log "Try ${try}: error $( $_.Exception.Message.TrimEnd( '.' ) )."; }
		if( -not $ok -and $try -lt 6 ) { Start-Sleep -Seconds 20; }
	}
}
if( $ok ) { Write-Log 'Done. Setup continues to the first OOBE screen. Turn the PC off there and remove the stick.'; }
else { Write-Log 'FAILED: no hash saved. At the first OOBE screen press Shift+F10 and run <USB>\Tools\Collect-AutopilotHash.cmd.'; }
exit 0;
