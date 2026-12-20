#!/bin/zsh
# Captures one window of a running development build (make run).
# Usage: scripts/winshot.sh health out.png            (runs that debug command, which shows the window)
#        scripts/winshot.sh "" out.png "Skills"       (captures the window with this title)
set -e
debug="$HOME/Library/Application Support/Quickly/debug"
if [[ -n "$1" ]]; then
  notifyutil -p me.birchtree.Quickly.debug.$1
  sleep ${4:-1.5}
fi
if [[ -n "$3" ]]; then
  printf '%s' "$3" > "$debug/type.txt"
  notifyutil -p me.birchtree.Quickly.debug.windownamed
  sleep 0.4
fi
screencapture -x -o -l "$(cat "$debug/window.txt")" "$2"
sips -Z 1500 "$2" > /dev/null
