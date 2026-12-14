#!/bin/bash
# Tests for phone/dubar-phone.sh (D.U.B.A.R. Phone). Fake adb, idevice_id, ideviceinfo, idevicediagnostics and idevicepair are put first
# on PATH; they print realistic sample output and LOG EVERY CALL. At the end every logged call is checked against the read-only
# allowlist (spec: docs in phone/dubar-phone.sh): a call that is not on it fails the test. Run: bash tests/phone-test.sh
# shellcheck disable=SC2034,SC2016,SC2329  # checks are eval'd later, so $R and $TMP stay in single quotes on purpose
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FAIL=0; COUNT=0
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
ok()   { COUNT=$((COUNT+1)); echo "  ok   $1"; }
bad()  { COUNT=$((COUNT+1)); echo "  FAIL $1"; FAIL=$((FAIL+1)); }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
PHONE="$ROOT/phone/dubar-phone.sh"
ago() { date -u -d "-$1 days" +%F 2>/dev/null || date -u -v-"$1"d +%F; }

# Things that must never appear in a report or on screen (they are in the fake output on purpose)
SERIAL=R5CT40ABCDE; IMEI=356938035643809; PHONENR=+46701234567; SSID=HomeWifi-Karlsson; MAC=aa:bb:cc:dd:ee:ff; DEVNAME=AlexsPhone; UDID=00008120-001A2B3C4D5E6F70
PRIV=$(printf '%s\n' "$SERIAL" "$IMEI" "$PHONENR" "$SSID" "$MAC" "$DEVNAME" "$UDID")

# ---------------------------------------------------------------- fake tools
mkdir -p "$TMP/bin" "$TMP/other"
FAKE_LOG="$TMP/calls.log"; ALL_LOG="$TMP/all-calls.log"; : > "$ALL_LOG"
cat > "$TMP/bin/adb" <<'FAKE'
#!/bin/bash
echo "adb $*" >> "$FAKE_LOG"
SC="$FAKE_SC"
out() { if [ -e "$SC/crlf" ]; then sed 's/$/\r/'; else cat; fi; }
if [ "$1" = devices ]; then out < "$SC/devices"; exit 0; fi
if [ "$1" = -s ]; then shift 2; fi
case "$1" in
  get-state) out < "$SC/state";;
  shell) shift
    case "$*" in
      "getprop "*) k="$2"; v=$(grep -F "$k=" "$SC/props" | head -1 | cut -d= -f2-); printf '%s\n' "$v" | out;;
      "dumpsys battery") out < "$SC/battery";;
      "dumpsys wifi") out < "$SC/wifi";;
      "df /data"|"df -k /data") out < "$SC/df";;
      "settings get global "*|"settings get secure "*) k="$4"; v=$(grep "^$k=" "$SC/settings" | cut -d= -f2-); printf '%s\n' "${v:-null}" | out;;
      "logcat -b crash -d -t 500") out < "$SC/crash";;
      "date +%s") if [ -e "$SC/epoch" ]; then cat "$SC/epoch"; else date +%s; fi | out;;
      "uptime") out < "$SC/uptime";;
      *) echo "fake adb: unknown shell command" >&2; exit 1;;
    esac;;
  *) echo "fake adb: unknown command" >&2; exit 1;;
esac
FAKE
cat > "$TMP/bin/idevice_id" <<'FAKE'
#!/bin/bash
echo "idevice_id $*" >> "$FAKE_LOG"
[ -e "$FAKE_SC/ios/udid" ] && cat "$FAKE_SC/ios/udid"
exit 0
FAKE
cat > "$TMP/bin/ideviceinfo" <<'FAKE'
#!/bin/bash
echo "ideviceinfo $*" >> "$FAKE_LOG"
if [ -e "$FAKE_SC/ios/notpaired" ]; then echo "ERROR: Could not connect to lockdownd. Exiting." >&2; exit 255; fi
while [ $# -gt 0 ]; do case "$1" in -u) shift;; -k) key="$2"; shift;; -q) dom="$2"; shift;; esac; shift; done
if [ -n "$key" ]; then cat "$FAKE_SC/ios/key_$key" 2>/dev/null; fi
if [ -n "$dom" ]; then cat "$FAKE_SC/ios/dom_$dom" 2>/dev/null; fi
exit 0
FAKE
cat > "$TMP/bin/idevicediagnostics" <<'FAKE'
#!/bin/bash
echo "idevicediagnostics $*" >> "$FAKE_LOG"
cat "$FAKE_SC/ios/ioreg" 2>/dev/null
exit 0
FAKE
cat > "$TMP/bin/idevicepair" <<'FAKE'
#!/bin/bash
echo "idevicepair $*" >> "$FAKE_LOG"
if [ -e "$FAKE_SC/ios/notpaired" ]; then echo "ERROR: Device 00008120-001A2B3C4D5E6F70 is not paired with this host" ; exit 1; fi
echo "SUCCESS: Validated pairing with device 00008120-001A2B3C4D5E6F70"
exit 0
FAKE
chmod +x "$TMP/bin/"*
export FAKE_LOG

# ---------------------------------------------------------------- scenarios
# Android: a healthy Pixel 8 with a recent patch; the tests change single files
new_android() { # new_android NAME
  SC="$TMP/sc-$1"; rm -rf "$SC"; mkdir -p "$SC/ios"; export FAKE_SC="$SC"
  printf 'List of devices attached\n%s          device usb:1-1 product:shiba model:Pixel_8 device:shiba transport_id:1\n\n' "$SERIAL" > "$SC/devices"
  echo device > "$SC/state"
  cat > "$SC/props" <<EOF
ro.product.model=Pixel 8
ro.product.manufacturer=Google
ro.build.version.release=16
ro.build.display.id=CP1A.261105.002
ro.build.version.security_patch=$(ago 32)
ro.build.fingerprint=google/shiba/shiba:16/CP1A.261105.002/12345678:user/release-keys
ro.product.brand=google
ro.build.description=shiba-user 16 CP1A.261105.002 12345678 release-keys
ro.product.name=shiba
ro.build.user=android-build
ro.serialno=$SERIAL
ro.boot.serialno=$SERIAL
gsm.imei=$IMEI
gsm.sim.number=$PHONENR
EOF
  cat > "$SC/battery" <<'EOF'
Current Battery Service state:
  AC powered: false
  USB powered: true
  Wireless powered: false
  Max charging current: 500000
  Max charging voltage: 5000000
  Charge counter: 3012345
  status: 2
  health: 2
  present: true
  level: 87
  scale: 100
  voltage: 4123
  temperature: 312
  technology: Li-ion
EOF
  cat > "$SC/wifi" <<EOF
Wi-Fi is enabled
Verbose logging is off
mWifiInfo SSID: "$SSID", BSSID: $MAC, MAC: aa:bb:cc:dd:ee:00, Security type: 2, Supplicant state: COMPLETED
Device name: $DEVNAME Pixel
EOF
  cat > "$SC/df" <<'EOF'
Filesystem       1K-blocks      Used Available Use% Mounted on
/dev/block/dm-48 226000000 100000000 126000000  45% /data
EOF
  printf 'airplane_mode_on=0\nmobile_data=1\nauto_time=1\n' > "$SC/settings"
  cat > "$SC/crash" <<'EOF'
--------- beginning of crash
12-05 10:22:33.123 12345 12345 E AndroidRuntime: FATAL EXCEPTION: main
12-05 10:22:33.123 12345 12345 E AndroidRuntime: Process: com.example.chat, PID: 12345
12-05 10:22:33.123 12345 12345 E AndroidRuntime: java.lang.NullPointerException: Attempt to invoke virtual method
12-05 11:02:01.456 12400 12400 E AndroidRuntime: FATAL EXCEPTION: main
12-05 11:02:01.456 12400 12400 E AndroidRuntime: Process: com.example.maps, PID: 12400
EOF
  echo " 10:21:33 up 3 days,  4:12,  0 users,  load average: 1.20, 1.10, 1.05" > "$SC/uptime"
}
many_crashes() { # 4 chat, 3 maps, 1 notes: 8 crashes
  { echo "--------- beginning of crash"
    for n in 1 2 3 4; do echo "12-05 10:2$n:33.123 12345 12345 E AndroidRuntime: Process: com.example.chat, PID: 123$n"; done
    for n in 1 2 3; do echo "12-05 11:0$n:01.456 12400 12400 E AndroidRuntime: Process: com.example.maps, PID: 124$n"; done
    echo "12-05 12:00:00.000 500 500 F DEBUG   : pid: 500, tid: 500, name: notes  >>> com.example.notes <<<"
  } > "$SC/crash"
}
new_ios() { # new_ios NAME
  SC="$TMP/sc-$1"; rm -rf "$SC"; mkdir -p "$SC/ios"; export FAKE_SC="$SC"
  printf 'List of devices attached\n\n' > "$SC/devices"
  echo "$UDID" > "$SC/ios/udid"
  echo iPhone15,2 > "$SC/ios/key_ProductType"; echo 26.1 > "$SC/ios/key_ProductVersion"; echo 23B85 > "$SC/ios/key_BuildVersion"
  cat > "$SC/ios/dom_com.apple.disk_usage" <<'EOF'
AmountDataAvailable: 90000000000
AmountDataReserved: 4000000000
TotalDataAvailable: 90000000000
TotalDataCapacity: 128000000000
TotalDiskCapacity: 128000000000
TotalSystemAvailable: 0
TotalSystemCapacity: 12000000000
EOF
  ioreg 2800 3200 312
}
ioreg() { # ioreg NOMINAL DESIGN CYCLES (NOMINAL "-" = only AppleRawMaxCapacity 3150)
  { echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
    echo '<plist version="1.0">'
    echo '<dict>'
    echo "	<key>AppleRawMaxCapacity</key>"; echo "	<integer>3150</integer>"
    [ "$1" != - ] && { echo "	<key>NominalChargeCapacity</key>"; echo "	<integer>$1</integer>"; }
    echo "	<key>BatteryData</key><dict><key>CycleCount</key><integer>$3</integer><key>DesignCapacity</key><integer>$2</integer></dict>"
    echo "	<key>CycleCount</key>"; echo "	<integer>$3</integer>"
    echo "	<key>DesignCapacity</key>"; echo "	<integer>$2</integer>"
    echo '</dict>'
    echo '</plist>'
  } > "$SC/ios/ioreg"
}
# Run the tool with the fakes first on PATH. Sets R (the report folder), RC (exit code), $TMP/stdout.
run() {
  rm -rf "$TMP/out"; : > "$FAKE_LOG"
  PATH="$TMP/bin:$PATH" NO_OPEN=1 bash "$PHONE" --out "$TMP/out" "$@" > "$TMP/stdout" 2>&1
  RC=$?
  cat "$FAKE_LOG" >> "$ALL_LOG"
  R=$(find "$TMP/out" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -1)
}
cat > "$TMP/j.py" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding='utf-8')); w = sys.argv[2]
f = lambda i: next((x for x in d['findings'] if x.get('id') == i), None)
if w == 'status': x = f(sys.argv[3]); print(x['status'] if x else 'MISSING')
elif w == 'text': x = f(sys.argv[3]); print(x['text'] if x else 'MISSING')
elif w == 'fix': x = f(sys.argv[3]); print(x['fix'] if x else 'MISSING')
elif w == 'fact': print(d['facts'].get(sys.argv[3], 'MISSING'))
elif w == 'top': print(d[sys.argv[3]])
elif w == 'ids': print(' '.join(x.get('id', '-') for x in d['findings']))
elif w == 'nc': print(' | '.join(x['what'] + ':' + x['reason'] for x in d['not_checked']))
PY
J() { python3 -I "$TMP/j.py" "$R/results.json" "$@"; }
VALID='python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1], encoding=\"utf-8\")), json.load(open(sys.argv[2])))" "$R/results.json" "$ROOT/docs/results.schema.json" 2>/dev/null || ! python3 -c "import jsonschema" 2>/dev/null'
NOPRIV='! grep -rFq -e "$PRIV" "$TMP/out" "$TMP/stdout"'

echo "Arguments and exit codes"
bash "$PHONE" --bogus >/dev/null 2>&1; check '[ $? = 3 ]' 'unknown option exits 3'
bash "$PHONE" --lang xx >/dev/null 2>&1; check '[ $? = 3 ]' 'unknown language exits 3'
bash "$PHONE" --out >/dev/null 2>&1; check '[ $? = 3 ]' '--out without a folder exits 3'
bash "$PHONE" --adb /no/such/adb >/dev/null 2>&1; check '[ $? = 3 ]' '--adb that cannot run exits 3'
bash "$PHONE" --help >/dev/null 2>&1; check '[ $? = 0 ]' '--help exits 0'
check 'bash "$PHONE" --help | grep -q "D.U.B.A.R.\|dubar-phone"' '--help names the tool'

echo "Android: healthy Pixel 8"
new_android pixel
run --lang en
check '[ $RC = 0 ]' "exit code 0 (was $RC)"
check "$VALID" 'results.json validates against docs/results.schema.json'
check '[ "$(J top computer)" = phone-Pixel_8 ]' 'computer is phone-Pixel_8'
check '[ "$(J top platform)" = android ] && [ "$(J top version)" = 1.8.0 ] && [ "$(J top overall)" = OK ]' 'platform android, version 1.8.0, overall OK'
check '[ "$(J fact os_flavor)" = Android ]' 'os_flavor is Android'
check '[ "$(J status PHONE_OS_INFO)" = Info ] && J text PHONE_OS_INFO | grep -q "Pixel 8 (Google).*Android 16"' 'PHONE_OS_INFO has model, maker and Android version'
for id in PHONE_PATCH_OLD PHONE_BATTERY_HEALTH PHONE_BATTERY_HOT PHONE_STORAGE_LOW PHONE_AIRPLANE_ON PHONE_WIFI_OFF PHONE_MOBILE_DATA_OFF PHONE_AUTO_TIME_OFF PHONE_CLOCK_OFF PHONE_CRASHES PHONE_UPTIME_LONG; do
  check '[ "$(J status '$id')" = OK ]' "$id is OK on a healthy phone"
done
check '[ "$(J status PHONE_USB_DEBUG_ON)" = Info ]' 'PHONE_USB_DEBUG_ON is Info on a stock Android'
check '[ -s "$R/report.html" ] && [ -s "$R/summary.txt" ] && [ -s "$R/results.json" ]' 'report.html, summary.txt and results.json are written (English)'
check 'grep -q "D.U.B.A.R. Phone" "$R/report.html"' 'the report names D.U.B.A.R. with dots'
check '[ "$(J top anonymized)" = False ]' 'not anonymized'
check "$NOPRIV" 'no serial, IMEI, phone number, Wi-Fi name, MAC or device name in the report or on screen'
check 'grep -q "^adb -s $SERIAL get-state$" "$FAKE_LOG"' 'adb was told which phone with -s (the serial is only used for that)'

echo "Android: Swedish report, CRLF output from adb (Windows adb)"
touch "$SC/crlf"
run --lang sv
check '[ $RC = 0 ] && [ -s "$R/rapport.html" ] && [ -s "$R/sammanfattning.txt" ] && [ ! -e "$R/report.html" ]' 'rapport.html and sammanfattning.txt, exit 0, CRLF is stripped'
check "$VALID" 'Swedish results.json validates'
check '[ "$(J top language)" = sv ] && [ "$(J status PHONE_PATCH_OLD)" = OK ] && [ "$(J fact model)" = "Pixel 8" ]' 'Swedish run reads the same facts'
check 'grep -q "Telefon" "$R/rapport.html"' 'Swedish page says Telefon'
rm -f "$SC/crlf"

echo "Android: --json-only"
run --json-only
check '[ "$(ls "$R" | tr "\n" " ")" = "results.json " ] && [ $RC = 0 ]' 'only results.json is written'

echo "Android: --adb PATH (adb not on PATH)"
cp "$TMP/bin/adb" "$TMP/other/myadb"; : > "$FAKE_LOG"
rm -rf "$TMP/out"; PATH="/usr/bin:/bin" NO_OPEN=1 bash "$PHONE" --out "$TMP/out" --adb "$TMP/other/myadb" > "$TMP/stdout" 2>&1; RC=$?; cat "$FAKE_LOG" >> "$ALL_LOG"
R=$(find "$TMP/out" -mindepth 1 -maxdepth 1 -type d | head -1)
check '[ $RC = 0 ] && [ "$(J top computer)" = phone-Pixel_8 ]' '--adb path is used'

echo "Android: GrapheneOS"
new_android graphene
sed -i 's/^ro.build.user=.*/ro.build.user=grapheneos/' "$SC/props"
run --lang en
check '[ "$(J fact os_flavor)" = GrapheneOS ] && [ $RC = 1 ]' 'ro.build.user=grapheneos is GrapheneOS; exit 1'
check '[ "$(J status PHONE_USB_DEBUG_ON)" = Warning ] && J text PHONE_USB_DEBUG_ON | grep -q "GrapheneOS"' 'USB debugging on GrapheneOS is a Warning with an extra sentence'
check 'J fix PHONE_USB_DEBUG_ON | grep -q "Developer options > USB debugging"' 'the fix says where to turn it off'
check "$VALID" 'GrapheneOS results.json validates'
new_android graphene2
sed -i 's/^ro.build.display.id=.*/ro.build.display.id=GrapheneOS CP1A.261105.002/; s/^ro.build.user=.*/ro.build.user=builder/' "$SC/props"
run --lang en
check '[ "$(J fact os_flavor)" = GrapheneOS ]' '"GrapheneOS" in the build id (any case) is GrapheneOS'
new_android graphene3
sed -i 's#^ro.build.fingerprint=.*#ro.build.fingerprint=google/shiba/shiba:16/CP1A/1:user/release-keys-GRAPHENEOS#' "$SC/props"
run --lang en
check '[ "$(J fact os_flavor)" = GrapheneOS ]' '"grapheneos" in the fingerprint is GrapheneOS'

echo "Android: old security patch"
new_android patch100; sed -i "s/^ro.build.version.security_patch=.*/ro.build.version.security_patch=$(ago 100)/" "$SC/props"
run --lang en
check '[ "$(J status PHONE_PATCH_OLD)" = Warning ] && [ $RC = 1 ]' 'patch 100 days old: Warning, exit 1'
check 'J fix PHONE_PATCH_OLD | grep -q "System update"' 'the fix names Settings > System > System update'
new_android patch200; sed -i "s/^ro.build.version.security_patch=.*/ro.build.version.security_patch=$(ago 200)/" "$SC/props"
run --lang en
check '[ "$(J status PHONE_PATCH_OLD)" = Error ] && [ $RC = 2 ]' 'patch 200 days old: Error, exit 2'
check "$VALID" 'results.json with an Error validates'
new_android patch90; sed -i "s/^ro.build.version.security_patch=.*/ro.build.version.security_patch=$(ago 89)/" "$SC/props"
run --lang en
check '[ "$(J status PHONE_PATCH_OLD)" = OK ]' 'patch 89 days old: still OK'

echo "Android: battery"
new_android bat; sed -i 's/health: 2/health: 3/' "$SC/battery"
run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = Warning ] && J text PHONE_BATTERY_HEALTH | grep -qi overheating' 'health 3 (overheat): Warning'
for h in 4:dead 5:"over voltage" 6:unspecified 7:cold; do
  new_android bat2; sed -i "s/health: 2/health: ${h%%:*}/" "$SC/battery"; run --lang en
  check '[ "$(J status PHONE_BATTERY_HEALTH)" = Warning ] && J text PHONE_BATTERY_HEALTH | grep -qi "${h#*:}"' "health ${h%%:*} (${h#*:}): Warning"
done
new_android bat3; sed -i 's/health: 2/health: 1/' "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = MISSING ] && J nc | grep -q "Battery health"' 'health 1 (unknown) is not judged, listed as not checked'
new_android bat4; echo "  Battery health: 72 %" >> "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = Warning ] && J text PHONE_BATTERY_HEALTH | grep -q "72 %"' 'a battery health percentage below 80 is a Warning'
new_android bat5; echo "  Battery health: 91 %" >> "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = OK ] && [ "$(J fact battery_health_percent)" = 91 ]' 'a battery health percentage of 91 is OK and a fact'
new_android hot1; sed -i 's/temperature: 312/temperature: 470/' "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HOT)" = Warning ] && J text PHONE_BATTERY_HOT | grep -q "47.0"' 'temperature 470: Warning at 47.0 degrees'
new_android hot2; sed -i 's/temperature: 312/temperature: 510/' "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HOT)" = Error ] && [ $RC = 2 ]' 'temperature 510: Error, exit 2'
new_android hot3; sed -i 's/temperature: 312/temperature: 450/' "$SC/battery"; run --lang en
check '[ "$(J status PHONE_BATTERY_HOT)" = OK ]' 'temperature 450 is not above 45: OK'

echo "Android: storage"
new_android st1; printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/block/dm-48 200000000 185000000 15000000 93%% /data\n' > "$SC/df"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = Warning ] && J text PHONE_STORAGE_LOW | grep -q "7.5 %"' '7.5 % free: Warning'
new_android st2; printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/block/dm-48 200000000 194000000 6000000 97%% /data\n' > "$SC/df"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = Error ] && [ $RC = 2 ]' '3 % free: Error, exit 2'
new_android st3; printf 'Filesystem       1K-blocks      Used Available Use%% Mounted on\n/dev/block/mapper/very-long-device-name-that-wraps\n                 200000000 170000000  30000000  85%% /data\n' > "$SC/df"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = OK ] && [ "$(J fact storage_free_percent)" = 15.0 ]' 'a df line that wraps is read'
new_android st4; printf 'Filesystem 1K-blocks Used Available Use%% Mounted on\n/dev/block/dm-48 200000000 180000000 20000000 90%% /data\n' > "$SC/df"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = OK ]' 'exactly 10 % free is OK'

echo "Android: settings"
new_android air; printf 'airplane_mode_on=1\nmobile_data=0\nauto_time=0\n' > "$SC/settings"; sed -i 's/Wi-Fi is enabled/Wi-Fi is disabled/' "$SC/wifi"; run --lang en
check '[ "$(J status PHONE_AIRPLANE_ON)" = Warning ] && [ "$(J status PHONE_AUTO_TIME_OFF)" = Warning ]' 'airplane mode and automatic time off: Warnings'
check '[ "$(J status PHONE_WIFI_OFF)" = Info ] && [ "$(J status PHONE_MOBILE_DATA_OFF)" = Info ]' 'Wi-Fi off and mobile data off: Info'
check 'J fix PHONE_AUTO_TIME_OFF | grep -q "Date & time"' 'auto time fix says where'
check "$NOPRIV" 'still no private data (Wi-Fi output has the SSID in it)'
new_android nulls; printf 'airplane_mode_on=null\n' > "$SC/settings"; run --lang en
check '[ "$(J status PHONE_AIRPLANE_ON)" = MISSING ] && [ "$(J status PHONE_MOBILE_DATA_OFF)" = MISSING ] && [ $RC = 0 ]' 'null settings (tablet without mobile data) are skipped quietly'

echo "Android: clock"
new_android clk; echo $(( $(date +%s) - 1000 )) > "$SC/epoch"; run --lang en
check '[ "$(J status PHONE_CLOCK_OFF)" = Warning ] && [ $RC = 1 ]' 'phone clock 1000 s off: Warning'
run --lang en --host-time-unknown
check '[ "$(J status PHONE_CLOCK_OFF)" = MISSING ] && J nc | grep -q "clock" && ! grep -q "^adb .* shell date" "$FAKE_LOG"' '--host-time-unknown: no comparison, listed as not checked, phone not asked'
check "$VALID" 'results.json with not_checked validates'
echo $(( $(date +%s) - 200 )) > "$SC/epoch"; run --lang en
check '[ "$(J status PHONE_CLOCK_OFF)" = OK ]' 'phone clock 200 s off: OK'

echo "Android: crashes"
new_android cr1; many_crashes; run --lang en
check '[ "$(J status PHONE_CRASHES)" = Warning ] && J text PHONE_CRASHES | grep -q "8 crashes" && J text PHONE_CRASHES | grep -q "com.example.chat (4), com.example.maps (3), com.example.notes (1)"' '8 crashes: Warning with the top 3 packages and counts'
run --lang en --anonymize
check '[ "$(J status PHONE_CRASHES)" = Warning ] && J text PHONE_CRASHES | grep -q "8 crashes" && ! grep -rq "com.example" "$R"' 'anonymized: only the count, no package names anywhere'
new_android cr2; run --lang en
check '[ "$(J status PHONE_CRASHES)" = OK ]' '2 crashes: OK'

echo "Android: uptime"
new_android up1; echo " 10:21:33 up 20 days,  4:12,  0 users,  load average: 1.20, 1.10, 1.05" > "$SC/uptime"; run --lang en
check '[ "$(J status PHONE_UPTIME_LONG)" = Info ] && [ $RC = 0 ]' '20 days of uptime: Info, exit 0'
new_android up2; echo " 10:21:33 up  4:12,  0 users,  load average: 1.20, 1.10, 1.05" > "$SC/uptime"; run --lang en
check '[ "$(J status PHONE_UPTIME_LONG)" = OK ]' 'uptime under a day: OK'

echo "Android: anonymize"
new_android anon; run --lang en --anonymize
C1=$(J top computer)
check 'echo "$C1" | grep -Eq "^phone-[0-9a-f]{6}$"' "computer is phone-<6 hex> ($C1)"
check '[ "$(J top anonymized)" = True ] && ls "$TMP/out" | grep -q "^${C1}_"' 'anonymized flag is true and the report folder is named after the code'
check "$NOPRIV" 'anonymized: no private data'
check '! grep -rq "Pixel_8" "$TMP/out"' 'anonymized: the model is not in the folder name or computer'
run --lang en --anonymize
C2=$(J top computer)
check '[ "$C1" != "$C2" ]' "a new run has a new code ($C1 vs $C2): random salt per run"
check '! echo "$C1 $C2" | grep -q "$SERIAL"' 'the code is not the serial'

echo "Android: phone that does not answer, no phone, unauthorized, offline"
new_android unauth; printf 'List of devices attached\n%s          unauthorized usb:1-1 transport_id:1\n\n' "$SERIAL" > "$SC/devices"; run --lang en
check '[ $RC = 4 ] && [ "$(J status PHONE_NONE)" = Info ] && J text PHONE_NONE | grep -qi "allow"' 'unauthorized: exit 4, PHONE_NONE, says to tap Allow'
check '! grep -q " shell " "$FAKE_LOG"' 'unauthorized: nothing is run on the phone'
check "$VALID" 'PHONE_NONE results.json validates'
check "$NOPRIV" 'unauthorized: serial not shown'
new_android off; printf 'List of devices attached\n%s          offline transport_id:1\n\n' "$SERIAL" > "$SC/devices"; run --lang en
check '[ $RC = 4 ] && J text PHONE_NONE | grep -qi offline' 'offline: exit 4'
new_android none; printf 'List of devices attached\n\n' > "$SC/devices"; run --lang en
check '[ $RC = 4 ] && [ "$(J status PHONE_NONE)" = Info ]' 'no phone: exit 4, PHONE_NONE'
check 'J fix PHONE_NONE | grep -q "Build number 7 times" && J fix PHONE_NONE | grep -q "GrapheneOS" && J fix PHONE_NONE | grep -q "Trust" && J fix PHONE_NONE | grep -q "Ask IT"' 'PHONE_NONE has the steps for Android, GrapheneOS, iPhone and the work phone note'
check '[ "$(J top computer)" = phone-unknown ] && [ "$(J top overall)" = OK ]' 'no phone: computer phone-unknown'
check '[ -s "$R/report.html" ] && grep -q "Build number" "$R/report.html"' 'no phone: the report page has the steps'
run --lang sv
check '[ $RC = 4 ] && J fix PHONE_NONE | grep -q "Lita på" && J fix PHONE_NONE | grep -q "Fråga IT"' 'Swedish PHONE_NONE: Lita på and Fråga IT'
new_android hang; echo notready > "$SC/state"; run --lang en
check '[ $RC = 4 ] && [ "$(J status PHONE_NONE)" = Info ] && ! grep -q " shell " "$FAKE_LOG"' 'get-state not "device": exit 4, nothing run on the phone'
new_android silent; : > "$SC/props"; run --lang en
check '[ $RC = 4 ] && [ "$(J status PHONE_NONE)" = Info ]' 'a phone that answers nothing: exit 4'

echo "Several phones"
new_android two; printf 'List of devices attached\n%s          device usb:1-1 model:Pixel_8\nZX1G22XYZW          device usb:1-2 model:Moto\n\n' "$SERIAL" > "$SC/devices"; run --lang en
check '[ "$(J status PHONE_MORE_DEVICES)" = Info ] && J text PHONE_MORE_DEVICES | grep -q "2 phones" && [ "$(J top computer)" = phone-Pixel_8 ]' 'two phones: the first is checked, PHONE_MORE_DEVICES is Info'
check '! grep -rq "ZX1G22XYZW" "$TMP/out" "$TMP/stdout"' 'the second serial is not shown'
check '! grep -q "ZX1G22XYZW" "$FAKE_LOG"' 'the second phone is not touched'
check "$VALID" 'PHONE_MORE_DEVICES results.json validates'

echo "iPhone: healthy iPhone 14 Pro"
new_ios iphone; run --lang en
check '[ $RC = 0 ]' "exit code 0 (was $RC)"
check "$VALID" 'iPhone results.json validates against the schema'
check '[ "$(J top platform)" = ios ] && [ "$(J top computer)" = phone-iPhone15,2 ]' 'platform ios, computer phone-iPhone15,2'
check 'J text PHONE_OS_INFO | grep -q "iPhone 14 Pro, iOS 26.1"' 'PHONE_OS_INFO: model name and iOS version'
check '[ "$(J status PHONE_IOS_OLD)" = OK ] && [ "$(J status PHONE_BATTERY_HEALTH)" = OK ] && [ "$(J status PHONE_STORAGE_LOW)" = OK ]' 'iOS, battery and storage OK'
check '[ "$(J fact battery_cycles)" = 312 ] && [ "$(J fact battery_capacity_percent)" = 87 ]' 'cycle count 312 and capacity 87 % as facts'
check '[ "$(J fact storage_free_percent)" = 70.3 ]' 'storage 70.3 % free'
check "$NOPRIV" 'iPhone: no UDID, name or other private data in the report'
check '[ "$(J status PHONE_NOT_PAIRED)" = MISSING ]' 'no PHONE_NOT_PAIRED when paired'
check 'grep -q "^idevicepair -u $UDID validate$" "$FAKE_LOG"' 'pairing was only validated'
run --lang sv --anonymize
check 'J top computer | grep -Eq "^phone-[0-9a-f]{6}$"' 'iPhone anonymized: phone-<6 hex>'
check "$NOPRIV" 'iPhone anonymized: no private data'
new_ios iphone2; echo iPhone99,1 > "$SC/ios/key_ProductType"; run --lang en
check 'J text PHONE_OS_INFO | grep -q "iPhone99,1, iOS"' 'an unknown ProductType is shown raw'

echo "iPhone: old iOS, battery, storage, ioreg variants"
new_ios old; echo 24.6 > "$SC/ios/key_ProductVersion"; run --lang en
check '[ "$(J status PHONE_IOS_OLD)" = Warning ] && [ $RC = 1 ]' 'iOS 24.6 with 26 newest: Warning'
new_ios old2; echo 25.7 > "$SC/ios/key_ProductVersion"; run --lang en
check '[ "$(J status PHONE_IOS_OLD)" = OK ]' 'iOS 25.7: one major behind is OK'
new_ios bat; ioreg 2432 3200 900; run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = Warning ] && J text PHONE_BATTERY_HEALTH | grep -q "76 %.*900 charge cycles"' '76 % battery: Warning with the cycle count'
new_ios bat2; ioreg - 3200 100; run --lang en
check '[ "$(J fact battery_capacity_percent)" = 98 ]' 'without NominalChargeCapacity AppleRawMaxCapacity is used (98 %)'
new_ios bat3; rm -f "$SC/ios/ioreg"; run --lang en
check '[ "$(J status PHONE_BATTERY_HEALTH)" = MISSING ] && J nc | grep -q "Battery health"' 'no battery data: not checked'
new_ios st; sed -i 's/^TotalDataAvailable: .*/TotalDataAvailable: 5000000000/' "$SC/ios/dom_com.apple.disk_usage"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = Error ] && [ $RC = 2 ]' '3.9 % free on iPhone: Error, exit 2'
new_ios st2; sed -i 's/^TotalDataAvailable: .*/TotalDataAvailable: 10000000000/' "$SC/ios/dom_com.apple.disk_usage"; run --lang en
check '[ "$(J status PHONE_STORAGE_LOW)" = Warning ]' '7.8 % free on iPhone: Warning'

echo "iPhone: not paired"
new_ios np; touch "$SC/ios/notpaired"; run --lang en
check '[ $RC = 1 ] && [ "$(J status PHONE_NOT_PAIRED)" = Warning ] && J fix PHONE_NOT_PAIRED | grep -q "Trust"' 'not paired: Warning with the Trust steps, exit 1'
check '! grep -q "^ideviceinfo\|^idevicediagnostics" "$FAKE_LOG"' 'not paired: the phone is not asked for anything else'
check '! grep -q "pair$" "$FAKE_LOG" && grep -q "validate$" "$FAKE_LOG"' 'idevicepair pair is never run'
check "$VALID" 'not paired: results.json validates'
check "$NOPRIV" 'not paired: no UDID'
check '[ "$(J top computer)" = phone-iPhone ]' 'not paired: computer phone-iPhone'
run --lang sv
check 'J fix PHONE_NOT_PAIRED | grep -q "Lita på"' 'Swedish steps say Lita på'
new_ios locked; echo "" > "$SC/ios/key_ProductType"; echo "" > "$SC/ios/key_ProductVersion"; run --lang en
check '[ "$(J status PHONE_OS_INFO)" = Info ] && J text PHONE_OS_INFO | grep -q "did not answer" && [ "$(J top overall)" = OK ]' 'paired but silent (locked): Info, results.json still has a finding'
check "$VALID" 'paired but silent: validates'

echo "No tools on this computer"
new_android notools
farm="$TMP/farm"; mkdir -p "$farm"
for d in /usr/bin /bin; do for f in "$d"/*; do n=$(basename "$f"); case "$n" in adb|idevice*) continue;; esac; [ -e "$farm/$n" ] || ln -s "$f" "$farm/$n"; done; done
rm -rf "$TMP/out"; PATH="$farm" NO_OPEN=1 bash "$PHONE" --out "$TMP/out" --lang en > "$TMP/stdout" 2>&1; RC=$?
R=$(find "$TMP/out" -mindepth 1 -maxdepth 1 -type d | head -1)
check '[ $RC = 4 ] && J text PHONE_NONE | grep -qi "install" && J nc | grep -q "Android:missing_command" && J nc | grep -q "iPhone:missing_command"' 'no adb and no idevice tools: exit 4, says what to install'
check "$VALID" 'missing tools: results.json validates'

echo "Report folder, NO_OPEN, reports next to the tool"
new_android out; run --lang en
check 'ls "$TMP/out" | grep -Eq "^phone-Pixel_8_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{4}"' 'folder is <name>_<date>_<time> under --out'
rm -rf "$TMP/out"; PATH="$TMP/bin:$PATH" NO_OPEN=1 bash "$PHONE" --out "$TMP/out" --lang en >/dev/null 2>&1; PATH="$TMP/bin:$PATH" NO_OPEN=1 bash "$PHONE" --out "$TMP/out" --lang en >/dev/null 2>&1
check '[ "$(find "$TMP/out" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d " ")" = 2 ]' 'a second run in the same minute gets its own folder'

echo "Read-only allowlist: every call the fake tools logged"
ALLOWED='^(adb devices -l|adb -s [^ ]+ get-state|adb -s [^ ]+ shell (getprop (ro\.product\.model|ro\.product\.manufacturer|ro\.build\.version\.release|ro\.build\.display\.id|ro\.build\.version\.security_patch|ro\.build\.fingerprint|ro\.product\.brand|ro\.build\.description|ro\.product\.name|ro\.build\.user)|dumpsys battery|dumpsys wifi|df (-k )?/data|settings get (global (airplane_mode_on|mobile_data|auto_time)|secure [a-z_]+)|logcat -b crash -d -t 500|date \+%s|uptime)|idevice_id -l|ideviceinfo( -u [^ ]+)?( -k (ProductType|ProductVersion|BuildVersion)| -q com\.apple\.(mobile\.battery|disk_usage))?|idevicediagnostics( -u [^ ]+)? ioregentry AppleSmartBattery|idevicepair( -u [^ ]+)? validate)$'
allowed_only() { ! grep -Evq "$ALLOWED" "$1"; }
check '[ "$(wc -l < "$ALL_LOG")" -gt 200 ]' "the fakes logged calls ($(wc -l < "$ALL_LOG" | tr -d ' ') lines)"
check 'allowed_only "$ALL_LOG"' 'every logged call is on the read-only allowlist'
for t in "adb install app.apk" "adb -s X shell pm list packages" "adb -s X shell settings put global airplane_mode_on 1" "adb -s X shell reboot" "adb -s X shell getprop ro.serialno" "adb -s X shell svc wifi disable" "adb -s X shell am start x" "adb -s X shell dumpsys device_policy" "adb -s X shell getprop ro.product.model; reboot" "adb -s X push a b" "adb -s X pull a" "adb root" "adb tcpip 5555" "adb forward tcp:1 tcp:2" "idevicepair pair" "idevicepair -u X pair" "idevicediagnostics restart" "idevicediagnostics shutdown" "ideviceinfo -k SerialNumber" "ideviceinfo -k DeviceName" "ideviceinstaller -l" "idevicebackup2 backup x" "idevicesyslog"; do
  echo "$t" > "$TMP/bad.log"
  check '! allowed_only "$TMP/bad.log"' "the allowlist checker rejects: $t"
done
check '! grep -qE "^idevicepair( -u [^ ]+)? pair|install|reboot|settings put" "$ALL_LOG"' 'never pair, install, reboot or settings put'

echo "Code rules (bash 3.2, mawk and BWK awk)"
check '! grep -nE "declare -A|local -A|mapfile|readarray|\$\{[A-Za-z_0-9]+(,,|\^\^|,|\^)\}|\$\{[A-Za-z_0-9]+@[a-zA-Z]\}|\|&|&>>|coproc|\[\[ .* =~ " "$PHONE"' 'no associative arrays, mapfile, ${var,,}, |& or other bash 4+ features'
check '! grep -nE "gensub|strftime|systime|asorti?\(|PROCINFO|IGNORECASE|nextfile|BEGINFILE|ENDFILE|FPAT|FIELDWIDTHS|[^A-Za-z_]RT[^A-Za-z_]|\\\\<|\\\\>|\\\\y|\\\\s|\\\\S|\\\\w|\\\\W" "$PHONE"' 'no gawk-only awk features or regex escapes'
check '! grep -nE "date +-d|date +--date|stat +-c|sed +-i|grep +-P|readlink +-f|sort +-V|xargs +-r" "$PHONE"' 'no GNU-only date/stat/sed -i/grep -P/readlink -f'
check 'head -1 "$PHONE" | grep -q "^#!/bin/bash"' 'starts with #!/bin/bash'

[ $FAIL = 0 ] && echo "Phone tests passed ($COUNT checks)" || echo "$FAIL of $COUNT phone checks FAILED"
exit $FAIL
