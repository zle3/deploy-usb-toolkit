# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, others) working in this repo. Read them fully before any edit or command. When a rule and a user request conflict, stop and ask the human.

## What this is

Toolkit that turns a USB stick into an unattended Windows 11 installer (HP, Lenovo, Dell). A Python generator fills an XML template to make the answer file (`autounattend*.xml`). PowerShell builds or refreshes the stick. Two modes: `domain` (local admin, update suite, domain-join prompt) and `autopilot` (install, hardware-hash capture to the stick at the end of specialize, stop at the first OOBE screen; no audit mode, sysprep, drivers or updates). Wi-Fi is on or off per site. All site data lives outside the repo.

Repo map:

- `generator/build-autounattend.py`: builds the answer file (`--mode`, `--site`). Holds shape asserts.
- `generator/autounattend.template.xml`: template with `@@NAME@@` placeholders.
- `generator/site.example.ini`, `generator/secrets.example.ini`: config templates.
- `stick/New-DeployStick.cmd` / `.ps1`: build or refresh a stick (`-Serial`, `-IsoPath`, `-Mode`). Wipes the stick on a rebuild.
- `stick/Update-WifiDrivers.cmd` / `.ps1`: report and fill Wi-Fi driver gaps from logged hardware.
- `stick/payload/Tools/Autopilot-Capture.ps1`: autopilot step, last specialize command: hash to USB, delete `Wifi.xml`. Always exits 0.
- `stick/payload/Tools/Check-Protected.vbs`: protected-PC guard used by WinPE.
- `stick/payload/Tools/Collect-AutopilotHash.cmd`: manual hash capture to the USB (Shift+F10 at OOBE) when the automatic capture fails.
- `stick/payload/Tools/Log-Serial.vbs`, `Log-NetHardware.vbs`, `Save-PeLogs.vbs`, `Pending-Age.vbs`: WinPE logging and re-image guard helpers (VBScript).
- `stick/payload/Tools/Collect-*.cmd` / `.ps1`, `Run-Updates.cmd`: log and diagnostics collection, update launcher.
- `stick/payload/Tools/Updates/`: vendor update suite (`Update-Workstation.ps1`, HP/Dell/Lenovo runners, `Save-AutopilotHash.ps1`).
- `stick/payload/Tools/Protected-PCs.example.txt`: placeholder protected-PC list.
- `tools/portable-check`, `tools/denylist-gate`: leak gates. Run before every commit.
- `tools/Add-ComputerToOU.ps1`: optional AD helper (example config included).
- `docs/modes.md`: mode and Wi-Fi behavior, config keys. `docs/autopilot-quickstart.md`: technician flow and failure recovery.

## Config

- Real `site.ini` and `secrets.ini` live outside the repo. Pass the folder with `--site <dir>` or set `DEPLOY_SITE`.
- Copy `generator/site.example.ini` to `<dir>/site.ini` and `generator/secrets.example.ini` to `<dir>/secrets.ini`. Edit the copies only.
- Keys per mode:
  - autopilot, `wifi = off`: `time_zone` and `[sticks]`. No `secrets.ini` (it is not read).
  - autopilot, `wifi = on`: add `wifi_ssid`, `wifi_auth`, and `wifi_key` in `secrets.ini`.
  - domain: `time_zone`, `[sticks]`, `admin_user`, `admin_password`. With `wifi = on` also `wifi_ssid`, `wifi_auth`, `wifi_key`.
- A `site.ini` with no `wifi` line counts as `on`.
- Never commit real config or any generated `autounattend*.xml`. Generated answer files hold passwords and keys in plain text. Treat them as secrets.

## Build and test commands

Generator (run from the repo root):

```
python3 -I generator/build-autounattend.py generator/autounattend.template.xml <out>/autounattend.xml --mode domain --site <dir> --no-package
python3 -I generator/build-autounattend.py generator/autounattend.template.xml <out>/autounattend-autopilot.xml --mode autopilot --site <dir> --no-package
```

The output name must match the mode (`autounattend.xml` for domain, `autounattend-autopilot.xml` for autopilot). Write output outside the repo.

Test all 4 mode x wifi combinations with fake values in a temp dir:

```
T=$(mktemp -d); mkdir "$T/site" "$T/out"
printf '[site]\nwifi = off\nwifi_ssid = TestNet\nwifi_auth = WPA2PSK\nadmin_user = testadmin\ntime_zone = UTC\n[sticks]\n1 = TESTSERIAL1\n' > "$T/site/site.ini"
printf '[secrets]\nwifi_key = test-passphrase-123\nadmin_password = Test-Pass-123\n' > "$T/site/secrets.ini"
for w in on off; do
  sed -i "s/^wifi = .*/wifi = $w/" "$T/site/site.ini"
  for m in domain autopilot; do
    o=autounattend.xml; [ $m = autopilot ] && o=autounattend-autopilot.xml
    python3 -I generator/build-autounattend.py generator/autounattend.template.xml "$T/out/$o" --mode $m --site "$T/site" --no-package || echo FAIL $m $w
  done
done
rm -rf "$T"
```

Each run must print the mode, the pe.cmd command count (domain 37, autopilot 35) and a longest line of 259 or fewer. Use fake values only.

XML parse check (on each generated file):

```
python3 -c "import xml.dom.minidom,sys; [xml.dom.minidom.parse(f) for f in sys.argv[1:]]; print('xml ok')" "$T/out/"*.xml
```

PowerShell AST parse check, run from WSL (never `cmd /c`). Replace `<winpath>` with the Windows path of the `.ps1` (use `wslpath -w`):

```
cat > "$T/ast.ps1" <<'PS'
param([string]$Path)
$e = $null; $t = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$t, [ref]$e)
if ($e) { $e | ForEach-Object { $_.ToString() }; exit 1 } else { 'ast ok' }
PS
powershell.exe -NoProfile -File "$(wslpath -w "$T/ast.ps1")" -Path '<winpath>'
```

## Hard rules

- Never store or print an Autopilot hardware hash on the PC. The hash goes to the USB only, never to a log.
- Never print secrets, PSKs, passwords or serial numbers, in output, logs, commits or docs.
- Keep line endings byte-exact. CRLF in `.cmd`, `.ps1`, `.vbs`. LF in `.py`, `.sh`. `.gitattributes` sets `* -text`. Edit with binary-safe tools (Python `rb`/`wb`, `sed -i` on LF files only). Check with `git diff --stat` that no whole file changed.
- Setup WinPE has no `findstr`, `wmic` or PowerShell. In pe.cmd and WinPE steps use cmd built-ins, `diskpart` and `cscript` VBScript only.
- pe.cmd lines are limited to 259 characters. Keep the generator's own asserts passing. Never delete or loosen an assert.
- Single-quote paths that contain `$WinPEDriver$` in PowerShell (and escape `$` in any shell).
- Never run vendor installers, not even to extract them.
- Never format, wipe or write to a USB stick, and never run `New-DeployStick`, without explicit human confirmation that names the stick.
- Never weaken the protected-PC guard or the re-image guard (`Check-Protected.vbs`, the `Protected-PCs.txt` requirement in `New-DeployStick.ps1`, the WinPE re-image checks).
- No fake user agents and no bot-check circumvention when downloading vendor files. If a download is blocked, ask the human.

## Mode invariants

- Autopilot mode has no `LocalAccounts`, no `AutoLogon`, no OOBE skips, no `FirstLogon`, no `Reseal`/audit mode and no sysprep. Its only extra step is the specialize capture line.
- `Autopilot-Capture.ps1` never fails setup (always exit 0) and never installs drivers or updates; the RMM does those after enrollment.
- `wifi = off` leaves no `keyMaterial`, no `Wifi.xml` and no `netsh wlan` lines. The generator checks this.
- The never-sleep, never-hibernate power policy (specialize) applies in both modes.

## Before you commit or push

1. Run both gates on the repo:
   ```
   python3 -I tools/portable-check .
   python3 -I tools/denylist-gate .
   ```
2. Both must exit 0. Output never shows matched values.
3. The gates need the owner's local denylist (`~/.config/portable-denylist.txt` or `$PORTABLE_DENYLIST`) and site config (`$DEPLOY_SITE`). Without them they fail closed (exit 2, "cannot verify"). That is intended. A fork user should create their own denylist (one term per line: company names, domains, hostnames, SSIDs, serials, user names) and point `DEPLOY_SITE` at their own site folder. See each tool's header for options such as `--denylist`, `--site-dir`, `--optional`.
4. Never use `--no-verify`. Never weaken or bypass a gate, and never edit a gate to make a check pass, without the owner's approval.
5. Never force-push.

## Untested areas

From `docs/autopilot-quickstart.md`:

- The automatic hash capture during specialize is not yet field-tested on real PCs (Shift+F10 at OOBE is the documented fallback).
- With `wifi = on`, autopilot leaves the key in `Panther\unattend.xml` until the RMM removes it.
- USB-only Wi-Fi dongles get no Wi-Fi profile in autopilot mode.

Say so when a change touches these. Do not claim they work.
