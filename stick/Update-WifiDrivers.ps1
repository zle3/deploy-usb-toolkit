<#
Finds Wi-Fi hardware the deploy stick has no driver for, and adds Lenovo Wi-Fi drivers for it to payload\$WinPEDriver$,
so the next stick refresh (New-DeployStick) carries them. pe.cmd loads that folder in WinPE and adds it to the installed
Windows, so OOBE can join Wi-Fi. Run it after imaging new PCs and refreshing a stick (which moves the stick's logs to
device-records), then refresh the sticks again:
  Update-WifiDrivers.cmd             report gaps, download, verify and unpack the Lenovo packages that fill them
  Update-WifiDrivers.cmd -ListOnly   report only; download and unpack nothing

Input is only device-records\<date>\ (the inventory app is never read):
  1. NetHardware.csv (Tools\Log-NetHardware.vbs, written by pe.cmd at imaging): the real Wi-Fi adapters of each PC.
     Exact, and works for every manufacturer. Driver "no (code 28)" = no driver matched in $WinPEDriver$ (a gap);
     "no (code 37)" = driver matched but WinPE cannot start Wi-Fi, which is normal (Windows gets the driver).
     Ethernet and other adapters without a driver are listed for information only.
     USB rows (Kind "USB Wireless" / "USB Network" / "USB (no driver)" / "USB (driver CD)", see Log-NetHardware.vbs):
     a USB Wi-Fi dongle without an INF is reported (MANUAL: USB), never filled automatically. "USB (no driver)" is a
     driverless vendor-specific USB device that may be a Wi-Fi dongle (or e.g. a fingerprint reader): USB-CHECK line.
     "USB (driver CD)" is a Realtek dongle still in its installer-disk mode; its Wi-Fi ID is not visible yet: NOTE line.
  2. SerialNumbers.csv: for Lenovo PCs imaged before NetHardware.csv existed, the machine type (first 4 characters of
     Model, e.g. 21SK) stands in: every Wi-Fi card Lenovo lists for that type counts as possible hardware.
Coverage: a PCI vendor/device ID (PCI\VEN_xxxx&DEV_xxxx) or USB vendor/product ID (USB\VID_xxxx&PID_xxxx) counts as
covered when any INF in $WinPEDriver$ names it.
Lenovo gaps are filled from Lenovo's update catalog (download.lenovo.com/catalog/<type>_Win11.xml, "Networking Wireless
LAN" packages and the PCI IDs they support) with the fewest packages. Each package is downloaded to ..\vendor-dl\wlan,
checked against the catalog SHA-256 and a valid Lenovo Authenticode signature, and unpacked (/EXTRACT="YES", installs
nothing) into $WinPEDriver$\lenovo-<package>. Existing driver folders are never changed or removed.
HP, Dell and other gaps, and every USB gap (Lenovo's catalog only lists the built-in PCI cards), are reported with
their hardware ID; add those drivers by hand.
Log: Update-WifiDrivers.log next to this script.
#>
param(
  [switch] $ListOnly
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Path $here -Parent
$records = Join-Path -Path $root -ChildPath 'device-records'
$drivers = Join-Path -Path $here -ChildPath 'payload\$WinPEDriver$'
$dl = Join-Path -Path $root -ChildPath 'vendor-dl\wlan'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Start-Transcript -Path ( Join-Path -Path $here -ChildPath 'Update-WifiDrivers.log' ) -Force
function Get-PciIds( [string] $Text ) { @( [regex]::Matches( $Text, 'PCI\\VEN_[0-9A-Fa-f]{4}&DEV_[0-9A-Fa-f]{4}' ) | ForEach-Object { $_.Value.ToUpper() } | Sort-Object -Unique ) }
function Get-UsbIds( [string] $Text ) { @( [regex]::Matches( $Text, 'USB\\VID_[0-9A-Fa-f]{4}&PID_[0-9A-Fa-f]{4}' ) | ForEach-Object { $_.Value.ToUpper() } | Sort-Object -Unique ) }
# The device's main ID: its PCI VEN&DEV, else its USB VID&PID.
function Get-DevId( [string] $Text ) { @( @( Get-PciIds $Text ) + @( Get-UsbIds $Text ) )[0] }
function Get-Text( [string] $Url ) {
  try { ( Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 60 ).Content } catch { $null }
}
function Get-Records( [string] $Name ) {
  @( Get-ChildItem -Path ( Join-Path -Path $records -ChildPath "*\$Name" ) -ErrorAction SilentlyContinue | ForEach-Object { Import-Csv -LiteralPath $_.FullName } )
}
# PCI and USB IDs covered by the INFs already in $WinPEDriver$ (Intel ships UTF-16 INFs; Get-Content reads both).
function Get-CoveredIds {
  $ids = @{}
  if( -not ( Test-Path -LiteralPath $drivers ) ) { New-Item -Path $drivers -ItemType 'Directory' -Force | Out-Null }
  foreach( $f in Get-ChildItem -LiteralPath $drivers -Recurse -File -Filter '*.inf' ) {
    $text = Get-Content -LiteralPath $f.FullName -Raw
    foreach( $i in @( Get-PciIds $text ) + @( Get-UsbIds $text ) ) { $ids[$i] = $true }
  }
  $ids
}
function Get-Type( [string] $Model ) { if( $Model -match '^[0-9A-Za-z]{4}' ) { $Model.Substring( 0, 4 ).ToUpper() } }
try {
  $have = Get-CoveredIds
  "Driver folders: $( @( Get-ChildItem -LiteralPath $drivers -Directory ).Count ), PCI IDs covered: $( @( $have.Keys -like 'PCI\*' ).Count ), USB IDs covered: $( @( $have.Keys -like 'USB\*' ).Count )"

  # 1. Real hardware from NetHardware.csv: Wi-Fi adapters. Other adapters with no driver: information only.
  $all = @( Get-Records 'NetHardware.csv' )
  foreach( $r in $all | Where-Object { $_.Kind -notmatch 'Wireless|^USB \(' -and $_.Driver -match 'code 28' } | Sort-Object -Property HardwareID -Unique ) {
    "INFO: $( $r.Kind ) $( Get-DevId $r.AllHardwareIDs ) ($( $r.Name )) has no WinPE driver on $( $r.SerialNumber ) ($( $r.Manufacturer ) $( $r.Model )). Not needed for Wi-Fi setup."
  }
  # USB devices that may be Wi-Fi dongles but are not a Net device yet (no driver, or Realtek's installer-disk mode).
  foreach( $r in $all | Where-Object { $_.Kind -eq 'USB (no driver)' } | Sort-Object -Property HardwareID -Unique ) {
    $id = Get-DevId $r.AllHardwareIDs
    $who = "$( $r.SerialNumber ) ($( $r.Manufacturer ) $( $r.Model ))"
    if( $have[$id] ) { "WARN: $who has USB $id ($( $r.Name )), which an INF names, but no INF matched it ($( $r.Driver )). Check the INF's architecture." }
    else { "USB-CHECK: $who has a driverless vendor-specific USB device $id ($( $r.Name )). If it is a Wi-Fi dongle, add its driver by hand." }
  }
  foreach( $r in $all | Where-Object { $_.Kind -eq 'USB (driver CD)' } | Sort-Object -Property SerialNumber -Unique ) {
    "NOTE: $( $r.SerialNumber ) ($( $r.Manufacturer ) $( $r.Model )) had a Realtek USB Wi-Fi dongle in installer-disk mode ($( Get-DevId $r.AllHardwareIDs )). Its Wi-Fi ID shows only after the disk is ejected; check the dongle's model is covered."
  }
  $net = @( $all | Where-Object { $_.Kind -match 'Wireless' } )
  $logged = @{}; foreach( $r in $net | Where-Object { $_.Kind -eq 'Wireless' } ) { $logged[$r.SerialNumber] = $true }
  $missing = @{}   # PCI ID -> list of "serial (model)" that need it
  $lenovoTypes = @{}
  $manual = @()
  foreach( $r in $net ) {
    $id = Get-DevId $r.AllHardwareIDs
    if( -not $id ) { continue }
    $who = "$( $r.SerialNumber ) ($( $r.Manufacturer ) $( $r.Model ))"
    if( $have[$id] ) {
      if( $r.Driver -match 'code 28' ) { "WARN: $who has $id ($( $r.Name )), which an INF names, but no INF matched it ($( $r.Driver )). Check the INF's SUBSYS and architecture." }
      continue
    }
    # USB dongles are not in Lenovo's catalogs: always a manual gap.
    if( $id -like 'USB\*' ) { $manual += "USB $id $( $r.Name ) on $who"; continue }
    if( $r.Manufacturer -match 'Lenovo' -and ( Get-Type $r.Model ) ) {
      $missing[$id] = @( @( $missing[$id] ) + $who | Where-Object { $_ } | Sort-Object -Unique )
      $lenovoTypes[( Get-Type $r.Model )] = $true
    } else { $manual += "$id $( $r.Name ) on $who" }
  }
  "Logged PCs: $( $logged.Count ); uncovered Lenovo IDs: $( $missing.Count ); uncovered other: $( @( $manual | Sort-Object -Unique ).Count )"

  # 2. Lenovo PCs without a NetHardware row: their machine type's whole Wi-Fi card list counts.
  $fallback = @{}
  foreach( $r in Get-Records 'SerialNumbers.csv' | Where-Object { $_.Manufacturer -match 'Lenovo' -and -not $logged[$_.SerialNumber] } ) {
    $t = Get-Type $r.Model
    if( $t ) { $fallback[$t] = $true; $lenovoTypes[$t] = $true } else { "WARN: Lenovo $( $r.SerialNumber ) has no machine type in its Model ('$( $r.Model )'). Skipped." }
  }
  "Lenovo machine types: $( ( $lenovoTypes.Keys | Sort-Object ) -join ' ' ) (by type only, no hardware log: $( ( $fallback.Keys | Sort-Object ) -join ' ' ))"

  # 3. Lenovo Wi-Fi packages for those types and the PCI IDs they support.
  $packages = @{}; $n = 0
  foreach( $t in $lenovoTypes.Keys | Sort-Object ) {
    Write-Progress -Activity 'Reading Lenovo update catalogs' -Status $t -PercentComplete ( 100 * $n++ / $lenovoTypes.Count )
    $cat = Get-Text "https://download.lenovo.com/catalog/${t}_Win11.xml"
    if( -not $cat -or $cat -notmatch '<packages' ) { "WARN: no Windows 11 update catalog for $t."; continue }
    foreach( $m in [regex]::Matches( $cat, '<location>([^<]+)</location>\s*<category>Networking Wireless LAN</category>' ) ) {
      $url = $m.Groups[1].Value
      if( $packages.ContainsKey( $url ) ) { $packages[$url].Types += $t; continue }
      $x = Get-Text $url
      if( -not $x ) { "WARN: could not read $url"; continue }
      $packages[$url] = [pscustomobject] @{
        Url = $url; Exe = [regex]::Match( $x, '<Name>([^<]+\.exe)</Name>' ).Groups[1].Value; Base = $url.Substring( 0, $url.LastIndexOf( '/' ) + 1 )
        Title = [regex]::Match( $x, '<Desc id="EN">([^<]*)' ).Groups[1].Value.Trim()
        Version = [regex]::Match( $x, '<Version>([^<^]*)' ).Groups[1].Value
        Sha256 = [regex]::Match( $x, '<CRC>([0-9A-Fa-f]{64})</CRC>' ).Groups[1].Value.ToUpper()
        Ids = Get-PciIds $x; Types = @( $t )
      }
    }
  }
  Write-Progress -Activity 'Reading Lenovo update catalogs' -Completed
  foreach( $p in $packages.Values ) {
    if( -not @( $p.Types | Where-Object { $fallback[$_] } ).Count ) { continue }
    foreach( $i in $p.Ids ) { if( -not $have[$i] -and -not $missing.ContainsKey( $i ) ) { $missing[$i] = @( "machine type $( ( $p.Types | Where-Object { $fallback[$_] } | Sort-Object -Unique ) -join '/' )" ) } }
  }

  # 4. Report.
  foreach( $m in $manual | Sort-Object -Unique ) {
    if( $m -like 'USB *' ) { "MANUAL: no driver for $m. USB Wi-Fi adapter: add its driver by hand." }
    else { "MANUAL: no driver for $m. Not Lenovo (or no machine type): add its Wi-Fi driver by hand." }
  }
  foreach( $i in $missing.Keys | Sort-Object ) { "MISSING: $i needed by $( $missing[$i] -join ', ' )" }
  if( -not $missing.Count ) { 'All Lenovo Wi-Fi hardware is covered. Nothing to add.'; return }

  # 5. Fewest packages that cover the missing IDs (most IDs first, then newest version).
  $pick = @(); $left = @{} + $missing
  while( $left.Count ) {
    $best = $packages.Values | Where-Object { $_.Exe -and $_.Sha256 } | Sort-Object -Property @{ Expression = { @( $_.Ids | Where-Object { $left[$_] } ).Count }; Descending = $true }, @{ Expression = 'Version'; Descending = $true } | Select-Object -First 1
    $cover = @( if( $best ) { $best.Ids | Where-Object { $left[$_] } } )
    if( -not $cover.Count ) { break }
    foreach( $i in $cover ) { $left.Remove( $i ) }
    $pick += $best
    "  $( $best.Exe ): $( $best.Title ) $( $best.Version ) for $( ( $best.Types | Sort-Object -Unique ) -join ' ' ); covers $( ( $cover | ForEach-Object { $_.Substring( 4 ) } ) -join ' ' )"
  }
  foreach( $i in $left.Keys | Sort-Object ) { "WARN: no Lenovo package in these catalogs covers $i ($( $missing[$i] -join ', ' )). Add its driver by hand." }
  if( $ListOnly ) { '-ListOnly: nothing downloaded.'; return }

  # 6. Download, verify, unpack.
  New-Item -Path $dl -ItemType Directory -Force | Out-Null
  $n = 0
  foreach( $p in $pick ) {
    Write-Progress -Activity 'Adding Wi-Fi drivers' -Status $p.Exe -PercentComplete ( 100 * $n++ / $pick.Count )
    $file = Join-Path -Path $dl -ChildPath $p.Exe
    if( -not ( Test-Path -LiteralPath $file ) -or ( Get-FileHash -LiteralPath $file ).Hash -ne $p.Sha256 ) {
      "Downloading $( $p.Exe )"
      Invoke-WebRequest -Uri ( $p.Base + $p.Exe ) -OutFile $file -UseBasicParsing -TimeoutSec 600
    }
    if( ( Get-FileHash -LiteralPath $file ).Hash -ne $p.Sha256 ) { "ERROR: $( $p.Exe ) does not match the catalog SHA-256. Skipped."; continue }
    $sig = Get-AuthenticodeSignature -FilePath $file
    if( $sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Lenovo' ) { "ERROR: $( $p.Exe ) signature $( $sig.Status ) ($( $sig.SignerCertificate.Subject )). Skipped."; continue }
    $to = Join-Path -Path $drivers -ChildPath ( 'lenovo-' + [IO.Path]::GetFileNameWithoutExtension( $p.Exe ) )
    if( Test-Path -LiteralPath $to ) { "$to already exists; not changed."; continue }
    "Unpacking $( $p.Exe ) to $to"
    $proc = Start-Process -FilePath $file -ArgumentList "/VERYSILENT /DIR=`"$to`" /EXTRACT=`"YES`"" -Wait -PassThru
    $infs = @( Get-ChildItem -LiteralPath $to -Recurse -File -Filter '*.inf' -ErrorAction SilentlyContinue )
    if( -not $infs.Count ) { "ERROR: $( $p.Exe ) (exit $( $proc.ExitCode )) produced no INF in $to."; Remove-Item -LiteralPath $to -Recurse -Force -ErrorAction SilentlyContinue; continue }
    "  $( $infs.Count ) INF(s), $( '{0:n0}' -f ( ( Get-ChildItem -LiteralPath $to -Recurse -File | Measure-Object -Property Length -Sum ).Sum / 1MB ) ) MB"
  }
  Write-Progress -Activity 'Adding Wi-Fi drivers' -Completed
  $have = Get-CoveredIds
  $still = @( $missing.Keys | Where-Object { -not $have[$_] } | Sort-Object )
  if( $still.Count ) { "WARN: still not covered: $( $still -join ' ' )" } else { 'All Lenovo Wi-Fi hardware is now covered.' }
  'Next: refresh each stick with New-DeployStick.cmd -Serial <USB disk serial>.'
} catch { "ERROR: $_"; $failed = $true } finally {
  Stop-Transcript
}
if( $failed ) { exit 1 }
