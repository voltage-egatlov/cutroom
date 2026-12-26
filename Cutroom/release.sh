#!/bin/bash
# Makes the downloadable app, dist/Cutroom-<version>.dmg: Cutroom with its own video tools, Python and scripts inside.
# (bundle.sh makes the small app that works on this repo.)
#   SIGN="Developer ID Application: …"   signs it for other Macs; without it the app is only signed for testing here
#   NOTARY=<keychain profile>            also sends it to Apple's check (xcrun notarytool store-credentials <profile>)
# The version is in Cutroom/VERSION.
set -euo pipefail
cd "$(dirname "$0")"
REPO=$(cd .. && pwd); T=$PWD/.tools/out; V=$(cat VERSION); BUILD=$(date +%Y%m%d%H%M)
./build-tools.sh
swift build -c release --arch arm64

D=$(mktemp -d); APP=$D/Cutroom.app; R=$APP/Contents/Resources
mkdir -p "$APP/Contents/MacOS" "$R/tools/bin" "$R/project"
cp .build/arm64-apple-macosx/release/Cutroom "$APP/Contents/MacOS/"; strip -Sx "$APP/Contents/MacOS/Cutroom"
cp AppIcon.icns "$R/"; cp ../LICENSE "$R/LICENSE.txt"
cp "$T"/bin/* "$R/tools/bin/"; cp -R "$T/python" "$T/licenses" "$R/tools/"
cp build-tools.sh "$R/tools/licenses/"        # how to rebuild the GPL parts, with sources.txt
ln -s ../python/bin/python3.13 "$R/tools/bin/python3"
find "$R/tools/python" -name __pycache__ -prune -exec rm -rf {} +       # left from building; made fresh next
# compiled ahead, so Python never writes inside the app
"$R/tools/bin/python3" -m compileall -q --invalidation-mode unchecked-hash -s "$R" "$R/tools/python/lib" || true

# the project's own files: what git has, without the parts that are only for developing
(cd "$REPO" && git ls-files 07_scripts templates .claude/skills/make-video 06_assets/music/README.md | grep -v '/test_' | tar -c -T -) | tar -x -C "$R/project"
for t in gaze subject; do swiftc -O -target arm64-apple-macos15.0 "$REPO/07_scripts/pipeline/$t.swift" -o "$R/project/07_scripts/pipeline/$t"; done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Cutroom</string>
<key>CFBundleIdentifier</key><string>app.cutroom.mac</string>
<key>CFBundleExecutable</key><string>Cutroom</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$V</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

if grep -rlF "$HOME" "$APP"; then echo "These name a folder on this Mac."; exit 1; fi

# every program inside is signed first, the app last
sign() {     # Apple's timestamp server misses a request now and then
  local n; for n in 1 2 3 4 5; do codesign "${opts[@]}" "$1" 2>"${TMPDIR:-/tmp}/cutroom-sign.log" && return; sleep $((n * 3)); done
  cat "${TMPDIR:-/tmp}/cutroom-sign.log"; echo "couldn't sign $1"; return 1
}
opts=(--force --sign "${SIGN:--}"); [ -z "${SIGN:-}" ] || opts+=(--options runtime --timestamp)
find "$R" -type f \( -perm -u+x -o -name '*.so' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' f; do
  if file -b "$f" | grep -q Mach-O; then sign "$f"; fi
done
sign "$APP"
codesign --verify --strict --deep "$APP"

mkdir -p dist
ln -s /Applications "$D/Applications"
DMG=dist/Cutroom-$V.dmg
hdiutil create -quiet -ov -volname Cutroom -srcfolder "$D" -format ULMO "$DMG"
if [ -n "${SIGN:-}" ]; then opts=(--force --sign "$SIGN" --timestamp); sign "$DMG"; fi
if [ -n "${NOTARY:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY" --wait
  xcrun stapler staple "$DMG"
fi
du -sh "$APP" "$DMG"
[ -n "${SIGN:-}" ] || echo "Signed for this Mac only: other Macs will refuse it until it's built with SIGN and NOTARY."
