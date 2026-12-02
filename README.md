# Deploy-USB toolkit

A toolkit that turns a USB stick into an unattended Windows 11 installer for HP, Lenovo and Dell PCs. A Python script builds the answer file (`autounattend.xml`). A PowerShell script builds or refreshes the stick. Everything site-specific lives in config files that are never committed.

> **Warning: this stick wipes disk 0, every time, with no prompt.** It runs `SELECT DISK=0` and `CLEAN` in WinPE and installs Windows there. It is built for quickly redeploying PCs, not for choosing a disk. On a PC with more than one drive, Windows does not promise which drive is disk 0, and with Intel VMD/RST on, WinPE may not see the NVMe drive at all, so disk 0 can be the wrong drive or even another USB drive. Everything on disk 0 is lost. Remove or disconnect drives you want to keep, keep the protected-PC list current, and test on a spare PC first. Use at your own risk (see [LICENSE](LICENSE)).

## What it does

- Boots on UEFI PCs with Secure Boot on. The stick is plain FAT32 with the unmodified Windows ISO (install.wim is split when it is 4 GB or larger).
- Wipes disk 0 and installs Windows 11 Pro, with no prompts (see the warning above).
- Refuses to image protected PCs (a serial/UUID list) and PCs it already imaged.
- Loads Wi-Fi and 5G drivers in WinPE and adds them to the installed Windows, so OOBE and Autopilot have a network.
- Logs each PC (serial, network hardware, setup logs) back to the stick.
- Runs in one of two modes:
  - `domain`: local admin, vendor updates at first sign-in, domain-join prompt.
  - `autopilot`: install, hardware-hash capture to the stick at the end of setup, then stop at the first OOBE screen for the end user. No audit mode, no sysprep, no drivers or updates (the RMM does those).
- Wi-Fi can be switched on or off in the answer file (`wifi = on|off` in `site.ini`).

See [docs/modes.md](docs/modes.md) for the mode and Wi-Fi details and [docs/autopilot-quickstart.md](docs/autopilot-quickstart.md) for the technician flow.

## Requirements

- A Windows PC with PowerShell 5.1 to build sticks. Admin rights are needed only to wipe and rebuild a stick.
- Python 3 to run the generator (Windows, WSL or Linux).
- A Windows 11 x64 ISO (Pro edition must be present).
- A USB stick of 32 GB or more (USB 3 recommended). The disk is wiped on a rebuild.
- Your own Wi-Fi/WWAN drivers in `stick/payload/$WinPEDriver$/` (not included).
- A `Tools\Protected-PCs.txt` with at least one entry (see `stick/payload/Tools/Protected-PCs.example.txt`). The stick builder refuses an empty list.

## Quick start

1. Create the site config:
   ```
   mkdir site
   copy generator\site.example.ini site\site.ini
   ```
   Edit `site\site.ini`. For autopilot with `wifi = off` you need only `time_zone` and the `[sticks]` section. Anything else (Wi-Fi on, domain mode) also needs `site\secrets.ini`, copied from `generator\secrets.example.ini`. See [docs/modes.md](docs/modes.md) for the keys per mode.
2. Build the answer file:
   ```
   python3 -I generator/build-autounattend.py --mode autopilot --site site
   python3 -I generator/build-autounattend.py --mode domain --site site
   ```
   The output is `autounattend.xml` (domain) or `autounattend-autopilot.xml` (autopilot). Copy it to `stick/payload/`.
3. Find the stick's disk serial and add it under `[sticks]` in `site.ini` as `<id> = <serial>`:
   ```
   Get-Disk | ft Number,FriendlyName,SerialNumber,BusType,Size
   ```
4. Put the site folder next to `New-DeployStick.ps1` as `site\`. Build the stick:
   ```
   stick\New-DeployStick.cmd -Serial <serial> -IsoPath <Windows11.iso> -Mode autopilot
   ```
   This wipes the stick. Later, to refresh scripts only (no wipe, no admin):
   ```
   stick\New-DeployStick.cmd -Serial <serial> -Mode autopilot
   ```
   Without `-Mode`, the `[stick-modes]` section of `site.ini` decides (`<stick ID or serial> = domain|autopilot`). No entry means `domain`.
5. Boot the target PC from the stick (boot-menu key varies by vendor).

## Layout

```
generator/
  build-autounattend.py       builds the answer file (--mode, --site)
  autounattend.template.xml   template with @@NAME@@ placeholders
  site.example.ini            site settings template
  secrets.example.ini         secrets template
stick/
  New-DeployStick.cmd/.ps1    build or refresh a stick (-Serial, -IsoPath, -Mode)
  Update-WifiDrivers.cmd/.ps1 report and fill Wi-Fi driver gaps from the logged hardware
  payload/Tools/              scripts copied to the stick (guards, logging, hash capture, update suite)
tools/
  portable-check, denylist-gate   leak checks to run before publishing
  Add-ComputerToOU.ps1            optional AD helper (example config included)
docs/
```

## Safety notes

- Never commit `site.ini`, `secrets.ini` or any generated `autounattend*.xml`. The answer files hold the Wi-Fi key and admin password in plain text, because Windows Setup needs them there. The `.gitignore` blocks them. Treat generated answer files as secrets.
- Do not commit `Protected-PCs.txt`, device records or logs.
- The Autopilot hardware hash goes to the USB only (`Tools\Autopilot\`). It is never written to the PC and never logged. Keep the CSV off shared drives and delete it after upload.
- The answer file is copied to the PC's Panther folder during setup. It is deleted at first sign-in (domain). In autopilot mode it stays on the PC (there is no sign-in step of ours to delete it), so with `wifi = on` the Wi-Fi key is on disk in plain text until something removes it. Use `wifi = off` for autopilot unless PCs must join the site Wi-Fi at OOBE, and remove `C:\Windows\Panther\unattend*.xml` with the RMM after enrollment.
- The stick wipes disk 0, whatever drive that is. A protected-PC list and a re-image guard exist, but there is no disk selection. Test on a spare PC first.
- Run `tools/portable-check` and `tools/denylist-gate` before every commit or publish.
