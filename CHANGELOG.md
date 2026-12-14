# Changelog

## Unreleased

### Changed
- **`MANUAL.html`** now uses the same green CRT look as the D.A.G.A.G. manual: six tabs (START, KÖR, RAPPORTEN, F.I.X.A.R., TELEFON, FELSÖKNING), keys 1–6 switch tab, a copy button on every command, and the animated mascot. It is one file with everything inside (about 1 MB), works offline and prints all tabs. The text is the same as `MANUAL.md`.

## 1.8.0 - 2026-12-07

A read-only check of a phone cabled to the computer: Android, GrapheneOS and iPhone. It reads, it never changes anything on the phone; the fixes are advice text the person follows on the phone.

### Added
- **D.U.B.A.R. Phone, macOS/Linux (`phone/dubar-phone.sh`).** Options: `--lang en|sv`, `--anonymize`, `--no-open`, `--out DIR`, `--adb PATH`, `--host-time-unknown`, `--json-only`, `--help`. Exit code 0 = OK, 1 = warnings, 2 = errors, 3 = bad arguments, 4 = no phone found (a `results.json` with `PHONE_NONE` and the steps to connect a phone is still written). Start files: `Starta-Telefon-Mac.command`, `Start-Phone-Mac.command`, `starta-telefon-linux.sh`, `start-phone-linux.sh`. The report folder is `reports/phone-<model>_<date>_<time>/` with `results.json`, `report.html`/`rapport.html` and `summary.txt`/`sammanfattning.txt`. Works with a phone in the USB port of a D.A.G.A.G. box too.
- **Android and GrapheneOS** (needs `adb`): model, maker, Android version and build (`PHONE_OS_INFO`; GrapheneOS is recognised from the build texts and noted as the fact `os_flavor`), security patch age (`PHONE_PATCH_OLD`, warning after 90 days, error after 180), battery health and temperature (`PHONE_BATTERY_HEALTH`, `PHONE_BATTERY_HOT`, warning above 45 °C, error above 50), free storage (`PHONE_STORAGE_LOW`, warning below 10 %, error below 5 %), airplane mode, Wi-Fi, mobile data, automatic time (`PHONE_AIRPLANE_ON`, `PHONE_WIFI_OFF`, `PHONE_MOBILE_DATA_OFF`, `PHONE_AUTO_TIME_OFF`), the phone clock against the computer's (`PHONE_CLOCK_OFF`, more than 5 minutes; not compared with `--host-time-unknown`), app crashes (`PHONE_CRASHES`, more than 5; the three most frequent packages, only the count when anonymized), uptime over 14 days (`PHONE_UPTIME_LONG`) and USB debugging being on (`PHONE_USB_DEBUG_ON`, a warning on GrapheneOS).
- **iPhone** (needs libimobiledevice): model name from the product type, iOS version older than the newest major version minus one (`PHONE_IOS_OLD`), battery capacity against design capacity and charge cycles (`PHONE_BATTERY_HEALTH`), free storage (`PHONE_STORAGE_LOW`), and `PHONE_NOT_PAIRED` with the steps (unlock, tap Trust). The tool never pairs by itself: pairing writes a trust record on the phone and on the computer.
- **No phone, or several:** `PHONE_NONE` (Android steps: tap Build number 7 times, turn on USB debugging, accept the RSA question; GrapheneOS: unlock first; iPhone: unlock and tap Trust; a work phone may block the developer options, ask IT) and `PHONE_MORE_DEVICES` (the first phone is checked, the others are not touched).
- **Read-only, enforced by tests.** Only `adb devices -l`, `adb -s <serial> get-state` and `adb shell` with `getprop`, `dumpsys battery`, `dumpsys wifi`, `df /data`, `settings get`, `logcat -b crash -d`, `date +%s` and `uptime`; on iPhone only `idevice_id -l`, `ideviceinfo` (`-k`/`-q`), `idevicediagnostics ioregentry AppleSmartBattery` and `idevicepair validate`. `tests/phone-test.sh` puts fake tools on `PATH` that log every call and fails on anything else.
- **Privacy.** The serial number, IMEI, phone number, Wi-Fi name and addresses, MAC addresses, accounts, the name of the phone and the list of apps are never written or shown. With `--anonymize` the name is `phone-<6 hex>`, made from the serial number and a random key for that run only.
- **`results.json`:** the optional top-level field `"platform"` (`android` or `ios`), `detected.device` may be `"phone"`, `not_checked.reason` may be `"other"`. `computer` is `phone-<model>`, `symptoms` is `["phone"]`, every finding has a `PHONE_*` id. Nothing changes for computer reports.
- `tests/contract.txt` lists the phone ids (`finding PHONE_* phone`, `phone-sh` for the iPhone-only ones, `phone-ps` for the Windows-only one) and `tests/contract-test.sh` checks them in `phone/dubar-phone.sh` and, when it exists, `windows/Dubar-Phone.ps1`, and scans the bash script for commands that could change a phone.

## 1.7.0 - 2026-12-03

Stable finding ids, so that the companion tool F.I.X.A.R. can match a finding to a fix without reading the text. D.U.B.A.R. itself is still read-only.

### Added
- **Finding ids (Windows).** `Add-Finding -Id` and an optional `"id"` on findings in `results.json` (schema: `^[A-Z][A-Z0-9_]*$`, only written when set). Ids: `SVC_STOPPED_<NAME>` (SPOOLER, DNSCACHE, AUDIOSRV, AUDIOENDPOINTBUILDER, WINMGMT) and `SVC_DISABLED_<NAME>` (those and WUAUSERV, BITS) for important services, `CLOCK_OFF` (warning or error), `TEAMS_CACHE_LARGE_NEW` and `TEAMS_CACHE_LARGE_CLASSIC`, `GPO_STALE`. The network and identity ladder causes keep their existing pattern ids. macOS/Linux are unchanged.
- **Group Policy refresh (Windows).** Only on a computer joined to an on-prem domain: a warning (`GPO_STALE`) when computer policy was last applied more than 7 days ago, read from the registry. Not domain-joined: no finding. If the time cannot be read it is Info.
- `tests/contract.txt` lists the finding ids (`finding <ID> windows`) and `tests/contract-test.sh` checks them against the script.

## 1.6.1 - 2026-12-01

Found on a real Intel MacBook Pro (T2) cabled straight to another box, and on the first runs of the D.A.G.A.G. cable workflow.

### Added
- **Direct cable mode.** `-DirectCable` (Windows), `--direct-cable` or `DUBAR_DIRECT_CABLE=1` (macOS/Linux) for a computer cabled straight to a D.A.G.A.G. box. When the network ladder breaks at net.3 to net.7 on an adapter with a 169.254 address or no gateway, its findings are Info with a note ("Direct cable to D.A.G.A.G.: no DHCP or internet is expected."), are not among the most likely causes and do not make the result an error. The ladder steps keep their statuses so you still see where it stops. No adapter or no cable (net.1, net.2) still counts. The "could not compare with internet time" item was already Info.
- Known bug KB-12 (see `docs/known-bugs.md`), with a rule in `tests/check-reports.py` and a sample report.

### Fixed
- **macOS: the T2/iBridge link was judged as the network adapter.** With no default route (only 169.254 addresses) the first active `en*` was chosen: `en4`, Apple's internal T2 link (`ether ac:de:48:00:11:22`), which never has IPv4. net.3 then said "the adapter has no IPv4 address" while the real adapter had 169.254.127.15. That link is now skipped everywhere adapters are chosen or listed (net.1 names it as skipped), and an active adapter with an IPv4 address is preferred over one without.
- **macOS: Firewall and FileVault** showed the raw English command output as the text, also in a Swedish report. They now have proper English and Swedish texts (on and off), with the command output in the details. An unreadable status is Info.
- **Muted sound** was an Error on every run and could top "most likely cause" on unrelated problems. It is now a Warning, and an Error only when the sound (or Teams / Outlook / OneDrive, which covers sound) symptom was chosen. All three platforms.

## 1.6 - 2026-11-30

Hardware that makes a computer slower than it should be, the kind of things found on a typical self-built desktop: memory at 2133 MHz on one channel, a 144 Hz screen at 60 Hz, an old BIOS and an MBR disk blocking Windows 11.

### Added
- **Memory speed and channels.** Windows: the speed the memory runs at against its rating (from `Speed` and the speed in the part number, e.g. `CMK32GX4M2B3200C16`). A warning when it runs at least 10 % slower, which usually means XMP/EXPO is off. On a desktop with two modules, a warning when both sit on the same channel (`DIMM_A1` + `DIMM_A2`), OK on different channels, and Info when the slot names do not say. Linux: the same from `dmidecode -t memory` (needs root, otherwise "Needs admin"). macOS: Intel Macs warn about modules of different speeds; Apple silicon is Info.
- **Screen refresh rate.** Windows: a warning when the screen runs at 60 Hz and the graphics card reports 100 Hz or more, with the setting and the cable (DisplayPort to the graphics card). Linux: the same from `xrandr`, for the current resolution only (Info on Wayland or without a graphical session). macOS: the current rate as Info (macOS does not show the highest one).
- **MBR or GPT.** Windows: the partition style of the system disk is in the Windows 11 details. A Windows 10 computer that boots Legacy/CSM from an MBR disk, and otherwise could run Windows 11, gets the way forward: backup, `mbr2gpt /validate /allowFullOS`, `mbr2gpt /convert /allowFullOS`, then CSM off in the BIOS straight away. D.U.B.A.R. never runs it. Linux: boot mode (UEFI or legacy) and partition table as Info.
- **Hardware errors.** Windows: WHEA events from the last 7 days, a warning for errors and Info for corrected ones, with XMP/overclocking as a common cause. WHEA errors are also in the "When did it start?" timeline. Linux: machine-check, memory (EDAC) and PCIe errors in the kernel log since the last boot, and the EDAC counters.
- **BIOS age.** Windows and Linux: an Info tip when the BIOS is more than 3 years old, with a note that a BIOS update resets XMP/EXPO. D.U.B.A.R. does not check online for newer versions.
- **AMD chipset driver.** Windows: on an AMD Ryzen without AMD chipset software or drivers, an Info tip to install AMD Chipset Software.

### Fixed
- Windows 11 check: 11th-generation Intel processors with a 4-digit model number (e.g. `i5-1145G7`) were read as 1st generation and called "probably not" supported.

## 1.5 - 2026-11-17

Up to date with Windows 11 26H2, macOS 27 Golden Gate and Ubuntu 26.04, plus anonymized reports.

### Added
- **Anonymized reports.** A box to tick at the start, "[ ] Anonymize the report?" (or `-Anonymize` / `--anonymize`). The report is built in a private temporary folder; only a copy where the computer name, user names, serial number, domain and organisation names, Wi-Fi names, e-mail addresses, IDs, server names, MAC, IPv6 and IPv4 addresses are replaced with codes is written to the stick. The same value always gets the same code (a random key in `reports/_history/.anon-key`), so runs can still be compared, and local addresses keep their last number and a shared network code. `results.json` has `anonymized: true`. Files that cannot be cleaned (Windows battery and sleep reports, MDM diagnostics) are left out.
- **Windows and macOS out of support.** A new check, "Windows support" / "macOS support", with Microsoft's and Apple's dates as of November 2026 (Windows 10 22H2 and LTSC, Windows 11 21H2 to 26H2 and 26H1, Home/Pro and Enterprise/Education dates; macOS 27, 26 and 15). On Windows 10 it says whether the computer can run Windows 11: Windows' own compatibility check when it has run, otherwise TPM 2.0, UEFI, Secure Boot, memory, disk and processor; whether only a BIOS setting is missing; and whether a paid ESU licence still covers it. On an Intel Mac it says that macOS 26 Tahoe is the last version.
- **Windows: the 2023 Secure Boot certificates.** Microsoft's Secure Boot certificates from 2011 expired in June-October 2026. A warning when Windows has not installed the new ones yet (`UEFICA2023Status`), readable without admin.
- **macOS 27: printer drivers built only for Intel.** macOS 27 removes Rosetta on upgrade, and those printers stop printing ("Filter failed"). An error on macOS 27 without Rosetta, otherwise Info that they stop with macOS 28, with the AirPrint fix.
- **The tool says when it is old.** A copy more than a year old says so in the report. Support dates not updated for 18 months are marked as possibly out of date (Info instead of OK).
- macOS/Linux: started with `sh dubar.sh` (dash on Ubuntu/Debian), the script runs itself again with bash. On an unknown system (for example FreeBSD) it says which systems it supports and exits with code 3.
- Known bugs KB-10 and KB-11 (see below), with rules in `tests/check-reports.py` and sample reports.

### Faster
- **Windows: the slow reads run in the background.** The Windows Update search (up to 2 minutes) and the driver list for `logs\drivers.csv` (often 5-15 seconds) start as background jobs right at the start and are collected at the end, so they run while every other check runs instead of before them.
- **macOS/Linux: no program started per timeline event.** Making text one line, escaping it for HTML and turning times into dates started one or more small programs per event and per finding. They are now done in bash itself, and all dates are converted in one call on Linux. A full check on a Linux test machine with 1,200 timeline events went from 11.6 to 1.1 seconds, with exactly the same report.
- **macOS: `system_profiler` in parallel.** A full check reads up to seven data types (hardware, displays, audio, Wi-Fi, Bluetooth, camera, power), 1-5 seconds each. They are now read at the same time, in the background, at the start.
- **The run time is measured.** The report ends with the run time and the three slowest checks, and `results.json` has `run_seconds` and `timings` (seconds per check), so the next slow spot can be found on real computers.

### Fixed
- The privacy note at the end of an anonymized report said that the report contains the computer name, user name and IP addresses. It now says they are replaced with codes.
- **macOS 15 and later: the Wi-Fi name was blank** (macOS hides it from command-line tools for location privacy), and a weak signal read "on the network ." It now says "(name hidden by macOS)".
- Found while building 1.5, before release: an IP address at the end of a sentence ("192.168.77.20.") was not anonymized (KB-10), and a Windows build newer than the support list was called "out of support" (KB-11).

### Checked against the 2026 platform changes
- Windows: WMIC was removed from Windows 11 in August 2026. DUBAR has never used it (only CIM cmdlets).
- Ubuntu 26.04: the Rust coreutils (uutils 0.10) and sudo-rs. The full Linux test suite passes with every coreutils command replaced by uutils.
- macOS 27: `hdiutil` is deprecated (not used); bash is still 3.2, which DUBAR is written for.

## 1.4.1 - 2026-11-17

Fixes after the second round of real runs (9 runs on 8 computers: HP, ASUS and self-built desktops, a packing station and three MacBooks).

### Fixed
- **macOS: "No printers are installed" got the status `echo Error;; *) echo Info;; esac)`**, so `results.json` broke the schema and the report showed a broken label. A `case` inside `$( )` (new in 1.4) works in bash 4 and 5, but bash 3.2 on macOS reads the `)` after a case pattern as the end of `$( )`. It is now a plain variable, and the contract test refuses `$(case` in `dubar.sh`.
- **macOS: "Maximum Capacity: 87 %" (with a space, newer macOS) was read as "87 "**. The battery showed "87  %", and the check for a worn battery could never warn. Only the digits are kept now.
- **Windows: "Deploy Authority" counted as management.** Windows creates its own enrollments ("Deploy Authority", "Cloud Authority", "Local Authority"), also on Windows Home. On a computer with a local account this gave the error "managed but not joined" (id.2), and on another one "last sync 3,830 hours ago". These enrollments are now ignored.
- **Windows and Linux: a cable that was just pulled made the network ladder fail on a working Wi-Fi.** The Ethernet adapter still had its default route (metric 5), so it was judged and failed at net.2 "no cable", while Wi-Fi had an address and internet. Adapters with a link are now judged first. The skipped adapter is named in the raw data. On Linux, routes marked `linkdown` go last.
- **Windows: a printer port with an invalid address (`10.1002.50`) was reported as "not responding".** It now says the address is not valid and how to correct the port.
- **Windows: on a desktop computer, a missing driver tool (HP Support Assistant, MyASUS, Dell Command | Update) still talked about Fn keys.** The sentence is now only there on laptops, and for the Fn-key software itself.

### Added
- **Protection against known bugs coming back.** [docs/known-bugs.md](docs/known-bugs.md) lists every mistake DUBAR has made on a real computer (KB-01 to KB-09), with its cause, its fix and its tests. `tests/check-reports.py` looks for each of them in reports: CI runs it on the reports of its own full runs (Ubuntu, macOS with bash 3.2, Windows PowerShell 5.1), and you can run it on the reports from the stick (`python3 tests/check-reports.py <stick>/reports`). On the 13 real reports from 1.3.1 and 1.4 it finds every known bug, in 11 of them. `tests/regressions/` holds one sample report per bug, and `tests/regression-test.sh` checks that each one is caught.
- Windows: when the default playback device is a monitor (HDMI/DisplayPort audio), the sound finding says that the sound goes to the monitor, and to pick the speakers or headset if the monitor has none.

## 1.4 - 2026-11-17

Adapted to the kind of computer, after the first runs on desktop computers, a shared packing-station computer and an Intel MacBook.

### Added
- **Checks follow the kind of computer.** Checks that are about one kind of computer are still shown on another kind, but as Info with a short note at the start of the text, so nothing is hidden:
  - On a desktop: Fn-key software (HP Hotkey Support, HP Application Enabling, Lenovo System Interface Foundation and Hotkey), Fn lock, adaptive brightness, a missing camera, a missing microphone and a missing Bluetooth adapter. A missing camera, microphone or Bluetooth adapter stays a warning when that symptom was picked.
  - On a computer with a local account and no cloud services (for example a shared packing station): OneDrive for work.
- `results.json`: `applies_to` and `not_applicable` per finding, and `detected.device` (`laptop` or `desktop`). All three are optional in the schema.
- The report says at the top whether the computer is a laptop or a desktop computer. "Not restarted" no longer talks about the lid on a desktop.
- **Windows: printer ports with leading zeros.** `010.001.002.050` is read as octal (`8.1.2.40`), by Windows too. A new warning gives the corrected address, and the printer is tested at that address.

### Fixed
- **macOS: "not restarted in 20 773 days" (last boot 1970-01-01).** The boot time was read from `usec` instead of `sec` in `kern.boottime`.
- **macOS: battery capacity showed as "?" on Intel Macs.** It is now worked out from `AppleRawMaxCapacity` and `DesignCapacity`.
- **Windows: the security check stopped on computers with legacy BIOS** ("Cmdlet not supported on this platform"), so TPM was never checked. Secure Boot is now Info ("legacy BIOS, not UEFI"), and the rest of the check runs.
- **"No printers are installed" was an error in a full check.** It is now Info, and still an error when the symptom is printer.
- Linux: the computer counts as a laptop from the SMBIOS chassis type as well, not only from a battery.

## 1.3.1 - 2026-11-17

Security hardening after a security review. Nothing changes in what is checked or in `results.json`.

### Fixed
- **macOS/Linux: under `sudo`, programs from the caller's `PATH` could run as root.** macOS `sudo` keeps the user's `PATH`, so a program the user put in for example `/opt/homebrew/bin` would have run as root. Under `sudo` the script now uses the system folders only, plus folders that only root can change.
- **The browser was started as admin or root.** Run as admin, Windows now opens the report through Explorer, which is not elevated. As root on macOS and Linux the report is not opened, and its path is printed.
- **Under `sudo` the report belonged to root,** so the user could not open or delete it. The files are now given to the person who ran `sudo`, and they are readable by that account only (`umask 077`).
- **A link or junction in place of `reports/` was followed,** which could send a report written as admin somewhere else on the computer. That folder is no longer used, and the report goes to the desktop or home folder. On macOS and Linux a link in place of the history file is not written through either.
- **Windows: the battery report was written to a fixed name in `%TEMP%`** and read back in the elevated process. It is now written to the report folder.
- **CSV files could run Excel formulas.** Program and package names that start with `=`, `+`, `-` or `@` get a leading `'`. On macOS and Linux, `timeline.csv` and `results.csv` quote every field, so a `;` in a name no longer shifts the columns.
- **macOS/Linux: an SSID or device name with the internal field separators (`\x1e`, `\x1f`) cut the finding text** and shifted the fields after it. These characters are now replaced with spaces.
- **Windows: the admin launchers failed when the folder name contained an apostrophe** (for example `Alex's tools`). The apostrophe is now doubled before it is passed to PowerShell.

### Added
- README: how to keep the USB stick from spreading malware between computers.
- Tests for each fix, in `tests/unix-test.sh` and `tests/windows-mock.ps1`.

## 1.3 - 2026-11-16

### Added
- **Troubleshooting ladders** for network (net.1-7: adapter, link, address, router, DNS, internet, the organization's services) and sign-in (id.1-5: account, device identity, management enrollment, MDM certificate and sync, sign-in token and clock). The report shows every step, marks where the ladder breaks and points to the known cause; steps after the break are "Not tested".
- **Known patterns** per step, with shared ids across the scripts (`tests/contract.txt` says which OS has which): fixed IP address on Wi-Fi, fixed IP in the wrong subnet, APIPA, DNS failure, captive portal, proxy or VPN and clock skew on all systems; address conflict (Tcpip event 4199 / duplicate address), Intune without Entra join, stale Intune sync, missing sign-in token (PRT) and wrong account on Windows. With no matching pattern the report says "Unknown cause in step ..." instead of guessing.
- **Detection** of identity (Entra joined/registered, Active Directory, local, Google), management (Intune, Jamf, Kandji, Workspace ONE, Mosyle, other, none) and cloud services, so only the checks that apply run. Written to `results.json` as `detected`.
- **"Not checked"** section and `not_checked` in `results.json`: everything the tool could not check, with the reason (cloud-only, needs admin, missing command, timeout, another signed-in account). Intune compliance is always listed here, since it is only evaluated in the cloud.
- **"May be related"**: driver installs, updates and other timeline events up to 48 hours before a failing step are shown under the cause. The tool never says they caused it.
- `summary.txt` lists each failed ladder (`Ladder Network: fails at net.3 - ...`) and the number of things not checked.
- `tests/contract.txt` and `tests/contract-test.sh`: both scripts must have the same steps and patterns, and nothing in them may write to the computer. Runs in CI.
- CI writes the run time of a full check to the job summary.

### Changed
- `results.json` has three new required fields (`detected`, `ladders`, `not_checked`); the schema is updated.
- The connectivity checks contact the same addresses Windows, macOS and Android use themselves (msftconnecttest.com, captive.apple.com, connectivitycheck.gstatic.com) instead of only Microsoft 365.
- Windows: the organization's services are tested in parallel, and after a check address that does not answer the next ones wait 3 s instead of 5 s, so a dead network stays within the time budget.
- Linux: the timeline reads `dpkg.log` with one `date` call instead of one per line (a full check is much faster on machines with a long package history).

### Fixed
- **Wi-Fi turned off was reported as an unplugged cable.** With the Wi-Fi adapter disabled and a dock's Ethernet port without a cable, the network ladder said "check the cable". The new pattern `net-wifi-off` finds Wi-Fi that is disabled in Device Manager (problem code 22) or in Network Connections on Windows, Wi-Fi power off on a Mac, and the NetworkManager radio or rfkill (soft or hard block) on Linux, and says how to turn it on. A device disabled in Device Manager also shows as Disabled in `Get-NetAdapter`, so Device Manager wins (Settings cannot turn it back on). The step that fails names the adapter ("No cable or no link on Ethernet 3"). Found in the first real runs of 1.3.
- **Windows: Windows Hello face or fingerprint turned off was reported as OK.** With the face recognition device (Biometric) or the IR camera disabled in Device Manager, "Windows Hello / PIN" still said OK, because only the PIN setup was read. It is now a warning that names the devices and says the PIN still works. Biometric device errors are tagged for sign-in and camera problems.
- **The same disabled device was listed twice among the likely causes** (for example "Wi-Fi is turned off" and "Device with error: Intel Wi-Fi"). A Device Manager error that a more specific finding already explains stays under All checks only.
- **Windows: no network was blamed on Entra.** Without a network, `dsregcmd` reports `DeviceAuthStatus: FAILED 0xd000023c` (STATUS_NETWORK_UNREACHABLE), and id.5 said the device may have been deleted or disabled in Entra. When the network ladder fails, id.5 is now "Not checked" with the new reason `no_network`; a network error code with a working network is explained as a network, proxy or firewall problem.
- **"May be related" listed routine noise** such as daily Defender definition updates, Store apps and failed updates without a name. Each ladder now only lists events that can matter to it (network: drivers, network software, OS updates - never drivers for USB sticks, which the stick DUBAR runs from adds every run, portable devices, HID, printers, Bluetooth, audio or displays; sign-in: management and sign-in software, BIOS/firmware, OS updates), at most three.
- Windows: `Invoke-WebRequest` defaults to `-UseBasicParsing`, and the contract test fails on any call without it. Windows updates from December 2025 (KB5074596) make Windows PowerShell 5.1 ask a security question otherwise, which would stop the tool.
- CI: Python comes from `actions/setup-python`, since the runner's own Python refuses `pip install` (PEP 668, seen on macOS runners).

## 1.2 - 2026-11-12

### Fixed
- **Windows: `results.json` only contained one finding.** The report loop variable `$f` overwrote the list `$F` (PowerShell variable names ignore case), so the file had the last finding of the last area instead of all of them. CI now fails on script-level variables that differ only in case.
- Windows: a Microsoft Entra **registered** computer (work account added under Access work or school, typical for Windows Home and personal devices) was reported as "not joined to the organization" with an error, and its missing PRT as a second error. Registered is now OK, and the PRT is only judged on joined computers (the dsregcmd SSO fields don't apply to registered devices).
- Windows: leftovers of a failed or removed Intune enrollment counted as "managed by Intune". Only a finished enrollment (EnrollmentState 1) counts now; leftovers are a warning.
- Windows: OneDrive was only found under the first work account (`Business1`). Any work account is found now, also through `OneDriveCommercial`, and the report says which folders are backed up.
- Windows: a desktop without a microphone got an error in a full check. Missing playback is still an error; a missing microphone is a warning unless the symptom is sound or camera, or it's a laptop.
- Windows: TLS 1.2 is added to the allowed protocols instead of replacing them.
- Linux: without the `ip` command (minimal installs, containers) every computer was "not connected". The default route is now read from `/proc/net/route`, and a computer where Microsoft 365 answers is never called offline.
- Linux: a computer without PipeWire/PulseAudio tools got "sound system not responding" as an error; it is now Info (can't be checked).
- macOS/Linux: a desktop without a webcam or disk encryption no longer raises warnings in a full check (laptops still do).
- macOS/Linux: `results.json` could become invalid if a command printed control characters.

### Added
- **Warning when the tool runs as another account** than the one signed in (UAC with an admin account). Per-user results then describe the wrong person, so the warning is always listed first.
- **Tests that run without real hardware:** `tests/windows-mock.ps1` runs the Windows script with mocked Windows data on any PowerShell 7, `tests/unix-test.sh` runs the macOS/Linux script with commands added or hidden through PATH. Both run in CI.
- `docs/results.schema.json` (JSON Schema for `results.json`); CI validates every report against it on Windows, macOS and Linux.
- Dependabot keeps the GitHub Actions up to date; actions bumped to `checkout@v6` and `upload-artifact@v6`.

### Changed
- ShellCheck runs at every level (`-S info`) and is clean.

## 1.1 - 2026-11-05

**Renamed** to **DUBAR** (Diagnostic Utility Before Admin Resolution).

### Changed
- One script per OS instead of separate English and Swedish copies: `windows/Dubar.ps1` and `mac-linux/dubar.sh`. Every string is written as `L 'English' 'Swedish'` next to the check that uses it. Pick the language with `-Lang en|sv` / `--lang en|sv`; the default follows the computer's display language.
- Menu numbers are right-aligned now that there are more than nine choices.

### Added
- **Bluetooth** symptom: airplane mode, adapter missing/disabled, Bluetooth service disabled, paired devices (Windows); on/off, rfkill blocks and paired devices (macOS/Linux).
- **Camera** symptom: camera missing/disabled, Windows camera privacy (IT policy, device, user, desktop apps), which app is holding the camera right now; process using the camera on Linux.
- Microphone privacy check on Windows (a common reason Teams "has no microphone").
- External monitors with connection type (HDMI, DisplayPort, DisplayLink, ...) and docks / Thunderbolt / DisplayLink devices with driver errors.
- Windows Hello / PIN status in the sign-in checks.
- "What last woke the computer" (`powercfg /lastwake`) in the battery checks.
- `results.json` with every finding, the facts and the most likely cause.
- Exit codes: 0 no problems, 1 warnings, 2 errors, 3 bad arguments.
- `-Help` / `--help`, and `--no-open` on macOS/Linux.
- The start date accepts `today` / `yesterday` (`idag` / `igår`).
- CI checks that `Dubar.ps1` is saved as UTF-8 with BOM and that `results.json` is valid.

### Fixed
- An invalid start date was silently ignored; it now prints a message and continues without one.
- Two runs in the same minute wrote into the same report folder; the second now gets `-2`.
- macOS/Linux: a missing `curl` reported every Microsoft 365 service as unreachable.
- Windows: the clock check gave up when the server answered with an HTTP error; it now reads the Date header from the error response too.
- Windows: the Wi-Fi check could fail (and skip the proxy/VPN check) when `netsh` showed a signal but no SSID.
- Windows: a failure to create the ZIP no longer stops the script before the summary is shown.

## 1.0

First public version.
