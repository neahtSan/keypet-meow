#!/bin/sh
# Builds KeyPet.app next to this script. `./build.sh install` also copies it to /Applications and opens it. `./build.sh dmg` also packs KeyPet.dmg. Signed with the first local codesigning identity, falling back to ad-hoc.
set -e
cd "$(dirname "$0")"
app=KeyPet.app/Contents
mkdir -p "$app/MacOS"
swiftc -O -swift-version 5 main.swift -o "$app/MacOS/KeyPet"
mkdir -p "$app/Resources" KeyPet.iconset
for n in 16 32 128 256 512; do
  sips -z $n $n icon.png --out KeyPet.iconset/icon_${n}x${n}.png >/dev/null
  sips -z $((n*2)) $((n*2)) icon.png --out KeyPet.iconset/icon_${n}x${n}@2x.png >/dev/null
done
iconutil -c icns KeyPet.iconset -o "$app/Resources/KeyPet.icns"
rm -r KeyPet.iconset
# Only pwee ships with the app; other skins stay in ~/.keypet/skins.
rm -rf "$app/Resources/skins" && mkdir -p "$app/Resources/skins" && cp -R assets/skins/pwee "$app/Resources/skins/"
cat > "$app/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>KeyPet</string>
  <key>CFBundleIdentifier</key><string>local.keypet</string>
  <key>CFBundleIconFile</key><string>KeyPet</string>
  <key>CFBundleName</key><string>KeyPet</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
EOF
# A real identity keeps the designated requirement stable across rebuilds, so Input Monitoring stays granted.
# Ad-hoc signing ("-") pins the grant to one build's hash instead.
id=$(security find-identity -v -p codesigning | awk 'NR==1 && /\)/{print $2}')
codesign --force -s "${id:--}" KeyPet.app
echo "built $(pwd)/KeyPet.app"
if [ "$1" = install ]; then
  pkill -x KeyPet || true
  rm -rf /Applications/KeyPet.app && cp -R KeyPet.app /Applications/
  open /Applications/KeyPet.app
  echo "installed /Applications/KeyPet.app"
fi
if [ "$1" = dmg ]; then
  # Drag-to-Applications window: background from assets/, icons placed by Finder, then compressed.
  rm -f KeyPet.dmg rw.dmg
  hdiutil detach /Volumes/KeyPet -quiet 2>/dev/null || true
  hdiutil create -size 60m -fs HFS+ -volname KeyPet -o rw.dmg >/dev/null
  hdiutil attach rw.dmg -nobrowse -noautoopen >/dev/null
  v=/Volumes/KeyPet
  cp -R KeyPet.app "$v/" && ln -s /Applications "$v/Applications"
  mkdir "$v/.background" && cp assets/dmg-background.tiff "$v/.background/bg.tiff"
  # ponytail: Finder AppleScript writes the window's .DS_Store; the first run asks to let Terminal control Finder.
  osascript <<'OSA'
tell application "Finder" to tell disk "KeyPet"
  open
  set w to container window
  set current view of w to icon view
  set toolbar visible of w to false
  set statusbar visible of w to false
  set bounds of w to {200, 120, 800, 548}
  set o to icon view options of w
  set arrangement of o to not arranged
  set icon size of o to 112
  set text size of o to 13
  set background picture of o to file ".background:bg.tiff"
  set position of item "KeyPet.app" to {150, 196}
  set position of item "Applications" to {450, 196}
  close
  open
  update without registering applications
  delay 1
  close
end tell
OSA
  SetFile -a V "$v/.background" 2>/dev/null || chflags hidden "$v/.background"
  sync
  hdiutil detach "$v" -quiet
  hdiutil convert rw.dmg -format UDZO -o KeyPet.dmg >/dev/null
  rm rw.dmg
  echo "packed $(pwd)/KeyPet.dmg"
fi
