#!/bin/bash
# Started with "sh dubar.sh" (dash on Ubuntu/Debian): run again with bash. This line is plain POSIX sh, so dash can read it.
if [ -z "${BASH_VERSION:-}" ]; then exec bash "$0" "$@"; fi
# DUBAR (Diagnostic Utility Before Admin Resolution) - macOS and Linux
# Reads the state of the computer and writes a plain-language report on why something isn't working.
# READ-ONLY: the script changes no settings. The only thing it writes is the report.
# Written for bash 3.2 (default on macOS) and newer.
#
# Every user-facing string is written as $(L "English" "Swedish"), so a check is changed in one place.

TOOL_VERSION="1.8.0"
TOOL_DATE="2026-12-07"   # release date: a copy more than a year old says so in the report

usage() {
  cat <<'USAGE'
Usage: dubar.sh [--lang en|sv] [--no-open] [--anonymize] [--direct-cable] [symptom[,symptom...]] [YYYY-MM-DD]

  symptom     one or more of: audio display keys network printer office slow signin bluetooth camera all
              (several: "audio,network"). Without a symptom you get a menu.
  YYYY-MM-DD  when the problem started; events around that day are highlighted.
  --lang      report language (default: from $LANG, otherwise English).
  --no-open   don't open the report in a browser (same as NO_OPEN=1).
  --anonymize replace computer name, user names, serial number, e-mail, Wi-Fi names, IDs, IP and MAC
              addresses in the report with codes (the same value always gets the same code).
  --direct-cable  the computer is cabled straight to a D.A.G.A.G. box (same as DUBAR_DIRECT_CABLE=1): a 169.254 address and no DHCP,
              gateway, DNS or internet are expected, so the network ladder reports those as Info, not as a problem.
  --help      show this help.

Exit code: 0 = no problems, 1 = warnings, 2 = errors found, 3 = bad arguments.
USAGE
}

JLANG="${DUBAR_LANG:-}"
ANON=0
DIRECT_CABLE=0; case "${DUBAR_DIRECT_CABLE:-}" in 1|true|yes) DIRECT_CABLE=1;; esac
NO_OPEN="${NO_OPEN:-}"
POS=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0;;
    --lang) JLANG="${2:-}"; shift;;
    --lang=*) JLANG="${1#--lang=}";;
    --no-open) NO_OPEN=1;;
    --anonymize) ANON=1;;
    --direct-cable) DIRECT_CABLE=1;;
    -*) echo "  Unknown option: $1" >&2; usage >&2; exit 3;;
    *) POS="$POS$1"$'\n';;
  esac
  shift
done
SYMPTOM="$(printf '%s' "$POS" | sed -n 1p)"     # one or more symptoms, e.g. "audio" or "audio,network"
START_DATE="$(printf '%s' "$POS" | sed -n 2p)"
if [ -z "$JLANG" ]; then case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in sv*) JLANG=sv;; *) JLANG=en;; esac; fi
case "$JLANG" in en|sv) ;; *) echo "  Unknown language '$JLANG' (use en or sv)" >&2; exit 3;; esac
L() { if [ "$JLANG" = sv ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
# bash 5.2 and later turn & in ${var//pattern/replacement} into the matched text; DUBAR means a plain & (as in bash 3.2)
shopt -u patsub_replacement 2>/dev/null || true

OS="$(uname -s)"             # Darwin or Linux
case "$OS" in Darwin|Linux) ;; *) echo "  D.U.B.A.R. runs on macOS, Linux and Windows (Windows: use the Windows start file). This system is: $OS" >&2; exit 3;; esac
HOST="$(hostname -s 2>/dev/null || hostname)"
NOW_EPOCH=$(date +%s)
STAMP=$(date +%Y-%m-%d_%H%M)
IS_ROOT=0; [ "$(id -u)" = "0" ] && IS_ROOT=1
# Through sudo the caller's PATH can come along (macOS sudo has no secure_path), so a program the user put in a folder they
# can write to (e.g. /opt/homebrew/bin) would run as root. Use the system folders, plus folders that only root can change.
if [ $IS_ROOT = 1 ] && [ -n "${SUDO_USER:-}" ]; then
  PATH=/usr/bin:/bin:/usr/sbin:/sbin
  # shellcheck disable=SC2012  # fixed folder names; ls -ld gives the permission bits on both macOS and Linux
  for d in /usr/libexec /usr/local/bin /usr/local/sbin /opt/microsoft/mdatp/sbin /snap/bin; do
    [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] && case "$(ls -ld "$d" | cut -c6,9)" in *w*) ;; *) PATH="$PATH:$d";; esac
  done
  export PATH
  # Defender on Mac links mdatp into /usr/local/bin, which Homebrew on Intel Macs hands to the user: use the link only when it
  # points into the Defender app and the file there belongs to root.
  MDATP_BIN=$(readlink /usr/local/bin/mdatp 2>/dev/null)
  if ! command -v mdatp >/dev/null 2>&1 && case "$MDATP_BIN" in "/Applications/Microsoft Defender.app/"*) [ -O "$MDATP_BIN" ];; *) false;; esac; then
    mdatp() { "$MDATP_BIN" "$@"; }
  fi
fi
umask 077   # the report holds the computer name, user name, serial number and IP addresses: readable by this account only
SINCE=$((NOW_EPOCH - 30*86400))

symptom_name() {
  case "$1" in
    audio) echo "$(L "Sound" "Ljud")";; display) echo "$(L "Brightness / display" "Ljusstyrka / skärm")";; keys) echo "$(L "Fn keys / hotkeys" "Fn-tangenter / snabbtangenter")";;
    network) echo "$(L "Network / Wi-Fi / internet" "Nätverk / Wi-Fi / internet")";; printer) echo "$(L "Printer" "Skrivare")";; office) echo "Teams / Outlook / OneDrive";;
    slow) echo "$(L "Slow computer" "Långsam dator")";; signin) echo "$(L "Sign-in / MFA / access" "Inloggning / MFA / åtkomst")";;
    bluetooth) echo "Bluetooth / headset";; camera) echo "$(L "Camera / webcam" "Kamera / webbkamera")";; *) echo "$(L "Full check (everything)" "Full kontroll (allt)")";;
  esac
}
KEYS="audio display keys network printer office slow signin bluetooth camera all"

if [ -z "$SYMPTOM" ]; then
  echo ""
  echo "$(L "  D.U.B.A.R. - what is not working?" "  D.U.B.A.R. - vad är det som inte fungerar?")"
  echo "$(L "  (this tool only reads the computer, it changes nothing)" "  (verktyget läser bara av datorn, det ändrar ingenting)")"
  echo ""
  i=1; for k in $KEYS; do printf "  %3s. %s\n" "$i" "$(symptom_name "$k")"; i=$((i+1)); done
  echo ""
  echo "$(L "  You can pick several: type the numbers with spaces or commas, e.g. 1 4" "  Du kan välja flera: skriv siffrorna med mellanslag eller komma, t.ex. 1 4")"
  printf '%s' "$(L "  Pick number(s) (Enter = full check): " "  Välj siffra/siffror (Enter = full kontroll): ")"; read -r choice
  SYMPTOM=""
  for c in $(echo "$choice" | tr ',;' '  '); do
    i=1; for k in $KEYS; do [ "$c" = "$i" ] && SYMPTOM="$SYMPTOM $k"; i=$((i+1)); done
  done
  [ -z "$SYMPTOM" ] && SYMPTOM="all"
  printf '%s' "$(L "  When did the problem start? (YYYY-MM-DD, today, yesterday; Enter = not sure): " "  När började problemet? (ÅÅÅÅ-MM-DD, idag, igår; Enter = vet inte): ")"; read -r START_DATE
  if [ "$ANON" != 1 ]; then
    echo ""
    echo "$(L "  [ ] Anonymize the report?" "  [ ] Anonymisera rapporten?")"
    echo "$(L "      Hides computer name, user names, serial number, e-mail, Wi-Fi names, IP and MAC addresses," "      Döljer datornamn, användarnamn, serienummer, e-post, Wi-Fi-namn, IP- och MAC-adresser,")"
    echo "$(L "      so the report can be shared outside IT." "      så att rapporten kan delas utanför IT.")"
    printf '%s' "$(L "      Type y to tick the box (Enter = no): " "      Skriv j för att kryssa i rutan (Enter = nej): ")"; read -r ans
    case "$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]' | tr -d ' ')" in y|yes|j|ja|x) ANON=1;; esac
  fi
  [ "$ANON" = 1 ] && echo "$(L "  [x] The report will be anonymized" "  [x] Rapporten anonymiseras")"
fi
# Normalize to a space-separated list without duplicates; "all" wins over everything else
LIST=""
for s in $(echo "$SYMPTOM" | tr ',;' '  '); do
  case " $KEYS " in *" $s "*) ;; *) echo "$(L "  Unknown symptom '$s'. Use one or more of: $KEYS" "  Okänt symptom '$s'. Använd ett eller flera av: $KEYS")"; exit 3;; esac
  case " $LIST " in *" $s "*) ;; *) LIST="$LIST $s";; esac
done
SYMPTOM="${LIST# }"; [ -z "$SYMPTOM" ] && SYMPTOM="all"
case " $SYMPTOM " in *" all "*) SYMPTOM="all";; esac
symptom_names() { local out=""; for s in $SYMPTOM; do out="$out, $(symptom_name "$s")"; done; echo "${out#, }"; }

to_epoch() {  # "YYYY-MM-DD" or "YYYY-MM-DD HH:MM:SS" -> epoch
  if [ "$OS" = "Darwin" ]; then
    case "$1" in *:*) date -j -f "%Y-%m-%d %H:%M:%S" "$1" +%s 2>/dev/null;; *) date -j -f "%Y-%m-%d %H:%M:%S" "$1 00:00:00" +%s 2>/dev/null;; esac
  else date -d "$1" +%s 2>/dev/null; fi
}
fmt_epoch() { if [ "$OS" = "Darwin" ]; then date -r "$1" "+%Y-%m-%d %H:%M"; else date -d "@$1" "+%Y-%m-%d %H:%M"; fi; }
case "$START_DATE" in
  today|idag) START_DATE=$(date +%Y-%m-%d);;
  yesterday|igår|igar) if [ "$OS" = "Darwin" ]; then START_DATE=$(date -v-1d +%Y-%m-%d); else START_DATE=$(date -d yesterday +%Y-%m-%d); fi;;
esac
PROBLEM_EPOCH=""
if [ -n "$START_DATE" ]; then
  case "$START_DATE" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) PROBLEM_EPOCH=$(to_epoch "$START_DATE");; esac
  if [ -z "$PROBLEM_EPOCH" ]; then
    echo "$(L "  Could not read the date '$START_DATE' (use YYYY-MM-DD). Continuing without a start date." "  Kunde inte läsa datumet '$START_DATE' (använd ÅÅÅÅ-MM-DD). Fortsätter utan startdatum.")"
    START_DATE=""
  fi
fi

# ---------------------------------------------------------------- anonymized report (--anonymize, or ticked in the menu)
# The report is first built in a private folder under TMPDIR; only a copy where names, addresses and IDs are replaced is written
# to the report folder (the stick). Codes come from SHA-256 over a random key in reports/_history/.anon-key plus the value: the
# same computer or address gets the same code every time, but a code cannot be turned back into the name without the key.
ANON_MAP=""; ANON_TOK=""
anon_init() {
  local kf="$HIST/.anon-key"
  ANON_KEY=""
  [ -f "$kf" ] && [ ! -L "$kf" ] && ANON_KEY=$(tr -d ' \r\n' < "$kf")
  if [ ${#ANON_KEY} -lt 32 ]; then
    ANON_KEY=$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')
    [ -L "$kf" ] || printf '%s' "$ANON_KEY" > "$kf"
  fi
  ANON_WORK=$(mktemp -d "${TMPDIR:-/tmp}/dubar-anon.XXXXXX")
  ANON_MAP="$ANON_WORK/map"; ANON_TOK="$ANON_WORK/tokens"; : > "$ANON_MAP"; : > "$ANON_TOK"
}
sha256_hex() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64; else shasum -a 256 | cut -c1-64; fi; }
# anon_code KIND VALUE -> KIND-xxxxxx (the value goes through stdin, never through a command line)
anon_code() {
  printf '%s-%s' "$1" "$({ printf '%s\n%s|' "$ANON_KEY" "$1"; printf '%s' "$2" | tr '[:upper:]' '[:lower:]'; } | sha256_hex | cut -c1-6)"
}
# Names only known on this computer: replaced wherever they appear (also inside paths and host names)
anon_tokens() {
  local stop=" admin administrator user guest test owner default public system local root support home wifi wi-fi office apple microsoft linux ubuntu localhost contoso "
  { printf 'pc\t%s\n' "$HOST" "$(hostname 2>/dev/null)"
    printf 'user\t%s\n' "$(id -un)" "${SUDO_USER:-}" "${USER:-}"
    if [ "$OS" = Darwin ]; then
      printf 'pc\t%s\n' "$(scutil --get ComputerName 2>/dev/null)" "$(scutil --get LocalHostName 2>/dev/null)"
      printf 'user\t%s\n' "$(id -F 2>/dev/null)"
      printf 'serial\t%s\n' "$(sp SPHardwareDataType | awk -F': ' '/Serial Number/{print $2; exit}')"
      networksetup -listpreferredwirelessnetworks "${NS_IF:-en0}" 2>/dev/null | sed -n 's/^[[:space:]]\{1,\}/wifi\t/p'
      scutil --dns 2>/dev/null | awk '/search domain\[/{print "domain\t" $NF}'
    else
      printf 'user\t%s\n' "$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f5 | cut -d, -f1)"
      printf 'serial\t%s\n' "$(cat /sys/class/dmi/id/product_serial 2>/dev/null)"
      have nmcli && nmcli -t -f NAME,TYPE con show 2>/dev/null | awk -F: '$2 ~ /wireless/ {print "wifi\t" $1}'
      have nmcli && nmcli -t -f SSID dev wifi 2>/dev/null | awk 'NF {print "wifi\t" $0}' | head -5
    fi
    awk '$1=="search" || $1=="domain" {for (i=2;i<=NF;i++) print "domain\t" $i}' /etc/resolv.conf 2>/dev/null
    [ -n "$NS_SSID" ] && [ "${NS_SSID_HIDDEN:-0}" != 1 ] && printf 'wifi\t%s\n' "$NS_SSID"
  } | while IFS="$(printf '\t')" read -r kind tv; do
    tv=$(printf '%s' "$tv" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    lv=$(printf '%s' "$tv" | tr '[:upper:]' '[:lower:]')
    [ ${#tv} -ge 3 ] || continue
    case "$stop" in *" $lv "*) continue;; esac
    printf '%s\t%s\n' "$tv" "$(anon_code "$kind" "$tv")"
  done | awk -F'\t' '!seen[tolower($1)]++ { print length($1) "\t" $0 }' | sort -t"$(printf '\t')" -k1,1nr | cut -f2- > "$ANON_TOK"
}
# One awk program, two modes. extract: print "kind TAB value" for every address, e-mail and ID found. replace: swap them, and the
# tokens, for their codes. Plain POSIX awk (no {n} intervals, no gensub): macOS awk, mawk, gawk and busybox all run it.
# shellcheck disable=SC2016  # awk program: the $ fields are awk's, not the shell's
ANON_AWK='
function rep(c, n,   r, i) { r = ""; for (i = 0; i < n; i++) r = r c; return r }
function isal(ch) { return ch ~ /[A-Za-z0-9]/ }
function code(kind, v) { return ((kind SUBSEP tolower(v)) in map) ? map[kind SUBSEP tolower(v)] : kind "-unknown" }
function emit(kind, v,   k) { k = kind SUBSEP tolower(v); if (mode == "extract" && !(k in map) && !(k in seen)) { seen[k] = 1; print kind "\t" v } }
function keepip(o1, o2, ip) {
  return (o1 == 0 || o1 == 127 || o1 >= 224 || (o1 == 169 && o2 == 254) || ip ~ /^(8\.8\.8\.8|8\.8\.4\.4|1\.1\.1\.1|1\.0\.0\.1|9\.9\.9\.9|149\.112\.112\.112|208\.67\.222\.222|208\.67\.220\.220)$/ || ip ~ /^(192\.0\.2|198\.51\.100|203\.0\.113)\./)
}
# scan(s, re, kind): every match of re, with the kind-specific checks; returns s with matches replaced (replace mode)
function scan(s, re, kind,   out, m, pre, nxt, nn, o, i, ok, v, lan, g, k, dc, ng, bs, r) {
  out = ""
  while (match(s, re)) {
    m = substr(s, RSTART, RLENGTH); pre = (RSTART > 1) ? substr(s, RSTART - 1, 1) : ""; nxt = substr(s, RSTART + RLENGTH, 1)
    nn = substr(s, RSTART + RLENGTH + 1, 1); ok = 1; v = m; lan = ""
    if (kind == "ip") {
      if (pre ~ /[0-9.vV]/ || nxt ~ /[0-9]/ || (nxt == "." && nn ~ /[0-9]/)) ok = 0
      if (ok) { split(m, o, "."); for (i = 1; i <= 4; i++) if (length(o[i]) > 3 || o[i] + 0 > 255) ok = 0 }
      if (ok) { v = (o[1] + 0) "." (o[2] + 0) "." (o[3] + 0) "." (o[4] + 0); if (keepip(o[1] + 0, o[2] + 0, v)) ok = 0 }
      if (ok && (o[1] + 0 == 10 || (o[1] + 0 == 172 && o[2] + 0 >= 16 && o[2] + 0 <= 31) || (o[1] + 0 == 192 && o[2] + 0 == 168))) { kind = "lan"; v = (o[1] + 0) "." (o[2] + 0) "." (o[3] + 0); lan = "." (o[4] + 0) }
    } else if (kind == "mac") {
      if (pre ~ /[0-9A-Fa-f:-]/ || nxt ~ /[0-9A-Fa-f:-]/) ok = 0
      if (tolower(m) ~ /^(00[:-]00[:-]00[:-]00[:-]00[:-]00|ff[:-]ff[:-]ff[:-]ff[:-]ff[:-]ff)$/) ok = 0
    } else if (kind == "ipv6") {
      if (pre ~ /[0-9A-Fa-f:]/) ok = 0
      ng = split(m, g, ":"); dc = index(m, "::")
      for (k = 1; k <= ng; k++) if (length(g[k]) > 4) ok = 0
      if (!(dc > 1 || (dc == 0 && ng == 8))) ok = 0
      if (substr(m, length(m), 1) == ":" && substr(m, length(m) - 1, 2) != "::") ok = 0
    } else if (kind == "server") {
      bs = m; sub(/[A-Za-z0-9._-]+.*$/, "", bs)
      if (pre ~ /[A-Za-z0-9:\\]/ || (length(bs) != 2 && length(bs) != 4)) ok = 0
      v = substr(m, length(bs) + 1); sub(/[\\]+$/, "", v)
    } else if (kind == "id" || kind == "email") {
      if (pre ~ /[A-Za-z0-9]/ || nxt ~ /[A-Za-z0-9]/) ok = 0
    } else if (kind == "tenant") {
      if (pre ~ /[A-Za-z0-9.-]/) ok = 0
      v = m
    }
    if (!ok) { out = out substr(s, 1, RSTART + RLENGTH - 1); s = substr(s, RSTART + RLENGTH); kind = kind0; continue }
    emit(kind, v)
    if (kind == "email") r = code(kind, v) "@example.invalid"
    else if (kind == "server") r = bs code(kind, v) substr(m, length(bs) + length(v) + 1)
    else if (kind == "tenant") { r = m; sub(/^[A-Za-z0-9-]+/, "", r); r = code(kind, v) r }
    else r = code(kind, v) lan
    out = out substr(s, 1, RSTART - 1) (mode == "replace" ? r : m); s = substr(s, RSTART + RLENGTH); kind = kind0
  }
  return out s
}
function scank(s, re, kind) { kind0 = kind; return scan(s, re, kind) }
function tokens(s,   i, low, t, p, out, b, a) {
  for (i = 1; i <= nt; i++) {
    t = tv[i]; out = ""
    while (1) {
      low = tolower(s); p = index(low, t)
      if (!p) break
      b = (p > 1) ? substr(s, p - 1, 1) : ""; a = substr(s, p + length(t), 1)
      if (isal(b) || isal(a)) { out = out substr(s, 1, p + length(t) - 1); s = substr(s, p + length(t)); continue }
      out = out substr(s, 1, p - 1) tc[i]; s = substr(s, p + length(t))
    }
    s = out s
  }
  return s
}
BEGIN {
  H = "[0-9A-Fa-f]"; H2 = H H
  RE_EMAIL = "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z][A-Za-z]+"
  RE_ID = rep(H, 8) "-" rep(H, 4) "-" rep(H, 4) "-" rep(H, 4) "-" rep(H, 12)
  RE_TENANT = "[A-Za-z0-9-]+[.](jamfcloud[.]com|kandji[.]io|awmdm[.]com|mosyle[.]com)"
  RE_SERVER = "[\\\\]+[A-Za-z0-9._-]+[\\\\]"
  RE_MAC = H2 "[:-]" H2 "[:-]" H2 "[:-]" H2 "[:-]" H2 "[:-]" H2
  RE_V6 = H "*(:" H "*)+:" H "*(:" H "+)*"
  RE_IP = "[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+"
  while ((getline l < mapf) > 0) { split(l, f, "\t"); map[f[1] SUBSEP tolower(f[2])] = f[3] }
  if (mode == "replace") {
    while ((getline l < tokf) > 0) { split(l, f, "\t"); if (f[1] != "") { nt++; tv[nt] = tolower(f[1]); tc[nt] = f[2] } }
  }
}
{
  s = $0
  s = scank(s, RE_EMAIL, "email"); s = scank(s, RE_ID, "id"); s = scank(s, RE_TENANT, "tenant"); s = scank(s, RE_SERVER, "server")
  if (mode == "replace") s = tokens(s)
  s = scank(s, RE_MAC, "mac"); s = scank(s, RE_V6, "ipv6"); s = scank(s, RE_IP, "ip")
  if (mode == "replace") print s
}'
# anon_files FILE...: replace in place (the files are in the private build folder). New values get their codes first.
anon_files() {
  local f
  # LC_ALL=C: awk works byte by byte, so names with å, ä, ö are matched exactly as they are stored
  LC_ALL=C awk -v mode=extract -v mapf="$ANON_MAP" "$ANON_AWK" "$@" 2>/dev/null | while IFS="$(printf '\t')" read -r akind aval; do
    printf '%s\t%s\t%s\n' "$akind" "$aval" "$(anon_code "$akind" "$aval")" >> "$ANON_MAP"
  done
  for f in "$@"; do
    LC_ALL=C awk -v mode=replace -v mapf="$ANON_MAP" -v tokf="$ANON_TOK" "$ANON_AWK" "$f" > "$f.anon" && mv -f "$f.anon" "$f"
  done
}

# ---------------------------------------------------------------- where the report goes
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
BASE="$ROOT/reports"
WRITE_OK=1
# A link in place of the report folder (possible on a stick formatted with APFS or ext4) could send the report, written as
# root under sudo, somewhere else on the computer: then the folder is not used.
if [ -L "$BASE" ] || [ -L "$BASE/_history" ]; then WRITE_OK=0
else { mkdir -p "$BASE" 2>/dev/null && touch "$BASE/.writetest" 2>/dev/null && rm -f "$BASE/.writetest"; } || WRITE_OK=0; fi
if [ $WRITE_OK = 0 ]; then BASE="$(L "$HOME/Desktop/Dubar-reports" "$HOME/Desktop/Dubar-rapporter")"; [ -d "$HOME/Desktop" ] || BASE="$(L "$HOME/Dubar-reports" "$HOME/Dubar-rapporter")"; mkdir -p "$BASE"; fi
HIST="$BASE/_history"; mkdir -p "$HIST"
# The name in folder, ZIP and history file names: the computer name, or its code in an anonymized report
NAME_BASE="$HOST"
if [ "$ANON" = 1 ]; then anon_init; NAME_BASE=$(anon_code pc "$HOST"); fi
S0=$STAMP; n=2; while [ -e "$BASE/${NAME_BASE}_$STAMP" ] || [ -e "$BASE/${NAME_BASE}_$STAMP.zip" ] || [ -L "$BASE/${NAME_BASE}_$STAMP.zip" ] || [ -L "$BASE/${NAME_BASE}_$STAMP.tar.gz" ]; do STAMP="$S0-$n"; n=$((n+1)); done   # two runs in the same minute
RNAME="${NAME_BASE}_$STAMP"
DIR="$BASE/$RNAME"; FINAL_DIR="$DIR"
[ "$ANON" = 1 ] && DIR="$ANON_WORK/$RNAME"   # built here first; only the anonymized copy goes to FINAL_DIR
LOG="$(L "$DIR/logs" "$DIR/loggar")"
mkdir -p "$LOG"
FIND="$LOG/.findings.tsv"; TL="$LOG/.timeline.tsv"; FACTS="$LOG/.facts.tsv"; TIMES="$LOG/.times.tsv"
: > "$FIND"; : > "$TL"; : > "$FACTS"; : > "$TIMES"
# Ladder framework storage (same field separator as the findings file)
LADDERS="$LOG/.ladders.tsv"; STEPS="$LOG/.steps.tsv"; CAUSES="$LOG/.causes.tsv"; LADRES="$LOG/.ladres.tsv"
NCHK="$LOG/.notchecked.tsv"; PINNED="$LOG/.pinned.tsv"; COVERED="$LOG/.covered.tsv"
: > "$LADDERS"; : > "$STEPS"; : > "$CAUSES"; : > "$LADRES"; : > "$NCHK"; : > "$PINNED"; : > "$COVERED"

# ---------------------------------------------------------------- helpers
US=$'\037'
FS=$'\036'   # field separator in the findings file (not whitespace, so empty fields survive)
# add STATUS AREA TITLE TEXT [FIX] [DETAILS] [TAGS] [WEIGHT] [ADMIN]
# add STATUS AREA TITLE TEXT [FIX] [DETAILS] [TAGS] [WEIGHT] [admin] [ONLY] [KEEP_IF_SYMPTOMS] [NOTE]
# ONLY (laptop|desktop|work_account): the check is about one kind of computer. On another kind it is still shown, as Info with a
# note (apply_profile), unless the person picked one of KEEP_IF_SYMPTOMS. NOTE replaces the standard note.
add() {
  local det="${6:-}" a b c d n
  det=${det//$'\036'/ }; det=${det//$'\037'/ }; det=${det//$'\n'/$US}; det=${det//$'\t'/ }
  ol a "$2"; ol b "$3"; ol c "$4"; ol d "${5:-}"; ol n "${12:-}"
  printf "%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS\n" "$1" "$a" "$b" "$c" "$d" "$det" " ${7:-} " "${8:-5}" "${9:-}" "${10:-}" "${11:-}" "$n" >> "$FIND"
}
event() { local x; [ -n "$1" ] && [ "$1" -ge "$SINCE" ] 2>/dev/null && { ol x "$3"; printf '%s\t%s\t%s\n' "$1" "$2" "$x" >> "$TL"; }; }
fact() { local k v; ol k "$1"; ol v "$2"; printf '%s\t%s\n' "$k" "$v" >> "$FACTS"; }
should() { [ "$SYMPTOM" = "all" ] && return 0; for t in "$@"; do [ "$t" = "base" ] && return 0; case " $SYMPTOM " in *" $t "*) return 0;; esac; done; return 1; }
# step NAME: prints the check that starts now, and notes how long the previous one took (results.json "timings")
STEP_NAME=""; STEP_T0=0   # TIMES (the file) is set with the other work files above
step() {
  local now; now=$(date +%s)
  [ -n "$STEP_NAME" ] && [ -n "$TIMES" ] && printf '%s\t%s\n' "$STEP_NAME" $((now - STEP_T0)) >> "$TIMES"
  STEP_NAME="$1"; STEP_T0=$now; echo "   - $1"
}
# macOS: system_profiler takes 1-5 s per data type, and a full check needs up to seven of them. sp_start reads the ones this
# run needs at the same time, in the background, right at the start; sp TYPE then waits for that read (or reads it now).
SP_DIR=""
sp_start() {
  [ "$OS" = Darwin ] || return 0
  SP_DIR="$LOG/.sp"; mkdir -p "$SP_DIR"
  local t; for t in "$@"; do system_profiler "$t" > "$SP_DIR/$t" 2>/dev/null & eval "SP_PID_$t=\$!"; done
}
sp() {
  local pid; eval "pid=\${SP_PID_$1:-}"
  # sp is mostly called inside $( ), a subshell that cannot "wait" for the main shell's job: poll until it is done (at most 60 s)
  local i=0
  if [ -n "$pid" ] && [ -f "$SP_DIR/$1" ]; then
    while kill -0 "$pid" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.1; i=$((i+1)); done
    cat "$SP_DIR/$1"
  else system_profiler "$1" 2>/dev/null; fi
}
have() { command -v "$1" >/dev/null 2>&1; }
ALL="audio display keys network printer office slow signin bluetooth camera"

# ---------------------------------------------------------------- ladder framework
# A ladder is an ordered list of steps for one area. Storage is TSV with $FS between fields:
#   .ladders.tsv   id, title, tags (space separated)
#   .steps.tsv     ladder, id, status, title, text, raw (newlines as $US), patterns checked (space separated), cheap (0/1)
#   .causes.tsv    ladder, pattern, title, text, fix   (the first cause set for a ladder wins)
#   .ladres.tsv    ladder, failed_at, unknown_cause (true/false), related (TAB separated)   (written by ladder_done)
#   .notchecked.tsv what, reason, text
#   .pinned.tsv / .covered.tsv  "area FS title" of cause findings (shown first) and of step findings the cause already explains
# ol VAR TEXT: TEXT on one line, without TAB, FS and US, into VAR. Done in bash itself (no tr, no subshell): it runs for every
# finding and every timeline event, and starting a program per call made the timeline the slowest part of a run.
ol() { local _o="$2"; _o=${_o//$'\n'/ }; _o=${_o//$'\t'/ }; _o=${_o//$'\036'/ }; _o=${_o//$'\037'/ }; printf -v "$1" '%s' "$_o"; }
oneline() { local o; ol o "$1"; printf '%s' "$o"; }   # also drops $FS/$US, so text from the computer cannot shift the fields
# run_to SECONDS COMMAND...: run an external command and stop it after SECONDS (macOS has no timeout command)
run_to() {
  local secs="$1"; shift
  if have timeout; then timeout "$secs" "$@"; return $?; fi
  "$@" & local pid=$!
  ( sleep "$secs"; kill "$pid" ) >/dev/null 2>&1 &
  local watch=$!
  wait "$pid" 2>/dev/null; local rc=$?
  kill "$watch" >/dev/null 2>&1; wait "$watch" 2>/dev/null
  return $rc
}
# ladder_new ID TITLE "TAGS"
ladder_new() { printf "%s$FS%s$FS%s\n" "$1" "$2" "$3" >> "$LADDERS"; }
# step_set LADDER ID STATUS TITLE TEXT RAW "PATTERNS" [cheap]
# A step after a failed step is stored as not_tested; a cheap step keeps its own status and never decides failed_at.
step_set() {
  local lad="$1" id="$2" st="$3" cheap=0
  case "$st" in ok|fail|warn|n/a|not_checked|not_tested) ;; *) echo "step_set: bad status '$st'" >&2; return 1;; esac
  [ "${8:-}" = cheap ] && cheap=1
  if [ $cheap = 0 ] && awk -F"$FS" -v l="$lad" '$1==l && $3=="fail" && $8=="0" {f=1} END{exit f?0:1}' "$STEPS"; then st=not_tested; fi
  printf "%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s$FS%s\n" "$lad" "$id" "$st" "$(oneline "$4")" "$(oneline "${5:-}")" "$(printf '%s' "${6:-}" | tr '\036\037' '  ' | tr '\n\t' "$US ")" "${7:-}" "$cheap" >> "$STEPS"
}
# step_append LADDER ID TEXT: add a sentence to a stored step's text
step_append() {
  T="$3" awk -F"$FS" -v OFS="$FS" -v l="$1" -v i="$2" '$1==l && $2==i { t=ENVIRON["T"]; $5 = ($5 == "" ? t : $5 " " t) } 1' "$STEPS" > "$STEPS.new" && mv "$STEPS.new" "$STEPS"
}
cause_has() { awk -F"$FS" -v l="$1" '$1==l{f=1} END{exit f?0:1}' "$CAUSES"; }
# cause_set LADDER PATTERN TITLE TEXT FIX
cause_set() {
  cause_has "$1" && return 0
  printf "%s$FS%s$FS%s$FS%s$FS%s\n" "$1" "$2" "$(oneline "$3")" "$(oneline "$4")" "$(oneline "${5:-}")" >> "$CAUSES"
}
# not_checked WHAT REASON TEXT
not_checked() {
  case "$2" in cloud|admin|missing_command|timeout|other_account|profile_error|no_network) ;; *) echo "not_checked: bad reason '$2'" >&2; return 1;; esac
  printf "%s$FS%s$FS%s\n" "$(oneline "$1")" "$2" "$(oneline "$3")" >> "$NCHK"
}
# What each ladder may be related to (matched on the lower-cased text): network = network software, firmware and OS/kernel updates;
# identity = management and sign-in software and OS updates. The same idea as $script:RelatedByLadder in Dubar.ps1.
RELATED_NET='wi-?fi|wlan|wireless|ethernet|network|netplan|wpa|iwlwifi|firmware|linux-image|kernel|vpn|wireguard|proxy|firewall|ufw|resolv|dns|dhcp|macos|anyconnect|globalprotect|forticlient|zscaler'
RELATED_ID='intune|company portal|microsoft-identity|jamf|kandji|mosyle|workspace one|airwatch|sssd|realmd|krb5|kerberos|platform sso|enterprise sso|macos|firmware'
# related_events BEFORE_EPOCH TYPE_REGEX [TEXT_REGEX]: timeline rows up to 48 h before BEFORE whose type matches TYPE_REGEX (and whose
# lower-cased text matches TEXT_REGEX), newest first, at most 3, as "TEXT YYYY-MM-DD HH:MM"
related_events() {
  local t tx
  awk -F'\t' -v a=$(( $1 - 48*3600 )) -v b="$1" -v re="$2" -v kw="${3:-.}" '$1>=a && $1<=b && $2 ~ re && tolower($3) ~ kw' "$TL" | sort -t$'\t' -k1,1nr | head -3 | while IFS=$'\t' read -r t _ tx; do
    printf '%s %s\n' "$tx" "$(fmt_epoch "$t")"
  done
}
# ladder_done LADDER: work out failed_at and the cause, turn failing/warning steps into findings (area = ladder title), and add the
# cause finding (or "Unknown cause in step ...") which is shown first among the likely causes.
ladder_done() {
  local lad="$1" title tags fl fid="" ftitle="" ftext="" cl="" ctitle="" ctext="" cfix="" unk=false rel="" ct cx cf st ast stitle stext sraw kw sid dnote="" dw=8
  # direct cable (net_ladder sets LAD_DIRECT): the findings of net.3 and later are Info with a note, and never a likely cause
  [ "${LAD_DIRECT:-0}" = 1 ] && [ "$lad" = network ] && dnote="$(L "(Direct cable to D.A.G.A.G.: no DHCP or internet is expected.)" "(Direktkabel till D.A.G.A.G.: ingen DHCP eller internet är väntat.)") "
  if awk -F"$FS" -v l="$lad" '$1==l{f=1} END{exit f?0:1}' "$LADRES"; then return 0; fi
  title=$(awk -F"$FS" -v l="$lad" '$1==l{print $2; exit}' "$LADDERS"); tags=$(awk -F"$FS" -v l="$lad" '$1==l{print $3; exit}' "$LADDERS")
  fl=$(awk -F"$FS" -v l="$lad" '$1==l && $3=="fail" && $8=="0"{print $2 FS $4 FS $5; exit}' "$STEPS")
  if [ -n "$fl" ]; then fid=${fl%%"$FS"*}; fl=${fl#*"$FS"}; ftitle=${fl%%"$FS"*}; ftext=${fl#*"$FS"}; fi
  cl=$(awk -F"$FS" -v l="$lad" '$1==l{print; exit}' "$CAUSES")
  if [ -n "$cl" ]; then
    ctitle=$(printf '%s' "$cl" | cut -d"$FS" -f3); ctext=$(printf '%s' "$cl" | cut -d"$FS" -f4); cfix=$(printf '%s' "$cl" | cut -d"$FS" -f5-)
  fi
  [ -n "$fid" ] && [ -z "$cl" ] && unk=true
  if { [ -n "$fid" ] || [ -n "$cl" ]; } && [ -z "$dnote" ]; then
    kw=.; case "$lad" in network) kw=$RELATED_NET;; identity) kw=$RELATED_ID;; esac
    rel=$(related_events "${PROBLEM_EPOCH:-$NOW_EPOCH}" "^($(L Update Uppdatering)|Program)\$" "$kw" | tr '\n' '\t'); rel=${rel%$'\t'}
  fi
  printf "%s$FS%s$FS%s$FS%s\n" "$lad" "$fid" "$unk" "$rel" >> "$LADRES"
  while IFS="$FS" read -r _ sid st stitle stext sraw _; do
    [ "$st" = fail ] || [ "$st" = warn ] || continue
    ast=Warning; [ "$st" = fail ] && ast=Error
    if [ -n "$dnote" ]; then case "$sid" in net.[3-7]) ast=Info; stext="$dnote$stext"; dw=3;; esac; fi
    add "$ast" "$title" "$stitle" "$stext" "" "$sraw" "$tags" "$dw"
    dw=8
    # a failing step is repeated by the cause finding; a warning step only when it is itself the source of the cause
    if [ "$st" = fail ] || { [ -n "$cl" ] && [ -z "$fid" ]; }; then printf '%s%s%s\n' "$title" "$FS" "$stitle" >> "$COVERED"; fi
  done < <(awk -F"$FS" -v l="$lad" '$1==l' "$STEPS")
  [ -n "$fid" ] || [ -n "$cl" ] || return 0
  if [ -n "$cl" ]; then ct=$ctitle; cx=$ctext; cf=$cfix
  else ct="$(L "Unknown cause in step $fid: $ftitle" "Okänd orsak i steg $fid: $ftitle")"; cx=$ftext; cf=""; fi
  # one "May be related:" line only: a step may already carry one (an earlier warning pattern), then the events are added to it
  if [ -n "$rel" ]; then
    case "$cx" in *"$(L "May be related: " "Kan hänga ihop: ")"*) cx="${cx%.}; ${rel//$'\t'/; }";; *) cx="$cx $(L "May be related: " "Kan hänga ihop: ")${rel//$'\t'/; }";; esac
  fi
  ast=Warning; [ -n "$fid" ] && ast=Error
  if [ -n "$dnote" ]; then add Info "$title" "$ct" "$dnote${cx# }" "$cf" "" "$tags" 3; return 0; fi
  add "$ast" "$title" "$ct" "${cx# }" "$cf" "" "$tags" 10
  printf '%s%s%s\n' "$title" "$FS" "$ct" >> "$PINNED"
}

# ---------------------------------------------------------------- detection
# MDM_VENDORS: one row per known vendor, "substring of the server host name|name"
MDM_VENDORS='manage.microsoft.com|intune
jamfcloud.com|jamf
kandji.io|kandji
awmdm.com|workspace_one
mosyle.com|mosyle'
DET_IDENTITY="unknown"; DET_MANAGEMENT="none"; DET_MGMT_SERVER=""; DET_CLOUD=""
mdm_vendor() {
  local sub name
  while IFS='|' read -r sub name; do
    [ -n "$sub" ] || continue
    case "$1" in *"$sub"*) printf '%s' "$name"; return 0;; esac
  done <<EOF
$MDM_VENDORS
EOF
  return 1
}
detect() {
  local enr url host vend app
  if [ "$OS" = "Darwin" ]; then
    if [ -n "$(dsconfigad -show 2>/dev/null)" ]; then DET_IDENTITY=ad; else DET_IDENTITY=local; fi
    enr=$(profiles status -type enrollment 2>/dev/null)
    if printf '%s' "$enr" | grep -qiE '^MDM.*: *(yes|ja)'; then
      url=$(printf '%s' "$enr" | awk '/^MDM.*[Ss]erver/{sub(/^[^:]*: */, ""); print; exit}')
      host=$(printf '%s' "$url" | sed -e 's#^[A-Za-z]*://##' -e 's#[/:?].*##')
      vend=""; [ -n "$host" ] && vend=$(mdm_vendor "$host")
      if [ -n "$vend" ]; then DET_MANAGEMENT=$vend; DET_MGMT_SERVER=$host
      else
        DET_MANAGEMENT=other; DET_MGMT_SERVER=$host
        [ -z "$host" ] && not_checked "MDM vendor" admin "$(L "The computer is enrolled in MDM, but the vendor is not shown without admin rights." "Datorn är inskriven i MDM, men leverantören visas inte utan adminrättigheter.")"
      fi
    fi
    for app in "Microsoft Outlook" "Microsoft Word" "Microsoft Excel" "Microsoft Teams" "OneDrive"; do [ -d "/Applications/$app.app" ] && { DET_CLOUD="m365"; break; }; done
    [ "$DET_MANAGEMENT" = intune ] && DET_CLOUD="m365"
    [ -d "/Applications/Google Drive.app" ] && DET_CLOUD="$DET_CLOUD google_workspace"
  else
    DET_IDENTITY=local
    if have realm && run_to 5 realm list 2>/dev/null | grep -qi 'domain-name:'; then DET_IDENTITY=ad; fi
    if have intune-portal || [ -d /opt/microsoft/intune ]; then DET_MANAGEMENT=intune; DET_CLOUD="m365"; fi
  fi
  DET_CLOUD="${DET_CLOUD# }"
}

# macOS versions that still get security updates (Apple patches the newest three). Updated 2026-11: macOS 27 Golden Gate,
# 26 Tahoe and 15 Sequoia. Update this list each autumn when a new macOS comes out. macOS 26 is the last version for Intel Macs.
MAC_SUPPORTED="27 26 15"
MAC_TABLE_DATE="2026-11"   # when MAC_SUPPORTED was last checked; after 18 months the report says the list may be out of date
# mac_os_support VERSION ARCH: one finding about whether this macOS still gets security updates
mac_os_support() {
  local ver="$1" arch="$2" major newest v ok=0 intel="" now months stale=""
  now="${MAC_NOW_YM:-$(date +%Y-%m)}"
  months=$(( (${now%-*} * 12 + 10#${now#*-}) - (${MAC_TABLE_DATE%-*} * 12 + 10#${MAC_TABLE_DATE#*-}) ))
  [ "$months" -gt 18 ] && stale=$(L " (The tool's list of supported versions is from $MAC_TABLE_DATE: check Apple's security releases page.)" " (Verktygets lista över versioner med support är från $MAC_TABLE_DATE: kontrollera Apples sida om säkerhetsuppdateringar.)")
  major="${ver%%.*}"; [ "$major" = 10 ] && major="10.$(echo "$ver" | cut -d. -f2)"
  newest="${MAC_SUPPORTED%% *}"
  for v in $MAC_SUPPORTED; do [ "$v" = "$major" ] && ok=1; done
  case "$major" in 10.*|"") ;; *) [ "$major" -gt "$newest" ] 2>/dev/null && ok=2;; esac
  [ "$arch" = x86_64 ] && intel=$(L " This is an Intel Mac: macOS 26 Tahoe is the last version Apple makes for Intel Macs." " Det här är en Intel-Mac: macOS 26 Tahoe är den sista versionen Apple gör för Intel-Mac.")
  if [ $ok = 2 ]; then
    add Info System "$(L "macOS support" "macOS-support")" "$(L "macOS $ver is newer than the versions this tool knows about, so its support is not checked." "macOS $ver är nyare än de versioner verktyget känner till, så supporten kontrolleras inte.")"
  elif [ $ok = 1 ]; then
    add "$([ -n "$stale" ] && echo Info || echo OK)" System "$(L "macOS support" "macOS-support")" "$(L "macOS $ver still gets security updates from Apple (Apple patches the three newest versions).$([ "$major" != "$newest" ] && [ -n "$intel" ] && printf '%s' "$intel")$stale" "macOS $ver får fortfarande säkerhetsuppdateringar från Apple (Apple uppdaterar de tre senaste versionerna).$([ "$major" != "$newest" ] && [ -n "$intel" ] && printf '%s' "$intel")$stale")" "" "" "" 3
  else
    add Warning System "$(L "macOS support" "macOS-support")" "$(L "macOS $ver no longer gets security updates from Apple (only macOS $(echo "$MAC_SUPPORTED" | sed 's/ /, /g') do). The computer is exposed to new security holes.$intel" "macOS $ver får inte längre säkerhetsuppdateringar från Apple (bara macOS $(echo "$MAC_SUPPORTED" | sed 's/ /, /g') gör det). Datorn är öppen för nya säkerhetshål.$intel")" \
      "$(L "Apple menu > System Settings > General > Software Update: install the newest macOS offered. If no newer macOS is offered, the Mac is too old for it: contact IT about replacing it." "Apple-menyn > Systeminställningar > Allmänt > Programuppdatering: installera den senaste macOS som erbjuds. Erbjuds ingen nyare macOS är datorn för gammal för den: kontakta IT om byte.")" "" "" 6
  fi
}

# intel_print_filters PPDDIR [FILTERDIR]: "printer: program" for every printer driver program that is built only for Intel.
# macOS 27 removes Rosetta when it is installed, and macOS 28 ends Intel code: such a printer then stops printing ("Filter failed").
intel_print_filters() {
  local ppd q f p out
  for ppd in "$1"/*.ppd; do
    [ -f "$ppd" ] || continue
    q=$(basename "$ppd" .ppd)
    tr -d '\r' < "$ppd" | sed -n 's/^\*cupsFilter2\{0,1\}:[[:space:]]*"\(.*\)".*/\1/p' | awk '{print $NF}' | while IFS= read -r f; do
      case "$f" in -|"") continue;; /*) p="$f";; *) p="${2:-/usr/libexec/cups/filter}/$f";; esac
      [ -f "$p" ] || continue
      out=$(file -b "$p" 2>/dev/null)
      case "$out" in *Mach-O*) case "$out" in *arm64*) ;; *) echo "$q: $f";; esac;; esac
    done
  done | sort -u
}
# mac_print_rosetta MAJOR ARCH ROSETTA(1/0) PPDDIR [FILTERDIR]: one finding when a printer driver needs Intel code on an Apple-chip Mac
mac_print_rosetta() {
  local major="$1" arch="$2" ros="$3" list
  [ "$arch" = arm64 ] || return 0
  list=$(intel_print_filters "$4" "${5:-}")
  [ -n "$list" ] || return 0
  if [ "$ros" != 1 ] && [ "$major" -ge 27 ] 2>/dev/null; then
    add Error "$(L Printers Skrivare)" "$(L "Printer driver needs Rosetta" "Skrivardrivrutin kräver Rosetta")" "$(L "These printers have a driver built for Intel Macs. macOS $major removed Rosetta, which ran it, so printing fails (often \"Filter failed\" or \"The printer software is not compatible\")." "De här skrivarna har en drivrutin byggd för Intel-Mac. macOS $major tog bort Rosetta, som körde den, så utskrifter misslyckas (ofta \"Filter failed\" eller \"Skrivarprogrammet är inte kompatibelt\").")" \
      "$(L "Remove the printer and add it again with AirPrint (Use: AirPrint), or install a new driver from the printer maker. Stopgap (IT): softwareupdate --install-rosetta --agree-to-license" "Ta bort skrivaren och lägg till den igen med AirPrint (Använd: AirPrint), eller installera en ny drivrutin från tillverkaren. Tillfälligt (IT): softwareupdate --install-rosetta --agree-to-license")" "$list" "printer" 9
  else
    add Info "$(L Printers Skrivare)" "$(L "Printer driver needs Rosetta" "Skrivardrivrutin kräver Rosetta")" "$(L "These printers have a driver built for Intel Macs. It works through Rosetta today, but macOS 28 (autumn 2027) ends Intel code, and then they stop printing." "De här skrivarna har en drivrutin byggd för Intel-Mac. Den fungerar via Rosetta i dag, men macOS 28 (hösten 2027) slutar köra Intel-kod, och då slutar de skriva ut.")" \
      "$(L "Before macOS 28: add the printers again with AirPrint, or install a driver for Apple chips from the printer maker." "Före macOS 28: lägg till skrivarna igen med AirPrint, eller installera en drivrutin för Apple-chip från tillverkaren.")" "$list" "printer" 4
  fi
}

# ---------------------------------------------------------------- hardware checks (memory, refresh rate, boot mode, hardware errors, BIOS age)
# All of them only read. Parsers read text on stdin and print simple "a|b|c" rows, so they can be tested with sample output.
# dmi_mem_parse: stdin is "dmidecode -t memory"; prints "LOCATOR|BANK|SIZE|RATED|CONFIGURED" per memory slot (SIZE is "empty" for an empty slot)
dmi_mem_parse() {
  awk '
    function flush() { if (inmem) print loc "|" bank "|" size "|" spd "|" cfg; inmem = 0 }
    function num(s,   a) { split(s, a, " "); return (a[1] ~ /^[0-9]+$/) ? a[1] : "" }
    /^[^ \t]/ { flush(); if ($0 ~ /^Memory Device/) { inmem = 1; loc = ""; bank = ""; size = ""; spd = ""; cfg = "" }; next }
    inmem { v = $0; sub(/^[ \t]+/, "", v)
      if (v ~ /^Locator:/) { sub(/^Locator: */, "", v); loc = v }
      else if (v ~ /^Bank Locator:/) { sub(/^Bank Locator: */, "", v); bank = v }
      else if (v ~ /^Size:/) { sub(/^Size: */, "", v); size = (v ~ /No Module/ ? "empty" : v) }
      else if (v ~ /^Speed:/) { sub(/^Speed: */, "", v); spd = num(v) }
      else if (v ~ /^Configured (Memory|Clock) Speed:/) { sub(/^[^:]*: */, "", v); cfg = num(v) } }
    END { flush() }'
}
# dmi_mem_analyze: stdin is the dmi_mem_parse table; prints "STICKS LOW RATED CONFIGURED CHANNELS USED_CHANNELS UNCLEAR SHARED"
# (LOW = sticks running more than 5 % under their rating; a channel is only named when the locator says so: ChannelA, DIMM_A1 ...)
dmi_mem_analyze() {
  awk -F'|' '
    function chan(loc, bank,   s, p, c) {
      p = ""
      s = toupper(loc); if (match(s, /CONTROLLER[ _-]?[0-9]/)) p = substr(s, RSTART + RLENGTH - 1, 1)
      s = toupper(bank)
      if (match(s, /CHANNEL[ _-]?[A-D0-9]/)) return p substr(s, RSTART + RLENGTH - 1, 1)
      s = toupper(loc)
      if (match(s, /CHANNEL[ _-]?[A-D0-9]/)) return p substr(s, RSTART + RLENGTH - 1, 1)
      if (match(s, /^(DIMM|DDR[0-9]?)[ _-]?[A-D][0-9]$/)) return substr(s, RLENGTH - 1, 1)
      return ""
    }
    { k = chan($1, $2); if (k != "") known[k] = 1
      if ($3 == "empty") next
      n++
      if (k == "") unclear = 1; else cnt[k]++
      if ($4 != "" && (rated == "" || $4 + 0 > rated + 0)) rated = $4
      if ($5 != "" && (conf == "" || $5 + 0 < conf + 0)) conf = $5
      if ($4 != "" && $5 != "" && ($5 + 0) * 100 < ($4 + 0) * 95) low++ }
    END { for (k in known) kn++
      for (k in cnt) { pc++; if (cnt[k] >= 2) same = same (same == "" ? "" : ",") substr(k, length(k), 1) }
      print n + 0, low + 0, (rated == "" ? "-" : rated), (conf == "" ? "-" : conf), kn + 0, pc + 0, unclear + 0, (same == "" ? "-" : same) }'
}
# linux_ram_check: speed against rating (XMP/EXPO off) and sticks on the same channel. dmidecode only works as root.
linux_ram_check() {
  local t out tab ts tc n low rated conf kn pc unclear same unit=MHz why
  t="$(L "Memory speed and channels" "Minnets hastighet och kanaler")"
  if ! have dmidecode; then
    why="$(L "dmidecode is not installed." "Programmet dmidecode saknas.")"
    if [ $IS_ROOT = 1 ]; then add Info "$(L Hardware Hårdvara)" "$t" "$(L "Memory speed could not be read: dmidecode is not installed." "Minnets hastighet kunde inte läsas: dmidecode saknas.")"; not_checked "$t" missing_command "$why"
    else add Skipped "$(L Hardware Hårdvara)" "$t" "$(L "Needs root (sudo) and dmidecode." "Kräver root (sudo) och dmidecode.")" "" "" "" 5 admin; not_checked "$t" admin "$(L "Memory details need root." "Minnesuppgifter kräver root.")"; fi
    return 0
  fi
  out=$(run_to 10 dmidecode -t memory 2>/dev/null)
  case "$out" in *"Memory Device"*) ;; *)
    if [ $IS_ROOT = 1 ]; then add Info "$(L Hardware Hårdvara)" "$t" "$(L "The computer gives no memory details (a virtual machine?)." "Datorn ger inga minnesuppgifter (en virtuell maskin?).")"
    else add Skipped "$(L Hardware Hårdvara)" "$t" "$(L "Needs root (sudo): memory details are not readable by a standard user." "Kräver root (sudo): minnesuppgifter kan inte läsas av en vanlig användare.")" "" "" "" 5 admin; not_checked "$t" admin "$(L "Memory details need root." "Minnesuppgifter kräver root.")"; fi
    return 0;; esac
  case "$out" in *"MT/s"*) unit="MT/s";; esac
  tab=$(printf '%s\n' "$out" | dmi_mem_parse)
  read -r n low rated conf kn pc unclear same <<EOF2
$(printf '%s\n' "$tab" | dmi_mem_analyze)
EOF2
  [ "${n:-0}" -ge 1 ] 2>/dev/null || { add Info "$(L Hardware Hårdvara)" "$t" "$(L "No memory sticks are listed." "Inga minnesmoduler listas.")"; return 0; }
  ts="$(L "Memory speed (XMP/EXPO)" "Minnets hastighet (XMP/EXPO)")"; tc="$(L "Memory channels" "Minneskanaler")"
  local det; det=$(printf '%s\n' "$tab" | awk -F'|' -v u="$unit" -v rt="$(L rated märkt)" -v rn="$(L running går)" '$3!="empty"{print $1 " (" $2 "): " $3 ", " rt " " ($4=="" ? "?" : $4) " " u ", " rn " " ($5=="" ? "?" : $5) " " u}')
  if [ "$low" -ge 1 ]; then
    add Warning "$(L Hardware Hårdvara)" "$ts" "$(L "The memory is rated for $rated $unit but runs at $conf $unit. The memory profile (XMP, EXPO or DOCP) is probably off, so the computer is slower than it could be." "Minnet är gjort för $rated $unit men går på $conf $unit. Minnesprofilen (XMP, EXPO eller DOCP) är nog avstängd, så datorn är långsammare än den kan vara.")" \
      "$(L "Restart into the BIOS/UEFI setup and turn on XMP, EXPO or DOCP. Ask IT first if the computer is managed." "Starta om till BIOS/UEFI-inställningarna och slå på XMP, EXPO eller DOCP. Fråga IT först om datorn är hanterad.")" "$det" "slow" 6
  elif [ "$conf" != "-" ]; then
    add OK "$(L Hardware Hårdvara)" "$ts" "$(L "The memory runs at $conf $unit." "Minnet går på $conf $unit.")" "" "$det"
  else
    add Info "$(L Hardware Hårdvara)" "$ts" "$(L "The running speed of the memory is not reported, so it was not compared with the rating." "Minnets verkliga hastighet rapporteras inte, så den jämfördes inte med märkvärdet.")" "" "$det"
  fi
  if [ "$unclear" = 0 ] && [ "$kn" -ge 2 ] && [ "$n" -ge 2 ] && [ "$pc" -lt "$kn" ] && [ "$pc" -lt "$n" ]; then
    add Warning "$(L Hardware Hårdvara)" "$tc" "$(L "Memory sticks share channel $same while another channel is empty, so the memory runs in single-channel mode (slower)." "Minnesmoduler delar kanal $same medan en annan kanal är tom, så minnet går i enkanalsläge (långsammare).")" \
      "$(L "Move the sticks as the motherboard manual says for dual channel (often slots A2 and B2). Ask IT first if the computer is managed." "Flytta modulerna enligt moderkortets manual för dubbla kanaler (ofta plats A2 och B2). Fråga IT först om datorn är hanterad.")" "$det" "slow" 6
  elif [ "$unclear" = 0 ] && [ "$kn" -ge 2 ] && [ "$n" -eq 1 ]; then
    add Info "$(L Hardware Hårdvara)" "$tc" "$(L "Only one memory stick is installed, so the memory runs in single-channel mode. A second matching stick makes it faster." "Bara en minnesmodul är isatt, så minnet går i enkanalsläge. En andra likadan modul gör det snabbare.")" "" "$det"
  elif [ "$unclear" = 0 ] && [ "$kn" -ge 2 ]; then
    add OK "$(L Hardware Hårdvara)" "$tc" "$(L "The memory sticks are spread over $pc channels." "Minnesmodulerna är fördelade på $pc kanaler.")" "" "$det"
  fi
}
# xrandr_parse: stdin is "xrandr --current"; prints "OUTPUT|RESOLUTION|CURRENT_HZ|HIGHEST_HZ_AT_THAT_RESOLUTION" (whole numbers) per connected screen
xrandr_parse() {
  awk '
    /^[^ \t]/ { out = ""; if ($2 == "connected") out = $1; next }
    out != "" && $1 ~ /^[0-9]+x[0-9]+$/ {
      cur = ""; max = 0
      for (i = 2; i <= NF; i++) { t = $i; star = (t ~ /\*/); gsub(/[*+]/, "", t)
        if (t ~ /^[0-9]+([.][0-9]+)?$/) { if (t + 0 > max) max = t + 0; if (star) cur = t + 0 } }
      if (cur != "") printf "%s|%s|%d|%d\n", out, $1, cur + 0.5, max + 0.5
    }'
}
# linux_refresh_rate: warns when a screen runs at about 60 Hz while the same resolution can do 100 Hz or more
linux_refresh_rate() {
  local t out="" rows o r c m bad="" list="" area
  t="$(L "Display refresh rate" "Skärmens uppdateringsfrekvens")"; area="$(L Display Skärm)"
  if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
    add Info "$area" "$t" "$(L "No graphical session was found (started over SSH or with sudo?), so the refresh rate was not checked." "Ingen grafisk session hittades (startad via SSH eller med sudo?), så uppdateringsfrekvensen kontrollerades inte.")"; return 0
  fi
  have xrandr && [ -n "${DISPLAY:-}" ] && out=$(run_to 5 xrandr --current 2>/dev/null)
  rows=$(printf '%s\n' "$out" | xrandr_parse)
  if [ -z "$rows" ]; then
    have xrandr || not_checked "$t" missing_command "$(L "xrandr is not installed." "xrandr saknas.")"
    add Info "$area" "$t" "$(L "The refresh rate could not be read: xrandr is missing or gives no data (as on Wayland). Check Settings > Displays." "Uppdateringsfrekvensen kunde inte läsas: xrandr saknas eller ger inga uppgifter (som på Wayland). Kolla Inställningar > Skärmar.")"; return 0
  fi
  while IFS='|' read -r o r c m; do
    list="$list$o: $r, $c Hz (max $m Hz)"$'\n'
    [ "$c" -le 62 ] && [ "$m" -ge 100 ] && bad="$bad $o ($c Hz, $(L "can do" "klarar") $m Hz)"
  done <<EOF2
$rows
EOF2
  if [ -n "$bad" ]; then
    add Warning "$area" "$t" "$(L "A screen runs at 60 Hz but can do much more at the same resolution:$bad. Motion looks less smooth than it could." "En skärm går på 60 Hz men klarar mycket mer med samma upplösning:$bad. Rörelser ser mindre mjuka ut än de kan göra.")" \
      "$(L "Settings > Displays > Refresh Rate: pick the highest rate. If it is not offered, check the cable and port (DisplayPort or HDMI 2.x)." "Inställningar > Skärmar > Uppdateringsfrekvens: välj den högsta. Finns den inte: kolla kabel och port (DisplayPort eller HDMI 2.x).")" "$list" "display" 6
  else add OK "$area" "$t" "$(L "The screens run at their highest refresh rate for the current resolution (or only offer one)." "Skärmarna går på sin högsta uppdateringsfrekvens för nuvarande upplösning (eller erbjuder bara en).")" "" "$list"; fi
}
# linux_boot_mode: UEFI or legacy BIOS, and the partition table of the disk that holds / (Info only: Linux works with both)
linux_boot_mode() {
  local efi="${DUBAR_EFI:-/sys/firmware/efi}" mode src pt="" ptn
  if [ -d "$efi" ]; then mode=UEFI; else mode="$(L "legacy BIOS" "gammalt BIOS-läge")"; fi
  if have findmnt && have lsblk; then
    src=$(run_to 5 findmnt -no SOURCE / 2>/dev/null); src=${src%%[[]*}
    case "$src" in /dev/*) pt=$(run_to 5 lsblk -s -no TYPE,PTTYPE "$src" 2>/dev/null | awk '$1=="disk"{print $2; exit}');; esac
  fi
  case "$pt" in gpt) ptn=GPT;; dos|mbr) ptn="MBR";; "") ptn="";; *) ptn="$pt";; esac
  add Info "$(L Hardware Hårdvara)" "$(L "Boot mode and partition table" "Startläge och partitionstabell")" "$(L "The computer started in $mode mode.$([ -n "$ptn" ] && echo " The system disk uses $ptn." || echo " The partition table of the system disk could not be read.") Linux works with both; nothing needs to be changed." "Datorn startade i $mode-läge.$([ -n "$ptn" ] && echo " Systemdisken använder $ptn." || echo " Systemdiskens partitionstabell kunde inte läsas.") Linux fungerar med båda; inget behöver ändras.")" "" "${src:+$src ($ptn)}"
}
# linux_hw_errors: machine-check, memory (EDAC) and PCIe errors in the kernel log of this boot, and the EDAC counters
linux_hw_errors() {
  local t log="" edac="${DUBAR_EDAC:-/sys/devices/system/edac/mc}" f v ce=0 ue=0 any=0 hits bad nb nh txt det
  t="$(L "Hardware errors" "Hårdvarufel")"
  have journalctl && log=$(run_to 10 journalctl -k -b --no-pager -q 2>/dev/null)
  [ -z "$log" ] && have dmesg && log=$(run_to 5 dmesg 2>/dev/null)
  for f in "$edac"/mc*/ce_count; do [ -r "$f" ] && { v=$(cat "$f" 2>/dev/null); case "$v" in ''|*[!0-9]*) ;; *) ce=$((ce + 10#$v)); any=1;; esac; }; done
  for f in "$edac"/mc*/ue_count; do [ -r "$f" ] && { v=$(cat "$f" 2>/dev/null); case "$v" in ''|*[!0-9]*) ;; *) ue=$((ue + 10#$v)); any=1;; esac; }; done
  if [ -z "$log" ] && [ $any = 0 ]; then
    if [ $IS_ROOT = 1 ]; then add Info "$(L Hardware Hårdvara)" "$t" "$(L "The kernel log could not be read (no journalctl or dmesg output)." "Kärnloggen kunde inte läsas (ingen utdata från journalctl eller dmesg).")"; not_checked "$t" missing_command "$(L "No kernel log available." "Ingen kärnlogg tillgänglig.")"
    else add Skipped "$(L Hardware Hårdvara)" "$t" "$(L "Needs root (sudo) or membership of the group systemd-journal or adm to read the kernel log." "Kräver root (sudo) eller medlemskap i gruppen systemd-journal eller adm för att läsa kärnloggen.")" "" "" "" 5 admin; not_checked "$t" admin "$(L "The kernel log needs root." "Kärnloggen kräver root.")"; fi
    return 0
  fi
  hits=$(printf '%s\n' "$log" | grep -E 'Hardware Error|Machine [Cc]heck|PCIe Bus Error|AER: .*[Ee]rror|MEMORY ERROR|EDAC [A-Za-z0-9_]+: .*[ :](CE|UE)[ :]|mce: .*(error|logged)')
  bad=$(printf '%s\n' "$hits" | grep -E '[Uu]ncorrect|[Ff]atal|Machine Check Exception|[ :]UE[ :]')
  nh=0; nb=0; [ -n "$hits" ] && nh=$(printf '%s\n' "$hits" | wc -l | tr -d ' '); [ -n "$bad" ] && nb=$(printf '%s\n' "$bad" | wc -l | tr -d ' ')
  det=$(printf '%s\n%s\n' "$bad" "$hits" | awk 'NF && !s[$0]++' | head -8)
  [ $any = 1 ] && det="${det:+$det
}EDAC: corrected $ce, uncorrected $ue"
  if [ "$nb" -ge 1 ] || [ "$ue" -ge 1 ]; then
    txt="$(L "Serious hardware errors (uncorrected or fatal) were logged since the last boot: $nb in the kernel log, $ue uncorrected memory errors counted. This points to failing memory, CPU, disk or a PCIe device." "Allvarliga hårdvarufel (inte korrigerade eller ödesdigra) loggades sedan senaste start: $nb i kärnloggen, $ue ej korrigerade minnesfel räknade. Det tyder på felande minne, processor, disk eller PCIe-enhet.")"
    add Warning "$(L Hardware Hårdvara)" "$t" "$txt" "$(L "Save the report and contact IT. Run a memory test (memtest86) and check the disks." "Spara rapporten och kontakta IT. Kör ett minnestest (memtest86) och kolla diskarna.")" "$det" "slow" 8
  elif [ "$nh" -ge 1 ] || [ "$ce" -ge 1 ]; then
    add Info "$(L Hardware Hårdvara)" "$t" "$(L "Corrected hardware errors were logged since the last boot ($nh in the kernel log, $ce corrected memory errors counted). The hardware fixed them itself, but many of them can be an early sign of a fault." "Korrigerade hårdvarufel loggades sedan senaste start ($nh i kärnloggen, $ce korrigerade minnesfel räknade). Hårdvaran rättade dem själv, men många kan vara ett tidigt tecken på fel.")" "" "$det"
  else
    add OK "$(L Hardware Hårdvara)" "$t" "$(L "No hardware errors (machine check, memory or PCIe) in the kernel log since the last boot." "Inga hårdvarufel (machine check, minne eller PCIe) i kärnloggen sedan senaste start.")"
  fi
}
# linux_bios_age: BIOS date from /sys/class/dmi/id (readable without root); no online check
linux_bios_age() {
  local d="${DUBAR_DMI:-/sys/class/dmi/id}" bd bv prod y m now months t
  bd=$(cat "$d/bios_date" 2>/dev/null); bv=$(cat "$d/bios_version" 2>/dev/null); prod=$(cat "$d/product_name" 2>/dev/null)
  [ -n "$bd" ] || return 0
  case "$prod" in *Virtual*|*VMware*|*KVM*|*QEMU*|*"Standard PC"*|*HVM*|*Bochs*) return 0;; esac
  case "$bd" in
    [0-9][0-9]/[0-9][0-9]/[0-9][0-9][0-9][0-9]) m=${bd%%/*}; y=${bd##*/};;
    [0-9][0-9]/[0-9][0-9]/[0-9][0-9]) m=${bd%%/*}; y=20${bd##*/};;
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) y=${bd%%-*}; m=${bd#*-}; m=${m%%-*};;
    *) return 0;;
  esac
  now="${BIOS_NOW_YM:-$(date +%Y-%m)}"
  months=$(( (10#${now%-*} * 12 + 10#${now#*-}) - (10#$y * 12 + 10#$m) ))
  t="$(L "BIOS/UEFI age" "BIOS/UEFI:ns ålder")"
  if [ "$months" -ge 36 ]; then
    add Info "$(L Hardware Hårdvara)" "$t" "$(L "The BIOS/UEFI is from $y-$m (version ${bv:-unknown}), about $((months / 12)) years old. D.U.B.A.R. does not check online, but a newer version may fix bugs and security holes." "BIOS/UEFI är från $y-$m (version ${bv:-okänd}), ungefär $((months / 12)) år gammal. D.U.B.A.R. kollar inte online, men en nyare version kan rätta fel och säkerhetshål.")" \
      "$(L "Look at the maker's support page for a newer BIOS/UEFI. Ask IT first if the computer is managed." "Titta på tillverkarens supportsida efter ett nyare BIOS/UEFI. Fråga IT först om datorn är hanterad.")"
  else add OK "$(L Hardware Hårdvara)" "$t" "$(L "The BIOS/UEFI is from $y-$m (version ${bv:-unknown})." "BIOS/UEFI är från $y-$m (version ${bv:-okänd}).")"; fi
}
# mac_memory_check ARCH TEXT: TEXT is system_profiler SPMemoryDataType. Apple silicon: Info. Intel: a warning only for sticks of different speeds.
mac_memory_check() {
  local arch="$1" txt="$2" rows n sp sz t det
  t="$(L "Memory" "Minne")"
  rows=$(printf '%s\n' "$txt" | awk '
    function val(s) { sub(/^[^:]*: */, "", s); return s }
    /^ +[^ ].*:[ ]*$/ { h = $0; sub(/^ +/, "", h); sub(/:[ ]*$/, "", h); if (h ~ /DIMM|BANK /) { slot = h; order[++k] = h } else slot = ""; next }
    slot != "" && /^ +(Size|Storlek):/ { v = val($0); size[slot] = (v ~ /Empty|Tom/ ? "empty" : v) }
    slot != "" && /^ +(Speed|Hastighet):/ { spd[slot] = val($0) }
    END { for (i = 1; i <= k; i++) if (size[order[i]] != "" && size[order[i]] != "empty") print order[i] "|" size[order[i]] "|" spd[order[i]] }')
  det=$(printf '%s\n' "$txt" | sed -e '/^ *$/d' -e 's/^ *//' | grep -vE 'Serial|Serienummer' | head -20)
  if [ -z "$rows" ]; then
    if [ "$arch" = arm64 ]; then add Info "$(L Hardware Hårdvara)" "$t" "$(L "Apple silicon: the memory is part of the chip (unified memory). It cannot be upgraded or mixed." "Apple silicon: minnet sitter i chippet (delat minne). Det går inte att bygga ut eller blanda.")" "" "$det"
    else add Info "$(L Hardware Hårdvara)" "$t" "$(L "The memory is not in separate sticks (soldered) or the details are not shown." "Minnet sitter inte i separata moduler (fastlött) eller så visas inga uppgifter.")" "" "$det"; fi
    return 0
  fi
  n=$(printf '%s\n' "$rows" | wc -l | tr -d ' ')
  sp=$(printf '%s\n' "$rows" | cut -d'|' -f3 | sort -u | wc -l | tr -d ' ')
  sz=$(printf '%s\n' "$rows" | cut -d'|' -f2 | sort -u | wc -l | tr -d ' ')
  det=$(printf '%s\n' "$rows" | awk -F'|' '{print $1 ": " $2 ", " $3}')
  if [ "$sp" -ge 2 ]; then
    add Warning "$(L Hardware Hårdvara)" "$t" "$(L "The memory sticks have different speeds, so all of them run at the slowest one." "Minnesmodulerna har olika hastighet, så alla går på den långsammaste.")" "$(L "Use sticks of the same size and speed. Ask IT." "Använd moduler med samma storlek och hastighet. Fråga IT.")" "$det" "slow" 5
  elif [ "$sz" -ge 2 ]; then
    add Info "$(L Hardware Hårdvara)" "$t" "$(L "$n memory sticks of different sizes (same speed)." "$n minnesmoduler med olika storlek (samma hastighet).")" "" "$det"
  else add OK "$(L Hardware Hårdvara)" "$t" "$(L "$n memory sticks of the same size and speed." "$n minnesmoduler med samma storlek och hastighet.")" "" "$det"; fi
}
# mac_display_hz: stdin is system_profiler SPDisplaysDataType; prints "NAME|HZ" for every display that shows a rate (e.g. "@ 60.00Hz")
mac_display_hz() {
  awk '
    /^        [^ ].*:[ ]*$/ { name = $0; sub(/^ +/, "", name); sub(/:[ ]*$/, "", name); next }
    name != "" && /@ *[0-9.]+ *[Hh][Zz]/ && !(name in seen) { hz = $0; sub(/.*@ */, "", hz); sub(/ *[Hh][Zz].*/, "", hz); seen[name] = 1; printf "%s|%d\n", name, hz + 0.5 }'
}

echo ""
echo "$(L "  Running checks for: $(symptom_names)   (admin/root: $([ $IS_ROOT = 1 ] && echo yes || echo no))" "  Kör kontroller för: $(symptom_names)   (admin/root: $([ $IS_ROOT = 1 ] && echo ja || echo nej))")"

# ================================================================= BASIC INFO
SPT="SPHardwareDataType"
should display keys && SPT="$SPT SPDisplaysDataType"; should audio keys office && SPT="$SPT SPAudioDataType"
should network office signin && SPT="$SPT SPAirPortDataType"; should bluetooth audio && SPT="$SPT SPBluetoothDataType"
should camera office && SPT="$SPT SPCameraDataType"; should slow display && SPT="$SPT SPPowerDataType"
should slow display && SPT="$SPT SPMemoryDataType"
# shellcheck disable=SC2086  # a list of data type names
sp_start $SPT
step "$(L "Basic computer info" "Grundinfo om datorn")"
if [ "$OS" = "Darwin" ]; then
  HW=$(sp SPHardwareDataType)
  # system_profiler output follows the macOS language; the Swedish labels are matched too
  MODEL=$(echo "$HW" | awk -F': ' '/Model Name|Modellnamn/{print $2; exit}')
  MODELID=$(sysctl -n hw.model 2>/dev/null)
  fact "macOS" "$(sw_vers -productVersion) ($(sw_vers -buildVersion))"
  mac_os_support "$(sw_vers -productVersion)" "$(uname -m)"
  fact "$(L "Model" "Modell")" "$MODEL ($MODELID)"
  fact "Chip" "$(echo "$HW" | awk -F': ' '/Chip|Processor Name/{print $2; exit}')"
  fact "$(L "Serial number" "Serienummer")" "$(echo "$HW" | awk -F': ' '/Serial Number/{print $2; exit}')"
  BOOT=$(sysctl -n kern.boottime 2>/dev/null | sed -n 's/^{ sec = \([0-9]*\),.*/\1/p')   # "{ sec = 1794..., usec = 79080 } Mon Nov ..."
  IS_LAPTOP=0; echo "$MODEL" | grep -qi book && IS_LAPTOP=1
else
  # shellcheck disable=SC1091
  . /etc/os-release 2>/dev/null
  MODEL="$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) $(cat /sys/class/dmi/id/product_name 2>/dev/null)"
  fact "Linux" "$(L "${PRETTY_NAME:-unknown} (kernel $(uname -r))" "${PRETTY_NAME:-okänt} (kärna $(uname -r))")"
  fact "$(L "Model" "Modell")" "$MODEL"
  fact "BIOS" "$(cat /sys/class/dmi/id/bios_version 2>/dev/null) ($(cat /sys/class/dmi/id/bios_date 2>/dev/null))"
  BOOT=$((NOW_EPOCH - $(cut -d. -f1 /proc/uptime)))
  IS_LAPTOP=0; ls /sys/class/power_supply/BAT* >/dev/null 2>&1 && IS_LAPTOP=1
  # chassis types from SMBIOS: 8-10 portable/laptop/notebook, 14 sub-notebook, 30-32 tablet/convertible/detachable
  case "$(cat /sys/class/dmi/id/chassis_type 2>/dev/null)" in 8|9|10|11|14|30|31|32) IS_LAPTOP=1;; esac
fi
[ "$ANON" = 1 ] && fact "$(L "Anonymized" "Anonymiserad")" "$(L "yes - names, addresses and IDs are replaced with codes" "ja - namn, adresser och ID:n är utbytta mot koder")"
fact "$(L "Computer" "Dator")" "$HOST"; fact "$(L "User" "Användare")" "$(id -un)"; fact "$(L "Type" "Typ")" "$(L "$([ $IS_LAPTOP = 1 ] && echo Laptop || echo Desktop)" "$([ $IS_LAPTOP = 1 ] && echo Bärbar || echo Stationär)")"
[ -n "$BOOT" ] && { fact "$(L "Last boot" "Senaste start")" "$(fmt_epoch "$BOOT")"; event "$BOOT" "$(L "Restart" "Omstart")" "$(L "Last boot of the computer" "Senaste start av datorn")"; }
UP_DAYS=$(( (NOW_EPOCH - ${BOOT:-$NOW_EPOCH}) / 86400 ))
if [ $UP_DAYS -gt 7 ]; then
  add Warning System "$(L "Not restarted in a long time" "Datorn har inte startats om på länge")" "$(L "The computer has been running for $UP_DAYS days without a restart. $([ $IS_LAPTOP = 1 ] && echo "Closing the lid doesn't count." || echo "Sleep doesn't count.")" "Datorn har varit igång i $UP_DAYS dagar utan omstart. $([ $IS_LAPTOP = 1 ] && echo "Att fälla ner locket räknas inte." || echo "Viloläge räknas inte.")")" \
    "$(L "Restart the computer fully and try again." "Starta om datorn helt och testa igen.")" "" "$ALL" 6
else add OK System "$(L "Not restarted in a long time" "Datorn har inte startats om på länge")" "$(L "Last restart $UP_DAYS days ago." "Senaste omstart för $UP_DAYS dagar sedan.")"; fi

TD_EPOCH=$(to_epoch "$TOOL_DATE")
if [ -n "$TD_EPOCH" ] && [ $(( (NOW_EPOCH - TD_EPOCH) / 86400 )) -gt 365 ]; then
  AGE_M=$(( (NOW_EPOCH - TD_EPOCH) / 86400 / 30 ))
  add Info "$(L Tool Verktyget)" "$(L "This D.U.B.A.R. is old" "Den här D.U.B.A.R. är gammal")" "$(L "This copy of D.U.B.A.R. (version $TOOL_VERSION) is from $TOOL_DATE, $AGE_M months ago. $([ "$OS" = Darwin ] && echo macOS || echo Linux) has changed since then, so some checks and dates may be out of date." "Den här kopian av D.U.B.A.R. (version $TOOL_VERSION) är från $TOOL_DATE, för $AGE_M månader sedan. $([ "$OS" = Darwin ] && echo macOS || echo Linux) har ändrats sedan dess, så vissa kontroller och datum kan vara inaktuella.")" \
    "$(L "Check for a newer version of D.U.B.A.R. and copy it to the stick." "Kolla om det finns en nyare version av D.U.B.A.R. och kopiera den till stickan.")" "" "" 2
fi

if [ "$OS" = "Linux" ] && [ -f /var/run/reboot-required ]; then
  add Warning System "$(L "A restart is pending" "En omstart väntar")" "$(L "The system is waiting for a restart after updates ($(tr '\n' ' ' < /var/run/reboot-required.pkgs 2>/dev/null))." "Systemet väntar på omstart efter uppdateringar ($(tr '\n' ' ' < /var/run/reboot-required.pkgs 2>/dev/null)).")" "$(L "Restart the computer." "Starta om datorn.")" "" "$ALL" 8
fi

# ---------------------------------------------------------------- detection of identity, management and cloud
detect

# ---------------------------------------------------------------- disk
step "$(L "Disk space and disk health" "Diskutrymme och diskens hälsa")"
read -r DSIZE DFREE <<EOF
$(df -Pk / | awk 'NR==2{print $2, $4}')
EOF
if [ "$OS" = "Darwin" ]; then
  # On APFS the volumes share space; the "Data" volume shows the real free space
  read -r DSIZE DFREE <<EOF
$(df -Pk /System/Volumes/Data 2>/dev/null | awk 'NR==2{print $2, $4}')
EOF
fi
if [ -n "$DSIZE" ] && [ "$DSIZE" -gt 0 ]; then
  PCT=$((100 * DFREE / DSIZE)); GBF=$((DFREE / 1048576)); GBT=$((DSIZE / 1048576))
  if [ $PCT -lt 10 ] || [ $GBF -lt 10 ]; then
    add Error System "$(L "Free disk space" "Ledigt diskutrymme")" "$(L "The disk is almost full: $GBF GB free of $GBT GB ($PCT %). This makes the computer slow and blocks updates." "Disken är nästan full: $GBF GB ledigt av $GBT GB ($PCT %). Det gör datorn långsam och stoppar uppdateringar.")" \
      "$(L "$([ "$OS" = Darwin ] && echo 'Apple menu > System Settings > General > Storage. Empty the Trash and Downloads.' || echo 'Delete large files in Downloads and empty the trash.')" "$([ "$OS" = Darwin ] && echo 'Apple-menyn > Systeminställningar > Allmänt > Lagring. Töm papperskorgen och Hämtade filer.' || echo 'Ta bort stora filer i Hämtade filer och töm papperskorgen.')")" "" "slow office" 7
  elif [ $PCT -lt 20 ]; then add Warning System "$(L "Free disk space" "Ledigt diskutrymme")" "$(L "$GBF GB free of $GBT GB ($PCT %)." "$GBF GB ledigt av $GBT GB ($PCT %).")" "$(L "Clean up files you don't need." "Rensa bort filer som inte behövs.")" "" "slow"
  else add OK System "$(L "Free disk space" "Ledigt diskutrymme")" "$(L "$GBF GB free of $GBT GB ($PCT %)." "$GBF GB ledigt av $GBT GB ($PCT %).")"; fi
fi
if [ "$OS" = "Darwin" ]; then
  SMART=$(diskutil info disk0 2>/dev/null | awk -F': *' '/SMART Status/{print $2}')
  case "$SMART" in Verified|"") add OK System "$(L "Disk health" "Diskens hälsa")" "$(L "SMART status: ${SMART:-not available}." "SMART-status: ${SMART:-ej tillgänglig}.")";;
    *) add Error System "$(L "Disk health" "Diskens hälsa")" "$(L "SMART status: $SMART. The disk may be about to fail." "SMART-status: $SMART. Disken kan vara på väg att gå sönder.")" "$(L "Back up your files and contact IT." "Säkerhetskopiera och kontakta IT.")" "" "slow" 9;; esac
elif have smartctl && [ $IS_ROOT = 1 ]; then
  BAD=""; for d in $(lsblk -dno NAME,TYPE 2>/dev/null | awk '$2=="disk"{print $1}'); do smartctl -H "/dev/$d" 2>/dev/null | grep -qiE 'FAILED|BAD' && BAD="$BAD $d"; done
  if [ -n "$BAD" ]; then add Error System "$(L "Disk health" "Diskens hälsa")" "$(L "SMART reports errors on:$BAD." "SMART rapporterar fel på:$BAD.")" "$(L "Back up your files and contact IT." "Säkerhetskopiera och kontakta IT.")" "" "slow" 9
  else add OK System "$(L "Disk health" "Diskens hälsa")" "$(L "SMART reports no errors." "SMART rapporterar inga fel.")"; fi
elif [ $IS_ROOT = 1 ]; then add Info System "$(L "Disk health (SMART)" "Diskens hälsa (SMART)")" "$(L "smartctl is not installed, so disk health could not be read." "Programmet smartctl saknas, så diskens hälsa kunde inte läsas.")"
else add Skipped System "$(L "Disk health (SMART)" "Diskens hälsa (SMART)")" "$(L "Needs root (sudo) and smartctl." "Kräver root (sudo) och smartctl.")" "" "" "" 5 admin; fi

# ---------------------------------------------------------------- clock
step "$(L "Clock and time sync" "Klocka och tidssynk")"
SDATE=$(curl -sI --max-time 8 https://login.microsoftonline.com 2>/dev/null | awk -F': ' 'tolower($1)=="date"{print $2}' | tr -d '\r')
SE=""; CLOCK_DIFF=""   # CLOCK_DIFF (seconds, empty when unknown) is judged again in the identity ladder, id.5
if [ -n "$SDATE" ]; then
  if [ "$OS" = "Darwin" ]; then SE=$(LC_ALL=C date -j -u -f "%a, %d %b %Y %H:%M:%S GMT" "$SDATE" +%s 2>/dev/null); else SE=$(date -d "$SDATE" +%s 2>/dev/null); fi
fi
if [ -n "$SE" ]; then
  DIFF=$(( $(date +%s) - SE )); ADIFF=${DIFF#-}; CLOCK_DIFF=$DIFF
  if [ "$ADIFF" -gt 300 ]; then add Error System "$(L "Clock is correct" "Klockan går rätt")" "$(L "The clock is $DIFF seconds off from Microsoft's servers. A wrong clock causes strange errors with sign-in, MFA and certificates." "Klockan skiljer $DIFF sekunder från Microsofts servrar. Fel tid ger konstiga fel vid inloggning, MFA och certifikat.")" "$(L "Turn on automatic time: $([ "$OS" = Darwin ] && echo 'System Settings > General > Date & Time' || echo 'timedatectl set-ntp true / Settings > Date & Time')." "Slå på automatisk tid: $([ "$OS" = Darwin ] && echo 'Systeminställningar > Allmänt > Datum och tid' || echo 'timedatectl set-ntp true / Inställningar > Datum och tid').")" "" "signin office network" 9
  elif [ "$ADIFF" -gt 60 ]; then add Warning System "$(L "Clock is correct" "Klockan går rätt")" "$(L "The clock is $DIFF seconds off." "Klockan skiljer $DIFF sekunder.")" "$(L "Turn on automatic time." "Slå på automatisk tid.")" "" "signin"
  else add OK System "$(L "Clock is correct" "Klockan går rätt")" "$(L "The clock is correct (off by $DIFF s)." "Klockan stämmer (skillnad $DIFF s).")"; fi
else add Info System "$(L "Clock is correct" "Klockan går rätt")" "$(L "Could not compare with internet time (no connection?)." "Kunde inte jämföra med internettid (ingen anslutning?).")"; fi
[ "$OS" = "Linux" ] && have timedatectl && timedatectl > "$(L "$LOG/timesync.txt" "$LOG/tidssynk.txt")" 2>&1

# ---------------------------------------------------------------- services / drivers (Linux)
if [ "$OS" = "Linux" ]; then
  step "$(L "Services and drivers" "Tjänster och drivrutiner")"
  if have systemctl && [ -d /run/systemd/system ]; then
    FAILED=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}')
    if [ -n "$FAILED" ]; then add Warning "$(L Services Tjänster)" "$(L "Crashed services" "Tjänster som har kraschat")" "$(L "These services have failed: $(echo "$FAILED" | tr '\n' ' ')." "Följande tjänster har misslyckats: $(echo "$FAILED" | tr '\n' ' ').")" "$(L "Restart the computer. If that doesn't help: contact IT." "Starta om datorn. Hjälper det inte: kontakta IT.")" "$(systemctl --failed --no-legend 2>/dev/null)" "$ALL" 6
    else add OK "$(L Services Tjänster)" "$(L "Crashed services" "Tjänster som har kraschat")" "$(L "No failed system services." "Inga misslyckade systemtjänster.")"; fi
  fi
  if have lspci; then
    lspci -k > "$LOG/lspci.txt" 2>/dev/null
    MISSING=$(awk '/^[0-9a-f]/{ if (dev!="" && !drv && dev ~ /VGA|3D|Display|Audio|Network|Ethernet|Wireless/) print dev; dev=$0; drv=0; next } /Kernel driver in use/{drv=1} END{ if (dev!="" && !drv && dev ~ /VGA|3D|Display|Audio|Network|Ethernet|Wireless/) print dev }' "$LOG/lspci.txt")
    if [ -n "$MISSING" ]; then add Error "$(L Drivers Drivrutiner)" "$(L "Devices without a driver" "Enheter utan drivrutin")" "$(L "Some important devices have no driver loaded." "Några viktiga enheter har ingen drivrutin laddad.")" "$(L "Install the driver/firmware for the device (e.g. linux-firmware) and restart." "Installera drivrutin/firmware för enheten (t.ex. linux-firmware) och starta om.")" "$MISSING" "audio display network" 9
    else add OK "$(L Drivers Drivrutiner)" "$(L "Devices without a driver" "Enheter utan drivrutin")" "$(L "Graphics, audio and network all have drivers." "Grafik, ljud och nätverk har drivrutiner.")"; fi
  fi
fi

# ================================================================= TIMELINE
step "$(L "What changed in the last 30 days" "Vad har ändrats senaste 30 dagarna")"
if [ "$OS" = "Darwin" ]; then
  osascript -l JavaScript -e '
    ObjC.import("Foundation");
    var a = ObjC.deepUnwrap($.NSArray.arrayWithContentsOfFile("/Library/Receipts/InstallHistory.plist")) || [];
    var lim = Date.now() - 30*864e5, o = [];
    a.forEach(function(x){ var d = new Date(x.date); if (d.getTime() > lim) o.push(Math.floor(d.getTime()/1000) + "\t" + (x.processName == "softwareupdated" ? "Update" : "Program") + "\t" + x.displayName + " " + (x.displayVersion || "")); });
    o.join("\n");' 2>/dev/null | awk -F'\t' -v u="$(L Update Uppdatering)" 'BEGIN{OFS="\t"} $2=="Update"{$2=u} 1' >> "$TL"
  for d in /Library/Logs/DiagnosticReports "$HOME/Library/Logs/DiagnosticReports"; do
    [ -d "$d" ] || continue
    find "$d" -maxdepth 1 -type f \( -name '*.ips' -o -name '*.crash' -o -name '*.panic' \) -mtime -30 2>/dev/null | while read -r f; do
      t=$(stat -f %m "$f"); n=$(basename "$f")
      case "$n" in *panic*|*Panic*) event "$t" "$(L Crash Krasch)" "$(L "Kernel panic (the computer restarted by itself)" "Kernel panic (datorn startade om av sig själv)")";; *) event "$t" "$(L Crash Krasch)" "$(L "App crashed: ${n%%-[0-9]*}" "Programmet kraschade: ${n%%-[0-9]*}")";; esac
    done
  done
else
  # dpkg.log can hold thousands of lines: keep the last 30 days (the dates compare as text) and convert all times with one date call
  dcut=$(date -d '30 days ago' +%Y-%m-%d 2>/dev/null)
  for f in /var/log/dpkg.log /var/log/dpkg.log.1; do [ -r "$f" ] && awk -v c="$dcut" '$1>=c && $1~/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $2~/^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ && ($3=="install"||$3=="upgrade"){print $1" "$2"\t"$3"\t"$4" "$6}' "$f"; done 2>/dev/null > "$LOG/.dpkg.tsv"
  if [ -s "$LOG/.dpkg.tsv" ]; then
    # one awk for all lines (a shell loop started several programs per package: seconds on a computer with many updates)
    cut -f1 "$LOG/.dpkg.tsv" | date -f - +%s 2>/dev/null | paste - "$LOG/.dpkg.tsv" |
      awk -F'\t' -v since="$SINCE" -v prog="Program" -v upd="$(L Update Uppdatering)" 'BEGIN{OFS="\t"} $1 ~ /^[0-9]+$/ && $1 >= since { print $1, ($3 == "install" ? prog : upd), $4 }' >> "$TL"
  fi
  rm -f "$LOG/.dpkg.tsv"
  have rpm && rpm -qa --qf '%{INSTALLTIME}\t%{NAME} %{VERSION}\n' 2>/dev/null | while IFS=$'\t' read -r t p; do event "$t" "$(L Update Uppdatering)" "$p"; done
  have coredumpctl && coredumpctl list --no-legend --since "-30d" 2>/dev/null | while read -r _ d t _ _ _ _ _ _ exe _; do event "$(to_epoch "$d $t")" "$(L Crash Krasch)" "$(L "App crashed: $(basename "$exe")" "Programmet kraschade: $(basename "$exe")")"; done
  have journalctl && journalctl --list-boots --no-pager 2>/dev/null | tail -n 30 | while read -r _ _ _ d t _; do e=$(to_epoch "$d $t"); event "$e" "$(L Restart Omstart)" "$(L "The computer booted" "Datorn startade")"; done
fi
CRASH=$(awk -F'\t' -v t="$(L Crash Krasch)" '$2==t' "$TL" | wc -l | tr -d ' '); PANIC=$(grep -ci 'kernel panic' "$TL" 2>/dev/null)
[ "${PANIC:-0}" -ge 1 ] && add Error "$(L Stability Stabilitet)" "$(L "The computer has crashed (kernel panic)" "Datorn har kraschat (kernel panic)")" "$(L "$PANIC kernel panic(s) in the last 30 days. Usually a driver, extension or hardware." "$PANIC kernel panic senaste 30 dagarna. Ofta drivrutin, tillägg eller hårdvara.")" "$(L "Check the timeline: did it start after an update or a new program? Update the system." "Se tidslinjen: hände det efter en uppdatering eller ett nytt program? Uppdatera systemet.")" "" "slow audio display" 7
[ "${CRASH:-0}" -ge 5 ] && add Warning "$(L Stability Stabilitet)" "$(L "Apps that crash" "Program som kraschar")" "$(L "$CRASH app crashes in the last 30 days." "$CRASH programkrascher senaste 30 dagarna.")" "$(L "Update the app that crashes the most (see the timeline)." "Uppdatera programmet som kraschar mest (se tidslinjen).")" "$(L "$(cut -f3 "$TL" | grep -i 'crashed' | sort | uniq -c | sort -rn | head -5)" "$(cut -f3 "$TL" | grep -i 'kraschade' | sort | uniq -c | sort -rn | head -5)")" "office slow"
[ "${CRASH:-0}" -lt 5 ] && [ "${PANIC:-0}" = 0 ] && add OK "$(L Stability Stabilitet)" "$(L "Crashes" "Krascher")" "$(L "${CRASH:-0} crashes in the last 30 days." "${CRASH:-0} krascher senaste 30 dagarna.")"

# ================================================================= MEMORY, FIRMWARE AND HARDWARE ERRORS
# Linux: memory speed and channels (root), boot mode, hardware errors in the kernel log, BIOS age. macOS: memory only (Apple handles
# firmware with macOS updates, and kernel panics are already in the timeline above). The chipset driver is the kernel's job on Linux.
if should slow display; then
  step "$(L "Memory, boot mode and hardware errors" "Minne, startläge och hårdvarufel")"
  if [ "$OS" = "Darwin" ]; then
    mac_memory_check "$(uname -m)" "$(sp SPMemoryDataType)"
  else
    linux_ram_check; linux_boot_mode; linux_hw_errors; linux_bios_age
  fi
fi

# ================================================================= DISPLAY / BRIGHTNESS / KEYS
if should display keys; then
  step "$(L "Display and brightness" "Skärm och ljusstyrka")"
  if [ "$OS" = "Darwin" ]; then
    sp SPDisplaysDataType > "$(L "$LOG/displays.txt" "$LOG/skarmar.txt")" 2>/dev/null
    add Info "$(L Display Skärm)" "$(L "Displays" "Skärmar")" "$(L "Displays macOS can see." "Skärmar som macOS ser.")" "" "$(L "$(grep -E '^\s+[^:]+:$|Resolution|Uppl' "$LOG/displays.txt" | sed 's/^ *//')" "$(grep -E '^\s+[^:]+:$|Resolution|Uppl' "$LOG/skarmar.txt" | sed 's/^ *//')")"
    FN=$(defaults read -g com.apple.keyboard.fnState 2>/dev/null)
    if [ "$FN" = "1" ]; then add Warning "$(L Keys Tangenter)" "$(L "F keys act as standard F1, F2..." "F-tangenterna fungerar som vanliga F1, F2...")" "$(L "The setting 'Use F1, F2, etc. keys as standard function keys' is on. You then have to hold fn (globe) to change brightness and volume with the keys." "Inställningen 'Använd F1, F2 osv. som standardfunktionstangenter' är på. Då behöver man hålla in fn (glob) för att ändra ljusstyrka och ljud med tangenterna.")" "$(L "System Settings > Keyboard > Keyboard Shortcuts > Function Keys: turn it off, or hold fn." "Systeminställningar > Tangentbord > Kortkommandon > Funktionstangenter: slå av, eller håll in fn.")" "" "keys display audio" 9
    else add OK "$(L Keys Tangenter)" "$(L "F keys control brightness and sound" "F-tangenterna styr ljus och ljud")" "$(L "The keys control brightness and volume without fn." "Tangenterna styr ljusstyrka och ljud utan fn.")"; fi
    AUTO=$(defaults read /Library/Preferences/com.apple.iokit.AmbientLightSensor "Automatic Display Enabled" 2>/dev/null)
    [ -n "$AUTO" ] && add Info "$(L Display Skärm)" "$(L "Automatic brightness" "Automatisk ljusstyrka")" "$(L "Automatic brightness is $([ "$AUTO" = 1 ] && echo on || echo off). When it's on, the screen changes brightness by itself." "Automatisk ljusstyrka är $([ "$AUTO" = 1 ] && echo på || echo av). När den är på ändrar skärmen ljus av sig själv.")"
    # refresh rate: only shown, not judged. macOS does not list the highest rate a screen could run at.
    HZ=$(mac_display_hz < "$(L "$LOG/displays.txt" "$LOG/skarmar.txt")" | awk -F'|' '{printf "%s%s: %s Hz", (NR>1 ? "; " : ""), $1, $2}')
    [ -n "$HZ" ] && add Info "$(L Display Skärm)" "$(L "Display refresh rate" "Skärmens uppdateringsfrekvens")" "$(L "Current refresh rate: $HZ. macOS does not show the highest rate a screen can run at, so it is not judged." "Aktuell uppdateringsfrekvens: $HZ. macOS visar inte högsta frekvens en skärm klarar, så den bedöms inte.")"
  else
    BL=$(ls /sys/class/backlight 2>/dev/null)
    if [ -n "$BL" ]; then
      p=""; for b in $BL; do cur=$(cat "/sys/class/backlight/$b/brightness"); max=$(cat "/sys/class/backlight/$b/max_brightness"); [ "${max:-0}" -gt 0 ] && p=$((100*cur/max)); done
      add OK "$(L Display Skärm)" "$(L "Brightness can be controlled" "Skärmen går att styra ljusstyrka på")" "$(L "Control is available ($BL), level ${p:-?} %." "Styrning finns ($BL), nivå ${p:-?} %.")"
      [ -n "$p" ] && [ "$p" -le 5 ] && add Warning "$(L Display Skärm)" "$(L "Brightness is almost zero" "Ljusstyrkan är nästan noll")" "$(L "Brightness is $p %." "Ljusstyrkan är $p %.")" "$(L "Raise the brightness in Settings." "Höj ljusstyrkan i inställningarna.")" "" "display" 8
    elif [ $IS_LAPTOP = 1 ]; then
      add Error "$(L Display Skärm)" "$(L "Brightness can be controlled" "Skärmen går att styra ljusstyrka på")" "$(L "Linux finds no brightness control (/sys/class/backlight is empty). The graphics driver is missing or not working." "Linux hittar ingen styrning av ljusstyrkan (/sys/class/backlight är tom). Grafikdrivrutinen saknas eller fungerar inte.")" "$(L "Install the right graphics driver. Sometimes the kernel parameter acpi_backlight=native or =vendor is needed (IT)." "Installera rätt grafikdrivrutin. Ibland behövs kärnparametern acpi_backlight=native eller =vendor (IT).")" "" "display keys" 10
    fi
    have lspci && add Info "$(L Display Skärm)" "$(L "Graphics card and driver" "Grafikkort och drivrutin")" "$(L "Graphics cards found." "Grafikkort som hittades.")" "" "$(grep -A3 -E 'VGA|3D|Display' "$LOG/lspci.txt" 2>/dev/null)"
    linux_refresh_rate
  fi
fi

# ================================================================= AUDIO
if should audio keys office; then
  step "$(L "Sound" "Ljud")"
  # muted sound is an Error only when sound (or office, which tags audio too) was the symptom; otherwise a Warning that stays out of "most likely cause"
  MUTE_ST=Warning; MUTE_W=5; case " $SYMPTOM " in *" audio "*|*" office "*) MUTE_ST=Error; MUTE_W=10;; esac
  if [ "$OS" = "Darwin" ]; then
    VS=$(osascript -e 'get volume settings' 2>/dev/null)
    OV=$(echo "$VS" | sed -n 's/.*output volume:\([0-9]*\).*/\1/p'); OM=$(echo "$VS" | sed -n 's/.*output muted:\([a-z]*\).*/\1/p'); IV=$(echo "$VS" | sed -n 's/.*input volume:\([0-9]*\).*/\1/p')
    DEV=$(sp SPAudioDataType | awk '/^ {8}[^ ].*:$/{n=$0} /Default Output Device: Yes|Standardutg.*Ja/{gsub(/^ +|:$/,"",n); print n; exit}')
    if [ "$OM" = "true" ]; then add "$MUTE_ST" "$(L Audio Ljud)" "$(L "Sound is muted" "Ljudet är avstängt")" "$(L "Sound is muted on ${DEV:-the default device}." "Ljudet är avstängt (mute) på ${DEV:-standardenheten}.")" "$(L "Press the volume key or click the sound icon in the menu bar." "Tryck på ljudtangenten eller klicka på ljudikonen i menyraden.")" "" "audio office" "$MUTE_W"
    elif [ -n "$OV" ] && [ "$OV" -le 3 ]; then add Warning "$(L Audio Ljud)" "$(L "Volume is almost zero" "Volymen är nästan noll")" "$(L "The volume is $OV % on ${DEV:-the default device}." "Volymen är $OV % på ${DEV:-standardenheten}.")" "$(L "Turn up the volume." "Höj volymen.")" "" "audio office" 8
    else add OK "$(L Audio Ljud)" "$(L "Default sound device" "Standardenhet för ljud")" "$(L "${DEV:-Unknown device}, volume ${OV:-?} %, not muted." "${DEV:-Okänd enhet}, volym ${OV:-?} %, inte avstängd.")"; fi
    [ -n "$IV" ] && [ "$IV" -le 5 ] && add Warning "$(L Audio Ljud)" "$(L "Microphone is almost off" "Mikrofonen är nästan avstängd")" "$(L "The input volume is $IV %." "Inspelningsvolymen är $IV %.")" "$(L "System Settings > Sound > Input: raise the volume." "Systeminställningar > Ljud > Ingång: höj volymen.")" "" "audio office" 7
  else
    V=""; SINK=""
    if have wpctl; then
      V=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null)
      SINK=$(wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null | awk -F'"' '/node.description/{print $2; exit}')
    elif have pactl && pactl info >/dev/null 2>&1; then
      V="Volume: $(pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -o '[0-9]*%' | head -1) $(pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | grep -q yes && echo '[MUTED]')"
      SINK=$(pactl get-default-sink 2>/dev/null)
    fi
    if ! have wpctl && ! have pactl; then add Info "$(L Audio Ljud)" "$(L "Sound system responds" "Ljudsystemet svarar")" "$(L "Neither PipeWire (wpctl) nor PulseAudio (pactl) is installed, so the sound settings could not be read." "Varken PipeWire (wpctl) eller PulseAudio (pactl) är installerat, så ljudinställningarna kunde inte läsas.")"
    elif [ -z "$V" ]; then add Error "$(L Audio Ljud)" "$(L "Sound system responds" "Ljudsystemet svarar")" "$(L "No default sound output found (PipeWire/PulseAudio is not responding)." "Hittar ingen standardutgång för ljud (PipeWire/PulseAudio svarar inte).")" "$(L "Log out and back in, or restart. Check the sound settings." "Logga ut och in igen eller starta om. Kontrollera ljudinställningarna.")" "" "audio office" 9
    elif echo "$V" | grep -q MUTED; then add "$MUTE_ST" "$(L Audio Ljud)" "$(L "Sound is muted" "Ljudet är avstängt")" "$(L "Sound is muted on $SINK." "Ljudet är avstängt på $SINK.")" "$(L "Unmute in Settings or with the mute key." "Slå på ljudet i inställningarna eller med ljudtangenten.")" "" "audio office" "$MUTE_W"
    else add OK "$(L Audio Ljud)" "$(L "Default sound device" "Standardenhet för ljud")" "$SINK - $V"; fi
  fi
fi

# ================================================================= NETWORK (ladder)
# net_state only gathers (read-only commands, every network call has a timeout) and sets NS_* variables. net_ladder only judges:
# it reads NS_* and never touches the computer. The adapter judged is the one with the default route of lowest metric (VPN
# adapters last); the other adapters are named in the raw data of net.1.
ip_to_int() { local a b c d; IFS=. read -r a b c d <<EOF
$1
EOF
  echo $(( (a << 24) + (b << 16) + (c << 8) + d )); }
is_ipv4() { case "$1" in *[!0-9.]*|''|.*|*.|*..*) return 1;; esac; [ "$(printf '%s' "$1" | tr -cd . | wc -c | tr -d ' ')" = 3 ]; }
same_subnet() {   # IP PREFIX OTHER: true when OTHER is in the network (also true when no verdict is possible)
  if ! is_ipv4 "$1" || ! is_ipv4 "$3"; then return 0; fi
  case "$2" in ''|*[!0-9]*) return 0;; esac
  [ "$2" -le 0 ] && return 0; [ "$2" -gt 32 ] && return 0
  local mask=$(( (0xFFFFFFFF << (32 - $2)) & 0xFFFFFFFF ))
  [ $(( $(ip_to_int "$1") & mask )) -eq $(( $(ip_to_int "$3") & mask )) ]
}
mask_to_prefix() {   # 255.255.255.0 or 0xffffff00 -> 24
  local m="$1" n=0 v o
  case "$m" in
    *.*) for o in $(echo "$m" | tr . ' '); do v=$o; while [ "$v" -gt 0 ]; do n=$((n + (v & 1))); v=$((v >> 1)); done; done;;
    0x*|[0-9]*) v=$((m)); while [ "$v" -gt 0 ]; do n=$((n + (v & 1))); v=$((v >> 1)); done;;
  esac
  echo "$n"
}
# macOS default routes. The primary adapter and gateway come from "route -n get default" (the system's own choice); netstat only
# supplies the other adapters. Its columns are found from the header line (older macOS has extra Refs/Use columns) and a scoped
# default (flag I) is a secondary interface, never the primary one.
route_get_parse() { awk '/^ *interface:/{i=$2} /^ *gateway:/{g=$2} END{ if (i != "") print "0|" i "|" (g == "" ? "-" : g) }'; }
netstat_parse() {   # prints "scoped(0/1)|device|gateway" for every default line
  awk '$1=="Destination"{ g=0; f=0; n=0; for (i=1;i<=NF;i++) { if ($i=="Gateway") g=i; if ($i=="Flags") f=i; if ($i=="Netif") n=i } next }
       $1=="default" && g && f && n { gw=$g; if (gw !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) gw="-"; print (index($f, "I") ? 1 : 0) "|" $n "|" gw }'
}
darwin_routes() {   # PRIMARY_LINE NETSTAT_LINES -> "metric|device|gateway" lines
  local pd="" sc d g first=1 line
  [ -n "$1" ] && { echo "$1"; pd=${1#*|}; pd=${pd%%|*}; }
  while IFS='|' read -r sc d g; do
    [ -n "$d" ] || continue
    [ "$d" = "$pd" ] && continue
    line="1|$d|$g"
    # the primary is a tunnel: the first unscoped, non-tunnel default is the physical adapter
    if is_vpn_if "$pd" && [ "$sc" = 0 ] && ! is_vpn_if "$d" && [ $first = 1 ]; then line="0|$d|$g"; first=0; fi
    echo "$line"
  done <<EOF
$2
EOF
}
# net_routes: one line "metric|device|gateway" per IPv4 default route (gateway "-" when the route has none)
net_routes() {
  if [ "$OS" = "Darwin" ]; then
    darwin_routes "$(route -n get default 2>/dev/null | route_get_parse)" "$(netstat -rn -f inet 2>/dev/null | netstat_parse)"
  elif have ip; then
    # a route marked linkdown (cable pulled) goes last, so an adapter with a link is judged first
    ip route show default 2>/dev/null | awk '{g="-"; m=0; d=""; for (i=1;i<NF;i++) { if ($i=="via") g=$(i+1); if ($i=="dev") d=$(i+1); if ($i=="metric") m=$(i+1) } if ($0 ~ / linkdown/) m += 1000000; if (d!="") print m "|" d "|" g}'
  elif [ -r /proc/net/route ]; then
    # No iproute2 (minimal installs, containers): the kernel table has the gateway as little-endian hex
    awk 'NR>1 && $2=="00000000" && $8=="00000000"{print $7 "|" $1 "|" $3}' /proc/net/route | while IFS='|' read -r m d g; do
      if [ "$g" = 00000000 ]; then g="-"; else g=$(printf '%d.%d.%d.%d' "0x$(echo "$g" | cut -c7-8)" "0x$(echo "$g" | cut -c5-6)" "0x$(echo "$g" | cut -c3-4)" "0x$(echo "$g" | cut -c1-2)"); fi
      echo "$m|$d|$g"
    done
  fi
}
# is_ibridge IF (macOS): Apple's internal T2/iBridge USB link (ether ac:de:48:00:11:22, mtu 16000). It never has IPv4 and is no network adapter.
is_ibridge() { ifconfig "$1" 2>/dev/null | grep -qi 'ether ac:de:48:00:11:22'; }
is_vpn_if() { case "$1" in tun*|tap*|wg*|ppp*|utun*|ipsec*|zt*|tailscale*) return 0;; esac; return 1; }
# ipv4_of IF: "address prefix" of the interface, or nothing
ipv4_of() {
  local out="" cidr=""
  if [ "$OS" = "Linux" ] && have ip; then
    cidr=$(ip -4 addr show "$1" 2>/dev/null | awk '/inet /{print $2}' | awk 'NR==1{f=$0} !/^169\.254\./ && !s{p=$0; s=1} END{print (s ? p : f)}')
    [ -n "$cidr" ] && echo "${cidr%/*} ${cidr#*/}"
    return 0
  fi
  if have ifconfig; then
    out=$(ifconfig "$1" 2>/dev/null | awk '/inet /{for (i=1;i<NF;i++) { if ($i=="inet") a=$(i+1); if ($i=="netmask") m=$(i+1) } sub(/^addr:/, "", a); print a, m; exit}')
    [ -n "$out" ] && echo "${out% *} $(mask_to_prefix "${out#* }")"
  fi
  return 0
}
gw_mac() {   # gateway -> hardware address of its ARP entry, or nothing
  local m=""
  if [ "$OS" = "Darwin" ]; then
    m=$(arp -n "$1" 2>/dev/null | awk '{for (i=1;i<NF;i++) if ($i=="at") { print $(i+1); exit }}')
  else
    if have ip; then m=$(ip neigh show "$1" 2>/dev/null | awk '$0 !~ /FAILED|INCOMPLETE/ {for (i=1;i<NF;i++) if ($i=="lladdr") { print $(i+1); exit }}'); fi
    if [ -z "$m" ] && [ -r /proc/net/arp ]; then m=$(awk -v g="$1" '$1==g && $3!="0x0" {print $4; exit}' /proc/net/arp); fi
  fi
  case "$m" in *:*:*:*:*:*) case "$m" in 00:00:00:00:00:00|0:0:0:0:0:0) m="";; esac;; *) m="";; esac
  printf '%s' "$m"
}
# DUBAR_NETSYS lets the tests point at a fake /sys/class/net (link state cannot be stubbed through PATH); it is only read
sys_flag() { cat "${DUBAR_NETSYS:-/sys/class/net}/$1/$2" 2>/dev/null; }

net_state() {
  NS_NOTOOL=0; NS_IF=""; NS_METRIC=""; NS_OTHERS=""; NS_ISWIFI=0; NS_CONNECTED=1; NS_SSID=""; NS_SSID_HIDDEN=0; NS_SIGNAL=""; NS_SIGNAL_WEAK=0
  NS_IP=""; NS_PREFIX=""; NS_IPNOTOOL=0; NS_STATIC=0; NS_STATIC_NOTE=""; NS_GW=""; NS_GWMAC=""; NS_PING=""
  NS_DNSOK=0; NS_DNSTOOL=1; NS_DNSDETAIL=""; NS_PROBE=none; NS_PROBEDETAIL=""; NS_NOCURL=0; NS_WIFIOFF=""; NS_WIFIOFF_HOW=""
  NS_PROXYON=0; NS_PROXYTEXT=""; NS_VPNUP=0; NS_VPNTEXT=""; NS_SERVICES=""; NS_IBRIDGE=""
  local routes m d g best="" bestm="" anyl="" anym="" vpns="" line n p v name flags carrier t wl sig
  routes=$(net_routes)
  while IFS='|' read -r m d g; do
    [ -n "$d" ] || continue
    case "$m" in ''|*[!0-9]*) m=0;; esac
    if [ -z "$anyl" ] || [ "$m" -lt "$anym" ]; then anyl="$m|$d|$g"; anym=$m; fi
    if is_vpn_if "$d"; then case " $vpns " in *" $d "*) ;; *) vpns="$vpns $d";; esac
    elif [ -z "$best" ] || [ "$m" -lt "$bestm" ]; then best="$m|$d|$g"; bestm=$m; fi
  done <<EOF
$routes
EOF
  [ -z "$best" ] && best="$anyl"
  if [ "$OS" = "Linux" ] && ! have ip && [ ! -r /proc/net/route ]; then NS_NOTOOL=1; fi
  if [ -n "$best" ]; then
    NS_METRIC=${best%%|*}; d=${best#*|}; NS_IF=${d%%|*}; NS_GW=${d#*|}; [ "$NS_GW" = "-" ] && NS_GW=""
    [ "$OS" = "Darwin" ] && NS_METRIC=""
  elif [ "$NS_NOTOOL" = 0 ]; then
    # no default route (no gateway yet): the best interface that is up
    if [ "$OS" = "Darwin" ]; then
      # an active adapter with an IPv4 address (169.254 included) first, then any active one, then one that is only up; iBridge never counts
      local actv="" upif=""
      for n in $(ifconfig -l 2>/dev/null); do
        case "$n" in en*) ;; *) continue;; esac
        is_ibridge "$n" && continue
        v=$(ifconfig "$n" 2>/dev/null)
        case "$v" in *'status: active'*)
          if printf '%s\n' "$v" | grep -q '^[[:space:]]*inet '; then NS_IF=$n; break; fi
          [ -z "$actv" ] && actv=$n;;
        esac
        [ -z "$upif" ] && case "$v" in *'<UP'*) upif=$n;; esac
      done
      [ -z "$NS_IF" ] && NS_IF=${actv:-$upif}
    else
      p=9
      for d in /sys/class/net/*; do
        [ -e "$d" ] || continue; n=${d##*/}
        case "$n" in lo|docker*|veth*|br-*|virbr*|vnet*) continue;; esac
        is_vpn_if "$n" && continue
        flags=$(sys_flag "$n" flags)
        case "$flags" in 0x*) [ $((flags & 1)) -eq 0 ] && continue;; esac   # administratively down = disabled
        v=1; [ "$(sys_flag "$n" carrier)" = 1 ] && v=0
        if [ "$v" -lt "$p" ]; then NS_IF=$n; p=$v; fi
      done
    fi
  fi
  # VPN: a default route through a tunnel, or (Linux) a tunnel interface that is up
  if [ "$OS" = "Linux" ]; then
    for d in /sys/class/net/*; do
      [ -e "$d" ] || continue; n=${d##*/}
      is_vpn_if "$n" || continue
      flags=$(sys_flag "$n" flags)
      case "$flags" in 0x*) if [ $((flags & 1)) -eq 1 ]; then case " $vpns " in *" $n "*) ;; *) vpns="$vpns $n";; esac; fi;; esac
    done
  fi
  if [ -n "${vpns// /}" ]; then NS_VPNUP=1; NS_VPNTEXT=${vpns# }; fi

  if [ -n "$NS_IF" ]; then
    # --- other adapters: the other default routes first, then the other interfaces that are present
    local others="" seen=" $NS_IF "
    while IFS='|' read -r m d g; do
      [ -n "$d" ] || continue
      case "$seen" in *" $d "*) continue;; esac
      seen="$seen$d "; others="$others$d, $(L "default route" "standardrutt")$([ "$g" != "-" ] && echo " via $g"), metric $m"$'\n'
    done <<EOF
$routes
EOF
    if [ "$OS" = "Darwin" ]; then
      for n in $(ifconfig -l 2>/dev/null); do
        case "$n" in en*|bridge*) ;; *) continue;; esac
        case "$seen" in *" $n "*) continue;; esac
        if is_ibridge "$n"; then case " $NS_IBRIDGE " in *" $n "*) ;; *) NS_IBRIDGE="$NS_IBRIDGE $n";; esac; continue; fi
        others="$others$n ($(ifconfig "$n" 2>/dev/null | grep -q 'status: active' && echo active || echo inactive)), IPv4 $(ipconfig getifaddr "$n" 2>/dev/null || echo -), $(L "no default route" "ingen standardrutt")"$'\n'
      done
    else
      for d in /sys/class/net/*; do
        [ -e "$d" ] || continue; n=${d##*/}
        case "$n" in lo|docker*|veth*|br-*|virbr*|vnet*) continue;; esac
        case "$seen" in *" $n "*) continue;; esac
        v=$(ipv4_of "$n"); v=${v%% *}
        others="$others$n ($(sys_flag "$n" operstate)), IPv4 ${v:--}, $(L "no default route" "ingen standardrutt")"$'\n'
      done
    fi
    NS_OTHERS=$(printf '%s' "$others" | sed '/^$/d')

    # --- Wi-Fi, link
    if [ "$OS" = "Darwin" ]; then
      if networksetup -listallhardwareports 2>/dev/null | awk -v d="$NS_IF" '/^Hardware Port:/{p=$0} /^Device:/{if ($2==d) print p}' | grep -qiE 'Wi-Fi|AirPort'; then NS_ISWIFI=1; fi
      ifconfig "$NS_IF" 2>/dev/null | grep -q 'status: inactive' && NS_CONNECTED=0
    else
      if [ -d "/sys/class/net/$NS_IF/wireless" ] || [ -d "/sys/class/net/$NS_IF/phy80211" ]; then NS_ISWIFI=1
      elif have nmcli && nmcli -t -f DEVICE,TYPE dev 2>/dev/null | awk -F: -v d="$NS_IF" '$1==d && $2=="wifi"{f=1} END{exit f?0:1}'; then NS_ISWIFI=1; fi
      carrier=$(sys_flag "$NS_IF" carrier); [ "$carrier" = 0 ] && NS_CONNECTED=0
    fi
    if [ "$NS_ISWIFI" = 1 ]; then
      if [ "$OS" = "Darwin" ]; then
        wl=$(networksetup -getairportnetwork "$NS_IF" 2>/dev/null); NS_SSID=$(printf '%s' "$wl" | sed -n 's/^Current [A-Za-z -]*Network: //p')
        # macOS 15 and later hide the Wi-Fi name from command-line tools (location privacy): say so instead of leaving it blank
        case "$NS_SSID" in ''|*redacted*) NS_SSID="$(L "(name hidden by macOS)" "(namnet döljs av macOS)")"; NS_SSID_HIDDEN=1;; esac
        sig=$(sp SPAirPortDataType | awk -F': ' '/Signal \/ Noise/{print $2; exit}' | grep -o '^-[0-9]*')
        if [ -n "$sig" ]; then NS_SIGNAL="$sig dBm"; [ "$sig" -lt -72 ] && NS_SIGNAL_WEAK=1; fi
      elif have nmcli; then
        wl=$(nmcli -t -f ACTIVE,SSID,SIGNAL dev wifi 2>/dev/null | awk -F: '$1=="yes"{print substr($0, 5); exit}')
        if [ -n "$wl" ]; then
          sig=${wl##*:}; NS_SSID=${wl%:*}; NS_SSID=${NS_SSID//\\:/:}
          case "$sig" in ''|*[!0-9]*) ;; *) NS_SIGNAL="$sig %"; [ "$sig" -lt 50 ] && NS_SIGNAL_WEAK=1;; esac
        fi
      fi
    fi

    # --- address, fixed or DHCP
    if [ "$OS" = "Linux" ] && ! have ip && ! have ifconfig; then NS_IPNOTOOL=1
    else
      v=$(ipv4_of "$NS_IF"); NS_IP=${v%% *}; NS_PREFIX=""; [ -n "$v" ] && NS_PREFIX=${v#* }
    fi
    if [ -n "$NS_IP" ]; then
      if [ "$OS" = "Darwin" ]; then
        [ -z "$(ipconfig getpacket "$NS_IF" 2>/dev/null)" ] && NS_STATIC=1
      elif have nmcli && name=$(nmcli -g GENERAL.CONNECTION dev show "$NS_IF" 2>/dev/null | head -1) && [ -n "$name" ] && [ "$name" != "--" ]; then
        # the connection on the judged adapter decides: ipv4.method manual = fixed address
        m=$(nmcli -g ipv4.method con show "$name" 2>/dev/null | head -1)
        [ "$m" = manual ] && NS_STATIC=1
        [ -z "$m" ] && NS_STATIC_NOTE="fixed or automatic address not determined"
      elif have ip && [ "$NS_ISWIFI" = 1 ]; then
        # no nmcli: a DHCP lease shows as "dynamic" in the address list
        ip -4 addr show "$NS_IF" 2>/dev/null | grep 'inet ' | grep -q dynamic || NS_STATIC=1
      fi
    fi

    # --- gateway: ARP table first (a resolved hardware address is enough), ping as a second chance
    if [ -n "$NS_GW" ]; then
      NS_GWMAC=$(gw_mac "$NS_GW")
      if [ -z "$NS_GWMAC" ]; then
        if have ping; then
          if [ "$OS" = "Darwin" ]; then ping -c 1 -t 2 "$NS_GW" >/dev/null 2>&1 && NS_PING=1 || NS_PING=0
          else ping -c 1 -W 2 "$NS_GW" >/dev/null 2>&1 && NS_PING=1 || NS_PING=0; fi
          [ "$NS_PING" = 1 ] && NS_GWMAC=$(gw_mac "$NS_GW")
        else NS_PING=na; fi
      fi
    fi
  fi

  # --- Wi-Fi turned off (pattern net-wifi-off), only looked at when nothing is connected: the Wi-Fi power on a Mac, the NetworkManager
  # radio switch or rfkill (soft = turned off in software, hard = a switch or key on the computer) on Linux
  local wd
  if [ "$NS_NOTOOL" = 0 ] && { [ -z "$NS_IF" ] || [ "$NS_CONNECTED" = 0 ]; }; then
    if [ "$OS" = "Darwin" ]; then
      for wd in $(networksetup -listallhardwareports 2>/dev/null | awk '/^Hardware Port:/{w=($0 ~ /Wi-Fi|AirPort/)} /^Device:/{if (w) print $2}'); do
        if networksetup -getairportpower "$wd" 2>/dev/null | grep -q ': Off'; then NS_WIFIOFF="Wi-Fi ($wd)"; NS_WIFIOFF_HOW=mac; break; fi
      done
    else
      if have nmcli && [ "$(nmcli -t -f WIFI radio 2>/dev/null)" = disabled ]; then NS_WIFIOFF="Wi-Fi"; NS_WIFIOFF_HOW=nmcli
      elif have rfkill; then
        wd=$(rfkill list wifi 2>/dev/null)
        if printf '%s\n' "$wd" | grep -q 'Hard blocked: yes'; then NS_WIFIOFF="Wi-Fi"; NS_WIFIOFF_HOW=hard
        elif printf '%s\n' "$wd" | grep -q 'Soft blocked: yes'; then NS_WIFIOFF="Wi-Fi"; NS_WIFIOFF_HOW=soft; fi
      fi
    fi
  fi

  # Skip the probes when the ladder stops at net.1-4 anyway (no adapter, no link, a 169.254 address or a router that does not answer):
  # they would only wait for timeouts. Without an IPv4 gateway (IPv6, VPN, container) they still run, since they decide net.3/net.4.
  local reach=1
  [ "$NS_NOTOOL" = 0 ] && [ -z "$NS_IF" ] && reach=0
  [ "$NS_CONNECTED" = 0 ] && reach=0
  case "$NS_IP" in 169.254.*) reach=0;; esac
  [ -n "$NS_GW" ] && [ -z "$NS_GWMAC" ] && [ "$NS_PING" = 0 ] && reach=0

  # --- DNS: three neutral names, one answer is enough
  local h out dd=""
  if [ "$OS" = "Linux" ] && ! have getent; then NS_DNSTOOL=0; fi
  if [ $reach = 1 ] && [ "$NS_DNSTOOL" = 1 ]; then
    for h in www.msftconnecttest.com captive.apple.com connectivitycheck.gstatic.com; do
      if [ "$OS" = "Darwin" ]; then out=$(run_to 3 dscacheutil -q host -a name "$h" 2>/dev/null | grep ip_address)
      else out=$(run_to 3 getent hosts "$h" 2>/dev/null); fi
      if [ -n "$out" ]; then dd="$dd$h: OK; "; NS_DNSOK=1; break; fi
      dd="$dd$h: failed; "
    done
    NS_DNSDETAIL=${dd%; }
  fi

  # --- proxy (environment, and the macOS network settings)
  for v in HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy; do
    if [ -n "${!v:-}" ]; then NS_PROXYON=1; NS_PROXYTEXT="$(L "Proxy on" "Proxy på") ($v): $(printf '%s' "${!v}" | sed 's#//[^/@]*@#//#')"; break; fi
  done
  if [ "$OS" = "Darwin" ] && grep -qE 'HTTPEnable : 1|HTTPSEnable : 1|ProxyAutoConfigEnable : 1' "$LOG/proxy.txt" 2>/dev/null; then
    NS_PROXYON=1; NS_PROXYTEXT="${NS_PROXYTEXT:+$NS_PROXYTEXT. }$(L "A proxy is set in the network settings." "En proxy är inställd i nätverksinställningarna.")"
  fi

  # --- internet: the neutral addresses the operating systems use themselves; stop at the first expected answer.
  # No redirects are followed (a 3xx is an answer), every call is cut off after 5 seconds.
  local responded=0 pd="" body code want txt url good
  if [ $reach = 1 ] && { [ "$NS_DNSOK" = 1 ] || [ "$NS_DNSTOOL" = 0 ]; }; then
    if ! have curl; then NS_NOCURL=1
    else
      for p in "http://www.msftconnecttest.com/connecttest.txt|200|Microsoft Connect Test" "http://captive.apple.com/hotspot-detect.html|200|Success" "http://connectivitycheck.gstatic.com/generate_204|204|"; do
        url=${p%%|*}; want=${p#*|}; txt=${want#*|}; want=${want%%|*}
        # 5 s for the first address; after an address that did not answer at all the next ones get 3 s (keeps a dead network under the 15 s budget)
        out=$(curl -s -m "$([ -n "$pd" ] && [ $responded = 0 ] && echo 3 || echo 5)" -o - -w '%{http_code}' "$url" 2>/dev/null)
        code=${out: -3}; body=${out%???}
        case "$code" in [1-5][0-9][0-9]) ;; *) pd="$pd$url: no answer"$'\n'; continue;; esac
        responded=1; good=0
        if [ "$code" = "$want" ]; then
          if [ -z "$txt" ]; then good=1; else case "$body" in *"$txt"*) good=1;; esac; fi
        fi
        if [ $good = 1 ]; then pd="$pd$url: HTTP $code (expected)"$'\n'; else pd="$pd$url: HTTP $code (not the expected answer)"$'\n'; fi
        if [ $good = 1 ]; then NS_PROBE=ok; break; fi
      done
      [ "$NS_PROBE" != ok ] && [ $responded = 1 ] && NS_PROBE=portal
      NS_PROBEDETAIL=${pd%$'\n'}
    fi
  fi

  # --- the organization's services (net.7): only those that detection found; also gathered when the check addresses do not answer
  if [ $reach = 1 ] && [ "$NS_NOCURL" = 0 ] && { [ "$NS_DNSOK" = 1 ] || [ "$NS_DNSTOOL" = 0 ]; } && { [ "$NS_PROBE" != portal ] || [ "$NS_PROXYON" = 1 ]; }; then
    local svc=""
    case " $DET_CLOUD " in *" m365 "*)
      svc="$(L "Sign-in (Entra)" "Inloggning (Entra)")|login.microsoftonline.com
Outlook|outlook.office365.com
Teams|teams.microsoft.com
SharePoint/OneDrive|www.office.com
Intune|enrollment.manage.microsoft.com
";; esac
    case " $DET_CLOUD " in *" google_workspace "*)
      svc="$svc$(L "Google sign-in" "Google-inloggning")|accounts.google.com
Google APIs|www.googleapis.com
";; esac
    # all services at once (each cut off after 4 s), so a blocked network costs 4 s and not 4 s per service
    local sn sh rc ok i=0 names=""
    while IFS='|' read -r sn sh; do
      [ -n "$sh" ] || continue
      i=$((i + 1)); names="$names$i|$sn|$sh"$'\n'
      ( curl -s -o /dev/null -m 4 "https://$sh" >/dev/null 2>&1; echo $? > "$LOG/.svc.$i" ) &
    done <<EOF
$svc
EOF
    wait
    while IFS='|' read -r i sn sh; do
      [ -n "$sh" ] || continue
      rc=$(cat "$LOG/.svc.$i" 2>/dev/null); rm -f "$LOG/.svc.$i"
      # connected = any answer, including a TLS or HTTP error (like a plain port 443 test)
      ok=0; case "$rc" in 0|22|35|51|58|59|60|77) ok=1;; esac
      NS_SERVICES="$NS_SERVICES$sn|$sh|$ok"$'\n'
    done <<EOF
$names
EOF
  fi
}

# wifi_off_cause: the cause when the network ladder stops at net.1 or net.2 and Wi-Fi is turned off
wifi_off_cause() {
  [ -n "$NS_WIFIOFF" ] || return 0
  local tx fx
  case "$NS_WIFIOFF_HOW" in
    mac) tx="$(L "Wi-Fi is turned off on the Mac, and no other network is connected." "Wi-Fi är avstängt på Macen, och inget annat nät är anslutet.")"
         fx="$(L "Click the Wi-Fi icon in the menu bar (or System Settings > Wi-Fi) and turn Wi-Fi on." "Klicka på Wi-Fi-symbolen i menyraden (eller Systeminställningar > Wi-Fi) och slå på Wi-Fi.")";;
    hard) tx="$(L "Wi-Fi is blocked by a switch or key on the computer (rfkill: hard blocked), and no other network is connected." "Wi-Fi är blockerat av en knapp eller tangent på datorn (rfkill: hard blocked), och inget annat nät är anslutet.")"
          fx="$(L "Press the airplane-mode or Wi-Fi key (often Fn + a key with an antenna) or flip the Wi-Fi switch on the computer." "Tryck på flygplansläges- eller Wi-Fi-tangenten (ofta Fn + en tangent med en antenn) eller slå om Wi-Fi-brytaren på datorn.")";;
    *) tx="$(L "Wi-Fi is turned off in the system, and no other network is connected." "Wi-Fi är avstängt i systemet, och inget annat nät är anslutet.")"
       fx="$(L "Turn Wi-Fi on in the network menu (top right), or run: nmcli radio wifi on" "Slå på Wi-Fi i nätverksmenyn (uppe till höger), eller kör: nmcli radio wifi on")";;
  esac
  cause_set network net-wifi-off "$(L "Wi-Fi is turned off" "Wi-Fi är avstängt")" "$tx" "$fx"
}

net_ladder() {
  local lad=network stop=0 skip failid="" s6ok=0 pat="" ptitle="" ptext="" pfix=""
  local T1 T2 T3 T4 T5 T6 T7 raw txt ip ipraw name
  T1="$(L "Network adapter up" "Nätverkskort uppe")"; T2="$(L "Connected" "Ansluten")"; T3="$(L "Valid IP address" "Giltig IP-adress")"
  T4="$(L "Router answers" "Svarar routern")"; T5="$(L "Name lookup (DNS)" "Namnuppslag (DNS)")"; T6="$(L "Reaches the internet" "Når internet")"
  T7="$(L "Reaches the organization's services" "Når organisationens tjänster")"
  skip="$(L "Not tested, the step above failed." "Inte testat, steget ovanför fallerade.")"
  ladder_new "$lad" "$(L Network Nätverk)" "network office signin"
  name=$NS_IF; ip=$NS_IP; ipraw="-"; [ -n "$ip" ] && ipraw="$ip/${NS_PREFIX:-?}"

  # net.1-4 need the route table or ip; without them the steps are not checked (never a false fail)
  if [ "$NS_NOTOOL" = 1 ]; then
    txt="$(L "Neither the ip command nor /proc/net/route is available, so the adapter, address and router could not be read." "Varken kommandot ip eller /proc/net/route finns, så kort, adress och router gick inte att läsa.")"
    not_checked "$(L "Network adapter, address and router" "Nätverkskort, adress och router")" missing_command "$txt"
    step_set "$lad" "net.1" not_checked "$T1" "$txt" "" ""
    step_set "$lad" "net.2" not_checked "$T2" "$txt" "" ""
    step_set "$lad" "net.3" not_checked "$T3" "$txt" "" "net-apipa net-static-ip-wifi"
    step_set "$lad" "net.4" not_checked "$T4" "$txt" "" "net-static-wrong-subnet"
  else
    # net.1
    if [ -z "$NS_IF" ]; then
      step_set "$lad" "net.1" fail "$T1" "$(L "No network adapter is enabled. Turn on Wi-Fi or connect a cable and check that airplane mode is off." "Ingen nätverksadapter är påslagen. Slå på Wi-Fi eller anslut en kabel och kolla att flygplansläget är av.")" \
        "$(L "No adapter that is present and not disabled." "Inget kort som finns och inte är avstängt.")" "net-wifi-off"
      wifi_off_cause
      stop=1; failid="net.1"
    else
      raw="$(L "Judged: $name" "Bedömt: $name")$([ -n "$NS_METRIC" ] && L ", default route metric $NS_METRIC" ", standardrutt med metric $NS_METRIC")"
      [ -n "$NS_OTHERS" ] && raw="$raw"$'\n'"$(L "Other adapters: " "Andra kort: ")$(printf '%s' "$NS_OTHERS" | tr '\n' ';')"
      [ -n "$NS_IBRIDGE" ] && raw="$raw"$'\n'"$(L "Skipped (Apple T2/iBridge link, not a network adapter):" "Hoppades över (Apples interna T2/iBridge-länk, inget nätverkskort):")$NS_IBRIDGE"
      step_set "$lad" "net.1" ok "$T1" "$(L "Using $name$([ "$NS_ISWIFI" = 1 ] && echo ' (Wi-Fi)')." "Använder $name$([ "$NS_ISWIFI" = 1 ] && echo ' (Wi-Fi)').")" "$raw" "net-wifi-off"
    fi

    # net.2
    if [ $stop = 1 ]; then step_set "$lad" "net.2" not_tested "$T2" "$skip" "" ""
    elif [ "$NS_CONNECTED" = 0 ]; then
      if [ "$NS_ISWIFI" = 1 ]; then txt="$(L "Wi-Fi is on but not connected to a network. Choose a network in the Wi-Fi list." "Wi-Fi är på men inte anslutet till något nät. Välj ett nät i Wi-Fi-listan.")"
      else txt="$(L "No cable or no link on $name. Check the cable and the wall socket." "Ingen kabel eller länk på $name. Kolla kabeln och vägguttaget.")"; fi
      step_set "$lad" "net.2" fail "$T2" "$txt" "$(L "$name is up but reports no connection." "$name är uppe men saknar anslutning.")" "net-wifi-off"
      wifi_off_cause
      stop=1; failid="net.2"
    elif [ "$NS_SIGNAL_WEAK" = 1 ]; then
      step_set "$lad" "net.2" warn "$T2" "$(L "Weak Wi-Fi signal ($NS_SIGNAL) on the network $NS_SSID. Causes choppy Teams calls and slow sync. Move closer to the access point or use a cable." "Svag Wi-Fi-signal ($NS_SIGNAL) på nätet $NS_SSID. Ger hackigt Teams och långsam synk. Sätt dig närmare accesspunkten eller använd kabel.")" "SSID $NS_SSID, signal $NS_SIGNAL" ""
    else
      if [ "$NS_ISWIFI" = 1 ]; then
        step_set "$lad" "net.2" ok "$T2" "$(L "Connected to Wi-Fi${NS_SSID:+ network $NS_SSID}${NS_SIGNAL:+, signal $NS_SIGNAL}." "Ansluten till Wi-Fi${NS_SSID:+-nätet $NS_SSID}${NS_SIGNAL:+, signal $NS_SIGNAL}.")" "SSID $NS_SSID${NS_SIGNAL:+, signal $NS_SIGNAL}" ""
      else step_set "$lad" "net.2" ok "$T2" "$(L "Cable connected." "Kabel ansluten.")" "$name" ""; fi
    fi

    # net.3
    local p3="net-apipa net-static-ip-wifi" apipa=0 staticwifi=0
    if [ $stop = 1 ]; then step_set "$lad" "net.3" not_tested "$T3" "$skip" "" "$p3"
    elif [ "$NS_IPNOTOOL" = 1 ]; then
      txt="$(L "Neither the ip command nor ifconfig is available, so the IP address could not be read." "Varken kommandot ip eller ifconfig finns, så IP-adressen gick inte att läsa.")"
      not_checked "$(L "IP address" "IP-adress")" missing_command "$txt"
      step_set "$lad" "net.3" not_checked "$T3" "$txt" "$name: IPv4 -" "$p3"
    else
      raw="$name: IPv4 $ipraw, $([ "$NS_STATIC" = 1 ] && echo 'fixed address' || echo 'automatic address (DHCP) or not determined')${NS_STATIC_NOTE:+ ($NS_STATIC_NOTE)}"
      case "$ip" in 169.254.*) apipa=1;; esac
      [ "$NS_STATIC" = 1 ] && [ "$NS_ISWIFI" = 1 ] && staticwifi=1
      if [ -z "$ip" ] && [ "$NS_PROBE" = ok ]; then
        step_set "$lad" "net.3" "n/a" "$T3" "$(L "No IPv4 address (IPv6 only?). Internet works." "Ingen IPv4-adress (bara IPv6?). Internet fungerar.")" "$raw" "$p3"
      elif [ -z "$ip" ] || [ $apipa = 1 ]; then
        if [ $apipa = 1 ]; then txt="$(L "The computer did not get an IP address from the network (169.254.x.x)." "Datorn fick ingen IP-adress från nätverket (169.254.x.x).")"
        else txt="$(L "The adapter has no IPv4 address." "Kortet har ingen IPv4-adress.")"; fi
        step_set "$lad" "net.3" fail "$T3" "$txt" "$raw" "$p3"
        stop=1; failid="net.3"
        if [ $apipa = 1 ]; then
          cause_set "$lad" "net-apipa" "$(L "No IP address from the network (DHCP)" "Ingen IP-adress från nätverket (DHCP)")" "$txt" \
            "$(L "Disconnect and reconnect to Wi-Fi or the cable. Restart the router if others have problems too." "Koppla från och anslut Wi-Fi eller kabeln igen. Starta om routern om fler har problem.")"
        fi
      elif [ $staticwifi = 1 ]; then
        ptext="$(L "The Wi-Fi adapter has a fixed IP address ($ip). That is a common cause of problems when changing network." "Wi-Fi-kortet har en fast IP-adress ($ip). Det är en vanlig orsak till problem när man byter nät.")"
        pat="net-static-ip-wifi"; ptitle="$(L "Fixed IP address on Wi-Fi" "Fast IP-adress på Wi-Fi")"
        pfix="$(L 'Set the Wi-Fi adapter to "Obtain an IP address automatically" (DHCP) in the network settings.' 'Ställ Wi-Fi-kortet på "Erhåll IP-adress automatiskt" (DHCP) i nätverksinställningarna.')"
        step_set "$lad" "net.3" warn "$T3" "$ptext" "$raw" "$p3"
      else
        step_set "$lad" "net.3" ok "$T3" "$(L "Valid IP address $ip$([ "$NS_STATIC" = 1 ] && echo ' (fixed)')." "Giltig IP-adress $ip$([ "$NS_STATIC" = 1 ] && echo ' (fast)').")" "$raw" "$p3"
      fi
    fi

    # net.4
    local p4="net-static-wrong-subnet"
    if [ $stop = 1 ]; then step_set "$lad" "net.4" not_tested "$T4" "$skip" "" "$p4"
    elif [ -z "$NS_GW" ]; then
      if [ "$NS_PROBE" = ok ]; then
        step_set "$lad" "net.4" "n/a" "$T4" "$(L "No IPv4 gateway (IPv6, VPN or container). Internet works." "Ingen IPv4-gateway (IPv6, VPN eller container). Internet fungerar.")" "$(L "No IPv4 default gateway." "Ingen IPv4-standardgateway.")" "$p4"
      else
        step_set "$lad" "net.4" fail "$T4" "$(L "The adapter has no gateway (router) to send traffic to. Check the network settings or reconnect." "Kortet har ingen gateway (router) att skicka trafik till. Kolla nätverksinställningarna eller anslut igen.")" "$(L "No IPv4 default gateway." "Ingen IPv4-standardgateway.")" "$p4"
        stop=1; failid="net.4"
      fi
    elif [ -n "$NS_GWMAC" ] || [ "$NS_PING" = 1 ]; then
      step_set "$lad" "net.4" ok "$T4" "$(L "The router $NS_GW answers." "Routern $NS_GW svarar.")" "Gateway $NS_GW, MAC ${NS_GWMAC:--}, ping $([ "$NS_PING" = 1 ] && echo ok || echo 'not used')" "$p4"
    elif [ "$NS_PING" = na ]; then
      txt="$(L "The router $NS_GW has no hardware address in the ARP table and the ping command is missing, so it could not be checked." "Routern $NS_GW saknar maskinvaruadress i ARP-tabellen och kommandot ping saknas, så den gick inte att kontrollera.")"
      not_checked "$(L "Router answers" "Svarar routern")" missing_command "$txt"
      step_set "$lad" "net.4" not_checked "$T4" "$txt" "Gateway $NS_GW, MAC -, ping not available" "$p4"
    else
      step_set "$lad" "net.4" fail "$T4" "$(L "The router $NS_GW does not answer (no hardware address in the ARP table and no ping reply)." "Routern $NS_GW svarar inte (ingen maskinvaruadress i ARP-tabellen och inget pingsvar).")" "Gateway $NS_GW, MAC -, ping no answer" "$p4"
      stop=1; failid="net.4"
      if [ "$NS_STATIC" = 1 ] && [ -n "$ip" ] && ! same_subnet "$ip" "$NS_PREFIX" "$NS_GW"; then
        cause_set "$lad" "net-static-wrong-subnet" "$(L "Wrongly configured fixed IP address" "Fel inställd fast IP-adress")" \
          "$(L "The fixed IP address $ipraw and the router $NS_GW are not on the same network." "Den fasta IP-adressen $ipraw och routern $NS_GW ligger inte i samma nät.")" \
          "$(L 'Set the adapter to get an address automatically (DHCP), or correct the address, subnet mask and gateway.' 'Ställ kortet på att få adress automatiskt (DHCP), eller rätta adress, nätmask och gateway.')"
      fi
    fi
  fi

  # net.5
  local p5="net-dns-fail"
  if [ $stop = 1 ]; then step_set "$lad" "net.5" not_tested "$T5" "$skip" "" "$p5"
  elif [ "$NS_DNSTOOL" = 0 ]; then
    txt="$(L "The getent command is missing, so name lookup could not be tested." "Kommandot getent saknas, så namnuppslag gick inte att testa.")"
    not_checked "$(L "Name lookup (DNS)" "Namnuppslag (DNS)")" missing_command "$txt"
    step_set "$lad" "net.5" not_checked "$T5" "$txt" "" "$p5"
  elif [ "$NS_DNSOK" = 1 ]; then step_set "$lad" "net.5" ok "$T5" "$(L "DNS works." "DNS fungerar.")" "$NS_DNSDETAIL" "$p5"
  else
    step_set "$lad" "net.5" fail "$T5" "$(L "The computer cannot look up names (DNS). Then no websites or services work." "Datorn kan inte slå upp namn (DNS). Då fungerar inga webbsidor eller tjänster.")" "$NS_DNSDETAIL" "$p5"
    stop=1; failid="net.5"
    cause_set "$lad" "net-dns-fail" "$(L "DNS does not work" "DNS fungerar inte")" \
      "$(L "No name lookup succeeds although the router answers. Websites and services cannot be reached by name." "Inget namnuppslag lyckas fast routern svarar. Webbsidor och tjänster går inte att nå med namn.")" \
      "$(L "Disconnect and reconnect to the network. If that does not help: contact IT." "Koppla från och anslut nätverket igen. Hjälper det inte: kontakta IT.")"
  fi

  # net.6
  local p6="net-captive-portal" nsvc nbad
  nsvc=$(printf '%s' "$NS_SERVICES" | sed '/^$/d' | wc -l | tr -d ' '); nbad=$(printf '%s' "$NS_SERVICES" | awk -F'|' 'NF>=3 && $3==0' | wc -l | tr -d ' ')
  if [ $stop = 1 ]; then step_set "$lad" "net.6" not_tested "$T6" "$skip" "" "$p6"
  elif [ "$NS_NOCURL" = 1 ]; then
    txt="$(L "curl is not installed, so the internet could not be tested." "curl är inte installerat, så internet gick inte att testa.")"
    not_checked "$(L "Internet check addresses" "Kontrolladresser för internet")" missing_command "$txt"
    step_set "$lad" "net.6" not_checked "$T6" "$txt" "" "$p6"
  elif [ "$NS_PROBE" = ok ]; then s6ok=1; step_set "$lad" "net.6" ok "$T6" "$(L "The internet answers." "Internet svarar.")" "$NS_PROBEDETAIL" "$p6"
  elif [ "$NS_PROBE" = none ] && [ "$nsvc" -gt 0 ] && [ "$nbad" = 0 ]; then
    # the check addresses do not answer (port 80 or a proxy blocked), but the organization's services do: not a failure
    step_set "$lad" "net.6" not_checked "$T6" "$(L "The check addresses do not answer (port 80 or a proxy may be blocked)." "Kontrolladresserna svarar inte (port 80 eller en proxy kan vara blockerad).")" "$NS_PROBEDETAIL"$'\n'"$NS_PROXYTEXT" "$p6"
    not_checked "$(L "Internet check addresses" "Kontrolladresser för internet")" timeout "$(L "The check addresses don't answer (port 80 or a proxy may be blocked); the organisation's services answer." "Kontrolladresserna svarar inte (port 80 eller en proxy kan vara blockerad); organisationens tjänster svarar.")"
  elif [ "$NS_PROBE" = portal ] && [ "$NS_PROXYON" = 1 ]; then
    step_set "$lad" "net.6" warn "$T6" "$(L "The check addresses answer, but not as expected. A proxy is set and can rewrite the answer, so this may be a false alarm." "Kontrolladresserna svarar, men inte som väntat. En proxy är inställd och kan skriva om svaret, så det kan vara falskt larm.")" "$NS_PROBEDETAIL"$'\n'"$NS_PROXYTEXT" "$p6"
  elif [ "$NS_PROBE" = portal ]; then
    step_set "$lad" "net.6" fail "$T6" "$(L "The network answers, but with a different page than expected. The network probably wants a sign-in in the browser." "Nätet svarar, men med en annan sida än väntat. Nätet vill troligen ha inloggning i webbläsaren.")" "$NS_PROBEDETAIL" "$p6"
    stop=1; failid="net.6"
    cause_set "$lad" "net-captive-portal" "$(L "The Wi-Fi requires a sign-in in the browser" "Wi-Fi kräver inloggning i webbläsaren")" \
      "$(L "The internet check got a different answer than expected, which is how sign-in pages (captive portals) on guest and hotel networks behave." "Internetkontrollen fick ett annat svar än väntat, vilket är så inloggningssidor (captive portal) på gäst- och hotellnät beter sig.")" \
      "$(L "Open a web browser and go to a plain http address (for example http://neverssl.com). Sign in on the page that appears." "Öppna en webbläsare och gå till en vanlig http-adress (till exempel http://neverssl.com). Logga in på sidan som visas.")"
  else
    step_set "$lad" "net.6" fail "$T6" "$(L "No check address answers. The computer has no internet access although the router answers. Try another network (for example a phone hotspot)." "Ingen kontrolladress svarar. Datorn har inte internet fast routern svarar. Testa ett annat nät (till exempel telefonens hotspot).")" "$NS_PROBEDETAIL" "$p6"
    stop=1; failid="net.6"
  fi

  # net.7
  local p7="net-proxy-vpn" names="" pv
  if [ $stop = 1 ]; then step_set "$lad" "net.7" not_tested "$T7" "$skip" "" "$p7"
  elif [ "$nsvc" = 0 ]; then step_set "$lad" "net.7" "n/a" "$T7" "$(L "No known services of the organization to test." "Inga kända tjänster hos organisationen att testa.")" "" "$p7"
  else
    raw=$(printf '%s' "$NS_SERVICES" | awk -F'|' -v bad="$(L UNREACHABLE "NÅS INTE")" 'NF>=3{print $1 " (" $2 "): " ($3==1 ? "OK" : bad)}')
    if [ "$nbad" = 0 ]; then step_set "$lad" "net.7" ok "$T7" "$(L "All known services respond." "Alla kända tjänster svarar.")" "$raw" "$p7"
    else
      names=$(printf '%s' "$NS_SERVICES" | awk -F'|' 'NF>=3 && $3==0{printf "%s%s", (n++ ? ", " : ""), $1}')
      step_set "$lad" "net.7" fail "$T7" "$(L "Cannot reach: " "Når inte: ")$names. $(L "Try another network (for example a phone hotspot). If it works there, the problem is in the network or firewall." "Testa ett annat nät (till exempel telefonens hotspot). Fungerar det där ligger felet i nätet eller brandväggen.")" "$raw" "$p7"
      stop=1; failid="net.7"
      if [ $s6ok = 1 ] && { [ "$NS_PROXYON" = 1 ] || [ "$NS_VPNUP" = 1 ]; }; then
        pv="$NS_PROXYTEXT"; [ "$NS_VPNUP" = 1 ] && pv="${pv:+$pv. }$(L "VPN active: " "VPN aktiv: ")$NS_VPNTEXT"
        cause_set "$lad" "net-proxy-vpn" "$(L "A proxy or VPN may be blocking the service" "En proxy eller ett VPN kan blockera tjänsten")" \
          "$(L "The internet works but $names cannot be reached, and a proxy or VPN is active. " "Internet fungerar men $names går inte att nå, och en proxy eller ett VPN är aktivt. ")$pv" \
          "$(L "Turn the VPN off (or use a network without proxy) and try again. If it works then, tell IT." "Stäng av VPN (eller använd ett nät utan proxy) och testa igen. Fungerar det då: säg till IT.")"
      fi
    fi
  fi

  # direct cable to a D.A.G.A.G. box: a 169.254 address or no gateway is expected, so a break at net.3-net.7 is not a problem
  LAD_DIRECT=0
  if [ "$DIRECT_CABLE" = 1 ]; then
    case "$failid" in net.[3-7]) if [ "${apipa:-0}" = 1 ] || [ -z "$NS_GW" ]; then LAD_DIRECT=1; fi;; esac
  fi
  # a cause found on a warning step is shown only when no step failed (a failing step's own cause comes first)
  if [ -n "$pat" ]; then
    if [ $stop = 0 ]; then cause_set "$lad" "$pat" "$ptitle" "$ptext" "$pfix"
    elif ! cause_has "$lad"; then
      # a later step failed with no known pattern: keep the earlier hint as "may be related" in the unknown-cause text
      step_append "$lad" "$failid" "$(L "May be related: " "Kan hänga ihop: ")$ptitle."
    fi
  fi
  ladder_done "$lad"
  LAD_DIRECT=0
}

if should network office signin; then
  step "$(L "Network and internet" "Nätverk och internet")"
  if [ "$OS" = "Darwin" ]; then
    ifconfig > "$LOG/ifconfig.txt" 2>&1; scutil --dns > "$LOG/dns.txt" 2>&1; scutil --proxy > "$LOG/proxy.txt" 2>&1
  else
    have ip && ip addr > "$LOG/ip-addr.txt" 2>&1
    { [ -r /proc/net/route ] && cat /proc/net/route > "$LOG/ip-route.txt" 2>&1; } || true
    cat /etc/resolv.conf > "$LOG/dns.txt" 2>&1
  fi
  net_state
  net_ladder
  PVT="$NS_PROXYTEXT"; [ "$NS_VPNUP" = 1 ] && PVT="${PVT:+$PVT. }$(L "VPN active: " "VPN aktiv: ")$NS_VPNTEXT"
  [ -n "$PVT" ] && add Info "$(L Network Nätverk)" "$(L "Proxy or VPN" "Proxy eller VPN")" "$PVT" "$(L "If something doesn't work: try with the VPN turned off." "Om något inte fungerar: testa med VPN avstängt.")" "" "network office" 4
fi

# ================================================================= BLUETOOTH
if should bluetooth audio; then
  step "Bluetooth"
  BT_ON=""; BT_FOUND=1; BT_DEV=""
  if [ "$OS" = "Darwin" ]; then
    BTI=$(sp SPBluetoothDataType); echo "$BTI" > "$LOG/bluetooth.txt"
    [ -z "$BTI" ] && BT_FOUND=0
    # "State: On" on newer macOS, "Bluetooth Power: On" on older; the Swedish labels are matched too
    case "$(echo "$BTI" | awk -F': ' '/State:|Bluetooth Power:|Status:|Ström:/{print $2; exit}')" in On|on|På|på) BT_ON=1;; Off|off|Av|av) BT_ON=0;; esac
    BT_DEV=$(echo "$BTI" | awk '/^ {6}(Connected|Not Connected|Anslutna|Inte anslutna):/{s=1; next} s && /^ {10}[^ ].*:$/{gsub(/^ +|:$/,""); print} /^ {6}[^ ]/{if (!/onnected|nslutna/) s=0}')
  else
    if have rfkill && rfkill list bluetooth >/dev/null 2>&1; then
      RF=$(rfkill list bluetooth 2>/dev/null); echo "$RF" > "$LOG/bluetooth.txt"
      [ -z "$RF" ] && BT_FOUND=0
      echo "$RF" | grep -q 'Soft blocked: yes' && BT_ON=0
      echo "$RF" | grep -q 'Hard blocked: yes' && BT_ON=hard
    fi
    if have bluetoothctl; then
      TO=""; have timeout && TO="timeout 5"
      SHOW=$($TO bluetoothctl show 2>/dev/null); echo "$SHOW" >> "$LOG/bluetooth.txt"
      if echo "$SHOW" | grep -q 'Controller'; then
        [ -z "$BT_ON" ] && { echo "$SHOW" | grep -q 'Powered: yes' && BT_ON=1 || BT_ON=0; }
        BT_DEV=$( ($TO bluetoothctl devices Paired 2>/dev/null || $TO bluetoothctl paired-devices 2>/dev/null) | cut -d' ' -f3-)
      elif [ ! -d /sys/class/bluetooth ] || [ -z "$(ls /sys/class/bluetooth 2>/dev/null)" ]; then BT_FOUND=0; fi
    elif [ -z "$(ls /sys/class/bluetooth 2>/dev/null)" ]; then BT_FOUND=0; fi
  fi
  if [ $BT_FOUND = 0 ]; then
    add "$([ $IS_LAPTOP = 1 ] && echo Error || echo Info)" Bluetooth "$(L "Bluetooth adapter" "Bluetooth-adapter")" "$(L "No Bluetooth adapter was found." "Ingen Bluetooth-adapter hittades.")" \
      "$(L "Check that Bluetooth isn't turned off in the BIOS and that the driver/firmware is installed. A USB Bluetooth dongle also works." "Kontrollera att Bluetooth inte är avstängt i BIOS och att drivrutin/firmware finns. En Bluetooth-dongel i USB fungerar också.")" "" "bluetooth" 9 "" \
      laptop bluetooth "$(L "Many desktop computers have no Bluetooth; a USB Bluetooth adapter adds it." "Många stationära datorer saknar Bluetooth; en USB-adapter för Bluetooth löser det.")"
  elif [ "$BT_ON" = hard ]; then
    add Error Bluetooth "$(L "Bluetooth is on" "Bluetooth är på")" "$(L "Bluetooth is blocked by a hardware switch or airplane mode key." "Bluetooth är blockerat av en fysisk brytare eller flygplanslägets tangent.")" "$(L "Check the wireless switch or Fn key on the computer." "Kontrollera trådlös-brytaren eller Fn-tangenten på datorn.")" "" "bluetooth audio" 10
  elif [ "$BT_ON" = 0 ]; then
    add Error Bluetooth "$(L "Bluetooth is on" "Bluetooth är på")" "$(L "Bluetooth is turned off (or airplane mode is on)." "Bluetooth är avstängt (eller så är flygplansläget på).")" "$(L "Turn on Bluetooth in the menu bar / Settings." "Slå på Bluetooth i menyraden / Inställningar.")" "" "bluetooth audio" 10
  else
    add OK Bluetooth "$(L "Bluetooth is on" "Bluetooth är på")" "$(L "Bluetooth is on." "Bluetooth är på.")"
  fi
  [ $BT_FOUND = 1 ] && add Info Bluetooth "$(L "Paired devices" "Parkopplade enheter")" "$(L "$(echo "$BT_DEV" | grep -c .) paired device(s)." "$(echo "$BT_DEV" | grep -c .) parkopplade enheter.")" "" "$BT_DEV"
fi

# ================================================================= CAMERA
if should camera office; then
  step "$(L "Camera" "Kamera")"
  if [ "$OS" = "Darwin" ]; then
    CAMS=$(sp SPCameraDataType | awk '/^ {4}[^ ].*:$/{gsub(/^ +|:$/,""); print}')
    CAMFIX="$(L "Restart the computer. Check System Settings > Privacy & Security > Camera for the app you use." "Starta om datorn. Kontrollera Systeminställningar > Integritet och säkerhet > Kamera för appen du använder.")"
  else
    CAMS=$(for v in /sys/class/video4linux/video*; do [ -r "$v/name" ] && cat "$v/name"; done 2>/dev/null | sort -u)
    CAMFIX="$(L "Check the camera switch/Fn key and that the uvcvideo driver is loaded (lsmod | grep uvc)." "Kontrollera kamerabrytaren/Fn-tangenten och att drivrutinen uvcvideo är laddad (lsmod | grep uvc).")"
  fi
  if [ -z "$CAMS" ]; then
    CAMST=Info; [ $IS_LAPTOP = 1 ] && CAMST=Error; [ $IS_LAPTOP = 0 ] && case " $SYMPTOM " in *" camera "*) CAMST=Warning;; esac
    add "$CAMST" "$(L Camera Kamera)" "$(L "Camera found" "Kamera hittad")" "$(L "No camera was found." "Ingen kamera hittades.")" "$CAMFIX" "" "camera office" 9 "" \
      laptop camera "$(L "A desktop computer has no camera of its own: it needs a webcam plugged in." "En stationär dator har ingen egen kamera: den behöver en ansluten webbkamera.")"
  else
    add OK "$(L Camera Kamera)" "$(L "Camera found" "Kamera hittad")" "$(echo "$CAMS" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    if [ "$OS" = "Linux" ] && have fuser; then
      USERS=$(fuser /dev/video* 2>/dev/null | tr -s ' ' '\n' | grep -E '^[0-9]+$' | while read -r pid; do ps -o comm= -p "$pid"; done | sort -u | tr '\n' ' ')
      [ -n "$USERS" ] && add Warning "$(L Camera Kamera)" "$(L "Camera in use right now" "Kameran används just nu")" "$(L "Used right now by: $USERS. A camera can usually only be used by one app at a time." "Används just nu av: $USERS. En kamera kan oftast bara användas av en app i taget.")" "$(L "Close the other app and try again." "Stäng den andra appen och försök igen.")" "" "camera office" 6
    fi
  fi
  [ "$OS" = "Darwin" ] && add Info "$(L Camera Kamera)" "$(L "Camera permission" "Kamerabehörighet")" "$(L "macOS doesn't let this tool read which apps may use the camera and microphone." "macOS låter inte verktyget läsa vilka appar som får använda kamera och mikrofon.")" "$(L "System Settings > Privacy & Security > Camera / Microphone: turn on the app (Teams, Zoom, the browser), then restart the app." "Systeminställningar > Integritet och säkerhet > Kamera / Mikrofon: slå på appen (Teams, Zoom, webbläsaren) och starta om appen.")" "" "camera office" 4
fi

# ================================================================= PRINTERS
if should printer; then
  step "$(L "Printers" "Skrivare")"
  if have lpstat; then
    LP=$(lpstat -p -d 2>&1); echo "$LP" > "$(L "$LOG/printers.txt" "$LOG/skrivare.txt")"
    if echo "$LP" | grep -qiE '^printer|^skrivare'; then
      add Info "$(L Printers Skrivare)" "$(L "Installed printers" "Installerade skrivare")" "$(L "Printers on this computer." "Skrivare som finns på datorn.")" "" "$LP"
      DIS=$(echo "$LP" | grep -iE 'disabled|inaktiv' | awk '{print $2}')
      [ -n "$DIS" ] && add Warning "$(L Printers Skrivare)" "$(L "Paused printers" "Skrivare som är pausade")" "$(L "Paused printers: $(echo "$DIS" | tr '\n' ' ')." "Pausade skrivare: $(echo "$DIS" | tr '\n' ' ').")" "$(L "Open the print queue and choose Resume." "Öppna skrivarkön och välj Fortsätt.")" "" "printer" 8
      if [ "$OS" = Darwin ]; then
        ROS=0; { [ -e /Library/Apple/usr/libexec/oah/libRosettaRuntime ] || pgrep -q oahd 2>/dev/null; } && ROS=1
        mac_print_rosetta "$(sw_vers -productVersion | cut -d. -f1)" "$(uname -m)" "$ROS" /etc/cups/ppd
      fi
      JOBS=$(lpstat -o 2>/dev/null | wc -l | tr -d ' ')
      [ "$JOBS" -gt 0 ] && add Warning "$(L Printers Skrivare)" "$(L "Jobs in the queue" "Utskrifter i kön")" "$(L "$JOBS print job(s) are still in the queue." "$JOBS utskrift(er) ligger kvar i kön.")" "$(L "Open the print queue and remove old jobs. Restart the printer." "Öppna skrivarkön och ta bort gamla utskrifter. Starta om skrivaren.")" "$(lpstat -o 2>/dev/null)" "printer" 7
    # (a status variable, not $(case ...): bash 3.2 on macOS reads the ")" of a case pattern as the end of $( )
    else PRST=Info; case " $SYMPTOM " in *" printer "*) PRST=Error;; esac
      add "$PRST" "$(L Printers Skrivare)" "$(L "Installed printers" "Installerade skrivare")" "$(L "No printers are installed." "Inga skrivare är installerade.")" "$(L "$([ "$OS" = Darwin ] && echo 'System Settings > Printers & Scanners > Add.' || echo 'Add the printer in Settings.')" "$([ "$OS" = Darwin ] && echo 'Systeminställningar > Skrivare och skannrar > Lägg till.' || echo 'Lägg till skrivaren i inställningarna.')")" "" "printer" 8; fi
  else add Info "$(L Printers Skrivare)" "$(L "Installed printers" "Installerade skrivare")" "$(L "CUPS (lpstat) is not installed, so printers could not be checked." "CUPS (lpstat) är inte installerat, så skrivare kunde inte kontrolleras.")"
  fi
fi

# ================================================================= MICROSOFT 365
if should office; then
  step "$(L "Microsoft 365 apps" "Microsoft 365-appar")"
  if [ "$OS" = "Darwin" ]; then
    APPS=""
    for a in "Microsoft Outlook" "Microsoft Teams" "Microsoft Word" "Microsoft Excel" "OneDrive" "Company Portal"; do
      p="/Applications/$a.app"; [ -d "$p" ] && APPS="$APPS$a $(defaults read "$p/Contents/Info" CFBundleShortVersionString 2>/dev/null)"$'\n'
    done
    add Info "Microsoft 365" "$(L "Installed Microsoft apps" "Installerade Microsoft-appar")" "$(L "Apps and versions." "Appar och versioner.")" "" "$APPS"
    for c in "$HOME/Library/Containers/com.microsoft.teams2" "$HOME/Library/Group Containers/UBF8T346G9.com.microsoft.teams"; do
      [ -d "$c" ] && { MB=$(du -sm "$c" 2>/dev/null | cut -f1); [ "${MB:-0}" -gt 1500 ] && add Warning "Microsoft 365" "$(L "The Teams cache is large" "Teams-cachen är stor")" "$(L "The Teams cache is $MB MB, which can cause odd errors." "Teams cache är $MB MB, vilket kan ge konstiga fel.")" "$(L "Quit Teams and clear the cache, after checking with IT." "Avsluta Teams och töm cachen efter avstämning med IT.")" "$c" "office" 5; }
    done
    if [ -d "/Applications/OneDrive.app" ]; then
      if pgrep -x OneDrive >/dev/null; then add OK "Microsoft 365" "$(L "OneDrive is running" "OneDrive körs")" "$(L "OneDrive is running." "OneDrive är igång.")"
      else add Warning "Microsoft 365" "$(L "OneDrive is running" "OneDrive körs")" "$(L "OneDrive is installed but not running, so nothing syncs." "OneDrive är installerat men körs inte, så inget synkas.")" "$(L "Start OneDrive from the Applications folder." "Starta OneDrive från Program-mappen.")" "" "office" 7; fi
    fi
  else
    add Info "Microsoft 365" "$(L "Microsoft 365 on Linux" "Microsoft 365 på Linux")" "$(L "Microsoft 365 is used in the browser on Linux. Try a private window and another browser." "Microsoft 365 används via webbläsaren på Linux. Testa i ett privat fönster och en annan webbläsare.")"
  fi
fi

# ================================================================= SIGN-IN / MANAGEMENT (ladder)
# Phase 1 on Mac/Linux: id.1-id.3 are judged from what detect() found; id.4 and id.5 are listed as not checked (no invented
# results). The clock difference from the clock check is the one exception: more than 5 minutes off fails id.5.
if should signin office; then
  step "$(L "Sign-in and management" "Inloggning och hantering")"
  if [ "$OS" = "Darwin" ]; then
    profiles status -type enrollment > "$LOG/mdm.txt" 2>&1
    have app-sso && app-sso platform -s > "$LOG/platform-sso.txt" 2>&1
  fi
  lad=identity
  ladder_new "$lad" "$(L "Sign-in and management" "Inloggning och hantering")" "signin office"
  case "$DET_IDENTITY" in
    ad) idlabel="$(L "directory (AD) account" "katalogkonto (AD)")";;
    local) idlabel="$(L "local account" "lokalt konto")";;
    *) idlabel="$(L "unknown account type" "okänd kontotyp")";;
  esac
  who=$(id -un 2>/dev/null)
  step_set "$lad" "id.1" ok "$(L "Signed-in account" "Inloggat konto")" "$(L "Signed in as $who: $idlabel." "Inloggad som $who: $idlabel.")" "user=$who; type=$DET_IDENTITY" ""
  if [ "$DET_IDENTITY" = ad ]; then
    step_set "$lad" "id.2" ok "$(L "Joined to an organization" "Kopplad till en organisation")" "$(L "The computer is bound to a directory (AD)." "Datorn är bunden till en katalog (AD).")" "identity=ad" ""
  else
    step_set "$lad" "id.2" n/a "$(L "Joined to an organization" "Kopplad till en organisation")" "$(L "The computer is not bound to a directory (AD)." "Datorn är inte bunden till en katalog (AD).")" "identity=$DET_IDENTITY" ""
  fi
  if [ "$DET_MANAGEMENT" != none ]; then
    if [ "$DET_MANAGEMENT" = other ] && [ -z "$DET_MGMT_SERVER" ]; then mtxt="$(L "MDM: yes (vendor unknown without admin)" "MDM: ja (leverantör okänd utan admin)")"
    else mtxt="$(L "Managed by $DET_MANAGEMENT" "Hanteras av $DET_MANAGEMENT")${DET_MGMT_SERVER:+ ($DET_MGMT_SERVER)}."; fi
    step_set "$lad" "id.3" ok "$(L "Managed centrally" "Hanteras centralt")" "$mtxt" "management=$DET_MANAGEMENT; server=$DET_MGMT_SERVER" ""
    not_checked "$(L "Compliance and Conditional Access" "Efterlevnad och villkorsstyrd åtkomst")" cloud "$(L "Decided in the cloud, check the management portal." "Avgörs i molnet, se hanteringsportalen.")"
  else
    step_set "$lad" "id.3" n/a "$(L "Managed centrally" "Hanteras centralt")" "$(L "No central management (MDM) was found." "Ingen central hantering (MDM) hittades.")" "management=none" ""
  fi
  step_set "$lad" "id.4" not_checked "$(L "Management works locally" "Hanteringen fungerar lokalt")" "$(L "Not checked on Mac and Linux in this version." "Kontrolleras inte på Mac och Linux i den här versionen.")" "" ""
  not_checked "$(L "Management: last contact and errors" "Hantering: senaste kontakt och fel")" cloud "$(L "Not checked on Mac and Linux in this version, see the management portal." "Kontrolleras inte på Mac och Linux i den här versionen, se hanteringsportalen.")"
  CADIFF=${CLOCK_DIFF#-}
  if [ -n "$CADIFF" ] && [ "$CADIFF" -gt 300 ]; then
    ctxt="$(L "The clock is $CLOCK_DIFF seconds off from Microsoft's servers. A wrong clock stops sign-in and certificates." "Klockan skiljer $CLOCK_DIFF sekunder från Microsofts servrar. Fel tid stoppar inloggning och certifikat.")"
    step_set "$lad" "id.5" fail "$(L "Sign-in to the cloud works" "Inloggningen mot molnet fungerar")" "$ctxt" "clock_diff=${CLOCK_DIFF}s" "idm-clock-skew"
    cause_set "$lad" idm-clock-skew "$(L "The clock is wrong" "Klockan går fel")" "$ctxt" "$(L "Turn on automatic time: $([ "$OS" = Darwin ] && echo 'System Settings > General > Date & Time' || echo 'timedatectl set-ntp true / Settings > Date & Time'), then try again." "Slå på automatisk tid: $([ "$OS" = Darwin ] && echo 'Systeminställningar > Allmänt > Datum och tid' || echo 'timedatectl set-ntp true / Inställningar > Datum och tid'), och försök igen.")"
  else
    step_set "$lad" "id.5" not_checked "$(L "Sign-in to the cloud works" "Inloggningen mot molnet fungerar")" "$(L "Not checked on Mac and Linux in this version." "Kontrolleras inte på Mac och Linux i den här versionen.")" "${CLOCK_DIFF:+clock_diff=${CLOCK_DIFF}s}" "idm-clock-skew"
  fi
  not_checked "$(L "Sign-in token and cloud sign-in" "Inloggningstoken och molninloggning")" cloud "$(L "Not checked on Mac and Linux in this version." "Kontrolleras inte på Mac och Linux i den här versionen.")"
  ladder_done "$lad"
  # the clock check keeps its own finding; the ladder cause replaces it among the likely causes
  if cause_has "$lad"; then printf '%s%s%s\n' System "$FS" "$(L "Clock is correct" "Klockan går rätt")" >> "$COVERED"; fi
fi

if should all; then
  step "$(L "Security" "Säkerhet")"
  if [ "$OS" = "Darwin" ]; then
    FV=$(fdesetup status 2>/dev/null)
    # the raw command output goes in the details; the texts are written here, in both languages
    SEC_A="$(L Security Säkerhet)"; SEC_FV="$(L "FileVault (disk encryption)" "FileVault (diskkryptering)")"; SEC_FW="$(L "Firewall" "Brandvägg")"
    case "$FV" in
      *"FileVault is On"*) add OK "$SEC_A" "$SEC_FV" "$(L "FileVault (disk encryption) is on." "FileVault (diskkryptering) är på.")" "" "$FV";;
      *"FileVault is Off"*) add Warning "$SEC_A" "$SEC_FV" "$(L "FileVault (disk encryption) is off." "FileVault (diskkryptering) är avstängt.")" "$(L "Turn on FileVault (e.g. via an MDM policy)." "Slå på FileVault (t.ex. via en MDM-princip).")" "$FV";;
      *) add Info "$SEC_A" "$SEC_FV" "$(L "The FileVault status could not be read." "FileVault-statusen gick inte att läsa.")" "" "$FV";;
    esac
    FW=$(/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>/dev/null)
    case "$FW" in
      *"State = 1"*|*"State = 2"*|*"is enabled"*) add OK "$SEC_A" "$SEC_FW" "$(L "The firewall is on." "Brandväggen är på.")" "" "$FW";;
      *"State = 0"*|*"is disabled"*) add Warning "$SEC_A" "$SEC_FW" "$(L "The firewall is off." "Brandväggen är avstängd.")" "$(L "System Settings > Network > Firewall." "Systeminställningar > Nätverk > Brandvägg.")" "$FW";;
      *) add Info "$SEC_A" "$SEC_FW" "$(L "The firewall status could not be read." "Brandväggens status gick inte att läsa.")" "" "$FW";;
    esac
    GK=$(spctl --status 2>/dev/null); add "$([ "$GK" = "assessments enabled" ] && echo OK || echo Warning)" "$(L Security Säkerhet)" "Gatekeeper" "$(L "${GK:-unknown}" "${GK:-okänt}")"
  else
    have ufw && [ $IS_ROOT = 1 ] && add Info "$(L Security Säkerhet)" "$(L "Firewall (ufw)" "Brandvägg (ufw)")" "$(ufw status 2>/dev/null | head -1)"
    if lsblk -o TYPE 2>/dev/null | grep -q crypt; then add OK "$(L Security Säkerhet)" "$(L "Disk encryption" "Diskkryptering")" "$(L "An encrypted disk (LUKS) was found." "Krypterad disk (LUKS) hittades.")"
    else add "$([ $IS_LAPTOP = 1 ] && echo Warning || echo Info)" "$(L Security Säkerhet)" "$(L "Disk encryption" "Diskkryptering")" "$(L "No encrypted disk (LUKS) was found." "Ingen krypterad disk (LUKS) hittades.")" "$(L "If this is a laptop, ask IT about full-disk encryption." "Är det en bärbar dator: fråga IT om diskkryptering.")"; fi
  fi
  if have mdatp; then
    RT=$(mdatp health --field real_time_protection_enabled 2>/dev/null); add "$([ "$RT" = "true" ] && echo OK || echo Warning)" "$(L Security Säkerhet)" "Microsoft Defender" "$(L "Real-time protection: ${RT:-unknown}." "Realtidsskydd: ${RT:-okänt}.")"
  else add Info "$(L Security Säkerhet)" "Microsoft Defender" "$(L "Defender (mdatp) is not installed." "Defender (mdatp) är inte installerat.")"; fi
fi

# ================================================================= BATTERY
if should slow display && [ $IS_LAPTOP = 1 ]; then
  step "$(L "Battery" "Batteri")"
  if [ "$OS" = "Darwin" ]; then
    PW=$(sp SPPowerDataType)
    CYC=$(echo "$PW" | awk -F': ' '/Cycle Count/{print $2; exit}'); CON=$(echo "$PW" | awk -F': ' '/Condition/{print $2; exit}'); MAX=$(echo "$PW" | awk -F': ' '/Maximum Capacity/{print $2; exit}' | tr -dc '0-9')   # "87%" or "87 %"
    # Intel Macs don't show "Maximum Capacity": work it out from the battery's own counters (mAh)
    if [ -z "$MAX" ]; then
      IOB=$(ioreg -rn AppleSmartBattery 2>/dev/null)
      RAW=$(echo "$IOB" | awk -F' = ' '/^ *"AppleRawMaxCapacity" = /{print $2; exit}'); DES=$(echo "$IOB" | awk -F' = ' '/^ *"DesignCapacity" = /{print $2; exit}')
      case "$RAW$DES" in *[!0-9]*|"") ;; *) [ "$DES" -gt 0 ] && MAX=$((100 * RAW / DES));; esac
    fi
    if { [ -n "$MAX" ] && [ "$MAX" -lt 70 ]; } || { [ -n "$CON" ] && [ "$CON" != "Normal" ]; }; then add Warning "$(L Battery Batteri)" "$(L "Battery health" "Batteriets hälsa")" "$(L "Capacity ${MAX:-?} %, condition: ${CON:-?}, charge cycles: ${CYC:-?}." "Kapacitet ${MAX:-?} %, skick: ${CON:-?}, laddcykler: ${CYC:-?}.")" "$(L "The battery is worn. Contact IT about service." "Batteriet är slitet. Kontakta IT om service.")" "" "slow" 5
    else add OK "$(L Battery Batteri)" "$(L "Battery health" "Batteriets hälsa")" "$(L "Capacity ${MAX:-?} %, condition: ${CON:-?}, charge cycles: ${CYC:-?}." "Kapacitet ${MAX:-?} %, skick: ${CON:-?}, laddcykler: ${CYC:-?}.")"; fi
    pmset -g batt > "$(L "$LOG/battery.txt" "$LOG/batteri.txt")" 2>&1; pmset -g log 2>/dev/null | tail -n 300 > "$(L "$LOG/power-log.txt" "$LOG/strom-logg.txt")"
  else
    for b in /sys/class/power_supply/BAT*; do
      F=$(cat "$b/energy_full" 2>/dev/null || cat "$b/charge_full" 2>/dev/null); D=$(cat "$b/energy_full_design" 2>/dev/null || cat "$b/charge_full_design" 2>/dev/null)
      [ -n "$F" ] && [ -n "$D" ] && [ "$D" -gt 0 ] && { H=$((100*F/D)); add "$([ $H -lt 70 ] && echo Warning || echo OK)" "$(L Battery Batteri)" "$(L "Battery health" "Batteriets hälsa")" "$(L "The battery holds $H % of its original capacity." "Batteriet klarar $H % av ursprunglig kapacitet.")" "$(L "$([ $H -lt 70 ] && echo 'The battery is worn. Contact IT.')" "$([ $H -lt 70 ] && echo 'Batteriet är slitet. Kontakta IT.')")" "" "slow" 5; }
    done
  fi
fi

# ================================================================= PERFORMANCE
if should slow; then
  step "$(L "What is using CPU and memory right now" "Vad drar CPU och minne just nu")"
  TOPC=$(ps -Ao pcpu=,comm= 2>/dev/null | sort -rn | head -8)
  TOPM=$(ps -Ao rss=,comm= 2>/dev/null | sort -rn | head -8 | awk '{printf "%d MB %s\n", $1/1024, $2}')
  TOTAL=$(ps -Ao pcpu= | awk '{s+=$1} END{print int(s)}'); CORES=$( (sysctl -n hw.ncpu || nproc) 2>/dev/null); LOAD=$((TOTAL / ${CORES:-1}))
  TOPNAME=$(echo "$TOPC" | head -1 | awk '{print $2}'); TOPNAME=${TOPNAME##*/}
  if [ $LOAD -gt 80 ]; then add Warning "$(L Performance Prestanda)" "$(L "Load right now" "Belastning just nu")" "$(L "Programs are using about $LOAD % of the CPU. Top: $TOPNAME." "Program använder ca $LOAD % av processorn. Mest: $TOPNAME.")" "$(L "Close programs you aren't using, especially $TOPNAME. Restart the computer." "Stäng program som inte används, särskilt $TOPNAME. Starta om datorn.")" "$(L "CPU:"$'\n'"$TOPC"$'\n\n'"Memory:"$'\n'"$TOPM" "CPU:"$'\n'"$TOPC"$'\n\n'"Minne:"$'\n'"$TOPM")" "slow" 7
  else add OK "$(L Performance Prestanda)" "$(L "Load right now" "Belastning just nu")" "$(L "The CPU is about $LOAD % busy. Top: $TOPNAME." "Processorn används ca $LOAD %. Mest: $TOPNAME.")" "" "$(L "CPU:"$'\n'"$TOPC"$'\n\n'"Memory:"$'\n'"$TOPM" "CPU:"$'\n'"$TOPC"$'\n\n'"Minne:"$'\n'"$TOPM")"; fi
  if [ "$OS" = "Darwin" ]; then
    MP=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/{print $2}' | tr -d '%')
    [ -n "$MP" ] && [ "$MP" -lt 10 ] && add Warning "$(L Performance Prestanda)" "$(L "Memory is full" "Minnet är fullt")" "$(L "Only $MP % memory free." "Bara $MP % minne ledigt.")" "$(L "Close programs and tabs. Restart the computer." "Stäng program och flikar. Starta om datorn.")" "" "slow" 7
    LA=$(find ~/Library/LaunchAgents /Library/LaunchAgents /Library/LaunchDaemons -maxdepth 1 -name '*.plist' 2>/dev/null | wc -l | tr -d ' ')
    add Info "$(L Performance Prestanda)" "$(L "Background items that start automatically" "Bakgrundsprogram som startar automatiskt")" "$(L "$LA startup items (LaunchAgents/Daemons)." "$LA startobjekt (LaunchAgents/Daemons).")" "$(L "System Settings > General > Login Items." "Systeminställningar > Allmänt > Inloggningsobjekt.")" "$(ls ~/Library/LaunchAgents /Library/LaunchAgents 2>/dev/null)"
  else
    MA=$(awk '/MemAvailable/{a=$2} /MemTotal/{t=$2} END{print int(100*a/t)}' /proc/meminfo)
    [ "$MA" -lt 10 ] && add Warning "$(L Performance Prestanda)" "$(L "Memory is full" "Minnet är fullt")" "$(L "Only $MA % memory free." "Bara $MA % minne ledigt.")" "$(L "Close programs and tabs." "Stäng program och flikar.")" "" "slow" 7
  fi
fi

# ================================================================= WHAT APPLIES TO THIS COMPUTER
# Checks about one kind of computer (a built-in camera on a laptop, ...) are still shown on another kind, as Info with a short note,
# so nothing is hidden - unless the person picked a symptom the check is about. Field 13 marks them (not_applicable in results.json).
HAS_WORK=0; case "$DET_IDENTITY" in entra_joined|entra_registered|ad) HAS_WORK=1;; esac; [ -n "$DET_CLOUD" ] && HAS_WORK=1
awk -F"$FS" -v OFS="$FS" -v lap="$IS_LAPTOP" -v work="$HAS_WORK" -v sym=" $SYMPTOM " \
  -v nl="$(L "Applies to laptops - this is a desktop computer." "Gäller bärbara datorer - det här är en stationär dator.")" \
  -v nd="$(L "Applies to desktop computers - this is a laptop." "Gäller stationära datorer - det här är en bärbar dator.")" \
  -v nw="$(L "Applies to computers with a work account - this one has a local account without cloud services." "Gäller datorer med jobbkonto - den här har ett lokalt konto utan molntjänster.")" '
  $10 != "" && $1 != "OK" && !(($10 == "laptop" && lap == 1) || ($10 == "desktop" && lap == 0) || ($10 == "work_account" && work == 1)) {
    keep = 0
    if (sym != " all ") { n = split($11, k, " "); for (i = 1; i <= n; i++) if (index(sym, " " k[i] " ")) keep = 1 }
    if (!keep && ($1 == "Error" || $1 == "Warning")) $1 = "Info"
    note = ($12 != "" ? $12 : ($10 == "laptop" ? nl : ($10 == "desktop" ? nd : nw)))
    $4 = "(" note ") " $4; $13 = "na"
  }
  { print }' "$FIND" > "$FIND.new" && cat "$FIND.new" > "$FIND"; rm -f "$FIND.new"

# ================================================================= LOGS AND COMPARISON
step "$(L "Saving logs" "Sparar loggar")"
[ "$OS" = "Linux" ] && have journalctl && journalctl -p 3 -b --no-pager 2>/dev/null | tail -n 500 > "$(L "$LOG/errors-since-boot.txt" "$LOG/fel-sedan-start.txt")"
[ "$OS" = "Linux" ] && have dmesg && dmesg 2>/dev/null | tail -n 300 > "$LOG/dmesg.txt"
# CSV for Excel: every field quoted, and a cell that starts with = + - @ gets a leading ' so Excel shows it as text instead of
# running it as a formula (package and program names can be chosen by the user).
CSV_AWK='function q(s) { if (s ~ /^[=+@\t\r-]/) s = "\047" s; gsub(/"/, "\"\"", s); return "\"" s "\"" }'
# The timeline, newest first, with the time as text: "epoch TAB time TAB type TAB text". GNU and Rust date convert every time in
# one call; macOS date cannot read a list, so there (and if the counts don't match) it is one call per event.
TLF="$LOG/.timeline-f.tsv"
sort -rn "$TL" > "$TL.s"
if [ "$OS" = Linux ] && sed 's/^\([0-9]*\).*/@\1/' "$TL.s" | date -f - '+%Y-%m-%d %H:%M' > "$TL.d" 2>/dev/null && [ "$(wc -l < "$TL.d")" = "$(wc -l < "$TL.s")" ]; then
  paste "$TL.d" "$TL.s" | awk -F'\t' 'BEGIN{OFS="\t"} {print $2, $1, $3, $4}' > "$TLF"
else
  while IFS=$'\t' read -r t ty tx; do printf '%s\t%s\t%s\t%s\n' "$t" "$(fmt_epoch "$t")" "$ty" "$tx"; done < "$TL.s" > "$TLF"
fi
rm -f "$TL.s" "$TL.d"
awk -F'\t' "$CSV_AWK"' { print q($2) ";" q($3) ";" q($4) }' "$TLF" > "$(L "$LOG/timeline.csv" "$LOG/tidslinje.csv")"

SNAP="$LOG/.snap.txt"
{
  awk -F'\t' '{print "Info: "$1": "$2}' "$FACTS" | grep -E "$(L 'macOS|Linux|BIOS|Model' 'macOS|Linux|BIOS|Modell')"
  # shellcheck disable=SC2016  # awk program: $1 is awk's field, not a shell variable
  awk -F"$FS" "$(L '$1=="OK"||$1=="Warning"||$1=="Error"{print "Result: "$2": "$3" = "$1}' '$1=="OK"||$1=="Warning"||$1=="Error"{print "Resultat: "$2": "$3" = "$1}')" "$FIND"
  # shellcheck disable=SC2012  # app bundle names, only used as text in the snapshot
  if [ "$OS" = "Darwin" ]; then ls /Applications 2>/dev/null | sed 's/^/Program: /'
  elif have dpkg-query; then dpkg-query -W -f='Program: ${Package} ${Version}\n' 2>/dev/null
  elif have rpm; then rpm -qa 2>/dev/null | sed 's/^/Program: /'; fi
} | sort -u > "$SNAP"
if [ "$ANON" = 1 ]; then anon_tokens; anon_files "$SNAP"; sort -u "$SNAP" -o "$SNAP"; fi   # compared with earlier anonymized runs
HF="$(L "$HIST/$NAME_BASE.txt" "$HIST/$NAME_BASE.sv.txt")"; CHANGES=""; PREV_TIME=""
if [ -f "$HF" ]; then
  PREV_TIME=$(head -1 "$HF")
  CHANGES=$( (comm -13 <(tail -n +2 "$HF" | sort) "$SNAP" | sed "s/^/$(L NEW NY): /"; comm -23 <(tail -n +2 "$HF" | sort) "$SNAP" | sed "s/^/$(L GONE BORTA): /") )
fi
[ -L "$HF" ] || { date "+%Y-%m-%d %H:%M"; cat "$SNAP"; } > "$HF"

# ================================================================= REPORT
step "$(L "Writing the report" "Skriver rapporten")"   # closes the time of the last check
RUN_SEC=$(( $(date +%s) - NOW_EPOCH ))
SLOW=$(sort -t"$(printf '\t')" -k2,2nr "$TIMES" | awk -F'\t' '$2 > 0' | head -3 | awk -F'\t' '{printf "%s%s (%s s)", (NR > 1 ? ", " : ""), $1, $2}')
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'; }
# hesc VAR TEXT: TEXT made safe for HTML, into VAR (no sed, no subshell); e TEXT prints it
hesc() { local _h="$2"; _h=${_h//&/&amp;}; _h=${_h//</&lt;}; _h=${_h//>/&gt;}; _h=${_h//\"/&quot;}; printf -v "$1" '%s' "$_h"; }
e() { local o; hesc o "$1"; printf '%s' "$o"; }
rank() { case "$1" in Error) echo 3;; Warning) echo 2;; Skipped) echo 1;; *) echo 0;; esac; }
label() { case "$1" in Error) L Error Fel;; Warning) L Warning Varning;; Skipped) L "Needs admin" "Kräver admin";; *) echo "$1";; esac; }
pl() { if [ "$1" = 1 ]; then echo "$1 $2"; else echo "$1 ${3:-${2}s}"; fi; }   # pl N one [many]; English adds "s" when many is left out

NERR=$(awk -F"$FS" '$1=="Error"' "$FIND" | wc -l | tr -d ' ')
NWARN=$(awk -F"$FS" '$1=="Warning"' "$FIND" | wc -l | tr -d ' ')
NOK=$(awk -F"$FS" '$1=="OK"' "$FIND" | wc -l | tr -d ' ')
if [ "$NERR" -gt 0 ]; then OVERALL=Error; OTEXT="$(L "Problems found" "Problem hittades")"; elif [ "$NWARN" -gt 0 ]; then OVERALL=Warning; OTEXT="$(L "A few things to look at" "Några saker att titta på")"; else OVERALL=OK; OTEXT="$(L "No problems found" "Inget fel hittades")"; fi
# Sort key: status, weight
SORTED="$LOG/.sorted.tsv"
while IFS= read -r line; do st=${line%%"$FS"*}; w=$(printf '%s' "$line" | cut -d"$FS" -f8); printf "%s$FS%02d$FS%s\n" "$(rank "$st")" "${w:-0}" "$line"; done < "$FIND" | sort -t"$FS" -k1,1nr -k2,2nr | cut -d"$FS" -f3- > "$SORTED"
TOP="$LOG/.top.tsv"
NTOP=3; [ "$(echo "$SYMPTOM" | wc -w)" -gt 1 ] && NTOP=5
# Order: ladder causes first (they name the cause), then the rest by status and weight. A step finding that its own ladder cause
# already explains is not repeated.
awk -F"$FS" -v s="$SYMPTOM" -v pin="$PINNED" -v cov="$COVERED" '
  BEGIN { n = split(s, want, " "); np = 0; while ((getline l < pin) > 0) pk[++np] = l; while ((getline l < cov) > 0) ck[l] = 1 }
  { rec[NR] = $0; key[NR] = $2 FS $3; st[NR] = $1; tg[NR] = $7 }
  END {
    for (p = 1; p <= np; p++) for (i = 1; i <= NR; i++) if (key[i] == pk[p] && !(i in used) && (st[i] == "Error" || st[i] == "Warning")) { print rec[i]; used[i] = 1; break }
    for (i = 1; i <= NR; i++) {
      if ((i in used) || (key[i] in ck) || (st[i] != "Error" && st[i] != "Warning")) continue
      if (s == "all") { print rec[i]; continue }
      for (k = 1; k <= n; k++) if (index(tg[i], " " want[k] " ")) { print rec[i]; break }
    }
  }' "$SORTED" | head -"$NTOP" > "$TOP"

H="$(L "$DIR/report.html" "$DIR/rapport.html")"
{
cat <<EOF
<!doctype html><html lang="$JLANG"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$(L "Troubleshooting report" "Felsökningsrapport") $(e "$HOST") $STAMP</title><style>
:root{--bg:#f6f7f9;--card:#fff;--fg:#1d2330;--mut:#5d6675;--line:#e3e6eb;--ok:#1f8a4c;--okbg:#e6f4ec;--warn:#a86200;--warnbg:#fff3df;--err:#c62828;--errbg:#fdeaea;--info:#2d5fa8;--infobg:#e8effa}
@media (prefers-color-scheme:dark){:root{--bg:#14171c;--card:#1d2128;--fg:#e8eaee;--mut:#9aa3b2;--line:#2c323b;--ok:#5fd08f;--okbg:#17321f;--warn:#f0b35a;--warnbg:#3a2a10;--err:#ff7b7b;--errbg:#3b1717;--info:#8fb6ff;--infobg:#182640}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,system-ui,Segoe UI,sans-serif}
.wrap{max-width:980px;margin:0 auto;padding:24px 16px 60px}h1{font-size:24px;margin:0 0 4px}h2{font-size:18px;margin:28px 0 10px}
.mut{color:var(--mut)}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px;margin:10px 0}
.pill{display:inline-block;padding:2px 10px;border-radius:99px;font-size:12px;font-weight:600;white-space:nowrap}
.OK{background:var(--okbg);color:var(--ok)}.Warning{background:var(--warnbg);color:var(--warn)}.Error{background:var(--errbg);color:var(--err)}.Info,.Skipped{background:var(--infobg);color:var(--info)}
.card.cause{background:var(--card);color:var(--fg);border-left:4px solid var(--err)}.cause.Warning{border-left-color:var(--warn)}.cause h3{margin:0 0 6px;font-size:16px}
.do{margin-top:8px;padding:8px 10px;background:var(--bg);border-radius:6px}.do b{display:block;font-size:12px;text-transform:uppercase;color:var(--mut)}
details{border-top:1px solid var(--line);padding:8px 0}summary{cursor:pointer;display:flex;gap:10px;align-items:center;list-style:none}summary::-webkit-details-marker{display:none}summary .t{flex:1}
pre{white-space:pre-wrap;word-break:break-word;background:var(--bg);padding:8px;border-radius:6px;font-size:12px;margin:8px 0 0}
table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}tr.hl td{background:var(--warnbg)}.facts td:first-child{color:var(--mut);width:160px}
.lad td:first-child{width:36px;color:var(--mut)}.lad td:last-child{width:140px;text-align:right;white-space:nowrap}.lad tr.fail .pill{background:var(--card)}.lad .sid{color:var(--mut);font-size:12px;margin-left:6px}.lad .arrow{color:var(--err);font-weight:600;margin-top:2px}.lad tr.fail td{background:var(--errbg)}.related{margin-top:8px;color:var(--mut);font-size:13px}.related b{color:var(--warn)}
</style></head><body><div class="wrap">
<h1>$(L "Troubleshooting:" "Felsökning:") $(e "$HOST")</h1>
<div class="mut">$(date "+%Y-%m-%d %H:%M") &middot; $(L "Checked for:" "Kontrollerat:") <b>$(symptom_names)</b> &middot; $(if [ $IS_LAPTOP = 1 ]; then L "Laptop" "Bärbar dator"; else L "Desktop computer" "Stationär dator"; fi) &middot; $(L Run Körd) $(if [ $IS_ROOT = 1 ]; then L "as root" "som root"; else L "as a standard user" "som vanlig användare"; fi) &middot; $OS &middot; D.U.B.A.R. $TOOL_VERSION</div>
<div class="card"><span class="pill $OVERALL" style="font-size:14px;padding:6px 14px">$OTEXT</span> <span class="mut">&nbsp; $(pl "$NERR" "$(L error fel)" "$(L errors fel)") &middot; $(pl "$NWARN" "$(L warning varning)" "$(L warnings varningar)") &middot; $NOK OK</span></div>
<h2>$(L "Most likely cause" "Mest trolig orsak")</h2>
EOF
if [ -s "$TOP" ]; then
  while IFS="$FS" read -r st _ ti tx fx _; do
    # "May be related: ..." is appended to the finding text; show it as its own line under the card instead of inside the text
    relmark="$(L "May be related: " "Kan hänga ihop: ")"; reltx=""
    case "$tx" in *"$relmark"*) reltx=${tx#*"$relmark"}; tx=${tx%%"$relmark"*}; tx=${tx% };; esac
    echo "$(L "<div class=\"card cause $st\"><h3>$(e "$ti") <span class=\"pill $st\">$st</span></h3><div>$(e "$tx")</div>" "<div class=\"card cause $st\"><h3>$(e "$ti") <span class=\"pill $st\">$(label "$st")</span></h3><div>$(e "$tx")</div>")"
    [ -n "$fx" ] && echo "$(L "<div class=\"do\"><b>What to do</b>$(e "$fx")</div>" "<div class=\"do\"><b>Gör så här</b>$(e "$fx")</div>")"
    [ -n "$reltx" ] && echo "<div class=\"related\"><b>$(e "${relmark% }")</b> $(e "$reltx")</div>"
    echo "</div>"
  done < "$TOP"
else
  echo "$(L '<div class="card">No problems were found that explain the symptom. Restart the computer fully, test again, and run the tool with <b>Full check</b>.</div>' '<div class="card">Inga fel hittades som förklarar symptomet. Starta om datorn helt, testa igen och kör verktyget med <b>Full kontroll</b>.</div>')"
fi
if [ -s "$LADDERS" ]; then
  echo "$(L "<h2>Troubleshooting ladders</h2>" "<h2>Felsökningsstegar</h2>")"
  while IFS="$FS" read -r lid ltitle _; do
    fid=$(awk -F"$FS" -v l="$lid" '$1==l{print $2; exit}' "$LADRES"); ctitle=""
    if [ -n "$fid" ]; then
      ctitle=$(awk -F"$FS" -v l="$lid" '$1==l{print $3; exit}' "$CAUSES")
      [ -n "$ctitle" ] || ctitle=$(awk -F"$FS" -v l="$lid" -v f="$fid" '$1==l && $2==f{print $4; exit}' "$STEPS" | { read -r ft; L "Unknown cause in step $fid: $ft" "Okänd orsak i steg $fid: $ft"; })
    fi
    echo "<div class=\"card lad\"><div class=\"mut\" style=\"font-weight:600;margin-bottom:4px\">$(e "$ltitle")</div><table>"
    n=0
    while IFS="$FS" read -r _ sid sst stt stx _; do
      n=$((n + 1))
      note=$stx; [ "$sst" = not_tested ] && note="$(L "Not tested (step above failed)" "Inte testat (steget ovanför fallerade)")"
      cls=Info; case "$sst" in ok) cls=OK;; fail) cls=Error;; warn) cls=Warning;; esac
      slab=$sst; case "$sst" in ok) slab=OK;; fail) slab="$(L Error Fel)";; warn) slab="$(L Warning Varning)";; "n/a") slab="n/a";; not_checked) slab="$(L "Not checked" "Inte kontrollerat")";; not_tested) slab="$(L "Not tested" "Inte testat")";; esac
      trc=""; arrow=""
      if [ "$sid" = "$fid" ]; then trc=' class="fail"'; [ -n "$ctitle" ] && arrow="<div class=\"arrow\">&larr; $(e "$ctitle")</div>"; fi
      echo "<tr$trc><td>$n</td><td>$(e "$stt")<span class=\"sid\">$(e "$sid")</span>$([ -n "$note" ] && echo "<div class=\"mut\">$(e "$note")</div>")$arrow</td><td><span class=\"pill $cls\">$(e "$slab")</span></td></tr>"
    done < <(awk -F"$FS" -v l="$lid" '$1==l' "$STEPS")
    echo "</table></div>"
  done < "$LADDERS"
fi
if [ -n "$PREV_TIME" ]; then
  echo "$(L "<h2>Changed since the previous run ($(e "$PREV_TIME"))</h2><div class=\"card\">" "<h2>Ändrat sedan förra körningen ($(e "$PREV_TIME"))</h2><div class=\"card\">")"
  if [ -n "$CHANGES" ]; then echo "$(L "<details><summary><span class=\"t\">$(pl "$(echo "$CHANGES" | wc -l | tr -d ' ')" change)</span></summary><pre>$(e "$CHANGES")</pre></details>" "<details><summary><span class=\"t\">$(pl "$(echo "$CHANGES" | wc -l | tr -d ' ')" ändring ändringar)</span></summary><pre>$(e "$CHANGES")</pre></details>")"; else echo "$(L "No changes." "Inga ändringar.")"; fi
  echo "</div>"
fi
echo "$(L "<h2>All checks</h2>" "<h2>Alla kontroller</h2>")"
for area in $(cut -d"$FS" -f2 "$SORTED" | awk '!s[$0]++' | tr ' ' '_'); do
  a=${area//_/ }
  echo "<div class=\"card\"><div class=\"mut\" style=\"font-weight:600\">$(e "$a")</div>"
  awk -F"$FS" -v a="$a" '$2==a' "$SORTED" | while IFS="$FS" read -r st _ ti tx fx de _; do
    echo "<details$([ "$st" = Error ] && echo ' open')><summary><span class=\"pill $st\">$(label "$st")</span><span class=\"t\">$(e "$ti")</span></summary><div style=\"margin-top:6px\">$(e "$tx")</div>"
    [ -n "$fx" ] && echo "$(L "<div class=\"do\"><b>What to do</b>$(e "$fx")</div>" "<div class=\"do\"><b>Gör så här</b>$(e "$fx")</div>")"
    [ -n "$de" ] && echo "<pre>$(printf '%s' "$de" | tr "$US" '\n' | esc)</pre>"
    echo "</details>"
  done
  echo "</div>"
done
NTL=$(wc -l < "$TL" | tr -d ' ')
echo "$(L "<h2>What happened in the last 30 days</h2><div class=\"card\">" "<h2>Vad har hänt senaste 30 dagarna</h2><div class=\"card\">")"
[ -n "$PROBLEM_EPOCH" ] && echo "$(L "<div class=\"mut\">Highlighted: events from 3 days before to 1 day after the problem started ($(e "$START_DATE")).</div>" "<div class=\"mut\">Markerat: händelser 3 dagar före till 1 dag efter att problemet började ($(e "$START_DATE")).</div>")"
echo "$(L "<details$([ -n "$PROBLEM_EPOCH" ] && echo ' open')><summary><span class=\"t\">$NTL events (updates, programs, crashes, restarts)</span></summary><table><tr><th>Time</th><th>Type</th><th>Event</th></tr>" "<details$([ -n "$PROBLEM_EPOCH" ] && echo ' open')><summary><span class=\"t\">$NTL händelser (uppdateringar, program, krascher, omstarter)</span></summary><table><tr><th>Tid</th><th>Typ</th><th>Händelse</th></tr>")"
hty=""; htx=""
head -300 "$TLF" | while IFS=$'\t' read -r t tf ty tx; do
  hl=""; [ -n "$PROBLEM_EPOCH" ] && [ "$t" -ge $((PROBLEM_EPOCH - 3*86400)) ] && [ "$t" -le $((PROBLEM_EPOCH + 2*86400)) ] && hl=' class="hl"'
  hesc hty "$ty"; hesc htx "$tx"
  echo "<tr$hl><td>$tf</td><td>$hty</td><td>$htx</td></tr>"
done
echo "</table></details></div>"
echo "$(L "<h2>About this computer</h2><div class=\"card\"><table class=\"facts\">" "<h2>Om datorn</h2><div class=\"card\"><table class=\"facts\">")"
hk=""; hv=""
while IFS=$'\t' read -r k v; do hesc hk "$k"; hesc hv "$v"; echo "<tr><td>$hk</td><td>$hv</td></tr>"; done < "$FACTS"
echo "</table></div>"
echo "$(L "<h2>Not checked</h2>" "<h2>Inte kontrollerat</h2>")"
if [ -s "$NCHK" ]; then
  echo "<div class=\"card\"><table>"
  while IFS="$FS" read -r nw _ nt; do echo "<tr><td>$(e "$nw")</td><td>$(e "$nt")</td></tr>"; done < "$NCHK"
  echo "</table></div>"
else
  echo "$(L "<div class=\"card\">Everything was checked.</div>" "<div class=\"card\">Allt kontrollerades.</div>")"
fi
if [ "$ANON" = 1 ]; then echo "$(L "<p class=\"mut\">The tool only read the computer and changed nothing. Names, addresses and IDs in this report are replaced with codes. Text the tool could not recognise as a name (for example a printer named after a person) is kept: read the report before you share it. No passwords, personal files or browser history are collected.</p>" "<p class=\"mut\">Verktyget har bara läst av datorn och inte ändrat något. Namn, adresser och ID:n i rapporten är utbytta mot koder. Text som verktyget inte kunde känna igen som ett namn (till exempel en skrivare som heter som en person) finns kvar: läs rapporten innan du delar den. Inga lösenord, personliga filer eller webbhistorik samlas in.</p>")"
else echo "$(L "<p class=\"mut\">The tool only read the computer and changed nothing. The report contains the computer name, user name and IP addresses - handle the USB stick and the ZIP file accordingly. No passwords, personal files or browser history are collected.</p>" "<p class=\"mut\">Verktyget har bara läst av datorn och inte ändrat något. Rapporten innehåller datornamn, användarnamn och IP-adresser - hantera USB-minnet och ZIP-filen därefter. Inga lösenord, personliga filer eller webbhistorik samlas in.</p>")"; fi
echo "<p class=\"mut\">$(L "Run time: $RUN_SEC s" "Körtid: $RUN_SEC s")$([ -n "$SLOW" ] && printf '%s' "$(L ". Slowest: " ". Långsammast: ")$(e "$SLOW")") (D.U.B.A.R. $TOOL_VERSION).</p>"
echo "</div></body></html>"
} > "$H"

{
  echo "$(L "Troubleshooting $HOST $(date '+%Y-%m-%d %H:%M') - checked for: $(symptom_names)" "Felsökning $HOST $(date '+%Y-%m-%d %H:%M') - kontrollerat: $(symptom_names)")"
  echo "$(L "Result: $OTEXT ($(pl "$NERR" error), $(pl "$NWARN" warning))" "Resultat: $OTEXT ($NERR fel, $(pl "$NWARN" varning varningar))")"; echo ""
  while IFS="$FS" read -r st _ ti tx fx _; do echo "$(L "* $st: $ti - $tx" "* $(label "$st"): $ti - $tx")"; [ -n "$fx" ] && echo "$(L "  What to do: $fx" "  Gör så här: $fx")"; done < "$TOP"
  awk -F"$FS" '$2!=""{f=1} END{exit f?0:1}' "$LADRES" 2>/dev/null && echo ""
  while IFS="$FS" read -r lid ltitle _; do
    fid=$(awk -F"$FS" -v l="$lid" '$1==l{print $2; exit}' "$LADRES"); [ -n "$fid" ] || continue
    ctitle=$(awk -F"$FS" -v l="$lid" '$1==l{print $3; exit}' "$CAUSES")
    [ -n "$ctitle" ] || ctitle=$(awk -F"$FS" -v l="$lid" -v f="$fid" '$1==l && $2==f{print $4; exit}' "$STEPS" | { read -r ft; L "Unknown cause in step $fid: $ft" "Okänd orsak i steg $fid: $ft"; })
    echo "$(L "Ladder $ltitle: fails at $fid – $ctitle" "Stege $ltitle: fel i $fid – $ctitle")"
  done < "$LADDERS"
  echo "$(L "Not checked: $(wc -l < "$NCHK" | tr -d ' ')" "Inte kontrollerat: $(wc -l < "$NCHK" | tr -d ' ')")"
} > "$(L "$DIR/summary.txt" "$DIR/sammanfattning.txt")"

awk -F"$FS" "$CSV_AWK"' { print q($1) ";" q($2) ";" q($3) ";" q($4) ";" q($5) }' "$SORTED" > "$(L "$LOG/results.csv" "$LOG/resultat.csv")"
# Machine-readable results, e.g. for a ticket system or a script that collects reports
awk -v FS="$FS" -v US="$US" -v host="$HOST" -v anon="$([ "$ANON" = 1 ] && echo true || echo false)" -v runsec="$RUN_SEC" -v times="$TIMES" -v ver="$TOOL_VERSION" -v lang="$JLANG" -v sym="$SYMPTOM" -v overall="$OVERALL" -v facts="$FACTS" -v top="$TOP" -v steps="$STEPS" -v causes="$CAUSES" -v ladres="$LADRES" -v ladders="$LADDERS" -v nchk="$NCHK" -v d_id="$DET_IDENTITY" -v d_mg="$DET_MANAGEMENT" -v d_srv="$DET_MGMT_SERVER" -v dev="$([ $IS_LAPTOP = 1 ] && echo laptop || echo desktop)" -v d_cloud="$DET_CLOUD" '
  function j(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, "\\t", s); gsub(/\r/, "", s); gsub(US, "\\n", s); gsub(/[\001-\010\013-\037]/, "", s); return "\"" s "\"" }
  BEGIN {
    printf "{\n  \"tool\": \"DUBAR\",\n  \"version\": %s,\n  \"language\": %s,\n  \"computer\": %s,\n  \"anonymized\": %s,\n  \"symptoms\": %s,\n  \"overall\": %s,\n  \"facts\": {", j(ver), j(lang), j(host), anon, j(sym), j(overall)
    n = 0; while ((getline line < facts) > 0) { split(line, kv, "\t"); printf "%s\n    %s: %s", (n++ ? "," : ""), j(kv[1]), j(kv[2]) }
    printf "\n  },\n  \"most_likely_cause\": ["
    n = 0; while ((getline line < top) > 0) { split(line, f, FS); printf "%s%s", (n++ ? ", " : ""), j(f[3]) }
    printf "],\n  \"findings\": ["
  }
  { gsub(/^ +| +$/, "", $7); printf "%s\n    {\"status\": %s, \"area\": %s, \"title\": %s, \"text\": %s, \"fix\": %s, \"details\": %s, \"tags\": %s, \"weight\": %d, \"needs_admin\": %s, \"applies_to\": %s, \"not_applicable\": %s}", (NR > 1 ? "," : ""), j($1), j($2), j($3), j($4), j($5), j($6), j($7), $8, ($9 == "admin" ? "true" : "false"), ($10 != "" ? j($10) : "null"), ($13 == "na" ? "true" : "false") }
  END {
    printf "\n  ],\n  \"detected\": {\n    \"identity\": %s,\n    \"management\": %s,\n    \"management_server\": %s,\n    \"device\": %s,\n    \"cloud\": [", j(d_id), j(d_mg), j(d_srv), j(dev)
    n = split(d_cloud, cl, " "); for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? ", " : ""), j(cl[i])
    printf "]\n  },\n  \"ladders\": ["
    while ((getline line < steps) > 0) { split(line, f, FS); k = ++sc[f[1]]; sl[f[1], k] = line }
    while ((getline line < causes) > 0) { split(line, f, FS); if (!(f[1] in cp)) { cp[f[1]] = f[2]; ct[f[1]] = f[3]; cx[f[1]] = f[4]; cf[f[1]] = f[5] } }
    while ((getline line < ladres) > 0) { split(line, f, FS); fa[f[1]] = f[2]; un[f[1]] = f[3]; rl[f[1]] = f[4] }
    nl = 0
    while ((getline line < ladders) > 0) {
      split(line, f, FS); id = f[1]
      printf "%s\n    {\"id\": %s, \"title\": %s, \"failed_at\": %s, \"cause\": ", (nl++ ? "," : ""), j(id), j(f[2]), (fa[id] != "" ? j(fa[id]) : "null")
      if (id in cp) printf "{\"pattern\": %s, \"title\": %s, \"text\": %s, \"fix\": %s}", j(cp[id]), j(ct[id]), j(cx[id]), j(cf[id]); else printf "null"
      printf ", \"unknown_cause\": %s, \"related\": [", (un[id] == "true" ? "true" : "false")
      m = split(rl[id], rr, "\t"); c = 0
      for (i = 1; i <= m; i++) if (rr[i] != "") printf "%s%s", (c++ ? ", " : ""), j(rr[i])
      printf "], \"steps\": ["
      for (k = 1; k <= sc[id]; k++) {
        split(sl[id, k], g, FS); np = split(g[7], pp, " ")
        printf "%s\n      {\"id\": %s, \"title\": %s, \"status\": %s, \"text\": %s, \"raw\": %s, \"patterns_checked\": [", (k > 1 ? "," : ""), j(g[2]), j(g[4]), j(g[3]), j(g[5]), j(g[6])
        for (i = 1; i <= np; i++) printf "%s%s", (i > 1 ? ", " : ""), j(pp[i])
        printf "]}"
      }
      printf "\n    ]}"
    }
    printf "\n  ],\n  \"not_checked\": ["
    nn = 0
    while ((getline line < nchk) > 0) { split(line, f, FS); printf "%s\n    {\"what\": %s, \"reason\": %s, \"text\": %s}", (nn++ ? "," : ""), j(f[1]), j(f[2]), j(f[3]) }
    printf "\n  ],\n  \"run_seconds\": %d,\n  \"timings\": [", runsec
    nn = 0
    while ((getline line < times) > 0) { split(line, f, "\t"); printf "%s\n    {\"check\": %s, \"seconds\": %d}", (nn++ ? "," : ""), j(f[1]), f[2] }
    printf "\n  ]\n}\n"
  }' "$SORTED" > "$DIR/results.json"
[ -n "$SP_DIR" ] && rm -rf "$SP_DIR"
rm -f "$FIND" "$TL" "$TLF" "$TIMES" "$FACTS" "$SNAP" "$SORTED" "$TOP" "$LADDERS" "$STEPS" "$STEPS.new" "$CAUSES" "$LADRES" "$NCHK" "$PINNED" "$COVERED"
if [ "$ANON" = 1 ]; then
  # text files are cleaned and copied; anything else could hold names that cannot be found, so it is left out
  SKIPPED=""
  ( cd "$DIR" && find . -type f ! -name '.*' ) | while IFS= read -r rel; do
    case "$rel" in *.html|*.htm|*.json|*.csv|*.txt|*.log|*.xml) ;; *) echo "$rel" >> "$ANON_WORK/skipped"; continue;; esac
    mkdir -p "$FINAL_DIR/$(dirname "$rel")"
    cp "$DIR/$rel" "$ANON_WORK/one" && anon_files "$ANON_WORK/one" && mv -f "$ANON_WORK/one" "$FINAL_DIR/$rel"
  done
  [ -s "$ANON_WORK/skipped" ] && SKIPPED=$(tr '\n' ' ' < "$ANON_WORK/skipped")
  rm -rf "$ANON_WORK"
  DIR="$FINAL_DIR"; H="$(L "$DIR/report.html" "$DIR/rapport.html")"
  [ -n "$SKIPPED" ] && echo "$(L "  Left out of the anonymized report (cannot be cleaned): $SKIPPED" "  Utelämnat ur den anonymiserade rapporten (går inte att tvätta): $SKIPPED")"
fi
ZIP="$BASE/$RNAME.zip"
if have zip; then (cd "$BASE" && zip -qr "$ZIP" "$RNAME"); else ZIP="$BASE/$RNAME.tar.gz"; tar -czf "$ZIP" -C "$BASE" "$RNAME"; fi
# Under sudo the files belong to root: give them to the person who ran sudo, so they can open and delete them (fails quietly on FAT)
if [ $IS_ROOT = 1 ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
  chown -R -h "$SUDO_USER" "$DIR" "$HIST" "$ZIP" 2>/dev/null
  [ -O "$BASE" ] && chown -h "$SUDO_USER" "$BASE" 2>/dev/null   # only a report folder that root itself created
fi

echo ""
echo "$(L "  Done: $OTEXT ($(pl "$NERR" error), $(pl "$NWARN" warning))" "  Klart: $OTEXT ($NERR fel, $(pl "$NWARN" varning varningar))")"
echo "$(L "  Report: $H" "  Rapport: $H")"
echo "$(L "  ZIP to send: $ZIP" "  ZIP att skicka: $ZIP")"
[ $WRITE_OK = 0 ] && echo "$(L "  NOTE: The report folder on the USB stick could not be used (not writable, or a link), so the report was saved in your home folder." "  OBS: Rapportmappen på USB-minnet gick inte att använda (skrivskyddad eller en länk), så rapporten sparades i din hemkatalog.")"
if [ -z "$NO_OPEN" ]; then
  # Never start a browser as root: under sudo the report is only shown as a path to open
  if [ $IS_ROOT = 1 ]; then echo "$(L "  Open the report in your browser (it is not opened automatically when run as root)." "  Öppna rapporten i webbläsaren (den öppnas inte automatiskt när verktyget körs som root).")"
  elif [ "$OS" = "Darwin" ]; then open "$H"; else xdg-open "$H" >/dev/null 2>&1 & fi
fi
case "$OVERALL" in Error) exit 2;; Warning) exit 1;; *) exit 0;; esac
