#!/bin/bash
# Contract test: (1) both scripts contain exactly the step and pattern ids in tests/contract.txt,
# (2) neither script runs a command that changes the computer. Run: bash tests/contract-test.sh
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONTRACT="$ROOT/tests/contract.txt"
FAIL=0
ID_RE="['\"]((net|id)\\.[1-7]|(net|idm)-[a-z0-9-]+)['\"]"

# Source lines without comment-only lines
code() { grep -vE '^[[:space:]]*#' "$1"; }

# ids found in a script (quoted ids only), one per line, unique
found() { code "$1" | grep -oE "$ID_RE" | tr -d "'\"" | sort -u; }

# ids the contract wants for the given OS names (union), one per line
wanted() {
  local os
  for os in "$@"; do
    awk -v os="$os" 'NF>=3 { n=split($3, a, ","); for (i=1;i<=n;i++) if (a[i]==os) print $2 }' "$CONTRACT"
  done | sort -u
}

compare() { # file label os...
  local file="$1" label="$2"; shift 2
  local f w
  f=$(found "$ROOT/$file"); w=$(wanted "$@")
  comm -13 <(echo "$f") <(echo "$w") | while read -r id; do [ -n "$id" ] && echo "MISSING $id $label"; done
  comm -23 <(echo "$f") <(echo "$w") | while read -r id; do [ -n "$id" ] && echo "EXTRA $id $label"; done
}

OUT=$(compare windows/Dubar.ps1 windows/Dubar.ps1 windows; compare mac-linux/dubar.sh mac-linux/dubar.sh mac linux)
if [ -n "$OUT" ]; then echo "$OUT"; FAIL=1; fi

# Read-only scan. Report writing (New-Item, Set-Content, Out-File, mkdir, rm -f on report/log files) is allowed.
PS_RE='\b(Set-Net|New-Net|Remove-Net|Disable-|Enable-|Restart-|Stop-Service|Start-Service|Set-Service|Set-ItemProperty|New-ItemProperty|Remove-ItemProperty|Clear-DnsClientCache|Set-DnsClient|Update-MpSignature)|netsh[[:space:]]+[^[:space:]]+[[:space:]]+(set|add|delete|reset)|ipconfig[[:space:]]+/(release|renew|flushdns)'
SH_RE='networksetup[[:space:]]+-set|\bip[[:space:]]+(addr|link|route|neigh)[[:space:]]+(add|del|set|flush)|\bnmcli\b.*\b(up|down|modify|connect|delete)\b|(^[[:space:]]*|[;&|(][[:space:]]*|\b(then|do|else)[[:space:]]+)sudo[[:space:]]|ifconfig[[:space:]]+[^[:space:]]+[[:space:]]+(up|down)|\bsystemctl[[:space:]]+(start|stop|restart|enable|disable)'

# Reads a script on stdin and prints "<line number><TAB><code>" for every line that is not a whole-line comment, with
# string literals removed. Walks each line left to right with quote state so one string's apostrophe cannot pair with
# another's. Inside "..." the text of $( ... ) and `...` is kept, because it runs as code.
strip_literals() {
  awk '
    function clean(s,   i, n, c, d, st, out, depth, t) {
      n = length(s); st = 0; out = ""; i = 1
      while (i <= n) {
        c = substr(s, i, 1)
        if (st == 0) {
          if (c == "\\") { out = out c substr(s, i + 1, 1); i += 2; continue }
          if (c == "\047") { st = 1; i++; continue }
          if (c == "\"") { st = 2; i++; continue }
          out = out c; i++; continue
        }
        if (st == 1) { if (c == "\047") st = 0; i++; continue }
        # inside "..."
        if (c == "\\") { i += 2; continue }
        if (c == "`") {
          t = substr(s, i + 1, 1)
          if (t ~ /["$\047`nrt0abfv]/) { i += 2; continue }   # PowerShell escape, not a command substitution
          i++; out = out " "
          while (i <= n && substr(s, i, 1) != "`") { out = out substr(s, i, 1); i++ }
          i++; out = out " "; continue
        }
        if (c == "$" && substr(s, i + 1, 1) == "(") {
          depth = 1; i += 2; out = out " "
          while (i <= n && depth > 0) {
            d = substr(s, i, 1)
            if (d == "(") depth++
            else if (d == ")") { depth--; if (depth == 0) break }
            out = out d; i++
          }
          i++; out = out " "; continue
        }
        if (c == "\"") { st = 0; i++; continue }
        i++
      }
      return out
    }
    !/^[[:space:]]*#/ { print NR "\t" clean($0) }'
}

scan() { # file label regex ignorecase(0/1); prints WRITE <line> <label> for each match
  local file="$1" label="$2" re="$3" opt="-E"
  [ "$4" = 1 ] && opt="-Ei"
  strip_literals < "$file" | while IFS=$'\t' read -r n line; do
    if printf '%s\n' "$line" | grep -q $opt -e "$re"; then echo "WRITE $n $label"; fi
  done
  return 0
}

W=$(scan "$ROOT/windows/Dubar.ps1" windows/Dubar.ps1 "$PS_RE" 1; scan "$ROOT/mac-linux/dubar.sh" mac-linux/dubar.sh "$SH_RE" 0)
if [ -n "$W" ]; then echo "$W"; FAIL=1; fi

# Windows PowerShell 5.1 asks a security question for Invoke-WebRequest without -UseBasicParsing (KB5074596, December 2025) and the
# tool would hang waiting for an answer: every call must carry the switch, also when the default in the script is set
NB=$(grep -n -i 'Invoke-WebRequest' "$ROOT/windows/Dubar.ps1" | grep -v -i 'UseBasicParsing' | grep -v '^[0-9]*:[[:space:]]*#')
if [ -n "$NB" ]; then echo "Invoke-WebRequest without -UseBasicParsing:"; echo "$NB"; FAIL=1; fi

# bash 3.2 (the shell on every Mac) reads the ")" of a case pattern inside $( ... ) as the end of the command substitution, so
# "$(case $x in a) ...;; esac)" breaks only on a Mac (a finding got the status "echo Error;; ..." in 1.4). Use a variable instead.
B32=$(grep -nE '\$\([[:space:]]*case[[:space:]]' "$ROOT/mac-linux/dubar.sh" | grep -v '^[0-9]*:[[:space:]]*#')
if [ -n "$B32" ]; then echo "case inside \$( ) breaks on bash 3.2 (macOS):"; echo "$B32"; FAIL=1; fi

# Self-test of the scan: tests/contract-scan-cases.txt, one case per line: ps|sh, flag|ok, then the source line
CASES="$ROOT/tests/contract-scan-cases.txt"
TMPL=$(mktemp); trap 'rm -f "$TMPL"' EXIT
while IFS= read -r c; do
  case "$c" in ''|'#'*) continue;; esac
  kind=$(printf '%s' "$c" | cut -d'|' -f1); want=$(printf '%s' "$c" | cut -d'|' -f2); line=$(printf '%s' "$c" | cut -d'|' -f3-)
  printf '%s\n' "$line" > "$TMPL"
  if [ "$kind" = ps ]; then got=$(scan "$TMPL" case "$PS_RE" 1); else got=$(scan "$TMPL" case "$SH_RE" 0); fi
  if { [ "$want" = flag ] && [ -z "$got" ]; } || { [ "$want" = ok ] && [ -n "$got" ]; }; then echo "SCANCASE $want failed: $line"; FAIL=1; fi
done < "$CASES"

[ $FAIL = 0 ] && echo "Contract and read-only checks passed"
exit $FAIL
