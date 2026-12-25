#!/bin/zsh
# Builds "Eilik Playroom.app" next to this script.
set -e
cd "${0:A:h}"
APP="Eilik Playroom.app"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/app/Contents/MacOS" "$TMP/app/Contents/Resources" "$TMP/icon.iconset"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 -import-objc-header bz.h main.swift Agents.swift Watcher.swift -lbz2 -o "$TMP/app/Contents/MacOS/EilikPlayroom"
cp -R web "$TMP/app/Contents/Resources/web"
"$TMP/app/Contents/MacOS/EilikPlayroom" --icon "$TMP/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/icon.iconset" -o "$TMP/app/Contents/Resources/icon.icns"
cat > "$TMP/app/Contents/Info.plist" <<'E'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Eilik Playroom</string>
<key>CFBundleIdentifier</key><string>local.eilik.playroom</string>
<key>CFBundleExecutable</key><string>EilikPlayroom</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6.4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
E
codesign --force --sign - "$TMP/app"
rm -rf "$APP"
ditto "$TMP/app" "$APP"
echo "Built $PWD/$APP"
