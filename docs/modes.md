# Modes

The answer file is built in one of two modes (`--mode domain|autopilot`). Each mode can have Wi-Fi on or off (`wifi = on|off` in `site.ini`). A `site.ini` with no `wifi` line counts as `on`.

The output name follows the mode: `autounattend.xml` (domain) and `autounattend-autopilot.xml` (autopilot). On the stick, either one is copied to the stick root as `autounattend.xml`. `Tools\deploy-mode.txt` on the stick records which one.

## What each mode runs

| Stage | Domain | Autopilot |
|---|---|---|
| pe.cmd (WinPE) | Protected-PC guard, re-image guards, load `$WinPEDriver$`, wipe and apply Windows 11 Pro, copy answer file to Panther, add drivers, write `USBDeploy.tag`, log serial and network hardware, save WinPE logs, copy `Tools\Updates` to `C:\it-repo`, write `FirstBoot.pending`, reboot | Same, but no `C:\it-repo` copy and no `FirstBoot.pending` |
| Specialize | Never-sleep power policy, GP network wait, `net accounts /maxpwage:UNLIMITED`. Wi-Fi on: write `Wifi.xml`, add and connect the profile | Same |
| End of specialize | Nothing extra | Runs `Tools\Autopilot-Capture.ps1` from the stick (SYSTEM): hash to the USB, delete `Wifi.xml` |
| OOBE | Creates the local admin, autologon, hides the EULA page and online-account screens. Wi-Fi on: hides the OOBE network page | No local account, no autologon, no OOBE skips. Setup stops at the first OOBE screen for the end user |
| First logon | `FirstLogon.ps1`: rename PC to the BIOS serial, delete the unattend file, run `Update-Workstation.ps1 -FirstBoot`, delete `Wifi.xml` (in a `finally`), register the domain-join prompt task, restart | None. The end user signs in through Autopilot |
| End state | Domain-join prompt, then monthly update task | First OOBE screen. The technician turns the PC off; drivers and updates come from the RMM after enrollment |

Autopilot capture (`Autopilot-Capture.ps1`, last specialize command), in order:

1. Delete `C:\Windows\Setup\Scripts\Wifi.xml` if present (the profile was already imported).
2. Save the hardware hash to `<USB>\Tools\Autopilot\AutopilotHashes-<date>.csv` with `Save-AutopilotHash.ps1 -NoMarker -UsbRoot <this USB>`, up to 6 tries 20 seconds apart, and check the file exists and is not empty.
3. Always exit 0, so setup always reaches OOBE. On failure the log says `FAILED` and the technician uses Shift+F10 and `Collect-AutopilotHash.cmd` (see [autopilot-quickstart.md](autopilot-quickstart.md)).

There is no audit mode and no sysprep. Nothing else is installed before the end user's OOBE.

## Power policy

Both modes set machine policy in specialize: never sleep and never hibernate, on AC and on battery (`ACSettingIndex` and `DCSettingIndex` set to 0 under `HKLM\SOFTWARE\Policies\Microsoft\Power\PowerSettings`). The monitor timeout is not changed. This keeps the PC awake during long updates, so the network does not drop.

## Wi-Fi on or off

| | Wi-Fi on | Wi-Fi off |
|---|---|---|
| Answer file | Holds the profile and key (plain text). `netsh wlan` add and connect in specialize | No `Wifi.xml`, no key, no `netsh wlan` lines, no cleanup lines. The build checks that no key material is left |
| Domain mode | Hides the OOBE network page. First-boot updates can use the site Wi-Fi. If specialize found no Wi-Fi adapter (USB dongle only), `Update-Workstation.ps1` adds the profile later | First-boot updates need Ethernet |
| Autopilot mode | Specialize adds the profile, so OOBE and Autopilot can connect on their own. The key stays in `Panther\unattend.xml` until removed | The end user picks a network at OOBE. The hash capture needs no network |
| Secrets file | Needed (`wifi_key`) | Not needed |

## Config keys per mode

`site.ini` `[site]` and `secrets.ini` `[secrets]`:

| Key | Domain, Wi-Fi on | Domain, Wi-Fi off | Autopilot, Wi-Fi on | Autopilot, Wi-Fi off |
|---|---|---|---|---|
| `wifi` (`on`/`off`) | `on` or missing | `off` | `on` or missing | `off` |
| `time_zone` (Windows ID, see `tzutil /l`) | yes | yes | yes | yes |
| `admin_user` | yes | yes | no | no |
| `wifi_ssid`, `wifi_auth` (`WPA2PSK` or `WPA3SAE`) | yes | no | yes | no |
| `secrets.ini` `wifi_key` (8-63 characters) | yes | no | yes | no |
| `secrets.ini` `admin_password` | yes | yes | no | no |
| `[sticks]` (`<id> = <disk serial>`) | yes | yes | yes | yes |

- `[sticks]` is read by `New-DeployStick.ps1`, not by the generator. A stick with no ID here is refused.
- `[excluded-sticks]` (`<name> = <disk serial>`) lists disks the stick builder must never touch.
- `[stick-modes]` (`<stick ID or serial> = domain|autopilot`) sets a stick's default mode when `-Mode` is not given.
- In autopilot mode with Wi-Fi off, `secrets.ini` is not read at all. You need only `time_zone` and `[sticks]`.
- The generator stops with an `ERROR:` line when a needed key is missing or a value would break the answer file (for example an SSID containing `"`, `` ` `` or `$`).

## Choosing

- Use `autopilot` with `wifi = off` when the PC will be registered in Autopilot and you do not want a key in the answer file.
- Use `autopilot` with `wifi = on` when PCs should join the site Wi-Fi at OOBE on their own, and plan to remove `Panther\unattend.xml` afterwards (RMM).
- Use `domain` for PCs that join a local domain and get the update suite.
