#!/bin/bash
# Started with "sh dubar-phone.sh" (dash on Ubuntu/Debian): run again with bash. This line is plain POSIX sh, so dash can read it.
if [ -z "${BASH_VERSION:-}" ]; then exec bash "$0" "$@"; fi
# D.U.B.A.R. Telefon / Phone (Diagnostic Utility Before Admin Resolution) - Android, GrapheneOS and iPhone, from macOS and Linux
# (also on Pin, D.A.G.A.G.). Reads the state of a phone cabled to this computer and writes a plain-language report.
# READ-ONLY: nothing is changed on the phone and nothing is installed on it. The only thing written is the report.
# Written for bash 3.2 (default on macOS) and newer, and for mawk / BWK awk (no gawk-only features).
#
# Which commands may run (the allowlist; tests/phone-test.sh logs every call of fake tools and fails on anything else):
#   adb devices -l
#   adb -s <serial> get-state
#   adb -s <serial> shell getprop <key> | dumpsys battery | dumpsys wifi | df /data | df -k /data | settings get global <key>
#                         settings get secure <key> | logcat -b crash -d -t 500 | date +%s | uptime
#   idevice_id -l
#   ideviceinfo [-u <udid>] [-k ProductType|ProductVersion|BuildVersion | -q com.apple.mobile.battery | -q com.apple.disk_usage]
#   idevicediagnostics [-u <udid>] ioregentry AppleSmartBattery
#   idevicepair [-u <udid>] validate
# Pairing (idevicepair pair) is never done here: pairing writes a trust record on the phone and on this computer, so only the
# person decides (on the phone, or with the button in D.A.G.A.G.). Both functions below (adbs, ios) refuse anything else.
#
# Privacy: serial number, IMEI, phone number, ICCID, Wi-Fi name and address, Bluetooth/Wi-Fi MAC, accounts, the name of the
# phone and the list of installed apps are never written or shown. The serial number is only used to talk to the right phone.

TOOL_VERSION="1.8.0"
TOOL_DATE="2026-12-07"
# Newest iOS major version and the date it was looked up. iOS older than (newest - 1) gets a warning. A year after the date the
# table is too old to judge with, and the check says so instead (like the lifecycle tables in dubar.sh).
IOS_CURRENT_MAJOR=26
IOS_TABLE_DATE="2026-12-07"

usage() {
  cat <<'USAGE'
Usage: dubar-phone.sh [--lang en|sv] [--anonymize] [--no-open] [--out DIR] [--adb PATH] [--host-time-unknown] [--json-only]

  A read-only check of the phone cabled to this computer (Android, GrapheneOS or iPhone). It changes nothing on the phone.
  --lang      report language (default: from $LANG, otherwise English).
  --anonymize the name of the report is a code (phone-xxxxxx, from the serial number and a random key for this run only).
  --no-open   don't open the report in a browser (same as NO_OPEN=1).
  --out DIR   the folder the report folder is created in (default: reports next to this tool).
  --adb PATH  use this adb (default: adb from PATH).
  --host-time-unknown
              this computer's clock may be wrong (no network time): the phone clock is not compared with it.
  --json-only write only results.json (no report page, no summary).
  --help      show this help.

Exit code: 0 = no problems, 1 = warnings, 2 = errors found, 3 = bad arguments, 4 = no phone found
(results.json is still written, with PHONE_NONE and the steps to connect a phone).
USAGE
}

JLANG="${DUBAR_LANG:-}"
ANON=0
NO_OPEN="${NO_OPEN:-}"
OUT_DIR=""
ADB_OPT=""
HOST_TIME_UNKNOWN=0
JSON_ONLY=0
bad_arg() { echo "  $1" >&2; usage >&2; exit 3; }
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0;;
    --lang) [ $# -ge 2 ] || bad_arg "--lang needs en or sv"; JLANG="$2"; shift;;
    --lang=*) JLANG="${1#--lang=}";;
    --anonymize) ANON=1;;
    --no-open) NO_OPEN=1;;
    --out) [ $# -ge 2 ] || bad_arg "--out needs a folder"; OUT_DIR="$2"; shift;;
    --out=*) OUT_DIR="${1#--out=}";;
    --adb) [ $# -ge 2 ] || bad_arg "--adb needs a path"; ADB_OPT="$2"; shift;;
    --adb=*) ADB_OPT="${1#--adb=}";;
    --host-time-unknown) HOST_TIME_UNKNOWN=1;;
    --json-only) JSON_ONLY=1;;
    *) bad_arg "Unknown option: $1";;
  esac
  shift
done
if [ -z "$JLANG" ]; then case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in sv*) JLANG=sv;; *) JLANG=en;; esac; fi
case "$JLANG" in en|sv) ;; *) echo "  Unknown language '$JLANG' (use en or sv)" >&2; exit 3;; esac
L() { if [ "$JLANG" = sv ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
# bash 5.2 and later turn & in ${var//pattern/replacement} into the matched text; here a plain & is meant (as in bash 3.2)
shopt -u patsub_replacement 2>/dev/null || true

OS="$(uname -s)"
case "$OS" in Darwin|Linux) ;; *) echo "  D.U.B.A.R. Phone runs on macOS and Linux (Windows has its own Dubar-Phone.ps1). This system is: $OS" >&2; exit 3;; esac
have() { command -v "$1" >/dev/null 2>&1; }
NOW_EPOCH=$(date +%s)
STAMP=$(date +%Y-%m-%d_%H%M)
TODAY=$(date +%Y-%m-%d)

# ---------------------------------------------------------------- adb and libimobiledevice
ADB=""
if [ -n "$ADB_OPT" ]; then
  if [ -f "$ADB_OPT" ] && [ -x "$ADB_OPT" ]; then ADB="$ADB_OPT"
  elif have "$ADB_OPT"; then ADB="$(command -v "$ADB_OPT")"
  else echo "  --adb: '$ADB_OPT' is not a program that can be run" >&2; exit 3; fi
elif have adb; then ADB="$(command -v adb)"; fi
TMO=""; have timeout && TMO=timeout; [ -z "$TMO" ] && have gtimeout && TMO=gtimeout
# run_t SECONDS COMMAND...: with a time limit when the computer has timeout (macOS does not, without coreutils)
run_t() { local s="$1"; shift; if [ -n "$TMO" ]; then "$TMO" "$s" "$@"; else "$@"; fi; }

# Android: only the commands in the allowlist above. A key is letters, digits, dot and underscore, nothing else.
SERIAL=""
adbs() {
  local ok=0 k
  case "$*" in
    "dumpsys battery"|"dumpsys wifi"|"df /data"|"df -k /data"|"logcat -b crash -d -t 500"|"date +%s"|"uptime") ok=1;;
    "getprop "?*) if [ $# = 2 ]; then k="$2"; case "$k" in *[!A-Za-z0-9._]*) ;; *) ok=1;; esac; fi;;
    "settings get global "?*|"settings get secure "?*) if [ $# = 4 ]; then k="$4"; case "$k" in *[!A-Za-z0-9._]*) ;; *) ok=1;; esac; fi;;
  esac
  if [ $ok != 1 ]; then echo "  Internal error: refused to run '$*' on the phone (not in the read-only allowlist)" >&2; return 1; fi
  run_t 30 "$ADB" -s "$SERIAL" shell "$@" 2>/dev/null | tr -d '\r'
}
adb_list() { run_t 20 "$ADB" devices -l 2>/dev/null | tr -d '\r'; }
adb_state() { run_t 10 "$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r'; }

# iPhone: UDID is the id of the phone (like a serial number): only used for -u, never written.
UDID=""
ios() {
  local tool="$1" ok=0; shift
  case "$tool $*" in
    "idevicepair -u $UDID validate"|"idevicediagnostics -u $UDID ioregentry AppleSmartBattery") ok=1;;
    "ideviceinfo -u $UDID -k ProductType"|"ideviceinfo -u $UDID -k ProductVersion"|"ideviceinfo -u $UDID -k BuildVersion") ok=1;;
    "ideviceinfo -u $UDID -q com.apple.mobile.battery"|"ideviceinfo -u $UDID -q com.apple.disk_usage") ok=1;;
    "idevice_id -l") ok=1;;
  esac
  if [ $ok != 1 ]; then echo "  Internal error: refused to run '$tool' (not in the read-only allowlist)" >&2; return 1; fi
  run_t 30 "$tool" "$@" 2>&1 | tr -d '\r'
}

# ---------------------------------------------------------------- small helpers
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
digits() { case "$1" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }
# days_from_civil Y M D: day number counted from 1970-01-01 (pure arithmetic, so GNU and BSD date differences do not matter)
days_from_civil() {
  local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy doe
  [ "$m" -le 2 ] && y=$((y - 1))
  era=$((y / 400)); yoe=$((y - era * 400))
  doy=$(( (153 * ((m + 9) % 12) + 2) / 5 + d - 1 ))
  doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
  echo $((era * 146097 + doe - 719468))
}
ymd_days() { # YYYY-MM-DD -> day number, empty when it is not a date
  case "$1" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) days_from_civil "${1:0:4}" "${1:5:2}" "${1:8:2}";; esac
}
tenths() { # tenths() 735 -> 73.5
  printf '%d.%d' $(($1 / 10)) $(($1 % 10))
}
sha() {
  if have sha256sum; then sha256sum | cut -c1-64
  elif have shasum; then shasum -a 256 | cut -c1-64
  elif have openssl; then openssl dgst -sha256 | sed 's/^.*= *//'
  else cksum | awk '{ printf "%08x%08x", $1, $2 }'; fi
}
SALT=""
anon_code() { # a code from an id and the random salt of this run: not reversible, different in every run
  if [ -z "$SALT" ]; then
    SALT=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    [ -n "$SALT" ] || SALT="$RANDOM$RANDOM$$$(date +%s)"
  fi
  printf '%s' "$SALT:$1" | sha | cut -c1-6
}

# ---------------------------------------------------------------- findings, facts, not checked
F_ST=(); F_ID=(); F_TI=(); F_TX=(); F_FX=(); F_DE=(); F_W=()
# add STATUS ID TITLE TEXT [FIX] [DETAILS] [WEIGHT 1-10]
add() {
  local n=${#F_ST[@]}
  F_ST[n]="$1"; F_ID[n]="$2"; F_TI[n]="$3"; F_TX[n]="$4"; F_FX[n]="${5:-}"; F_DE[n]="${6:-}"; F_W[n]="${7:-5}"
}
K_K=(); K_V=()
fact() { local n=${#K_K[@]}; K_K[n]="$1"; K_V[n]="$2"; }
N_W=(); N_R=(); N_T=()
# nc WHAT REASON TEXT: something that was not checked (reason: missing_command, timeout, other, ...)
nc() { local n=${#N_W[@]}; N_W[n]="$1"; N_R[n]="$2"; N_T[n]="$3"; }

PLATFORM=""
MODEL_RAW=""
COMPUTER=""

# ---------------------------------------------------------------- the "no phone" result
none_result() { # none_result TEXT-EN TEXT-SV
  add Info PHONE_NONE "$(L "No phone found" "Ingen telefon hittades")" "$(L "$1" "$2")" "$(L \
"Android: 1) Open Settings > About phone and tap Build number 7 times. 2) Open Settings > System > Developer options and turn on USB debugging. 3) Cable the phone to this computer, unlock it and tap Allow when it asks about USB debugging (the RSA key).
GrapheneOS: unlock the phone first. If the USB-C port is set to \"Charging-only when locked\" it does not talk to the computer until the phone is unlocked.
iPhone: unlock the phone and tap Trust (Lita på) when it asks.
Work phone: the developer options can be blocked. Ask IT." \
"Android: 1) Öppna Inställningar > Om telefonen och tryck 7 gånger på Build-nummer. 2) Öppna Inställningar > System > Utvecklaralternativ och slå på USB-felsökning. 3) Koppla in telefonen, lås upp den och tryck Tillåt när den frågar om USB-felsökning (RSA-nyckeln).
GrapheneOS: lås upp telefonen först. Om USB-C-porten är inställd på \"Endast laddning när låst\" pratar den inte med datorn förrän telefonen är upplåst.
iPhone: lås upp telefonen och tryck Lita på (Trust) när den frågar.
Jobbtelefon: utvecklaralternativen kan vara spärrade. Fråga IT.")" "" 5
}

# ---------------------------------------------------------------- Android and GrapheneOS
check_android() {
  PLATFORM=android
  local model maker rel build patch fp brand desc pname buser blob GOS=0 flavor
  model=$(adbs getprop ro.product.model); maker=$(adbs getprop ro.product.manufacturer); rel=$(adbs getprop ro.build.version.release)
  build=$(adbs getprop ro.build.display.id); patch=$(adbs getprop ro.build.version.security_patch)
  fp=$(adbs getprop ro.build.fingerprint); brand=$(adbs getprop ro.product.brand); desc=$(adbs getprop ro.build.description)
  pname=$(adbs getprop ro.product.name); buser=$(adbs getprop ro.build.user)
  if [ -z "$model" ] && [ -z "$rel" ]; then
    none_result "A phone is connected but it does not answer (the screen may be locked, or the USB debugging question on it is not answered). Unlock the phone and run the check again." \
                "En telefon är ansluten men den svarar inte (skärmen kan vara låst, eller så är frågan om USB-felsökning obesvarad). Lås upp telefonen och kör kontrollen igen."
    return 1
  fi
  # GrapheneOS: no official property is documented for this (to be confirmed on a real phone). So any of fingerprint, display id,
  # description, product name or brand containing "grapheneos" (any case), or ro.build.user being "grapheneos", counts.
  blob=$(lc "$fp $build $desc $pname $brand")
  case "$blob" in *grapheneos*) GOS=1;; esac
  [ "$(lc "$buser")" = grapheneos ] && GOS=1
  flavor=Android; [ $GOS = 1 ] && flavor=GrapheneOS
  MODEL_RAW="$model"
  fact platform android; fact model "$model"; fact maker "$maker"; fact android_version "$rel"; fact build "$build"; fact os_flavor "$flavor"
  [ -n "$patch" ] && fact security_patch "$patch"

  add Info PHONE_OS_INFO "$(L "Phone and software" "Telefon och programvara")" \
    "$(L "$model ($maker), $flavor, Android $rel, build $build." "$model ($maker), $flavor, Android $rel, bygge $build.")" "" "" 10

  # Security patch age
  local pd td age
  pd=$(ymd_days "$patch"); td=$(ymd_days "$TODAY")
  if [ -n "$pd" ] && [ -n "$td" ]; then
    age=$((td - pd)); fact patch_age_days "$age"
    if [ "$age" -gt 180 ]; then
      add Error PHONE_PATCH_OLD "$(L "Security updates are far behind" "Säkerhetsuppdateringarna ligger långt efter")" \
        "$(L "The last security patch is from $patch, $age days ago. A phone without recent patches has known holes that others can use." "Senaste säkerhetsuppdateringen är från $patch, för $age dagar sedan. En telefon utan färska uppdateringar har kända hål som andra kan utnyttja.")" \
        "$(L "Open Settings > System > System update and install what is offered. If nothing is offered, the maker may no longer support this phone model." "Öppna Inställningar > System > Systemuppdatering och installera det som erbjuds. Erbjuds inget kan tillverkaren ha slutat stödja den här modellen.")" "patch=$patch" 8
    elif [ "$age" -gt 90 ]; then
      add Warning PHONE_PATCH_OLD "$(L "Security updates are behind" "Säkerhetsuppdateringarna ligger efter")" \
        "$(L "The last security patch is from $patch, $age days ago." "Senaste säkerhetsuppdateringen är från $patch, för $age dagar sedan.")" \
        "$(L "Open Settings > System > System update and install what is offered." "Öppna Inställningar > System > Systemuppdatering och installera det som erbjuds.")" "patch=$patch" 7
    else
      add OK PHONE_PATCH_OLD "$(L "Security updates are recent" "Säkerhetsuppdateringarna är aktuella")" \
        "$(L "The last security patch is from $patch ($age days ago)." "Senaste säkerhetsuppdateringen är från $patch (för $age dagar sedan).")" "" "patch=$patch" 7
    fi
  else
    nc "$(L "Security patch" "Säkerhetsuppdatering")" other "$(L "The phone did not tell its security patch date." "Telefonen berättade inte datumet för säkerhetsuppdateringen.")"
  fi

  # Battery
  local bat bh bt bl bp hn
  bat=$(adbs dumpsys battery)
  if [ -z "$bat" ]; then
    nc "$(L "Battery" "Batteri")" other "$(L "The phone did not answer the battery question." "Telefonen svarade inte på batterifrågan.")"
  else
    bh=$(printf '%s\n' "$bat" | awk -F: '/^[ \t]*health:/ { gsub(/[^0-9]/, "", $2); print $2; exit }')
    bt=$(printf '%s\n' "$bat" | awk -F: '/^[ \t]*temperature:/ { gsub(/[^0-9]/, "", $2); print $2; exit }')
    bl=$(printf '%s\n' "$bat" | awk -F: '/^[ \t]*level:/ { gsub(/[^0-9]/, "", $2); print $2; exit }')
    # Newer Android may report a health percentage (the line name is not fixed, so a few are accepted)
    bp=$(printf '%s\n' "$bat" | awk '{ l = tolower($0) }
      l ~ /(battery health|health percentage|state of health)[^0-9]*[0-9]+/ { sub(/.*(battery health|health percentage|state of health)[^0-9]*/, "", l); sub(/[^0-9].*/, "", l); print l; exit }')
    [ -n "$bl" ] && fact battery_level "$bl"
    case "$bh" in
      3) hn="$(L overheating överhettat)";; 4) hn="$(L dead dött)";; 5) hn="$(L "over voltage" överspänning)";;
      6) hn="$(L "an unspecified failure" "ett ospecificerat fel")";; 7) hn="$(L "too cold" "för kallt")";; *) hn="";;
    esac
    if [ "$bh" = 2 ]; then fact battery_health Good; elif [ -n "$bh" ]; then fact battery_health "$bh"; fi
    if [ -n "$hn" ]; then
      add Warning PHONE_BATTERY_HEALTH "$(L "The battery reports a problem" "Batteriet rapporterar ett problem")" \
        "$(L "Android reports the battery as $hn." "Android rapporterar batteriet som $hn.")" \
        "$(L "Let the phone rest at room temperature and charge it with its own charger. If the message stays, the battery needs to be replaced: ask the shop or IT." "Låt telefonen vila i rumstemperatur och ladda den med sin egen laddare. Om det står kvar behöver batteriet bytas: fråga butiken eller IT.")" "health=$bh" 6
    elif digits "$bp" && [ "$bp" -le 100 ] && [ "$bp" -lt 80 ]; then
      fact battery_health_percent "$bp"
      add Warning PHONE_BATTERY_HEALTH "$(L "The battery has lost much of its capacity" "Batteriet har tappat mycket av sin kapacitet")" \
        "$(L "The battery holds $bp % of what it did when new." "Batteriet orkar $bp % av vad det gjorde som nytt.")" \
        "$(L "A battery below 80 % is normal wear but short-lived in daily use. Ask the shop or IT about a battery replacement." "Ett batteri under 80 % är normalt slitage men håller kort i vardagen. Fråga butiken eller IT om batteribyte.")" "health=$bh percent=$bp" 6
    elif [ "$bh" = 2 ]; then
      local fact_pct=""; digits "$bp" && [ "$bp" -le 100 ] && { fact battery_health_percent "$bp"; fact_pct=" ($bp %)"; }
      add OK PHONE_BATTERY_HEALTH "$(L "The battery is healthy" "Batteriet är friskt")" "$(L "Android reports the battery as good$fact_pct." "Android rapporterar batteriet som bra$fact_pct.")" "" "health=$bh" 6
    else
      nc "$(L "Battery health" "Batterihälsa")" other "$(L "The phone did not say if the battery is healthy." "Telefonen sa inte om batteriet är friskt.")"
    fi
    if digits "$bt"; then
      fact battery_temp_c "$(tenths "$bt")"
      if [ "$bt" -gt 500 ]; then
        add Error PHONE_BATTERY_HOT "$(L "The battery is very hot" "Batteriet är mycket varmt")" "$(L "The battery is $(tenths "$bt") °C. Above 50 °C it can be damaged." "Batteriet är $(tenths "$bt") °C. Över 50 °C kan det skadas.")" \
          "$(L "Unplug the charger, take off the case and let the phone cool down in the shade. Do not put it in the fridge. If it is hot again soon, stop using it and ask IT." "Dra ur laddaren, ta av skalet och låt telefonen svalna i skuggan. Lägg den inte i kylen. Blir den snart het igen: sluta använda den och fråga IT.")" "temperature=$bt" 7
      elif [ "$bt" -gt 450 ]; then
        add Warning PHONE_BATTERY_HOT "$(L "The battery is hot" "Batteriet är varmt")" "$(L "The battery is $(tenths "$bt") °C (normal is below 40)." "Batteriet är $(tenths "$bt") °C (normalt är under 40).")" \
          "$(L "Take off the case, stop charging for a while and keep the phone out of the sun. A phone that is often this hot has a problem: ask IT." "Ta av skalet, sluta ladda en stund och håll telefonen ur solen. En telefon som ofta är så varm har ett problem: fråga IT.")" "temperature=$bt" 6
      else
        add OK PHONE_BATTERY_HOT "$(L "The battery temperature is normal" "Batteriets temperatur är normal")" "$(L "The battery is $(tenths "$bt") °C." "Batteriet är $(tenths "$bt") °C.")" "" "temperature=$bt" 6
      fi
    fi
  fi

  # Storage
  local df sz av p10 hdr gb
  df=$(adbs df /data); [ -n "$df" ] || df=$(adbs df -k /data)
  hdr=$(printf '%s\n' "$df" | sed -n 1p)
  sz=$(printf '%s\n' "$df" | awk 'NR > 1 { s = s " " $0 } END { n = split(s, a, " "); if (n >= 6) print a[n-4], a[n-2] }')
  av=${sz#* }; sz=${sz% *}
  if digits "$sz" && digits "$av" && [ "$sz" -gt 0 ]; then
    p10=$((av * 1000 / sz)); fact storage_free_percent "$(tenths "$p10")"
    gb=""; case "$hdr" in *1K-blocks*|*1024-blocks*) gb=" ($(tenths $((av * 10 / 1048576))) GB)";; esac
    if [ "$p10" -lt 50 ]; then
      add Error PHONE_STORAGE_LOW "$(L "The phone is almost full" "Telefonen är nästan full")" "$(L "Only $(tenths "$p10") % of the storage is free$gb. A full phone becomes slow and can fail to update, take photos or sign in." "Bara $(tenths "$p10") % av lagringen är ledig$gb. En full telefon blir seg och kan misslyckas med uppdateringar, foton och inloggning.")" \
        "$(L "Open Settings > Storage and free space: delete what you do not need, move photos to a cloud or a computer, and clear big apps. Aim for at least 10 % free." "Öppna Inställningar > Lagring och frigör utrymme: radera det du inte behöver, flytta foton till ett moln eller en dator och rensa stora appar. Sikta på minst 10 % ledigt.")" "free_permille=$p10" 8
    elif [ "$p10" -lt 100 ]; then
      add Warning PHONE_STORAGE_LOW "$(L "The phone is running low on space" "Telefonen börjar bli full")" "$(L "$(tenths "$p10") % of the storage is free$gb." "$(tenths "$p10") % av lagringen är ledig$gb.")" \
        "$(L "Open Settings > Storage and free some space. Aim for at least 10 % free." "Öppna Inställningar > Lagring och frigör utrymme. Sikta på minst 10 % ledigt.")" "free_permille=$p10" 7
    else
      add OK PHONE_STORAGE_LOW "$(L "There is enough free storage" "Det finns gott om ledigt utrymme")" "$(L "$(tenths "$p10") % of the storage is free$gb." "$(tenths "$p10") % av lagringen är ledig$gb.")" "" "free_permille=$p10" 7
    fi
  else
    nc "$(L "Storage" "Lagring")" other "$(L "The phone did not tell how full it is." "Telefonen berättade inte hur full den är.")"
  fi

  # Settings
  local v
  v=$(adbs settings get global airplane_mode_on)
  case "$v" in
    1) add Warning PHONE_AIRPLANE_ON "$(L "Airplane mode is on" "Flygplansläge är på")" "$(L "Airplane mode switches off mobile data, calls and usually Wi-Fi." "Flygplansläge stänger av mobildata, samtal och oftast Wi-Fi.")" \
         "$(L "Swipe down from the top and tap Airplane mode (or Settings > Network & internet > Airplane mode)." "Dra ner från toppen och tryck på Flygplansläge (eller Inställningar > Nätverk och internet > Flygplansläge).")" "" 8;;
    0) add OK PHONE_AIRPLANE_ON "$(L "Airplane mode is off" "Flygplansläge är av")" "$(L "Airplane mode is off." "Flygplansläge är av.")" "" "" 8;;
  esac
  v=$(adbs dumpsys wifi | grep -o 'Wi-Fi is [a-z]*' | head -1)   # only enabled/disabled is read: the name of the network is never kept
  case "$v" in
    *disabled) add Info PHONE_WIFI_OFF "$(L "Wi-Fi is off" "Wi-Fi är av")" "$(L "Wi-Fi is switched off on the phone." "Wi-Fi är avstängt på telefonen.")" \
         "$(L "Swipe down from the top and tap Wi-Fi (or Settings > Network & internet > Wi-Fi) if you want to use it." "Dra ner från toppen och tryck på Wi-Fi (eller Inställningar > Nätverk och internet > Wi-Fi) om du vill använda det.")" "" 3;;
    *enabled) add OK PHONE_WIFI_OFF "$(L "Wi-Fi is on" "Wi-Fi är på")" "$(L "Wi-Fi is switched on." "Wi-Fi är påslaget.")" "" "" 3;;
    *) nc "Wi-Fi" other "$(L "The phone did not tell if Wi-Fi is on." "Telefonen berättade inte om Wi-Fi är på.")";;
  esac
  v=$(adbs settings get global mobile_data)
  case "$v" in
    0) add Info PHONE_MOBILE_DATA_OFF "$(L "Mobile data is off" "Mobildata är av")" "$(L "Mobile data is switched off, so the phone only has internet on Wi-Fi." "Mobildata är avstängt, så telefonen har bara internet via Wi-Fi.")" \
         "$(L "Settings > Network & internet > SIMs (or Mobile network) > Mobile data, if you want internet away from Wi-Fi." "Inställningar > Nätverk och internet > SIM-kort (eller Mobilnätverk) > Mobildata, om du vill ha internet utanför Wi-Fi.")" "" 3;;
    1) add OK PHONE_MOBILE_DATA_OFF "$(L "Mobile data is on" "Mobildata är på")" "$(L "Mobile data is switched on." "Mobildata är påslaget.")" "" "" 3;;
  esac
  v=$(adbs settings get global auto_time)
  case "$v" in
    0) add Warning PHONE_AUTO_TIME_OFF "$(L "The clock is not set automatically" "Klockan ställs inte automatiskt")" "$(L "A wrong time breaks sign-in and one-time codes (MFA)." "Fel tid ställer till det för inloggning och engångskoder (MFA).")" \
         "$(L "Settings > System > Date & time > Set time automatically." "Inställningar > System > Datum och tid > Ställ in tid automatiskt.")" "" 6;;
    1) add OK PHONE_AUTO_TIME_OFF "$(L "The clock is set automatically" "Klockan ställs in automatiskt")" "$(L "Time is set automatically." "Tiden ställs in automatiskt.")" "" "" 6;;
  esac

  # Clock against this computer
  if [ $HOST_TIME_UNKNOWN = 1 ]; then
    nc "$(L "Phone clock" "Telefonens klocka")" other "$(L "This computer's clock is not trusted (no network time), so the phone clock was not compared with it." "Den här datorns klocka är inte betrodd (ingen nätverkstid), så telefonens klocka jämfördes inte med den.")"
  else
    local pe he diff
    pe=$(adbs date +%s | head -1); he=$(date +%s)
    if digits "$pe"; then
      diff=$((pe - he)); [ $diff -lt 0 ] && diff=$((0 - diff))
      if [ $diff -gt 300 ]; then
        add Warning PHONE_CLOCK_OFF "$(L "The phone clock is wrong" "Telefonens klocka går fel")" "$(L "The phone clock differs from this computer's clock by about $((diff / 60)) minutes. A wrong time breaks sign-in and one-time codes (MFA)." "Telefonens klocka skiljer sig från datorns med ungefär $((diff / 60)) minuter. Fel tid ställer till det för inloggning och engångskoder (MFA).")" \
          "$(L "Settings > System > Date & time: turn on Set time automatically and pick the right time zone." "Inställningar > System > Datum och tid: slå på Ställ in tid automatiskt och välj rätt tidszon.")" "seconds_off=$diff" 6
      else
        add OK PHONE_CLOCK_OFF "$(L "The phone clock is right" "Telefonens klocka går rätt")" "$(L "The phone clock matches this computer's clock." "Telefonens klocka stämmer med datorns.")" "" "seconds_off=$diff" 6
      fi
    else
      nc "$(L "Phone clock" "Telefonens klocka")" other "$(L "The phone did not tell its time." "Telefonen berättade inte vad klockan är.")"
    fi
  fi

  # Crashes (the crash buffer only: nothing is written to a file)
  local cr nc_ top ctxt
  cr=$(adbs logcat -b crash -d -t 500)
  nc_=$(printf '%s\n' "$cr" | awk '/Process: [^ ,]+,/ || />>> [^ ]+ <<</ { c++ } END { print c + 0 }')
  if digits "$nc_"; then
    if [ "$nc_" -gt 5 ]; then
      top=$(printf '%s\n' "$cr" | awk '
        /Process: [^ ,]+,/ { match($0, /Process: [^ ,]+/); p = substr($0, RSTART + 9, RLENGTH - 9); c[p]++; next }
        />>> [^ ]+ <<</ { match($0, />>> [^ ]+/); p = substr($0, RSTART + 4, RLENGTH - 4); c[p]++ }
        END { for (p in c) print c[p] " " p }' | sort -k1,1nr -k2,2 | head -3 | awk '{ printf "%s%s (%s)", (NR > 1 ? ", " : ""), $2, $1 }')
      ctxt="$(L "$nc_ crashes in the phone's crash log." "$nc_ krascher i telefonens kraschlogg.")"
      if [ $ANON = 0 ] && [ -n "$top" ]; then ctxt="$ctxt $(L "Most often: $top." "Oftast: $top.")"; fi
      add Warning PHONE_CRASHES "$(L "Apps keep crashing" "Appar kraschar om och om igen")" "$ctxt" \
        "$(L "Update the apps that crash (Play Store > your profile > Manage apps) and restart the phone. If one app keeps crashing, clear its storage or reinstall it." "Uppdatera apparna som kraschar (Play Butik > din profil > Hantera appar) och starta om telefonen. Kraschar en app hela tiden: rensa dess data eller installera om den.")" "crashes=$nc_" 5
    else
      add OK PHONE_CRASHES "$(L "No repeated app crashes" "Inga upprepade apphaverier")" "$(L "$nc_ crashes in the phone's crash log (up to 5 is normal)." "$nc_ krascher i telefonens kraschlogg (upp till 5 är normalt).")" "" "crashes=$nc_" 5
    fi
  fi

  # Uptime
  local up ud
  up=$(adbs uptime | head -1)
  case "$up" in
    *" up "*)
      ud=$(printf '%s' "$up" | sed -n 's/.* up \([0-9][0-9]*\) day.*/\1/p'); [ -n "$ud" ] || ud=0
      fact uptime_days "$ud"
      if [ "$ud" -gt 14 ]; then
        add Info PHONE_UPTIME_LONG "$(L "The phone has not been restarted for a long time" "Telefonen har inte startats om på länge")" "$(L "The phone has been on for $ud days." "Telefonen har varit igång i $ud dagar.")" \
          "$(L "Restart it now and then (hold the power button > Restart). It clears small faults and lets updates finish." "Starta om den ibland (håll in strömknappen > Starta om). Det rensar små fel och låter uppdateringar bli klara.")" "uptime_days=$ud" 2
      else
        add OK PHONE_UPTIME_LONG "$(L "The phone was restarted recently" "Telefonen har startats om nyligen")" "$(L "The phone has been on for $ud days." "Telefonen har varit igång i $ud dagar.")" "" "uptime_days=$ud" 2
      fi;;
  esac

  # USB debugging is on, or this check could not run
  if [ $GOS = 1 ]; then
    add Warning PHONE_USB_DEBUG_ON "$(L "USB debugging is on" "USB-felsökning är på")" \
      "$(L "USB debugging is on. On GrapheneOS it matters more than on other phones: it lets a computer that the phone has accepted read and control it over the cable, and it weakens what GrapheneOS does to protect the phone when it is locked." "USB-felsökning är på. På GrapheneOS spelar det större roll än på andra telefoner: det låter en dator som telefonen har godkänt läsa av och styra den via kabeln, och det försvagar skyddet GrapheneOS ger när telefonen är låst.")" \
      "$(L "Turn it off when you are done: Settings > System > Developer options > USB debugging." "Stäng av den när du är klar: Inställningar > System > Utvecklaralternativ > USB-felsökning.")" "" 6
  else
    add Info PHONE_USB_DEBUG_ON "$(L "USB debugging is on" "USB-felsökning är på")" "$(L "USB debugging is on (it had to be, for this check)." "USB-felsökning är på (det måste den vara för den här kontrollen).")" \
      "$(L "Turn it off when you are done: Settings > System > Developer options > USB debugging." "Stäng av den när du är klar: Inställningar > System > Utvecklaralternativ > USB-felsökning.")" "" 3
  fi
  return 0
}

# ---------------------------------------------------------------- iPhone
ios_model_name() {
  case "$1" in
    iPhone10,1|iPhone10,4) echo "iPhone 8";; iPhone10,2|iPhone10,5) echo "iPhone 8 Plus";; iPhone10,3|iPhone10,6) echo "iPhone X";;
    iPhone11,2) echo "iPhone XS";; iPhone11,4|iPhone11,6) echo "iPhone XS Max";; iPhone11,8) echo "iPhone XR";;
    iPhone12,1) echo "iPhone 11";; iPhone12,3) echo "iPhone 11 Pro";; iPhone12,5) echo "iPhone 11 Pro Max";; iPhone12,8) echo "iPhone SE (2nd generation)";;
    iPhone13,1) echo "iPhone 12 mini";; iPhone13,2) echo "iPhone 12";; iPhone13,3) echo "iPhone 12 Pro";; iPhone13,4) echo "iPhone 12 Pro Max";;
    iPhone14,2) echo "iPhone 13 Pro";; iPhone14,3) echo "iPhone 13 Pro Max";; iPhone14,4) echo "iPhone 13 mini";; iPhone14,5) echo "iPhone 13";;
    iPhone14,6) echo "iPhone SE (3rd generation)";; iPhone14,7) echo "iPhone 14";; iPhone14,8) echo "iPhone 14 Plus";;
    iPhone15,2) echo "iPhone 14 Pro";; iPhone15,3) echo "iPhone 14 Pro Max";; iPhone15,4) echo "iPhone 15";; iPhone15,5) echo "iPhone 15 Plus";;
    iPhone16,1) echo "iPhone 15 Pro";; iPhone16,2) echo "iPhone 15 Pro Max";;
    iPhone17,1) echo "iPhone 16 Pro";; iPhone17,2) echo "iPhone 16 Pro Max";; iPhone17,3) echo "iPhone 16";; iPhone17,4) echo "iPhone 16 Plus";; iPhone17,5) echo "iPhone 16e";;
    iPhone18,1) echo "iPhone 17 Pro";; iPhone18,2) echo "iPhone 17 Pro Max";; iPhone18,3) echo "iPhone 17";; iPhone18,4) echo "iPhone Air";;
    *) echo "$1";;
  esac
}
# plist_int KEY: the first <integer> after <key>KEY</key> in a plist on stdin, whatever the line breaks look like
plist_int() {
  awk -v want="$1" '{
    s = $0
    while (match(s, /<(key|integer)>[^<]*<\/(key|integer)>/)) {
      t = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
      if (t ~ /^<key>/) { k = t; sub(/^<key>/, "", k); sub(/<\/key>$/, "", k) }
      else { v = t; sub(/^<integer>/, "", v); sub(/<\/integer>$/, "", v); if (k == want) { print v; exit } k = "" }
    }
  }'
}
check_ios() {
  PLATFORM=ios
  local val pt pv bv name major
  val=$(ios idevicepair -u "$UDID" validate)
  case "$val" in
    *SUCCESS*) ;;
    *) MODEL_RAW=""
       add Warning PHONE_NOT_PAIRED "$(L "The iPhone does not trust this computer" "iPhonen litar inte på den här datorn")" \
         "$(L "The iPhone is connected, but it has not been paired with this computer, so nothing can be read from it." "iPhonen är ansluten men har inte parats ihop med den här datorn, så inget går att läsa av.")" \
         "$(L "1) Unlock the iPhone. 2) Tap Trust (Lita på) when it asks \"Trust this computer?\" and type the code of the iPhone. 3) Run the check again. Pairing saves a trust record on the iPhone and on this computer; it can be removed again on the iPhone under Settings > General > Transfer or Reset iPhone > Reset > Reset Location & Privacy." \
"1) Lås upp iPhonen. 2) Tryck Lita på (Trust) när den frågar \"Lita på den här datorn?\" och skriv iPhonens kod. 3) Kör kontrollen igen. Ihopparningen sparar ett förtroendebevis på iPhonen och på den här datorn; det kan tas bort igen på iPhonen under Inställningar > Allmänt > Överför eller nollställ iPhone > Nollställ > Nollställ plats och integritet.")" "" 8
       fact platform ios
       return 0;;
  esac
  pt=$(ios ideviceinfo -u "$UDID" -k ProductType | head -1); pv=$(ios ideviceinfo -u "$UDID" -k ProductVersion | head -1); bv=$(ios ideviceinfo -u "$UDID" -k BuildVersion | head -1)
  case "$pt" in [A-Za-z]*[0-9],[0-9]*) case "$pt" in *[!A-Za-z0-9,]*) pt="";; esac;; *) pt="";; esac
  case "$pv" in [0-9]*) case "$pv" in *[!0-9.]*) pv="";; esac;; *) pv="";; esac
  case "$bv" in *[!A-Za-z0-9]*) bv="";; esac
  if [ -z "$pt" ] && [ -z "$pv" ]; then
    add Info PHONE_OS_INFO "$(L "Phone and software" "Telefon och programvara")" "$(L "The iPhone is paired but did not answer, so nothing could be read from it." "iPhonen är ihopparad men svarade inte, så inget gick att läsa av.")" \
      "$(L "Unlock the iPhone, keep the screen on and run the check again." "Lås upp iPhonen, låt skärmen vara på och kör kontrollen igen.")" "" 10
    fact platform ios
    return 0
  fi
  MODEL_RAW="$pt"; name=$(ios_model_name "$pt")
  fact platform ios; fact model "$name"; fact product_type "$pt"; fact ios_version "$pv"; [ -n "$bv" ] && fact ios_build "$bv"
  add Info PHONE_OS_INFO "$(L "Phone and software" "Telefon och programvara")" "$(L "$name, iOS $pv${bv:+, build $bv}." "$name, iOS $pv${bv:+, bygge $bv}.")" "" "" 10

  major=${pv%%.*}
  if digits "$major"; then
    local tdd tbd
    tdd=$(ymd_days "$TODAY"); tbd=$(ymd_days "$IOS_TABLE_DATE")
    if [ -n "$tdd" ] && [ $((tdd - tbd)) -gt 400 ]; then
      nc "$(L "iOS version" "iOS-version")" other "$(L "This copy of D.U.B.A.R. is more than a year old, so its list of the newest iOS version cannot be trusted. Get a new copy." "Den här kopian av D.U.B.A.R. är mer än ett år gammal, så dess lista över senaste iOS-version går inte att lita på. Hämta en ny kopia.")"
    elif [ "$major" -lt $((IOS_CURRENT_MAJOR - 1)) ]; then
      add Warning PHONE_IOS_OLD "$(L "iOS is old" "iOS är gammalt")" "$(L "The iPhone runs iOS $pv. The newest is iOS $IOS_CURRENT_MAJOR. Older versions no longer get security updates." "iPhonen kör iOS $pv. Senaste är iOS $IOS_CURRENT_MAJOR. Äldre versioner får inte längre säkerhetsuppdateringar.")" \
        "$(L "Open Settings > General > Software Update and install what is offered. If nothing is offered, this iPhone model is too old for newer iOS: ask IT about a new phone." "Öppna Inställningar > Allmänt > Programuppdatering och installera det som erbjuds. Erbjuds inget är den här iPhone-modellen för gammal för nyare iOS: fråga IT om en ny telefon.")" "ios_major=$major newest=$IOS_CURRENT_MAJOR" 7
    else
      add OK PHONE_IOS_OLD "$(L "iOS is up to date enough" "iOS är tillräckligt aktuellt")" "$(L "The iPhone runs iOS $pv (newest: iOS $IOS_CURRENT_MAJOR)." "iPhonen kör iOS $pv (senaste: iOS $IOS_CURRENT_MAJOR).")" "" "ios_major=$major newest=$IOS_CURRENT_MAJOR" 7
    fi
  fi

  # Battery
  local reg design cap cyc pct
  reg=$(ios idevicediagnostics -u "$UDID" ioregentry AppleSmartBattery)
  design=$(printf '%s\n' "$reg" | plist_int DesignCapacity)
  cap=$(printf '%s\n' "$reg" | plist_int NominalChargeCapacity); digits "$cap" || cap=$(printf '%s\n' "$reg" | plist_int AppleRawMaxCapacity)
  cyc=$(printf '%s\n' "$reg" | plist_int CycleCount)
  digits "$cyc" && fact battery_cycles "$cyc"
  if digits "$design" && digits "$cap" && [ "$design" -gt 0 ]; then
    pct=$((cap * 100 / design)); fact battery_capacity_percent "$pct"
    if [ "$pct" -lt 80 ]; then
      add Warning PHONE_BATTERY_HEALTH "$(L "The battery has lost much of its capacity" "Batteriet har tappat mycket av sin kapacitet")" \
        "$(L "The battery holds $pct % of what it did when new${cyc:+, after $cyc charge cycles}." "Batteriet orkar $pct % av vad det gjorde som nytt${cyc:+, efter $cyc laddcykler}.")" \
        "$(L "Below 80 % is normal wear but short-lived in daily use. Apple or an authorised shop can replace the battery: ask IT." "Under 80 % är normalt slitage men håller kort i vardagen. Apple eller en auktoriserad verkstad kan byta batteriet: fråga IT.")" "capacity=$cap design=$design" 6
    else
      add OK PHONE_BATTERY_HEALTH "$(L "The battery is healthy" "Batteriet är friskt")" "$(L "The battery holds $pct % of what it did when new${cyc:+, after $cyc charge cycles}." "Batteriet orkar $pct % av vad det gjorde som nytt${cyc:+, efter $cyc laddcykler}.")" "" "capacity=$cap design=$design" 6
    fi
  else
    nc "$(L "Battery health" "Batterihälsa")" other "$(L "The iPhone did not give the battery capacity." "iPhonen gav inte batteriets kapacitet.")"
  fi

  # Storage
  local du ta tc p10
  du=$(ios ideviceinfo -u "$UDID" -q com.apple.disk_usage)
  ta=$(printf '%s\n' "$du" | awk -F': *' '$1 == "TotalDataAvailable" { print $2; exit }')
  tc=$(printf '%s\n' "$du" | awk -F': *' '$1 == "TotalDataCapacity" { print $2; exit }')
  if digits "$ta" && digits "$tc" && [ "$tc" -gt 0 ]; then
    p10=$((ta * 1000 / tc)); fact storage_free_percent "$(tenths "$p10")"
    if [ "$p10" -lt 50 ]; then
      add Error PHONE_STORAGE_LOW "$(L "The iPhone is almost full" "iPhonen är nästan full")" "$(L "Only $(tenths "$p10") % of the storage is free. A full iPhone becomes slow and can fail to update or take photos." "Bara $(tenths "$p10") % av lagringen är ledig. En full iPhone blir seg och kan misslyckas med uppdateringar och foton.")" \
        "$(L "Open Settings > General > iPhone Storage and free space: delete what you do not need and move photos to iCloud or a computer. Aim for at least 10 % free." "Öppna Inställningar > Allmänt > iPhone-lagring och frigör utrymme: radera det du inte behöver och flytta foton till iCloud eller en dator. Sikta på minst 10 % ledigt.")" "free_permille=$p10" 8
    elif [ "$p10" -lt 100 ]; then
      add Warning PHONE_STORAGE_LOW "$(L "The iPhone is running low on space" "iPhonen börjar bli full")" "$(L "$(tenths "$p10") % of the storage is free." "$(tenths "$p10") % av lagringen är ledig.")" \
        "$(L "Open Settings > General > iPhone Storage and free some space. Aim for at least 10 % free." "Öppna Inställningar > Allmänt > iPhone-lagring och frigör utrymme. Sikta på minst 10 % ledigt.")" "free_permille=$p10" 7
    else
      add OK PHONE_STORAGE_LOW "$(L "There is enough free storage" "Det finns gott om ledigt utrymme")" "$(L "$(tenths "$p10") % of the storage is free." "$(tenths "$p10") % av lagringen är ledig.")" "" "free_permille=$p10" 7
    fi
  else
    nc "$(L "Storage" "Lagring")" other "$(L "The iPhone did not tell how full it is." "iPhonen berättade inte hur full den är.")"
  fi
  return 0
}

# ---------------------------------------------------------------- find the phone
A_LIST=""; I_LIST=""; N_AUTH=0; N_OFFLINE=0; N_PHONES=0
A_MISSING=0; I_MISSING=0
if [ -n "$ADB" ]; then
  DEVS=$(adb_list | awk '$1 !~ /^\*/ && $1 != "List" && NF >= 2 { print $1 "\t" $2 }')
  while IFS="$(printf '\t')" read -r s st; do
    [ -n "$s" ] || continue
    case "$st" in
      device) A_LIST="$A_LIST$s"$'\n';;
      unauthorized) N_AUTH=$((N_AUTH + 1));;
      *) N_OFFLINE=$((N_OFFLINE + 1));;
    esac
  done <<EOF
$DEVS
EOF
else A_MISSING=1; fi
if have idevice_id; then
  I_LIST=$(ios idevice_id -l | awk '$1 ~ /^[0-9A-Za-z-]+$/ && length($1) >= 8 { print $1 }')
else I_MISSING=1; fi
n_a=$(printf '%s' "$A_LIST" | grep -c .); n_i=$(printf '%s' "$I_LIST" | grep -c .)
N_PHONES=$((n_a + n_i))
EXIT_NONE=0
if [ "$n_a" -gt 0 ]; then
  SERIAL=$(printf '%s\n' "$A_LIST" | sed -n 1p)
  if [ "$(adb_state)" = device ]; then check_android || EXIT_NONE=1
  else none_result "A phone is connected but it is not ready (state: not 'device'). Unlock it and answer the USB debugging question on its screen." "En telefon är ansluten men inte redo. Lås upp den och svara på frågan om USB-felsökning på dess skärm."; EXIT_NONE=1; fi
elif [ "$n_i" -gt 0 ]; then
  UDID=$(printf '%s\n' "$I_LIST" | sed -n 1p)
  check_ios
else
  EXIT_NONE=1
  if [ $A_MISSING = 1 ] && [ $I_MISSING = 1 ]; then
    none_result "Neither adb (Android) nor the iPhone tools (idevice_id) were found on this computer, so no phone can be looked for. Android: install adb (Google's platform-tools, or the package adb). iPhone: install libimobiledevice (idevice_id, ideviceinfo, idevicepair, idevicediagnostics)." \
                "Varken adb (Android) eller iPhone-verktygen (idevice_id) hittades på den här datorn, så ingen telefon kan eftersökas. Android: installera adb (Googles platform-tools, eller paketet adb). iPhone: installera libimobiledevice (idevice_id, ideviceinfo, idevicepair, idevicediagnostics)."
  elif [ "$N_AUTH" -gt 0 ]; then
    none_result "A phone is connected but it has not accepted this computer: look at the phone screen and tap Allow on the USB debugging question (tick \"Always allow from this computer\" if you want)." \
                "En telefon är ansluten men har inte godkänt den här datorn: titta på telefonens skärm och tryck Tillåt på frågan om USB-felsökning (kryssa i \"Tillåt alltid från den här datorn\" om du vill)."
  elif [ "$N_OFFLINE" -gt 0 ]; then
    none_result "A phone is connected but it is not ready (offline). Unplug the cable, unlock the phone and plug it in again." \
                "En telefon är ansluten men inte redo (offline). Dra ur kabeln, lås upp telefonen och koppla in den igen."
  else
    none_result "No Android phone or iPhone was found on the USB cable. Check the cable (some only charge), the port, and the steps below." \
                "Ingen Android-telefon eller iPhone hittades på USB-kabeln. Kontrollera kabeln (en del laddar bara), porten och stegen nedan."
  fi
  [ $A_MISSING = 1 ] && nc "Android" missing_command "$(L "adb was not found, so Android phones cannot be checked (install adb, or use --adb PATH)." "adb hittades inte, så Android-telefoner går inte att kolla (installera adb, eller använd --adb SÖKVÄG).")"
  [ $I_MISSING = 1 ] && nc "iPhone" missing_command "$(L "The iPhone tools (libimobiledevice) were not found, so iPhones cannot be checked." "iPhone-verktygen (libimobiledevice) hittades inte, så iPhones går inte att kolla.")"
fi
if [ "$N_PHONES" -gt 1 ]; then
  add Info PHONE_MORE_DEVICES "$(L "More than one phone is connected" "Fler telefoner anslutna")" \
    "$(L "$N_PHONES phones are connected. Only the first was checked." "$N_PHONES telefoner är anslutna. Bara den första kollades.")" \
    "$(L "Unplug the others and run the check again to check another phone." "Dra ur de andra och kör kontrollen igen för att kolla en annan telefon.")" "" 2
fi

# ---------------------------------------------------------------- name of the report
if [ -n "$MODEL_RAW" ]; then COMPUTER="phone-$(printf '%s' "$MODEL_RAW" | LC_ALL=C tr -c 'A-Za-z0-9._,-' '_')"
elif [ "$PLATFORM" = ios ]; then COMPUTER="phone-iPhone"
elif [ "$PLATFORM" = android ]; then COMPUTER="phone-Android"
else COMPUTER="phone-unknown"; fi
if [ $ANON = 1 ] && [ -n "${SERIAL}${UDID}" ]; then COMPUTER="phone-$(anon_code "${SERIAL}${UDID}")"
elif [ $ANON = 1 ]; then COMPUTER="phone-unknown"; fi

# ---------------------------------------------------------------- where the report goes
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
if [ -n "$OUT_DIR" ]; then BASE="$OUT_DIR"; else BASE="$ROOT/reports"; fi
WRITE_OK=1
if [ -L "$BASE" ]; then WRITE_OK=0
else { mkdir -p "$BASE" 2>/dev/null && touch "$BASE/.writetest" 2>/dev/null && rm -f "$BASE/.writetest"; } || WRITE_OK=0; fi
if [ $WRITE_OK = 0 ]; then
  BASE="$(L "$HOME/Desktop/Dubar-reports" "$HOME/Desktop/Dubar-rapporter")"; [ -d "$HOME/Desktop" ] || BASE="$(L "$HOME/Dubar-reports" "$HOME/Dubar-rapporter")"
  mkdir -p "$BASE" || { echo "  Could not create a folder for the report." >&2; exit 3; }
fi
S0=$STAMP; n=2
while [ -e "$BASE/${COMPUTER}_$STAMP" ]; do STAMP="$S0-$n"; n=$((n + 1)); done
DIR="$BASE/${COMPUTER}_$STAMP"
mkdir -p "$DIR" || { echo "  Could not create $DIR" >&2; exit 3; }

# ---------------------------------------------------------------- totals and order
rank() { case "$1" in Error) echo 4;; Warning) echo 3;; Info) echo 2;; *) echo 1;; esac; }
NERR=0; NWARN=0; NOK=0; i=0
ORDER_IN=""
while [ $i -lt ${#F_ST[@]} ]; do
  case "${F_ST[$i]}" in Error) NERR=$((NERR + 1));; Warning) NWARN=$((NWARN + 1));; OK) NOK=$((NOK + 1));; esac
  ORDER_IN="$ORDER_IN$(rank "${F_ST[$i]}") ${F_W[$i]} $i"$'\n'
  i=$((i + 1))
done
ORDER=$(printf '%s' "$ORDER_IN" | sort -k1,1nr -k2,2nr -k3,3n | awk '{ print $3 }')
if [ $EXIT_NONE = 1 ]; then OVERALL=OK; OTEXT="$(L "No phone found" "Ingen telefon hittades")"
elif [ $NERR -gt 0 ]; then OVERALL=Error; OTEXT="$(L "Problems found" "Problem hittades")"
elif [ $NWARN -gt 0 ]; then OVERALL=Warning; OTEXT="$(L "A few things to look at" "Några saker att titta på")"
else OVERALL=OK; OTEXT="$(L "No problems found" "Inga problem hittades")"; fi
label() { case "$1" in Error) L Error Fel;; Warning) L Warning Varning;; *) printf '%s' "$1";; esac; }
pl() { if [ "$1" = 1 ]; then echo "$1 $2"; else echo "$1 ${3:-${2}s}"; fi; }
RUN_SEC=$(( $(date +%s) - NOW_EPOCH ))
AREA="$(L Phone Telefon)"

# ---------------------------------------------------------------- results.json
jstr() { # jstr TEXT: TEXT as a JSON string
  local s="$1" BS=$'\\'   # the backslash is in a variable and the replacements are quoted: same result in bash 3.2 and 5
  s=${s//"$BS"/"$BS$BS"}; s=${s//\"/"$BS\""}; s=${s//$'\t'/"${BS}t"}
  s=$(printf '%s' "$s" | LC_ALL=C tr -d '\000-\010\013-\037')
  s=${s//$'\n'/"${BS}n"}
  printf '"%s"' "$s"
}
jnull() { if [ -n "$1" ]; then jstr "$1"; else printf 'null'; fi; }
{
  printf '{\n  "tool": "DUBAR",\n  "version": %s,\n  "language": %s,\n  "computer": %s,\n' "$(jstr "$TOOL_VERSION")" "$(jstr "$JLANG")" "$(jstr "$COMPUTER")"
  [ -n "$PLATFORM" ] && printf '  "platform": %s,\n' "$(jstr "$PLATFORM")"
  printf '  "anonymized": %s,\n  "run_seconds": %d,\n  "symptoms": ["phone"],\n  "overall": %s,\n  "facts": {' "$([ $ANON = 1 ] && echo true || echo false)" "$RUN_SEC" "$(jstr "$OVERALL")"
  i=0; while [ $i -lt ${#K_K[@]} ]; do printf '%s\n    %s: %s' "$([ $i -gt 0 ] && echo ,)" "$(jstr "${K_K[$i]}")" "$(jstr "${K_V[$i]}")"; i=$((i + 1)); done
  printf '\n  },\n  "most_likely_cause": ['
  c=0
  for i in $ORDER; do
    case "${F_ST[$i]}" in Error|Warning) [ $c -lt 3 ] && { printf '%s%s' "$([ $c -gt 0 ] && echo ', ')" "$(jstr "${F_TI[$i]}")"; c=$((c + 1)); };; esac
  done
  printf '],\n  "findings": ['
  c=0
  for i in $ORDER; do
    printf '%s\n    {"status": %s, "area": %s, "title": %s, "id": %s, "text": %s, "fix": %s, "details": %s, "tags": ["phone"], "weight": %d, "needs_admin": false}' \
      "$([ $c -gt 0 ] && echo ,)" "$(jstr "${F_ST[$i]}")" "$(jstr "$AREA")" "$(jstr "${F_TI[$i]}")" "$(jstr "${F_ID[$i]}")" "$(jstr "${F_TX[$i]}")" "$(jnull "${F_FX[$i]}")" "$(jnull "${F_DE[$i]}")" "${F_W[$i]}"
    c=$((c + 1))
  done
  printf '\n  ],\n  "detected": {\n    "identity": "unknown",\n    "management": "none",\n    "management_server": "",\n    "device": "phone",\n    "cloud": []\n  },\n  "ladders": [],\n  "not_checked": ['
  i=0; while [ $i -lt ${#N_W[@]} ]; do printf '%s\n    {"what": %s, "reason": %s, "text": %s}' "$([ $i -gt 0 ] && echo ,)" "$(jstr "${N_W[$i]}")" "$(jstr "${N_R[$i]}")" "$(jstr "${N_T[$i]}")"; i=$((i + 1)); done
  printf '\n  ]\n}\n'
} > "$DIR/results.json"

# ---------------------------------------------------------------- report page and summary
hesc() { local _h="$2"; _h=${_h//&/&amp;}; _h=${_h//</&lt;}; _h=${_h//>/&gt;}; _h=${_h//\"/&quot;}; printf -v "$1" '%s' "$_h"; }
e() { local o; hesc o "$1"; printf '%s' "$o"; }
fact_label() {
  case "$1" in
    platform) L Platform Plattform;; model) L Model Modell;; maker) L Maker Tillverkare;;
    android_version) L "Android version" "Androidversion";; build) L Build Bygge;; os_flavor) L "Software" "Programvara";;
    security_patch) L "Security patch" "Säkerhetsuppdatering";; patch_age_days) L "Patch age (days)" "Uppdateringens ålder (dagar)";;
    battery_level) L "Battery level (%)" "Batterinivå (%)";; battery_health) L "Battery health" "Batterihälsa";; battery_health_percent) L "Battery health (%)" "Batterihälsa (%)";;
    battery_temp_c) L "Battery temperature (°C)" "Batteritemperatur (°C)";; battery_capacity_percent) L "Battery capacity (% of new)" "Batterikapacitet (% av nytt)";;
    battery_cycles) L "Charge cycles" "Laddcykler";; storage_free_percent) L "Free storage (%)" "Ledigt utrymme (%)";; uptime_days) L "On for (days)" "Igång i (dagar)";;
    product_type) L "Product type" "Produkttyp";; ios_version) L "iOS version" "iOS-version";; ios_build) L "iOS build" "iOS-bygge";;
    *) printf '%s' "$1";;
  esac
}
H="$(L "$DIR/report.html" "$DIR/rapport.html")"
SUMF="$(L "$DIR/summary.txt" "$DIR/sammanfattning.txt")"
if [ $JSON_ONLY = 0 ]; then
{
cat <<EOF
<!doctype html><html lang="$JLANG"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>D.U.B.A.R. $(L Phone Telefon) $(e "$COMPUTER") $STAMP</title><style>
:root{--bg:#f6f7f9;--card:#fff;--fg:#1d2330;--mut:#5d6675;--line:#e3e6eb;--ok:#1f8a4c;--okbg:#e6f4ec;--warn:#a86200;--warnbg:#fff3df;--err:#c62828;--errbg:#fdeaea;--info:#2d5fa8;--infobg:#e8effa}
@media (prefers-color-scheme:dark){:root{--bg:#14171c;--card:#1d2128;--fg:#e8eaee;--mut:#9aa3b2;--line:#2c323b;--ok:#5fd08f;--okbg:#17321f;--warn:#f0b35a;--warnbg:#3a2a10;--err:#ff7b7b;--errbg:#3b1717;--info:#8fb6ff;--infobg:#182640}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,system-ui,Segoe UI,sans-serif}
.wrap{max-width:980px;margin:0 auto;padding:24px 16px 60px}h1{font-size:24px;margin:0 0 4px}h2{font-size:18px;margin:28px 0 10px}
.mut{color:var(--mut)}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:16px;margin:10px 0}
.pill{display:inline-block;padding:2px 10px;border-radius:99px;font-size:12px;font-weight:600;white-space:nowrap}
.OK{background:var(--okbg);color:var(--ok)}.Warning{background:var(--warnbg);color:var(--warn)}.Error{background:var(--errbg);color:var(--err)}.Info,.Skipped{background:var(--infobg);color:var(--info)}
.card.cause{background:var(--card);color:var(--fg);border-left:4px solid var(--err)}.cause.Warning{border-left-color:var(--warn)}.cause h3{margin:0 0 6px;font-size:16px}
.do{margin-top:8px;padding:8px 10px;background:var(--bg);border-radius:6px;white-space:pre-line}.do b{display:block;font-size:12px;text-transform:uppercase;color:var(--mut)}
details{border-top:1px solid var(--line);padding:8px 0}summary{cursor:pointer;display:flex;gap:10px;align-items:center;list-style:none}summary::-webkit-details-marker{display:none}summary .t{flex:1}
pre{white-space:pre-wrap;word-break:break-word;background:var(--bg);padding:8px;border-radius:6px;font-size:12px;margin:8px 0 0}
table{width:100%;border-collapse:collapse;font-size:13px}td,th{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top}.facts td:first-child{color:var(--mut);width:220px}
</style></head><body><div class="wrap">
<h1>D.U.B.A.R. $(L Phone Telefon): $(e "$COMPUTER")</h1>
<div class="mut">$(date "+%Y-%m-%d %H:%M") &middot; $(L "Read-only check: nothing was changed on the phone" "Bara läsning: inget ändrades på telefonen")</div>
<div class="card"><span class="pill $(if [ $EXIT_NONE = 1 ]; then echo Info; else echo "$OVERALL"; fi)" style="font-size:14px;padding:6px 14px">$(e "$OTEXT")</span> <span class="mut">&nbsp; $(pl "$NERR" "$(L error fel)" "$(L errors fel)") &middot; $(pl "$NWARN" "$(L warning varning)" "$(L warnings varningar)") &middot; $NOK OK</span></div>
<h2>$(L "What to do" "Att göra")</h2>
EOF
c=0
for i in $ORDER; do
  case "${F_ST[$i]}" in Error|Warning) ;; *) [ "${F_ID[$i]}" = PHONE_NONE ] || continue;; esac
  c=$((c + 1)); st="${F_ST[$i]}"
  echo "<div class=\"card cause $st\"><h3>$(e "${F_TI[$i]}") <span class=\"pill $st\">$(e "$(label "$st")")</span></h3><div>$(e "${F_TX[$i]}")</div>"
  [ -n "${F_FX[$i]}" ] && echo "<div class=\"do\"><b>$(L "What to do" "Gör så här")</b>$(e "${F_FX[$i]}")</div>"
  echo "</div>"
done
[ $c = 0 ] && echo "<div class=\"card\">$(L "Nothing to do: the phone looks fine." "Inget att göra: telefonen ser bra ut.")</div>"
echo "<h2>$(L "All checks" "Alla kontroller")</h2><div class=\"card\"><div class=\"mut\" style=\"font-weight:600\">$(e "$AREA")</div>"
for i in $ORDER; do
  st="${F_ST[$i]}"
  echo "<details$([ "$st" = Error ] && echo ' open')><summary><span class=\"pill $st\">$(e "$(label "$st")")</span><span class=\"t\">$(e "${F_TI[$i]}")</span></summary><div style=\"margin-top:6px\">$(e "${F_TX[$i]}")</div>"
  [ -n "${F_FX[$i]}" ] && echo "<div class=\"do\"><b>$(L "What to do" "Gör så här")</b>$(e "${F_FX[$i]}")</div>"
  [ -n "${F_DE[$i]}" ] && echo "<pre>$(e "${F_DE[$i]}")</pre>"
  echo "</details>"
done
echo "</div>"
echo "<h2>$(L "About the phone" "Om telefonen")</h2><div class=\"card\"><table class=\"facts\">"
i=0; while [ $i -lt ${#K_K[@]} ]; do echo "<tr><td>$(e "$(fact_label "${K_K[$i]}")")</td><td>$(e "${K_V[$i]}")</td></tr>"; i=$((i + 1)); done
echo "</table></div><h2>$(L "Not checked" "Inte kontrollerat")</h2>"
if [ ${#N_W[@]} -gt 0 ]; then
  echo "<div class=\"card\"><table>"
  i=0; while [ $i -lt ${#N_W[@]} ]; do echo "<tr><td>$(e "${N_W[$i]}")</td><td>$(e "${N_T[$i]}")</td></tr>"; i=$((i + 1)); done
  echo "</table></div>"
else echo "<div class=\"card\">$(L "Everything was checked." "Allt kontrollerades.")</div>"; fi
echo "<p class=\"mut\">$(L "The tool only read the phone and changed nothing. Serial number, IMEI, phone number, Wi-Fi name, accounts, the name of the phone and the list of apps are not read into this report." "Verktyget läste bara av telefonen och ändrade ingenting. Serienummer, IMEI, telefonnummer, Wi-Fi-namn, konton, telefonens namn och applistan finns inte med i den här rapporten.")</p>"
echo "<p class=\"mut\">$(L "Run time: $RUN_SEC s" "Körtid: $RUN_SEC s") (D.U.B.A.R. $TOOL_VERSION, $TOOL_DATE).</p>"
echo "</div></body></html>"
} > "$H"
{
  echo "$(L "D.U.B.A.R. Phone $COMPUTER $(date '+%Y-%m-%d %H:%M')" "D.U.B.A.R. Telefon $COMPUTER $(date '+%Y-%m-%d %H:%M')")"
  echo "$(L "Result: $OTEXT ($(pl "$NERR" error), $(pl "$NWARN" warning))" "Resultat: $OTEXT ($NERR fel, $(pl "$NWARN" varning varningar))")"; echo ""
  for i in $ORDER; do
    case "${F_ST[$i]}" in Error|Warning) ;; *) [ "${F_ID[$i]}" = PHONE_NONE ] || continue;; esac
    echo "* $(label "${F_ST[$i]}"): ${F_TI[$i]} - ${F_TX[$i]}"
    [ -n "${F_FX[$i]}" ] && echo "  $(L "What to do" "Gör så här"): ${F_FX[$i]}"
  done
  echo "$(L "Not checked: ${#N_W[@]}" "Inte kontrollerat: ${#N_W[@]}")"
} > "$SUMF"
fi

echo ""
if [ $EXIT_NONE = 1 ]; then echo "$(L "  D.U.B.A.R. Phone: no phone found." "  D.U.B.A.R. Telefon: ingen telefon hittades.")"
else echo "$(L "  Done: $OTEXT ($(pl "$NERR" error), $(pl "$NWARN" warning))" "  Klart: $OTEXT ($NERR fel, $(pl "$NWARN" varning varningar))")"; fi
if [ $JSON_ONLY = 1 ]; then echo "  results.json: $DIR/results.json"; else echo "$(L "  Report: $H" "  Rapport: $H")"; fi
[ $WRITE_OK = 0 ] && echo "$(L "  NOTE: The report folder could not be used (not writable, or a link), so the report was saved in $BASE." "  OBS: Rapportmappen gick inte att använda (skrivskyddad eller en länk), så rapporten sparades i $BASE.")"
if [ -z "$NO_OPEN" ] && [ $JSON_ONLY = 0 ]; then
  # Never start a browser as root: then the report is only shown as a path to open
  if [ "$(id -u)" = 0 ]; then echo "$(L "  Open the report in your browser (it is not opened automatically when run as root)." "  Öppna rapporten i webbläsaren (den öppnas inte automatiskt när verktyget körs som root).")"
  elif [ "$OS" = "Darwin" ]; then open "$H"; else xdg-open "$H" >/dev/null 2>&1 & fi
fi
[ $EXIT_NONE = 1 ] && exit 4
case "$OVERALL" in Error) exit 2;; Warning) exit 1;; *) exit 0;; esac
