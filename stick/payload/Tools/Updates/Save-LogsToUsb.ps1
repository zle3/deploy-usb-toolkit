<#
Copies this PC's logs to <USB>\drop\Logs\<serial>\ on the deploy USB, so problems can be looked at later.
<serial> is Win32_BIOS SerialNumber, made safe for a folder name (letters, digits, '.', '-', '_'; anything else
becomes '_'); an empty or placeholder serial falls back to the computer name.
Copied (incremental: a file is copied only when it is new, or its size or time changed, so reruns add only new files):
  <RepoPath>\Logs\*                        -> <serial>\       (Update-*.log, Transcript-*, Summary-*, HPIA-*, ThinInstaller-*, DCU-*)
      Thin Installer copies every earlier Update_log_*.txt / *Installation.log into each new ThinInstaller-<time>\
      folder; a file with the same name and size already copied from another ThinInstaller-* folder is skipped.
  C:\Windows\Setup\Scripts\*.log, *.txt    -> <serial>\setup\Scripts\   (Specialize.log, FirstLogon.log)
  C:\Windows\Panther\setupact.log, setuperr.log, UnattendGC\setupact.log, setuperr.log -> <serial>\setup\Panther\
  <serial>\device.txt: serial, manufacturer, model, BIOS version, OS build, stick ID (<USB>\Tools\stick-id.txt, else
  'unknown'), last copy time (no user names, no hashes).
Never copied: Wifi.xml, unattend*.xml / autounattend*.xml, any .xml from Setup\Scripts or Panther, anything named
*Autopilot*, anything under a Tools\Autopilot folder, and any .xml or .csv whose text holds a Wi-Fi key, a password,
an autologon block or an Autopilot hardware hash.
The USB is found like Save-AutopilotHash.ps1 does it: a drive other than the system drive with
Tools\Updates\Update-Workstation.ps1. New-DeployStick.ps1 moves <serial>\ folders (they hold device.txt) to
the admin PC's records folder (device-logs\<serial>\).
Called by Update-Workstation.ps1 at the end of every run, and by <USB>\Tools\Collect-Logs.cmd (any PC, as admin).
Never throws. Returns one object: Status (OK, Skipped = no USB, Warning = some files failed), Detail, Target, Copied,
Bytes. With -Text, returns one line "<Status>: <Detail>" instead.
#>
[CmdletBinding()]
param(
	[string] $RepoPath = 'C:\it-repo',
	# Deploy USB root (E: or E:\). Default: found automatically.
	[string] $UsbRoot,
	[string] $SetupScripts = "$env:SystemRoot\Setup\Scripts",
	[string] $Panther = "$env:SystemRoot\Panther",
	# Default: Win32_BIOS SerialNumber (for tests).
	[string] $Serial,
	# Written to device.txt (what copied the logs).
	[string] $Source = 'Save-LogsToUsb.ps1',
	[switch] $Text
)
$ErrorActionPreference = 'Stop';
$ProgressPreference = 'SilentlyContinue';

# Folder name for a serial: letters, digits, '.', '-', '_' only, at most 64 characters. Empty or placeholder serials
# ("To be filled by O.E.M.", "Default string", "System Serial Number", "0") give $null.
function Get-SafeSerial( [string] $Value ) {
	$v = "$Value".Trim();
	if( -not $v -or $v -match '^(0+|none|n/?a|default string|to be filled by o\.?e\.?m\.?|system serial number|not specified|not applicable|chassis serial number)$' ) { return $null; }
	$v = ( $v -replace '[^A-Za-z0-9._-]', '_' ).Trim( '._' );
	if( $v.Length -gt 64 ) { $v = $v.Substring( 0, 64 ); }
	if( -not $v ) { return $null; }
	$v;
}
# True when a file must never leave the PC: Wi-Fi profile, answer files, Autopilot data, secrets in .xml/.csv.
function Test-LogExcluded( [System.IO.FileInfo] $File ) {
	$n = $File.Name;
	if( $n -match '(?i)^(wifi|unattend|autounattend).*\.xml$' -or $n -match '(?i)autopilot' -or $File.FullName -match '(?i)\\Tools\\Autopilot\\' ) { return $true; }
	if( $File.Extension -match '(?i)^\.(xml|csv)$' ) {
		try {
			$fs = [System.IO.File]::Open( $File.FullName, 'Open', 'Read', 'ReadWrite, Delete' );
			try { $buf = New-Object -TypeName 'byte[]' -ArgumentList ( [int] [math]::Min( [int64] $fs.Length, [int64] 4MB ) ); $got = $fs.Read( $buf, 0, $buf.Length ); }
			finally { $fs.Dispose(); }
			$t = [System.Text.Encoding]::UTF8.GetString( $buf, 0, $got ) + [System.Text.Encoding]::Unicode.GetString( $buf, 0, $got );
			if( $t -match '(?i)keyMaterial|<Password>|AdministratorPassword|<AutoLogon>|Hardware Hash|DeviceHardwareData' ) { return $true; }
		} catch { return $true; }
	}
	$false;
}
# Copy one file unless the target already has it (same size, time within FAT32's 2 s). Reads with full sharing, so
# files still open (the running transcript) are copied too. Returns 'copied' or 'same'; throws on error.
function Copy-LogFile( [System.IO.FileInfo] $From, [string] $To ) {
	$t = Get-Item -LiteralPath $To -Force -ErrorAction 'SilentlyContinue';
	if( $t -and $t.Length -eq $From.Length -and $From.LastWriteTimeUtc -le $t.LastWriteTimeUtc.AddSeconds( 2 ) ) { return 'same'; }
	$dir = Split-Path -Path $To -Parent;
	if( -not ( Test-Path -LiteralPath $dir ) ) { New-Item -Path $dir -ItemType 'Directory' -Force | Out-Null; }
	$in = [System.IO.File]::Open( $From.FullName, 'Open', 'Read', 'ReadWrite, Delete' );
	try { $out = [System.IO.File]::Create( $To ); try { $in.CopyTo( $out ); } finally { $out.Dispose(); } }
	finally { $in.Dispose(); }
	[System.IO.File]::SetLastWriteTimeUtc( $To, $From.LastWriteTimeUtc );
	'copied';
}
function Find-DeployUsb {
	Get-PSDrive -PSProvider 'FileSystem' | ForEach-Object { $_.Root } | Where-Object { $_ -ne "$env:SystemDrive\" -and ( Test-Path -LiteralPath ( Join-Path -Path $_ -ChildPath 'Tools\Updates\Update-Workstation.ps1' ) ) } | Select-Object -First 1;
}

$r = [pscustomobject] @{ Status = 'Warning'; Detail = ''; Target = ''; Copied = 0; Bytes = [int64] 0 };
try {
	$usb = if( $UsbRoot ) { $UsbRoot.TrimEnd( '\' ) + '\' } else { Find-DeployUsb };
	if( -not $usb -or -not ( Test-Path -LiteralPath $usb ) ) { $r.Status = 'Skipped'; $r.Detail = 'Deploy USB not plugged in. Plug it in and run <USB>\Tools\Collect-Logs.cmd to copy the logs later.'; }
	else {
		$bios = $null; $cs = $null; $csp = $null; $os = $null;
		try { $bios = Get-CimInstance -ClassName 'Win32_BIOS'; } catch {}
		try { $cs = Get-CimInstance -ClassName 'Win32_ComputerSystem'; } catch {}
		try { $csp = Get-CimInstance -ClassName 'Win32_ComputerSystemProduct'; } catch {}
		try { $os = Get-CimInstance -ClassName 'Win32_OperatingSystem'; } catch {}
		$rawSerial = if( $PSBoundParameters.ContainsKey( 'Serial' ) ) { $Serial } elseif( $bios ) { $bios.SerialNumber } else { '' };
		$folder = Get-SafeSerial $rawSerial;
		if( -not $folder ) { $folder = Get-SafeSerial $env:COMPUTERNAME; }
		if( -not $folder ) { $folder = 'unknown-serial'; }
		$target = Join-Path -Path $usb -ChildPath "drop\Logs\$folder";
		$r.Target = $target;
		New-Item -Path $target -ItemType 'Directory' -Force | Out-Null;
		if( -not ( Test-Path -LiteralPath $target -PathType 'Container' ) ) { throw "Could not create the folder $target."; }

		# Source file -> target path pairs.
		$jobs = New-Object -TypeName 'System.Collections.ArrayList';
		$logs = Join-Path -Path $RepoPath -ChildPath 'Logs';
		if( Test-Path -LiteralPath $logs ) {
			$root = ( Get-Item -LiteralPath $logs -Force ).FullName.TrimEnd( '\' );
			foreach( $f in @( Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction 'SilentlyContinue' | Sort-Object -Property 'FullName' ) ) {
				[void] $jobs.Add( @( $f, ( Join-Path -Path $target -ChildPath $f.FullName.Substring( $root.Length + 1 ) ) ) );
			}
		}
		if( Test-Path -LiteralPath $SetupScripts ) {
			foreach( $f in @( Get-ChildItem -LiteralPath $SetupScripts -File -Force -ErrorAction 'SilentlyContinue' | Where-Object { $_.Extension -match '(?i)^\.(log|txt)$' } ) ) {
				[void] $jobs.Add( @( $f, ( Join-Path -Path $target -ChildPath "setup\Scripts\$( $f.Name )" ) ) );
			}
		}
		foreach( $p in 'setupact.log', 'setuperr.log', 'UnattendGC\setupact.log', 'UnattendGC\setuperr.log' ) {
			$f = Get-Item -LiteralPath ( Join-Path -Path $Panther -ChildPath $p ) -Force -ErrorAction 'SilentlyContinue';
			if( $f -and -not $f.PSIsContainer ) { [void] $jobs.Add( @( $f, ( Join-Path -Path $target -ChildPath "setup\Panther\$p" ) ) ); }
		}

		# Thin Installer duplicates: name|size of Update_log_*.txt / *Installation.log already in a ThinInstaller-* folder.
		$dupRx = '(?i)^ThinInstaller-[^\\]+\\(Update_log_[^\\]+\.txt|[^\\]+Installation\.log)$';
		$seen = @{};
		foreach( $f in @( Get-ChildItem -LiteralPath $target -Directory -Filter 'ThinInstaller-*' -Force -ErrorAction 'SilentlyContinue' | Get-ChildItem -File -Force -ErrorAction 'SilentlyContinue' ) ) { $seen["$( $f.Name )|$( $f.Length )".ToLowerInvariant()] = $true; }

		$same = 0; $dups = 0; $excluded = 0; $failed = New-Object -TypeName 'System.Collections.ArrayList';
		foreach( $j in $jobs ) {
			$f = $j[0]; $to = $j[1];
			try {
				if( Test-LogExcluded $f ) { $excluded++; continue; }
				$rel = $to.Substring( $target.Length + 1 );
				if( $rel -match $dupRx ) {
					$k = "$( $f.Name )|$( $f.Length )".ToLowerInvariant();
					if( $seen[$k] -and -not ( Test-Path -LiteralPath $to ) ) { $dups++; continue; }
					$seen[$k] = $true;
				}
				if( ( Copy-LogFile $f $to ) -eq 'copied' ) { $r.Copied++; $r.Bytes += $f.Length; } else { $same++; }
			} catch { [void] $failed.Add( "$( $f.Name ): $( $_.Exception.Message )" ); }
		}

		# Deploy stick ID: <USB>\Tools\stick-id.txt (written by New-DeployStick.ps1), else 'unknown'.
		$stickId = '';
		try { $stickId = ( "$( Get-Content -LiteralPath ( Join-Path -Path $usb -ChildPath 'Tools\stick-id.txt' ) -TotalCount 1 -ErrorAction 'Stop' )" -replace '[^A-Za-z0-9._-]', '' ); } catch {}
		if( $stickId.Length -gt 16 ) { $stickId = $stickId.Substring( 0, 16 ); }
		if( -not $stickId ) { $stickId = 'unknown'; }
		$build = '';
		try { $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction 'Stop'; $build = "$( $cv.CurrentBuildNumber ).$( $cv.UBR ) ($( $cv.DisplayVersion ))"; } catch {}
		if( -not $build -and $os ) { $build = $os.Version; }
		$info = @(
			"Serial: $( "$rawSerial".Trim() )",
			"Folder: $folder",
			"Manufacturer: $( if( $cs ) { "$( $cs.Manufacturer )".Trim() } )",
			"Model: $( if( $cs ) { "$( $cs.Model )".Trim() } )$( if( $csp -and "$( $csp.Version )".Trim() ) { " ($( "$( $csp.Version )".Trim() ))" } )",
			"BIOS version: $( if( $bios ) { "$( $bios.SMBIOSBIOSVersion )".Trim() } )",
			"OS: $( if( $os ) { $os.Caption } ) build $build",
			"Computer name: $env:COMPUTERNAME",
			"Stick ID: $stickId",
			"Last copy: $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ) by $Source ($( $r.Copied ) file(s) copied, $( $failed.Count ) failed)"
		);
		try { Set-Content -LiteralPath ( Join-Path -Path $target -ChildPath 'device.txt' ) -Value $info -Encoding 'ASCII'; }
		catch { [void] $failed.Add( "device.txt: $( $_.Exception.Message )" ); }

		$r.Detail = '{0}: {1} file(s) copied ({2:n1} MB), {3} unchanged{4}{5}.' -f $target, $r.Copied, ( $r.Bytes / 1MB ), $same, $( if( $dups ) { ", $dups duplicate Thin Installer log(s) skipped" } ), $( if( $excluded ) { ", $excluded excluded (secrets)" } );
		if( $failed.Count ) { $r.Status = 'Warning'; $r.Detail += " $( $failed.Count ) failed (first: $( $failed[0] ))."; }
		else { $r.Status = 'OK'; }
	}
} catch {
	$r.Status = 'Warning'; $r.Detail = "Logs not copied: $( $_.Exception.Message )";
}
if( $Text ) { "$( $r.Status ): $( $r.Detail )"; } else { $r; }
