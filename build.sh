#!/bin/zsh
# Builds TabScreen.app. Use ./build.sh --fast for a quick unoptimised build while developing.
set -e
cd "${0:A:h}"
SDKS=/Library/Developer/CommandLineTools/SDKs
[[ -d $SDKS/MacOSX26.5.sdk ]] && export SDKROOT=$SDKS/MacOSX26.5.sdk   # newest SDK the installed compiler accepts
APP=TabScreen.app

# USB needs Google's adb. It is fetched from Google, not shipped here, and its signature is checked.
if [[ ! -x tools/adb ]]; then
  echo "Downloading adb from Google…"
  D=$(mktemp -d)
  curl -fsSL -o $D/pt.zip https://dl.google.com/android/repository/platform-tools-latest-darwin.zip
  unzip -q $D/pt.zip -d $D
  codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "EQHXZ8M8AV"' $D/platform-tools/adb
  mkdir -p tools; cp $D/platform-tools/adb $D/platform-tools/NOTICE.txt tools/; rm -r $D
fi

mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
OPT=(-O); [[ $1 == --fast ]] && OPT=(-Onone -j 8)
swiftc $OPT -swift-version 5 -target arm64-apple-macosx15.0 -import-objc-header Sources/VirtualDisplay.h Sources/*.swift -o $APP/Contents/MacOS/TabScreen
cp Resources/index.html tools/adb $APP/Contents/Resources/
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.tabscreen</string>
<key>CFBundleName</key><string>TabScreen</string>
<key>CFBundleExecutable</key><string>TabScreen</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P

# A private signing certificate, kept in its own keychain, gives the app a stable identity
# so the Screen Recording permission survives rebuilds.
S="$HOME/Library/Application Support/TabScreen/signing"; KC="$S/signing.keychain-db"
if [[ ! -f $KC ]]; then
  mkdir -p "$S"; chmod 700 "$S"; umask 077
  openssl rand -hex 16 > "$S/pass"; PW=$(<"$S/pass")
  printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=TabScreen Local Signing\n[e]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$S/c.cnf"
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$S/c.cnf" -keyout "$S/k.pem" -out "$S/c.pem" 2>/dev/null
  # OpenSSL 3+ writes AES-encrypted .p12 files that macOS's keychain cannot import; -legacy keeps
  # the old format. LibreSSL (/usr/bin/openssl) has no -legacy flag and already writes the old one.
  LEGACY=(); openssl pkcs12 -help 2>&1 | grep -q -- '-legacy' && LEGACY=(-legacy)
  openssl pkcs12 -export $LEGACY -inkey "$S/k.pem" -in "$S/c.pem" -out "$S/i.p12" -passout "pass:$PW"
  security create-keychain -p "$PW" "$KC"
  security import "$S/i.p12" -k "$KC" -P "$PW" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$PW" "$KC" >/dev/null
  rm "$S/k.pem" "$S/c.pem" "$S/i.p12" "$S/c.cnf"
fi
security unlock-keychain -p "$(<"$S/pass")" "$KC"
ID=$(security find-identity -p codesigning "$KC" | awk '/TabScreen Local Signing/{print $2; exit}')
if [[ -z $ID ]]; then
  echo "No signing identity in $KC. Delete \"$S\" and run ./build.sh again." >&2; exit 1
fi
# codesign only looks in listed keychains, so list ours just while signing, then restore.
OLD=("${(@f)$(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')}")
restore() { security list-keychains -d user -s "${OLD[@]}" }
trap restore EXIT
security list-keychains -d user -s "${OLD[@]}" "$KC"
codesign --force --keychain "$KC" --sign "$ID" $APP
echo "Built $PWD/$APP"
