#!/bin/bash
# Checks tests/check-reports.py itself: every file in tests/regressions/ is a report that repeats one known mistake
# (docs/known-bugs.md), named after its id (KB-07-....json), and must be caught with that id. ok-*.json must pass.
# Run: bash tests/regression-test.sh
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY=$(command -v python3 || command -v python)
FAIL=0
for f in "$ROOT"/tests/regressions/*.json; do
  name=$(basename "$f")
  out=$("$PY" "$ROOT/tests/check-reports.py" "$f"); rc=$?
  case "$name" in
    ok-*) if [ $rc = 0 ]; then echo "  ok   $name passes"; else echo "  FAIL $name should pass:"; echo "$out"; FAIL=1; fi;;
    KB-*) id=$(printf '%s' "$name" | cut -c1-5)
          if [ $rc = 1 ] && printf '%s\n' "$out" | grep -q "^ *$id "; then echo "  ok   $name is caught as $id"
          else echo "  FAIL $name is not caught as $id:"; echo "$out"; FAIL=1; fi;;
  esac
done
# every known bug has a fixture
while read -r id; do
  ls "$ROOT"/tests/regressions/"$id"-*.json >/dev/null 2>&1 || { echo "  FAIL $id in docs/known-bugs.md has no file in tests/regressions/"; FAIL=1; }
done < <(grep -oE '^## KB-[0-9]+' "$ROOT/docs/known-bugs.md" | cut -c4-)
[ $FAIL = 0 ] && echo "Regression checks passed"
exit $FAIL
