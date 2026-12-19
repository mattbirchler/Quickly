#!/bin/zsh
# Captures the launcher of a running development build (make run) over a
# piece of the wallpaper, with a query typed in.
# Usage: scripts/shot.sh "saf" docs/shots/apps.png
#        scripts/shot.sh "party" docs/shots/emoji.png emoji [tone]
set -e
debug="$HOME/Library/Application Support/Quickly/debug"
tmp=$(mktemp -t quickly-shot).png
notifyutil -p me.birchtree.Quickly.debug.stage
sleep 0.3
notifyutil -p me.birchtree.Quickly.debug.${3:-show}
sleep 0.4
printf '%s' "$1" > "$debug/type.txt"
notifyutil -p me.birchtree.Quickly.debug.type
sleep 0.5
if [[ -n "$4" ]]; then
  notifyutil -p me.birchtree.Quickly.debug.$4
  sleep 0.4
fi
screencapture -x "$tmp"
notifyutil -p me.birchtree.Quickly.debug.hide
notifyutil -p me.birchtree.Quickly.debug.stage
read x y w h < "$debug/stage.txt" || true
sips -c "$h" "$w" --cropOffset "$y" "$x" "$tmp" --out "$2" > /dev/null
sips -Z 1380 "$2" > /dev/null
rm -f "$tmp"
