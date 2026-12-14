#!/bin/bash
# Regression tests for mac-linux/dubar.sh on Linux. Commands are added or hidden through PATH so each
# scenario sees a different "computer". Run: bash tests/unix-test.sh
# shellcheck disable=SC2034,SC2016  # checks are eval'd later, so $R and $TMP stay in single quotes on purpose
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FAIL=0
# The scenarios must not depend on the proxy settings of the machine they run on
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
ok()   { echo "  ok   $1"; }
bad()  { echo "  FAIL $1"; FAIL=$((FAIL+1)); }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }

# A PATH with every command from /usr/bin and /bin except the ones named (to simulate a computer without them)
farm() {
  local dir="$TMP/farm-$1"; shift; mkdir -p "$dir"
  for d in /usr/local/bin /usr/bin /bin /usr/sbin /sbin; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      n=$(basename "$f"); [ -e "$dir/$n" ] && continue
      case " $* " in *" $n "*) continue;; esac
      ln -s "$f" "$dir/$n"
    done
  done
  echo "$dir"
}

# Run the tool; prints the report folder
run() {
  local path="$1"; shift
  rm -rf "$ROOT/reports"
  PATH="$path" NO_OPEN=1 bash "$ROOT/mac-linux/dubar.sh" "$@" > "$TMP/out.txt" 2>&1
  echo $? > "$TMP/exit.txt"
  find "$ROOT/reports" -mindepth 1 -maxdepth 1 -type d ! -name _history | head -1
}
status() { python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(next((f['status'] for f in d['findings'] if f['title']==sys.argv[2]), 'MISSING'))" "$1/results.json" "$2"; }

echo "Arguments and exit codes"
bash "$ROOT/mac-linux/dubar.sh" --bogus >/dev/null 2>&1; check '[ $? = 3 ]' 'unknown option exits 3'
bash "$ROOT/mac-linux/dubar.sh" --no-open nonsense >/dev/null 2>&1; check '[ $? = 3 ]' 'unknown symptom exits 3'
bash "$ROOT/mac-linux/dubar.sh" --help >/dev/null 2>&1; check '[ $? = 0 ]' '--help exits 0'

echo "Computer without iproute2 and without a sound server (minimal install or container)"
P=$(farm min ip wpctl pactl)
R=$(run "$P" all)
check '[ "$(cat "$TMP/exit.txt")" -le 2 ]' "exit code 0-2 (was $(cat "$TMP/exit.txt"))"
check 'python3 -m json.tool "$R/results.json" >/dev/null' 'results.json is valid JSON'
check '[ "$(python3 -c "import json;print(len(json.load(open(\"$R/results.json\"))[\"findings\"]))")" -ge 10 ]' 'results.json has every finding'
check '[ "$(status "$R" "Sound system responds")" = Info ]' 'missing sound tools is Info, not Error'

echo "Muted sound (PulseAudio)"
mkdir -p "$TMP/stub"
cat > "$TMP/stub/pactl" <<'STUB'
#!/bin/bash
case "$1" in info) echo "Server Name: pulseaudio";; get-sink-volume) echo "Volume: front-left: 65536 / 100% / 0.00 dB";; get-sink-mute) echo "Mute: yes";; get-default-sink) echo "alsa_output.test";; esac
STUB
chmod +x "$TMP/stub/pactl"
P2="$TMP/stub:$(farm mute wpctl pactl)"
R=$(run "$P2" audio)
check '[ "$(status "$R" "Sound is muted")" = Error ]' 'muted sound is an Error'
check '[ "$(cat "$TMP/exit.txt")" = 2 ]' 'exit code 2 when an error is found'
check 'grep -q "Sound is muted" "$R/summary.txt"' 'summary.txt names the cause'

echo "Swedish"
R=$(run "$P" --lang sv network)
check '[ -f "$R/rapport.html" ] && [ -f "$R/sammanfattning.txt" ]' 'Swedish file names'
check 'python3 -c "import json,sys; assert json.load(open(sys.argv[1]))[\"language\"]==\"sv\"" "$R/results.json"' 'language is sv in results.json'

# ---- Stubs for the network ladder. They answer exactly the commands the script will call:
#   ip route show default / ip -4 addr show <if> / ip neigh show <gw>; nmcli -t -f DEVICE,TYPE dev / nmcli -g GENERAL.CONNECTION dev show <if> / nmcli -g ipv4.method con show <connection>;
#   getent hosts <name>; curl -s -m 5 -o - -w '%{http_code}' <url>.
# Scenario input comes from env: STUB_IP (cidr), STUB_IF (wlan0|eth0), STUB_METHOD (manual|auto), STUB_PROBE (ok|portal|none), STUB_DNS (ok|none)
REAL_CURL=$(command -v curl || true)
mkdir -p "$TMP/netstub"
cat > "$TMP/netstub/ip" <<'STUB'
#!/bin/bash
IF=${STUB_IF:-eth0}; CIDR=${STUB_IP:-10.0.0.20/24}; GW=${STUB_GW:-10.0.0.1}
case "$*" in
  "route show default") [ -n "${STUB_NOGW:-}" ] && exit 0; echo "default via $GW dev $IF proto dhcp metric 100"; [ -n "${STUB_ROUTE2:-}" ] && echo "$STUB_ROUTE2";;
  "-4 addr show $IF") echo "2: $IF: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc fq_codel state UP group default qlen 1000"; echo "    inet $CIDR brd 10.0.0.255 scope global $IF";;
  "neigh show $GW") [ "${STUB_NEIGH:-ok}" = ok ] && echo "$GW dev $IF lladdr 00:11:22:33:44:01 REACHABLE";;
  *) :;;
esac
STUB
cat > "$TMP/netstub/nmcli" <<'STUB'
#!/bin/bash
case "$*" in
  "-t -f DEVICE,TYPE dev") if [ "${STUB_IF:-eth0}" = wlan0 ]; then echo "wlan0:wifi"; else echo "eth0:ethernet"; fi; echo "lo:loopback";;
  "-g GENERAL.CONNECTION dev show ${STUB_IF:-eth0}") echo "TestNet";;
  "-g ipv4.method con show TestNet") echo "${STUB_METHOD:-auto}";;
  "-t -f ACTIVE,SSID,SIGNAL dev wifi") [ -n "${STUB_SIGNAL:-}" ] && echo "yes:${STUB_SSID:-Cafe\\:Net}:$STUB_SIGNAL";;
  "-t -f WIFI radio") echo "${STUB_WIFIRADIO:-enabled}";;
  *) :;;
esac
STUB
cat > "$TMP/netstub/getent" <<'STUB'
#!/bin/bash
if [ "$1" = hosts ] && [ "${STUB_DNS:-ok}" = ok ]; then echo "192.0.2.10      $2"; exit 0; fi
exit 2
STUB
cat > "$TMP/netstub/ping" <<'STUB'
#!/bin/bash
exit "${STUB_PING_RC:-1}"
STUB
cat > "$TMP/netstub/curl" <<STUB
#!/bin/bash
case "\$*" in
  *-sI*https://*) [ -n "\${STUB_CLOCK_OFFSET:-}" ] && echo "Date: \$(LC_ALL=C date -u -d "\$STUB_CLOCK_OFFSET" '+%a, %d %b %Y %H:%M:%S GMT')"; exit 0;;   # the clock check reads the Date header
  *https://*) [ "\${STUB_SVC:-none}" = ok ] && exit 0; exit 7;;   # HTTPS: the clock check and the organisation's services; no real network in the tests
  *'%{http_code}'*)
    url=\${!#}
    case "\${STUB_PROBE:-ok}" in
      none) exit 7;;
      portal) echo '<html><body>Please sign in to the Wi-Fi network</body></html>200'; exit 0;;
      *) case "\$url" in
           *msftconnecttest*) printf 'Microsoft Connect Test200';;
           *captive.apple*) printf '<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>200';;
           *) printf '204';;
         esac; exit 0;;
    esac;;
  *) if [ -n "$REAL_CURL" ]; then exec "$REAL_CURL" "\$@"; else exit 7; fi;;
esac
STUB
chmod +x "$TMP/netstub"/*
PN="$TMP/netstub:$(farm net ip ifconfig nmcli curl getent ping)"
# Extra "computers" on top of PN: the Intune app is installed (so Microsoft 365 is detected), and an installed package 1 day ago
mkdir -p "$TMP/intunestub" "$TMP/pkgstub"
printf '#!/bin/bash\nexit 0\n' > "$TMP/intunestub/intune-portal"
cat > "$TMP/pkgstub/rpm" <<'STUB'
#!/bin/bash
printf '%s\t%s\n' "$(( $(date +%s) - 86400 ))" "examplepkg-network 1.0"
printf '%s\t%s\n' "$(( $(date +%s) - 7200 ))" "otherpkg 2.0"
printf '%s\t%s\n' "$(( $(date +%s) - 3600 ))" '=HYPERLINK("http://example.invalid";"x") 1.0'
STUB
chmod +x "$TMP/intunestub/intune-portal" "$TMP/pkgstub/rpm"
PI="$TMP/intunestub:$PN"; PK="$TMP/pkgstub:$PN"
# ladder_field <results.json> <ladder id> <python expression on l>  (l = the ladder dict, or {} if there is none)
ladder_field() { python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
l=next((x for x in d.get('ladders',[]) if x.get('id')==sys.argv[2]),{})
print(eval(sys.argv[3]))" "$1" "$2" "$3"; }
step_status() { ladder_field "$1" network "next((s.get('status') for s in l.get('steps',[]) if s.get('id')=='$2'),'MISSING')"; }

echo "Network ladder: APIPA address (169.254.x.x)"
R=$(STUB_IF=wlan0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.3 ]' 'network fails at net.3 for APIPA (169.254.x.x)'

echo "Network ladder: static IP on Wi-Fi and on Ethernet"
R=$(STUB_IF=wlan0 STUB_IP=192.168.1.50/24 STUB_GW=192.168.1.1 STUB_METHOD=manual run "$PN" network)
check '[ "$(step_status "$R/results.json" net.3)" = warn ] && [ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-static-ip-wifi ]' 'static IP on Wi-Fi gives net.3 warn with net-static-ip-wifi'
R=$(STUB_IF=eth0 STUB_IP=192.168.1.50/24 STUB_GW=192.168.1.1 STUB_METHOD=manual run "$PN" network)
check '[ "$(step_status "$R/results.json" net.3)" = ok ]' 'static IP on Ethernet gives net.3 ok'

echo "Network ladder: login page and results.json shape"
R=$(unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy; STUB_IF=wlan0 STUB_PROBE=portal run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-captive-portal ]' 'portal without proxy is captive portal'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert all(k in d for k in (\"detected\",\"ladders\",\"not_checked\"))" "$R/results.json" 2>/dev/null' 'results.json has detected, ladders and not_checked'


echo "Network ladder: the adapter with the default route of lowest metric is judged"
R=$(STUB_IF=eth0 STUB_ROUTE2='default via 10.9.0.1 dev wlan0 proto dhcp metric 600' run "$PN" network)
check '[ "$(step_status "$R/results.json" net.1)" = ok ] && ladder_field "$R/results.json" network "[s for s in l[\"steps\"] if s[\"id\"]==\"net.1\"][0][\"raw\"].replace(chr(10), \" \")" | grep -q "Judged: eth0.*wlan0"' 'net.1 judges eth0 (metric 100) and names wlan0 (metric 600) in the raw data'

echo "Network ladder: no IPv4 gateway but the internet answers"
R=$(STUB_NOGW=1 STUB_IF=eth0 run "$PN" network)
check '[ "$(step_status "$R/results.json" net.4)" = "n/a" ] && [ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = None ]' 'no IPv4 gateway and probes ok: net.4 n/a, the ladder does not fail'

echo "Network ladder: no ip command"
PX="$TMP/noip:$(farm noip ip ifconfig)"
mkdir -p "$TMP/noip"; for f in nmcli getent curl ping; do ln -sf "$TMP/netstub/$f" "$TMP/noip/$f"; done
R=$(STUB_PING_RC=0 run "$PX" network)
if [ -n "$(awk '$2=="00000000"' /proc/net/route 2>/dev/null)" ]; then
  check '[ "$(step_status "$R/results.json" net.1)" = ok ] && [ "$(step_status "$R/results.json" net.3)" = not_checked ] && [ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = None ]' 'without ip the default route comes from /proc/net/route and net.3 is not_checked, not a fail'
else
  ok 'skipped: this computer has no default route in /proc/net/route'
fi
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert any(n[\"reason\"]==\"missing_command\" for n in d[\"not_checked\"])" "$R/results.json"' 'the missing command is listed in not_checked'

echo "Network ladder: wrong fixed address and an unknown fault"
R=$(STUB_IF=wlan0 STUB_IP=10.0.0.20/24 STUB_GW=192.168.5.1 STUB_METHOD=manual STUB_NEIGH=none STUB_PING_RC=1 run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.4 ] && [ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-static-wrong-subnet ]' 'fixed IP outside the router network: net.4 fails with net-static-wrong-subnet'
R=$(STUB_IF=eth0 STUB_IP=10.0.0.20/24 STUB_GW=192.168.5.1 STUB_METHOD=auto STUB_NEIGH=none STUB_PING_RC=1 run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.4 ] && [ "$(ladder_field "$R/results.json" network "l.get(\"unknown_cause\")")" = True ]' 'same fault on an automatic address matches no pattern: unknown_cause'
R=$(STUB_IF=eth0 STUB_PROBE=none run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.6 ] && [ "$(ladder_field "$R/results.json" network "l.get(\"unknown_cause\")")" = True ] && [ "$(ladder_field "$R/results.json" network "l.get(\"cause\")")" = None ]' 'no check address answers: net.6 fails with unknown_cause and no invented cause'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"most_likely_cause\"][0].startswith(\"Unknown cause in step net.6\")" "$R/results.json"' 'the unknown cause is the first likely cause'
R=$(STUB_IF=eth0 STUB_PROBE=none run "$PN" --lang sv network)
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"most_likely_cause\"][0].startswith(\"Okänd orsak i steg net.6\")" "$R/results.json"' 'the unknown cause text follows the language'

echo "Network ladder: check addresses blocked but the organisation answers"
R=$(STUB_IF=eth0 STUB_PROBE=none STUB_SVC=ok run "$PI" network)
check '[ "$(step_status "$R/results.json" net.6)" = not_checked ] && [ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = None ] && [ "$(step_status "$R/results.json" net.7)" = ok ]' 'probes none and services answer: net.6 not_checked, net.7 ok, no fail'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert any(n[\"reason\"]==\"timeout\" for n in d[\"not_checked\"])" "$R/results.json"' 'the check addresses are listed in not_checked with reason timeout'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1]))[\"detected\"]; assert d[\"management\"]==\"intune\" and \"m365\" in d[\"cloud\"]" "$R/results.json"' 'the Intune app is detected, with Microsoft 365'
R=$(STUB_IF=eth0 STUB_SVC=none run "$PI" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.7 ] && [ "$(ladder_field "$R/results.json" network "l.get(\"unknown_cause\")")" = True ]' 'a service that does not answer fails net.7 without proxy or VPN as unknown cause'
R=$(HTTPS_PROXY=http://proxy.example:3128 STUB_IF=eth0 STUB_SVC=none run "$PI" network)
check '[ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-proxy-vpn ]' 'a service that does not answer behind a proxy gives net-proxy-vpn'

echo "Network ladder: proxy and login page, weak signal"
R=$(HTTPS_PROXY=http://proxy.example:3128 STUB_IF=wlan0 STUB_PROBE=portal run "$PN" network)
check '[ "$(step_status "$R/results.json" net.6)" = warn ] && [ "$(ladder_field "$R/results.json" network "l.get(\"cause\")")" = None ]' 'login page behind a proxy is a warning, not the captive portal pattern'
R=$(STUB_IF=wlan0 STUB_SIGNAL=30 run "$PN" network)
check '[ "$(step_status "$R/results.json" net.2)" = warn ] && ladder_field "$R/results.json" network "[s for s in l[\"steps\"] if s[\"id\"]==\"net.2\"][0][\"raw\"]" | grep -q "SSID Cafe:Net"' 'weak Wi-Fi signal warns in net.2 and names the network'

echo "Network ladder: earlier hints and the timeline"
R=$(STUB_IF=wlan0 STUB_IP=192.168.1.50/24 STUB_GW=192.168.1.1 STUB_METHOD=manual STUB_PROBE=none run "$PN" network)
check 'ladder_field "$R/results.json" network "[s for s in l[\"steps\"] if s[\"id\"]==\"net.6\"][0][\"text\"]" | grep -q "May be related: Fixed IP address on Wi-Fi"' 'a fixed Wi-Fi address before an unknown failure is named as "may be related"'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert \"Valid IP address\" in d[\"most_likely_cause\"]" "$R/results.json"' 'the warning step stays among the likely causes next to the unknown cause'
R=$(STUB_IF=eth0 STUB_PROBE=none run "$PK" network)
check 'ladder_field "$R/results.json" network "l[\"related\"]" | grep -q examplepkg' 'a package installed 1 day ago is listed as related'
check '! ladder_field "$R/results.json" network "l[\"related\"]" | grep -q otherpkg' 'a package with nothing to do with the network is not listed as related'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); f=[x for x in d[\"findings\"] if x[\"title\"].startswith(\"Unknown cause\")][0]; assert \"May be related: examplepkg\" in f[\"text\"] and \"caused\" not in f[\"text\"]" "$R/results.json"' 'the cause finding says "May be related", never "caused"'
check 'python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1])), json.load(open(sys.argv[2])))" "$R/results.json" "$ROOT/docs/results.schema.json" 2>/dev/null || ! python3 -c "import jsonschema" 2>/dev/null' 'results.json validates against docs/results.schema.json'

echo "Network ladder: Wi-Fi turned off"
# link state comes from /sys/class/net, which PATH cannot stub: a fake copy where eth0 has no carrier (no cable)
mkdir -p "$TMP/sys/eth0" "$TMP/rfstub"; echo 0 > "$TMP/sys/eth0/carrier"
cat > "$TMP/rfstub/rfkill" <<'STUB'
#!/bin/bash
[ "$2" = wifi ] || exit 0
printf '0: phy0: Wireless LAN\n\tSoft blocked: %s\n\tHard blocked: %s\n' "$([ "${STUB_RFKILL:-}" = soft ] && echo yes || echo no)" "$([ "${STUB_RFKILL:-}" = hard ] && echo yes || echo no)"
STUB
chmod +x "$TMP/rfstub/rfkill"
R=$(DUBAR_NETSYS="$TMP/sys" STUB_IF=eth0 STUB_WIFIRADIO=disabled run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.2 ] && [ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-wifi-off ]' 'no cable and the Wi-Fi radio off: net.2 fails with net-wifi-off'
check 'ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"fix\")" | grep -q "nmcli radio wifi on"' 'wifi off: the fix says how to turn Wi-Fi on'
R=$(DUBAR_NETSYS="$TMP/sys" STUB_IF=eth0 STUB_RFKILL=hard run "$TMP/rfstub:$PN" network)
check '[ "$(ladder_field "$R/results.json" network "(l.get(\"cause\") or {}).get(\"pattern\")")" = net-wifi-off ] && ladder_field "$R/results.json" network "l[\"cause\"][\"text\"]" | grep -q "hard blocked"' 'wifi off: rfkill hard block names the switch or key'
R=$(DUBAR_NETSYS="$TMP/sys" STUB_IF=eth0 run "$TMP/rfstub:$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.2 ] && [ "$(ladder_field "$R/results.json" network "l.get(\"cause\")")" = None ]' 'no cable with Wi-Fi on: net.2 fails without blaming Wi-Fi'
R=$(DUBAR_NETSYS="$TMP/sys" STUB_IF=eth0 STUB_WIFIRADIO=disabled run "$PN" --lang sv network)
check 'ladder_field "$R/results.json" network "l[\"cause\"][\"title\"]" | grep -q "Wi-Fi är avstängt"' 'wifi off: Swedish cause title'

echo "Report sections: ladders, May be related, Not checked"
R=$(STUB_IF=wlan0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PK" network)
check 'grep -q "Troubleshooting ladders" "$R/report.html" && grep -q "May be related" "$R/report.html" && grep -q "<h2>Not checked</h2>" "$R/report.html" && ! grep -q "caused" "$R/report.html"' 'report: ladder section, related and not_checked are in report.html'
check 'grep -q "Not tested (step above failed)" "$R/report.html" && grep -q "&larr;" "$R/report.html"' 'report: not_tested steps and the arrow to the cause are shown'
check '[ "$(awk "/Troubleshooting ladders/{exit} {print}" "$R/report.html" | grep -o "May be related" | wc -l | tr -d " ")" = 1 ]' 'report: the related line is shown once under the cause card'
check 'grep -q "fails at net\.3" "$R/summary.txt" && grep -q "^Not checked: [0-9]" "$R/summary.txt"' 'report: summary.txt has "fails at net.3" and the Not checked count'
check 'awk "/Most likely cause/{a=NR} /Troubleshooting ladders/{b=NR} /All checks/{c=NR} /About this computer/{d=NR} /<h2>Not checked/{e=NR} END{exit (a<b && b<c && d<e)?0:1}" "$R/report.html"' 'report: section order is cause, ladders ... About this computer, Not checked'
R=$(STUB_IF=wlan0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PK" --lang sv network)
check 'grep -q "Felsökningsstegar" "$R/rapport.html" && grep -q "Kan hänga ihop" "$R/rapport.html" && grep -q "<h2>Inte kontrollerat</h2>" "$R/rapport.html" && ! grep -q "orsakade" "$R/rapport.html"' 'rapport: stegar, kan hänga ihop och inte kontrollerat finns i rapport.html'
check 'grep -q "Inte testat (steget ovanför fallerade)" "$R/rapport.html" && grep -q "fel i net\.3" "$R/sammanfattning.txt" && grep -q "^Inte kontrollerat: [0-9]" "$R/sammanfattning.txt"' 'rapport: sammanfattning.txt har stegen och antalet'
R=$(run "$P" audio)
check 'grep -q "Everything was checked\." "$R/report.html" && ! grep -q "Troubleshooting ladders" "$R/report.html"' 'report: empty Not checked says Everything was checked, no ladder section without ladders'

echo "Identity ladder"
R=$(STUB_IF=eth0 STUB_CLOCK_OFFSET='10 minutes ago' run "$PN" signin)
check '[ "$(ladder_field "$R/results.json" identity "l.get(\"failed_at\")")" = id.5 ] && [ "$(ladder_field "$R/results.json" identity "(l.get(\"cause\") or {}).get(\"pattern\")")" = idm-clock-skew ]' 'identity: clock 10 min off fails at id.5 with idm-clock-skew'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"most_likely_cause\"][0]==[x for x in d[\"ladders\"] if x[\"id\"]==\"identity\"][0][\"cause\"][\"title\"]" "$R/results.json"' 'identity: the clock cause is first among the likely causes'
R=$(STUB_IF=eth0 run "$PN" signin)
check '[ "$(ladder_field "$R/results.json" identity "\",\".join(s[\"status\"] for s in l[\"steps\"])")" = "ok,n/a,n/a,not_checked,not_checked" ]' 'identity: unmanaged local computer gives ok, n/a, n/a, not_checked, not_checked'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert not any(n[\"what\"].startswith(\"Compliance\") for n in d[\"not_checked\"])" "$R/results.json"' 'identity: no compliance entry in not_checked without management'
R=$(STUB_IF=eth0 run "$PI" signin)
check '[ "$(ladder_field "$R/results.json" identity "l[\"steps\"][2][\"status\"]")" = ok ] && python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert any(n[\"what\"].startswith(\"Compliance\") and n[\"reason\"]==\"cloud\" for n in d[\"not_checked\"])" "$R/results.json"' 'identity: managed computer passes id.3 and lists compliance in not_checked with reason cloud'

echo "Security hardening (1.3.1)"
R=$(STUB_IF=wlan0 STUB_SIGNAL=30 STUB_SSID=$'Evil\036Net\037X' run "$PN" network)
check 'python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1])), json.load(open(sys.argv[2])))" "$R/results.json" "$ROOT/docs/results.schema.json" 2>/dev/null || ! python3 -c "import jsonschema" 2>/dev/null' 'an SSID with field separators still gives valid results.json'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); f=[x for x in d[\"findings\"] if \"Evil\" in x[\"text\"]]; assert f and all(\"Evil Net X. Causes\" in x[\"text\"] and x[\"weight\"]==8 for x in f), f" "$R/results.json"' 'an SSID with field separators does not cut the text or shift the fields'
R=$(STUB_IF=eth0 run "$PK" network)
check 'grep -q "^\"[^\"]*\";\"[^\"]*\";\"'"'"'=HYPERLINK" "$R/logs/timeline.csv"' 'timeline.csv: fields are quoted and a formula gets a leading apostrophe'
check '! grep -q "^[^\"]" "$R/logs/results.csv"' 'results.csv: every field is quoted'
mkdir -p "$TMP/evil"
printf '#!/bin/bash\ntouch "%s"\nexec /usr/bin/awk "$@"\n' "$TMP/evil-ran" > "$TMP/evil/awk"
printf '#!/bin/bash\ntouch "%s"\n' "$TMP/opened" > "$TMP/evil/xdg-open"
chmod +x "$TMP/evil/awk" "$TMP/evil/xdg-open"
# runs dubar.sh as root: directly when the tests run as root, otherwise through passwordless sudo (GitHub runners)
as_root() { if [ "$(id -u)" = 0 ]; then env "$@"; elif sudo -n true 2>/dev/null; then sudo -n env "$@"; else return 99; fi; }
rm -rf "$ROOT/reports"
as_root SUDO_USER="$(id -un | sed 's/^root$/nobody/')" PATH="$TMP/evil:$PATH" NO_OPEN=1 bash "$ROOT/mac-linux/dubar.sh" --lang en signin > "$TMP/out.txt" 2>&1; rc=$?
if [ $rc = 99 ]; then echo "  skip sudo checks (not root and no passwordless sudo)"
else
  check '[ ! -e "$TMP/evil-ran" ]' 'under sudo a program earlier in the caller'"'"'s PATH is not run'
  RD=$(find "$ROOT/reports" -mindepth 1 -maxdepth 1 -type d ! -name _history | head -1)
  WANT=$(id -un | sed 's/^root$/nobody/')
  check '[ "$(ls -ld "$RD/report.html" | awk "{print \$3}")" = "$WANT" ]' 'under sudo the report belongs to the person who ran sudo'
  check '[ "$(ls -ld "$RD/report.html" | cut -c5-10)" = "------" ]' 'the report is readable by its owner only'
  rm -f "$TMP/opened"; as_root -u SUDO_USER PATH="$TMP/evil:$PATH" bash "$ROOT/mac-linux/dubar.sh" --lang en signin > "$TMP/out.txt" 2>&1; sleep 1
  check '[ ! -e "$TMP/opened" ] && grep -q "not opened automatically" "$TMP/out.txt"' 'as root the browser is not started'
  as_root rm -rf "$ROOT/reports"
fi
rm -rf "$ROOT/reports"; mkdir -p "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$ROOT/reports"
HOME="$TMP/home" NO_OPEN=1 bash "$ROOT/mac-linux/dubar.sh" --lang en signin > "$TMP/out.txt" 2>&1
check '[ -z "$(ls -A "$TMP/elsewhere")" ] && [ -d "$TMP/home/Dubar-reports" ]' 'a link in place of reports/ is not followed; the report goes to the home folder'
rm -f "$ROOT/reports"

echo "Checks adapted to the kind of computer (1.4) - this test machine is a desktop (no battery)"
R=$(run "$PN" office)
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); f=[x for x in d[\"findings\"] if x[\"title\"]==\"Camera found\"][0]; assert d[\"detected\"][\"device\"]==\"desktop\" and f[\"status\"]==\"Info\" and f[\"not_applicable\"] and f[\"applies_to\"]==\"laptop\" and f[\"text\"].startswith(\"(A desktop computer has no camera\"), f" "$R/results.json"' 'desktop: no camera is Info with a note about webcams'
R=$(run "$PN" camera)
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); f=[x for x in d[\"findings\"] if x[\"title\"]==\"Camera found\"][0]; assert f[\"status\"]==\"Warning\" and f[\"text\"].startswith(\"(A desktop\"), f" "$R/results.json"' 'desktop with symptom camera: no camera stays a warning, with the note'
check 'python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1])), json.load(open(sys.argv[2])))" "$R/results.json" "$ROOT/docs/results.schema.json" 2>/dev/null || ! python3 -c "import jsonschema" 2>/dev/null' 'results.json with applies_to validates against docs/results.schema.json'
mkdir -p "$TMP/lpstub"; printf '#!/bin/bash\necho "lpstat: No destinations added."\n' > "$TMP/lpstub/lpstat"; chmod +x "$TMP/lpstub/lpstat"
R=$(run "$TMP/lpstub:$PN" printer)
check '[ "$(status "$R" "Installed printers")" = Error ]' 'no printers with symptom printer: Error'
R=$(run "$TMP/lpstub:$PN" all)
check '[ "$(status "$R" "Installed printers")" = Info ]' 'no printers when printing is not the problem: Info'
check 'grep -q "Desktop computer" "$R/report.html"' 'the report names the kind of computer'
echo "macOS parsing of boot time and battery (sample output fed to the script's own lines)"
# shellcheck disable=SC2329  # called by the line from dubar.sh that is eval'd below
sysctl() { echo '{ sec = 1794890000, usec = 79080 } Mon Nov 17 08:53:20 2026'; }
eval "$(grep -m1 'BOOT=$(sysctl -n kern.boottime' "$ROOT/mac-linux/dubar.sh")"
check '[ "$BOOT" = 1794890000 ]' 'macOS boot time is read from sec, not from usec'
unset -f sysctl
# shellcheck disable=SC2329  # called by the line from dubar.sh that is eval'd below
ioreg() { printf '%s\n' '+-o AppleSmartBattery  <class AppleSmartBattery>' '    {' '      "BatteryData" = {"DesignCapacity"=6000}' '      "AppleRawMaxCapacity" = 3888' '      "DesignCapacity" = 5088' '    }'; }
MAX=""; eval "$(sed -n '/Intel Macs don.t show "Maximum Capacity"/,/^    fi$/p' "$ROOT/mac-linux/dubar.sh")"
check '[ "$MAX" = 76 ]' 'Intel Mac: battery capacity is worked out from AppleRawMaxCapacity / DesignCapacity (76 %)'
unset -f ioreg
PW=$'      Cycle Count: 285\n      Condition: Normal\n      Maximum Capacity: 87 %'
eval "$(grep -m1 'MAX=$(echo "$PW" | awk' "$ROOT/mac-linux/dubar.sh" | sed 's/^ *//')"
check '[ "$MAX" = 87 ] && [ "$CYC" = 285 ]' 'macOS: "Maximum Capacity: 87 %" (with a space, newer macOS) is read as 87'
PW=$'      Maximum Capacity: 87\xc2\xa0%'
eval "$(grep -m1 'MAX=$(echo "$PW" | awk' "$ROOT/mac-linux/dubar.sh" | sed 's/^ *//')"
check '[ "$MAX" = 87 ]' 'macOS 26: "Maximum Capacity: 87<no-break space>%" is read as 87'

echo "Anonymized report (1.5)"
# A made-up computer: host name and user name come from stubs, the IP addresses from the ip stub (10.0.0.20, gateway 10.0.0.1)
mkdir -p "$TMP/idstub"
printf '#!/bin/bash\necho TESTBOX-LIN7\n' > "$TMP/idstub/hostname"
printf '#!/bin/bash\ncase "$1" in -un) echo testuser7;; *) exec /usr/bin/id "$@";; esac\n' > "$TMP/idstub/id"
chmod +x "$TMP/idstub"/*
R=$(run "$TMP/idstub:$PN" --anonymize --lang en network)
CODE=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['computer'])" "$R/results.json")
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"anonymized\"] is True and d[\"computer\"].startswith(\"pc-\"), d[\"computer\"]" "$R/results.json"' "anonymized: results.json has anonymized=true and a code ($CODE)"
check 'case "$(basename "$R")" in "${CODE}_"*) true;; *) false;; esac && ls "$ROOT/reports/${CODE}_"*.zip "$ROOT/reports/${CODE}_"*.tar.gz 2>/dev/null | grep -q .' 'anonymized: folder and archive are named after the code'
LEAKS=$(grep -rIoE --exclude=.anon-key 'TESTBOX-LIN7|testuser7|10\.0\.0\.(20|1)\b' "$ROOT/reports" | sort -u | head -5 | tr '\n' ' ')
check '[ -z "$LEAKS" ]' "anonymized: no host name, user name or IP address left in any file ($LEAKS)"
check 'grep -qE "lan-([0-9a-f]{6})[.]20" "$R/results.json" && grep -qE "lan-$(grep -oE "lan-[0-9a-f]{6}[.]20" "$R/results.json" | head -1 | cut -c5-10)[.]1\b" "$R/results.json"' 'anonymized: IP and gateway keep their last number and share the network code'
check '! ls -d "${TMPDIR:-/tmp}"/dubar-anon.* >/dev/null 2>&1' 'anonymized: the private build folder is removed'
R=$(run "$PN" --lang en signin)
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert d[\"anonymized\"] is False and not d[\"computer\"].startswith(\"pc-\")" "$R/results.json"' 'not anonymized: anonymized=false and the real name'

echo "Started the wrong way, on an old copy (1.5)"
rm -rf "$ROOT/reports"
PATH="$PN" NO_OPEN=1 sh "$ROOT/mac-linux/dubar.sh" --lang en signin > "$TMP/out.txt" 2>&1
check 'grep -q "Done:" "$TMP/out.txt"' 'started with sh (dash): runs again with bash and finishes'
mkdir -p "$TMP/old/mac-linux"; sed 's/^TOOL_DATE="[0-9-]*"/TOOL_DATE="2020-01-01"/' "$ROOT/mac-linux/dubar.sh" > "$TMP/old/mac-linux/dubar.sh"
PATH="$PN" NO_OPEN=1 bash "$TMP/old/mac-linux/dubar.sh" --lang en signin > "$TMP/out.txt" 2>&1
check 'python3 -c "import json,glob,sys; d=json.load(open(glob.glob(sys.argv[1])[0])); assert any(f[\"title\"]==\"This D.U.B.A.R. is old\" for f in d[\"findings\"])" "$TMP/old/reports/*/results.json"' 'a copy older than a year says so in the report'
R=$(run "$PN" --lang en signin)
check '[ "$(status "$R" "This D.U.B.A.R. is old")" = MISSING ]' 'a new copy says nothing about its age'

echo "Speed (1.5): text helpers without programs, system_profiler in parallel"
eval "$(sed -n '/^shopt -u patsub/p;/^esc() /p;/^hesc() /p;/^e() /p;/^ol() /p;/^oneline() /p' "$ROOT/mac-linux/dubar.sh")"
SAME=1
for t in 'a & b < c > d "q" '"'"'s' '&amp; already' 'Åsa <script>x</script>' $'tab\there' $'two\nlines' $'fs\036us\037end' '' '&&<<>>""'; do
  [ "$(e "$t")" = "$(printf '%s' "$t" | esc)" ] && [ "$(oneline "$t")" = "$(printf '%s' "$t" | tr '\n\t\036\037' '    ')" ] || SAME=0
done
check '[ $SAME = 1 ]' 'HTML escaping and one-line text in bash give exactly what sed and tr gave'
eval "$(sed -n '/^sp_start()/,/^}/p;/^sp()/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
mkdir -p "$TMP/spstub" "$TMP/splog"; printf '#!/bin/bash\nsleep 1; echo "data for $1"\n' > "$TMP/spstub/system_profiler"; chmod +x "$TMP/spstub/system_profiler"
SPS=$(date +%s)
SPOUT=$(OS=Darwin; LOG="$TMP/splog"; PATH="$TMP/spstub:$PATH"; sp_start SPA SPB SPC; a=$(sp SPA); b=$(sp SPB); c=$(sp SPC); echo "$a|$b|$c")
SPT_SEC=$(( $(date +%s) - SPS ))
check '[ "$SPOUT" = "data for SPA|data for SPB|data for SPC" ] && [ "$SPT_SEC" -le 2 ]' "three system_profiler reads of 1 s each run at the same time ($SPT_SEC s) and each is complete"

echo "Known bugs (docs/known-bugs.md) in a full report from this script"
R=$(run "$PN" all)
check 'python3 "$ROOT/tests/check-reports.py" "$R/results.json" >/dev/null' 'tests/check-reports.py finds no known bug in a full report'

echo "Network ladder: a cable that was just pulled leaves a linkdown route behind (1.4.1)"
R=$(STUB_IF=eth0 STUB_ROUTE2='default via 10.9.0.1 dev eth1 proto dhcp metric 5 linkdown' run "$PN" network)
check 'ladder_field "$R/results.json" network "[s for s in l[\"steps\"] if s[\"id\"]==\"net.1\"][0][\"raw\"].replace(chr(10), \" \")" | grep -q "Judged: eth0"' 'a linkdown route with a lower metric is not judged; the adapter with a link is'

echo "macOS default route parsing (sample output fed to the parsing functions)"
eval "$(sed -n '/^route_get_parse()/p;/^is_vpn_if()/p;/^netstat_parse()/,/^}/p;/^darwin_routes()/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
RG_WIFI=$'   route to: default\ndestination: default\n       mask: default\n    gateway: 192.168.1.1\n  interface: en0\n      flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>'
RG_VPN=$'   route to: default\ndestination: default\n       mask: default\n    gateway: 10.8.0.1\n  interface: utun4\n      flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>'
NS_NEW=$'Routing tables\n\nInternet:\nDestination        Gateway            Flags               Netif Expire\ndefault            10.8.0.1           UGScg              utun4\ndefault            192.168.1.1        UGScIg               en1\ndefault            192.168.2.1        UGScg                en0\n10.8/24            link#20            UCS                utun4'
NS_OLD=$'Routing tables\n\nInternet:\nDestination        Gateway            Flags        Refs      Use   Netif Expire\ndefault            192.168.1.1        UGSc           93        0     en0\ndefault            192.168.5.1        UGScI           2        0     en1'
check '[ "$(printf "%s\n" "$RG_WIFI" | route_get_parse)" = "0|en0|192.168.1.1" ]' 'route -n get default gives the primary interface and gateway'
check '[ "$(printf "%s\n" "$NS_OLD" | netstat_parse | head -1)" = "0|en0|192.168.1.1" ]' 'old netstat (Refs/Use columns): Netif is found from the header, not "93"'
check '[ "$(printf "%s\n" "$NS_OLD" | netstat_parse | sed -n 2p)" = "1|en1|192.168.5.1" ]' 'a scoped default (flag I) is marked as secondary'
check '[ "$(darwin_routes "$(printf "%s\n" "$RG_WIFI" | route_get_parse)" "$(printf "%s\n" "$NS_NEW" | netstat_parse)" | head -1)" = "0|en0|192.168.1.1" ]' 'the primary adapter comes from route -n get, not from list order'
check '[ "$(darwin_routes "$(printf "%s\n" "$RG_VPN" | route_get_parse)" "$(printf "%s\n" "$NS_NEW" | netstat_parse)" | grep -c "^0|")" = 2 ] && darwin_routes "$(printf "%s\n" "$RG_VPN" | route_get_parse)" "$(printf "%s\n" "$NS_NEW" | netstat_parse)" | grep -q "^0|en0|192.168.2.1$"' 'under a VPN the first netstat default without flag I is the physical adapter (en0, not the scoped en1)'


echo "macOS support (1.5) - the script's own function with sample versions"
JLANG=en; eval "$(sed -n '/^L() /p;/^MAC_SUPPORTED=/p;/^MAC_TABLE_DATE=/p;/^mac_os_support()/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
# shellcheck disable=SC2329  # called by mac_os_support
add() { printf '%s|%s|%s|%s\n' "$1" "$3" "$4" "$5"; }
check 'mac_os_support 26.7.3 arm64 | grep -q "^OK|macOS support|macOS 26.7.3 still gets"' 'macOS 26 on Apple silicon: supported'
check 'mac_os_support 14.7.4 arm64 | grep -q "^Warning|macOS support|macOS 14.7.4 no longer gets.*|Apple menu > System Settings"' 'macOS 14 Sonoma: no longer supported, fix is Software Update'
check 'mac_os_support 10.15.7 x86_64 | grep -q "^Warning|.*Intel Mac"' 'macOS 10.15 on an Intel Mac: warning that names the Intel limit'
check 'mac_os_support 15.8.3 x86_64 | grep -q "^OK|.*Intel Mac"' 'macOS 15 on an Intel Mac: supported, with the note that Tahoe is the last for Intel'
check 'mac_os_support 30.1 arm64 | grep -q "^Info|"' 'a macOS newer than the list is Info, not a warning'
check '[ "$(JLANG=sv mac_os_support 13.6 arm64 | cut -d"|" -f1,2)" = "Warning|macOS-support" ]' 'Swedish: macOS-support'
check '[ "$(MAC_NOW_YM=2029-01 mac_os_support 27.1 arm64 | cut -d"|" -f1)" = Info ] && MAC_NOW_YM=2029-01 mac_os_support 27.1 arm64 | grep -q "list of supported versions is from"' 'the list of macOS versions older than 18 months: Info that says so'

echo "macOS 27: printer drivers built only for Intel (Rosetta removed) - fake PPDs and the real file command"
eval "$(sed -n '/^intel_print_filters()/,/^}/p;/^mac_print_rosetta()/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
# shellcheck disable=SC2329  # called by mac_print_rosetta
add() { printf '%s|%s|%s|%s|%s\n' "$1" "$3" "$4" "$5" "$6"; }
mkdir -p "$TMP/ppd" "$TMP/filt"
printf '*PPD-Adobe: "4.3"\r\n*cupsFilter2: "application/vnd.cups-raster application/vnd.cups-pdf 0 rastertobrother"\r\n' > "$TMP/ppd/Brother_Old.ppd"
printf '*cupsFilter: "application/vnd.cups-raster 0 rastertonew"\n' > "$TMP/ppd/New_Printer.ppd"
printf '*cupsFilter: "application/vnd.cups-raster 0 rastertoscript"\n' > "$TMP/ppd/Script_Printer.ppd"
: > "$TMP/filt/rastertobrother"; : > "$TMP/filt/rastertonew"; printf '#!/bin/sh\n' > "$TMP/filt/rastertoscript"
# shellcheck disable=SC2329  # called by intel_print_filters
file() { case "$2" in *rastertobrother) echo "Mach-O 64-bit executable x86_64";; *rastertonew) echo "Mach-O universal binary with 2 architectures: [x86_64:Mach-O 64-bit executable x86_64] [arm64]";; *) command file "$@";; esac; }
check '[ "$(intel_print_filters "$TMP/ppd" "$TMP/filt")" = "Brother_Old: rastertobrother" ]' 'only the Intel-only driver program is found (universal binaries and scripts are fine, CRLF PPD is read)'
check 'mac_print_rosetta 27 arm64 0 "$TMP/ppd" "$TMP/filt" | grep -q "^Error|Printer driver needs Rosetta|.*Brother_Old"' 'macOS 27 without Rosetta: Error that names the printer'
check 'mac_print_rosetta 26 arm64 1 "$TMP/ppd" "$TMP/filt" | grep -q "^Info|Printer driver needs Rosetta|.*macOS 28"' 'with Rosetta: Info that it stops with macOS 28'
check '[ -z "$(mac_print_rosetta 26 x86_64 0 "$TMP/ppd" "$TMP/filt")" ]' 'Intel Mac: no finding (the driver runs natively)'
unset -f file
unset -f add

echo "Muted sound (1.6.1): an Error only when sound was the symptom"
R=$(run "$P2" keys)
check '[ "$(status "$R" "Sound is muted")" = Warning ] && ! grep -q "Sound is muted" "$R/summary.txt"' 'muted sound with the symptom keys: Warning, not among the likely causes'
R=$(run "$P2" office)
check '[ "$(status "$R" "Sound is muted")" = Error ]' 'muted sound with the symptom office (tagged audio): still an Error'
R=$(run "$P2" audio,network)
check '[ "$(status "$R" "Sound is muted")" = Error ]' 'muted sound with audio among several symptoms: an Error'
R=$(run "$P2" all)
check '[ "$(status "$R" "Sound is muted")" = Warning ]' 'muted sound in a full check: Warning'

echo "macOS network (1.6.1): the T2/iBridge link is never the judged adapter - mocked ifconfig, no default route"
mkdir -p "$TMP/macnet"
# Intel MacBook Pro 15,4 with USB-Ethernet straight to another box: en4 = iBridge (active, no IPv4), en6 = the adapter (169.254)
IFC_EN0=$'en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500\n\tether 3c:22:fb:00:00:01\n\tstatus: inactive'
IFC_EN4=$'en4: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 16000\n\tether ac:de:48:00:11:22\n\tinet6 fe80::aede:48ff:fe00:1122%en4 prefixlen 64 scopeid 0x8\n\tstatus: active'
IFC_EN6=$'en6: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500\n\tether 00:e0:4c:68:00:01\n\tinet 169.254.127.15 netmask 0xffff0000 broadcast 169.254.255.255\n\tstatus: active'
# shellcheck disable=SC2329  # the stubs inside are called by the extracted net_state and net_ladder
mac_net_run() {   # prints "NS_IF|NS_IP|<net.3 status and text>|others"
  (
    OS=Darwin; JLANG=en; LOG="$TMP/macnet"; DET_CLOUD=""; DIRECT_CABLE=${1:-0}; STEPLOG="$TMP/macnet/steps"; : > "$STEPLOG"
    eval "$(sed -n '/^L() {/p;/^have() {/p;/^run_to() {/,/^}/p;/^ip_to_int() {/,/^}/p;/^same_subnet() {/,/^}/p;/^mask_to_prefix() {/,/^}/p;/^route_get_parse() {/p;/^netstat_parse() {/,/^}/p;/^darwin_routes() {/,/^}/p;/^net_routes() {/,/^}/p;/^is_ibridge() {/p;/^is_vpn_if() {/p;/^ipv4_of() {/,/^}/p;/^gw_mac() {/,/^}/p;/^sys_flag() {/p;/^net_state() {/,/^}/p;/^wifi_off_cause() {/,/^}/p;/^net_ladder() {/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
    ifconfig() { case "${1:-}" in -l) echo "lo0 gif0 stf0 en0 en1 en4 en6 bridge0 awdl0";; en0) printf '%s\n' "$IFC_EN0";; en4) printf '%s\n' "$IFC_EN4";; en6) printf '%s\n' "$IFC_EN6";; *) :;; esac; }
    ipconfig() { [ "$1" = getifaddr ] && [ "$2" = en6 ] && { echo 169.254.127.15; return 0; }; return 1; }
    route() { return 1; }; netstat() { :; }; networksetup() { :; }; scutil() { :; }; sp() { :; }
    ladder_new() { :; }; ladder_done() { :; }; cause_set() { echo "cause $2" >> "$STEPLOG"; }; cause_has() { return 1; }; step_append() { :; }; not_checked() { :; }
    step_set() { printf '%s|%s|%s|%s\n' "$2" "$3" "$5" "$6" >> "$STEPLOG"; }
    net_state; net_ladder
    printf '%s|%s|%s\n' "$NS_IF" "$NS_IP" "$(grep '^net.3|' "$STEPLOG")"
  )
}
MN=$(mac_net_run)
check '[ "${MN%%|*}" = en6 ]' 'iBridge en4 (active, first) is skipped: the adapter judged is en6'
check 'case "$MN" in *"|169.254.127.15|net.3|fail|"*) true;; *) false;; esac && ! printf "%s" "$MN" | grep -q "no IPv4"' 'net.3 sees 169.254.127.15, not "The adapter has no IPv4 address"'
check '! grep -q "en4 (" "$TMP/macnet/steps" && grep -q "Skipped (Apple T2/iBridge link, not a network adapter): en4" "$TMP/macnet/steps"' 'the iBridge link is not listed among the other adapters, only as skipped'
IFC_EN6_NOIP=${IFC_EN6/inet 169.254.127.15 netmask 0xffff0000 broadcast 169.254.255.255/}; IFC_EN6=$IFC_EN6_NOIP
MN=$(mac_net_run)
check '[ "${MN%%|*}" = en6 ]' 'iBridge skipped also when the real adapter has no address yet (falls back to the first active non-iBridge adapter)'
IFC_EN4=${IFC_EN4/ac:de:48:00:11:22/aa:bb:cc:00:11:22}; IFC_EN6=$'en6: flags=8863<UP> mtu 1500\n\tether 00:e0:4c:68:00:01\n\tstatus: inactive'
MN=$(mac_net_run)
check '[ "${MN%%|*}" = en4 ]' 'old behaviour kept: an active en* without the iBridge address and without IPv4 is still chosen'

echo "Direct cable (--direct-cable, DUBAR_DIRECT_CABLE=1): 169.254, no DHCP, no gateway, no internet are expected"
DCNOTE='(Direct cable to D.A.G.A.G.: no DHCP or internet is expected.)'
nfind() { python3 -c "
import json,sys
d=json.load(open(sys.argv[1]))
print(sum(1 for f in d['findings'] if f['area']=='Network' and f['status'] in ('Error','Warning')))" "$1/results.json"; }
# exit code 0-1, or 2 only when every Error is outside Network (the test machine itself may have a real Error, e.g. a full disk)
dc_exit_ok() { local e; e=$(cat "$TMP/exit.txt"); [ "$e" -le 1 ] && return 0; [ "$e" = 2 ] || return 1
  python3 -c "
import json,sys
d=json.load(open(sys.argv[1])); e=[f for f in d['findings'] if f['status']=='Error']
print('  note: Error outside the network on this machine:', [f['area']+': '+f['title'] for f in e], file=sys.stderr)
sys.exit(0 if e and all(f['area']!='Network' for f in e) else 1)" "$1/results.json"; }
R=$(STUB_IF=eth0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" --direct-cable network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.3 ] && [ "$(step_status "$R/results.json" net.3)" = fail ]' 'direct cable + APIPA: the ladder still shows net.3 failing'
check '[ "$(nfind "$R")" = 0 ] && dc_exit_ok "$R"' 'direct cable + APIPA: no network Error or Warning, exit code 0 or 1 (2 only for an Error outside the network on the test machine)'
check 'python3 -c "
import json,sys
d=json.load(open(sys.argv[1])); n=[f for f in d[\"findings\"] if f[\"area\"]==\"Network\" and f[\"title\"]!=\"Proxy or VPN\"]
assert len(n)>=2 and all(f[\"status\"]==\"Info\" and f[\"text\"].startswith(sys.argv[2]) for f in n), n" "$R/results.json" "$DCNOTE"' 'direct cable + APIPA: the ladder findings are Info and start with the direct-cable note'
check 'python3 -c "
import json,sys
d=json.load(open(sys.argv[1])); net={f[\"title\"] for f in d[\"findings\"] if f[\"area\"]==\"Network\"}
c=[x for x in d[\"most_likely_cause\"] if x in net or x.startswith(\"Unknown cause\")]
assert not c, c" "$R/results.json"' 'direct cable + APIPA: no network finding among the most likely causes (a full disk on the test machine may still be one)'
R=$(DUBAR_DIRECT_CABLE=1 STUB_IF=eth0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" network)
check '[ "$(nfind "$R")" = 0 ] && dc_exit_ok "$R"' 'DUBAR_DIRECT_CABLE=1 works like --direct-cable'
R=$(STUB_IF=eth0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" --direct-cable --lang sv network)
check 'grep -q "Direktkabel till D.A.G.A.G.: ingen DHCP eller internet är väntat" "$R/results.json" && ! grep -q "$DCNOTE" "$R/results.json"' 'direct cable (sv): the note is Swedish'
R=$(STUB_IF=eth0 STUB_NOGW=1 STUB_IP=10.0.0.20/24 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" --direct-cable network)
check '[ "$(nfind "$R")" = 0 ] && dc_exit_ok "$R"' 'direct cable + an address but no gateway: Info, no Error'
R=$(STUB_IF=eth0 STUB_IP=10.0.0.20/24 STUB_DNS=none STUB_PROBE=none run "$PN" --direct-cable network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.5 ] && [ "$(cat "$TMP/exit.txt")" = 2 ]' 'direct cable with a normal address and gateway: a DNS failure is still an Error'
R=$(STUB_IF=eth0 STUB_IP=169.254.7.9/16 STUB_METHOD=auto STUB_PROBE=none STUB_DNS=none run "$PN" network)
check '[ "$(ladder_field "$R/results.json" network "l.get(\"failed_at\")")" = net.3 ] && [ "$(cat "$TMP/exit.txt")" = 2 ] && [ "$(nfind "$R")" -ge 1 ] && grep -q "No IP address from the network" "$R/summary.txt"' 'without --direct-cable an APIPA address is unchanged: Error, exit code 2, the cause in the summary'
bash "$ROOT/mac-linux/dubar.sh" --help 2>&1 | grep -q -- '--direct-cable'; check '[ $? = 0 ]' '--help names --direct-cable'

echo "macOS Firewall and FileVault texts (1.6.1): written in both languages, raw output only in the details"
# shellcheck disable=SC2329  # called by the extracted block
add() { printf '%s|%s|%s|%s|%s\n' "$1" "$3" "$4" "$5" "$6"; }
mac_sec() {   # LANG FV FW
  ( JLANG=$1; FV=$2; FW=$3
    eval "$(sed -n '/^    SEC_A=/,/^    esac/p;/^    case "\$FW" in/,/^    esac/p' "$ROOT/mac-linux/dubar.sh")" )
}
SEC=$(mac_sec en "FileVault is Off." "Firewall is disabled. (State = 0)")
check 'grep -q "^Warning|FileVault (disk encryption)|FileVault (disk encryption) is off\.|.*|FileVault is Off\.$" <<< "$SEC" && grep -q "^Warning|Firewall|The firewall is off\.|.*|Firewall is disabled\. (State = 0)$" <<< "$SEC"' 'off (en): proper text, raw output in the details'
SEC=$(mac_sec sv "FileVault is Off." "Firewall is disabled. (State = 0)")
check 'grep -q "FileVault (diskkryptering) är avstängt\." <<< "$SEC" && grep -q "Brandväggen är avstängd\." <<< "$SEC" && ! grep -q "|Firewall is disabled\. (State = 0)|" <<< "$SEC"' 'off (sv): Swedish text, no English command output as the text'
SEC=$(mac_sec en "FileVault is On." "Firewall is enabled. (State = 1)")
check 'grep -q "^OK|FileVault (disk encryption)|FileVault (disk encryption) is on\." <<< "$SEC" && grep -q "^OK|Firewall|The firewall is on\." <<< "$SEC"' 'on (en): OK with proper text'
SEC=$(mac_sec sv "FileVault is On." "Firewall is enabled. (State = 2)")
check 'grep -q "^OK|FileVault (diskkryptering)|FileVault (diskkryptering) är på\." <<< "$SEC" && grep -q "^OK|Brandvägg|Brandväggen är på\." <<< "$SEC"' 'on (sv): OK with proper text (State = 2, block all, counts as on)'
SEC=$(mac_sec en "" "")
check 'grep -q "^Info|FileVault (disk encryption)|The FileVault status could not be read" <<< "$SEC" && grep -q "^Info|Firewall|The firewall status could not be read" <<< "$SEC"' 'unreadable status: Info, not a warning'

echo "Hardware checks (1.6): memory, refresh rate, boot mode, hardware errors, BIOS age - Linux, with stubbed commands"
mkdir -p "$TMP/hwstub" "$TMP/dmi" "$TMP/edac/mc0"
cat > "$TMP/hwstub/dmidecode" <<'STUB'
#!/bin/bash
[ -n "${STUB_DMI_DENY:-}" ] && { echo "/dev/mem: Permission denied" >&2; exit 1; }
slot() { printf 'Handle 0x00%s, DMI type 17, 40 bytes\nMemory Device\n\tSize: %s\n\tLocator: %s\n\tBank Locator: %s\n\tType: DDR4\n\tSpeed: %s\n\tConfigured Memory Speed: %s\n\n' "$1" "$2" "$3" "$4" "$5" "$6"; }
echo "# dmidecode 3.5"; printf 'Handle 0x0010, DMI type 16, 23 bytes\nPhysical Memory Array\n\tLocation: System Board Or Motherboard\n\n'
case "${STUB_DMI:-xmp}" in
  xmp) slot 1 "8 GB" DIMM_A1 ChannelA "3200 MT/s" "2133 MT/s"; slot 2 "No Module Installed" DIMM_A2 ChannelA "Unknown" "Unknown"; slot 3 "8 GB" DIMM_B1 ChannelB "3200 MT/s" "2133 MT/s"; slot 4 "No Module Installed" DIMM_B2 ChannelB Unknown Unknown;;
  same) slot 1 "8 GB" DIMM_A1 "BANK 0" "3200 MT/s" "3200 MT/s"; slot 2 "8 GB" DIMM_A2 "BANK 1" "3200 MT/s" "3200 MT/s"; slot 3 "No Module Installed" DIMM_B1 "BANK 2" Unknown Unknown; slot 4 "No Module Installed" DIMM_B2 "BANK 3" Unknown Unknown;;
  good) slot 1 "8 GB" DIMM_A1 ChannelA "3200 MT/s" "3200 MT/s"; slot 2 "No Module Installed" DIMM_A2 ChannelA Unknown Unknown; slot 3 "8 GB" DIMM_B1 ChannelB "3200 MT/s" "3200 MT/s"; slot 4 "No Module Installed" DIMM_B2 ChannelB Unknown Unknown;;
  vague) slot 1 "8 GB" "Slot 1" "BANK 0" "3200 MT/s" "3200 MT/s"; slot 2 "8 GB" "Slot 2" "BANK 1" "3200 MT/s" "3200 MT/s";;
esac
STUB
cat > "$TMP/hwstub/xrandr" <<'STUB'
#!/bin/bash
echo "Screen 0: minimum 320 x 200, current 1920 x 1080, maximum 16384 x 16384"
case "${STUB_XR:-slow}" in
  slow) printf 'eDP-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis) 344mm x 193mm\n   1920x1080    144.00 +  60.00*   59.97  \n   1280x720     120.00   60.00  \nHDMI-1 disconnected (normal left inverted right x axis y axis)\n';;
  fast) printf 'eDP-1 connected primary 1920x1080+0+0 (normal left inverted right x axis y axis) 344mm x 193mm\n   1920x1080    144.00*+  60.00   59.97  \n';;
  only60) printf 'HDMI-1 connected 1920x1080+0+0 (normal left inverted right x axis y axis) 527mm x 296mm\n   1920x1080     60.00*+  50.00  \n   1280x720      120.00  \n';;
esac
STUB
printf '#!/bin/bash\n[ "$1" = -u ] && [ -n "${STUB_NONROOT:-}" ] && { echo 1000; exit 0; }\nexec /usr/bin/id "$@"\n' > "$TMP/hwstub/id"
printf '#!/bin/bash\necho /dev/sda2\n' > "$TMP/hwstub/findmnt"
printf '#!/bin/bash\nprintf "part \\ndisk gpt\\n"\n' > "$TMP/hwstub/lsblk"
printf '#!/bin/bash\n[ -n "${STUB_KLOG_DENY:-}" ] && exit 1\n[ -n "${STUB_KLOG:-}" ] && printf "%%s\\n" "$STUB_KLOG"\nexit 0\n' > "$TMP/hwstub/journalctl"
printf '#!/bin/bash\nexit 1\n' > "$TMP/hwstub/dmesg"
chmod +x "$TMP/hwstub"/*
PH="$TMP/hwstub:$PN"
echo "2019" > /dev/null; printf '07/11/2019\n' > "$TMP/dmi/bios_date"; printf 'F5\n' > "$TMP/dmi/bios_version"; printf 'Test Board\n' > "$TMP/dmi/product_name"
printf '0\n' > "$TMP/edac/mc0/ce_count"; printf '0\n' > "$TMP/edac/mc0/ue_count"
hw() { DUBAR_DMI="$TMP/dmi" DUBAR_EDAC="${DUBAR_EDAC:-$TMP/edac}" DUBAR_EFI="$TMP/efi-missing" DISPLAY=:0 run "$PH" "$@"; }

R=$(STUB_DMI=xmp hw --lang en display)
check '[ "$(status "$R" "Memory speed (XMP/EXPO)")" = Warning ] && grep -q "rated for 3200 MT/s but runs at 2133 MT/s" "$R/results.json"' 'RAM: configured 2133 against rated 3200 is a Warning'
check '[ "$(status "$R" "Memory channels")" = OK ]' 'RAM: one stick per channel is fine'
check '[ "$(status "$R" "Boot mode and partition table")" = Info ] && grep -q "legacy BIOS mode. The system disk uses GPT" "$R/results.json"' 'boot: legacy BIOS and GPT are reported as Info'
check '[ "$(status "$R" "Display refresh rate")" = Warning ] && grep -q "eDP-1 (60 Hz, can do 144 Hz)" "$R/results.json"' 'refresh: 60 Hz current with 144 Hz available is a Warning'
check '[ "$(status "$R" "BIOS/UEFI age")" = Info ] && grep -q "D.U.B.A.R. does not check online" "$R/results.json"' 'BIOS: a 2019 date is an Info tip'
check '[ "$(status "$R" "Hardware errors")" = OK ]' 'hardware errors: clean log is OK'
check 'python3 -c "import json,sys,jsonschema; jsonschema.validate(json.load(open(sys.argv[1])), json.load(open(sys.argv[2])))" "$R/results.json" "$ROOT/docs/results.schema.json" 2>/dev/null || ! python3 -c "import jsonschema" 2>/dev/null' 'hardware findings: results.json validates against the schema'
R=$(STUB_DMI=same hw display)
check '[ "$(status "$R" "Memory channels")" = Warning ] && [ "$(status "$R" "Memory speed (XMP/EXPO)")" = OK ]' 'RAM: two sticks in DIMM_A1 and DIMM_A2 with B empty is a Warning'
R=$(STUB_DMI=good hw display)
check '[ "$(status "$R" "Memory speed (XMP/EXPO)")" = OK ] && [ "$(status "$R" "Memory channels")" = OK ]' 'RAM: rated speed and two channels give no warning'
R=$(STUB_DMI=vague hw display)
check '[ "$(status "$R" "Memory channels")" = MISSING ]' 'RAM: unclear locators (Slot 1, BANK 0) give no channel verdict'
R=$(STUB_XR=fast hw display)
check '[ "$(status "$R" "Display refresh rate")" = OK ]' 'refresh: already at 144 Hz is OK'
R=$(STUB_XR=only60 hw display)
check '[ "$(status "$R" "Display refresh rate")" = OK ]' 'refresh: a 120 Hz mode at another resolution is not a warning'
R=$(STUB_NONROOT=1 STUB_DMI_DENY=1 STUB_KLOG_DENY=1 DUBAR_EDAC="$TMP/no-edac" hw display)
check '[ "$(cat "$TMP/exit.txt")" -le 2 ] && [ "$(status "$R" "Memory speed and channels")" = Skipped ] && [ "$(status "$R" "Hardware errors")" = Skipped ]' 'not root: memory and kernel log are "Needs admin", no crash'
check 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert sum(1 for n in d[\"not_checked\"] if n[\"reason\"]==\"admin\")>=2" "$R/results.json"' 'not root: the reasons are listed in not_checked'
R=$(unset DISPLAY WAYLAND_DISPLAY; DUBAR_DMI="$TMP/dmi" DUBAR_EDAC="$TMP/edac" run "$PH" display)
check '[ "$(status "$R" "Display refresh rate")" = Info ]' 'refresh: no graphical session is Info with a reason'
printf '2\n' > "$TMP/edac/mc0/ue_count"; printf '5\n' > "$TMP/edac/mc0/ce_count"
R=$(hw display)
check '[ "$(status "$R" "Hardware errors")" = Warning ] && grep -q "EDAC: corrected 5, uncorrected 2" "$R/results.json"' 'EDAC ue_count above 0 is a Warning'
printf '0\n' > "$TMP/edac/mc0/ue_count"
R=$(hw display)
check '[ "$(status "$R" "Hardware errors")" = Info ]' 'EDAC ce_count only is Info'
printf '0\n' > "$TMP/edac/mc0/ce_count"
R=$(STUB_KLOG=$'kernel: mce: [Hardware Error]: Machine check events logged\nkernel: pcieport 0000:00:1c.0: PCIe Bus Error: severity=Uncorrected (Fatal), type=Transaction Layer' hw display)
check '[ "$(status "$R" "Hardware errors")" = Warning ]' 'kernel log: an uncorrected PCIe error is a Warning'
R=$(STUB_KLOG=$'kernel: pcieport 0000:00:1c.0: AER: Corrected error received: 0000:01:00.0\nkernel: mce: CPU0: Thermal monitoring enabled' hw display)
check '[ "$(status "$R" "Hardware errors")" = Info ]' 'kernel log: a corrected AER error is Info, a normal mce boot line is ignored'
R=$(STUB_KLOG=$'kernel: mce: CPU supports 9 MCE banks' hw display)
check '[ "$(status "$R" "Hardware errors")" = OK ]' 'kernel log: "mce: CPU supports 9 MCE banks" is not an error'
mkdir -p "$TMP/efi"
R=$(DUBAR_DMI="$TMP/dmi" DUBAR_EDAC="$TMP/edac" DUBAR_EFI="$TMP/efi" DISPLAY=:0 run "$PH" display)
check 'grep -q "started in UEFI mode" "$R/results.json"' 'boot: /sys/firmware/efi present means UEFI'
printf '07/11/2025\n' > "$TMP/dmi/bios_date"
R=$(hw display)
check '[ "$(status "$R" "BIOS/UEFI age")" = OK ]' 'BIOS: a date from 2025 is OK'
printf 'Standard PC (Q35)\n' > "$TMP/dmi/product_name"; printf '01/01/2010\n' > "$TMP/dmi/bios_date"
R=$(hw display)
check '[ "$(status "$R" "BIOS/UEFI age")" = MISSING ]' 'BIOS: a virtual machine gets no BIOS age finding'
printf '07/11/2019\n' > "$TMP/dmi/bios_date"; printf 'Test Board\n' > "$TMP/dmi/product_name"
R=$(STUB_DMI=xmp STUB_KLOG=$'kernel: mce: [Hardware Error]: Uncorrected, software restartable error' hw --lang sv display)
check '[ "$(status "$R" "Minnets hastighet (XMP/EXPO)")" = Warning ] && [ "$(status "$R" "Hårdvarufel")" = Warning ] && [ "$(status "$R" "Skärmens uppdateringsfrekvens")" = Warning ] && [ "$(status "$R" "BIOS/UEFI:ns ålder")" = Info ]' 'Swedish: titles of the hardware findings'
check 'grep -q "Starta om till BIOS/UEFI" "$R/results.json" && grep -q "D.U.B.A.R. kollar inte online" "$R/results.json" && ! grep -q "BIOS/UEFI age" "$R/rapport.html"' 'Swedish: fix and BIOS texts are Swedish'

echo "Hardware checks (1.6): macOS parsing with sample system_profiler output"
JLANG=en; eval "$(sed -n '/^mac_memory_check()/,/^}/p;/^mac_display_hz()/,/^}/p' "$ROOT/mac-linux/dubar.sh")"
# shellcheck disable=SC2329  # called by mac_memory_check
add() { printf '%s|%s|%s|%s\n' "$1" "$3" "$4" "$6"; }
MEM_ARM=$'Memory:\n\n      Memory: 16 GB\n      Type: LPDDR5\n      Manufacturer: Hynix\n'
MEM_INTEL=$'Memory:\n\n    Memory Slots:\n\n      ECC: Disabled\n\n        BANK 0/DIMM0:\n\n          Size: 8 GB\n          Type: DDR4\n          Speed: 2667 MHz\n\n        BANK 2/DIMM1:\n\n          Size: 8 GB\n          Type: DDR4\n          Speed: %SPEED% MHz\n'
check 'mac_memory_check arm64 "$MEM_ARM" | grep -q "^Info|Memory|Apple silicon: the memory is part of the chip"' 'Mac memory: Apple silicon is Info (unified memory, no XMP talk)'
check 'mac_memory_check x86_64 "${MEM_INTEL/\%SPEED\%/2667}" | grep -q "^OK|Memory|2 memory sticks of the same size and speed"' 'Mac memory: two equal sticks on an Intel Mac are OK'
check 'mac_memory_check x86_64 "${MEM_INTEL/\%SPEED\%/2400}" | grep -q "^Warning|Memory|The memory sticks have different speeds"' 'Mac memory: sticks of different speeds are a Warning'
SPD=$'Graphics/Displays:\n\n    Apple M2:\n\n      Chipset Model: Apple M2\n      Displays:\n        Color LCD:\n          Display Type: Built-in Liquid Retina XDR Display\n          Resolution: 3024 x 1964 Retina\n          UI Looks like: 1512 x 982 @ 120.00Hz\n        DELL U2723QE:\n          Resolution: 3840 x 2160 (2160p/4K UHD 1 - Ultra High Definition)\n          UI Looks like: 2560 x 1440 @ 60.00Hz\n'
check '[ "$(printf "%s\n" "$SPD" | mac_display_hz | tr "\n" " ")" = "Color LCD|120 DELL U2723QE|60 " ]' 'Mac display: refresh rates are read from "UI Looks like: ... @ 60.00Hz"'
check '[ -z "$(printf "%s\n" $'"'"'      Displays:\n        Studio Display:\n          Resolution: 5120 x 2880 Retina\n'"'"' | mac_display_hz)" ]' 'Mac display: no rate shown means no finding (nothing is invented)'
unset -f add
rm -rf "$ROOT/reports"
if [ $FAIL -gt 0 ]; then echo "$FAIL test(s) failed"; exit 1; fi
echo "All tests passed"
