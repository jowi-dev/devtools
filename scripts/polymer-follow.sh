#!/usr/bin/env bash
# polymer-follow.sh — tmux client-session-changed hook for polymer
# (jowi-dev/polymer, a Wayland compositor). Tells polymer that a tmux client
# switched sessions, so its camera flies to that session's place. The
# `place follow` request is specified in jowi-dev/polymer#1.
#
# Usage:
#   polymer-follow.sh SESSION LAST DIR ROOT
#     Runs `polymer msg place follow SESSION --from LAST --dir DIR --root ROOT`.
#     LAST is empty on a client's first attach; ROOT is empty for sessions
#     without @root_session. Both are passed through as empty arguments.
#   polymer-follow.sh --which
#     Prints the polymer binary the hook would run, or nothing.
#
# Which polymer binary runs, first match wins:
#   1. $POLYMER_BIN, when it is executable.
#   2. The binary of the running polymer compositor, read from /proc/PID/exe.
#      polymer is usually a dev build that is not on the tmux server's PATH,
#      and its client must speak the same protocol as the running compositor.
#      When the binary was rebuilt while polymer runs, /proc shows
#      "PATH (deleted)"; the new build at PATH is used. $POLYMER_PROCESS
#      changes the process name to look for (tests use this).
#   3. `polymer` on PATH.
# Machines without polymer (macOS, or polymer stopped and not installed)
# match nothing, and the script does nothing.
#
# This must never fail, print, or block tmux: every path exits 0, and
# polymer's output is discarded. tmux runs it with `run-shell -b`.
set -uo pipefail

polymer_bin() {
  if [ -n "${POLYMER_BIN:-}" ] && [ -x "$POLYMER_BIN" ]; then
    echo "$POLYMER_BIN"
    return
  fi
  local pid exe
  for pid in $(pgrep -x "${POLYMER_PROCESS:-polymer}" 2>/dev/null); do
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || continue
    exe="${exe% (deleted)}"
    if [ -x "$exe" ]; then
      echo "$exe"
      return
    fi
  done
  command -v polymer 2>/dev/null || true
}

if [ "${1:-}" = "--which" ]; then
  polymer_bin
  exit 0
fi

bin="$(polymer_bin)"
[ -n "$bin" ] || exit 0
"$bin" msg place follow "${1:-}" --from "${2:-}" --dir "${3:-}" --root "${4:-}" >/dev/null 2>&1
exit 0
