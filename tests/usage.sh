#!/bin/zsh
# CPU as % of one core, with the screen still and in motion: the app, the USB helper and macOS's own helpers.
zmodload zsh/datetime; cd "${0:A:h}/.."
P=$(pgrep -f "^/Users.*TabScreen.app/Contents/MacOS"); H=$(pgrep -f "adb -L" | head -1)
cpu() { ps -o time= -p $1 2>/dev/null | awk -F'[:.]' '{print ($1*60+$2)*100+$3}' }
snap() { for p in $P $H $(pgrep -x WindowServer) $(pgrep -x replayd) $(pgrep -x VTEncoderXPCService); do echo "$p $(ps -o comm= -p $p | sed 's|.*/||') $(cpu $p)"; done }
measure() { local a=$(snap) t=$EPOCHREALTIME; sleep $2; local b=$(snap) d=$(( EPOCHREALTIME - t ))
  echo "$1:"; paste -d' ' <(echo $a) <(echo $b) | awk -v d=$d '{printf "   %-22s %.1f%%\n",$2,($6-$3)/d}' }
measure still 10
[[ $1 == still ]] || { .build/motion 11 & sleep 1; measure motion 8; wait }
top -l 2 -s 4 -pid $P -stats cpu,idlew,mem | tail -1 | awk '{print "app now: wakeups in 4s "$2", memory "$3}'
