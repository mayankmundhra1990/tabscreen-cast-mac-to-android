#!/bin/zsh
# Builds the small helper programs the other test scripts use, into .build/.
cd "${0:A:h}/.."; mkdir -p .build
SDKS=/Library/Developer/CommandLineTools/SDKs
[[ -d $SDKS/MacOSX26.5.sdk ]] && export SDKROOT=$SDKS/MacOSX26.5.sdk
for t in motion mouse target; do swiftc -swift-version 5 tests/$t.swift -o .build/$t & done; wait
