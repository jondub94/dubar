# Known bugs (and how they are kept from coming back)

Every mistake DUBAR has made on a real computer gets an entry here, a rule in `tests/check-reports.py`, a sample report in
`tests/regressions/` and, where it can be reproduced, a scenario test in `tests/unix-test.sh` or `tests/windows-mock.ps1`.

**After every round of real runs**, check the reports from the stick:

```bash
python3 tests/check-reports.py /path/to/stick/reports
```

`FAIL ... KB-07` means a report repeats known bug KB-07: a fix has been undone, or the bug has a case the fix does not cover.
CI runs the same check on the reports of its own full runs on Ubuntu, macOS (bash 3.2) and Windows PowerShell 5.1.

**When a new bug is found:** add an entry below with the next id, a rule to `check-reports.py`, a sample report
`tests/regressions/KB-nn-short-name.json` that the rule must catch, and a scenario test that fails before the fix.
`tests/regression-test.sh` checks that every entry has a sample report and that every sample is caught.

## KB-01 Status that is not one of the five
- **Seen:** 1.4, all three Macs. "Installed printers" got the status ` echo Error;; *) echo Info;; esac)`, so `results.json` broke the schema.
- **Cause:** `"$(case ... in a) ...;; esac)"`. Bash 3.2 (every Mac) reads the `)` of a case pattern as the end of `$( )`. Bash 4 and 5 do not, so the Linux tests passed.
- **Fix (1.4.1):** a status variable. `tests/contract-test.sh` refuses `$(case` in `dubar.sh`.
- **Check:** schema and status values (`check-reports.py`); the macOS job in CI validates its reports against the schema.

## KB-02 Shell code in the report text
- **Seen:** 1.4, same runs as KB-01 (the status text was shell code).
- **Cause:** a quoting or parsing mistake that makes the shell print code instead of running it.
- **Check:** `check-reports.py` flags `esac`, `;;`, `$(`, `${` and backticks in a status, title, text or fix.

## KB-03 Boot time read wrong on macOS
- **Seen:** 1.3, MacBook Pro (Intel): "not restarted in 20,773 days", last boot 1970-01-01.
- **Cause:** `sed 's/.*sec = ...'` is greedy and matched `usec = ` in `{ sec = 1794..., usec = 79080 }`.
- **Fix (1.4):** match `{ sec = ` at the start.
- **Tests:** `unix-test.sh` "macOS boot time is read from sec, not from usec"; `check-reports.py` flags a boot before 2000 or an uptime over 10 years.

## KB-04 Battery capacity not read on macOS
- **Seen:** 1.3, Intel MacBook ("Capacity ? %"); 1.4, Apple Silicon on macOS 26 ("Capacity 87  %", with a no-break space).
- **Cause:** Intel Macs have no "Maximum Capacity" line. Newer macOS writes `87 %` with a (no-break) space, which was kept, so `[ "$MAX" -lt 70 ]` failed and a worn battery could never warn.
- **Fix (1.4, 1.4.1):** `ioreg` counters on Intel; only the digits are kept.
- **Tests:** `unix-test.sh` (Intel counters, `87 %`, `87<no-break space>%`); `check-reports.py` flags `?` or a space inside the number.

## KB-05 Windows' own enrollments counted as management
- **Seen:** 1.3.1 and 1.4, three desktop computers (Windows 11 Home and Business): management "other", server "Deploy Authority". On a computer with a local account: the error "managed but not joined" (id.2); on another: "last sync 3,830 hours ago".
- **Cause:** Windows creates enrollments named "Deploy Authority", "Cloud Authority" and "Local Authority" itself. They are not MDM.
- **Fix (1.4.1):** these ProviderIDs are ignored.
- **Tests:** `windows-mock.ps1` "Deploy Authority enrollment is not management", "Cloud Authority ..."; `check-reports.py`.

## KB-06 Fn keys blamed on a desktop computer
- **Seen:** 1.3.1, HP Pro Mini: "HP Hotkey Support missing" as the most likely cause. 1.4: HP Support Assistant and MyASUS on desktops still said "without it the Fn keys ... don't work".
- **Fix (1.4, 1.4.1):** checks about laptops are Info with a note on a desktop; the Fn-key sentence is only on laptops.
- **Tests:** `windows-mock.ps1` "desktop: missing Fn-key software is Info ...", "HP desktop: ... without the Fn-key sentence"; `check-reports.py` flags a warning or error about Fn keys on a desktop.

## KB-07 Network ladder judged a dead adapter
- **Seen:** 1.4, desktop computer with Ethernet just unplugged and working Wi-Fi: net.2 "no cable on Ethernet" as an error.
- **Cause:** the adapter with the lowest default-route metric was judged. A pulled cable can leave its route behind for a while.
- **Fix (1.4.1):** adapters with a link first (Windows); `linkdown` routes last (Linux).
- **Tests:** `windows-mock.ps1` "a pulled cable with a leftover route ..."; `unix-test.sh` "a linkdown route ..."; `check-reports.py` flags a failure at net.1/net.2 while another adapter has an address and a route.

## KB-08 Printer address that is not a valid IP
- **Seen:** 1.3.1, packing station: `010.001.002.050` (read as octal: 8.1.2.40) and `10.1002.50` (a typo) reported as "not responding".
- **Fix (1.4, 1.4.1):** a warning for leading zeros, tested at the corrected address; an error that names an invalid address instead of "not responding".
- **Tests:** `windows-mock.ps1` "leading zeros ...", "invalid printer address ..."; `check-reports.py`.

## KB-09 "No printers installed" as an error in a full check
- **Seen:** 1.3.1, MacBook Pro: the most likely cause on a computer that does not print.
- **Fix (1.4):** Info, and an error only with the symptom printer.
- **Tests:** `windows-mock.ps1` and `unix-test.sh` "no printers when printing is not the problem: Info"; `check-reports.py`.

## KB-10 Address left in an anonymized report
- **Seen:** 1.5 during development, the first anonymized test run: "Valid IP address 192.168.77.20." kept the address.
- **Cause:** the pattern refused an address followed by a dot, to leave version numbers like 31.0.101.4502 alone, so an address at the end of a sentence was skipped.
- **Fix (1.5):** a dot after the address only blocks it when a digit follows.
- **Tests:** `windows-mock.ps1` "Protect-Text ... end of sentence", "anonymized: no computer name, user ... left in any file"; `unix-test.sh` "anonymized: no host name, user name or IP address left in any file"; `check-reports.py` flags a local IP address, e-mail or MAC address in a report marked anonymized.

## KB-11 New Windows version called "out of support"
- **Seen:** 1.5 during development, when Windows 11 26H2 (build 26300, September 2026) was checked against the support list: it was missing, and a build the list does not know was treated as ended.
- **Fix (1.5):** 26H2 added; a build newer than every ended version is Info ("a version this tool does not know"), never a warning.
- **Tests:** `windows-mock.ps1` "Windows 11 26H2 (build 26300) is known", "a build the tool does not know ... is Info"; `check-reports.py`.

## KB-12 Apple's T2/iBridge link judged as the network adapter
- **Seen:** 1.6, Intel MacBook Pro 15,4 (Touch Bar, T2) on USB-Ethernet straight to another box, link-local addresses only, no default route. net.3 failed with "the adapter has no IPv4 address" while the real adapter had 169.254.127.15.
- **Cause:** with no default route the first `en*` with `status: active` was judged. That was en4, the internal T2/iBridge USB link (`ether ac:de:48:00:11:22`, mtu 16000), which never has IPv4.
- **Fix (1.6.1):** interfaces with `ether ac:de:48:00:11:22` are skipped everywhere macOS chooses or lists adapters (net.1 names them as skipped), and with no default route an active `en*` with an `inet` address (169.254 included) is preferred over one without.
- **Tests:** `unix-test.sh` "macOS network (1.6.1) ..." (mocked ifconfig: en4 iBridge first, en6 with 169.254.127.15); `check-reports.py` flags a macOS report whose net.3 has no IPv4 address while net.1 lists another active adapter with one (the old `results.json` has no MAC address, so this is the signature), or that names the iBridge address in the ladder.
