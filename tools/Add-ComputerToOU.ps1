# Adds computer objects to an OU. Creates each one if it doesn't exist.
# NOTE: Add-ComputerToOU.config.psd1 holds site data (the default OU). It belongs to this site only
#       and must not be copied to another company. Copy the .example.psd1 and fill in your own values.
# All AD calls go to the PDC emulator of the current domain.
# Computers that already exist in a different OU are skipped unless -MoveExisting is passed.
#
# Run with no parameters for a menu, or:
#   .\Add-ComputerToOU.ps1 -ComputerName PC001 [-Description "text"] [-MoveExisting]  # one computer, default OU
#   .\Add-ComputerToOU.ps1 -GenerateTemplate                           # writes a CSV to fill out
#   .\Add-ComputerToOU.ps1 -CsvPath .\ComputersToAdd.csv               # processes a filled-out CSV
#   .\Add-ComputerToOU.ps1 -CsvPath .\ComputersToAdd.csv -MoveExisting # also moves existing computers
param(
    [string]$ComputerName,
    [string]$Description,
    [string]$OU,            # default OU relative to the domain, e.g. "OU=Computers"; overrides the config file
    [string]$CsvPath,
    [switch]$GenerateTemplate,
    [switch]$MoveExisting
)

Import-Module ActiveDirectory -ErrorAction Stop

try {
    $dc = (Get-ADDomain -ErrorAction Stop).PDCEmulator
    $DomainDN = (Get-ADDomain -Server $dc -ErrorAction Stop).DistinguishedName
} catch {
    Write-Host "Could not find the PDC emulator: $($_.Exception.Message)" -ForegroundColor Red
    return
}
Write-Host "Using DC $dc (PDC emulator)" -ForegroundColor Cyan

# Default OU: -OU parameter, else DefaultOU from the config file next to this script.
# Both are relative to the domain (e.g. "OU=Computers"); the domain DN is appended here.
$ConfigPath = Join-Path $PSScriptRoot "Add-ComputerToOU.config.psd1"
$RelativeOU = $OU
if (-not $RelativeOU -and (Test-Path -LiteralPath $ConfigPath)) {
    $Config = Import-PowerShellDataFile -Path $ConfigPath
    $RelativeOU = "$($Config.DefaultOU)".Trim().Trim('"')
}
if (-not $RelativeOU) {
    Write-Host "No default OU configured. Create $ConfigPath containing: @{ DefaultOU = 'OU=Computers' }  (see Add-ComputerToOU.config.example.psd1), or pass -OU." -ForegroundColor Red
    return
}
$RelativeOU = $RelativeOU.TrimEnd(',')
if ($RelativeOU -match '(^|,)\s*DC=') { $DefaultOU = $RelativeOU } else { $DefaultOU = "$RelativeOU,$DomainDN" }
$TemplatePath = Join-Path $PSScriptRoot "ComputersToAdd.csv"
$TemplatePath = Join-Path $PSScriptRoot "ComputersToAdd.csv"

function New-CsvTemplate {
    @(
        [pscustomobject]@{ Name = "PC001"; OU = "";         Description = "Leave OU blank to use the default OU" }
        [pscustomobject]@{ Name = "PC002"; OU = $DefaultOU; Description = "" }
    ) | Export-Csv -Path $TemplatePath -NoTypeInformation -Encoding UTF8
    Write-Host "Template written to $TemplatePath" -ForegroundColor Cyan
    Write-Host "Replace the example rows, save it, then run: .\Add-ComputerToOU.ps1 -CsvPath `"$TemplatePath`""
}

# Cleans up entries and removes duplicates. Returns $null if a name is listed with conflicting OUs.
function Get-UniqueEntries {
    param([object[]]$Entries)

    $Clean = foreach ($E in $Entries) {
        $Name = "$($E.Name)".Trim().Trim('"')
        if (-not $Name) { continue }
        $OU = "$($E.OU)".Trim().Trim('"')
        if (-not $OU) { $OU = $DefaultOU }
        [pscustomobject]@{ Name = $Name; OU = $OU; Description = "$($E.Description)".Trim() }
    }

    $Unique    = @()
    $Conflicts = @()
    foreach ($Group in ($Clean | Group-Object Name)) {
        $OUs = @($Group.Group.OU | Sort-Object -Unique)
        if ($OUs.Count -gt 1) {
            $Conflicts += "$($Group.Name): $($OUs -join ' | ')"
            continue
        }
        if ($Group.Count -gt 1) {
            Write-Warning "[$($Group.Name)] listed $($Group.Count) times. Processing it once."
        }
        $Unique += $Group.Group[0]
    }

    if ($Conflicts) {
        Write-Error "These names are listed with different OUs. Fix them and run again; nothing was changed:`n  $($Conflicts -join "`n  ")"
        return $null
    }
    $Unique
}

# Re-reads the object from the same DC and prints a green confirmation or a red failure.
function Confirm-Computer {
    param([string]$Name, [string]$OU, [string]$Description)
    try {
        $C = Get-ADComputer -Server $dc -Filter "sAMAccountName -eq '$Name`$'" -Properties Description -ErrorAction Stop
        if (-not $C) { throw "not found on $dc" }
        $ActualOU = $C.DistinguishedName -replace '^CN=.+?(?<!\\),', ''
        if ($ActualOU -ne $OU) { throw "OU is '$ActualOU', expected '$OU'" }
        if ($Description -and $C.Description -ne $Description) { throw "Description is '$($C.Description)', expected '$Description'" }
        Write-Host "  Verified on ${dc}: $($C.Name) | OU=$ActualOU | Description=$($C.Description)" -ForegroundColor Green
    } catch {
        Write-Host "  VERIFY FAILED for ${Name}: $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Add-ComputerToOU {
    param([string]$Name, [string]$OU, [string]$Description)

    # Get-ADObject accepts both OUs and containers like CN=Computers
    try {
        $OU = (Get-ADObject -Server $dc -Identity $OU -ErrorAction Stop).DistinguishedName
    } catch {
        Write-Warning "[$Name] OU not found: $OU"
        return [pscustomobject]@{ Name = $Name; OU = $OU; Result = "Failed: OU not found" }
    }

    try {
        # sAMAccountName is unique across the domain; Name is only unique within an OU
        $Existing = Get-ADComputer -Server $dc -Filter "sAMAccountName -eq '$Name`$'"
        if ($Existing) {
            $CurrentOU = $Existing.DistinguishedName -replace '^CN=.+?(?<!\\),', ''
            if ($CurrentOU -eq $OU) {
                $Result = "Already in OU"
                Write-Host "[$Name] $Result" -ForegroundColor DarkGray
            } elseif ($MoveExisting) {
                Move-ADObject -Server $dc -Identity $Existing.ObjectGUID -TargetPath $OU -ErrorAction Stop
                if ($Description) { Set-ADComputer -Server $dc -Identity $Existing.ObjectGUID -Description $Description -ErrorAction Stop }
                $Result = "Moved from $CurrentOU"
                Write-Host "[$Name] $Result to $OU" -ForegroundColor Green
                Confirm-Computer -Name $Name -OU $OU -Description $Description
            } else {
                $Result = "Skipped: exists in $CurrentOU (use -MoveExisting to move)"
                Write-Warning "[$Name] $Result"
            }
        } else {
            $Params = @{ Name = $Name; SamAccountName = $Name; Path = $OU; Enabled = $true; ErrorAction = "Stop" }
            if ($Description) { $Params.Description = $Description }
            New-ADComputer -Server $dc @Params
            $Result = "Created"
            Write-Host "[$Name] $Result in $OU" -ForegroundColor Green
            Confirm-Computer -Name $Name -OU $OU -Description $Description
        }
    } catch {
        $Result = "Failed: $($_.Exception.Message)"
        Write-Warning "[$Name] $Result"
    }
    [pscustomobject]@{ Name = $Name; OU = $OU; Result = $Result }
}

if ($GenerateTemplate) { New-CsvTemplate; return }

# -ComputerName: one computer, default OU, no menu and no CSV. Result is printed only.
if ($ComputerName) {
    $Entries = Get-UniqueEntries @([pscustomobject]@{ Name = $ComputerName; Description = $Description })
    if (-not $Entries) { return }
    $Results = foreach ($E in $Entries) { Add-ComputerToOU -Name $E.Name -OU $E.OU -Description $E.Description }
    $Results | Format-Table -AutoSize
    return
}

if (-not $CsvPath) {
    Write-Host "1) Enter computer name(s)"
    Write-Host "2) Generate a CSV template to fill out"
    Write-Host "3) Import from a CSV"
    $Choice = Read-Host "Choose 1-3"

    switch ($Choice) {
        "1" {
            $Entry = Read-Host "Computer name(s), separated by commas or spaces"
            $Names = $Entry -split '[,\s]+' | Where-Object { $_ }
            if (-not $Names) { Write-Warning "No names entered. Exiting."; return }

            $OU = (Read-Host "Target OU DN [$DefaultOU]").Trim().Trim('"')
            if (-not $OU) { $OU = $DefaultOU }

            $Entries = Get-UniqueEntries ($Names | ForEach-Object { [pscustomobject]@{ Name = $_; OU = $OU } })
            if (-not $Entries) { return }

            $Results = foreach ($E in $Entries) { Add-ComputerToOU -Name $E.Name -OU $E.OU }
            $Results | Format-Table -AutoSize
            return
        }
        "2" { New-CsvTemplate; return }
        "3" {
            $CsvPath = (Read-Host "Path to CSV [$TemplatePath]").Trim().Trim('"')
            if (-not $CsvPath) { $CsvPath = $TemplatePath }
        }
        default { Write-Warning "Invalid choice. Exiting."; return }
    }
}

if (-not (Test-Path $CsvPath)) { Write-Error "CSV not found: $CsvPath"; return }

$Rows = Import-Csv -Path $CsvPath
if (-not ($Rows | Get-Member -Name Name)) { Write-Error "CSV must have a 'Name' column."; return }

$Entries = Get-UniqueEntries $Rows
if (-not $Entries) { return }

$Results = foreach ($E in $Entries) { Add-ComputerToOU -Name $E.Name -OU $E.OU -Description $E.Description }
$Results | Format-Table -AutoSize

$LogPath = [IO.Path]::ChangeExtension($CsvPath, ".results.csv")
$Results | Export-Csv -Path $LogPath -NoTypeInformation -Encoding UTF8
Write-Host "Results saved to $LogPath" -ForegroundColor Cyan
