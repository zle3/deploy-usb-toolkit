# Builds the deploy stick's answer file from autounattend.template.xml (a schneegans unattend-generator file
# with @@NAME@@ placeholders for the site values) and the site files:
#   python3 -I build-autounattend.py [<template.xml> <out.xml>] [--mode domain|autopilot] [--site <dir>] [--no-package]
# Without <template.xml> <out.xml>: autounattend.template.xml next to this script, and the output next to it too.
# The output name follows the mode (a mismatch is refused): autounattend.xml (domain, the default) or
# autounattend-autopilot.xml (autopilot). On the stick either one is copied as autounattend.xml.
# <dir> (default: the "site" folder next to this script) holds:
#   site.ini     [site]    wifi (on or off; missing = on, as before this key existed),
#                          wifi_ssid, wifi_auth (WPA2PSK or WPA3SAE)   only with wifi = on,
#                          admin_user (local admin and autologon)      only in domain mode,
#                          time_zone (a Windows time zone ID)          always
#   secrets.ini  [secrets] wifi_key (WPA passphrase)                   only with wifi = on,
#                          admin_password (local admin and autologon) only in domain mode
#                secrets.ini is not read at all in autopilot mode with wifi = off.
# Templates: site.example.ini and secrets.example.ini next to this script. The build stops if a file or needed key
# is missing. The output still holds every value, the key and the password in plain text: Windows Setup needs them
# there, so a generated autounattend*.xml is site data too (never copy it to another site).
# Every edit below finds its spot by an exact marker and checks it is there; anything unexpected ends with an
# "ERROR:" line and exit code 1, and the output file is only written (atomically) after all checks pass.
#
# Modes:
#   domain (default): local admin + autologon, OOBE skips, FirstLogon.ps1 (rename to the BIOS serial,
#     Update-Workstation.ps1 -FirstBoot, domain-join prompt task). pe.cmd stages C:\it-repo and FirstBoot.pending.
#   autopilot: no local account, no autologon, no OOBE skips, no FirstLogon.ps1 (so no rename) and no
#     HideWirelessSetupInOOBE. oobeSystem reseals to audit mode (Microsoft-Windows-Deployment Reseal Mode=Audit);
#     in auditUser one RunSynchronous line finds \Tools\Autopilot-Capture.ps1 on drive D-Z and runs it. That script
#     captures the hash to the stick, deletes C:\Windows\Panther\unattend*.xml and any Wifi.xml, and runs
#     sysprep /oobe /shutdown. pe.cmd skips the C:\it-repo copy and FirstBoot.pending.
#   Both modes: pe.cmd guards and logs, time zone, specialize (GP network wait, never-sleep power policy,
#     net accounts /maxpwage:UNLIMITED).
# Wi-Fi:
#   on: Wifi.xml (site profile, holds the key) is written in specialize, added and connected there; domain mode
#     keeps it through Update-Workstation.ps1 (see below) and hides the OOBE network page.
#   off: no Wifi.xml, no netsh wlan lines, no Wifi.xml cleanup, no HideWirelessSetupInOOBE; the build checks that no
#     keyMaterial and no Wifi.xml are left in the output.
#
# pe.cmd (windowsPE pass) additions:
#   - Protected-PC guard, first (as soon as IMAGE_FILE is known, before the re-image guards and diskpart):
#       Tools\Check-Protected.vbs reads Tools\Protected-PCs.txt (serials, UUID=<guid>; never in this answer file,
#       which is copied to every PC's Panther folder) and prints one line. Anything but CLEAR as its last line
#       (PROTECTED: ..., ERROR: ..., a cscript error, or nothing) goes to :protected: message, the line itself (set PROT),
#       pause, wpeutil shutdown, then a pause/goto loop. It never exits and never calls :fail, because both fall
#       through to the Setup GUI. The disk is not touched.
#   - Re-image guard: boot the internal disk instead of imaging when
#       \Windows\Setup\USBDeploy.tag holds today's %DATE% (imaged today), or
#       \it-repo\FirstBoot.pending is less than 72 hours old (first-boot updates unfinished; Tools\Pending-Age.vbs).
#   - After imaging: USBDeploy.tag, serial row in Tools\SerialNumbers.csv (Tools\Log-Serial.vbs),
#     network adapter rows in Tools\NetHardware.csv (Tools\Log-NetHardware.vbs, read by Update-WifiDrivers.ps1),
#     Tools\Updates copied to C:\it-repo and FirstBoot.pending written (both domain mode only).
#   - WinPE logs (Panther setupact/setuperr, dism.log, setupapi.dev.log) to <USB>\drop\Logs\<serial>\winpe\<time>\
#     (Tools\Save-PeLogs.vbs): after imaging, and in :fail before its pause (when IMAGE_FILE is known), so failed
#     imaging leaves its logs on the stick too. The original :fail/:print line is split in two to stay under 259 chars.
# OOBE: HideWirelessSetupInOOBE (no network page; domain mode with Wi-Fi on only).
# FirstLogon.ps1 (domain mode only): unattend.xml removed before the updates; Update-Workstation.ps1 -FirstBoot replaces the
# HP-only HPIA download. Wifi.xml is removed only after Update-Workstation.ps1 exits (try/finally), so it can add the
# site Wi-Fi profile when specialize could not (only Wi-Fi a USB dongle still in driver-CD mode).
# Since 2026-11-06 it passes -CallerRestarts: Update-Workstation.ps1's "Restart now" then just closes its window and
# this script restarts after the finally and the domain join task (a restart from the window used to kill both).
# After a successful build it runs ../../package-toolkit.sh (portable deploy-toolkit .7z, code only) when that script
# exists; --no-package skips it. A packaging failure is reported but does not fail the build.
import configparser, html, os, re, subprocess, sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape as xml_escape

here = os.path.dirname(os.path.abspath(__file__))
OUT_NAME = {'domain': 'autounattend.xml', 'autopilot': 'autounattend-autopilot.xml'}

def fail(msg):
    sys.exit(f'ERROR: {msg}')

args = sys.argv[1:]
package = '--no-package' not in args
args = [a for a in args if a != '--no-package']
site_dir = os.path.join(here, 'site')
mode = 'domain'
for i, a in enumerate(args):
    if a.startswith('--mode='):
        args[i:i + 1] = ['--mode', a[len('--mode='):]]
        break
if '--mode' in args:
    i = args.index('--mode')
    if i + 1 >= len(args):
        fail('--mode needs domain or autopilot.')
    mode = args[i + 1]; del args[i:i + 2]
if mode not in OUT_NAME:
    fail('--mode must be domain or autopilot.')
if '--site' in args:
    i = args.index('--site')
    if i + 1 >= len(args):
        fail('--site needs a folder.')
    site_dir = args[i + 1]; del args[i:i + 2]
if len(args) == 0:
    args = [os.path.join(here, 'autounattend.template.xml'), os.path.join(here, OUT_NAME[mode])]
if len(args) != 2 or any(a.startswith('--') for a in args):
    sys.exit('usage: build-autounattend.py [<template.xml> <out.xml>] [--mode domain|autopilot] [--site <dir>] [--no-package]')
src, dst = args
if os.path.basename(dst) != OUT_NAME[mode]:
    fail(f'--mode {mode} writes {OUT_NAME[mode]}, not {os.path.basename(dst)}.')
domain, autopilot = mode == 'domain', mode == 'autopilot'
s = open(src, encoding='utf-8', newline='').read()

def read_ini(path, section, keys):
    if not os.path.isfile(path):
        fail(f'{path} not found. Copy {os.path.basename(path).replace(".ini", ".example.ini")} (next to '
             f'build-autounattend.py) to {path} and fill in the site values, or pass --site <dir>.')
    cp = configparser.ConfigParser(interpolation=None)
    cp.read(path, encoding='utf-8-sig')
    missing = [k for k in keys if not cp.get(section, k, fallback='')]
    if missing:
        fail(f'{path}: [{section}] lacks {", ".join(missing)}.')
    return cp, {k: cp.get(section, k) for k in keys}

site_ini = os.path.join(site_dir, 'site.ini')
cp, site = read_ini(site_ini, 'site', ['time_zone'])
wifi = cp.get('site', 'wifi', fallback='on').strip().lower()  # missing key = on: site.ini files from before it existed
if wifi not in ('on', 'off'):
    fail('site.ini wifi must be on or off.')
wifi = wifi == 'on'
site_keys = (['wifi_ssid', 'wifi_auth'] if wifi else []) + (['admin_user'] if domain else [])
secret_keys = (['wifi_key'] if wifi else []) + (['admin_password'] if domain else [])
site.update(read_ini(site_ini, 'site', site_keys)[1])
if secret_keys:  # autopilot with Wi-Fi off needs no secrets.ini at all
    site.update(read_ini(os.path.join(site_dir, 'secrets.ini'), 'secrets', secret_keys)[1])
tz = site['time_zone']
# The SSID also sits in PowerShell double-quoted strings and the time zone in a pe.cmd echo; refuse what would break them.
if wifi:
    ssid = site['wifi_ssid']
    if not (1 <= len(ssid.encode('utf-8')) <= 32) or re.search(r'["`$\x00-\x1f]', ssid):
        fail('site.ini wifi_ssid must be 1-32 bytes, without ", `, $ or control characters.')
    if site['wifi_auth'] not in ('WPA2PSK', 'WPA3SAE'):
        fail('site.ini wifi_auth must be WPA2PSK or WPA3SAE.')
    if not (8 <= len(site['wifi_key']) <= 63):
        fail('secrets.ini wifi_key must be a WPA passphrase of 8-63 characters.')
if domain and not re.fullmatch(r'[A-Za-z0-9._-]{1,20}', site['admin_user']):
    fail('site.ini admin_user must be 1-20 letters, digits, ".", "_" or "-".')
if not re.fullmatch(r'[A-Za-z0-9 .+()-]+', tz):
    fail('site.ini time_zone must be a Windows time zone ID, such as "Pacific Standard Time" (tzutil /l).')

def cut(text, start, end, what):
    """Remove the one block that runs from start up to and including the first end after it."""
    if text.count(start) != 1:
        fail(f'{src}: {what} marker found {text.count(start)} times, expected 1; is it autounattend.template.xml?')
    a = text.index(start); b = text.find(end, a + len(start))
    if b < 0:
        fail(f'{src}: end of {what} not found.')
    return text[:a] + text[b + len(end):]

def swap(text, old, new, what):
    if text.count(old) != 1:
        fail(f'{src}: {what} marker found {text.count(old)} times, expected 1; is it autounattend.template.xml?')
    return text.replace(old, new)

# Wi-Fi off: drop everything that writes, adds, connects or deletes the site Wi-Fi profile.
if not wifi:
    s = cut(s, '\t\t<File path="C:\\Windows\\Setup\\Scripts\\Wifi.xml">\n', '\t\t</File>\n', 'Wifi.xml file')
    s = swap(s, '\t{\n\t\tnetsh.exe wlan add profile filename="C:\\Windows\\Setup\\Scripts\\Wifi.xml" user=all;\n\t};\n', '',
             'Specialize netsh wlan add profile')
    s = swap(s, '\t{\n\t\tnetsh.exe wlan connect name="@@WIFI_SSID@@" ssid="@@WIFI_SSID@@";\n\t};\n', '',
             'Specialize netsh wlan connect')

# Autopilot: no local account, autologon, OOBE skips or FirstLogon.ps1; reseal to audit mode, capture there.
if autopilot:
    oobe = s.index('<settings pass="oobeSystem">')
    shell = '\t\t<component name="Microsoft-Windows-Shell-Setup" '
    a = s.find(shell, oobe); b = s.find('\t\t</component>\n', a)
    if a < 0 or b < 0 or s.find(shell, a + 1) >= 0 or s.find('</settings>', oobe) < b:
        fail(f'{src}: oobeSystem Microsoft-Windows-Shell-Setup component not found once.')
    s = s[:a] + ('\t\t<component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">\n'
                 '\t\t\t<Reseal>\n\t\t\t\t<Mode>Audit</Mode>\n\t\t\t</Reseal>\n\t\t</component>\n') + s[b + len('\t\t</component>\n'):]
    s = cut(s, '\t\t<File path="C:\\Windows\\Setup\\Scripts\\FirstLogon.ps1">\n', '\t\t</File>\n', 'FirstLogon.ps1 file')
    # Audit mode signs in as the built-in Administrator and runs auditUser. One line: the first drive (D-Z) with
    # \Tools\Autopilot-Capture.ps1 runs it; the script ends in sysprep /oobe /shutdown, "exit" stops the loop anyway.
    capture = ('cmd.exe /c for %d in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do @if exist %d:\\Tools\\Autopilot-Capture.ps1 '
               '(powershell.exe -NoProfile -ExecutionPolicy Bypass -File %d:\\Tools\\Autopilot-Capture.ps1 &amp; exit)')
    if len(html.unescape(capture)) > 259:
        fail(f'auditUser command is {len(html.unescape(capture))} characters, over 259.')
    s = swap(s, '\t<settings pass="auditUser"></settings>\n',
             '\t<settings pass="auditUser">\n'
             '\t\t<component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">\n'
             '\t\t\t<RunSynchronous>\n\t\t\t\t<RunSynchronousCommand wcm:action="add">\n\t\t\t\t\t<Order>1</Order>\n'
             '\t\t\t\t\t<Description>Autopilot hash capture, then sysprep /oobe /shutdown</Description>\n'
             f'\t\t\t\t\t<Path>{capture}</Path>\n'
             '\t\t\t\t</RunSynchronousCommand>\n\t\t\t</RunSynchronous>\n\t\t</component>\n\t</settings>\n',
             'empty auditUser pass')

fill = {'TIME_ZONE': tz, 'TIME_ZONE_PE': tz.replace('(', '^(').replace(')', '^)')}  # _PE: inside pe.cmd's parenthesised echo block
if wifi:
    fill.update({
        'WIFI_SSID': xml_escape(ssid),                              # PowerShell in an XML text node
        'WIFI_SSID_PROFILE': xml_escape(xml_escape(ssid)),          # Wifi.xml, itself XML inside an XML text node
        'WIFI_SSID_HEX': ssid.encode('utf-8').hex().upper(),
        'WIFI_AUTH': site['wifi_auth'],
        'WIFI_KEY_PROFILE': xml_escape(xml_escape(site['wifi_key'])),
    })
if domain:
    fill.update({'ADMIN_USER': site['admin_user'], 'ADMIN_PASSWORD': xml_escape(site['admin_password'])})
for k, v in fill.items():
    if f'@@{k}@@' not in s:
        fail(f'{src} has no @@{k}@@ placeholder; is it autounattend.template.xml?')
    s = s.replace(f'@@{k}@@', v)
if '@@' in s:
    fail(f'placeholder left in the output: {", ".join(sorted(set(re.findall(r"@@[A-Z_]+@@", s))))}.')

# The asserts below check the template's shape; a failed one is reported as an ERROR: line too.
_hook = sys.excepthook
def _assert_hook(t, v, tb):
    if issubclass(t, (AssertionError, ValueError, IndexError)):
        sys.stderr.write(f'ERROR: internal check failed (line {tb.tb_lineno if tb else "?"}); nothing was written. {v}\n'); sys.exit(1)
    _hook(t, v, tb)
sys.excepthook = _assert_hook

pe_start = s.index('<settings pass="windowsPE">'); pe_end = s.index('</settings>', pe_start)
pe = s[pe_start:pe_end]
cmds = re.findall(r'<Path>(.*?)</Path>', pe)
assert len(cmds) == 20

def w(body):  # one RunSynchronous line that appends body's echo: lines to X:\pe.cmd
    return 'cmd.exe /c &gt;&gt;X:\\pe.cmd (' + body + ')'

LETTERS = 'C D E F G H I J K L M N O P Q R S T U V W Y Z'
check_tag = w('echo:set ^"DONE_TAG=^"&amp;echo:for ^%^%d in (' + LETTERS + '^) do if exist ^%^%d:\\Windows\\Setup\\USBDeploy.tag set ^"DONE_TAG=^%^%d:\\Windows\\Setup\\USBDeploy.tag^"')
check_date = w('echo:set ^"TAG_DATE=^"&amp;echo:if defined DONE_TAG set /p TAG_DATE=^&lt;^"^%DONE_TAG^%^"&amp;echo:if ^"^%TAG_DATE^%^"==^"^%DATE^%^" goto :already_deployed')
check_pending = w('echo:set ^"PENDING=^"&amp;echo:for ^%^%d in (' + LETTERS + '^) do if exist ^%^%d:\\it-repo\\FirstBoot.pending set ^"PENDING=^%^%d:\\it-repo\\FirstBoot.pending^"')
check_age = w('echo:if defined PENDING cscript.exe //nologo ^"^%IMAGE_FILE:~0,2^%\\Tools\\Pending-Age.vbs^" ^"^%PENDING^%^" ^&amp;^&amp; (set ^"DONE_TAG=^%PENDING^%^" ^&amp; goto :already_deployed^)')
tag = w('echo:^&gt;W:\\Windows\\Setup\\USBDeploy.tag echo:^%DATE^%&amp;echo:cscript.exe //nologo ^"^%IMAGE_FILE:~0,2^%\\Tools\\Log-Serial.vbs^"')
nethw = w('echo:cscript.exe //nologo ^"^%IMAGE_FILE:~0,2^%\\Tools\\Log-NetHardware.vbs^"')
pelogs = w('echo:cscript.exe //nologo ^"^%IMAGE_FILE:~0,2^%\\Tools\\Save-PeLogs.vbs^"')
stage = w('echo:call :print ^"Copying update suite to C:\\it-repo^"&amp;echo:robocopy.exe ^"^%IMAGE_FILE:~0,2^%\\Tools\\Updates^" W:\\it-repo /E /R:1 /W:1 /NP /NFL /NDL')
pending = w('echo:if exist W:\\it-repo\\Update-Workstation.ps1 ^&gt;W:\\it-repo\\FirstBoot.pending echo:^%DATE^%')
# Protected-PC guard (see the header). The verdict is compared inside the for loop, on the for variable, so text
# that cscript itself prints (a host error with quotes, parentheses or &) can never break pe.cmd's syntax; only the
# last line counts. :protected shows it with "set PROT", which prints the value without parsing it.
guard1 = w('echo:set ^"PROT=^"&amp;echo:set ^"IMG_OK=^"')
guard2 = w('echo:for /f ^"delims=^" ^%^%r in (\'cscript.exe //nologo ^%IMAGE_FILE:~0,2^%\\Tools\\Check-Protected.vbs\'^) do (set ^"PROT=^%^%r^" ^&amp; if ^"^%^%r^"==^"CLEAR^" (set ^"IMG_OK=1^"^) else set ^"IMG_OK=^"^)')
guard3 = w('echo:if not defined IMG_OK goto :protected')
prot1 = w('echo::protected&amp;echo:call :print ^"NOT IMAGING. This disk was not touched. Remove the USB stick.^"&amp;echo:set PROT&amp;echo:pause&amp;echo:wpeutil.exe shutdown')
prot2 = w('echo::protected_wait&amp;echo:pause&amp;echo:goto :protected_wait')
done1 = w('echo::already_deployed&amp;echo:call :print ^"Not re-imaging: found ^%DONE_TAG^% ^(imaged today, or first-boot updates unfinished for under 3 days^). Booting the internal disk.^"')
done2 = w('echo:bcdedit.exe /set {fwbootmgr} bootsequence {bootmgr} ^|^| call :fail ^"Could not set the internal disk as next boot device. Remove the USB and restart.^"&amp;echo:wpeutil.exe reboot&amp;echo:goto :eof')

# :fail saves the WinPE logs before its pause. Its line is split after "Fatal error" to make room.
FAIL_SPLIT = 'echo:echo:Fatal error: ^%~1&amp;echo:echo:&amp;'
fail_body = cmds[18][len('cmd.exe /c &gt;&gt;X:\\pe.cmd ('):-1]
assert cmds[18].startswith('cmd.exe /c &gt;&gt;X:\\pe.cmd (') and fail_body.count(FAIL_SPLIT) == 1 and fail_body.count('echo:pause') == 1
fail1 = w(fail_body[:fail_body.index(FAIL_SPLIT) + len(FAIL_SPLIT) - len('&amp;')])
fail2 = w('echo:if defined IMAGE_FILE cscript.exe //nologo ^"^%IMAGE_FILE:~0,2^%\\Tools\\Save-PeLogs.vbs^"&amp;' + fail_body[fail_body.index(FAIL_SPLIT) + len(FAIL_SPLIT):])
assert html.unescape(fail1 + fail2).count('Save-PeLogs') == 1

# Original orders: 1-6 locate files, 7-18 drivers/diskpart/apply/bcdboot/answer file/region, 19 reboot + :fail/:print, 20 run.
# Autopilot mode skips stage and pending: no C:\it-repo update suite and no first-boot rerun marker there.
staging = [stage, pending] if domain else []
new = cmds[:6] + [guard1, guard2, guard3] + [check_tag, check_date, check_pending, check_age] + cmds[6:18] + [tag, nethw, pelogs] + staging + [fail1, fail2] + [done1, done2] + [prot1, prot2] + [cmds[19]]
assert len(new) == (37 if domain else 35), len(new)
assert new.index(guard3) < min(i for i, c in enumerate(new) if 'diskpart' in c)
for c in new:
    n = len(html.unescape(c))
    assert n <= 259, (n, c)
item = '\t\t\t\t<RunSynchronousCommand wcm:action="add">\n\t\t\t\t\t<Order>{}</Order>\n\t\t\t\t\t<Path>{}</Path>\n\t\t\t\t</RunSynchronousCommand>\n'
block = ''.join(item.format(i + 1, c) for i, c in enumerate(new))
a = pe.index('<RunSynchronous>') + len('<RunSynchronous>\n'); b = pe.index('\t\t\t</RunSynchronous>')
s = s[:pe_start] + pe[:a] + block + pe[b:] + s[pe_end:]


if domain:
    # FirstLogon.ps1: drop the HP-only HPIA block, run the update suite after the unattend/Wi-Fi cleanup.
    hpia = s[s.index('\t{\n\t\t# HP only: HP Image Assistant'):s.index('\t{\n\t\tRemove-Item -LiteralPath @(')]
    assert hpia.count('\t};\n') == 1
    s = s.replace(hpia, '')
    # Keep Wifi.xml through the updates; the updates block below deletes it in its finally. Without Wi-Fi there is
    # no Wifi.xml, so the line goes either way.
    wifi_rm = "\t\t  'C:\\Windows\\Setup\\Scripts\\Wifi.xml';\n"
    assert s.count(wifi_rm) == 1
    s = s.replace(wifi_rm, '')
    if wifi:
        updates = """	{
		# HP, Lenovo or Dell: vendor (incl. BIOS, first boot only) and Windows updates in a progress window, plus the monthly task.
		# pe.cmd staged C:\\it-repo and FirstBoot.pending; until a run succeeds, a task reruns this at every admin sign-in.
		# Wifi.xml stays until the run exits: it adds the @@WIFI_SSID@@ profile if specialize found no Wi-Fi adapter (USB dongle).
		# Update-Workstation.ps1 deletes Wifi.xml itself right after its Wi-Fi profile step; the finally is a backstop.
		# -CallerRestarts: its "Restart now" button only closes the window; the restart below follows the domain join task.
		try {
			if( -not ( Test-Path -LiteralPath 'C:\\it-repo\\Update-Workstation.ps1' ) ) { 'C:\\it-repo\\Update-Workstation.ps1 not found. Updates skipped.' | Write-Warning; return; }
			$p = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File C:\\it-repo\\Update-Workstation.ps1 -FirstBoot -CallerRestarts -AutoCloseSeconds 300' -Wait -PassThru;
			"Update-Workstation exit code: $( $p.ExitCode )";
		} finally {
			Remove-Item -LiteralPath 'C:\\Windows\\Setup\\Scripts\\Wifi.xml' -Force -ErrorAction 'SilentlyContinue' -Verbose;
		}
	};
""".replace('@@WIFI_SSID@@', fill['WIFI_SSID'])
    else:
        updates = """	{
		# HP, Lenovo or Dell: vendor (incl. BIOS, first boot only) and Windows updates in a progress window, plus the monthly task.
		# pe.cmd staged C:\\it-repo and FirstBoot.pending; until a run succeeds, a task reruns this at every admin sign-in.
		# -CallerRestarts: its "Restart now" button only closes the window; the restart below follows the domain join task.
		if( -not ( Test-Path -LiteralPath 'C:\\it-repo\\Update-Workstation.ps1' ) ) { 'C:\\it-repo\\Update-Workstation.ps1 not found. Updates skipped.' | Write-Warning; return; }
		$p = Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File C:\\it-repo\\Update-Workstation.ps1 -FirstBoot -CallerRestarts -AutoCloseSeconds 300' -Wait -PassThru;
		"Update-Workstation exit code: $( $p.ExitCode )";
	};
"""
    # Autologon twice: first logon (FirstLogon.ps1), then once more after its restart to open System Properties for the
    # domain join. Windows turns autologon off and deletes the stored password itself when the count runs out, so the
    # original "AutoLogonCount = 0" step is dropped.
    assert s.count('<LogonCount>1</LogonCount>') == 1
    s = s.replace('<LogonCount>1</LogonCount>', '<LogonCount>2</LogonCount>')
    zero = "\t{\n\t\tSet-ItemProperty -LiteralPath 'Registry::HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon' -Name 'AutoLogonCount' -Type 'DWord' -Force -Value 0;\n\t};\n"
    assert s.count(zero) == 1
    s = s.replace(zero, '')
    domain_task = """	{
		# At the next (automatic, last) sign-in: turn autologon off and open System Properties > Computer Name for the
		# domain join. One-time task; it removes itself.
		$cmd = "Set-ItemProperty -LiteralPath 'Registry::HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon' -Name 'AutoAdminLogon' -Value '0'; Set-ItemProperty -LiteralPath 'Registry::HKLM\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Winlogon' -Name 'AutoLogonCount' -Type 'DWord' -Value 0; Unregister-ScheduledTask -TaskName 'it-repo Domain Join Prompt' -Confirm:`$false; Start-Process -FilePath 'SystemPropertiesComputerName.exe'";
		Register-ScheduledTask -TaskName 'it-repo Domain Join Prompt' -Action ( New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -Command `"$cmd`"" ) -Trigger ( New-ScheduledTaskTrigger -AtLogOn ) -Principal ( New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel 'Highest' ) -Force | Out-Null;
	};
"""
    restart = '\t{\n\t\tRestart-Computer -Force;'
    assert s.count(restart) == 1
    s = s.replace(restart, updates + domain_task + restart)

# OOBE skips the network page: the local account needs no network, and the site Wi-Fi profile (connectionMode auto,
# added in specialize) joins on its own. Without this, OOBE waits at the network page whenever specialize's single
# connect attempt failed (card slow to scan, or no driver). Domain mode with Wi-Fi only.
if domain and wifi:
    online = '<HideOnlineAccountScreens>false</HideOnlineAccountScreens>'
    assert s.count(online) == 1
    s = s.replace(online, online + '\n\t\t\t\t<HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>')

# Final checks on the whole output, per mode; nothing is written unless all pass.
try:
    ET.fromstring(s.encode('utf-8'))
except ET.ParseError as e:
    fail(f'output is not well-formed XML ({e}); nothing was written.')
problems = []
if not wifi:
    for bad in ('keymaterial', 'wifi.xml', 'wlan add profile', 'wlan connect', 'hidewirelesssetupinoobe'):
        if bad in s.lower():
            problems.append(f'Wi-Fi is off but "{bad}" is still in the output')
if autopilot:
    for bad in ('<UserAccounts>', '<LocalAccounts>', '<AutoLogon>', '<OOBE>', '<FirstLogonCommands>', 'HideWirelessSetupInOOBE',
                'Rename-Computer', 'FirstLogon.ps1', 'it-repo\\Update-Workstation', 'FirstBoot.pending echo'):
        if bad in s:
            problems.append(f'autopilot output still has {bad}')
    if s.count('<Reseal>\n\t\t\t\t<Mode>Audit</Mode>') != 1 or s.count('Autopilot-Capture.ps1') != 2:
        problems.append('autopilot output lacks the Reseal Audit setting or the auditUser capture line')
else:
    for need in ('<LocalAccounts>', '<AutoLogon>', '<OOBE>', '<FirstLogonCommands>', 'Rename-Computer', 'it-repo Domain Join Prompt'):
        if need not in s:
            problems.append(f'domain output lacks {need}')
    if '<Reseal>' in s or 'Autopilot-Capture' in s:
        problems.append('domain output has autopilot settings')
for need in ('29F6C1DB-86DA-48C5-9FDB-F2B67B1F44DA', '9D7815A6-7EE4-497E-8888-515A05F02364', 'net.exe accounts /maxpwage:UNLIMITED', '<TimeZone>'):
    if need not in s:
        problems.append(f'shared specialize step missing: {need}')
if problems:
    fail('; '.join(problems) + '. Nothing was written.')

tmp = dst + '.tmp'
with open(tmp, 'w', encoding='utf-8', newline='') as f:
    f.write(s)
os.replace(tmp, dst)
print(f'{mode} mode, Wi-Fi {"on" if wifi else "off"}: {os.path.basename(dst)};', len(new), 'pe.cmd commands; longest',
      max(len(html.unescape(c)) for c in new), 'chars')

# Portable deploy toolkit package (no site data; see package-toolkit.sh). Never fails the build.
packager = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__)))), 'package-toolkit.sh')
if package and os.path.isfile(packager):
    sys.stdout.flush()
    if subprocess.run(['bash', packager]).returncode != 0:
        print(f'REJECT-PACKAGE: {os.path.basename(dst)} was built, but no deploy-toolkit package was written (see above).', file=sys.stderr)
