<#
Adds this PC's Windows Autopilot hardware hash to <USB>\Tools\Autopilot\AutopilotHashes-<yyyy-MM-dd>.csv on the deploy
USB (Intune import format, one file per collection date; an existing row for the same serial in that file is replaced).
The hash is never written to the PC. The only PC file is the marker <RepoPath>\AutopilotHash.saved (date, serial and USB
file name, no hash): it tells Update-Workstation.ps1 that a rerun without the USB is not an error. New-DeployStick.ps1 moves these files to the admin PC's records folder.
-NoMarker (unattended use, e.g. Autopilot-Capture.ps1): the PC marker is not written at all; the hash still goes to the USB only.
-UsbRoot <X:\>: the deploy USB to write to (default: the first drive with Tools\Updates\Update-Workstation.ps1).
Needs admin rights. Called by Update-Workstation.ps1 and by <USB>\Tools\Collect-AutopilotHash.cmd.
Import: Intune admin center > Devices > Enrollment > Windows Autopilot > Devices > Import.
Outputs one status line; throws if the USB is not plugged in or the hash cannot be read.
#>
param( [string] $RepoPath = 'C:\it-repo', [switch] $NoMarker, [string] $UsbRoot )
$ErrorActionPreference = 'Stop';
$header = 'Device Serial Number,Windows Product ID,Hardware Hash';
$usb = if( $UsbRoot ) { $UsbRoot } else { Get-PSDrive -PSProvider 'FileSystem' | ForEach-Object { $_.Root } | Where-Object { $_ -ne "$env:SystemDrive\" -and ( Test-Path -LiteralPath ( Join-Path -Path $_ -ChildPath 'Tools\Updates\Update-Workstation.ps1' ) ) } | Select-Object -First 1 };
if( -not $usb ) { throw 'Deploy USB not plugged in. Plug it in and run <USB>\Tools\Collect-AutopilotHash.cmd.'; }
$serial = "$( ( Get-CimInstance -ClassName 'Win32_BIOS' ).SerialNumber )".Trim() -replace ',', '';
if( -not $serial -or $serial -match '^(0+|none|n/?a|default string|to be filled by o\.?e\.?m\.?|system serial number|not specified|not applicable|chassis serial number)$' ) { throw "BIOS serial is empty or a placeholder ('$serial'); Intune needs a real serial."; }
$hash = ( Get-CimInstance -Namespace 'root/cimv2/mdm/dmmap' -ClassName 'MDM_DevDetail_Ext01' -Filter "InstanceID='Ext' AND ParentID='./DevDetail'" ).DeviceHardwareData;
if( -not $hash ) { throw 'MDM_DevDetail_Ext01 returned no DeviceHardwareData.'; }
$all = Join-Path -Path $usb -ChildPath "Tools\Autopilot\AutopilotHashes-$( Get-Date -Format 'yyyy-MM-dd' ).csv";
New-Item -Path ( Split-Path -Path $all -Parent ) -ItemType 'Directory' -Force | Out-Null;
$rows = @( if( Test-Path -LiteralPath $all ) { Get-Content -LiteralPath $all | Select-Object -Skip 1 | Where-Object { $_ -and $_.Split( ',' )[0] -ne $serial } } ) + "$serial,,$hash";
Set-Content -LiteralPath $all -Value ( @( $header ) + $rows ) -Encoding 'ASCII';
if( -not $NoMarker -and ( Test-Path -LiteralPath $RepoPath ) ) {
	try { Set-Content -LiteralPath ( Join-Path -Path $RepoPath -ChildPath 'AutopilotHash.saved' ) -Value "$( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ),$serial,$all" -Encoding 'ASCII'; }
	catch { Write-Warning "Could not write the AutopilotHash.saved marker: $( $_.Exception.Message )"; }
}
"Serial $serial added to $all ($( $rows.Count ) device(s) in that file).";
