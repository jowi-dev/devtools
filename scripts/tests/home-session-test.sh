#!/usr/bin/env bash
# Tests for home-session.sh, which creates or attaches the "home" tmux
# session behind `j work home` (jowi-dev/devtools#24).
#
# Contract under test:
#   home-session.sh --detach
#     -- creates the session "home" in $HOME if it does not exist, with a
#        window "overview" running `tm overview` and a window "chat"
#        running `thatch chat tail`, then returns without attaching.
#        Run again, it leaves the existing session alone.
#   The session never gets the @root_session option, because it is a root.
#
# Each run gets its own tmux server: TMUX_TMPDIR points at a temp dir, and
# HOME points at an empty dir so no tmux config loads. Fake tm and thatch
# binaries record that the shell in each window ran them.
#
# tmux takes its socket from $TMUX before it looks at TMUX_TMPDIR. To keep a
# run from inside tmux off the live server, the script unsets TMUX and passes
# -S with the temp socket on every direct tmux call. Without this, cleanup's
# kill-server kills the user's real tmux server.
set -euo pipefail
unset TMUX TMUX_PANE

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/home-session.sh"
TMP="$(mktemp -d)"

TMUX_BIN="$(command -v tmux)"
# The socket path tmux builds from TMUX_TMPDIR, which run() passes along.
SOCK="$TMP/sock/tmux-$(id -u)/default"
BASE_PATH="$(dirname "$TMUX_BIN"):$(dirname "$(command -v sh)"):$(dirname "$(command -v cat)")"

cleanup() {
  "$TMUX_BIN" -S "$SOCK" kill-server 2>/dev/null || true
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

mkdir -p "$TMP/home" "$TMP/sock" "$TMP/bin"
# Each fake appends its name and arguments to a log, so a test can see
# which commands the windows ran.
for name in tm thatch; do
  cat >"$TMP/bin/$name" <<EOF
#!/bin/sh
echo "$name \$*" >>"$TMP/ran"
EOF
  chmod +x "$TMP/bin/$name"
done

# tmux starts each pane's shell as a login shell. A login sh reads
# /etc/profile, which on NixOS replaces PATH and hides the fakes. This
# wrapper starts sh as a non-login shell, so PATH stays as run() sets it.
cat >"$TMP/bin/pane-shell" <<'EOF'
#!/bin/sh
exec sh
EOF
chmod +x "$TMP/bin/pane-shell"

run() {
  env -i HOME="$TMP/home" PATH="$TMP/bin:$BASE_PATH" SHELL="$TMP/bin/pane-shell" \
    TMUX_TMPDIR="$TMP/sock" bash "$SCRIPT" "$@"
}

t() {
  "$TMUX_BIN" -S "$SOCK" "$@"
}

# Waits up to two seconds for the fakes to log LINES lines.
wait_for_ran() {
  local want="$1" i
  for i in $(seq 1 20); do
    [ "$(wc -l <"$TMP/ran" 2>/dev/null || echo 0)" -ge "$want" ] && return
    sleep 0.1
  done
}

### first run creates the session ##############################################
run --detach
check "creates the home session" "home" "$(t list-sessions -F '#{session_name}')"
check "has overview and chat windows" "overview chat" \
  "$(t list-windows -t home -F '#{window_name}' | tr '\n' ' ' | sed 's/ $//')"
check "starts in \$HOME" "$TMP/home" \
  "$(t display-message -p -t home:overview '#{pane_current_path}')"
check "selects the overview window" "overview" \
  "$(t display-message -p -t home '#{window_name}')"
check "leaves @root_session unset" "" \
  "$(t show-options -qv -t home @root_session)"

wait_for_ran 2
check "runs tm overview and thatch chat tail" "thatch chat tail|tm overview" \
  "$(sort "$TMP/ran" | tr '\n' '|' | sed 's/|$//')"

### second run reuses the session ##############################################
t new-window -d -t home -n extra
run --detach
check "keeps the existing session" "overview chat extra" \
  "$(t list-windows -t home -F '#{window_name}' | tr '\n' ' ' | sed 's/ $//')"
check "does not rerun the commands" "2" "$(wc -l <"$TMP/ran" | tr -d ' ')"

### unknown arguments are rejected #############################################
set +e
run --bogus >/dev/null 2>&1
status=$?
set -e
check "exits 2 on an unknown argument" "2" "$status"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
