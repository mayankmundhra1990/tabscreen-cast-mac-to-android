#!/bin/zsh
# Measures real speed on the connected tablet with worst-case motion. Expects the viewer to be open.
cd "${0:A:h}/.."; L=.build/speed.log; : > $L
.build/motion ${1:-12}; cat $L
