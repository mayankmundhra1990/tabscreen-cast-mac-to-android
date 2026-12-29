#!/bin/zsh
# Restarts the app several times and reports how long the tablet takes to reconnect over USB.
cd "${0:A:h}/.."
for i in {1..${1:-3}}; do
  kill $(pgrep -f "^/Users.*TabScreen.app/Contents/MacOS") 2>/dev/null; sleep 1
  open --env TABSCREEN_LOG=$PWD/.build/speed.log TabScreen.app; t=$SECONDS
  until lsof -nP -iTCP:8788 -sTCP:ESTABLISHED 2>/dev/null | grep -q TabScreen || (( SECONDS - t > 25 )); do sleep 0.5; done
  (( SECONDS - t > 25 )) && echo "restart $i: NOT connected after 25s" || echo "restart $i: connected in $((SECONDS - t))s"
done
