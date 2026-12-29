#!/bin/zsh
# Opens the viewer on the tablet over USB, with optional extra settings: tests/open.sh '&debug=1'
cd "${0:A:h}/.."; K=$(<"$HOME/Library/Application Support/TabScreen/token")
tools/adb shell "am start -a android.intent.action.VIEW -p com.android.chrome -d 'http://localhost:8788/?k=$K$1'" >/dev/null
