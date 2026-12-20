#!/usr/bin/env bash
# Tests for polymer-follow.sh — the tmux client-session-changed hook that
# tells polymer (jowi-dev/polymer) about a session switch.
#
# Contract under test:
#   polymer-follow.sh SESSION LAST DIR ROOT
#     -- runs `<polymer> msg place follow SESSION --from LAST --dir DIR
#        --root ROOT`, passing empty values through as empty arguments.
#   polymer-follow.sh --which
#     -- prints the polymer binary the hook would run, or nothing.
#
# Binary resolution, first match wins:
#   1. $POLYMER_BIN, when it is executable.
#   2. The executable of a running polymer process, read from
#      /proc/PID/exe. A binary rebuilt while polymer runs shows up as
#      "PATH (deleted)"; the script uses PATH, which is the new build.
#      POLYMER_PROCESS=<name> changes the process name it looks for.
#   3. `polymer` on PATH.
#
# The script must never fail, print, or block the caller: every path
# exits 0 with no output (except --which).
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/polymer-follow.sh"
TMP="$(mktemp -d)"
PROC="pft$$"
bg_pid=""

cleanup() {
  [ -n "$bg_pid" ] && kill "$bg_pid" 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT

pass=0
fail=0

check() {
  local desc="$1" expected="$2" actual="$3"
  if [ "$actual" = "$expected" ]; then
    pass=$((pass + 1))
    echo "ok   - $desc"
  else
    fail=$((fail + 1))
    echo "FAIL - $desc"
    echo "       expected: [$expected]"
    echo "       actual:   [$actual]"
  fi
}

# A fake polymer that writes each argument on its own line, with <> around
# it so empty arguments stay visible.
mkdir -p "$TMP/bin"
cat >"$TMP/bin/polymer" <<EOF
#!/bin/sh
for a in "\$@"; do printf '<%s>\n' "\$a"; done >"$TMP/argv"
EOF
chmod +x "$TMP/bin/polymer"

# A PATH with the basics but no polymer, and a process name nothing uses.
BASE_PATH="$(dirname "$(command -v sh)"):$(dirname "$(command -v pgrep)"):$(dirname "$(command -v readlink)")"
run() {
  env -i HOME="$HOME" PATH="${RUN_PATH:-$BASE_PATH}" POLYMER_PROCESS="${RUN_PROC:-nobody-$$}" \
    ${RUN_BIN:+POLYMER_BIN="$RUN_BIN"} bash "$SCRIPT" "$@"
}

### POLYMER_BIN gets the request, empty values intact ##########################
rm -f "$TMP/argv"
out="$(RUN_BIN="$TMP/bin/polymer" run gh-12 "" /w/gh-12 "")"
check "prints nothing" "" "$out"
check "passes every argument, empty ones too" \
  "<msg> <place> <follow> <gh-12> <--from> <> <--dir> </w/gh-12> <--root> <>" \
  "$(tr '\n' ' ' <"$TMP/argv" | sed 's/ $//')"

### falls back to polymer on PATH ##############################################
check "--which finds polymer on PATH" "$TMP/bin/polymer" \
  "$(RUN_PATH="$TMP/bin:$BASE_PATH" run --which)"

### finds the running polymer's binary #########################################
# A renamed copy of bash stands in for polymer; only its path is checked.
# It blocks reading a FIFO it holds open, so it stays alive without a child.
# (coreutils sleep is a multicall binary on Nix and refuses to run renamed.)
REAL_BASH="$(readlink -f "$(command -v bash)")"
mkfifo "$TMP/fifo"
cp "$REAL_BASH" "$TMP/$PROC"
"$TMP/$PROC" -c "read -t 30 _ <>'$TMP/fifo'" &
bg_pid=$!
sleep 0.2
check "--which prefers the running process over PATH" "$TMP/$PROC" \
  "$(RUN_PATH="$TMP/bin:$BASE_PATH" RUN_PROC="$PROC" run --which)"

### a binary rebuilt while polymer runs ########################################
rm "$TMP/$PROC"
cp "$REAL_BASH" "$TMP/$PROC"
check "--which uses the rebuilt binary at the same path" "$TMP/$PROC" \
  "$(RUN_PROC="$PROC" run --which)"
kill "$bg_pid" 2>/dev/null || true
bg_pid=""

### no polymer anywhere ########################################################
check "--which prints nothing without polymer" "" "$(run --which)"
set +e
out="$(run gh-12 "" /w/gh-12 "" 2>&1)"
code=$?
set -e
check "exits 0 without polymer" "0" "$code"
check "prints nothing without polymer" "" "$out"

### a failing polymer stays quiet ##############################################
printf '#!/bin/sh\necho boom >&2\nexit 3\n' >"$TMP/bin/polymer"
set +e
out="$(RUN_BIN="$TMP/bin/polymer" run gh-12 a /w ""  2>&1)"
code=$?
set -e
check "exits 0 when polymer fails" "0" "$code"
check "hides polymer's output" "" "$out"

echo
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
