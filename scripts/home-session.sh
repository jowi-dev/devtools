#!/usr/bin/env bash
# home-session.sh creates or attaches the "home" tmux session, the root
# session that shows the state of everything (jowi-dev/devtools#24).
# `j work home` runs it.
#
# Usage:
#   home-session.sh            Create the session if needed, then attach to it
#                              (or switch to it when already inside tmux).
#   home-session.sh --detach   Create the session if needed and return.
#
# The session starts in $HOME with two windows:
#   overview  runs `tm overview`, the tskmstr attention queue for all lanes.
#   chat      runs `thatch chat tail`, the cross-session agent chat log.
# Each command is typed into the window's shell, so quitting it, or a
# machine without tm or thatch, leaves a usable shell behind.
#
# When the session already exists, the script only attaches to it. It never
# sets @root_session, because this session is a root and not a worktree;
# pckr's prefix+g keeps its usual meaning inside it.
set -euo pipefail

SESSION=home

usage() {
  echo "usage: home-session.sh [--detach]"
}

detach=0
case "${1:-}" in
  "") ;;
  --detach) detach=1 ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

# A leading "=" makes tmux match the session name exactly, so a session
# named "homework" never counts as "home".
if ! tmux has-session -t "=$SESSION" 2>/dev/null; then
  tmux new-session -d -s "$SESSION" -n overview -c "$HOME"
  tmux send-keys -t "=$SESSION:overview" 'tm overview' Enter
  tmux new-window -d -t "=$SESSION:" -n chat -c "$HOME"
  tmux send-keys -t "=$SESSION:chat" 'thatch chat tail' Enter
  tmux select-window -t "=$SESSION:overview"
fi

[ "$detach" -eq 1 ] && exit 0

if [ -n "${TMUX:-}" ]; then
  exec tmux switch-client -t "=$SESSION"
fi
exec tmux attach-session -t "=$SESSION"
