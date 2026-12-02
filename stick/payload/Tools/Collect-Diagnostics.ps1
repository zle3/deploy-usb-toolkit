<#
Collects troubleshooting logs from this PC into <USB>\drop\Logs\<serial>\collect\<yyyyMMdd-HHmmss>\ on the deploy USB.
Run as admin (Collect-Diagnostics.cmd elevates). The USB root is the parent of this script's folder (Tools\), not a fixed letter.
<serial> is Win32_BIOS SerialNumber made folder-safe; empty or placeholder serials use the computer name.
Collects (each item on its own; a missing or failing item is skipped and listed, the run never stops on one):
  Files: C:\it-repo\Logs, Panther setupact/setuperr, setupapi.dev.log, CBS.log, DISM.log, minidumps.
  Windows Update log, hotfix list, event logs (System, Application, Setup, Kernel-Power, last -Days days),
  system summary, problem devices, driver list, network summary, battery report.
Never collected: Autopilot hardware hash, Wi-Fi profiles or keys, Panther unattend*.xml (may hold passwords).
-OutRoot overrides the "<USB>\drop\Logs" base (for testing). -NoZip leaves the folder without a zip.
#>
[CmdletBinding()]
param(
	[string] $OutRoot,
	[int] $Days = 7,
	[switch] $NoZip
)
$ErrorActionPreference = 'Continue'
$collected = New-Object System.Collections.Generic.List[string]
$skipped   = New-Object System.Collections.Generic.List[string]

function Get-SafeName( [string] $s ) {
	$s = ( $s -replace '[^A-Za-z0-9._-]', '_' ).Trim( '_', '.', ' ' )
	if( $s.Length -gt 64 ) { $s = $s.Substring( 0, 64 ) }
	return $s
}

$bios = $null
try { $bios = Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop } catch { }
$serial = ''
if( $bios -and $bios.SerialNumber ) { $serial = Get-SafeName $bios.SerialNumber }
if( -not $serial -or $serial -match '^(0+|default_string|to_be_filled_by_o\.e\.m\.?|none|system_serial_number|not_applicable)$' ) { $serial = Get-SafeName $env:COMPUTERNAME }
if( -not $serial ) { $serial = 'unknown-pc' }

if( -not $OutRoot ) {
	$usb = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
	$OutRoot = Join-Path $usb 'drop\Logs'
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$dest  = Join-Path $OutRoot "$serial\collect\$stamp"
try { New-Item -ItemType Directory -Path $dest -Force -ErrorAction Stop | Out-Null }
catch { Write-Host "ERROR: cannot create $dest : $( $_.Exception.Message )"; exit 1 }

$isAdmin = ( [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent() ).IsInRole( [Security.Principal.WindowsBuiltInRole]::Administrator )
if( -not $isAdmin ) { Write-Host 'WARNING: not running as administrator; some items will be skipped.' }

# Run one collection item; record result, never throw.
function Invoke-Item2( [string] $Name, [scriptblock] $Block ) {
	try {
		$r = & $Block
		if( $r -eq $false ) { $script:skipped.Add( "$Name (not present)" ) } else { $script:collected.Add( $Name ) }
	} catch { $script:skipped.Add( "$Name ($( $_.Exception.Message.Trim() ))" ) }
}

# Copy a file with full sharing (open logs). Returns $false when the source is missing.
function Copy-One( [string] $Src, [string] $DstDir, [string] $DstName ) {
	if( -not ( Test-Path -LiteralPath $Src -PathType Leaf ) ) { return $false }
	New-Item -ItemType Directory -Path $DstDir -Force | Out-Null
	if( -not $DstName ) { $DstName = Split-Path -Leaf $Src }
	$dst = Join-Path $DstDir $DstName
	$in = $null; $out = $null
	try {
		$in  = [IO.File]::Open( $Src, 'Open', 'Read', 'ReadWrite,Delete' )
		$out = [IO.File]::Create( $dst )
		$in.CopyTo( $out )
	} finally { if( $in ) { $in.Dispose() }; if( $out ) { $out.Dispose() } }
	return $true
}

function Save-Text( [string] $Name, [scriptblock] $Block ) {
	$p = Join-Path $dest $Name
	& $Block 2>&1 | Out-String -Width 300 | Set-Content -LiteralPath $p -Encoding UTF8
	return $true
}

# --- Files ---
Invoke-Item2 'C:\it-repo\Logs' {
	$src = 'C:\it-repo\Logs'
	if( -not ( Test-Path -LiteralPath $src ) ) { return $false }
	$n = 0
	foreach( $f in Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue ) {
		if( $f.Name -match 'Autopilot|^unattend|^autounattend|^Wifi\.xml$' -or $f.Extension -in '.xml','.csv' ) { continue }
		$rel = $f.DirectoryName.Substring( $src.Length ).TrimStart( '\' )
		try { Copy-One $f.FullName ( Join-Path $dest ( Join-Path 'it-repo-Logs' $rel ) ) $null | Out-Null; $n++ } catch { }
	}
	return ( $n -gt 0 )
}
$win = $env:SystemRoot
$files = @(
	@{ N = 'Panther setupact.log';  S = "$win\Panther\setupact.log";  D = 'setup' },
	@{ N = 'Panther setuperr.log';  S = "$win\Panther\setuperr.log";  D = 'setup' },
	@{ N = 'setupapi.dev.log';      S = "$win\INF\setupapi.dev.log";  D = 'setup' },
	@{ N = 'setupapi.setup.log';    S = "$win\INF\setupapi.setup.log"; D = 'setup' },
	@{ N = 'CBS.log';               S = "$win\Logs\CBS\CBS.log";      D = 'servicing' },
	@{ N = 'DISM.log';              S = "$win\Logs\DISM\dism.log";    D = 'servicing' }
)
foreach( $e in $files ) {
	$e2 = $e
	Invoke-Item2 $e2.N { Copy-One $e2.S ( Join-Path $dest $e2.D ) $null }
}
Invoke-Item2 'Minidumps' {
	$d = "$env:SystemRoot\Minidump"
	if( -not ( Test-Path -LiteralPath $d ) ) { return $false }
	$n = 0
	foreach( $f in Get-ChildItem -LiteralPath $d -Filter '*.dmp' -File -ErrorAction SilentlyContinue ) { if( Copy-One $f.FullName ( Join-Path $dest 'minidump' ) $null ) { $n++ } }
	return ( $n -gt 0 )
}

# --- Windows Update ---
Invoke-Item2 'WindowsUpdate.log' {
	if( -not ( Get-Command Get-WindowsUpdateLog -ErrorAction SilentlyContinue ) ) { throw 'Get-WindowsUpdateLog not available' }
	$null = Get-WindowsUpdateLog -LogPath ( Join-Path $dest 'WindowsUpdate.log' ) -ErrorAction Stop
	return ( Test-Path -LiteralPath ( Join-Path $dest 'WindowsUpdate.log' ) )
}
Invoke-Item2 'Hotfix list' { Save-Text 'hotfixes.txt' { Get-HotFix | Sort-Object InstalledOn -Descending | Format-Table -AutoSize HotFixID, Description, InstalledOn, InstalledBy } }

# --- Event logs (wevtutil epl, last $Days days) ---
$ms = [int64]$Days * 86400000
$evtDir = Join-Path $dest 'events'
foreach( $c in @(
	@{ N = 'System'; C = 'System' }, @{ N = 'Application'; C = 'Application' }, @{ N = 'Setup'; C = 'Setup' },
	@{ N = 'Kernel-Power'; C = 'Microsoft-Windows-Kernel-Power/Thermal-Operational' },
	@{ N = 'Kernel-Power-System'; C = 'System'; Q = "*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and TimeCreated[timediff(@SystemTime) <= $ms]]]" } ) ) {
	$c2 = $c
	Invoke-Item2 "Event log $( $c2.N )" {
		New-Item -ItemType Directory -Path $evtDir -Force | Out-Null
		$out = Join-Path $evtDir "$( $c2.N ).evtx"
		$q = $c2.Q; if( -not $q ) { $q = "*[System[TimeCreated[timediff(@SystemTime) <= $ms]]]" }
		$null = & wevtutil.exe epl $c2.C $out "/q:$q" /ow:true 2>&1
		if( $LASTEXITCODE -ne 0 ) { Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue; throw "wevtutil exit $LASTEXITCODE" }
		return $true
	}
}

# --- System info ---
Invoke-Item2 'System summary' {
	Save-Text 'system.txt' {
		Get-CimInstance Win32_ComputerSystem | Format-List Manufacturer, Model, SystemType, TotalPhysicalMemory
		Get-CimInstance Win32_BIOS | Format-List Manufacturer, SMBIOSBIOSVersion, ReleaseDate, SerialNumber
		Get-CimInstance Win32_OperatingSystem | Format-List Caption, Version, BuildNumber, OSArchitecture, InstallDate, LastBootUpTime
		Get-CimInstance Win32_Processor | Format-List Name, NumberOfCores
		Get-CimInstance Win32_DiskDrive | Format-Table -AutoSize Model, MediaType, Size, Status
		Get-CimInstance Win32_LogicalDisk | Format-Table -AutoSize DeviceID, VolumeName, FileSystem, Size, FreeSpace
		"Computer name: $env:COMPUTERNAME"
	}
}
Invoke-Item2 'Problem devices' {
	if( -not ( Get-Command Get-PnpDevice -ErrorAction SilentlyContinue ) ) { throw 'Get-PnpDevice not available' }
	Save-Text 'problem-devices.txt' {
		$bad = @( Get-PnpDevice -ErrorAction Stop | Where-Object { $_.Status -ne 'OK' -and $_.Status -ne 'Unknown' -or $_.Problem -and $_.Problem -ne 'CM_PROB_NONE' } )
		"Devices with errors: $( $bad.Count )"
		$bad | ForEach-Object { '{0} | {1} | {2} | {3} | {4}' -f $_.Class, $_.FriendlyName, $_.Status, $_.Problem, $_.InstanceId }
	}
}
Invoke-Item2 'Driver list' { Save-Text 'drivers-pnputil.txt' { pnputil.exe /enum-drivers } }
Invoke-Item2 'Network summary' {
	Save-Text 'network.txt' {
		ipconfig.exe /all
		'==== netsh wlan show interfaces'
		netsh.exe wlan show interfaces
		'==== netsh wlan show drivers'
		netsh.exe wlan show drivers
	}
}
Invoke-Item2 'Battery report' {
	$p = Join-Path $dest 'battery-report.html'
	$null = & powercfg.exe /batteryreport /output $p 2>&1
	return ( Test-Path -LiteralPath $p )
}

# --- Zip ---
$zip = $null
if( -not $NoZip ) {
	if( Get-Command Compress-Archive -ErrorAction SilentlyContinue ) {
		try {
			$zip = "$dest.zip"
			Compress-Archive -Path "$dest\*" -DestinationPath $zip -Force -ErrorAction Stop
		} catch { $zip = $null; $skipped.Add( "Zip ($( $_.Exception.Message.Trim() ))" ) }
	} else { $skipped.Add( 'Zip (Compress-Archive not available; folder left as is)' ) }
}

Write-Host ''
Write-Host "Saved to: $dest"
if( $zip ) { Write-Host "Zip:      $zip" }
Write-Host "Collected ($( $collected.Count )): $( $collected -join ', ' )"
if( $skipped.Count ) { Write-Host "Skipped ($( $skipped.Count )):"; $skipped | ForEach-Object { Write-Host "  - $_" } } else { Write-Host 'Skipped: none' }
exit 0
