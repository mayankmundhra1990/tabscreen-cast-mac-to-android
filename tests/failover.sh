#!/bin/zsh
# Pretends to pull the cable, then to put it back, and times how long the picture takes to return.
cd "${0:A:h}/.."; P=$(pgrep -f "^/Users.*TabScreen.app/Contents/MacOS")
python3 tests/cdp.py "window.__l=[];clearInterval(window.__t);{let a='',g=performance.now(),f=0;const o=ctx.drawImage.bind(ctx);if(!window.__o){window.__o=o;ctx.drawImage=(...x)=>{const n=performance.now();if(n-window.__last>250)window.__l.push('gap '+(n-window.__last|0)+'ms');window.__last=n;window.__o(...x)}}window.__last=performance.now();window.__t=setInterval(()=>{if(link!==a){window.__l.push(link);a=link}},20)};'watching'"
.build/motion 22 & sleep 2; kill -USR1 $P; sleep 7
python3 tests/cdp.py "'after unplug: '+link+' full='+!!document.fullscreenElement+' '+JSON.stringify(window.__l)"
kill -USR1 $P; sleep 8; python3 tests/cdp.py "'after replug: '+link+' full='+!!document.fullscreenElement+' '+JSON.stringify(window.__l)"; wait
