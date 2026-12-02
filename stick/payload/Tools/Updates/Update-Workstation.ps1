<#
Post-deploy and monthly updates for HP, Lenovo and Dell workstations, with a progress window.
  1. Copies this folder (script, HP\, Lenovo\, Dell\) from the USB stick to C:\it-repo. Skipped when run from C:\it-repo.
     If the deploy USB is plugged in, adds the Windows Autopilot hardware hash to <USB>\Tools\Autopilot\AutopilotHashes-<date>.csv
     (Save-AutopilotHash.ps1). The hash is never stored on the PC. After a save, C:\it-repo\AutopilotHash.saved (no hash)
     makes later runs without the USB report the step as Skipped instead of Warning.
  2. Switches a USB Wi-Fi dongle out of driver-CD mode (media eject of its small TP-Link CD volume), then waits for
     internet access.
  3. Vendor tool. HP: HP Image Assistant. Lenovo: Thin Installer + Get-LnvUpdates.ps1. Dell: Dell Command | Update CLI.
       Manual (default):  BIOS, drivers, firmware.
       -Automatic:        drivers, firmware, software. No BIOS unless -IncludeBios.
  4. Windows Update through the built-in Microsoft.Update.Session COM API.
  5. Shows a summary page. Nothing restarts the PC on its own; the summary says when a restart is needed. Its
     "Restart now" button closes the window, lets this script finish (first-boot cleanup, logs) and then restarts.
  Specialize's C:\Windows\Setup\Scripts\Wifi.xml (site Wi-Fi key) is deleted right after step Wi-Fi profile, and at the
  start of any run without C:\it-repo\FirstBoot.pending.
  6. Logs to the deploy USB, if it is plugged in (Save-LogsToUsb.ps1): C:\it-repo\Logs, the Setup script logs and
     Panther setupact/setuperr go to <USB>\drop\Logs\<serial>\ (incremental). Summary line 'Logs to USB'; no USB is
     Skipped, not a warning. Copied again at the very end (summary, finished transcript), before any restart.
     Wifi.xml, answer files and Autopilot data are never copied.
Start it with Run-Updates.cmd (self-elevates). Manual start, as administrator:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File C:\it-repo\Update-Workstation.ps1
First boot (FirstLogon, as admin, C:\it-repo already staged): GUI run including BIOS, plus the monthly task:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File C:\it-repo\Update-Workstation.ps1 -FirstBoot -AutoCloseSeconds 300
Switches:
  -FirstBoot           = -Automatic -IncludeBios -RegisterTask, plus resume: while C:\it-repo\FirstBoot.pending exists
                       (written by pe.cmd), task "$resumeTaskName" reruns this at every admin sign-in. A run with no
                       failed step, BIOS not skipped on battery, and nothing left in Windows Update (max 3 passes)
                       deletes the marker and the resume task. The first-boot state (Pending or None) has one owner,
                       Get-FirstBootState / Set-FirstBootState; see "First-boot lifecycle" below.
  -Resume              Used by the resume task: if the marker is gone, remove the task and exit.
  -CallerRestarts      Used by FirstLogon.ps1, which restarts the PC itself after this script exits: "Restart now"
                       then only closes the window, so FirstLogon.ps1 can finish (Wifi.xml backstop, domain join task).
  -Automatic           No BIOS updates; vendor software included. Use for anything unattended.
  -IncludeBios         With -Automatic: add BIOS updates (first boot only). Ignored when headless or SYSTEM, so
                       the monthly task never installs BIOS. Suspends BitLocker on C: for one restart.
  -BiosOnBattery       Opt-in: do not skip the BIOS updates because the PC is on battery; the vendor tool and the BIOS
                       package then decide (they may still refuse). Starts the window's "BIOS on battery"
                       toggle switched on; the toggle can change it until the vendor step starts. Even when on, BIOS
                       updates are still skipped below 50% charge or when the charge cannot be read. Only for this run:
                       the resume task and the monthly task never pass it. No vendor flag is added.
  -Headless            No window; log only. Implied when running as SYSTEM (the monthly task).
  -RegisterTask        Register (or replace) the monthly task "$taskName": second Tuesday 12:00 local time, SYSTEM,
                       runs this script from C:\it-repo with -Automatic -Headless. Catches up if missed.
  -DryRun              Copy, detect, check signatures and search Windows Update only. Installs nothing, runs no vendor
                       tool, registers no task. Without -RepoPath it uses %TEMP%\it-repo-dryrun. Needs no admin rights.
  -SkipVendor          Skip the vendor step.
  -SkipWindowsUpdate   Skip the Windows Update step.
  -AutoCloseSeconds N  Close the window N seconds after the summary page appears.
  -TestVendor X        With -DryRun only: pretend the PC is made by HP, Lenovo or Dell (tests that branch).
  -Lab                 Lab equipment mode (unattended; see Run-LabUpdate.cmd): Windows Update plus vendor updates.
                       Alone: no BIOS or firmware; never restarts (a restart left pending is only reported,
                       exit 3010). With -Reboot (Run-LabMaintenance.cmd): everything including BIOS
                       and firmware, no battery check (lab PCs are desktops). Implies -Headless -Automatic; no window, no prompt, no restart
                       (the restart paths are gated on it), no first-boot, no task registration, no Autopilot hash,
                       no copy of the logs to a USB. Exit codes: 0 done, 3010 done but a restart is needed (not done),
                       1 a step failed, 2 another run is active, 5 not elevated, 87 -Reboot without -Lab. Logs stay in C:\it-repo\Logs. -Reboot (only with -Lab; Run-LabMaintenance.cmd) is the one exception to "never restart": after every update and the logs are done, only when a restart is really needed, it schedules one restart with a 60 s notice (shutdown.exe /r /t 60 /d p:2:17), no prompt, exit 3010. Not for the timed update.
Logs: C:\it-repo\Logs\ (Update-<time>.log, Transcript-<time>.txt, Summary-<time>.txt, HPIA-<time>\, ThinInstaller-<time>\, DCU-<time>.log).
      Copies on the deploy USB: <USB>\drop\Logs\<serial>\ (also <USB>\Tools\Collect-Logs.cmd on any PC).
#>
[CmdletBinding()]
param(
	[string] $RepoPath = 'C:\it-repo',
	[switch] $FirstBoot,
	[switch] $Resume,
	[switch] $CallerRestarts,
	[switch] $Automatic,
	[switch] $IncludeBios,
	[switch] $BiosOnBattery,
	[switch] $Headless,
	[switch] $RegisterTask,
	[switch] $DryRun,
	[switch] $SkipVendor,
	[switch] $SkipWindowsUpdate,
	[switch] $Lab, [switch] $Reboot,
	[int] $AutoCloseSeconds = 0,
	[ValidateSet( 'HP', 'Lenovo', 'Dell' )] [string] $TestVendor
)
$ErrorActionPreference = 'Stop';
$taskName = 'it-repo Monthly Updates';
$resumeTaskName = 'it-repo First Boot Resume';
$me = [Security.Principal.WindowsIdentity]::GetCurrent();
# SYSTEM (the monthly task) has no desktop to show a window on.
if( $me.User.Value -eq 'S-1-5-18' ) { $Headless = [switch] $true; }
# Unattended runs never touch BIOS.
if( $Headless ) { $Automatic = [switch] $true; $IncludeBios = [switch] $false; $FirstBoot = [switch] $false; }
# Lab equipment: unattended, no window, no first-boot or task changes. BIOS and firmware only with -Reboot (lab maintenance).
if( $Lab ) {
	$Headless = [switch] $true; $Automatic = [switch] $true; $IncludeBios = [switch] ( [bool] $Reboot ); $BiosOnBattery = [switch] $false;
	$FirstBoot = [switch] $false; $Resume = [switch] $false; $RegisterTask = [switch] $false; $CallerRestarts = [switch] $false;
}
if( $FirstBoot ) { $Automatic = [switch] $true; $IncludeBios = [switch] $true; $RegisterTask = [switch] $true; }
# Manual runs always include BIOS; automatic runs only with -IncludeBios.
$bios = -not $Automatic -or $IncludeBios;
if( -not $Headless ) {
	Add-Type -AssemblyName 'System.Windows.Forms', 'System.Drawing';
	[System.Windows.Forms.Application]::EnableVisualStyles();
}
function Show-Fatal( [string] $Text ) {
	# Headless runs are silent: errors before the transcript starts go to a log file only.
	if( $Headless ) {
		try {
			$dir = Join-Path -Path $RepoPath -ChildPath 'Logs';
			New-Item -Path $dir -ItemType 'Directory' -Force | Out-Null;
			Add-Content -LiteralPath ( Join-Path -Path $dir -ChildPath 'Headless-errors.log' ) -Value ( '{0:yyyy-MM-dd HH:mm:ss} {1}' -f [datetime]::Now, $Text ) -Encoding 'UTF8';
		} catch {}
	}
	else { [void] [System.Windows.Forms.MessageBox]::Show( $Text, 'Workstation updates', 'OK', 'Error' ); }
}

$isAdmin = ( [Security.Principal.WindowsPrincipal] $me ).IsInRole( [Security.Principal.WindowsBuiltInRole]::Administrator );
if( -not $isAdmin -and -not $DryRun ) {
	if( $Lab ) { Show-Fatal 'Lab mode: not elevated; run as administrator or SYSTEM. Nothing was done.'; exit 5; }
	Show-Fatal 'Run this as administrator (use Run-Updates.cmd).';
	exit 1;
}
if( $Reboot -and -not $Lab ) { [Console]::Error.WriteLine( '-Reboot is only valid together with -Lab (see Run-LabMaintenance.cmd). Nothing was done.' ); exit 87; } # A dry run must not create C:\it-repo unless asked to.
if( $DryRun -and -not $PSBoundParameters.ContainsKey( 'RepoPath' ) ) {
	$RepoPath = Join-Path -Path $env:TEMP -ChildPath 'it-repo-dryrun';
}
$RepoPath = $RepoPath.TrimEnd( '\' );
$pending = Join-Path -Path $RepoPath -ChildPath 'FirstBoot.pending';

# One run at a time (first-boot run, monthly task, manual run).
$mutex = New-Object -TypeName 'System.Threading.Mutex' -ArgumentList $false, 'Global\it-repo-Update-Workstation';
try { $owned = $mutex.WaitOne( 0 ); } catch [System.Threading.AbandonedMutexException] { $owned = $true; }
if( -not $owned ) {
	Show-Fatal 'Another update run is already in progress on this PC.';
	exit 2;
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss';
$logDir = Join-Path -Path $RepoPath -ChildPath 'Logs';
New-Item -Path $logDir -ItemType 'Directory' -Force | Out-Null;
$transcript = Join-Path -Path $logDir -ChildPath "Transcript-${stamp}.txt";
try { Start-Transcript -LiteralPath $transcript -Force | Out-Null; } catch {}
"Update-Workstation.ps1 $( $PSBoundParameters.Keys -join ' ' ) as $( $me.Name ); Automatic=$Automatic Bios=$bios Headless=$Headless DryRun=$DryRun FirstBoot=$FirstBoot BiosOnBattery=$BiosOnBattery$( if( $Lab ) { if( $Reboot ) { ' LAB MAINTENANCE (no prompts, incl. BIOS and firmware, one restart at the end if needed)' } else { ' LAB MODE (no prompts, no restart, no BIOS or firmware)' } } )";

# First-boot lifecycle. Its state has one owner: Get-FirstBootState reads and validates it, Set-FirstBootState is the
# only way to change it. States:
#   Pending  C:\it-repo\FirstBoot.pending exists. pe.cmd (WinPE, pure cmd) creates it holding one line, %DATE%. This
#            script adds Phase=Pending and Passes=<n> (passes in which Windows Update installed something; cap 3).
#   None     No FirstBoot.pending: first boot finished, given up (marker deleted by hand), or never staged.
# Transitions (anything else is logged as ILLEGAL and nothing is written):
#   (absent) -> Pending  pe.cmd only, after imaging. Never this script.
#   Pending  -> Pending  a first-boot pass that did not finish (Passes updated).
#   Pending  -> None     a first-boot pass that finished: marker and resume task removed ("First boot complete").
#   None     -> None     cleanup (resume run with no marker, leftover FirstBoot.passes): resume task removed.
# Set-FirstBootState also checks that the state on disk still is the From state, so a marker deleted by hand during a
# run is not written back. The marker keeps the last-write time pe.cmd gave it: Pending-Age.vbs (WinPE re-image guard)
# counts its 72 hours from that.
# Old markers (before 2026-11-16): FirstBoot.pending with only the date, and FirstBoot.passes holding the pass count.
# Get-FirstBootState reads them as Pending with that count; the first non-dry run rewrites the marker once and deletes
# FirstBoot.passes. The resume task runs while the state is Pending; -Resume runs exit at once when it is None.
# Both functions also run in the worker runspace (passed as text, see $cfg).
function Get-FirstBootState( [string] $Path ) {
	$legacyPasses = [System.IO.Path]::ChangeExtension( $Path, '.passes' );
	$st = [pscustomobject] @{ Phase = 'None'; Passes = 0; Imaged = ''; Legacy = ''; Problem = ''; Path = $Path; LegacyPasses = $legacyPasses };
	$hasLegacy = Test-Path -LiteralPath $legacyPasses -PathType 'Leaf';
	if( -not ( Test-Path -LiteralPath $Path -PathType 'Leaf' ) ) {
		if( $hasLegacy ) { $st.Legacy = "leftover $legacyPasses without the marker"; }
		return $st;
	}
	$st.Phase = 'Pending';
	try { $lines = @( Get-Content -LiteralPath $Path -ErrorAction 'Stop' ); }
	catch { $st.Problem = "cannot read $Path ($( $_.Exception.Message ))"; return $st; }
	$kv = @{};
	foreach( $l in $lines ) {
		if( $l -match '^\s*(\w+)=(.*)$' ) { $kv[$Matches[1]] = $Matches[2].Trim(); }
		elseif( -not $st.Imaged -and $l.Trim() ) { $st.Imaged = $l.Trim(); }
	}
	$n = 0;
	if( $kv.ContainsKey( 'Phase' ) ) {
		if( $kv['Phase'] -ne 'Pending' ) { $st.Problem = "unknown Phase '$( $kv['Phase'] )' in $Path; treated as Pending"; }
		if( [int]::TryParse( "$( $kv['Passes'] )", [ref] $n ) -and $n -ge 0 ) { $st.Passes = $n; }
		else { $st.Problem = "bad Passes '$( $kv['Passes'] )' in $Path; counting from 0"; }
		if( $hasLegacy ) { $st.Legacy = "leftover $legacyPasses"; }
	} else {
		$st.Legacy = 'old date-only marker';
		if( $hasLegacy ) {
			$raw = Get-Content -LiteralPath $legacyPasses -TotalCount 1 -ErrorAction 'SilentlyContinue';
			if( [int]::TryParse( "$raw".Trim(), [ref] $n ) -and $n -ge 0 ) { $st.Passes = $n; $st.Legacy += " and $legacyPasses ($n)"; }
			else { $st.Legacy += " and $legacyPasses"; $st.Problem = "bad pass count '$raw' in $legacyPasses; counting from 0"; }
		}
	}
	return $st;
}
# Validates and commits one transition. Returns Ok, State (re-read afterwards) and Lines (log lines; problems start
# with 'ERROR: ' or 'WARN: '). Never throws.
function Set-FirstBootState( [string] $Path, [string] $From, [string] $To, [int] $Passes = 0, [string] $Why = '', [string] $ResumeTask = 'it-repo First Boot Resume' ) {
	$lines = New-Object -TypeName 'System.Collections.Generic.List[string]';
	$allowed = @{ 'Pending' = @( 'Pending', 'None' ); 'None' = @( 'None' ) };
	$cur = Get-FirstBootState -Path $Path;
	if( -not $allowed.ContainsKey( "$From" ) -or $allowed["$From"] -notcontains $To ) {
		$lines.Add( "ERROR: First boot: ILLEGAL transition $From -> $To ($Why). Nothing changed; the state is $( $cur.Phase )." );
		return [pscustomobject] @{ Ok = $false; State = $cur; Lines = $lines.ToArray() };
	}
	if( $cur.Phase -ne $From ) {
		$lines.Add( "ERROR: First boot: ILLEGAL transition $From -> $To ($Why): the state on disk is $( $cur.Phase ), not $From. Nothing changed." );
		return [pscustomobject] @{ Ok = $false; State = $cur; Lines = $lines.ToArray() };
	}
	try {
		if( $To -eq 'Pending' ) {
			$mtime = ( Get-Item -LiteralPath $Path -Force -ErrorAction 'Stop' ).LastWriteTimeUtc;
			$imaged = if( $cur.Imaged ) { $cur.Imaged } else { 'unknown date' };
			$text = "$imaged`r`nPhase=Pending`r`nPasses=$Passes`r`nUpdated=$( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' )`r`n";
			[System.IO.File]::WriteAllText( $Path, $text, [System.Text.Encoding]::ASCII );
			try { [System.IO.File]::SetLastWriteTimeUtc( $Path, $mtime ); }
			catch { $lines.Add( "WARN: First boot: could not keep the time stamp of $Path (the WinPE 72-hour re-image guard now counts from now): $( $_.Exception.Message )" ); }
			$lines.Add( "First boot: $From -> Pending, passes $Passes ($Why)." );
		} else {
			if( $From -eq 'Pending' ) { Remove-Item -LiteralPath $Path -Force -ErrorAction 'Stop'; }
			Unregister-ScheduledTask -TaskName $ResumeTask -Confirm:$false -ErrorAction 'SilentlyContinue';
			if( $From -eq 'Pending' ) { $lines.Add( "First boot complete: Pending -> None ($Why); removed $Path and task `"$ResumeTask`"." ); }
			else { $lines.Add( "First boot: None -> None ($Why); task `"$ResumeTask`" removed if it was there." ); }
		}
		if( Test-Path -LiteralPath $cur.LegacyPasses ) {
			Remove-Item -LiteralPath $cur.LegacyPasses -Force -ErrorAction 'Stop';
			$lines.Add( "First boot: removed old marker $( $cur.LegacyPasses )." );
		}
	} catch {
		$lines.Add( "ERROR: First boot: $From -> $To failed ($Why): $( $_.Exception.Message )" );
		return [pscustomobject] @{ Ok = $false; State = ( Get-FirstBootState -Path $Path ); Lines = $lines.ToArray() };
	}
	return [pscustomobject] @{ Ok = $true; State = ( Get-FirstBootState -Path $Path ); Lines = $lines.ToArray() };
}
# Transcript output for Set-FirstBootState results (main script; the worker uses Write-Log).
function Write-FirstBootLines( $Result ) {
	foreach( $l in $Result.Lines ) { if( $l -match '^(ERROR|WARN): ' ) { $l | Write-Warning; } else { $l; } }
}
$fbState = Get-FirstBootState -Path $pending;
"First boot state: $( $fbState.Phase ), passes $( $fbState.Passes )$( if( $fbState.Legacy ) { "; old markers: $( $fbState.Legacy )" } ).";
if( $fbState.Problem ) { "ERROR: First boot: $( $fbState.Problem )." | Write-Warning; }
# Old markers map to the new state once, here (same phase, same pass count).
if( $fbState.Legacy -and -not $DryRun -and -not $Lab ) {
	$r = Set-FirstBootState -Path $pending -From $fbState.Phase -To $fbState.Phase -Passes $fbState.Passes -Why "migrated $( $fbState.Legacy )" -ResumeTask $resumeTaskName;
	Write-FirstBootLines $r;
	$fbState = $r.State;
}
# Specialize's Wifi.xml holds the site Wi-Fi key in plain text. FirstLogon.ps1 deletes it after the first-boot run, but
# the old "Restart now" button restarted the PC from inside this script and killed FirstLogon.ps1 before that (a ThinkPad,
# 2026-11-06), so the file stayed on the PC. This script now deletes it itself: right after step Wi-Fi profile (its
# one chance), and here, at the start of any run without FirstBoot.pending (also cleans PCs imaged before the fix; the
# monthly task reaches them all). An interrupted first boot keeps it until the step has run. Never reads the file.
# Returns a log line, or $null when there was nothing to delete. Never throws. Also used by the worker (see $cfg).
function Remove-WifiXml( [string] $Path, [string] $Why ) {
	try {
		if( -not ( Test-Path -LiteralPath $Path -PathType 'Leaf' ) ) { return $null; }
		Remove-Item -LiteralPath $Path -Force -ErrorAction 'Stop';
		return "Removed Wifi.xml ($Path; $Why).";
	} catch { return "WARN: could not remove Wifi.xml ($Path; $Why): $( $_.Exception.Message )"; }
}
$wifiXml = "$env:SystemRoot\Setup\Scripts\Wifi.xml";
$wifiXmlEarly = $null;
if( -not $DryRun -and $fbState.Phase -ne 'Pending' ) {
	$wifiXmlEarly = Remove-WifiXml -Path $wifiXml -Why "no $pending";
	if( $wifiXmlEarly ) { $wifiXmlEarly; }
}
if( $FirstBoot -and $Resume -and $fbState.Phase -eq 'None' ) {
	if( -not $DryRun ) { Write-FirstBootLines ( Set-FirstBootState -Path $pending -From 'None' -To 'None' -Why 'resume run, no first boot in progress' -ResumeTask $resumeTaskName ); }
	try { Stop-Transcript | Out-Null; } catch {}
	$mutex.ReleaseMutex();
	exit 0;
}
if( -not $DryRun ) {
	# Keep the PC from sleeping while updates run (ES_CONTINUOUS | ES_SYSTEM_REQUIRED, cleared when this process exits).
	# The display may still turn off.
	try {
		Add-Type -Namespace 'ItRepo' -Name 'Power' -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);';
		[void] [ItRepo.Power]::SetThreadExecutionState( [uint32] 2147483649 );
	} catch { "Could not keep the PC awake: $( $_.Exception.Message )" | Write-Warning; }
	# Logs and vendor report folders older than 180 days.
	Get-ChildItem -LiteralPath $logDir -Force -ErrorAction 'SilentlyContinue' | Where-Object { $_.LastWriteTime -lt ( Get-Date ).AddDays( -180 ) } | Remove-Item -Recurse -Force -ErrorAction 'SilentlyContinue';
}
# The resume task belongs to state Pending only (Set-FirstBootState removes it on the way to None).
if( $FirstBoot -and -not $DryRun -and $fbState.Phase -ne 'Pending' ) {
	"Resume task: not registered; no first boot in progress (no $pending). This run is a single pass." | Write-Warning;
}
elseif( $FirstBoot -and -not $DryRun ) {
	try {
		$ps1 = Join-Path -Path $RepoPath -ChildPath 'Update-Workstation.ps1';
		$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$ps1`" -FirstBoot -Resume -AutoCloseSeconds 300" -WorkingDirectory $RepoPath;
		$principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel 'Highest';
		$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ( New-TimeSpan -Hours 6 ) -MultipleInstances 'IgnoreNew';
		Register-ScheduledTask -TaskName $resumeTaskName -Action $action -Trigger ( New-ScheduledTaskTrigger -AtLogOn ) -Principal $principal -Settings $settings -Force | Out-Null;
		"Resume task: registered `"$resumeTaskName`" (any admin sign-in, until $pending is gone).";
	} catch {
		"Resume task registration failed: $( $_.Exception.Message )" | Write-Warning;
	}
}

# Monthly task: second Tuesday 12:00 local time (no UTC offset, so DST follows the PC), SYSTEM, -Automatic -Headless from the repo on C:. Re-registering replaces it.
# StartWhenAvailable runs a missed start as soon as the PC is on again.
$taskResult = $null;
if( $RegisterTask ) {
	$ps1 = Join-Path -Path $RepoPath -ChildPath 'Update-Workstation.ps1';
	$taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>it-repo</Author>
    <Description>Monthly vendor driver/firmware/software updates (no BIOS) and Windows Update. Logs: $logDir</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>$( Get-Date -Format 'yyyy-MM-dd' )T12:00:00</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByMonthDayOfWeek>
        <Weeks><Week>2</Week></Weeks>
        <DaysOfWeek><Tuesday /></DaysOfWeek>
        <Months><January /><February /><March /><April /><May /><June /><July /><August /><September /><October /><November /><December /></Months>
      </ScheduleByMonthDayOfWeek>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT6H</ExecutionTimeLimit>
    <Enabled>true</Enabled>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe</Command>
      <Arguments>-NoProfile -ExecutionPolicy Bypass -File "$ps1" -Automatic -Headless</Arguments>
      <WorkingDirectory>$RepoPath</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@;
	try {
		[void] [xml] $taskXml;
		if( $DryRun ) {
			$xmlFile = Join-Path -Path $logDir -ChildPath "Task-${stamp}.xml";
			Set-Content -LiteralPath $xmlFile -Value $taskXml -Encoding 'Unicode';
			$taskResult = [pscustomobject] @{ Status = 'Skipped'; Detail = "Dry run: task XML written to $xmlFile, not registered." };
		} else {
			Register-ScheduledTask -TaskName $taskName -Xml $taskXml -Force | Out-Null;
			$t = Get-ScheduledTask -TaskName $taskName;
			$next = ( $t | Get-ScheduledTaskInfo ).NextRunTime;
			$taskResult = [pscustomobject] @{ Status = 'OK'; Detail = "Registered `"$taskName`" (SYSTEM, second Tuesday 12:00 local, -Automatic -Headless, no restart). Next run: $next" };
		}
	} catch {
		$taskResult = [pscustomobject] @{ Status = 'Failed'; Detail = "Task registration failed: $( $_.Exception.Message )" };
	}
	"Monthly task: $( $taskResult.Status ) $( $taskResult.Detail )";
}

# Power state for the BIOS step: OnBattery (a battery is present and the PC is not on mains power), HasBattery and
# Charge (lowest EstimatedChargeRemaining of the batteries, 0-100, or $null when unreadable). Never throws.
# Used by the worker (passed as text, see $cfg) and by the window's "BIOS on battery" toggle.
function Get-PowerInfo {
	$info = [pscustomobject] @{ OnBattery = $false; HasBattery = $false; Charge = $null; ChargeText = 'unknown' };
	$w = @( Get-CimInstance -ClassName 'Win32_Battery' -ErrorAction 'SilentlyContinue' );
	$known = $false;
	try {
		$b = @( Get-CimInstance -Namespace 'root\wmi' -ClassName 'BatteryStatus' -ErrorAction 'Stop' );
		if( $b.Count ) { $info.HasBattery = $true; $info.OnBattery = -not ( $b | Where-Object { $_.PowerOnline } ); $known = $true; }
	} catch {}
	# Win32_Battery BatteryStatus 1 = discharging.
	if( -not $known -and $w.Count ) { $info.OnBattery = -not ( $w | Where-Object { $_.BatteryStatus -ne 1 } ); }
	if( $w.Count ) { $info.HasBattery = $true; }
	$c = @( $w | ForEach-Object { $_.EstimatedChargeRemaining } | Where-Object { $null -ne $_ -and [int] $_ -ge 0 -and [int] $_ -le 100 } | ForEach-Object { [int] $_ } );
	if( $c.Count ) { $info.Charge = ( $c | Measure-Object -Minimum ).Minimum; $info.ChargeText = "$( $info.Charge )%"; }
	return $info;
}
# The BIOS power rule, in one place. Returns '' when the vendor step may include BIOS updates, else why not.
# Mains power: ''. On battery: skipped unless $Allow ("BIOS on battery"), and even then skipped below
# $MinCharge % or when the charge cannot be read. A BIOS flash that loses power can leave the PC unable to start.
function Get-BiosPowerRefusal( $Power, [bool] $Allow, [int] $MinCharge = 50 ) {
	if( -not $Power.OnBattery ) { return ''; }
	if( -not $Allow ) { return 'On battery: BIOS updates skipped. Plug in the charger, then sign in again (first boot) or run C:\it-repo\Run-Updates.cmd.'; }
	if( $null -eq $Power.Charge ) { return "On battery and the battery charge cannot be read: BIOS updates skipped even though 'BIOS on battery' is on. Plug in the charger."; }
	if( $Power.Charge -lt $MinCharge ) { return "On battery at $( $Power.Charge )% (below $MinCharge%): BIOS updates skipped even though 'BIOS on battery' is on. Plug in the charger."; }
	return '';
}

# State shared between the UI thread and the worker runspace.
$state = [hashtable]::Synchronized( @{
	Queue = New-Object -TypeName 'System.Collections.Concurrent.ConcurrentQueue[string]';
	Step = 'Starting'; StepNo = 0; StepCount = 4; Percent = -1; StepStarted = [datetime]::Now;
	Header = ''; Done = $false; RebootRequired = $false; SummaryText = ''; Outcome = '';
	BiosSkipped = $false; WUAgain = $false;
	# "BIOS on battery": the live value, set by -BiosOnBattery and the window's toggle. The toggle is clickable at any
	# time. The worker reads it each time it evaluates the BIOS gate (before the vendor step, and once more after
	# Windows Update when BIOS was skipped). BiosGate (display only): Off (no BIOS in this run), Open (before the vendor
	# step), Running (vendor step running), Closed (run finished). BiosRefusal: why BIOS was skipped, '' when not.
	# BiosRanOnBattery: BIOS was let through on battery. Change the value under SyncRoot.
	BiosOnBattery = [bool] $BiosOnBattery; BiosGate = $( if( $bios ) { 'Open' } else { 'Off' } );
	BiosRefusal = ''; BiosRanOnBattery = $false;
} );
$cfg = @{
	Source = $PSScriptRoot; RepoPath = $RepoPath; LogDir = $logDir; Stamp = $stamp;
	LogFile = Join-Path -Path $logDir -ChildPath "Update-${stamp}.log";
	SummaryFile = Join-Path -Path $logDir -ChildPath "Summary-${stamp}.txt";
	Transcript = $transcript; TaskResult = $taskResult;
	DryRun = [bool] $DryRun; SkipVendor = [bool] $SkipVendor; SkipWindowsUpdate = [bool] $SkipWindowsUpdate;
	Automatic = [bool] $Automatic; Bios = [bool] $bios; Headless = [bool] $Headless; Lab = [bool] $Lab; LabNoBios = [bool] ( $Lab -and -not $Reboot );
	FirstBoot = [bool] $FirstBoot; Pending = $pending; ResumeTask = $resumeTaskName;
	BiosMinCharge = 50;
	PowerFns = "function Get-PowerInfo {${function:Get-PowerInfo}}`nfunction Get-BiosPowerRefusal {${function:Get-BiosPowerRefusal}}";
	# The first-boot state functions, as text too: the worker commits the end-of-pass transition itself.
	FirstBootState = "function Get-FirstBootState {${function:Get-FirstBootState}}`nfunction Set-FirstBootState {${function:Set-FirstBootState}}";
	WifiXml = $wifiXml; WifiXmlEarly = $wifiXmlEarly;
	# The worker runs in its own runspace; it gets Remove-WifiXml as text so there is one copy.
	RemoveWifiXml = "function Remove-WifiXml {${function:Remove-WifiXml}}";
	TestVendor = $( if( $DryRun ) { $TestVendor } else { '' } );
};

#region Worker (runs in a background runspace; never touches the UI)
$worker = {
	param( $S, $Cfg );
	$ErrorActionPreference = 'Stop';
	$ProgressPreference = 'SilentlyContinue';
	$results = New-Object -TypeName 'System.Collections.ArrayList';
	. ( [scriptblock]::Create( $Cfg.RemoveWifiXml ) );
	. ( [scriptblock]::Create( $Cfg.FirstBootState ) );
	. ( [scriptblock]::Create( $Cfg.PowerFns ) );

	function Write-Log( [string] $Text, [string] $Level = 'INFO' ) {
		$line = '{0:HH:mm:ss} {1,-5} {2}' -f [datetime]::Now, $Level, $Text;
		if( $Cfg.Headless ) { Write-Host $line; } else { $S.Queue.Enqueue( $line ); }
		try { Add-Content -LiteralPath $Cfg.LogFile -Value $line -Encoding 'UTF8'; } catch {}
	}
	# True when the PC has a battery and is not on mains power (Get-PowerInfo, main script).
	function Test-OnBattery { return [bool] ( Get-PowerInfo ).OnBattery; }
	# BIOS power gate, right before the vendor step (and again for the late retry). Reads the toggle's live value and
	# applies Get-BiosPowerRefusal. The toggle is never locked: a flip while the vendor step runs only changes the setting.
	# Returns $true when BIOS updates go ahead on battery (AC check bypassed).
	# Only removes this script's own skip: no vendor flag is added, so the vendor tool or BIOS package may still refuse.
	function Invoke-BiosPowerGate {
		if( -not $Cfg.Bios ) { return $false; }
		# Lab (maintenance) PCs are desktops: no battery gate.
		if( $Cfg.Lab ) { $S.BiosSkipped = $false; $S.BiosRefusal = ''; $S.BiosRanOnBattery = $false; Write-Log 'BIOS power check: lab mode (desktop PCs), no battery gate.'; return $false; }
		$sync = $S.PSBase.SyncRoot;
		[System.Threading.Monitor]::Enter( $sync );
		try { $allow = [bool] $S.BiosOnBattery; } finally { [System.Threading.Monitor]::Exit( $sync ); }
		$pw = Get-PowerInfo;
		$S.BiosSkipped = $false; $S.BiosRefusal = ''; $S.BiosRanOnBattery = $false;
		if( -not $pw.OnBattery ) { Write-Log "BIOS power check: on mains power (battery $( if( $pw.HasBattery ) { $pw.ChargeText } else { 'none' } ))."; return $false; }
		Write-Log "BIOS power check: on battery, charge $( $pw.ChargeText ); 'BIOS on battery' is $( if( $allow ) { 'On' } else { 'Off' } ) (read now)." 'WARN';
		$refuse = Get-BiosPowerRefusal $pw $allow $Cfg.BiosMinCharge;
		if( $refuse ) { $Cfg.Bios = $false; $S.BiosSkipped = $true; $S.BiosRefusal = $refuse; Add-Result 'BIOS updates' 'Warning' $null $refuse; return $false; }
		$S.BiosRanOnBattery = $true;
		Write-Log "AC POWER CHECK BYPASSED: BIOS updates are not skipped on battery ($( $pw.Charge )%) because 'BIOS on battery' is On. Do not unplug or turn off the PC: a BIOS update that loses power can leave it unable to start." 'WARN';
		Add-Result 'BIOS updates' 'Warning' $null "AC power check bypassed: BIOS updates allowed on battery at $( $pw.Charge )%. The vendor tool or BIOS package may still refuse on battery (see the log).";
		return $true;
	}
	# The vendor tool run. Reads $cs and $online from the caller (the worker body).
	function Invoke-VendorStep {
		if( $Cfg.SkipVendor ) { Add-Result 'Vendor updates' 'Skipped' $null '-SkipVendor.'; }
		elseif( -not $online ) { Add-Result 'Vendor updates' 'Skipped' $null 'No internet.'; }
		elseif( $Cfg.TestVendor ) { Write-Log "DryRun: treating this PC as $( $Cfg.TestVendor )."; & "Invoke-$( $Cfg.TestVendor )"; }
		elseif( $cs.Manufacturer -match '^(HP|Hewlett)' ) { Invoke-HP; }
		elseif( $cs.Manufacturer -match 'Lenovo' ) { Invoke-Lenovo; }
		elseif( $cs.Manufacturer -match '^Dell' ) { Invoke-Dell; }
		else { Add-Result 'Vendor updates' 'Skipped' $null "Not an HP, Lenovo or Dell device ($( $cs.Manufacturer ))."; }
	}
	function Set-Step( [int] $No, [string] $Text ) {
		$S.StepNo = $No; $S.Step = $Text; $S.Percent = -1; $S.StepStarted = [datetime]::Now;
		Write-Log "=== Step $No of $( $S.StepCount ): $Text";
	}
	# Status: OK, Warning, Failed, Skipped.
	function Add-Result( [string] $Step, [string] $Status, $ExitCode, [string] $Detail, [string[]] $Items = @() ) {
		[void] $results.Add( [pscustomobject] @{ Step = $Step; Status = $Status; ExitCode = $ExitCode; Detail = $Detail; Items = $Items } );
		Write-Log "${Step}: $Status $( if( $null -ne $ExitCode ) { "(exit $ExitCode) " } )$Detail" $( if( $Status -eq 'Failed' ) { 'ERROR' } elseif( $Status -eq 'Warning' ) { 'WARN' } else { 'INFO' } );
	}
	# Run a staged tool only if it carries a valid signature from the expected vendor.
	function Test-VendorSignature( [string] $Path, [string] $Pattern ) {
		$sig = Get-AuthenticodeSignature -LiteralPath $Path;
		if( $sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch $Pattern ) {
			Write-Log "Signature check failed for ${Path}: $( $sig.Status ) $( $sig.SignerCertificate.Subject )" 'ERROR';
			return $false;
		}
		Write-Log "Signature OK: $( Split-Path -Path $Path -Leaf ) ($( $sig.SignerCertificate.Subject -replace ',.*$', '' ))";
		return $true;
	}
	# Start a process, log a heartbeat while it runs, return the exit code. With -Stream, log its output lines live
	# (and add them to -Capture when given).
	function Invoke-Tool( [string] $FilePath, [string] $Arguments, [string] $Label, [switch] $Stream, [System.Collections.Generic.List[string]] $Capture ) {
		Write-Log "Running: `"$FilePath`" $Arguments";
		$psi = New-Object -TypeName 'System.Diagnostics.ProcessStartInfo';
		$psi.FileName = $FilePath; $psi.Arguments = $Arguments;
		$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true;
		$psi.RedirectStandardOutput = [bool] $Stream; $psi.RedirectStandardError = [bool] $Stream;
		$p = [System.Diagnostics.Process]::Start( $psi );
		$started = [datetime]::Now;
		if( $Stream ) {
			# stderr is read in the background so a full pipe cannot block the tool.
			$errTask = $p.StandardError.ReadToEndAsync();
			while( $null -ne ( $line = $p.StandardOutput.ReadLine() ) ) {
				if( $line.Trim() ) { Write-Log "  $line"; if( $null -ne $Capture ) { $Capture.Add( $line ); } }
			}
			$p.WaitForExit();
			foreach( $e in ( $errTask.Result -split "`r?`n" ) ) { if( $e.Trim() ) { Write-Log "  $e" 'WARN'; if( $null -ne $Capture ) { $Capture.Add( $e ); } } }
		} else {
			$next = 30;
			while( -not $p.WaitForExit( 2000 ) ) {
				$sec = [int] ( [datetime]::Now - $started ).TotalSeconds;
				if( $sec -ge $next ) { Write-Log ( '{0} still running ({1:mm\:ss})' -f $Label, ( [datetime]::Now - $started ) ); $next += 30; }
			}
		}
		Write-Log ( '{0} finished after {1:hh\:mm\:ss}, exit code {2}' -f $Label, ( [datetime]::Now - $started ), $p.ExitCode );
		return $p.ExitCode;
	}
	function Test-RebootPending {
		$keys = @(
			'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending';
			'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired';
		);
		foreach( $k in $keys ) { if( Test-Path -LiteralPath $k ) { return $true; } }
		$pfro = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction 'SilentlyContinue';
		return [bool] $pfro;
	}

	# One log line per connected adapter, plus the Wi-Fi link (SSID, BSSID, signal, radio type, channel; never keys or
	# profiles). For diagnosing "no internet". Never throws.
	function Write-NetSnapshot( [string] $When ) {
		try {
			$up = @( Get-NetAdapter -ErrorAction 'Stop' | Where-Object { $_.Status -eq 'Up' } );
			if( -not $up.Count ) { Write-Log "Network ($When): no network adapter is Up." 'WARN'; }
			foreach( $a in $up ) {
				$ip = $null;
				try { $ip = Get-NetIPConfiguration -InterfaceIndex $a.ifIndex -ErrorAction 'Stop'; } catch {}
				$v4 = @( $ip.IPv4Address | Where-Object { $_ } | ForEach-Object { "$( $_.IPAddress )/$( $_.PrefixLength )" } ) -join ',';
				$gw = @( $ip.IPv4DefaultGateway | Where-Object { $_ } | ForEach-Object { $_.NextHop } ) -join ',';
				# AddressFamily 2 = IPv4.
				$dns = @( $ip.DNSServer | Where-Object { $_ -and $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses } ) -join ',';
				Write-Log ( 'Network ({0}): {1} [{2}] {3} {4}; IPv4 {5}; gateway {6}; DNS {7}' -f $When, $a.Name, $a.InterfaceDescription, $a.Status, $a.LinkSpeed,
					$( if( $v4 ) { $v4 } else { 'none' } ), $( if( $gw ) { $gw } else { 'none' } ), $( if( $dns ) { $dns } else { 'none' } ) );
			}
		} catch { Write-Log "Network ($When): adapter snapshot failed: $( $_.Exception.Message )" 'WARN'; }
		try {
			$wifi = @(); $cur = '';
			$out = @( & "$env:SystemRoot\System32\netsh.exe" 'wlan' 'show' 'interfaces' );
			foreach( $line in $out ) {
				if( "$line" -match '^\s*(Name|State|SSID|AP BSSID|BSSID|Radio type|Channel|Signal)\s*:\s*(.*?)\s*$' ) {
					if( $Matches[1] -eq 'Name' -and $cur ) { $wifi += $cur; $cur = ''; }
					$cur += "$( $Matches[1] ) $( $Matches[2] ); ";
				}
			}
			if( $cur ) { $wifi += $cur; }
			if( -not $wifi.Count ) {
				# Unelevated on Windows 11 24H2+, netsh needs location permission or elevation to show WLAN details.
				$note = if( ( $out -join ' ' ) -match 'location permission|requires elevation' ) { 'netsh needs location permission or elevation' } else { "$( @( $out | Where-Object { "$_".Trim() } )[0] )".Trim() };
				Write-Log "Wi-Fi ($When): no Wi-Fi details from netsh wlan show interfaces ($note).";
			}
			foreach( $w in $wifi ) { Write-Log "Wi-Fi ($When): $( $w.TrimEnd( '; ' ) )"; }
		} catch { Write-Log "Wi-Fi ($When): netsh wlan show interfaces failed: $( $_.Exception.Message )" 'WARN'; }
	}

	# HTTP connection test with a hard cap. Invoke-WebRequest -TimeoutSec does not cover DNS lookup or proxy
	# auto-detection, so a probe started while offline could hang and the internet wait never ended even after the
	# network came up. HttpClient starts the request on a pool thread, so Wait() is a real limit even if DNS or proxy
	# lookup blocks. Returns $null when online, else the reason.
	function Test-HttpProbe {
		$hc = New-Object -TypeName 'System.Net.Http.HttpClient';
		try {
			$hc.Timeout = [timespan]::FromSeconds( 10 );
			$hc.DefaultRequestHeaders.CacheControl = New-Object -TypeName 'System.Net.Http.Headers.CacheControlHeaderValue' -Property @{ NoCache = $true };
			$t = $hc.GetStringAsync( 'http://www.msftconnecttest.com/connecttest.txt' );
			if( -not $t.Wait( 12000 ) ) { $hc.CancelPendingRequests(); return 'connection test timed out'; }
			if( $t.Result.Trim() -eq 'Microsoft Connect Test' ) { return $null; }
			return 'connection test got an unexpected page (captive portal or proxy sign-in?)';
		} catch {
			if( $_.Exception.GetBaseException() -is [System.Threading.Tasks.TaskCanceledException] ) { return 'connection test timed out'; }
			return $_.Exception.GetBaseException().Message;
		} finally { $hc.Dispose(); }
	}
	# Windows' own internet detection (NCSI).
	function Test-NcsiInternet {
		return [bool] @( Get-NetConnectionProfile -ErrorAction 'SilentlyContinue' | Where-Object { "$( $_.IPv4Connectivity ) $( $_.IPv6Connectivity )" -match 'Internet' } ).Count;
	}
	# TCP connect with a hard cap; a host name also proves DNS works. Returns $null when it connects, else the reason.
	function Test-TcpReach( [string] $HostName, [int] $Port, [int] $TimeoutMs ) {
		$tc = New-Object -TypeName 'System.Net.Sockets.TcpClient';
		try {
			$t = $tc.ConnectAsync( $HostName, $Port );
			if( -not $t.Wait( $TimeoutMs ) ) { return "TCP $Port to $HostName timed out after $( $TimeoutMs / 1000 ) s"; }
			return $null;
		} catch { return "TCP $Port to ${HostName} failed: $( $_.Exception.GetBaseException().Message )"; }
		finally { try { $tc.Close(); } catch {} }
	}
	# One internet check. NCSI alone is not trusted: on one PC (2026-11-03) it said "Internet" while the network was
	# down, and the Lenovo and Windows Update downloads then failed. So NCSI counts only when a TCP connect also works.
	function Test-InternetOnce {
		$tcpHost = 'download.lenovo.com';
		$why = Test-HttpProbe;
		if( -not $why ) { return [pscustomobject] @{ Online = $true; Why = $null; Detail = 'Connected.' }; }
		if( Test-NcsiInternet ) {
			$tcp = Test-TcpReach $tcpHost 443 5000;
			if( -not $tcp ) {
				Write-Log "Connection test failed ($why), but Windows reports internet access and TCP 443 to $tcpHost works. Continuing.";
				return [pscustomobject] @{ Online = $true; Why = $why; Detail = "Connected (Windows NCSI + TCP 443 to $tcpHost; HTTP test URL failed: $why)." };
			}
			$why = "$why; Windows reports internet access, but $tcp";
		}
		return [pscustomobject] @{ Online = $false; Why = $why; Detail = $null };
	}

	# USB Wi-Fi dongles in driver-CD mode. The TP-Link Archer TX20U Plus starts as a Realtek driver CD
	# (USB\VID_0BDA&PID_1A2B: a ~16 MB volume labelled TP-Link) and becomes the Wi-Fi adapter (USB\VID_2357&PID_013F)
	# only after a media eject. Its driver's switch service (RTUsbSwSrvc) is installed only once the Wi-Fi ID has been
	# seen, so on a freshly imaged PC nothing switches it. Explorer's "Safely remove" does not switch it; an eject does.
	# Picks the drive letters to eject. Narrow on purpose: a known label or drive model, CD-ROM or removable, at most
	# 64 MB, never labelled DEPLOY or DEPLOY-<id> (the deploy USB) and never an excluded letter (system drive, this script's drive).
	function Select-SwitchCdVolume( $Volumes, [hashtable] $Models, [string[]] $Exclude ) {
		$labels = @( 'TP-Link' );
		$modelPattern = '^RTK Driver Storage';
		foreach( $v in @( $Volumes ) ) {
			$l = "$( $v.DriveLetter )".Trim().ToUpper();
			if( $l -notmatch '^[A-Z]$' -or $Exclude -contains $l ) { continue; }
			if( "$( $v.FileSystemLabel )" -match '^DEPLOY(-\d+)?$' ) { continue; }
			if( @( 'CD-ROM', 'Removable' ) -notcontains "$( $v.DriveType )" ) { continue; }
			if( -not $v.Size -or $v.Size -gt 64MB ) { continue; }
			if( $labels -contains "$( $v.FileSystemLabel )" -or "$( $Models[ $l ] )" -match $modelPattern ) { $l; }
		}
	}
	# Media eject through the shell (the method proven on the TX20U Plus), in a short STA child process with a hard
	# cap: this worker runs in an MTA runspace. Returns $null on success, else the reason.
	function Invoke-EjectVolume( [string] $Letter ) {
		if( $Letter -notmatch '^[A-Za-z]$' ) { return "bad drive letter '$Letter'"; }
		$cmd = "`$i = ( New-Object -ComObject 'Shell.Application' ).Namespace( 17 ).ParseName( '${Letter}:' ); if( `$i ) { `$i.InvokeVerb( 'Eject' ); } else { exit 2; }";
		$enc = [Convert]::ToBase64String( [Text.Encoding]::Unicode.GetBytes( $cmd ) );
		$p = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList "-NoProfile -NonInteractive -STA -EncodedCommand $enc" -WindowStyle 'Hidden' -PassThru;
		if( -not $p.WaitForExit( 20000 ) ) { try { $p.Kill(); } catch {}; return 'eject timed out after 20 s'; }
		if( $p.ExitCode -eq 2 ) { return "drive ${Letter}: not found by the shell"; }
		if( $p.ExitCode ) { return "eject exit code $( $p.ExitCode )"; }
		return $null;
	}
	# Ejects any matching driver CD, then waits up to 30 s for a USB network adapter. Never fails the run.
	function Invoke-UsbWifiSwitch {
		$step = 'USB Wi-Fi switch';
		try {
			$cdDev = @( Get-PnpDevice -PresentOnly -ErrorAction 'SilentlyContinue' | Where-Object { $_.InstanceId -match '^USB\\VID_0BDA&PID_1A2B(\\|&|$)' } );
			$vols = @( Get-Volume -ErrorAction 'SilentlyContinue' );
			$models = @{};
			try { foreach( $c in @( Get-CimInstance -ClassName 'Win32_CDROMDrive' -ErrorAction 'Stop' ) ) { if( $c.Drive ) { $models[ "$( $c.Drive )".TrimEnd( ':' ).ToUpper() ] = "$( $c.Caption )"; } } } catch {}
			foreach( $v in $vols ) {
				if( "$( $v.DriveType )" -eq 'Removable' -and $v.DriveLetter ) {
					try { $models[ "$( $v.DriveLetter )".ToUpper() ] = "$( ( Get-Partition -DriveLetter $v.DriveLetter -ErrorAction 'Stop' | Get-Disk -ErrorAction 'Stop' ).FriendlyName )"; } catch {}
				}
			}
			$exclude = @( "$env:SystemDrive".TrimEnd( ':' ).ToUpper() );
			if( $Cfg.Source -match '^([A-Za-z]):' ) { $exclude += $Matches[1].ToUpper(); }
			$letters = @( Select-SwitchCdVolume $vols $models $exclude );
			if( -not $letters.Count ) {
				if( $cdDev.Count ) { Add-Result $step 'Warning' $null "A Realtek driver-CD device ($( $cdDev[0].InstanceId )) is present, but no matching volume was found to eject. Eject its drive in File Explorer (not Safely Remove), or unplug and replug it."; }
				else { Write-Log 'USB Wi-Fi switch: no driver-CD volume of a known USB Wi-Fi dongle.'; }
				return;
			}
			$names = ( $letters | ForEach-Object { "${_}:" } ) -join ', ';
			Write-Log "USB Wi-Fi switch: driver-CD volume(s) $names; Realtek driver-CD device present: $( [bool] $cdDev.Count ).";
			if( $Cfg.DryRun ) { Add-Result $step 'Skipped' $null "Dry run: would eject $names (driver CD of a USB Wi-Fi dongle)."; return; }
			$before = @( Get-PnpDevice -PresentOnly -ErrorAction 'SilentlyContinue' | Where-Object { $_.InstanceId -match '^USB\\VID_' } | ForEach-Object { $_.InstanceId } );
			$ejectErr = @();
			foreach( $l in $letters ) {
				Write-Log "Ejecting ${l}: so the USB Wi-Fi dongle switches to Wi-Fi mode.";
				$e = Invoke-EjectVolume $l;
				if( $e ) { $ejectErr += "${l}: $e"; Write-Log "Eject ${l}: $e" 'WARN'; }
			}
			$started = [datetime]::Now; $net = @(); $new = @();
			do {
				Start-Sleep -Seconds 2;
				$new = @( Get-PnpDevice -PresentOnly -ErrorAction 'SilentlyContinue' | Where-Object { $_.InstanceId -match '^USB\\VID_' -and $_.InstanceId -notmatch '^USB\\VID_0BDA&PID_1A2B' -and $before -notcontains $_.InstanceId } );
				$net = @( $new | Where-Object { $_.Class -eq 'Net' -and $_.Status -eq 'OK' } );
			} while( -not $net.Count -and ( [datetime]::Now - $started ).TotalSeconds -lt 30 );
			$sec = [int] ( [datetime]::Now - $started ).TotalSeconds;
			foreach( $d in $new ) { Write-Log "  New USB device after the eject: $( $d.InstanceId ) [$( $d.Class )] $( $d.FriendlyName ) status $( $d.Status )"; }
			$still = @( Get-Volume -ErrorAction 'SilentlyContinue' | Where-Object { $letters -contains "$( $_.DriveLetter )".ToUpper() -and $_.Size } ).Count;
			$tail = "$( if( $ejectErr.Count ) { " Eject problems: $( $ejectErr -join '; ' )." } )$( if( $still ) { ' The driver-CD volume is still there.' } )";
			if( $net.Count ) {
				$a = $net[0];
				$nic = ''; try { $nic = ( Get-NetAdapter -ErrorAction 'Stop' | Where-Object { $_.PnPDeviceID -eq $a.InstanceId } | Select-Object -First 1 ).Name; } catch {}
				Add-Result $step 'OK' $null "Ejected $names; Wi-Fi adapter ready after $sec s: $( $a.FriendlyName ) ($( $a.InstanceId ))$( if( $nic ) { ", adapter '$nic'" } ).$tail";
			} elseif( $new.Count ) {
				Add-Result $step 'Warning' $null "Ejected $names; $( $new[0].InstanceId ) appeared but has no working driver (status $( $new[0].Status )). Add a driver for its hardware ID to `$WinPEDriver`$.$tail";
			} else {
				Add-Result $step 'Warning' $null "Ejected $names, but no new USB network adapter appeared within 30 s.$tail Unplug and replug the dongle, or eject its drive in File Explorer.";
			}
		} catch { Add-Result $step 'Warning' $null "Skipped after an error: $( $_.Exception.Message )"; }
	}

	# Adds the site Wi-Fi profile from specialize's Wifi.xml when specialize could not: on a PC whose only Wi-Fi
	# is a USB dongle, the dongle was still in driver-CD mode then, so "netsh wlan add profile" found no wireless
	# interface. Invoke-WifiProfileStep deletes Wifi.xml right after this (FirstLogon.ps1 too, as a backstop). Runs only while Wifi.xml exists (first
	# boot); the profile then stays in the WLAN store for later runs. WLAN profiles are per interface (a dongle added
	# later does not get the profile specialize added to the built-in card), so each Wi-Fi adapter is checked. netsh exit
	# codes are not reliable here (show profiles exits 1 for an interface with no profiles, 0 for an unknown one), so
	# the result is judged from its output. Not every adapter Windows lists as Wi-Fi is a WLAN interface: on a ThinkPad
	# (2026-11-06) 'Wi-Fi 2' and 'Wi-Fi 5' got "There is no such wireless interface on the system." next to the working
	# built-in 'Wi-Fi', and the step warned on every run. So when WlanSvc knows at least one interface, adapters it does
	# not know are ignored (one INFO line, no add, no retries); only when it knows none are they tried with retries.
	# The profile name (the SSID, from the site config via build-autounattend.py) is read from Wifi.xml itself by
	# Get-WifiProfileName, so no SSID is written in this script.
	# Reads only profile names from netsh, never the key (no key=clear), and never copies Wifi.xml. Never fails the run.
	function Get-WifiProfileName( [string] $XmlPath ) {
		# Reads only the profile's first <name> element (it comes before the key) and stops there: the key is never
		# parsed, stored or logged. $null when the file cannot be read or has no name.
		$r = $null;
		try {
			$set = New-Object -TypeName 'System.Xml.XmlReaderSettings'; $set.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit;
			$r = [System.Xml.XmlReader]::Create( $XmlPath, $set );
			if( $r.ReadToFollowing( 'name', 'http://www.microsoft.com/networking/WLAN/profile/v1' ) ) { $n = $r.ReadElementContentAsString().Trim(); if( $n ) { return $n; } }
		} catch { } finally { if( $r ) { $r.Dispose(); } }
		return $null;
	}
	function Add-WifiProfile( [string] $XmlPath = "$env:SystemRoot\Setup\Scripts\Wifi.xml", [string] $Netsh = "$env:SystemRoot\System32\netsh.exe", [int] $RetrySeconds = 5 ) {
		$step = 'Wi-Fi profile';
		try {
			if( -not ( Test-Path -LiteralPath $XmlPath -PathType 'Leaf' ) ) { Write-Log "Wi-Fi profile: $XmlPath not present (removed after first boot); nothing to add."; return; }
			$name = Get-WifiProfileName $XmlPath;
			if( -not $name ) { Add-Result $step 'Warning' $null "Could not read the profile name from $XmlPath; no profile added. Join the Wi-Fi from the Wi-Fi icon."; return; }
			# Wi-Fi adapters (NdisPhysicalMedium 9 = native 802.11); a USB dongle first, as it is the likely reason specialize
			# failed. Not virtual ones (Wi-Fi Direct), and not ones that are gone (a dongle unplugged) or disabled.
			$wlan = @( Get-NetAdapter -ErrorAction 'SilentlyContinue' |
				Where-Object { ( $_.NdisPhysicalMedium -eq 9 -or "$( $_.PhysicalMediaType )" -eq 'Native 802.11' ) -and $_.Virtual -ne $true -and @( 'Not Present', 'Disabled' ) -notcontains "$( $_.Status )" } |
				Sort-Object -Property @{ Expression = { "$( $_.PnPDeviceID )" -notmatch '^USB\\' } }, @{ Expression = { $_.Status -ne 'Up' } }, 'Name' );
			if( -not $wlan.Count ) { Add-Result $step 'Skipped' $null "No Wi-Fi adapter found; $name profile not added. Plug in the Wi-Fi dongle or a network cable, then run C:\it-repo\Run-Updates.cmd."; return; }
			# $true: the interface has the profile; $false: it has not; $null: WlanSvc does not know the interface (yet).
			$has = {
				param( [string] $Nic )
				$o = @( & $Netsh 'wlan' 'show' 'profiles' "interface=$Nic" );
				if( -not ( $o | Where-Object { "$_" -match '^\s*Profiles on interface ' } ) ) { return $null; }
				return [bool] ( $o | Where-Object { "$_" -match "^\s*[^:]*Profile\s*:\s*$( [regex]::Escape( $name ) )\s*$" } );
			};
			$wlanState = @{};
			foreach( $a in $wlan ) { $wlanState[ "$( $a.Name )" ] = & $has "$( $a.Name )"; }
			$real = @( $wlan | Where-Object { $null -ne $wlanState[ "$( $_.Name )" ] } | ForEach-Object { "$( $_.Name )" } );
			$unknown = @( $wlan | Where-Object { $null -eq $wlanState[ "$( $_.Name )" ] } | ForEach-Object { "$( $_.Name )" } );
			if( $real.Count ) {
				if( $unknown.Count ) { Write-Log "Wi-Fi profile: ignored $( ( $unknown | ForEach-Object { "'$_'" } ) -join ', ' ): not a WLAN interface (There is no such wireless interface on the system)."; }
				$need = @( $real | Where-Object { -not $wlanState[ $_ ] } );
				if( -not $need.Count ) { Add-Result $step 'Skipped' $null "$name profile already present on $( ( $real | ForEach-Object { "'$_'" } ) -join ', ' )."; return; }
			} else {
				# WlanSvc knows no Wi-Fi interface yet (a dongle that has just switched): try them all, with retries below.
				$need = $unknown;
			}
			if( $Cfg.DryRun ) { Add-Result $step 'Skipped' $null "Dry run: would add the $name profile from $XmlPath to $( ( $need | ForEach-Object { "'$_'" } ) -join ', ' ) and connect."; return; }
			# A Wi-Fi adapter that has just appeared can take a few seconds to register with WlanSvc: up to 3 tries each.
			$added = @(); $why = @();
			foreach( $nic in $need ) {
				$ok = $false; $last = '';
				for( $i = 1; $i -le 3 -and -not $ok; $i++ ) {
					$out = @( & $Netsh 'wlan' 'add' 'profile' "filename=$XmlPath" "interface=$nic" 'user=all' ); $code = $LASTEXITCODE;
					$first = "$( @( $out | Where-Object { "$_".Trim() } )[0] )".Trim();
					if( $first.Length -gt 200 ) { $first = $first.Substring( 0, 200 ); }
					if( ( & $has $nic ) -eq $true ) { $ok = $true; Write-Log "Wi-Fi profile: added $name on '$nic' (try $i): $first"; }
					else { $last = "exit $code$( if( $first ) { ": $first" } )"; Write-Log "Wi-Fi profile: add on '$nic' try $i failed ($last)." 'WARN'; if( $i -lt 3 ) { Start-Sleep -Seconds $RetrySeconds; } }
				}
				if( $ok ) { $added += $nic; } else { $why += "'$nic': $last"; }
			}
			if( -not $added.Count ) { Add-Result $step 'Warning' $null "Could not add the $name profile ($( $why -join '; ' )). Join $name from the Wi-Fi icon."; return; }
			# The profile is connectionMode auto, so Windows also joins on its own once the network is seen; the request
			# just makes it quicker. A freshly started adapter may not have scanned yet: up to 3 tries.
			$nic = $added[0]; $conn = ''; $cwhy = '';
			for( $i = 1; $i -le 3 -and -not $conn; $i++ ) {
				$out = @( & $Netsh 'wlan' 'connect' "name=$name" "ssid=$name" "interface=$nic" ); $code = $LASTEXITCODE;
				$first = "$( @( $out | Where-Object { "$_".Trim() } )[0] )".Trim();
				if( $first.Length -gt 200 ) { $first = $first.Substring( 0, 200 ); }
				if( $code -eq 0 -and $first -match 'completed successfully' ) { $conn = "connect requested on '$nic' (try $i)"; }
				else { $cwhy = "exit $code$( if( $first ) { ": $first" } )"; Write-Log "Wi-Fi profile: connect try $i on '$nic' failed ($cwhy)." 'WARN'; if( $i -lt 3 ) { Start-Sleep -Seconds $RetrySeconds; } }
			}
			$on = ( $added | ForEach-Object { "'$_'" } ) -join ', ';
			$tail = "$( if( $why.Count ) { " Not added on $( $why -join '; ' )." } )";
			if( $conn ) { Add-Result $step 'OK' $null "Added the $name profile (all users) on $on; $conn.$tail"; }
			else { Add-Result $step 'OK' $null "Added the $name profile (all users) on $on; connect on '$nic' failed ($cwhy). Windows joins $name by itself when it is in range.$tail"; }
		} catch { Add-Result $step 'Warning' $null "Skipped after an error: $( $_.Exception.Message )"; }
	}

	# Step Wi-Fi profile, then delete Wifi.xml whatever its result (OK, Skipped, Warning, even a throw): the step had its
	# one chance (a warning tells the user to join by hand), and the file holds the key in plain text.
	function Invoke-WifiProfileStep {
		try { Add-WifiProfile -XmlPath $Cfg.WifiXml; }
		finally {
			if( -not $Cfg.DryRun ) {
				$m = Remove-WifiXml -Path $Cfg.WifiXml -Why 'after step Wi-Fi profile';
				if( $m -like 'WARN: *' ) { Write-Log $m.Substring( 6 ) 'WARN'; } elseif( $m ) { Write-Log $m; }
			}
		}
	}

	function Invoke-HP {
		$hpDir = Join-Path -Path $Cfg.RepoPath -ChildPath 'HP';
		$hpiaDir = Join-Path -Path $hpDir -ChildPath 'HPIA';
		$hpia = Join-Path -Path $hpiaDir -ChildPath 'HPImageAssistant.exe';
		$setup = Get-ChildItem -LiteralPath $hpDir -Filter 'hp-hpia-*.exe' -ErrorAction 'SilentlyContinue' | Sort-Object -Property 'Name' -Descending | Select-Object -First 1;
		if( -not ( Test-Path -LiteralPath $hpia ) ) {
			if( -not $setup ) { Add-Result 'HP Image Assistant' 'Failed' $null "No hp-hpia-*.exe in $hpDir."; return; }
			if( -not ( Test-VendorSignature $setup.FullName 'O=HP Inc\.' ) ) { Add-Result 'HP Image Assistant' 'Failed' $null 'Bad signature on the HPIA package.'; return; }
			if( $Cfg.DryRun ) { Write-Log "DryRun: would extract $( $setup.Name ) to $hpiaDir and run HP Image Assistant."; Add-Result 'HP Image Assistant' 'Skipped' $null 'Dry run.'; return; }
			# The HPIA download is a SoftPaq: /s /e /f extracts it silently.
			[void] ( Invoke-Tool $setup.FullName "/s /e /f `"$hpiaDir`"" 'HPIA extraction' );
			for( $i = 0; $i -lt 30 -and -not ( Test-Path -LiteralPath $hpia ); $i++ ) { Start-Sleep -Seconds 2; }
			if( -not ( Test-Path -LiteralPath $hpia ) ) { Add-Result 'HP Image Assistant' 'Failed' $null "Extraction did not produce $hpia."; return; }
		}
		if( -not ( Test-VendorSignature $hpia 'O=HP Inc\.' ) ) { Add-Result 'HP Image Assistant' 'Failed' $null 'Bad signature on HPImageAssistant.exe.'; return; }
		if( $Cfg.DryRun ) { if( $Cfg.LabNoBios ) { Write-Log 'DryRun (lab mode): would run HPIA /Category:Drivers,Software /Action:Install /Silent /Noninteractive (no restart option, no BIOS, no firmware).'; } Write-Log "DryRun: would run HP Image Assistant ($( if( $Cfg.Bios ) { 'BIOS,' } )$( if( $Cfg.Automatic ) { 'Drivers,Firmware,Software' } else { 'Drivers,Firmware' } ))."; Add-Result 'HP Image Assistant' 'Skipped' $null 'Dry run.'; return; }

		$report = Join-Path -Path $Cfg.LogDir -ChildPath "HPIA-$( $Cfg.Stamp )";
		$softpaqs = Join-Path -Path $hpDir -ChildPath 'SoftPaqs';
		# Manual: BIOS, drivers, firmware. Automatic: plus HP software; BIOS only with -IncludeBios.
		$category = if( $Cfg.Automatic ) { 'Drivers,Firmware,Software' } else { 'Drivers,Firmware' };
		if( $Cfg.Bios ) { $category = "BIOS,$category"; }
		# Lab update: no BIOS and no firmware either (it can stage for the next restart).
		if( $Cfg.LabNoBios ) { $category = 'Drivers,Software'; Write-Log "Lab mode: HPIA categories $category (no BIOS, no firmware)."; }
		# HPIA does not restart the PC with these arguments.
		$code = Invoke-Tool $hpia ( @(
			'/Operation:Analyze';
			"/Category:$category";
			'/Selection:All';
			'/Action:Install';
			'/Silent';
			'/Noninteractive';
			"/ReportFolder:`"$report`"";
			"/SoftpaqDownloadFolder:`"$softpaqs`"";
		) -join ' ' ) 'HP Image Assistant';
		Remove-Item -LiteralPath $softpaqs -Recurse -Force -ErrorAction 'SilentlyContinue';

		# Per-SoftPaq results from the JSON report.
		$items = @();
		$json = Get-ChildItem -LiteralPath $report -Filter '*.json' -Recurse -ErrorAction 'SilentlyContinue' | Sort-Object -Property 'LastWriteTime' -Descending | Select-Object -First 1;
		if( $json ) {
			try {
				$data = Get-Content -LiteralPath $json.FullName -Raw | ConvertFrom-Json;
				foreach( $r in @( $data.HPIA.Recommendations ) ) {
					if( -not $r ) { continue; }
					$items += '{0} {1} {2}: {3} ({4})' -f $r.SoftPaqID, $r.Name, $r.RecommendationValue, $r.Remediation.Status, $r.Remediation.ReturnCode;
					if( $r.Remediation.ReturnCode -eq 3010 -or $r.Remediation.ReturnDescription -match 'REBOOT' ) { $S.RebootRequired = $true; }
				}
			} catch { Write-Log "Could not read HPIA report $( $json.FullName ): $_" 'WARN'; }
		}
		foreach( $i in $items ) { Write-Log "  $i"; }
		$meaning = switch( $code ) {
			0 { 'Success.' } 256 { 'Analysis found no recommendations (up to date).' } 257 { 'No recommendations selected.' }
			3010 { 'Installed; restart required.' } 3020 { 'One or more SoftPaqs failed to install.' }
			4096 { 'Platform not supported.' } 4097 { 'Invalid parameters.' } 4098 { 'No internet connection.' }
			default { 'See the HPIA report and log.' }
		};
		if( $code -eq 3010 ) { $S.RebootRequired = $true; }
		$status = if( $code -in 0, 256, 257, 3010 ) { 'OK' } elseif( $code -eq 3020 ) { 'Warning' } else { 'Failed' };
		Add-Result 'HP Image Assistant' $status $code "$meaning Report: $report" $items;
	}

	# Thin Installer's per-package results for this run: WMI root\Lenovo Lenovo_Updates (written by -exporttowmi), else
	# update_history.txt in the copied logs if Thin Installer wrote it during this run (lines "id %-% title %-% status
	# %-% ..."). Statuses seen on a 21QR: InstallSuccess, NotApplicable. Known = $false when neither is readable.
	function Get-LenovoResults( [string] $TiLogs, [datetime] $Since ) {
		try {
			$rows = @( Get-CimInstance -Namespace 'root\Lenovo' -ClassName 'Lenovo_Updates' -ErrorAction 'Stop' |
				ForEach-Object { [pscustomobject] @{ PackageID = "$( $_.PackageID )"; Title = "$( $_.Title )"; Status = "$( $_.Status )" } } );
			return [pscustomobject] @{ Known = $true; Source = 'WMI'; Rows = $rows };
		} catch { Write-Log 'No Thin Installer results in WMI (root\Lenovo Lenovo_Updates); trying update_history.txt.' 'WARN'; }
		$h = Get-Item -LiteralPath ( Join-Path -Path $TiLogs -ChildPath 'update_history.txt' ) -ErrorAction 'SilentlyContinue';
		if( $h -and $h.LastWriteTime -ge $Since ) {
			$rows = @( Get-Content -LiteralPath $h.FullName -ErrorAction 'SilentlyContinue' | Where-Object { $_ -match ' %-% ' } | ForEach-Object {
				$f = $_ -split ' %-% '; [pscustomobject] @{ PackageID = $f[0].Trim(); Title = $f[1].Trim(); Status = $f[2].Trim() } } );
			return [pscustomobject] @{ Known = $true; Source = 'update_history.txt'; Rows = $rows };
		}
		Write-Log 'No Thin Installer results for this run (no WMI, no fresh update_history.txt); see the copied logs.' 'WARN';
		return [pscustomobject] @{ Known = $false; Source = ''; Rows = @() };
	}

	# Which packages this run installed, and which of them need a restart. The reboot type comes from the package XML
	# Get-LnvUpdates.ps1 saved in the repository (<repo>\<id>\<id>_*.xml, Package/Reboot/@type; 5 already turned into 3
	# by -RT5toRT3). Type 0 = no restart; any other type, or an unreadable XML, counts as needing one.
	function Get-LenovoRebootInfo( $Rows, [string] $RepoPath ) {
		$installed = @( $Rows | Where-Object { $_.Status -match 'Success' -and $_.Status -notmatch 'Fail' } );
		$need = @( foreach( $r in $installed ) {
			$type = $null;
			try {
				$x = Get-ChildItem -LiteralPath ( Join-Path -Path $RepoPath -ChildPath $r.PackageID ) -Filter '*.xml' -ErrorAction 'Stop' | Select-Object -First 1;
				if( $x ) { $type = "$( ( [xml] ( Get-Content -LiteralPath $x.FullName -Raw ) ).Package.Reboot.type )"; }
			} catch {}
			if( $type -ne '0' ) { "$( $r.PackageID ) reboot type $( if( $type ) { $type } else { 'unknown' } )" }
		} );
		return [pscustomobject] @{ Installed = $installed; NeedReboot = $need };
	}

	function Invoke-Lenovo {
		$lnDir = Join-Path -Path $Cfg.RepoPath -ChildPath 'Lenovo';
		$lnScript = Join-Path -Path $lnDir -ChildPath 'Get-LnvUpdates.ps1';
		$tiExe = Join-Path -Path ${env:ProgramFiles(x86)} -ChildPath 'Lenovo\ThinInstaller\ThinInstaller.exe';
		$tiSetup = Get-ChildItem -LiteralPath $lnDir -Filter 'lenovo_thininstaller_*.exe' -ErrorAction 'SilentlyContinue' | Sort-Object -Property 'Name' -Descending | Select-Object -First 1;
		if( -not ( Test-Path -LiteralPath $lnScript ) ) { Add-Result 'Lenovo Thin Installer' 'Failed' $null "Missing $lnScript."; return; }
		if( -not ( Test-Path -LiteralPath $tiExe ) ) {
			if( -not $tiSetup ) { Add-Result 'Lenovo Thin Installer' 'Failed' $null "No lenovo_thininstaller_*.exe in $lnDir."; return; }
			if( -not ( Test-VendorSignature $tiSetup.FullName 'O=Lenovo' ) ) { Add-Result 'Lenovo Thin Installer' 'Failed' $null 'Bad signature on the Thin Installer setup.'; return; }
			if( $Cfg.DryRun ) { Write-Log "DryRun: would install $( $tiSetup.Name ) and run Get-LnvUpdates.ps1."; Add-Result 'Lenovo Thin Installer' 'Skipped' $null 'Dry run.'; return; }
			# Thin Installer installs to %ProgramFiles(x86)%\Lenovo\ThinInstaller, the path Get-LnvUpdates.ps1 expects.
			[void] ( Invoke-Tool $tiSetup.FullName '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' 'Thin Installer setup' );
			if( -not ( Test-Path -LiteralPath $tiExe ) ) { Add-Result 'Lenovo Thin Installer' 'Failed' $null "Setup did not produce $tiExe."; return; }
		}
		if( -not ( Test-VendorSignature $tiExe 'O=Lenovo' ) ) { Add-Result 'Lenovo Thin Installer' 'Failed' $null 'Bad signature on ThinInstaller.exe.'; return; }
		# Package types: 1 application, 2 driver, 3 BIOS, 4 firmware. Automatic adds applications; BIOS only with -IncludeBios.
		$types = ( @( if( $Cfg.Automatic ) { '1' } ) + '2' + @( if( $Cfg.Bios ) { '3' } ) + '4' ) -join ',';
		# Reboot types in the local repository: 0 none, 3 needs a restart, 5 delayed forced (turned into 3 by -RT5toRT3).
		$rtypes = '0,3,5'; $rt5 = ' -RT5toRT3';
		# Lab update: applications and drivers only (no BIOS 3, no firmware 4). Thin Installer runs with -noreboot.
		if( $Cfg.LabNoBios ) { $types = '1,2'; Write-Log "Lab mode: Lenovo package types $types (no BIOS, no firmware); Thin Installer runs with -noreboot."; }
		if( $Cfg.DryRun ) { Write-Log "DryRun: would run Get-LnvUpdates.ps1 -PackageTypes $types -RebootTypes $rtypes$rt5 -Install."; Add-Result 'Lenovo Thin Installer' 'Skipped' $null 'Dry run.'; return; }

		# Builds a local repository for this machine type (drivers, BIOS, firmware) and runs Thin Installer with -noreboot.
		# Run in a child process: the sample script calls exit, and its output is streamed into the window.
		$lnOut = New-Object -TypeName 'System.Collections.Generic.List[string]';
		$lnStart = [datetime]::Now;
		$code = Invoke-Tool "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -ExecutionPolicy Bypass -File `"$lnScript`" -PackageTypes $types -RebootTypes $rtypes$rt5 -Install" 'Get-LnvUpdates.ps1' -Stream -Capture $lnOut;
		$tiLogs = Join-Path -Path $Cfg.LogDir -ChildPath "ThinInstaller-$( $Cfg.Stamp )";
		New-Item -Path $tiLogs -ItemType 'Directory' -Force | Out-Null;
		Copy-Item -Path ( Join-Path -Path ${env:ProgramFiles(x86)} -ChildPath 'Lenovo\ThinInstaller\logs\*' ) -Destination $tiLogs -Recurse -Force -ErrorAction 'SilentlyContinue';
		$tiRepo = "$env:ProgramData\Lenovo\ThinInstaller\Repository";
		Copy-Item -LiteralPath "$tiRepo\ti-auto-repo.log" -Destination $tiLogs -Force -ErrorAction 'SilentlyContinue';

		# Per-package results of this run (WMI from -exporttowmi, else this run's update_history.txt). Reboot types are
		# read from the repository's package XMLs, so this must run before the repository is emptied below.
		$res = Get-LenovoResults -TiLogs $tiLogs -Since $lnStart;
		$rb = Get-LenovoRebootInfo -Rows $res.Rows -RepoPath $tiRepo;
		# Downloaded packages; Get-LnvUpdates rebuilds the repository each run but needs the folder to exist.
		Remove-Item -Path "$tiRepo\*" -Recurse -Force -ErrorAction 'SilentlyContinue';

		$items = @( $res.Rows | Where-Object { $_.Status -and $_.Status -notmatch 'Not ?Applicable' } | ForEach-Object { '{0} {1}: {2}' -f $_.PackageID, $_.Title, $_.Status } );
		foreach( $i in $items ) { Write-Log "  $i"; }
		if( $code -in 0, 3010 ) {
			# Get-LnvUpdates.ps1 exits 3010 after every -Install, even when nothing was installed (fixed 2026-11-06: every
			# 21QR run said "Restart required: YES" with all packages NotApplicable). So the exit code alone no longer
			# sets RebootRequired: only a package installed in this run whose reboot type is not 0, or a pending restart.
			# If the results cannot be read at all, exit 3010 is still trusted (restart to be safe).
			$pend = $false; try { $pend = [bool] ( Test-RebootPending ); } catch {}
			$pendText = if( $pend ) { '; Windows has a restart pending' } else { '' };
			if( -not $res.Known ) {
				$safe = ( $code -eq 3010 -or $pend );
				if( $safe ) { $S.RebootRequired = $true; }
				$what = if( $safe ) { 'results unreadable, restart to be safe' } else { 'results unreadable' };
			} elseif( $rb.NeedReboot.Count ) {
				$S.RebootRequired = $true;
				$what = "$( $rb.Installed.Count ) installed; restart to finish ($( $rb.NeedReboot -join ', ' ))";
			} elseif( $rb.Installed.Count ) {
				if( $pend ) { $S.RebootRequired = $true; }
				$what = "$( $rb.Installed.Count ) installed, none needs a restart$pendText";
			} else {
				if( $pend ) { $S.RebootRequired = $true; }
				$what = if( $pend ) { 'nothing installed; Windows has a restart pending' } else { 'nothing installed, no restart needed' };
			}
			Write-Log "Lenovo restart check: exit $code, results $( if( $res.Known ) { $res.Source } else { 'unknown' } ), installed $( $rb.Installed.Count ), need restart $( $rb.NeedReboot.Count ), pending $pend.";
			Add-Result 'Lenovo Thin Installer' 'OK' $code "Done (package types $types); $what. Logs: $tiLogs" $items;
		}
		else {
			$hint = if( $code -eq 1 -and @( $lnOut | Where-Object { $_ -match 'Failed to download the updates catalog' } ).Count ) { ' (download failed - likely network)' } else { '' };
			Add-Result 'Lenovo Thin Installer' 'Failed' $code "Get-LnvUpdates.ps1 failed$hint. Logs: $tiLogs" $items;
		}
	}

	function Invoke-Dell {
		$dellDir = Join-Path -Path $Cfg.RepoPath -ChildPath 'Dell';
		$dcu = Join-Path -Path $env:ProgramFiles -ChildPath 'Dell\CommandUpdate\dcu-cli.exe';
		$setup = Get-ChildItem -LiteralPath $dellDir -Filter 'Dell-Command-Update*.exe' -ErrorAction 'SilentlyContinue' | Sort-Object -Property 'Name' -Descending | Select-Object -First 1;
		if( -not ( Test-Path -LiteralPath $dcu ) ) {
			if( -not $setup ) { Add-Result 'Dell Command | Update' 'Failed' $null "No Dell-Command-Update*.exe in $dellDir."; return; }
			if( -not ( Test-VendorSignature $setup.FullName 'O=Dell' ) ) { Add-Result 'Dell Command | Update' 'Failed' $null 'Bad signature on the DCU installer.'; return; }
			if( $Cfg.DryRun ) { Write-Log "DryRun: would install $( $setup.Name ) and run dcu-cli.exe."; Add-Result 'Dell Command | Update' 'Skipped' $null 'Dry run.'; return; }
			# Dell Update Package: /s silent, /l log file.
			$code = Invoke-Tool $setup.FullName "/s /l=`"$( Join-Path -Path $Cfg.LogDir -ChildPath "DCU-Setup-$( $Cfg.Stamp ).log" )`"" 'DCU setup';
			if( -not ( Test-Path -LiteralPath $dcu ) ) { Add-Result 'Dell Command | Update' 'Failed' $code "Setup did not produce $dcu."; return; }
		}
		if( -not ( Test-VendorSignature $dcu 'O=Dell' ) ) { Add-Result 'Dell Command | Update' 'Failed' $null 'Bad signature on dcu-cli.exe.'; return; }
		# Manual: everything incl. BIOS. Automatic: no BIOS unless -IncludeBios.
		$types = "$( if( $Cfg.Bios ) { 'bios,' } )firmware,driver,application,others";
		# Lab update: no firmware (and never BIOS); -reboot=disable stays in every mode.
		if( $Cfg.LabNoBios ) { $types = 'driver,application,others'; Write-Log "Lab mode: Dell update types $types (no BIOS, no firmware); -reboot=disable."; }
		if( $Cfg.DryRun ) { Write-Log "DryRun: would run dcu-cli.exe /applyUpdates -updateType=$types -reboot=disable."; Add-Result 'Dell Command | Update' 'Skipped' $null 'Dry run.'; return; }

		# DCU's own schedule could restart the PC on its own; switch it to manual. Suspend BitLocker for BIOS updates.
		[void] ( Invoke-Tool $dcu "/configure -scheduleManual -updatesNotification=disable $( if( -not $Cfg.LabNoBios ) { '-autoSuspendBitLocker=enable ' } )-silent -outputLog=`"$( Join-Path -Path $Cfg.LogDir -ChildPath "DCU-Configure-$( $Cfg.Stamp ).log" )`"" 'dcu-cli /configure' -Stream );
		$log = Join-Path -Path $Cfg.LogDir -ChildPath "DCU-$( $Cfg.Stamp ).log";
		$code = Invoke-Tool $dcu "/applyUpdates -updateType=$types -reboot=disable -outputLog=`"$log`"" 'dcu-cli /applyUpdates' -Stream;
		$items = @();
		if( Test-Path -LiteralPath $log ) {
			$items = @( Select-String -LiteralPath $log -Pattern 'Installed|installation|Failed|reboot' | ForEach-Object { $_.Line.Trim() } | Select-Object -Last 40 );
		}
		$meaning = switch( $code ) {
			0 { 'Success.' } 1 { 'Updates installed; restart required.' } 5 { 'A restart from an earlier operation is pending; restart and run again.' }
			500 { 'No updates found (up to date).' } 2 { 'Unknown application error.' } 3 { 'Not a Dell system.' } 4 { 'Not run as administrator.' }
			6 { 'Another DCU instance is running.' } 7 { 'Model not supported by the catalog.' } 8 { 'No update filters applied.' }
			501 { 'Error determining updates; retry.' } 503 { 'Download failed during scan; check network.' }
			1000 { 'Error retrieving apply result; retry.' } 1001 { 'Apply canceled.' } 1002 { 'Download failed; check network.' }
			{ $_ -ge 3000 -and $_ -le 3005 } { 'Dell Client Management Service problem (not running, missing, disabled or busy).' }
			default { 'See the DCU log.' }
		};
		if( $code -in 1, 5 ) { $S.RebootRequired = $true; }
		$status = if( $code -in 0, 1, 500 ) { 'OK' } elseif( $code -eq 5 ) { 'Warning' } else { 'Failed' };
		Add-Result 'Dell Command | Update' $status $code "$meaning Types: $types. Log: $log" $items;
	}

	# Wait for a Windows Update download or install job, mirroring its percentage on the bar and logging a heartbeat.
	# ---- Windows Update timing history and ETA ----
	# Every installed update writes one parseable line to the Update log:
	#   WUTIME <iso time> <Software|Driver> <size MB> <download s> <install s> <result> <KB>
	# History = those lines in earlier Update-*.log files: this PC's C:\it-repo\Logs plus every log already copied
	# to the deploy USB (<USB>\drop\Logs\<serial>\, see Save-LogsToUsb.ps1). Logs from before this change have no WUTIME
	# lines; their "Downloading i/n" / "Installing i/n" / result lines give download and install seconds (no size).
	function Format-Span( [double] $Sec ) {
		$s = [int] [math]::Max( 0, [math]::Round( $Sec ) );
		if( $s -ge 3600 ) { return ( '{0}h {1:00}m {2:00}s' -f ( [int] [math]::Floor( $s / 3600 ) ), ( [int] [math]::Floor( ( $s % 3600 ) / 60 ) ), ( $s % 60 ) ); }
		return ( '{0}m {1:00}s' -f ( [int] [math]::Floor( $s / 60 ) ), ( $s % 60 ) );
	}
	function Read-WUTiming( [string] $Path ) {
		$rows = New-Object -TypeName 'System.Collections.ArrayList';
		try {
			$fs = New-Object -TypeName 'System.IO.FileStream' -ArgumentList $Path, 'Open', 'Read', 'ReadWrite';
			$sr = New-Object -TypeName 'System.IO.StreamReader' -ArgumentList $fs;
			$txt = $sr.ReadToEnd(); $sr.Dispose(); $fs.Dispose();
		} catch { return @(); }
		$lines = $txt -split "`r?`n";
		if( $txt -match ' WUTIME ' ) {
			foreach( $l in $lines ) {
				if( $l -match ' WUTIME \S+ (Software|Driver) ([\d.]+) (\d+) (\d+) (Succeeded|SucceededWithErrors)\b' ) {
					# Rows over 4 h are stuck runs, not install time.
					if( [double] $Matches[3] + [double] $Matches[4] -gt 14400 ) { continue; }
					[void] $rows.Add( [pscustomobject] @{ Kind = $Matches[1]; MB = [double] $Matches[2]; Dl = [double] $Matches[3]; Inst = [double] $Matches[4] } );
				}
			}
			return @( $rows );
		}
		$t = @{}; $dlS = $null; $inS = $null; $dlSec = 0; $cur = 0; $title = '';
		foreach( $l in $lines ) {
			if( $l -notmatch '^(\d\d):(\d\d):(\d\d) \S+\s+(.*)$' ) { continue; }
			$sec = [int] $Matches[1] * 3600 + [int] $Matches[2] * 60 + [int] $Matches[3]; $rest = $Matches[4];
			if( $rest -match '^Downloading (\d+)/\d+: (.*)$' ) { $cur = [int] $Matches[1]; $title = $Matches[2]; $dlS = $sec; $inS = $null; }
			elseif( $rest -match '^Installing (\d+)/\d+: ' -and $null -ne $dlS ) { $inS = $sec; $dlSec = $sec - $dlS; if( $dlSec -lt 0 ) { $dlSec += 86400; } }
			elseif( $rest -match '^.+: (Succeeded|SucceededWithErrors)\b' -and $null -ne $inS ) {
				$inSec = $sec - $inS; if( $inSec -lt 0 ) { $inSec += 86400; }
				if( $dlSec + $inSec -le 14400 ) { [void] $rows.Add( [pscustomobject] @{ Kind = $( if( $title -match 'Driver|Firmware' ) { 'Driver' } else { 'Software' } ); MB = 0.0; Dl = [double] $dlSec; Inst = [double] $inSec } ); }
				$dlS = $null; $inS = $null;
			}
		}
		return @( $rows );
	}
	# Folders that may hold earlier Update logs: this PC's log folder and the deploy USB's drop\Logs.
	function Get-WUHistoryDirs {
		$dirs = @( $Cfg.LogDir );
		try {
			foreach( $d in ( Get-PSDrive -PSProvider 'FileSystem' ) ) {
				if( $d.Root -ne "$env:SystemDrive\" -and ( Test-Path -LiteralPath ( Join-Path -Path $d.Root -ChildPath 'Tools\Updates\Update-Workstation.ps1' ) ) ) {
					$p = Join-Path -Path $d.Root -ChildPath 'drop\Logs'; if( Test-Path -LiteralPath $p ) { $dirs += $p; }
				}
			}
		} catch {}
		return $dirs;
	}
	function Get-WUHistory( [string[]] $Dirs, [string] $ExcludeLog ) {
		$files = @(); $seen = @{};
		foreach( $d in $Dirs ) {
			if( -not ( Test-Path -LiteralPath $d ) ) { continue; }
			$files += @( Get-ChildItem -LiteralPath $d -Filter 'Update-*.log' -Recurse -File -ErrorAction 'SilentlyContinue' );
		}
		$rows = @(); $nf = 0;
		foreach( $f in ( $files | Sort-Object -Property 'LastWriteTime' -Descending ) ) {
			if( $f.FullName -eq $ExcludeLog -or $seen.ContainsKey( $f.Name ) ) { continue; }
			$seen[ $f.Name ] = $true;
			if( $nf -ge 80 ) { break; }
			$r = @( Read-WUTiming $f.FullName );
			if( $r.Count ) { $rows += $r; $nf++; }
		}
		return [pscustomobject] @{ Rows = @( $rows | Select-Object -First 400 ); Files = $nf };
	}
	# Model built only from earlier installs: per category (Software/Driver) the MEDIAN download and install seconds,
	# so one stuck or huge update cannot skew it. With >= 3 sized rows, downloads scale by size at the median s/MB, and every
	# download is capped at 1.5x the longest earlier download of its category (reported sizes can be wildly inflated).
	# Fewer than 3 earlier updates = no usable history: no number is shown ("estimating...").
	function Get-WUMedian( [double[]] $V ) {
		$s = @( $V | Sort-Object ); if( -not $s.Count ) { return 0.0; }
		$h = [int] [math]::Floor( $s.Count / 2 );
		if( $s.Count % 2 ) { return [double] $s[ $h ]; }
		return ( [double] $s[ $h - 1 ] + [double] $s[ $h ] ) / 2.0;
	}
	function New-WUModel( $Rows, [int] $Files = 0 ) {
		$r = @( $Rows );
		$m = [pscustomobject] @{ N = $r.Count; Files = $Files; Ok = ( $r.Count -ge 3 ); Kinds = @{}; DlRate = 0.0; Basis = '' };
		if( -not $m.Ok ) { return $m; }
		foreach( $k in 'All', 'Software', 'Driver' ) {
			$sub = if( $k -eq 'All' ) { $r } else { @( $r | Where-Object { $_.Kind -eq $k } ) };
			if( $sub.Count -lt 3 ) { continue; }
			$m.Kinds[ $k ] = [pscustomobject] @{ N = $sub.Count; Dl = ( Get-WUMedian @( $sub | ForEach-Object { $_.Dl } ) ); Inst = ( Get-WUMedian @( $sub | ForEach-Object { $_.Inst } ) );
				DlCap = 1.5 * ( $sub | Measure-Object -Property 'Dl' -Maximum ).Maximum };
		}
		$sized = @( $r | Where-Object { $_.MB -gt 0 -and $_.Dl -gt 0 } );
		if( $sized.Count -ge 3 ) { $m.DlRate = Get-WUMedian @( $sized | ForEach-Object { $_.Dl / $_.MB } ); }
		$med = Get-WUMedian @( $r | ForEach-Object { $_.Dl + $_.Inst } );
		$m.Basis = 'from {0} previous run(s), {1} update(s), median {2}/update' -f $Files, $r.Count, ( Format-Span $med );
		return $m;
	}
	function Get-WUEstimate( $Model, $Item ) {
		if( -not $Model.Ok ) { return [pscustomobject] @{ Dl = 0.0; Inst = 0.0 }; }
		$k = if( $Model.Kinds.ContainsKey( [string] $Item.Kind ) ) { [string] $Item.Kind } else { 'All' };
		$b = $Model.Kinds[ $k ];
		$dl = if( $Item.Downloaded ) { 0.0 } else { $b.Dl };
		if( -not $Item.Downloaded -and $Model.DlRate -gt 0 -and $Item.MB -gt 0 ) { $dl = [math]::Max( 1.0, $Item.MB * $Model.DlRate ); }
		return [pscustomobject] @{ Dl = [math]::Min( $dl, $b.DlCap ); Inst = $b.Inst };
	}
	# Seconds left. $Idx = 0-based current update, $Phase Downloading|Installing, $Pct 0-100 of that phase.
	# $DoneEst/$DoneAct = sums of estimated and actual seconds of the finished updates. The pace of this run
	# (actual/estimated, clamped 0.25..4) is blended in with weight done/(done+2), so it dominates after a few updates.
	function Get-WUEta( $Model, $Plan, [int] $Idx, [string] $Phase, [double] $Pct, [double] $DoneEst, [double] $DoneAct ) {
		if( -not $Model.Ok ) { return $null; }
		$factor = 1.0;
		if( $Idx -gt 0 -and $DoneEst -gt 0 ) {
			$pace = [math]::Min( 4.0, [math]::Max( 0.25, $DoneAct / $DoneEst ) ); $w = $Idx / ( $Idx + 2.0 );
			$factor = 1.0 + $w * ( $pace - 1.0 );
		}
		$rem = 0.0;
		for( $k = $Idx; $k -lt $Plan.Count; $k++ ) {
			$e = Get-WUEstimate $Model $Plan[ $k ];
			if( $k -ne $Idx ) { $rem += $e.Dl + $e.Inst; }
			elseif( $Phase -eq 'Downloading' ) { $rem += $e.Dl * ( 1.0 - $Pct / 100.0 ) + $e.Inst; }
			else { $rem += $e.Inst * ( 1.0 - $Pct / 100.0 ); }
		}
		return $rem * $factor;
	}
	function Format-Eta( $Model, $Sec ) {
		if( -not $Model.Ok -or $null -eq $Sec ) { return 'ETA estimating... (not enough earlier installs logged)'; }
		return "ETA ~$( Format-Span $Sec ) remaining ($( $Model.Basis ))";
	}
	# Each update gets an equal slice of the bar: download fills the first half, install the second.
	# A download with no progress for 2 minutes gets the scan Settings > Check for updates runs (UsoClient); on newer
	# Windows 11 builds a cumulative update can otherwise sit at 0% until the update orchestrator is woken. Repeated
	# every 10 minutes while still stalled.
	# Reads $wuModel, $wuPlan, $wuDoneEst and $wuDoneAct from the caller (Invoke-WindowsUpdate) for the ETA.
	function Wait-WUJob( $Job, [string] $Verb, [int] $I, [int] $N, [int] $Base, [string] $Title ) {
		$started = [datetime]::Now; $next = 30;
		$last = $null; $moved = [datetime]::Now; $kick = 120; $bucket = 0;
		while( -not $Job.IsCompleted ) {
			Start-Sleep -Milliseconds 500;
			$prog = $Job.GetProgress();
			$pc = [int] $prog.PercentComplete;
			$mark = if( $Verb -eq 'Downloading' ) { "$( $prog.CurrentUpdateBytesDownloaded ) $pc" } else { "$pc" };
			if( $mark -ne $last ) { $last = $mark; $moved = [datetime]::Now; $kick = 120; }
			elseif( $Verb -eq 'Downloading' -and ( [datetime]::Now - $moved ).TotalSeconds -ge $kick ) {
				$scan = if( $Cfg.Headless ) { 'StartScan' } else { 'StartInteractiveScan' };
				Write-Log "  no download progress for $( [int] ( [datetime]::Now - $moved ).TotalMinutes ) min: running UsoClient $scan (same as Settings > Check for updates)" 'WARN';
				try { Start-Process -FilePath "$env:SystemRoot\System32\UsoClient.exe" -ArgumentList $scan -WindowStyle 'Hidden'; } catch { Write-Log "  UsoClient failed: $( $_.Exception.Message )" 'WARN'; }
				$kick += 600;
			}
			$eta = '';
			if( $null -ne $wuPlan ) { $eta = Format-Eta $wuModel ( Get-WUEta $wuModel $wuPlan ( $I - 1 ) $Verb $pc $wuDoneEst $wuDoneAct ); }
			$S.Percent = [int] ( ( ( $I - 1 ) * 100 + $Base + $pc / 2 ) / $N );
			$S.Step = "Windows Update $I of ${N}: $Verb $pc%  -  $Title$( if( $eta ) { "  -  $eta" } )";
			$elapsed = [datetime]::Now - $started;
			$bytes = if( $Verb -eq 'Downloading' -and $prog.CurrentUpdateBytesToDownload -gt 0 ) { ', {0:N1} of {1:N1} MB' -f ( [double] $prog.CurrentUpdateBytesDownloaded / 1MB ), ( [double] $prog.CurrentUpdateBytesToDownload / 1MB ) } else { '' };
			if( [int] [math]::Floor( $pc / 10 ) -gt $bucket ) {
				$bucket = [int] [math]::Floor( $pc / 10 );
				Write-Log ( '  {0} {1}% ({2:hh\:mm\:ss}{3}) {4}' -f $Verb.ToLower(), $pc, $elapsed, $bytes, $eta ); $next = [int] $elapsed.TotalSeconds + 30;
			}
			elseif( $elapsed.TotalSeconds -ge $next ) { Write-Log ( '  still {0} ({1:hh\:mm\:ss}, {2}%{3}) {4}' -f $Verb.ToLower(), $elapsed, $pc, $bytes, $eta ); $next = [int] $elapsed.TotalSeconds + 30; }
		}
	}
	function Invoke-WindowsUpdate {
		$rcText = @{ 0 = 'NotStarted'; 1 = 'InProgress'; 2 = 'Succeeded'; 3 = 'SucceededWithErrors'; 4 = 'Failed'; 5 = 'Aborted' };
		$session = New-Object -ComObject 'Microsoft.Update.Session';
		$session.ClientApplicationID = 'it-repo Update-Workstation';
		$searcher = $session.CreateUpdateSearcher();
		Write-Log 'Searching for updates (IsInstalled=0 and IsHidden=0). This can take several minutes.';
		$found = $searcher.Search( 'IsInstalled=0 and IsHidden=0' );
		Write-Log "Windows Update found $( $found.Updates.Count ) update(s).";
		$n = $found.Updates.Count;
		$list = @(); $plan = @(); $k = 0;
		foreach( $u in $found.Updates ) {
			$k++; $list += $u.Title;
			$kb = @( $u.KBArticleIDs | ForEach-Object { "KB$_" } ) -join ',';
			$kind = if( [int] $u.Type -eq 2 ) { 'Driver' } else { 'Software' };
			$mb = [math]::Round( [double] $u.MaxDownloadSize / 1MB, 1 );
			$rb = switch( [int] $u.InstallationBehavior.RebootBehavior ) { 0 { 'never' } 1 { 'always' } 2 { 'can request' } default { 'unknown' } };
			$plan += [pscustomobject] @{ MB = $mb; Downloaded = [bool] $u.IsDownloaded; Kind = $kind; KB = $( if( $kb ) { $kb } else { '-' } ) };
			Write-Log ( '  [{0}/{1}] {2} | {3} | {4} | {5:N1} MB{6} | reboot: {7}{8}' -f $k, $n, $u.Title, $( if( $kb ) { $kb } else { 'no KB' } ), $kind, $mb, $( if( $u.IsDownloaded ) { ' (already downloaded)' } ), $rb, $( if( $u.InstallationBehavior.CanRequestUserInput ) { ' | may ask for input' } ) );
		}
		Write-Log ( 'Total download size {0:N1} MB for {1} update(s).' -f ( ( $plan | Measure-Object -Property 'MB' -Sum ).Sum ), $n );
		if( $n -eq 0 ) { Add-Result 'Windows Update' 'OK' $null 'No updates available.'; return; }
		if( $Cfg.DryRun ) { Add-Result 'Windows Update' 'Skipped' $null "Dry run: $n update(s) found, nothing downloaded or installed." $list; return; }

		$installer = $session.CreateUpdateInstaller();
		if( $installer.RebootRequiredBeforeInstallation ) {
			$S.RebootRequired = $true; $S.WUAgain = $true;
			Add-Result 'Windows Update' 'Warning' $null 'A restart is required before updates can install. Restart and run again.' $list;
			return;
		}
		# One update at a time, asynchronously, so the window can show each update's progress and result.
		# BeginDownload/BeginInstall reject $null callbacks, so pass a do-nothing callback object.
		if( -not ( 'ItRepo.WUCallback' -as [type] ) ) {
			Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace ItRepo {
	[ComImport, Guid("8C3F1CDD-6173-4591-AEBD-A56A53CA77C1"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	public interface IDownloadProgressChangedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
	[ComImport, Guid("77254866-9F5B-4C8E-B9E2-C77A8530D64B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	public interface IDownloadCompletedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
	[ComImport, Guid("E01402D5-F8DA-43BA-A012-38894BD048F1"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	public interface IInstallationProgressChangedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
	[ComImport, Guid("45F4F6F3-D602-4F98-9A8A-3EFA152AD2D3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
	public interface IInstallationCompletedCallback { void Invoke([MarshalAs(UnmanagedType.IUnknown)] object job, [MarshalAs(UnmanagedType.IUnknown)] object args); }
	[ComVisible(true), ClassInterface(ClassInterfaceType.None)]
	public class WUCallback : IDownloadProgressChangedCallback, IDownloadCompletedCallback, IInstallationProgressChangedCallback, IInstallationCompletedCallback {
		void IDownloadProgressChangedCallback.Invoke(object job, object args) {}
		void IDownloadCompletedCallback.Invoke(object job, object args) {}
		void IInstallationProgressChangedCallback.Invoke(object job, object args) {}
		void IInstallationCompletedCallback.Invoke(object job, object args) {}
	}
}
'@;
		}
		$cb = New-Object -TypeName 'ItRepo.WUCallback';
		$items = @(); $ok = 0; $bad = 0; $i = 0;
		$wuDoneEst = 0.0; $wuDoneAct = 0.0; $wuPlan = $plan;
		$hist = Get-WUHistory ( Get-WUHistoryDirs ) $Cfg.LogFile;
		$wuModel = New-WUModel $hist.Rows $hist.Files;
		if( $wuModel.Ok ) { Write-Log ( 'ETA basis: {0}.' -f $wuModel.Basis ); }
		else { Write-Log ( 'ETA basis: only {0} earlier update(s) in {1} log(s); need 3, so no estimate (estimating...).' -f $wuModel.N, $wuModel.Files ); }
		$wuStart = [datetime]::Now;
		Write-Log ( 'Initial {0}' -f ( Format-Eta $wuModel ( Get-WUEta $wuModel $plan 0 'Downloading' 0 0 0 ) ) );
		foreach( $u in $found.Updates ) {
			$i++;
			$S.Percent = [int] ( ( $i - 1 ) * 100 / $n );
			$S.Step = "Windows Update: $i of $n";
			$pi = $plan[ $i - 1 ]; $est = Get-WUEstimate $wuModel $pi;
			$dlSec = 0.0; $inSec = 0.0; $upStart = [datetime]::Now; $res = 'Failed'; $okThis = $false;
			Write-Log "--- Update $i of ${n}: $( $u.Title ) [$( $pi.KB ), $( $pi.Kind ), $( $pi.MB ) MB]";
			# Many drivers are flagged "can request user input"; ForceQuiet below installs them silently (as Windows
			# Update itself does) or fails them instead of prompting.
			if( $u.InstallationBehavior.CanRequestUserInput ) { Write-Log "Flagged interactive, installing quietly: $( $u.Title )"; }
			if( -not $u.EulaAccepted ) { Write-Log '  Accepting the update EULA.'; $u.AcceptEula(); }
			$coll = New-Object -ComObject 'Microsoft.Update.UpdateColl';
			[void] $coll.Add( $u );
			try {
				Write-Log "Downloading $i/${n}: $( $u.Title )$( if( $u.IsDownloaded ) { ' (already downloaded)' } )";
				$t0 = [datetime]::Now;
				$dl = $session.CreateUpdateDownloader(); $dl.Updates = $coll;
				$job = $dl.BeginDownload( $cb, $cb, $null );
				Wait-WUJob $job 'Downloading' $i $n 0 $u.Title;
				$dr = $dl.EndDownload( $job );
				$dlSec = ( [datetime]::Now - $t0 ).TotalSeconds;
				Write-Log ( '  Download {0}/{1} finished in {2}: {3} (0x{4:X8})' -f $i, $n, ( Format-Span $dlSec ), $rcText[ [int] $dr.ResultCode ], $dr.HResult ) $( if( $dr.ResultCode -in 2, 3 ) { 'INFO' } else { 'WARN' } );
				if( $dr.ResultCode -notin 2, 3 ) { throw ( 'download result {0} (0x{1:X8})' -f $rcText[ [int] $dr.ResultCode ], $dr.HResult ); }
				Write-Log "Installing $i/${n}: $( $u.Title )";
				$t1 = [datetime]::Now;
				$inst = $session.CreateUpdateInstaller(); $inst.Updates = $coll;
				$inst.ForceQuiet = $true; $inst.AllowSourcePrompts = $false;
				$job = $inst.BeginInstall( $cb, $cb, $null );
				Wait-WUJob $job 'Installing' $i $n 50 $u.Title;
				$ir = $inst.EndInstall( $job );
				$inSec = ( [datetime]::Now - $t1 ).TotalSeconds;
				$ur = $ir.GetUpdateResult( 0 );
				$rbReq = [bool] ( $ir.RebootRequired -or $ur.RebootRequired );
				if( $rbReq ) { $S.RebootRequired = $true; }
				$res = [string] $rcText[ [int] $ir.ResultCode ];
				Write-Log ( '  Install {0}/{1} finished in {2}: {3}, result code {4}, HRESULT 0x{5:X8} (update), 0x{6:X8} (installer); restart required: {7}' -f $i, $n, ( Format-Span $inSec ), $res, [int] $ir.ResultCode, $ur.HResult, $ir.HResult, $( if( $rbReq ) { 'YES' } else { 'no' } ) ) $( if( $ir.ResultCode -in 2, 3 ) { 'INFO' } else { 'WARN' } );
				$txt = '{0}: {1}{2}' -f $u.Title, $res, $( if( $ur.HResult ) { ' (0x{0:X8})' -f $ur.HResult } );
				if( $ir.ResultCode -in 2, 3 ) { $ok++; $okThis = $true; } else { $bad++; }
			} catch {
				$txt = "$( $u.Title ): Failed ($( $_.Exception.Message ))"; $bad++;
				Write-Log "  Update $i/${n} failed: $( $_.Exception.Message )" 'WARN';
			}
			$upSec = ( [datetime]::Now - $upStart ).TotalSeconds;
			# The pace comparison counts this update whether it passed or failed; only successes enter the history.
			$wuDoneEst += $est.Dl + $est.Inst; $wuDoneAct += $upSec;
			if( $okThis ) { Write-Log ( 'WUTIME {0:yyyy-MM-ddTHH:mm:ss} {1} {2} {3} {4} {5} {6}' -f [datetime]::Now, $pi.Kind, ( [string] $pi.MB ), [int] $dlSec, [int] $inSec, $res, $pi.KB ); }
			$items += $txt; Write-Log "  $txt" $( if( $txt -match 'Failed|Aborted' ) { 'WARN' } else { 'INFO' } );
			$etaLine = if( $i -lt $n ) { Format-Eta $wuModel ( Get-WUEta $wuModel $plan $i 'Downloading' 0 $wuDoneEst $wuDoneAct ) } else { 'no updates left' };
			Write-Log ( '  Update {0}/{1} took {2} (download {3}, install {4}). Elapsed {5}; {6}' -f $i, $n, ( Format-Span $upSec ), ( Format-Span $dlSec ), ( Format-Span $inSec ), ( Format-Span ( [datetime]::Now - $wuStart ).TotalSeconds ), $etaLine );
		}
		Write-Log ( 'WUTOTAL {0} updates, {1} installed, {2} failed, {3} s' -f $n, $ok, $bad, [int] ( [datetime]::Now - $wuStart ).TotalSeconds );
		$S.Percent = 100;
		# Installing updates can unlock more after a restart (e.g. servicing stack, then cumulative update).
		if( $ok -gt 0 ) { $S.WUAgain = $true; }
		$status = if( $bad -eq 0 ) { 'OK' } elseif( $ok -gt 0 ) { 'Warning' } else { 'Failed' };
		Add-Result 'Windows Update' $status $null "$ok installed, $bad failed, of $n." $items;
	}

	try {
		$cs = Get-CimInstance -ClassName 'Win32_ComputerSystem';
		$model = ( Get-CimInstance -ClassName 'Win32_ComputerSystemProduct' ).Version;
		$serial = ( Get-CimInstance -ClassName 'Win32_BIOS' ).SerialNumber;
		$S.Header = "$env:COMPUTERNAME  |  $( $cs.Manufacturer ) $( $cs.Model ) $model  |  S/N $serial  |  $( if( $Cfg.Automatic ) { 'Automatic' } else { 'Manual' } ) ($( if( $Cfg.Bios ) { 'incl. BIOS' } else { 'no BIOS' } ))$( if( $Cfg.Lab ) { '  |  LAB MODE' } )$( if( $Cfg.DryRun ) { '  |  DRY RUN' } )";
		Write-Log $S.Header;
		Write-Log "Source: $( $Cfg.Source )  Repo: $( $Cfg.RepoPath )  Log: $( $Cfg.LogFile )";
		# Deploy stick ID (Tools\stick-id.txt, written by New-DeployStick.ps1) when running from the stick.
		try { $sid = Join-Path -Path ( Split-Path -Path $Cfg.Source -Parent ) -ChildPath 'stick-id.txt'; if( Test-Path -LiteralPath $sid -PathType 'Leaf' ) { Write-Log "Deploy stick ID: $( "$( Get-Content -LiteralPath $sid -TotalCount 1 )" -replace '[^A-Za-z0-9._-]', '' )"; } } catch {}
		if( $Cfg.TaskResult ) { Add-Result 'Monthly task' $Cfg.TaskResult.Status $null $Cfg.TaskResult.Detail; }
		if( $Cfg.WifiXmlEarly -like 'WARN: *' ) { Write-Log $Cfg.WifiXmlEarly.Substring( 6 ) 'WARN'; } elseif( $Cfg.WifiXmlEarly ) { Write-Log $Cfg.WifiXmlEarly; }

		# 1. Copy from the stick to the repo. Skipped when already running from the repo.
		Set-Step 1 "Copying files to $( $Cfg.RepoPath )";
		$src = ( Resolve-Path -LiteralPath $Cfg.Source ).Path.TrimEnd( '\' );
		if( $src -ieq $Cfg.RepoPath ) {
			Add-Result 'Copy to repo' 'Skipped' $null "Already running from $( $Cfg.RepoPath )." ;
		} else {
			foreach( $f in 'Run-Updates.cmd', 'Update-Workstation.ps1', 'Save-AutopilotHash.ps1', 'Save-LogsToUsb.ps1', 'README.txt' ) {
				$p = Join-Path -Path $src -ChildPath $f;
				if( Test-Path -LiteralPath $p ) { Copy-Item -LiteralPath $p -Destination $Cfg.RepoPath -Force; Write-Log "Copied $f"; }
			}
			$rcBad = 0;
			foreach( $d in 'HP', 'Lenovo', 'Dell' ) {
				$p = Join-Path -Path $src -ChildPath $d;
				if( -not ( Test-Path -LiteralPath $p ) ) { continue; }
				# robocopy merges into an existing folder (keeps an extracted HPIA from an earlier run).
				& "$env:SystemRoot\System32\robocopy.exe" $p ( Join-Path -Path $Cfg.RepoPath -ChildPath $d ) '/E' '/R:1' '/W:1' '/NP' '/NJH' '/NJS' '/NDL' | ForEach-Object { if( $_.Trim() ) { Write-Log "  $( $_.Trim() )"; } };
				if( $LASTEXITCODE -ge 8 ) { $rcBad = $LASTEXITCODE; Write-Log "robocopy $d exit code $LASTEXITCODE" 'ERROR'; }
				else { Write-Log "Copied $d\"; }
			}
			if( $rcBad ) { Add-Result 'Copy to repo' 'Failed' $rcBad 'robocopy failed; see log.'; }
			else { Add-Result 'Copy to repo' 'OK' $null "$src -> $( $Cfg.RepoPath )"; }
		}

		# Autopilot hash, written to the deploy USB only (never kept on the PC). Never blocks updates or first boot.
		if( -not $Cfg.DryRun -and -not $Cfg.Lab ) {
			# AutopilotHash.saved (date, serial, USB file; no hash) is written by Save-AutopilotHash.ps1 after a successful save.
			# On a rerun it turns a missing USB into Skipped, so the summary does not say "completed with errors".
			$apSaved = Join-Path -Path $Cfg.RepoPath -ChildPath 'AutopilotHash.saved';
			try { Add-Result 'Autopilot hash' 'OK' $null ( & ( Join-Path -Path $Cfg.Source -ChildPath 'Save-AutopilotHash.ps1' ) -RepoPath $Cfg.RepoPath | Select-Object -Last 1 ); }
			catch {
				$prev = Get-Content -LiteralPath $apSaved -TotalCount 1 -ErrorAction 'SilentlyContinue';
				if( $prev ) { Add-Result 'Autopilot hash' 'Skipped' $null "Already saved to the USB ($prev). Not collected again: $( $_.Exception.Message )"; }
				else { Add-Result 'Autopilot hash' 'Warning' $null "Not collected: $( $_.Exception.Message )"; }
			}
		}

		# 2. Both vendor tools and Windows Update download from the internet. Wait up to 5 minutes.
		Set-Step 2 'Waiting for internet access';
		# A USB Wi-Fi dongle still in driver-CD mode is not a network adapter yet; switch it first.
		Invoke-UsbWifiSwitch;
		# Specialize could not add the site Wi-Fi profile if the only Wi-Fi was that dongle; add it now (first boot only).
		# Then Wifi.xml is deleted.
		Invoke-WifiProfileStep;
		Write-NetSnapshot 'start';
		$deadline = [datetime]::Now.AddMinutes( 5 );
		$online = $false; $why = $null; $netDetail = 'Connected.';
		Add-Type -AssemblyName 'System.Net.Http';
		while( [datetime]::Now -lt $deadline ) {
			$chk = Test-InternetOnce;
			$why = $chk.Why;
			if( $chk.Online ) { $online = $true; $netDetail = $chk.Detail; break; }
			Write-Log "No internet yet ($why). Connect Wi-Fi or a network cable. Retrying in 10 seconds." 'WARN';
			# A lookup that failed while offline can stay in the DNS cache; flush it so the next try is fresh.
			try { Clear-DnsClientCache -ErrorAction 'SilentlyContinue'; } catch {}
			Start-Sleep -Seconds 10;
		}
		if( $online ) { Add-Result 'Internet' 'OK' $null $netDetail; }
		else {
			Write-NetSnapshot 'no internet';
			Add-Result 'Internet' 'Failed' $null "No internet access after 5 minutes (last check: $why). Connect a network and run C:\it-repo\Run-Updates.cmd again.";
		}

		# 3. Vendor tool for BIOS, drivers and firmware.
		# BIOS flashes need mains power: Dell and Lenovo refuse on battery, and HP risks a low battery. Skip BIOS instead,
		# unless "BIOS on battery" is on (Invoke-BiosPowerGate: read now; the toggle stays clickable, a late flip triggers a retry).
		$biosOnBattery = Invoke-BiosPowerGate;
		$vendorFrom = $results.Count;
		Set-Step 3 "Vendor $( if( $Cfg.Bios ) { 'BIOS, ' } )driver, firmware$( if( $Cfg.Automatic ) { ' and software' } ) updates$( if( -not $Cfg.Bios ) { ' (no BIOS)' } )";
		# A BIOS flash at the next restart would otherwise trigger BitLocker recovery.
		if( $Cfg.Bios -and $online -and -not $Cfg.SkipVendor -and -not $Cfg.DryRun ) {
			try {
				if( ( Get-BitLockerVolume -MountPoint 'C:' ).ProtectionStatus -eq 'On' ) {
					Suspend-BitLocker -MountPoint 'C:' -RebootCount 1 | Out-Null;
					Write-Log 'BitLocker on C: suspended for one restart (BIOS updates).';
				}
			} catch { Write-Log "Could not check or suspend BitLocker: $( $_.Exception.Message )" 'WARN'; }
		}
		if( $S.BiosGate -ne 'Off' ) { $S.BiosGate = 'Running'; }
		Invoke-VendorStep;
		if( $S.BiosGate -ne 'Off' ) { $S.BiosGate = 'Open'; }
		# With the AC check bypassed, the vendor tool or the BIOS package decides. Log what it said, so a refusal on
		# battery is easy to find (its own log has the details).
		if( $biosOnBattery ) {
			for( $i = $vendorFrom; $i -lt $results.Count; $i++ ) {
				$r = $results[$i];
				Write-Log "BIOS on battery: vendor result $( $r.Step ): $( $r.Status )$( if( $null -ne $r.ExitCode ) { " (exit $( $r.ExitCode ))" } ). $( $r.Detail )" $( if( $r.Status -eq 'OK' ) { 'INFO' } else { 'WARN' } );
				foreach( $it in @( $r.Items | Where-Object { $_ -match 'BIOS|UEFI|firmware|battery|AC power|adapter|power' } ) ) { Write-Log "BIOS on battery:   $it" 'WARN'; }
			}
			$pw = Get-PowerInfo;
			Write-Log "BIOS on battery: vendor step over; now $( if( $pw.OnBattery ) { "on battery at $( $pw.ChargeText )" } else { 'on mains power' } ). If a BIOS package was refused or skipped on battery, plug in the charger and run C:\it-repo\Run-Updates.cmd." 'WARN';
		}

		# 4. Windows Update.
		Set-Step 4 'Windows Update';
		if( $Cfg.SkipWindowsUpdate ) { Add-Result 'Windows Update' 'Skipped' $null '-SkipWindowsUpdate.'; }
		elseif( -not $online ) { Add-Result 'Windows Update' 'Skipped' $null 'No internet.'; }
		else {
			try { Invoke-WindowsUpdate; }
			catch { Add-Result 'Windows Update' 'Failed' $( if( $_.Exception.HResult ) { '0x{0:X8}' -f $_.Exception.HResult } ) $_.Exception.Message; }
		}

		# Late BIOS retry: BIOS was skipped for battery, and since then "BIOS on battery" was turned On or the charger was
		# plugged in. Run the vendor step once more with BIOS on (it is safe to repeat: it only installs what is still
		# pending), through the same gate, so the 50% floor and the unreadable-charge refusal still apply.
		if( $S.BiosSkipped -and $online -and -not $Cfg.SkipVendor -and ( $S.BiosOnBattery -or -not ( Test-OnBattery ) ) ) {
			Write-Log 'BIOS was skipped earlier and the situation changed (BIOS on battery is On, or the PC is on mains power now): running the vendor step again with BIOS.' 'WARN';
			foreach( $old in @( $results | Where-Object { $_.Step -eq 'BIOS updates' -and $_.Status -eq 'Warning' } ) ) { $results.Remove( $old ); }
			$Cfg.Bios = $true;
			$biosOnBattery = Invoke-BiosPowerGate;
			if( $Cfg.Bios ) {
				$S.StepCount = 5; Set-Step 5 'Vendor BIOS retry (second pass)';
				if( $S.BiosGate -ne 'Off' ) { $S.BiosGate = 'Running'; }
				Invoke-VendorStep;
				if( $S.BiosGate -ne 'Off' ) { $S.BiosGate = 'Open'; }
			}
		}
	} catch {
		Add-Result 'Script' 'Failed' $null "Unexpected error: $( $_.Exception.Message ) at line $( $_.InvocationInfo.ScriptLineNumber )";
	} finally {
		if( $S.BiosGate -ne 'Off' ) { $S.BiosGate = 'Closed'; }
		try { if( -not $Cfg.DryRun -and ( Test-RebootPending ) ) { $S.RebootRequired = $true; } } catch {}
		# Logs to the deploy USB (<USB>\drop\Logs\<serial>\, Save-LogsToUsb.ps1). Complete-Run copies again at the very
		# end, so this run's summary and finished transcript get there too. No USB is Skipped, never a warning.
		if( $Cfg.DryRun ) { Add-Result 'Logs to USB' 'Skipped' $null 'Dry run: logs not copied to the USB.'; }
		elseif( $Cfg.Lab ) { Add-Result 'Logs to USB' 'Skipped' $null 'Lab mode: logs stay on this PC.'; }
		else {
			try {
				$lr = & ( Join-Path -Path $Cfg.Source -ChildPath 'Save-LogsToUsb.ps1' ) -RepoPath $Cfg.RepoPath -Source "Update-Workstation.ps1 run $( $Cfg.Stamp )" | Select-Object -Last 1;
				if( -not $lr ) { throw 'Save-LogsToUsb.ps1 returned nothing.'; }
				if( $lr.Status -eq 'Skipped' ) { Add-Result 'Logs to USB' 'Skipped' $null 'USB not plugged in. To copy the logs later, run <USB>\Tools\Collect-Logs.cmd on this PC.'; }
				else { Add-Result 'Logs to USB' $lr.Status $null "$( $lr.Detail ) The summary and full transcript follow when the run ends."; }
			} catch { Add-Result 'Logs to USB' 'Warning' $null "Not copied: $( $_.Exception.Message )"; }
		}
		$S.Outcome = if( $results | Where-Object { $_.Status -eq 'Failed' } ) { 'Failed' } elseif( $results | Where-Object { $_.Status -eq 'Warning' } ) { 'Warning' } else { 'OK' };
		# End of a first-boot pass: one transition through Set-FirstBootState (see "First-boot lifecycle" at the top).
		# First boot is finished (Pending -> None) only after a run with no failed step, BIOS not skipped, and Windows
		# Update with nothing left to install (capped at 3 passes that installed something). Otherwise it stays Pending
		# with the new pass count and the resume task runs it again.
		$fbLine = '';
		if( $Cfg.FirstBoot -and -not $Cfg.DryRun ) {
			$fb = Get-FirstBootState -Path $Cfg.Pending;
			if( $fb.Phase -ne 'Pending' ) {
				$fbLine = "First boot: none in progress ($( $Cfg.Pending ) is absent); this run changed nothing.";
				Write-Log $fbLine 'WARN';
			} else {
				$passes = $fb.Passes;
				if( $S.WUAgain ) { $passes++; }
				$why = if( $S.Outcome -eq 'Failed' ) { 'a step failed' }
					elseif( $S.BiosSkipped ) { 'BIOS updates were skipped on battery' }
					elseif( $S.WUAgain -and $passes -lt 3 ) { "Windows Update installed updates (pass $passes of up to 3); more may appear after a restart" }
					else { '' };
				$to = if( $why ) { 'Pending' } else { 'None' };
				$r = Set-FirstBootState -Path $Cfg.Pending -From 'Pending' -To $to -Passes $passes -Why $( if( $why ) { "not finished: $why" } else { 'finished' } ) -ResumeTask $Cfg.ResumeTask;
				foreach( $l in $r.Lines ) {
					if( $l -like 'ERROR: *' ) { Write-Log $l.Substring( 7 ) 'ERROR'; } elseif( $l -like 'WARN: *' ) { Write-Log $l.Substring( 6 ) 'WARN'; } else { Write-Log $l; }
				}
				$fbLine = if( $why ) { "First boot NOT finished: $why. Restart, then sign in as an administrator; this window opens again." }
					elseif( $r.Ok ) { 'First boot finished.' }
					else { "First boot finished, but its marker $( $Cfg.Pending ) could not be removed (see the log); the window may open again at the next sign-in." };
				Write-Log $fbLine $( if( $why -or -not $r.Ok ) { 'WARN' } else { 'INFO' } );
			}
		}
		$sb = New-Object -TypeName 'System.Text.StringBuilder';
		[void] $sb.AppendLine( $S.Header );
		[void] $sb.AppendLine( "Finished $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' )" );
		[void] $sb.AppendLine( "Restart required: $( if( $S.RebootRequired ) { 'YES' } else { 'no' } )" );
		if( $fbLine ) { [void] $sb.AppendLine( $fbLine ); }
		[void] $sb.AppendLine( '' );
		foreach( $r in $results ) {
			[void] $sb.AppendLine( ( '[{0}] {1}{2}' -f $r.Status.ToUpper(), $r.Step, $( if( $null -ne $r.ExitCode ) { "  (exit code $( $r.ExitCode ))" } ) ) );
			if( $r.Detail ) { [void] $sb.AppendLine( "    $( $r.Detail )" ); }
			foreach( $i in $r.Items ) { [void] $sb.AppendLine( "      - $i" ); }
		}
		[void] $sb.AppendLine( '' );
		[void] $sb.AppendLine( "Log: $( $Cfg.LogFile )" );
		[void] $sb.AppendLine( "Transcript: $( $Cfg.Transcript )" );
		[void] $sb.AppendLine( "Summary: $( $Cfg.SummaryFile )" );
		$S.SummaryText = $sb.ToString();
		try { Set-Content -LiteralPath $Cfg.SummaryFile -Value $S.SummaryText -Encoding 'UTF8'; } catch {}
		Write-Log "Outcome: $( $S.Outcome ). Restart required: $( $S.RebootRequired )";
		$S.Done = $true;
	}
};
#endregion

# Last copy of the logs to the deploy USB: this run's summary, finished transcript and log. Silent when no USB; the
# result goes to the Update log (copied on the next run). Never throws.
function Save-FinalLogs {
	try {
		$r = & ( Join-Path -Path $PSScriptRoot -ChildPath 'Save-LogsToUsb.ps1' ) -RepoPath $RepoPath -Source "Update-Workstation.ps1 run $stamp (end)" | Select-Object -Last 1;
		if( $r -and $r.Status -ne 'Skipped' ) { Add-Content -LiteralPath $cfg.LogFile -Value ( '{0:HH:mm:ss} {1,-5} Logs to USB (end of run): {2} {3}' -f [datetime]::Now, $( if( $r.Status -eq 'OK' ) { 'INFO' } else { 'WARN' } ), $r.Status, $r.Detail ) -Encoding 'UTF8'; }
	} catch {}
}
# End of every run: summary, transcript and mutex closed, and only then the restart asked for with "Restart now". The
# first-boot transition is already committed by the worker (Set-FirstBootState) before the summary page shows.
# The button used to call Restart-Computer inside its click handler, which killed
# this script before the first-boot cleanup (a ThinkPad, 2026-11-06: FirstBoot.pending and the resume task survived, 5 runs)
# and FirstLogon.ps1 before its Wifi.xml cleanup. With -CallerRestarts (FirstLogon.ps1) the caller restarts after it
# has finished, so this only exits. Headless and dry runs never restart. Nothing else restarts the PC.
# The logs are copied to the deploy USB (Save-FinalLogs) after the transcript is stopped and before the restart.
function Complete-Run( [bool] $RestartRequested ) {
	"Summary:`r`n$( $state.SummaryText )";
	$restart = $RestartRequested -and -not $DryRun -and -not $Headless -and -not $Lab;
	if( $restart ) { if( $CallerRestarts ) { 'Restart now: the window closed; FirstLogon.ps1 restarts the PC after this script exits.'; } else { 'Restart now: restarting the PC.'; } }
	try { Stop-Transcript | Out-Null; } catch {}
	# After the transcript is closed (so it is complete on the USB), before the restart.
	if( -not $DryRun -and -not $Lab ) { try { Save-FinalLogs; } catch {} }
	try { $mutex.ReleaseMutex(); } catch {}
	if( $restart -and -not $CallerRestarts ) {
		try { Restart-Computer -Force -ErrorAction 'Stop'; }
		catch { try { & "$env:SystemRoot\System32\shutdown.exe" '/r' '/t' '0' '/f' | Out-Null; } catch {} }
	}
}

# Headless (monthly task as SYSTEM): run the worker here, no window.
if( $Headless ) {
	try { & $worker $state $cfg; } catch { "Worker error: $_" | Write-Warning; }
	if( $Lab ) {
		# Lab mode: never restart. Failure wins; then 3010 when a restart is needed (vendor tools and Windows Update feed
		# $state.RebootRequired); else 0.
		$labReboot = [bool] $state.RebootRequired;
		$labCode = if( $state.Outcome -ne 'OK' -and $state.Outcome -ne 'Warning' ) { 1 } elseif( $labReboot ) { 3010 } else { 0 };
		$labMsg = if( $labReboot -and $Reboot -and -not $DryRun ) { 'Reboot required (lab maintenance: restart scheduled at the end)' } elseif( $labReboot ) { 'Reboot required (not restarting: lab mode)' } else { 'No reboot required (lab mode)' };
		$labLine = '{0:HH:mm:ss} {1,-5} {2}. Exit code {3}.' -f [datetime]::Now, 'INFO', $labMsg, $labCode;
		$labLine;
		try { Add-Content -LiteralPath $cfg.LogFile -Value $labLine -Encoding 'UTF8'; } catch {}
		Complete-Run $false;
		# The only restart call in lab mode, after the logs are saved: opt-in (-Reboot), never in a dry run, only when a restart is needed. 60 s notice, no /f, no prompt.
		if( $Reboot -and $labReboot -and -not $DryRun ) { $rbLine = '{0:HH:mm:ss} {1,-5} Lab maintenance: restart needed; restarting in 60 seconds (shutdown.exe /r /t 60 /d p:2:17).' -f [datetime]::Now, 'INFO'; $rbLine; try { Add-Content -LiteralPath $cfg.LogFile -Value $rbLine -Encoding 'UTF8'; } catch {}; try { & "$env:SystemRoot\System32\shutdown.exe" '/r' '/t' '60' '/c' 'Updates installed: restarting to finish (planned maintenance).' '/d' 'p:2:17' | Out-Null; } catch {} }
		exit $labCode;
	}
	Complete-Run $false;
	if( $state.Outcome -eq 'Failed' ) { exit 1; } else { exit 0; }
}

#region Window
# Dark window (restrained, Apple-style): near-black base, raised surfaces, one accent, status colours tuned for dark.
# Hierarchy: current step and ETA on top, a thin progress bar, then the log in a monospace font. All text is at least
# 4.5:1 against its background. WinForms only (full Windows; the window never runs in WinPE), no new dependency.
# System DPI aware, so text stays sharp on scaled displays; sizes in pixels go through Px.
try {
	Add-Type -Namespace 'ItRepo' -Name 'Ui' -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hwnd, string app, string idList);
'@;
	[void] [ItRepo.Ui]::SetProcessDPIAware();
} catch {}
$script:dpiScale = 1.0;
try { $g = [System.Drawing.Graphics]::FromHwnd( [IntPtr]::Zero ); $script:dpiScale = $g.DpiX / 96; $g.Dispose(); } catch {}
function Px( [double] $N ) { return [int] [math]::Round( $N * $script:dpiScale ); }
function Get-UiColor( [string] $Hex ) { return [System.Drawing.ColorTranslator]::FromHtml( $Hex ); }
$ui = @{
	Bg = Get-UiColor '#1C1C1E'; Surface = Get-UiColor '#2C2C2E'; Field = Get-UiColor '#242426'; Separator = Get-UiColor '#3A3A3C';
	Text = Get-UiColor '#F5F5F7'; Secondary = Get-UiColor '#A1A1A6'; Accent = Get-UiColor '#0A84FF'; AccentFill = Get-UiColor '#0071E3';
	Ok = Get-UiColor '#30D158'; Warn = Get-UiColor '#FF9F0A'; Fail = Get-UiColor '#FF6961';
	WarnFill = Get-UiColor '#3A2A12'; WarnFillHover = Get-UiColor '#4A3518';
};
# Segoe UI Variable (Windows 11) when installed, else Segoe UI; Cascadia Mono, else Consolas, for the log.
$installedFonts = @();
try { $installedFonts = @( ( New-Object -TypeName 'System.Drawing.Text.InstalledFontCollection' ).Families | ForEach-Object { $_.Name } ); } catch {}
function Select-UiFont( [string[]] $Names ) { foreach( $n in $Names ) { if( $installedFonts -contains $n ) { return $n; } }; return $Names[-1]; }
$fontText = Select-UiFont 'Segoe UI Variable Text', 'Segoe UI';
$fontDisplay = Select-UiFont 'Segoe UI Variable Display', 'Segoe UI';
$fontMono = Select-UiFont 'Cascadia Mono', 'Consolas';
function New-UiFont( [string] $Family, [single] $Size, [System.Drawing.FontStyle] $Style = 'Regular' ) { return New-Object -TypeName 'System.Drawing.Font' -ArgumentList $Family, $Size, $Style; }
function New-UiSpacer( [int] $Height ) { $p = New-Object -TypeName 'System.Windows.Forms.Panel'; $p.Dock = 'Top'; $p.Height = Px $Height; return $p; }
function New-UiButton( [string] $Text, [int] $Width, [bool] $Primary ) {
	$b = New-Object -TypeName 'System.Windows.Forms.Button';
	$b.Text = $Text; $b.Width = Px $Width; $b.Height = Px 32; $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0;
	$b.Margin = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 8 ), 0, 0, 0;
	$b.Font = New-UiFont $fontText 9.5 'Regular'; $b.Cursor = [System.Windows.Forms.Cursors]::Hand;
	if( $Primary ) { $b.BackColor = $ui.AccentFill; $b.ForeColor = [System.Drawing.Color]::White; $b.FlatAppearance.MouseOverBackColor = Get-UiColor '#0A6ED1'; $b.FlatAppearance.MouseDownBackColor = Get-UiColor '#005BBF'; }
	else { $b.BackColor = $ui.Surface; $b.ForeColor = $ui.Text; $b.FlatAppearance.MouseOverBackColor = Get-UiColor '#3A3A3C'; $b.FlatAppearance.MouseDownBackColor = Get-UiColor '#48484A'; }
	return $b;
}

$form = New-Object -TypeName 'System.Windows.Forms.Form';
$form.Text = "Workstation updates$( if( $DryRun ) { ' (dry run)' } )";
$form.Size = New-Object -TypeName 'System.Drawing.Size' -ArgumentList ( Px 900 ), ( Px 620 );
$form.MinimumSize = New-Object -TypeName 'System.Drawing.Size' -ArgumentList ( Px 660 ), ( Px 440 );
$form.StartPosition = 'CenterScreen';
$form.Font = New-UiFont $fontText 9.5;
$form.BackColor = $ui.Bg; $form.ForeColor = $ui.Text;
# Dark title bar (Windows 11 and Windows 10 20H1+: attribute 20; older builds: 19). Ignored where unsupported.
$form.Add_HandleCreated( { try { $on = 1; if( [ItRepo.Ui]::DwmSetWindowAttribute( $form.Handle, 20, [ref] $on, 4 ) -ne 0 ) { [void] [ItRepo.Ui]::DwmSetWindowAttribute( $form.Handle, 19, [ref] $on, 4 ); } } catch {} } );

# Header: who and what, quiet (secondary text). The current step below is the loudest thing on the page.
$header = New-Object -TypeName 'System.Windows.Forms.Label';
$header.Dock = 'Top'; $header.Height = Px 34; $header.AutoEllipsis = $true;
$header.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 20 ), ( Px 12 ), ( Px 20 ), 0;
$header.Font = New-UiFont $fontText 9; $header.ForeColor = $ui.Secondary;
$header.Text = 'Starting...';

# Progress page: step (large), step counter and elapsed time, ETA, thin progress bar, live log.
$progressPage = New-Object -TypeName 'System.Windows.Forms.Panel';
$progressPage.Dock = 'Fill'; $progressPage.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 20 ), ( Px 8 ), ( Px 20 ), ( Px 20 );
$stepLabel = New-Object -TypeName 'System.Windows.Forms.Label';
$stepLabel.Dock = 'Top'; $stepLabel.Height = Px 36; $stepLabel.Text = 'Starting...'; $stepLabel.AutoEllipsis = $true;
$stepLabel.Font = New-UiFont $fontDisplay 16 'Bold'; $stepLabel.ForeColor = $ui.Text;
$metaLabel = New-Object -TypeName 'System.Windows.Forms.Label';
$metaLabel.Dock = 'Top'; $metaLabel.Height = Px 22; $metaLabel.AutoEllipsis = $true;
$metaLabel.Font = New-UiFont $fontText 9.5; $metaLabel.ForeColor = $ui.Secondary;
$etaLabel = New-Object -TypeName 'System.Windows.Forms.Label';
$etaLabel.Dock = 'Top'; $etaLabel.Height = Px 26; $etaLabel.AutoEllipsis = $true;
$etaLabel.Font = New-UiFont $fontText 11.5 'Bold'; $etaLabel.ForeColor = $ui.Text;
# Thin bar: a track with a fill. Known percent: the fill grows. Unknown: a short segment glides across (its own timer,
# running only then), so a long step visibly is still working.
$barTrack = New-Object -TypeName 'System.Windows.Forms.Panel';
$barTrack.Dock = 'Top'; $barTrack.Height = Px 6; $barTrack.BackColor = $ui.Separator;
$barFill = New-Object -TypeName 'System.Windows.Forms.Panel';
$barFill.BackColor = $ui.Accent; $barFill.Height = Px 6; $barFill.Width = 0; $barFill.Left = 0; $barFill.Top = 0;
$barTrack.Controls.Add( $barFill );
$script:barPercent = -1; $script:barPhase = 0.0;
function Update-Bar {
	$w = $barTrack.ClientSize.Width;
	if( $script:barPercent -ge 0 ) { $barFill.Left = 0; $barFill.Width = [int] ( $w * [math]::Min( 100, $script:barPercent ) / 100 ); }
	else { $seg = [int] ( $w * 0.22 ); $barFill.Width = $seg; $barFill.Left = [int] ( ( $w + $seg ) * $script:barPhase ) - $seg; }
}
$barTimer = New-Object -TypeName 'System.Windows.Forms.Timer';
$barTimer.Interval = 30;
$barTimer.Add_Tick( { $script:barPhase = ( $script:barPhase + 0.012 ) % 1.0; Update-Bar; } );
$barTrack.Add_Resize( { Update-Bar; } );
$logFrame = New-Object -TypeName 'System.Windows.Forms.Panel';
$logFrame.Dock = 'Fill'; $logFrame.BackColor = $ui.Field;
$logFrame.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 12 ), ( Px 10 ), ( Px 4 ), ( Px 4 );
$logBox = New-Object -TypeName 'System.Windows.Forms.TextBox';
$logBox.Dock = 'Fill'; $logBox.Multiline = $true; $logBox.ReadOnly = $true; $logBox.ScrollBars = 'Both'; $logBox.WordWrap = $false;
$logBox.BorderStyle = 'None'; $logBox.Font = New-UiFont $fontMono 9;
$logBox.BackColor = $ui.Field; $logBox.ForeColor = $ui.Text;
$logFrame.Controls.Add( $logBox );
# Dark scroll bars (Windows 10 1809+; ignored elsewhere).
$darkScroll = { param( $src, $e ) try { [void] [ItRepo.Ui]::SetWindowTheme( $src.Handle, 'DarkMode_Explorer', $null ); } catch {} };
$logBox.Add_HandleCreated( $darkScroll );
# "BIOS on battery: Off/On" (secondary, below the log): the live $state.BiosOnBattery. Always clickable while the run
# has BIOS updates; the worker reads it whenever it evaluates the BIOS gate. A flip during the vendor step only changes
# the setting. Turning it on asks first and shows the battery charge. Every change is logged with its time.
# Hidden when this run has no BIOS updates.
$biosBar = New-Object -TypeName 'System.Windows.Forms.Panel';
$biosBar.Dock = 'Bottom'; $biosBar.Height = Px 36;
$biosToggle = New-Object -TypeName 'System.Windows.Forms.CheckBox';
$biosToggle.Appearance = 'Button'; $biosToggle.AutoCheck = $false; $biosToggle.FlatStyle = 'Flat'; $biosToggle.FlatAppearance.BorderSize = 1;
$biosToggle.Dock = 'Left'; $biosToggle.Width = Px 190; $biosToggle.TextAlign = 'MiddleCenter'; $biosToggle.Cursor = [System.Windows.Forms.Cursors]::Hand;
$biosToggle.Font = New-UiFont $fontText 9.5;
$biosNote = New-Object -TypeName 'System.Windows.Forms.Label';
$biosNote.Dock = 'Fill'; $biosNote.TextAlign = 'MiddleLeft'; $biosNote.AutoEllipsis = $true;
$biosNote.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 12 ), 0, 0, 0;
$biosNote.Font = New-UiFont $fontText 9; $biosNote.ForeColor = $ui.Secondary;
$biosBar.Controls.AddRange( @( $biosNote, $biosToggle ) );
$script:biosShown = '';
function Update-BiosToggle {
	$gate = "$( $state.BiosGate )"; $on = [bool] $state.BiosOnBattery; $refusal = "$( $state.BiosRefusal )"; $ran = [bool] $state.BiosRanOnBattery;
	$key = "$gate|$on|$refusal|$ran";
	if( $key -eq $script:biosShown ) { return; }
	$script:biosShown = $key;
	$biosBar.Visible = $gate -ne 'Off'; $biosSpacer.Visible = $biosBar.Visible;
	$biosToggle.Checked = $on;
	$biosToggle.Text = "BIOS on battery: $( if( $on ) { 'On' } else { 'Off' } )";
	$biosToggle.Cursor = [System.Windows.Forms.Cursors]::Hand;
	if( $on ) {
		$biosToggle.BackColor = $ui.WarnFill; $biosToggle.ForeColor = $ui.Warn; $biosToggle.FlatAppearance.BorderColor = $ui.Warn;
		$biosToggle.FlatAppearance.CheckedBackColor = $ui.WarnFill; $biosToggle.FlatAppearance.MouseOverBackColor = $ui.WarnFillHover; $biosToggle.FlatAppearance.MouseDownBackColor = $ui.WarnFillHover;
	} else {
		$biosToggle.BackColor = $ui.Surface; $biosToggle.ForeColor = $ui.Text; $biosToggle.FlatAppearance.BorderColor = $ui.Separator;
		$biosToggle.FlatAppearance.CheckedBackColor = $ui.Surface; $biosToggle.FlatAppearance.MouseOverBackColor = $ui.Separator; $biosToggle.FlatAppearance.MouseDownBackColor = $ui.Separator;
	}
	# One line, always saying what the toggle does now and why BIOS was or was not skipped.
	$floor = 'Needs 50% charge or more.';
	$hint = if( $refusal ) {
		if( $on ) { "BIOS was skipped: $refusal It runs again at the end if the charge allows." } else { "BIOS was skipped: $refusal Turn this On to run it at the end instead." }
	} elseif( $gate -eq 'Closed' ) { 'The run is over; this setting no longer applies.' }
	elseif( $ran ) { 'BIOS is allowed on battery in this run. Do not unplug or turn off the PC.' }
	elseif( $on ) { "BIOS updates may run on battery. $floor" }
	else { "Off: BIOS updates wait for the charger. Click to allow them on battery. $floor" };
	$biosNote.ForeColor = if( $refusal -or ( $on -and -not $ran ) -or $ran ) { $ui.Warn } else { $ui.Secondary };
	$biosNote.Text = $hint;
}
function Write-BiosToggleLog( [string] $Text ) {
	$line = '{0:HH:mm:ss} WARN  {1}' -f [datetime]::Now, "$Text (window, $( Get-Date -Format 'yyyy-MM-dd HH:mm:ss' ))";
	$state.Queue.Enqueue( $line );
	try { Add-Content -LiteralPath $cfg.LogFile -Value $line -Encoding 'UTF8'; } catch {}
	Write-Host $line;
}
$biosToggle.Add_Click( {
	$want = -not [bool] $state.BiosOnBattery;
	$pw = Get-PowerInfo;
	$batt = if( -not $pw.HasBattery ) { 'no battery found' } else { "$( $pw.ChargeText ), $( if( $pw.OnBattery ) { 'on battery' } else { 'on mains power' } )" };
	if( $want ) {
		$msg = "Allow BIOS updates while this PC runs on battery?`r`n`r`nIf the power runs out during a BIOS update, the PC can be left unable to start (bricked).`r`n`r`nBattery now: $batt.`r`nBIOS updates are still skipped below 50% charge or when the charge cannot be read. The vendor tool or the BIOS package may refuse on battery anyway.`r`n`r`nPlug in the charger if you can.";
		$a = [System.Windows.Forms.MessageBox]::Show( $form, $msg, 'BIOS on battery', 'YesNo', 'Warning', 'Button2' );
		if( $a -ne 'Yes' ) { Write-BiosToggleLog "BIOS on battery: stays Off (confirmation declined; battery $batt)"; return; }
	}
	$sync = $state.PSBase.SyncRoot;
	[System.Threading.Monitor]::Enter( $sync );
	try { $state.BiosOnBattery = $want; $gate = "$( $state.BiosGate )"; } finally { [System.Threading.Monitor]::Exit( $sync ); }
	$late = if( $gate -eq 'Running' ) { '; the vendor step is running, so this only changes the setting' } elseif( $gate -eq 'Closed' ) { '; the run is over' } else { '' };
	Write-BiosToggleLog "BIOS on battery: $( if( $want ) { 'On' } else { 'Off' } ) (battery $batt$late)";
	Update-BiosToggle;
} );
$biosSpacer = New-Object -TypeName 'System.Windows.Forms.Panel'; $biosSpacer.Dock = 'Bottom'; $biosSpacer.Height = Px 12;
# Dock order: Fill first, then the Top and Bottom controls in reverse.
$progressPage.Controls.AddRange( @( $logFrame, $biosSpacer, $biosBar, ( New-UiSpacer 16 ), $barTrack, ( New-UiSpacer 12 ), $etaLabel, $metaLabel, $stepLabel ) );
Update-BiosToggle;

# Summary page: outcome (status colour on a raised surface, with a colour strip), summary text, buttons.
$summaryPage = New-Object -TypeName 'System.Windows.Forms.Panel';
$summaryPage.Dock = 'Fill'; $summaryPage.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 20 ), ( Px 8 ), ( Px 20 ), ( Px 16 ); $summaryPage.Visible = $false;
$bannerPanel = New-Object -TypeName 'System.Windows.Forms.Panel';
$bannerPanel.Dock = 'Top'; $bannerPanel.Height = Px 52; $bannerPanel.BackColor = $ui.Surface;
$bannerStrip = New-Object -TypeName 'System.Windows.Forms.Panel';
$bannerStrip.Dock = 'Left'; $bannerStrip.Width = Px 4; $bannerStrip.BackColor = $ui.Secondary;
$banner = New-Object -TypeName 'System.Windows.Forms.Label';
$banner.Dock = 'Fill'; $banner.TextAlign = 'MiddleLeft'; $banner.AutoEllipsis = $true;
$banner.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 14 ), 0, ( Px 8 ), 0;
$banner.Font = New-UiFont $fontDisplay 14 'Bold'; $banner.ForeColor = $ui.Text;
$bannerPanel.Controls.AddRange( @( $banner, $bannerStrip ) );
$summaryFrame = New-Object -TypeName 'System.Windows.Forms.Panel';
$summaryFrame.Dock = 'Fill'; $summaryFrame.BackColor = $ui.Field;
$summaryFrame.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList ( Px 12 ), ( Px 10 ), ( Px 4 ), ( Px 4 );
$summaryBox = New-Object -TypeName 'System.Windows.Forms.TextBox';
$summaryBox.Dock = 'Fill'; $summaryBox.Multiline = $true; $summaryBox.ReadOnly = $true; $summaryBox.ScrollBars = 'Both'; $summaryBox.WordWrap = $false;
$summaryBox.BorderStyle = 'None'; $summaryBox.Font = New-UiFont $fontMono 9;
$summaryBox.BackColor = $ui.Field; $summaryBox.ForeColor = $ui.Text;
$summaryFrame.Controls.Add( $summaryBox );
$summaryBox.Add_HandleCreated( $darkScroll );
$buttons = New-Object -TypeName 'System.Windows.Forms.FlowLayoutPanel';
$buttons.Dock = 'Bottom'; $buttons.Height = Px 48; $buttons.FlowDirection = 'RightToLeft'; $buttons.Padding = New-Object -TypeName 'System.Windows.Forms.Padding' -ArgumentList 0, ( Px 14 ), 0, 0;
$closeBtn = New-UiButton 'Close' 110 $true;
$restartBtn = New-UiButton 'Restart now' 120 $false; $restartBtn.Visible = $false;
$logsBtn = New-UiButton 'Open logs folder' 140 $false;
$buttons.Controls.AddRange( @( $closeBtn, $restartBtn, $logsBtn ) );
$summaryPage.Controls.AddRange( @( $summaryFrame, ( New-UiSpacer 12 ), $bannerPanel, $buttons ) );

$form.Controls.AddRange( @( $progressPage, $summaryPage, $header ) );

$closeBtn.Add_Click( { $form.Close(); } );
$logsBtn.Add_Click( { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$logDir`""; } );
# Restart only after this script's cleanup (Complete-Run): here just remember it and close the window.
$script:restartRequested = $false;
$restartBtn.Add_Click( {
	$a = [System.Windows.Forms.MessageBox]::Show( 'Restart this PC now? Save any open work first.', 'Restart', 'YesNo', 'Question' );
	if( $a -eq 'Yes' ) { $script:restartRequested = $true; $timer.Stop(); $form.Close(); }
} );
# Closing mid-run would kill the worker (possibly during a BIOS update). Refuse until done.
$form.Add_FormClosing( {
	param( $src, $e );
	if( -not $state.Done ) {
		[void] [System.Windows.Forms.MessageBox]::Show( 'Updates are still running. Do not close this window or turn off the PC.', 'Workstation updates', 'OK', 'Warning' );
		$e.Cancel = $true;
	}
} );

# UI timer: drain the log queue and mirror the worker state. All UI changes happen here, on the UI thread.
$script:shownSummary = $false;
$script:closeAt = $null;
$timer = New-Object -TypeName 'System.Windows.Forms.Timer';
$timer.Interval = 250;
$timer.Add_Tick( {
	$line = $null; $sb = New-Object -TypeName 'System.Text.StringBuilder';
	while( $state.Queue.TryDequeue( [ref] $line ) ) { [void] $sb.AppendLine( $line ); }
	if( $sb.Length ) { $logBox.AppendText( $sb.ToString() ); }
	if( $state.Header ) { $header.Text = $state.Header; }
	Update-BiosToggle;
	# The worker puts the ETA at the end of the step text ("...  -  ETA ~3m 20s remaining"); it gets its own line.
	$stepText = "$( $state.Step )"; $eta = '';
	if( $stepText -match '^(.*?)\s+-\s+(ETA ~.*)$' ) { $stepText = $Matches[1]; $eta = $Matches[2]; }
	if( $stepLabel.Text -ne $stepText ) { $stepLabel.Text = $stepText; }
	if( $etaLabel.Text -ne $eta ) { $etaLabel.Text = $eta; }
	# Elapsed time ticks every second, so a long step (vendor tool, cumulative update) visibly is still running.
	$metaLabel.Text = 'Step {0} of {1}   {2:hh\:mm\:ss} elapsed{3}' -f $state.StepNo, $state.StepCount, ( [datetime]::Now - $state.StepStarted ), $( if( $state.Percent -ge 0 ) { '   {0}%' -f [int] [math]::Min( 100, [math]::Max( 0, [int] $state.Percent ) ) } );
	if( $state.Percent -ge 0 ) {
		if( $barTimer.Enabled ) { $barTimer.Stop(); }
		$script:barPercent = [math]::Min( 100, [math]::Max( 0, [int] $state.Percent ) ); Update-Bar;
	} elseif( -not $barTimer.Enabled -and -not $state.Done ) { $script:barPercent = -1; $barTimer.Start(); }
	if( $state.Done -and -not $script:shownSummary ) {
		$script:shownSummary = $true; $barTimer.Stop();
		$summaryBox.Text = $state.SummaryText; $summaryBox.Select( 0, 0 );
		switch( $state.Outcome ) {
			'OK' { $c = $ui.Ok; $banner.Text = 'All steps completed'; }
			'Warning' { $c = $ui.Warn; $banner.Text = 'Completed with warnings'; }
			default { $c = $ui.Fail; $banner.Text = 'One or more steps failed'; }
		}
		$banner.ForeColor = $c; $bannerStrip.BackColor = $c;
		if( $state.RebootRequired ) {
			$banner.Text += '   -   Restart required'; $restartBtn.Visible = -not $DryRun;
			# Restart becomes the primary action when it is needed. (Visible reads false while the page is hidden.)
			if( -not $DryRun ) {
				$restartBtn.BackColor = $ui.AccentFill; $restartBtn.ForeColor = [System.Drawing.Color]::White;
				$closeBtn.BackColor = $ui.Surface; $closeBtn.ForeColor = $ui.Text;
				$closeBtn.FlatAppearance.MouseOverBackColor = Get-UiColor '#3A3A3C'; $restartBtn.FlatAppearance.MouseOverBackColor = Get-UiColor '#0A6ED1';
			}
		}
		$progressPage.Visible = $false; $summaryPage.Visible = $true;
		$form.Activate();
		if( $AutoCloseSeconds -gt 0 ) { $script:closeAt = [datetime]::Now.AddSeconds( $AutoCloseSeconds ); }
	}
	if( $script:closeAt ) {
		$left = [int] [math]::Ceiling( ( $script:closeAt - [datetime]::Now ).TotalSeconds );
		$closeBtn.Text = "Close ($( [math]::Max( 0, $left ) ))";
		if( $left -le 0 ) { $timer.Stop(); $form.Close(); }
	}
} );
#endregion

# Start the worker in its own runspace so the window stays responsive.
$rs = [runspacefactory]::CreateRunspace();
$rs.ApartmentState = 'MTA';
$rs.Open();
$ps = [powershell]::Create();
$ps.Runspace = $rs;
[void] $ps.AddScript( $worker ).AddArgument( $state ).AddArgument( $cfg );
$handle = $ps.BeginInvoke();

$form.Add_Shown( { $timer.Start(); } );
[void] $form.ShowDialog();

$timer.Stop(); $barTimer.Stop();
try { if( $handle.IsCompleted ) { [void] $ps.EndInvoke( $handle ); } } catch { "Worker error: $_" | Write-Warning; }
foreach( $e in $ps.Streams.Error ) { "Worker error: $e" | Write-Warning; }
$ps.Dispose(); $rs.Dispose();
Complete-Run $script:restartRequested;
if( $state.Outcome -eq 'Failed' ) { exit 1; } else { exit 0; }
