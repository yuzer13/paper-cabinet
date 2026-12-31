#!/bin/bash
# Makes build/Paper cabinet.app and build/Paper-cabinet.zip. Needs only Apple's command line tools.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(tr -d '[:space:]' < VERSION)
[[ $VERSION =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "VERSION must look like 1.0.0"; exit 1; }
OUT=${OUT:-build}; ID=paper-cabinet.mac; FLAGS=(); ARCHS=(arm64 x86_64); EXTRA=""
if [[ -n ${TEST:-} ]]; then ID=$ID.test; FLAGS=(-D LOCALTEST); ARCHS=("$(uname -m)"); EXTRA="<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>"; fi
APP="$OUT/Paper cabinet.app"; C="$APP/Contents"
rm -rf "$APP" "$OUT/Paper-cabinet.zip"; mkdir -p "$C/MacOS" "$C/Resources/app" "$OUT/parts"
JOBS=(); PARTS=()
for a in "${ARCHS[@]}"; do
  xcrun swiftc -O -swift-version 5 -target "$a-apple-macos14.5" ${FLAGS[@]+"${FLAGS[@]}"} mac/main.swift -o "$OUT/parts/$a" & JOBS+=($!); PARTS+=("$OUT/parts/$a")
done
for j in "${JOBS[@]}"; do wait "$j"; done
lipo -create "${PARTS[@]}" -output "$C/MacOS/Paper cabinet"
cp app/parse.js app/crop.js app/app.js mac/standalone.js "$C/Resources/app/"
sed 's|^<script src="parse.js"></script>|<script src="standalone.js"></script>&|' app/index.html > "$C/Resources/app/index.html"
grep -q standalone.js "$C/Resources/app/index.html"
cp mac/AppIcon.icns "$C/Resources/"
WHY="Paper cabinet keeps your papers and notes in a folder you choose."
cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Paper cabinet</string>
<key>CFBundleExecutable</key><string>Paper cabinet</string>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.5</string>
<key>LSApplicationCategoryType</key><string>public.app-category.education</string>
<key>NSHighResolutionCapable</key><true/>
<key>CabinetRepository</key><string>${GITHUB_REPOSITORY:-}</string>
<key>NSDesktopFolderUsageDescription</key><string>$WHY</string>
<key>NSDocumentsFolderUsageDescription</key><string>$WHY</string>
<key>NSDownloadsFolderUsageDescription</key><string>$WHY</string>
<key>NSRemovableVolumesUsageDescription</key><string>$WHY</string>
<key>NSNetworkVolumesUsageDescription</key><string>$WHY</string>
$EXTRA
</dict></plist>
PLIST
plutil -lint -s "$C/Info.plist"
xattr -cr "$APP"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Paper-cabinet.zip"
rm -r "$OUT/parts"
echo "Paper cabinet $VERSION: $OUT/Paper-cabinet.zip"
