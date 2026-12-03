# D.U.B.A.R. - Diagnostic Utility Before Admin Resolution

[![CI](https://github.com/jondub94/dubar/actions/workflows/ci.yml/badge.svg)](https://github.com/jondub94/dubar/actions/workflows/ci.yml)

**A read-only troubleshooting kit you carry on a USB stick.** Plug it into a Windows, Mac or Linux computer, pick what's wrong ("no sound", "brightness keys don't work", "the camera doesn't show up in Teams"), and it runs targeted checks and writes a plain-language report: the most likely cause, what to do about it, and everything it looked at. Run it before you escalate to an admin.

**Related:** D.A.G.A.G. – a Raspberry Pi box that hands D.U.B.A.R. to a directly cabled computer: https://github.com/jondub94/dagag

**User manual (Swedish):** [MANUAL.html](MANUAL.html) (printable, works offline) or [MANUAL.md](MANUAL.md).

![The report: most likely cause first, then every check](docs/screenshots/report-light.png)

## Why

Most helpdesk tickets start the same way: the user says something is broken, and someone spends 20 minutes collecting the same facts (uptime, pending restarts, drivers, audio device, network, sign-in state) before the actual troubleshooting starts. D.U.B.A.R. does that collection in about a minute, without installing anything and without changing anything on the machine, and leaves a ZIP you can attach to the ticket.

## Features

- **Symptom-driven.** You pick one or more symptoms (type `1 4` for sound and network) and only the relevant checks run. Findings are tagged and weighted, so the "Most likely cause" section ranks what actually explains the problem instead of listing every warning on the machine.
- **Troubleshooting ladders.** Network and sign-in problems are checked the way a technician does it, one step at a time from the bottom up (adapter, link, address, router, DNS, internet, the organization's services). The report shows the whole ladder and **where it breaks**, with an arrow to the known cause (for example *another device uses the same IP address* or *the computer has a fixed IP address on Wi-Fi*). Steps after the break are marked "Not tested" instead of adding noise. When no known pattern matches, the report says "Unknown cause in step net.3" rather than guessing.
- **Vendor-neutral.** Before the ladders run, the tool works out how the computer is set up: identity (Entra joined or registered, Active Directory, local, Google), management (Intune, Jamf, Kandji, Workspace ONE, Mosyle, other or none) and cloud services (Microsoft 365, Google Workspace). Only the checks that apply are run.
- **Adapted to the computer.** The tool works out whether it runs on a laptop or a desktop computer, and whether the computer has a work account. Checks that are about another kind of computer (Fn keys or a built-in camera on a desktop, OneDrive for work on a shared computer with a local account) are still shown, as Info with a short note such as *(Applies to laptops - this is a desktop computer.)*, so they never show up as a likely cause by mistake.
- **Honest about blind spots.** Anything the tool could not check (cloud-only state such as Intune compliance, checks that need admin, a missing command, a timeout, no network, results that belong to another signed-in account) is listed under **Not checked** with the reason, so an empty problem list never means "everything was looked at" unless it says so.
- **"May be related", never "caused".** Driver installs, updates and other events up to 48 hours before a failing step are listed next to the cause. The tool never claims they caused it.
- **Plain-language results.** Every finding has a status (OK / Info / Warning / Error / Needs admin), a one-line explanation and a concrete "What to do". Technical details are folded away underneath.
- **"When did it start?" timeline.** Updates, driver installs, program installs, crashes, blue screens and restarts from the last 30 days, with the days around the reported start date highlighted. Type a date, `today` or `yesterday`.
- **Changed since last run.** Keeps a small snapshot per computer, so the second run shows what changed (new drivers, BIOS, programs, check results).
- **Ready to hand off.** Each run produces `report.html`, a short `summary.txt` to paste into a ticket or chat, `results.json` for scripts and ticket systems, raw logs, and a ZIP of all of it.
- **Anonymized reports when you need them.** Tick the box at the start (or use `-Anonymize` / `--anonymize`) and the computer name, user names, serial number, e-mail addresses, Wi-Fi names, IDs, IP and MAC addresses are replaced with codes before anything is written to the stick. The same value always gets the same code (`pc-3f5aa9`, `lan-ae4fc3.20`), so two reports from one computer can still be compared, and two addresses in the same local network still share their network code. See [Privacy](#privacy).
- **Knows when Windows or macOS is out of support.** Windows 10 and older Windows 11 versions, and macOS versions Apple no longer patches, get a warning. On Windows 10 the report says whether the computer can be upgraded to Windows 11 (TPM 2.0, UEFI, Secure Boot, processor, memory, disk, and Windows' own compatibility check), whether only a BIOS setting is missing, and whether a paid ESU licence still covers it.
- **Spots hardware running below its speed.** Memory slower than it is rated for (XMP/EXPO off) or on a single channel, a 144 Hz screen at 60 Hz, hardware errors (WHEA, machine check, EDAC), an old BIOS and a missing AMD chipset driver. On Windows 10 it also says when an MBR disk with Legacy boot is what blocks Windows 11, and how to convert it (D.U.B.A.R. never does it).
- **Knows when it is getting old itself.** A copy more than a year old says so in the report, and support dates that have not been updated for 18 months are marked as possibly out of date, instead of being trusted.
- **Read-only by design.** No settings, services, drivers or files are changed. There is no "fix" mode.
- **English and Swedish** from the same script. The language follows the computer's display language, or you pick it with `-Lang` / `--lang` (the `Starta-*` launchers use Swedish).
- **Quick.** Slow reads run in the background while the other checks run, and the report ends with the run time and the slowest checks (`timings` in `results.json`), so a slow computer or a slow check is easy to spot.
- **No dependencies.** Windows PowerShell 5.1 on Windows 10/11; bash 3.2+ on macOS and Linux. Nothing to install.
- **Works without admin.** Checks that need elevation are shown as "Needs admin" instead of failing.

| Terminal | Dark mode |
|---|---|
| ![Symptom menu and progress](docs/screenshots/terminal.png) | ![Report in dark mode](docs/screenshots/report-dark.png) |

## Quick start

**Put it on a USB stick**

1. On https://github.com/jondub94/dubar click **Code > Download ZIP**.
2. Unzip it (on Windows: right-click the ZIP > Properties > Unblock first).
3. Copy the whole folder to the USB stick.
4. Plug the stick into the computer with the problem and start the launcher below.

A step-by-step guide for non-technical users, in Swedish: [MANUAL.html](MANUAL.html) / [MANUAL.md](MANUAL.md).

Copy the repository to a USB stick (or anywhere), then:

| OS | Run | More checks |
|---|---|---|
| Windows | Double-click `Start-Windows.bat` | `Start-Windows-as-admin.bat` |
| macOS | Double-click `Start-Mac.command` (first time: right-click > Open) | `sudo bash mac-linux/dubar.sh` |
| Linux | `bash start-linux.sh` | `sudo bash start-linux.sh` |

The report opens in the browser when it's done.

**Swedish:** use `Starta-Windows.bat`, `Starta-Windows-som-admin.bat`, `Starta-Mac.command` or `bash starta-linux.sh`. Prompts, report and file names are then in Swedish (`rapport.html`, `sammanfattning.txt`, `loggar/`).

> **Windows tip:** run it as the affected user first. If an admin elevates through UAC with a different account, per-user checks (OneDrive, Teams, audio, camera privacy, Entra registration) read the admin's profile instead of the user's. The report warns about this at the top when it happens.

### Non-interactive use

Both scripts take one or more symptoms (comma-separated) and an optional start date, which is handy for remote sessions or scripting:

```powershell
.\windows\Dubar.ps1 -Symptom audio,network -StartDate 2026-11-03 -NoOpen
.\windows\Dubar.ps1 -Symptom camera -StartDate yesterday -Lang sv
.\windows\Dubar.ps1 -Help
```

```bash
bash mac-linux/dubar.sh --no-open audio,network 2026-11-03
bash mac-linux/dubar.sh --lang sv camera yesterday
bash mac-linux/dubar.sh --help
```

Add `-Anonymize` (Windows) or `--anonymize` (macOS/Linux) for an anonymized report.

**Direct cable to a D.A.G.A.G. box.** Add `-DirectCable` (Windows) or `--direct-cable` (macOS/Linux; or `DUBAR_DIRECT_CABLE=1`) when the computer is cabled straight to a D.A.G.A.G. box (Diagnostic And General Administration Grid). A 169.254 address and no DHCP, gateway, DNS or internet are expected there, so when the network ladder breaks at net.3 to net.7 on an adapter with a 169.254 address or no gateway, those findings are Info with the note "(Direct cable to D.A.G.A.G.: no DHCP or internet is expected.)". They are left out of "most likely cause" and do not turn the result into an error, but the ladder still shows the step where it stops. A missing adapter or cable (net.1, net.2) counts as usual, and so does a break on an adapter that has a normal address and a gateway.

Symptoms: `audio`, `display`, `keys`, `network`, `printer`, `office`, `slow`, `signin`, `bluetooth`, `camera`, `all`.

**Exit codes:** `0` no problems, `1` warnings, `2` errors found, `3` bad arguments. So a script can do `dubar.sh --no-open all || echo "something to look at"`.

## Output

```
reports/
├── PC-NAME_2026-11-05_1412/
│   ├── report.html      the report
│   ├── summary.txt      short text for a ticket or chat
│   ├── results.json     findings, facts, most likely cause, detected setup, ladders and not checked, for scripts (schema: docs/results.schema.json)
│   └── logs/            raw data: timeline.csv, results.csv, drivers.csv, ipconfig.txt, ...
├── PC-NAME_2026-11-05_1412.zip   everything above, ready to attach
└── _history/            snapshots used for "changed since last run"
```

Two runs in the same minute get `_1412-2`, `_1412-3`, ... instead of overwriting each other.

If the USB stick is read-only (for example because of Defender device control), the report is saved to the desktop (Windows) or home folder (macOS/Linux) instead, in `Dubar-reports`.

## What it checks

| Area | Windows | macOS / Linux |
|---|---|---|
| System | Windows version still supported (and on Windows 10: can it run Windows 11), pending restart, uptime, disk space, disk health (SMART), clock vs. internet time, key services (audio, WMI, Windows Update, DNS, print spooler, BITS) | macOS version still supported, uptime, pending restart (Linux), disk space, SMART, clock, failed systemd units |
| Drivers | Devices with errors in Device Manager, Microsoft Basic Display Adapter, pending driver updates | Devices with no kernel driver (graphics, audio, network) |
| Manufacturer | ASUS, Dell, HP and Lenovo hotkey/control software that the Fn keys depend on | — |
| Sound | Sound card, default playback/recording device, mute, volume, disabled outputs, microphone privacy switches | Default output, mute and volume (CoreAudio, PipeWire, PulseAudio), mic level on Mac |
| Display | Brightness control support, level, adaptive brightness, external monitors and connection type, docks / Thunderbolt / DisplayLink with driver problems | Fn-key mode on Mac, backlight on Linux, auto-brightness |
| Bluetooth | Airplane mode, adapter present / disabled, Bluetooth service, paired devices | On/off, rfkill blocks, paired devices |
| Camera | Camera present / disabled, camera privacy (policy, device, user, desktop apps), which app is using the camera right now | Camera present, which process is using it (Linux), privacy hint (Mac) |
| Network | Ladder net.1-7: adapter, link, address (APIPA, wrong subnet, fixed IP on Wi-Fi, address conflict from Tcpip event 4199 and duplicate address detection), router, DNS, internet (captive portal, proxy) and the detected cloud services; Wi-Fi signal | Same ladder, via `route`/`ip`, `curl`, `nmcli`, `arp` |
| Printers | Installed, offline, stuck jobs, network printer reachable | CUPS printers, paused printers, queued jobs, Mac printer drivers built only for Intel (they need Rosetta, which macOS 27 removes) |
| Microsoft 365 | Office version and update channel, Teams cache, Outlook OST size, OneDrive signed in and running | App versions, Teams cache, OneDrive running |
| Sign-in | Ladder id.1-5: account type, device identity (`dsregcmd`), management enrollment and last sync, MDM certificate, sign-in token (PRT) and clock; Windows Hello / PIN, MDM event log errors, MDM diagnostics (admin) | Same ladder: MDM profile, Platform SSO, Intune for Linux, clock |
| Security | Defender, Defender for Endpoint, firewall, BitLocker, Secure Boot and TPM (admin), the 2023 Secure Boot certificates that replace the ones that expired in 2026 | FileVault, firewall, Gatekeeper, LUKS, Defender (`mdatp`) |
| Battery | Battery health (`powercfg /batteryreport`), power plan, what last woke the computer, sleep study (admin) | Capacity, condition, cycle count |
| Performance | Top CPU and memory users, startup programs | Top CPU and memory users, memory pressure, launch agents |

Microsoft 365, Entra and Intune checks only run when detection finds them. Compliance and other state that only exists in the cloud is never guessed: it is listed under **Not checked**.

## Privacy

The tool collects no passwords, personal files or browser history. Reports **do** contain the computer name, user name, serial number, IP addresses, names of paired Bluetooth devices and (on Windows) the Entra tenant name. The network ladder contacts the same connectivity-check addresses Windows, macOS and Android use themselves (msftconnecttest.com, captive.apple.com, connectivitycheck.gstatic.com), plus the cloud services detection found. Treat the USB stick and ZIP files accordingly and delete old reports when a ticket is closed. `reports/` is in `.gitignore` so they never end up in the repository.

**Anonymized reports.** With the box ticked (or `-Anonymize` / `--anonymize`), the report is first built in a private temporary folder on the computer. Only a copy where these are replaced with codes is written to the stick: computer and host names, user names (and the Mac's computer name, which often holds the owner's name), the serial number, domain and organisation names, Wi-Fi names, e-mail addresses, IDs (GUIDs such as the tenant ID), server names in `\\server\` paths, the customer part of MDM server names, MAC addresses, IPv6 addresses and IPv4 addresses. For a local address the last number is kept (`lan-ae4fc3.20`), so "same network" can still be seen. Loopback, self-assigned (169.254.x.x) and public DNS addresses are kept, because they say something about the problem and nothing about the place. Files that cannot be cleaned reliably (the Windows battery and sleep reports, MDM diagnostics) are left out. The codes come from a random key stored in `reports/_history/.anon-key`: without that key a code cannot be turned back into the name, so keep the key on the stick and do not share it. Free text that the tool cannot recognise as a name (for example a printer called after a person) is not replaced: read the report before you share it outside IT.

## Deploying in a managed environment

Things to check with whoever runs your endpoint management before using it on company machines:

- **USB policy.** Defender device control (or similar) may block USB storage or make it read-only. The tool falls back to the desktop in that case.
- **Execution policy.** `Start-Windows.bat` launches PowerShell with `-ExecutionPolicy Bypass`. If your environment enforces `AllSigned`, sign the script with your code-signing certificate and re-sign after every change:
  ```powershell
  $cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Select-Object -First 1
  Set-AuthenticodeSignature .\windows\Dubar.ps1 $cert -TimestampServer http://timestamp.digicert.com
  ```
- **Keep the stick from spreading malware.** The tool writes its reports to the stick on every computer, and a computer with malware on it could change the scripts on the stick at the same time. The next time you run it *as admin* on another computer, that code would run with admin rights. So:
  - Don't run the admin launcher (or `sudo`) from a stick that has just been in a computer you suspect is infected. Copy a known-good version first.
  - Prefer a stick with a write-protect switch, or two partitions: the tool on a read-only one, the reports on the other.
  - Sign `Dubar.ps1` (below) and start it with `-ExecutionPolicy AllSigned` instead of `Bypass` when you run it as admin, so a changed script refuses to start.
- **Run as admin or root.** The report is not opened in a browser running as admin or root: on Windows it opens through Explorer (not elevated), on macOS and Linux the path is printed. Under `sudo` the report files are given to the person who ran `sudo`, and are readable by that account only. If `reports/` on the stick is a link or junction, it is not used and the report goes to the desktop.
- **SmartScreen / Mark of the Web.** If you downloaded the ZIP from GitHub, Windows may block the scripts. Right-click the ZIP > Properties > Unblock before extracting.

## How it works

Each check calls `add` / `Add-Finding` with a status, an area, a title, the explanation, a fix, optional details, a list of symptom tags and a weight (1-10). After all checks have run, the report:

1. runs detection, then the ladders: each step gets ok / fail / warn / n/a / not_checked / not_tested, the first failing step is `failed_at`, and the known patterns for that step decide the cause (the first match wins). The ladder's cause is always listed first,
1. picks the top Error/Warning findings (three, or five when several symptoms were chosen) whose tags match a chosen symptom, ordered by status and then weight ("Most likely cause"),
2. groups all findings by area ("All checks"),
3. prints the 30-day timeline and highlights events near the reported start date,
4. diffs a small snapshot (OS/BIOS version, graphics driver, installed programs, check results) against the previous run on the same computer.

```
├── Start-Windows.bat              launcher (standard user)
├── Start-Windows-as-admin.bat     launcher (elevated)
├── Start-Mac.command              launcher for Finder
├── start-linux.sh                 launcher for Linux
├── Starta-*.bat / .command / .sh  the same launchers in Swedish (they pass -Lang sv / --lang sv)
├── windows/Dubar.ps1              all Windows checks + report
├── mac-linux/dubar.sh             all macOS and Linux checks + report
├── tests/                         scenario tests with mocked computers, and contract.txt: the step and pattern ids both scripts must share (run in CI)
└── docs/results.schema.json       JSON Schema for results.json
```

### Languages

There is one script per OS. Every user-facing string is written in both languages right where it is used:

```powershell
Add-Finding -Area (L 'Audio' 'Ljud') -Title (L 'Sound is muted' 'Ljudet är avstängt') ...
```

```bash
add Error "$(L Audio Ljud)" "$(L "Sound is muted" "Ljudet är avstängt")" ...
```

`L` returns the English or the Swedish text depending on the chosen language, so a check is written once and both languages stay in sync. Adding a third language means giving `L` a third argument.

`Dubar.ps1` contains å, ä and ö and **must stay saved as UTF-8 with BOM**, or Windows PowerShell 5.1 will garble the text (CI checks this). The bash script avoids anything newer than bash 3.2 so it runs on the stock macOS shell.

## Testing

Every push runs, in order (and the whole pipeline also runs on the 3rd of every month, so a new Windows, macOS or Ubuntu version on GitHub's runners that breaks something is caught even when nobody changed the code):

1. **Lint:** ShellCheck at every level, the contract test (both scripts have the same ladder steps and patterns, nothing in them writes to the computer, every web request uses `-UseBasicParsing`), PSScriptAnalyzer, a UTF-8 BOM check, and a check for PowerShell variables that differ only in letter case (`$f` and `$F` are the same variable, which once emptied `results.json`).
2. **Scenario tests** that need no real hardware:
   - `tests/windows-mock.ps1` runs the real Windows script on PowerShell 7 with mocked Windows data (CIM, registry, `dsregcmd`) for joined, registered, half-enrolled and wrong-account computers, and checks the findings in `results.json`.
   - `tests/unix-test.sh` runs the macOS/Linux script with commands added or hidden through `PATH` (no `ip`, no sound server, muted PulseAudio, Swedish).
3. **Real runs** in both languages, and anonymized, on `ubuntu-latest`, `macos-latest`, `windows-latest` (Windows PowerShell 5.1) and Ubuntu 26.04 (Rust coreutils and sudo-rs). Every `results.json` is validated against [the schema](docs/results.schema.json) and the reports are uploaded as build artifacts.

4. **Known bugs:** every mistake D.U.B.A.R. has made on a real computer is listed in [docs/known-bugs.md](docs/known-bugs.md), with a rule in `tests/check-reports.py`. CI checks its own reports with it, and `tests/regression-test.sh` checks that the rule catches a sample report of each bug. After a round of real runs, check the reports from the stick the same way: `python3 tests/check-reports.py /path/to/stick/reports`.

Locally:

```bash
shellcheck -S info mac-linux/dubar.sh tests/unix-test.sh tests/regression-test.sh
bash tests/contract-test.sh
bash tests/regression-test.sh
bash tests/unix-test.sh
pwsh -NoProfile -File tests/windows-mock.ps1
bash start-linux.sh --no-open all; echo "exit code $?"
```

## Limitations

- Fn-lock state can't be read from Windows, so the keys check explains the common causes instead.
- Some Windows command output (`netsh`, print job status) is localized. The parsing handles English and Swedish; other languages may skip the Wi-Fi signal check.
- The manufacturer-tools check covers ASUS, Dell, HP and Lenovo. Other vendors get a generic hint.
- macOS doesn't let a script read the camera/microphone permissions per app (TCC), so on Mac the report explains where to check instead.
- macOS 15 and later hide the Wi-Fi network name from command-line tools (location privacy). The report says "(name hidden by macOS)" instead of the name.
- The support dates for Windows and macOS are a list in the scripts, checked in November 2026. They need updating every autumn when the new versions come out; after 18 months without an update the report says they may be out of date.
- Runs on Windows 10 and 11, macOS and Linux (including Ubuntu 26.04 with its Rust coreutils and sudo-rs). Not on ChromeOS outside its Linux container, iPadOS, phones or Windows 7/8.

## På svenska

D.U.B.A.R. är ett felsökningsverktyg som körs från ett USB-minne på Windows, Mac och Linux. Du väljer vad som inte fungerar (en eller flera siffror, t.ex. `1 4`), och verktyget läser av datorn utan att ändra något och skriver en rapport med mest trolig orsak, vad du ska göra och en tidslinje över vad som har ändrats senaste 30 dagarna. Nätverk och inloggning kontrolleras som **felsökningsstegar**: rapporten visar steg för steg var det tar stopp och vilken känd orsak som passar. Kontroller som gäller en annan sorts dator (till exempel Fn-tangenter eller inbyggd kamera på en stationär dator) visas ändå, men som Info med en kort notering, *(Gäller bärbara datorer - det här är en stationär dator.)*. Det verktyget inte kunde kontrollera står under **Inte kontrollerat**, och händelser strax innan visas som **Kan hänga ihop**, aldrig som orsak.

| System | Kör | Fler kontroller |
|---|---|---|
| Windows | Dubbelklicka på `Starta-Windows.bat` | `Starta-Windows-som-admin.bat` |
| macOS | Dubbelklicka på `Starta-Mac.command` (första gången: högerklicka > Öppna) | `sudo bash mac-linux/dubar.sh --lang sv` |
| Linux | `bash starta-linux.sh` | `sudo bash starta-linux.sh` |

Rapporten sparas i `reports/` som `rapport.html`, `sammanfattning.txt`, `results.json` och en ZIP att bifoga i ärendet. Som startdatum kan du skriva ett datum, `idag` eller `igår`.

Vid start frågar verktyget **"[ ] Anonymisera rapporten?"**: skriv `j` för att kryssa i rutan. Då byts datornamn, användarnamn, serienummer, e-post, Wi-Fi-namn, ID:n, IP- och MAC-adresser ut mot koder innan något skrivs till stickan. Verktyget varnar också när Windows eller macOS inte längre får säkerhetsuppdateringar, och säger om en Windows 10-dator kan uppgraderas till Windows 11.

Sitter datorn direkt ihopkopplad med en D.A.G.A.G.-låda med kabel: lägg till `-DirectCable` (Windows) eller `--direct-cable` (macOS/Linux, eller `DUBAR_DIRECT_CABLE=1`). Då är 169.254-adress, ingen DHCP, gateway, DNS eller internet väntat, och nätverksstegen från net.3 och framåt visas som Info i stället för fel.

## License

[MIT](LICENSE)
