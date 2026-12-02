# Autopilot quick start

For technicians who only prepare Autopilot devices. The stick is already built in autopilot mode. This page covers what happens and what to do when it fails.

## Flow

1. Plug the stick into the PC.
2. Boot from the stick (boot-menu key varies by vendor). The stick wipes disk 0 (see the README warning).
3. The PC installs Windows with network drivers loaded in WinPE. No input is needed. The PC restarts by itself.
4. Near the end of setup, before the first setup screen, `Tools\Autopilot-Capture.ps1` runs from the stick on its own. It saves the hardware hash CSV to `<USB>\Tools\Autopilot\` and deletes `Wifi.xml`. There is no audit mode, no sysprep, and no driver or update step: those come from the RMM after enrollment.
5. The PC stops at the first OOBE screen (region). Turn it off there: hold the power button, or press Shift+F10 and run `shutdown /s /t 0`.
6. Remove the stick. The PC is untouched and ready for the end user's OOBE and Autopilot.

Leave the stick in until the first OOBE screen shows.

## Logs

`<USB>\drop\Logs\<serial>\`. The capture writes `autopilot-capture.log`: `OK on try N` means the hash is saved. The hash is never in a log.

## If it fails

The log ends with `FAILED`, or there is no new row for the PC in the CSV. Setup still reaches the OOBE screen.

1. Keep the stick in and stay on the first OOBE screen.
2. Press Shift+F10. A command prompt opens (already running as administrator).
3. Run `<USB>\Tools\Collect-AutopilotHash.cmd` (for example `D:\Tools\Collect-AutopilotHash.cmd`). It saves the hash to `<USB>\Tools\Autopilot\`.
4. Turn the PC off: `shutdown /s /t 0`.
5. Check `drop\Logs\<serial>\autopilot-capture.log` for the reason.

## Upload the hash to Intune

1. Collect the CSV files from `<USB>\Tools\Autopilot\` (`AutopilotHashes-<date>.csv`). Later rows for the same serial replace earlier ones.
2. In the Intune admin center, go to Devices, Enrollment, Windows, Devices (Windows Autopilot devices), then Import.
3. Select the CSV and import. Wait for the import to finish, then assign the Autopilot profile.
4. Delete the CSV from the stick and from any temporary location. The hash identifies the device. Do not email it or store it on shared drives.

## Known caveats

- The automatic capture runs during setup, before OOBE. It is not yet field-tested on real PCs; the Shift+F10 fallback is the method Microsoft documents.
- With `wifi = on`, the site Wi-Fi profile is in Windows, so OOBE and Autopilot can connect on their own. The key also stays in plain text in `C:\Windows\Panther\unattend.xml` until something removes it (for example an RMM script after enrollment). Use `wifi = off` when the end user picks their own network.
- Wi-Fi dongles that work only through USB do not get a Wi-Fi profile in this mode.
- No drivers beyond the WinPE network drivers, no BIOS or firmware, and no Windows Update in this mode. The RMM handles them after enrollment.
