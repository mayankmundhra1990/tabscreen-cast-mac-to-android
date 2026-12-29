#!/bin/zsh
# App CPU with a simulated tablet: truly still, then in motion. Usage: tests/compare.sh path/to/TabScreen.app
zmodload zsh/datetime; cd "${0:A:h}/.."; APP=${1:A}
for p in $(pgrep -f "/TabScreen.app/Contents/MacOS/TabScreen$"); do kill $p; done; sleep 1
open $APP; sleep 2; python3 tests/fake_tablet.py 27 >/dev/null 2>&1 & sleep 5
P=$(pgrep -f "/TabScreen.app/Contents/MacOS/TabScreen$"); V=$(pgrep -x VTEncoderXPCService | tail -1)
cpu() { ps -o time= -p $1 2>/dev/null | awk -F'[:.]' '{print ($1*60+$2)*100+$3}' }
m() { local a=$(cpu $P) v=$(cpu $V) t=$EPOCHREALTIME; sleep $2; local d=$((EPOCHREALTIME-t)); printf "%s: app %.1f%%, video service %.1f%%\n" $1 $((($(cpu $P)-a)/d)) $((($(cpu $V)-v)/d)) }
.build/motion 11 still & sleep 2; m still 8; wait %2 2>/dev/null; sleep 1
.build/motion 9 & sleep 1; m motion 7
footprint -p $P 2>/dev/null | grep -m1 -i "footprint:"
wait
