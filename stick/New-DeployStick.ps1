<#
Builds or refreshes a deploy USB. One script for every stick change:

  New stick or new Windows release (wipes the stick, admin):
    powershell -ExecutionPolicy Bypass -File New-DeployStick.ps1 -Serial <USB disk serial> -IsoPath <Win11.iso>
  Script/tool changes only (no wipe, no admin needed):
    powershell -ExecutionPolicy Bypass -File New-DeployStick.ps1 -Serial <USB disk serial>

Find the serial with: Get-Disk | ft Number, FriendlyName, SerialNumber, BusType, Size

The ISO goes on unmodified (all editions, no added drivers), with one exception FAT32 forces: an install.wim of 4 GB
or more is split into 3800 MB install*.swm parts (all editions kept; pe.cmd reads .swm). The split is cached in
image-cache\<ISO name>, so further sticks from the same ISO skip it.
payload\ (autounattend.xml, Tools\, $WinPEDriver$\) is copied on top; pe.cmd loads $WinPEDriver$ in WinPE and adds it
to the installed Windows, so those drivers are always installed. The stick is one FAT32 partition labelled DEPLOY-<id>, so Secure
Boot PCs boot it with the Microsoft-signed Windows boot manager.
Every run (before any wipe) moves the stick's device records to ..\device-records\<yyyy-MM-dd>\ (next to this script's folder):
Tools\SerialNumbers.csv and Tools\NetHardware.csv rows by their Date, Tools\Autopilot\AutopilotHashes-<date>.csv by file
date. Rows from several sticks or runs are merged into that date's SerialNumbers.csv / NetHardware.csv / AutopilotHashes.csv
(duplicates dropped; a later hash
for the same serial replaces the earlier one). Stick files are deleted only after their rows are verified in place.
Every run also moves the PC log folders drop\Logs\<serial>\ (written by Save-LogsToUsb.ps1 and Save-PeLogs.vbs; each
holds a device.txt) to ..\device-logs\<serial>\ (next to this script's folder), merged, each file SHA-256-checked before the
stick copy is deleted. Loose files in drop\Logs (manual copies), folders without device.txt and the rest of drop\
are never touched; drop\ is not a payload folder, so the stale-file cleanup never looks at it.
Every copied file is hash-checked.
Stick IDs: every stick needs a numeric ID in site\site.ini (per install, never packaged), section [sticks], one line
<id> = <disk serial> (ID 1-9999). Serials listed under [excluded-sticks] (<name> = <disk serial>) are refused before
anything is touched. Every run sets the volume label to DEPLOY-<id> and writes Tools\stick-id.txt (just the ID), which
the WinPE and Windows log scripts record per device.
Deploy mode: -Mode domain|autopilot picks which answer file becomes autounattend.xml on the stick root (payload\autounattend.xml
= domain, payload\autounattend-autopilot.xml = autopilot; neither is copied as-is). Without -Mode, site.ini section
[stick-modes] gives the stick's default, one line <stick ID or disk serial> = domain|autopilot; no entry means domain.
Tools\deploy-mode.txt on the stick holds the mode. A missing autopilot file stops the run before anything is written.
#>
param(
  [Parameter( Mandatory )] [string] $Serial,
  [string] $IsoPath,
  [ValidateSet( 'domain', 'autopilot' )] [string] $Mode
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$payload = Join-Path -Path $here -ChildPath 'payload'
# pe.cmd applies this edition by name.
$edition = 'Windows 11 Pro'
$records = Join-Path -Path ( Split-Path -Path $here -Parent ) -ChildPath 'device-records'
$deviceLogs = Join-Path -Path ( Split-Path -Path $here -Parent ) -ChildPath 'device-logs'
$siteIni = Join-Path -Path $here -ChildPath 'site\site.ini'
Start-Transcript -Path ( Join-Path -Path $here -ChildPath 'New-DeployStick.log' ) -Force
# Serials compare without spaces or control characters (some sticks pad theirs, e.g. a 10-digit serial + 0x06 0x18).
function Get-CleanSerial( [string] $Value ) { ( "$Value" -replace '[\x00-\x20]', '' ).ToUpperInvariant() }
# Reads site.ini: [sticks] <id> = <disk serial>, [excluded-sticks] <name> = <disk serial>.
# [stick-modes] <stick ID or disk serial> = domain|autopilot.
# Returns @{ Ids = @{ clean serial = id }; Excluded = @( clean serials ); Modes = @{ clean serial or ID = mode } }.
function Get-StickConfig {
  if( -not ( Test-Path -LiteralPath $siteIni -PathType 'Leaf' ) ) { throw "Missing $siteIni. Add a [sticks] section with one line <id> = <disk serial> per stick." }
  $ids = @{}; $seen = @{}; $excluded = @(); $modes = @{}; $sec = ''
  foreach( $line in @( Get-Content -LiteralPath $siteIni ) ) {
    $t = $line.Trim()
    if( $t -match '^\[(.+)\]$' ) { $sec = $Matches[1].Trim().ToLowerInvariant(); continue }
    if( -not $t -or $t -match '^[;#]' -or $t -notmatch '^([^=]+?)\s*=\s*(.*)$' ) { continue }
    $k = $Matches[1].Trim(); $v = Get-CleanSerial $Matches[2]
    if( $sec -eq 'stick-modes' ) {
      $m = $v.ToLowerInvariant()
      if( $m -ne 'domain' -and $m -ne 'autopilot' ) { throw "$siteIni [stick-modes]: '$k' must be domain or autopilot." }
      $mk = if( $k -match '^0*([1-9]\d{0,3})$' ) { $Matches[1] } else { Get-CleanSerial $k }
      $modes[$mk] = $m; continue
    }
    if( $sec -eq 'excluded-sticks' ) { if( $v ) { $excluded += $v }; continue }
    if( $sec -ne 'sticks' ) { continue }
    if( $k -notmatch '^0*([1-9]\d{0,3})$' ) { throw "$siteIni [sticks]: '$k' is not a stick ID (1-9999). Use <id> = <disk serial>." }
    $id = $Matches[1]
    if( -not $v ) { throw "$siteIni [sticks]: ID $id has no disk serial." }
    if( $seen.ContainsKey( $id ) ) { throw "$siteIni [sticks]: ID $id is listed twice." }
    if( $ids.ContainsKey( $v ) ) { throw "$siteIni [sticks]: serial $v has two IDs ($( $ids[$v] ) and $id)." }
    $seen[$id] = $true; $ids[$v] = $id
  }
  @{ Ids = $ids; Excluded = $excluded; Modes = $modes }
}
# Sets the FAT32 volume label (non-destructive). Set-Volume needs admin; the shell rename is the fallback.
function Set-StickLabel( [string] $Letter, [string] $Label ) {
  $cur = ( Get-Volume -DriveLetter $Letter ).FileSystemLabel
  if( $cur -ceq $Label ) { return "Volume label: $Label (unchanged)" }
  try { Set-Volume -DriveLetter $Letter -NewFileSystemLabel $Label -ErrorAction 'Stop' }
  catch { try { ( New-Object -ComObject 'Shell.Application' ).NameSpace( "${Letter}:\" ).Self.Name = $Label; Start-Sleep -Seconds 2 } catch {} }
  $now = ( Get-Volume -DriveLetter $Letter ).FileSystemLabel
  if( $now -ceq $Label ) { "Volume label: '$cur' -> $Label" } else { "WARNING: volume label is '$now', not $Label. Rerun as admin or rename the drive by hand." }
}
# SHA256 of each file, with a progress bar by bytes read. Returns @{ relative path = hash } (or $null for a missing file).
function Get-Hashes( [string] $Root, [string[]] $Rel, [string] $What ) {
  $h = @{}; $files = @( $Rel | ForEach-Object { Get-Item -LiteralPath "$Root\$_" -Force -ErrorAction 'SilentlyContinue' } )
  $total = [math]::Max( [double] 1, [double] ( $files | Measure-Object -Property Length -Sum ).Sum ); $done = 0  # [double] 1: a bare 1 makes PS 5.1 pick Max(Int32,Int32), which throws above 2 GB
  foreach( $r in $Rel ) {
    $f = Get-Item -LiteralPath "$Root\$r" -Force -ErrorAction 'SilentlyContinue'
    Write-Progress -Activity $What -Status ( '{0:n2} of {1:n2} GB' -f ( $done / 1GB ), ( $total / 1GB ) ) -CurrentOperation $r -PercentComplete ( [math]::Min( 100, $done * 100 / $total ) )
    $h[$r] = if( $f ) { ( Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256 ).Hash; $done += $f.Length }
  }
  Write-Progress -Activity $What -Completed
  $h
}
function Get-RelHashes( [string] $Root ) {
  # System Volume Information is access-denied even to admins; skip it before recursing.
  $top = @( Get-ChildItem -LiteralPath $Root -Force | Where-Object { $_.Name -ne 'System Volume Information' } )
  $rel = @( @( $top | Where-Object { -not $_.PSIsContainer } ) + @( $top | Where-Object { $_.PSIsContainer } | Get-ChildItem -Recurse -Force ) | Where-Object { -not $_.PSIsContainer } | ForEach-Object { $_.FullName.Substring( $Root.TrimEnd( '\' ).Length ).TrimStart( '\' ) } )
  Get-Hashes $Root $rel "Hashing $Root"
}
# Hashes only the expected files under $Root; other files (stick data) are ignored.
function Compare-Hashes( $Expected, [string] $Root, [string] $What ) {
  $actual = Get-Hashes $Root @( $Expected.Keys ) $What
  $bad = @( $Expected.Keys | Where-Object { $actual[$_] -ne $Expected[$_] } )
  if( $bad.Count ) { $bad | ForEach-Object { "MISMATCH: $_" }; throw "$What failed: $( $bad.Count ) file(s) differ." }
  "${What}: $( $Expected.Count ) files match."
}
# robocopy with a progress bar. The total is exact (robocopy /L lists what it will copy). Progress is the larger of the
# bytes of files robocopy has finished (its log) and the growth of the target volume's used space (covers the file in
# flight, e.g. one 3.8 GB .swm part). Returns robocopy's exit code.
function Copy-WithProgress( [string] $From, [string] $To, [string] $What, [string[]] $Extra = @() ) {
  $fileLine = '^\t[^\t]*\t+\s*(\d+)\t(.+)$'
  # /XX: files only on the target (e.g. the ISO files when refreshing the payload) are not listed or touched.
  $opts = @( '/R:1', '/W:1', '/NP', '/NDL', '/NJH', '/NJS', '/BYTES', '/FP', '/XX' ) + $Extra
  $total = 0
  foreach( $line in ( & robocopy.exe $From $To @opts /L ) ) { if( $line -match $fileLine ) { $total += [int64] $Matches[1] } }
  $log = [System.IO.Path]::GetTempFileName()
  $q = { if( $args[0] -match '\s' ) { '"' + $args[0].TrimEnd( '\' ) + '"' } else { $args[0] } }
  $vol = { $v = Get-Volume -DriveLetter $To.Substring( 0, 1 ); $v.Size - $v.SizeRemaining }
  $used0 = & $vol; $started = [datetime]::Now
  $p = Start-Process -FilePath 'robocopy.exe' -ArgumentList ( @( ( & $q $From ), ( & $q $To ) ) + @( $opts | ForEach-Object { & $q $_ } ) + "/LOG:$log" ) -NoNewWindow -PassThru -RedirectStandardOutput "$log.out"
  $handle = $p.Handle  # keeps ExitCode readable after exit
  while( -not $p.WaitForExit( 1000 ) ) {
    # robocopy logs each file as it starts it: all but the last logged file are finished.
    $lines = @( Get-Content -LiteralPath $log -ErrorAction 'SilentlyContinue' | Where-Object { $_ -match $fileLine } )
    $cur = if( $lines.Count ) { $lines[-1] -replace $fileLine, '$2' } else { '' }
    $finished = ( $lines | Select-Object -SkipLast 1 | ForEach-Object { [int64] ( $_ -replace $fileLine, '$1' ) } | Measure-Object -Sum ).Sum
    $done = [math]::Min( $total, [math]::Max( [int64] $finished, ( & $vol ) - $used0 ) )
    $sec = ( [datetime]::Now - $started ).TotalSeconds; $rate = $done / [math]::Max( 1, $sec )
    $eta = if( $rate -gt 0 -and $total -gt $done ) { [timespan]::FromSeconds( ( $total - $done ) / $rate ).ToString( 'hh\:mm\:ss' ) } else { '--:--:--' }
    Write-Progress -Activity $What -Status ( '{0:n2} of {1:n2} GB   {2:n1} MB/s   {3} left' -f ( $done / 1GB ), ( $total / 1GB ), ( $rate / 1MB ), $eta ) -CurrentOperation $cur -PercentComplete ( [math]::Min( 99, $done * 100 / [math]::Max( [int64] 1, [int64] $total ) ) )
  }
  Write-Progress -Activity $What -Completed
  $code = $p.ExitCode
  if( $code -ge 8 ) { Get-Content -LiteralPath $log | Where-Object { $_ -match 'ERROR' } | ForEach-Object { "  $_" } }
  Remove-Item -LiteralPath $log, "$log.out" -ErrorAction 'SilentlyContinue'
  '{0}: {1:n2} GB in {2:hh\:mm\:ss}, robocopy exit {3}' -f $What, ( $total / 1GB ), ( [datetime]::Now - $started ), $code
  $script:rc = $code
}
function Get-Stick {
  $usb = @( Get-Disk | Where-Object { $_.BusType -eq 'USB' } )
  # Some sticks pad the serial with spaces or control characters (seen: a 10-digit serial + 0x06 0x18).
  $d = @( $usb | Where-Object { $_.SerialNumber -and ( $_.SerialNumber -replace '[\x00-\x20]', '' ) -eq ( $Serial -replace '[\x00-\x20]', '' ) } )
  if( $d.Count -ne 1 ) {
    $usb | Format-Table Number, FriendlyName, SerialNumber, @{ n = 'GB'; e = { [math]::Round( $_.Size / 1GB, 1 ) } } -AutoSize | Out-String | Write-Host
    throw "Expected exactly one USB disk with serial $Serial, found $( $d.Count ). USB disks are listed above."
  }
  if( $d[0].IsBoot -or $d[0].IsSystem ) { throw "Disk $( $d[0].Number ) is a boot/system disk. Stopping." }
  $d[0]
}
# Move a dated CSV log (Tools\<Name>) from the stick at $Root into $records\<date>\<Name>, merging rows, duplicates dropped.
function Move-DatedCsv( [string] $Root, [string] $Name, [string[]] $Cols, [string] $What ) {
  $key = { $r = $_; ( $Cols | ForEach-Object { $r.$_ } ) -join '|' }
  $csv = "$Root\Tools\$Name"
  if( Test-Path -LiteralPath $csv ) {
    $rows = @( Import-Csv -LiteralPath $csv )
    foreach( $g in ( $rows | Group-Object -Property { if( $_.Date -match '^\d{4}-\d{2}-\d{2}' ) { $Matches[0] } else { 'undated' } } ) ) {
      $out = Join-Path -Path $records -ChildPath "$( $g.Name )\$Name"
      New-Item -Path ( Split-Path -Path $out -Parent ) -ItemType Directory -Force | Out-Null
      $all = @( if( Test-Path -LiteralPath $out ) { Import-Csv -LiteralPath $out } ) + $g.Group
      $all | Group-Object -Property $key | ForEach-Object { $_.Group[0] } | Sort-Object -Property Date | Select-Object -Property $Cols | Export-Csv -LiteralPath $out -NoTypeInformation -Encoding UTF8
      $have = @( Import-Csv -LiteralPath $out | ForEach-Object $key )
      if( @( $g.Group | ForEach-Object $key | Where-Object { $have -notcontains $_ } ).Count ) { throw "$What rows for $( $g.Name ) did not reach $out. Stick file kept." }
      "${What}: $( $g.Count ) row(s) -> $out"
    }
    Remove-Item -LiteralPath $csv
  }
}
# Move the serial log, network hardware log and Autopilot hashes from the stick at $Root into $records, one folder per date.
function Move-StickRecords( [string] $Root ) {
  Move-DatedCsv $Root 'SerialNumbers.csv' @( 'Date', 'ComputerName', 'Manufacturer', 'Model', 'SerialNumber' ) 'Serial log'
  Move-DatedCsv $Root 'NetHardware.csv' @( 'Date', 'SerialNumber', 'Manufacturer', 'Model', 'Kind', 'Name', 'HardwareID', 'Driver', 'AllHardwareIDs' ) 'Network hardware'
  $header = 'Device Serial Number,Windows Product ID,Hardware Hash'
  foreach( $f in @( Get-ChildItem -LiteralPath "$Root\Tools\Autopilot" -Filter '*.csv' -File -ErrorAction 'SilentlyContinue' ) ) {
    $date = if( $f.Name -match '\d{4}-\d{2}-\d{2}' ) { $Matches[0] } else { $f.LastWriteTime.ToString( 'yyyy-MM-dd' ) }
    $new = @( Get-Content -LiteralPath $f.FullName | Select-Object -Skip 1 | Where-Object { $_.Trim() } )
    $out = Join-Path -Path $records -ChildPath "$date\AutopilotHashes.csv"
    New-Item -Path ( Split-Path -Path $out -Parent ) -ItemType Directory -Force | Out-Null
    $serials = @( $new | ForEach-Object { $_.Split( ',' )[0] } )
    $old = @( if( Test-Path -LiteralPath $out ) { Get-Content -LiteralPath $out | Select-Object -Skip 1 | Where-Object { $_.Trim() -and $serials -notcontains $_.Split( ',' )[0] } } )
    Set-Content -LiteralPath $out -Value ( @( $header ) + $old + $new ) -Encoding 'ASCII'
    $have = @( Get-Content -LiteralPath $out )
    if( @( $new | Where-Object { $have -notcontains $_ } ).Count ) { throw "Autopilot rows from $( $f.Name ) did not reach $out. Stick file kept." }
    "Autopilot hashes: $( $new.Count ) device(s) -> $out"
    Remove-Item -LiteralPath $f.FullName
  }
  if( ( Test-Path -LiteralPath "$Root\Tools\Autopilot" ) -and -not ( Get-ChildItem -LiteralPath "$Root\Tools\Autopilot" -Force ) ) { Remove-Item -LiteralPath "$Root\Tools\Autopilot" }
}
# Move the PC log folders <Root>\drop\Logs\<serial>\ (only folders holding device.txt) into $Dest\<serial>\. Merge:
# a file already there with the same SHA-256 is not copied again; a different stick file replaces the PC copy when it
# is as new or newer (logs grow), else it is kept beside it as <name>.stick-<time><ext>. Each stick file is deleted only
# after the PC copy's SHA-256 matches it; then empty folders under that <serial>\ folder (and the folder itself) go.
# Never touches loose files in drop\Logs, other folders, drop\Logs or drop\ itself. A file that fails is kept on the
# stick with a WARNING line; $script:logsKept counts them (a rebuild with -IsoPath then refuses to wipe).
function Move-StickLogs( [string] $Root, [string] $Dest = $deviceLogs ) {
  $script:logsKept = 0
  $logs = Join-Path -Path $Root -ChildPath 'drop\Logs'
  foreach( $dir in @( Get-ChildItem -LiteralPath $logs -Directory -Force -ErrorAction 'SilentlyContinue' | Where-Object { Test-Path -LiteralPath ( Join-Path -Path $_.FullName -ChildPath 'device.txt' ) -PathType 'Leaf' } ) ) {
    $to = Join-Path -Path $Dest -ChildPath $dir.Name
    $n = 0; $same = 0; $bytes = [int64] 0; $kept = 0
    foreach( $f in @( Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Force ) ) {
      try {
        $out = Join-Path -Path $to -ChildPath $f.FullName.Substring( $dir.FullName.Length + 1 )
        $h = ( Get-FileHash -LiteralPath $f.FullName -Algorithm 'SHA256' ).Hash
        $o = Get-Item -LiteralPath $out -Force -ErrorAction 'SilentlyContinue'
        if( $o -and ( Get-FileHash -LiteralPath $out -Algorithm 'SHA256' ).Hash -ne $h -and $f.LastWriteTimeUtc -lt $o.LastWriteTimeUtc ) {
          $out = Join-Path -Path ( Split-Path -Path $out -Parent ) -ChildPath ( '{0}.stick-{1:yyyyMMdd-HHmmss}{2}' -f $f.BaseName, $f.LastWriteTime, $f.Extension )
        }
        if( ( Test-Path -LiteralPath $out ) -and ( Get-FileHash -LiteralPath $out -Algorithm 'SHA256' ).Hash -eq $h ) { $same++ }
        else {
          New-Item -Path ( Split-Path -Path $out -Parent ) -ItemType 'Directory' -Force | Out-Null
          Copy-Item -LiteralPath $f.FullName -Destination $out -Force
          if( ( Get-FileHash -LiteralPath $out -Algorithm 'SHA256' ).Hash -ne $h ) { throw "copy of $( $f.FullName ) does not match its SHA-256" }
          $n++; $bytes += $f.Length
        }
        Remove-Item -LiteralPath $f.FullName -Force
      } catch { $kept++; "WARNING: device logs: kept $( $f.FullName ) on the stick: $( $_.Exception.Message )" }
    }
    @( Get-ChildItem -LiteralPath $dir.FullName -Recurse -Directory -Force ) + @( $dir ) | Sort-Object -Property { $_.FullName.Length } -Descending | Where-Object { -not ( Get-ChildItem -LiteralPath $_.FullName -Force ) } | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
    $script:logsKept += $kept
    'Device logs {0}: {1} file(s) copied ({2:n1} MB), {3} already there -> {4}{5}' -f $dir.Name, $n, ( $bytes / 1MB ), $same, $to, $( if( $kept ) { "; $kept kept on the stick" } )
  }
}
$iso = $null
$logsKept = 0
try {
  if( -not ( Test-Path -LiteralPath "$payload\autounattend.xml" ) ) { throw "Payload missing: $payload\autounattend.xml" }
  # Protected-PC guard (pe.cmd never images a PC on Tools\Protected-PCs.txt). Refuse to build a stick without it,
  # before any wipe or copy: no list or no entries, or an answer file without the Check-Protected.vbs step.
  $protList = "$payload\Tools\Protected-PCs.txt"
  if( -not ( Test-Path -LiteralPath $protList -PathType 'Leaf' ) ) { throw "Payload missing: $protList (protected-PC list; the stick would refuse to image every PC)." }
  $protEntries = @( Get-Content -LiteralPath $protList | ForEach-Object { ( $_ -replace '\s', '' ) } | Where-Object { $_ -and -not $_.StartsWith( '#' ) -and $_ -ne 'UUID=' } )
  if( -not $protEntries.Count ) { throw "$protList has no entries. Add at least one serial or UUID= line." }
  if( -not ( Test-Path -LiteralPath "$payload\Tools\Check-Protected.vbs" -PathType 'Leaf' ) ) { throw "Payload missing: $payload\Tools\Check-Protected.vbs" }
  if( -not ( Select-String -LiteralPath "$payload\autounattend.xml" -SimpleMatch -Pattern 'Check-Protected.vbs' -Quiet ) ) { throw "$payload\autounattend.xml has no Check-Protected.vbs step. Regenerate it with build-autounattend.py." }
  "Protected PCs: $( $protEntries.Count ) entr$( if( $protEntries.Count -eq 1 ) { 'y' } else { 'ies' } ) in $protList"
  # Stick ID and exclusions (site.ini), before the disk is touched.
  $cfg = Get-StickConfig
  $clean = Get-CleanSerial $Serial
  if( $cfg.Excluded -contains $clean ) { throw "Serial $Serial is listed under [excluded-sticks] in $siteIni. This stick is never touched." }
  $stickId = $cfg.Ids[$clean]
  if( -not $stickId ) {
    $next = 1; while( @( $cfg.Ids.Values ) -contains "$next" ) { $next++ }
    throw "Disk serial $Serial has no stick ID. Add the line '$next = $clean' (any unused ID 1-9999) under [sticks] in $siteIni, then run again."
  }
  $label = "DEPLOY-$stickId"
  # Deploy mode: -Mode, else the [stick-modes] entry for this stick (serial first, then ID), else domain.
  $modeSrc = 'default'
  if( $Mode ) { $modeSrc = '-Mode' }
  elseif( $cfg.Modes.ContainsKey( $clean ) ) { $Mode = $cfg.Modes[$clean]; $modeSrc = 'site.ini [stick-modes]' }
  elseif( $cfg.Modes.ContainsKey( "$stickId" ) ) { $Mode = $cfg.Modes["$stickId"]; $modeSrc = 'site.ini [stick-modes]' }
  else { $Mode = 'domain' }
  $answerSrc = if( $Mode -eq 'autopilot' ) { "$payload\autounattend-autopilot.xml" } else { "$payload\autounattend.xml" }
  if( -not ( Test-Path -LiteralPath $answerSrc -PathType 'Leaf' ) ) { throw "Mode $Mode needs $answerSrc, which is missing. Regenerate the answer files. Nothing was written." }
  if( -not ( Select-String -LiteralPath $answerSrc -SimpleMatch -Pattern 'Check-Protected.vbs' -Quiet ) ) { throw "$answerSrc has no Check-Protected.vbs step. Regenerate it with build-autounattend.py." }
  "Deploy mode: $Mode ($modeSrc)"
  $d = Get-Stick
  if( $cfg.Excluded -contains ( Get-CleanSerial $d.SerialNumber ) ) { throw "Disk $( $d.Number ) is an excluded stick. Stopping." }
  "Target: disk $( $d.Number )  $( $d.FriendlyName )  $( [math]::Round( $d.Size / 1GB, 1 ) ) GB  serial $Serial  stick ID $stickId ($label)"
  $L = @( Get-Partition -DiskNumber $d.Number -ErrorAction 'SilentlyContinue' | Where-Object { $_.DriveLetter } )[0].DriveLetter
  $expected = @{}
  if( $L ) { 'Moving device records off the stick'; Move-StickRecords "${L}:"; Move-StickLogs "${L}:" }

  if( $IsoPath ) {
    if( -not ( [Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent() ).IsInRole( 'Administrators' ) ) { throw 'Rebuilding from an ISO wipes the stick: run from an administrator PowerShell.' }
    if( $logsKept ) { throw "$logsKept device log file(s) could not be moved off the stick (WARNING lines above). Not wiping." }
    $isoFile = Get-Item -LiteralPath $IsoPath

    '1. Checking the ISO'
    $iso = Mount-DiskImage -ImagePath $isoFile.FullName -PassThru
    $src = "$( ( $iso | Get-Volume ).DriveLetter ):\"
    $img = @( 'sources\install.wim', 'sources\install.esd' | ForEach-Object { Join-Path -Path $src -ChildPath $_ } | Where-Object { Test-Path -LiteralPath $_ } )[0]
    if( -not $img ) { throw "No sources\install.wim or install.esd in $( $isoFile.Name )." }
    $pro = Get-WindowsImage -ImagePath $img | Where-Object { $_.ImageName -eq $edition }
    if( -not $pro ) { throw "$( $isoFile.Name ) has no '$edition' edition, which autounattend.xml installs." }
    "ISO: $( $isoFile.Name )  $edition $( ( Get-WindowsImage -ImagePath $img -Index $pro.ImageIndex ).Version )"
    $split = ( Get-Item -LiteralPath $img ).Length -ge 4GB
    if( $split -and $img -like '*.esd' ) { throw 'install.esd is 4 GB or larger and cannot be split for FAT32. Use a Microsoft ISO with install.wim.' }

    $cache = Join-Path -Path $here -ChildPath "image-cache\$( $isoFile.BaseName )"
    if( $split ) {
      '2. Splitting install.wim into 3800 MB parts (FAT32 limit)'
      $stamp = "$( $isoFile.Length ) $( $isoFile.LastWriteTimeUtc.Ticks )"
      $ready = Join-Path -Path $cache -ChildPath 'ready.txt'
      if( ( Test-Path -LiteralPath $ready ) -and ( Get-Content -LiteralPath $ready -Raw ).Trim() -eq $stamp ) { "Using cached split in $cache" }
      else {
        if( Test-Path -LiteralPath $cache ) { Remove-Item -LiteralPath $cache -Recurse -Force }
        New-Item -Path "$cache\sources" -ItemType Directory -Force | Out-Null
        dism.exe /Split-Image /ImageFile:"$img" /SWMFile:"$cache\sources\install.swm" /FileSize:3800
        if( $LASTEXITCODE -ne 0 ) { throw "dism /Split-Image exit $LASTEXITCODE" }
        Set-Content -LiteralPath $ready -Value $stamp
      }
    } else { '2. install image under 4 GB: copied as-is' }
    $need = ( Get-ChildItem -LiteralPath $src -Recurse -File -Force | Measure-Object -Property Length -Sum ).Sum + ( Get-ChildItem -LiteralPath $payload -Recurse -File -Force | Measure-Object -Property Length -Sum ).Sum
    if( $need -gt $d.Size * 0.97 ) { throw "Needs $( [math]::Round( $need / 1GB, 1 ) ) GB; the stick is $( [math]::Round( $d.Size / 1GB, 1 ) ) GB." }

    $d = Get-Stick
    $n = $d.Number
    "3. Wiping disk $n and formatting one FAT32 partition"
    if( $d.PartitionStyle -ne 'RAW' ) { Clear-Disk -Number $n -RemoveData -RemoveOEM -Confirm:$false }
    # Clear-Disk keeps the partition style; an active FAT32 partition needs MBR.
    $style = ( Get-Disk -Number $n ).PartitionStyle
    if( $style -eq 'RAW' ) { Initialize-Disk -Number $n -PartitionStyle MBR }
    elseif( $style -ne 'MBR' ) { Set-Disk -Number $n -PartitionStyle MBR }
    $p1 = New-Partition -DiskNumber $n -UseMaximumSize -IsActive
    Set-Partition -DiskNumber $n -PartitionNumber $p1.PartitionNumber -MbrType 12
    Start-Sleep -Seconds 3
    if( -not ( Get-Partition -DiskNumber $n -PartitionNumber 1 ).DriveLetter ) { Add-PartitionAccessPath -DiskNumber $n -PartitionNumber 1 -AssignDriveLetter }
    $L = ( Get-Partition -DiskNumber $n -PartitionNumber 1 ).DriveLetter
    # Current Windows 11 format.com formats FAT32 above 32 GB (usb3, 256 GB, was made this way).
    cmd.exe /c "format.com ${L}: /FS:FAT32 /Q /V:$label /Y" 2>&1
    if( $LASTEXITCODE -ne 0 ) { throw "format.com exit $LASTEXITCODE" }

    "4. Copying the ISO to ${L}:"
    Copy-WithProgress $src "${L}:\" 'Copying the ISO' ( @( '/E' ) + $( if( $split ) { '/XF'; $img } ) )
    if( $rc -ge 8 ) { throw "robocopy (ISO) exit $rc" }
    $expected = Get-RelHashes $src
    if( $split ) {
      $expected.Remove( $img.Substring( $src.Length ) )
      Copy-WithProgress "$cache\sources" "${L}:\sources" 'Copying the split image' @( '/XF', 'ready.txt' )
      if( $rc -ge 8 ) { throw "robocopy (swm) exit $rc" }
      ( Get-RelHashes "$cache\sources" ).GetEnumerator() | Where-Object { $_.Key -ne 'ready.txt' } | ForEach-Object { $expected["sources\$( $_.Key )"] = $_.Value }
    }
  } else {
    if( -not $L -or -not ( Test-Path -LiteralPath "${L}:\sources\boot.wim" ) ) { throw "Disk $( $d.Number ) has no Windows setup files. Build it first with -IsoPath." }
    "Refreshing scripts and tools on ${L}: (no wipe)"
  }

  "5. Copying payload to ${L}:"
  # Both answer files are excluded here; the chosen one is copied below as autounattend.xml.
  Copy-WithProgress $payload "${L}:\" 'Copying payload' @( '/E', '/XF', 'autounattend.xml', 'autounattend-autopilot.xml' )
  if( $rc -ge 8 ) { throw "robocopy (payload) exit $rc" }
  # Payload folders are mirrored: files no longer in payload\ are removed (device records excepted; they were moved
  # off above and are recreated on the stick by deployed PCs). Only top-level folders of payload\ ($WinPEDriver$,
  # Tools) are looked at; drop\ (PC logs, the user's files) is never a payload folder and is skipped regardless.
  foreach( $dir in @( Get-ChildItem -LiteralPath $payload -Directory -Force | Where-Object { $_.Name -ne 'drop' } ) ) {
    foreach( $f in @( Get-ChildItem -LiteralPath "${L}:\$( $dir.Name )" -Recurse -File -Force -ErrorAction 'SilentlyContinue' ) ) {
      $r = $f.FullName.Substring( 3 )
      if( $r -eq 'Tools\SerialNumbers.csv' -or $r -eq 'Tools\stick-id.txt' -or $r -eq 'Tools\deploy-mode.txt' -or $r -eq 'Tools\NetHardware.csv' -or $r -like 'Tools\Autopilot\*' -or ( Test-Path -LiteralPath "$payload\$r" ) ) { continue }
      "Removing stale ${L}:\$r"; Remove-Item -LiteralPath $f.FullName -Force
    }
    Get-ChildItem -LiteralPath "${L}:\$( $dir.Name )" -Recurse -Directory -Force -ErrorAction 'SilentlyContinue' | Sort-Object -Property { $_.FullName.Length } -Descending | Where-Object { -not ( Get-ChildItem -LiteralPath $_.FullName -Force ) } | ForEach-Object { Remove-Item -LiteralPath $_.FullName }
  }
  ( Get-RelHashes $payload ).GetEnumerator() | ForEach-Object { $expected[$_.Key] = $_.Value }
  # Answer file: the chosen source becomes autounattend.xml; the stick check compares against it.
  $expected.Remove( 'autounattend-autopilot.xml' ); $expected.Remove( 'Tools\deploy-mode.txt' )
  Copy-Item -LiteralPath $answerSrc -Destination "${L}:\autounattend.xml" -Force
  $expected['autounattend.xml'] = ( Get-FileHash -LiteralPath $answerSrc -Algorithm 'SHA256' ).Hash
  # Deploy mode (not a payload file; the stale-file cleanup skips it by name): Tools\deploy-mode.txt, CRLF.
  $modeFile = "${L}:\Tools\deploy-mode.txt"
  [IO.File]::WriteAllText( $modeFile, "$Mode`r`n", [Text.Encoding]::ASCII )
  if( ( Get-Content -LiteralPath $modeFile -Raw ).Trim() -ne $Mode ) { throw "$modeFile does not hold $Mode." }
  "Deploy mode: $Mode ($modeFile)"
  # Stick ID (not a payload file, so the cleanup above skips it by name): Tools\stick-id.txt holds just the ID, CRLF
  # like the other Tools files; Save-PeLogs.vbs and Save-LogsToUsb.ps1 write it into each PC's device.txt.
  $idFile = "${L}:\Tools\stick-id.txt"
  if( -not ( Test-Path -LiteralPath $idFile -PathType 'Leaf' ) -or ( Get-Content -LiteralPath $idFile -Raw ) -cne "$stickId`r`n" ) { [IO.File]::WriteAllText( $idFile, "$stickId`r`n", [Text.Encoding]::ASCII ) }
  if( ( Get-Content -LiteralPath $idFile -Raw ).Trim() -ne $stickId ) { throw "$idFile does not hold $stickId." }
  "Stick ID: $stickId ($idFile)"
  Set-StickLabel $L $label

  '6. Verifying the stick'
  Compare-Hashes $expected "${L}:" 'Stick check'
  $s = Get-AuthenticodeSignature -LiteralPath "${L}:\efi\boot\bootx64.efi"
  "bootx64.efi: $( $s.Status ) issuer: $( $s.SignerCertificate.Issuer )"
  # Newer ISOs may ship a boot manager signed only by "Windows UEFI CA 2023"; PCs whose firmware lacks that
  # certificate refuse it under Secure Boot.
  if( $s.SignerCertificate.Issuer -notmatch 'Windows Production PCA 2011' ) { 'WARNING: boot manager is not signed by Windows Production PCA 2011. Test Secure Boot on an older PC before relying on this stick.' }
  Get-Volume -DriveLetter $L | Format-Table DriveLetter, FileSystemLabel, FileSystem, Size, SizeRemaining -AutoSize
  "Deploy mode: $Mode"
  'DONE'
} catch { "ERROR: $_" } finally {
  if( $iso ) { Dismount-DiskImage -ImagePath $iso.ImagePath | Out-Null }
  Stop-Transcript
}
