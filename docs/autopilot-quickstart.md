# Autopilot quick start

For technicians who only prepare Autopilot devices. The stick is already built in autopilot mode. This page covers what happens and what to do when it fails.

## Flow

1. Plug the stick into the PC.
2. Boot from the stick (boot-menu key varies by vendor).
3. The PC installs Windows with network drivers loaded in WinPE. No input is needed. The PC restarts by itself.
4. Windows starts in audit mode and signs in by itself.
5. If Wi-Fi is configured, the PC connects to it.
6. The script runs vendor driver updates: `Update-Workstation.ps1 -Lab -SkipWindowsUpdate`, from a temp repo, capped at 90 minutes. It never restarts the PC and never updates BIOS or firmware.
7. The script saves the hardware hash CSV to `<USB>\Tools\Autopilot\`.
8. The script runs `sysprep /oobe /shutdown`. The PC powers off.
9. Remove the stick. The PC is ready for the end user.

Leave the stick in until the PC has powered off.

## Logs

`<USB>\drop\Logs\<serial>\`. The main file is `autopilot-capture.log`. The driver step logs are copied there too. The hash is never in a log.

## If it fails

The script prints a red message and does not run sysprep.

1. Keep the stick in.
2. Run `<USB>\Tools\Collect-AutopilotHash.cmd` on the PC (it asks for admin). It saves the hash to `<USB>\Tools\Autopilot\`.
3. Delete `C:\Windows\Panther\unattend*.xml`. If you skip this, the PC returns to audit mode on every boot.
4. Run sysprep by hand:
   ```
   C:\Windows\System32\Sysprep\sysprep.exe /oobe /shutdown
   ```
5. Check `drop\Logs\<serial>\autopilot-capture.log` for the reason.

## Upload the hash to Intune

1. Collect the CSV files from `<USB>\Tools\Autopilot\` (`AutopilotHashes-<date>.csv`). Later rows for the same serial replace earlier ones.
2. In the Intune admin center, go to Devices, Enrollment, Windows, Devices (Windows Autopilot devices), then Import.
3. Select the CSV and import. Wait for the import to finish, then assign the Autopilot profile.
4. Delete the CSV from the stick and from any temporary location. The hash identifies the device. Do not email it or store it on shared drives.

## Known caveats

- Audit mode is not yet field-tested on real PCs.
- Wi-Fi dongles that work only through USB do not get a Wi-Fi profile in this mode.
- BIOS and firmware are not updated in this mode.
- The Wi-Fi profile is expected to survive `sysprep /oobe`. This is unverified.
- The driver step skips Windows Update. A pending restart is only logged; the next boot after sysprep finishes the installs.
