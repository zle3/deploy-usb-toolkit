Workstation update suite (HP, Lenovo, Dell)
===========================================

What it does
  1. Copies this folder to C:\it-repo (skipped when already running from C:\it-repo).
  2. Waits up to 5 minutes for internet access (Wi-Fi or cable needed).
  3. Runs the vendor tool for this PC (Win32_ComputerSystem manufacturer):
       HP      HP Image Assistant 5.3.7       HP\hp-hpia-5.3.7.exe (extracted to C:\it-repo\HP\HPIA)
       Lenovo  Thin Installer 1.04.02.00024   Lenovo\lenovo_thininstaller_*.exe + Get-LnvUpdates.ps1
       Dell    Dell Command | Update 5.7.2    Dell\Dell-Command-Update-Windows-Universal-Application_*.EXE
     Manual run (default): BIOS, drivers, firmware.
     -Automatic:           drivers, firmware, vendor software. No BIOS unless -IncludeBios.
     Every installer is checked for a valid Authenticode signature from HP Inc. / Lenovo / Dell first.
  4. Runs Windows Update (built-in Windows Update API; no extra modules).
     One update at a time with a live download/install percentage on the bar. Updates flagged "may need user
     input" (common for drivers) are installed quietly, not skipped; one that truly needs input fails instead.
     The step line shows elapsed time, and the log says "still installing" every 30 s.
  5. Shows a summary: what ran, exit codes, updates installed, restart needed, log paths.
     Nothing restarts the PC by itself. Use the "Restart now" button or restart later.

How to run
  From the USB stick: double-click D:\Tools\Run-Updates.cmd (or D:\Tools\Updates\Run-Updates.cmd). Accept UAC.
  Later, on the PC:   double-click C:\it-repo\Run-Updates.cmd.
  Do not close the window or turn off the PC while it runs (BIOS/firmware updates).
  The PC does not sleep during a run. BIOS updates are skipped when a laptop is on battery.
  Logs older than 180 days are deleted from C:\it-repo\Logs at the start of each run.

  Vendor step only:    Lenovo\Run-Lenovo-Updates.cmd, HP\Run-HP-Updates.cmd, Dell\Run-Dell-Updates.cmd
                       (= Run-Updates.cmd -SkipWindowsUpdate; refuse to run on another manufacturer's PC).
  Without BIOS:        Run-Updates.cmd -Automatic
  Test only:           Run-Updates.cmd -DryRun   (installs nothing, no vendor tool, no task)

First boot (FirstLogon, as admin, after WinPE copied Tools\Updates to C:\it-repo):
  powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File C:\it-repo\Update-Workstation.ps1 -FirstBoot -AutoCloseSeconds 300
  Registers the monthly task, then runs the updates (including BIOS) with the window. The window closes 5 minutes after the summary.

After the first-boot run, the PC restarts and signs in automatically one last time (answer file LogonCount 2).
  Task "it-repo Domain Join Prompt" then turns autologon off and opens System Properties > Computer Name
  (sysdm.cpl) for the domain join. The task removes itself.

Autopilot hardware hash
  Each run adds this PC's hash to <USB>\Tools\Autopilot\AutopilotHashes-<date>.csv when the deploy USB is plugged in.
  The hash is never stored on the PC. USB not plugged in: run <USB>\Tools\Collect-AutopilotHash.cmd later.
  After a save, C:\it-repo\AutopilotHash.saved (date, serial, USB file; no hash) is written. Reruns without the USB
  then show the step as Skipped, not as a warning. Delete that file to get the warning back.
  Import: Intune admin center > Devices > Enrollment > Windows Autopilot > Devices > Import.
  New-DeployStick.ps1 moves the files (and Tools\SerialNumbers.csv) to the admin PC's records folder (device-records\<date>).

If the first-boot run is interrupted or a step fails
  WinPE writes C:\it-repo\FirstBoot.pending. Until a run finishes with no failed step, BIOS not skipped on battery,
  and nothing left in Windows Update (at most 3 passes that installed updates), task "it-repo First Boot Resume"
  reopens the update window (including BIOS) at every administrator sign-in. Success deletes the marker and the task.
  While the marker is under 3 days old, booting the USB does not re-image the PC; after that it re-images as usual.
  To re-image sooner: del C:\it-repo\FirstBoot.pending (and C:\Windows\Setup\USBDeploy.tag on the imaging day).
  To give up on the first-boot run: del the marker and run  schtasks /Delete /TN "it-repo First Boot Resume" /F

Monthly task "it-repo Monthly Updates"
  Second Tuesday of each month, 12:00 (PC local time; follows DST), as SYSTEM, no window, no prompt,
  -Automatic -Headless (no BIOS), never restarts: a restart is only reported in the log. Windows' own restart
  policy (active hours) is not changed by this script.
  PCs already deployed keep the old trigger (first Tuesday 10:00) until the task is registered again.
  Runs late if the PC was off (StartWhenAvailable). Uses C:\it-repo only; no USB needed.
  Re-register: Update-Workstation.ps1 -RegisterTask -SkipVendor -SkipWindowsUpdate   (replaces the old task)
  Remove:      schtasks /Delete /TN "it-repo Monthly Updates" /F

Lab equipment (unattended, run as administrator or SYSTEM; no window, no prompt)
  Run-LabUpdate.cmd       -Lab: Windows Update, drivers and software; no BIOS or firmware. Never restarts; a restart
                          left pending is only reported (exit 3010) and happens at the next maintenance run.
  Run-LabMaintenance.cmd  -Lab -Reboot: all updates including BIOS and firmware (BitLocker suspended, no battery
                          check: lab PCs are desktops), then one restart with a 60 s notice if one is needed.

Logs (C:\it-repo\Logs)
  Update-<time>.log       step-by-step log (same lines as the window)
  Transcript-<time>.txt   PowerShell transcript
  Summary-<time>.txt      the summary page
  HPIA-<time>\            HP Image Assistant report (HTML/JSON/XML)
  ThinInstaller-<time>\   Thin Installer logs + ti-auto-repo.log
  DCU-<time>.log          Dell Command | Update log

Logs on the deploy USB (<USB>\drop\Logs\<serial>\)
  At the end of every run (also the monthly task), if the deploy USB is plugged in, Save-LogsToUsb.ps1 copies:
    C:\it-repo\Logs\*                          -> <serial>\
    C:\Windows\Setup\Scripts\*.log, *.txt      -> <serial>\setup\Scripts\  (Specialize.log, FirstLogon.log)
    C:\Windows\Panther setupact/setuperr (+ UnattendGC) -> <serial>\setup\Panther\
    <serial>\device.txt: serial, maker, model, BIOS version, OS build, last copy time.
  Only new or changed files are copied. Summary line "Logs to USB": OK, or Skipped when the USB is not plugged in.
  Never copied: Wifi.xml, unattend*.xml, Setup\Scripts or Panther .xml files, Autopilot files, and any .xml/.csv
  holding a Wi-Fi key, password or hardware hash.
  Any PC, any time: plug in the USB and double-click <USB>\Tools\Collect-Logs.cmd (asks for admin).
  WinPE adds <serial>\winpe\ (setup and DISM logs) when imaging. New-DeployStick.ps1 moves these folders to
  the admin PC's records folder (device-logs\<serial>\).

Notes
  - Lenovo has said Thin Installer will be retired in 2027.
  - Get-LnvUpdates.ps1 is a Lenovo sample script (not Lenovo-signed). It always exits 3010 after installing,
    so Lenovo runs always report "restart required".
  - Only one run at a time; a second start says "already in progress".
