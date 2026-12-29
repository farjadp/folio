#!/bin/sh
# Builds the spike for a simulator, runs it on the test books and prints the measurements.
# run.sh SIMULATOR_ID BOOKS_DIR OUT_DIR   (books: make_books.py BOOKS_DIR)
set -e
here=$(cd "$(dirname "$0")" && pwd); sim=$1; books=$2; out=$3
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
swift build -c release --package-path "$here" --scratch-path "$out/build" --triple arm64-apple-ios17.0-simulator --sdk "$sdk" > "$out/build.log" 2>&1 || { grep error "$out/build.log"; exit 1; }
bin=$(swift build -c release --package-path "$here" --scratch-path "$out/build" --triple arm64-apple-ios17.0-simulator --sdk "$sdk" --show-bin-path)
app="$out/EpubSpike.app"; rm -rf "$app"; mkdir -p "$app"
cp "$bin/EpubSpike" "$app/"; cp -R "$bin"/*.bundle "$app/"; cp -R "$books" "$app/books"; cp "$here"/../../App/Fonts/*.ttf "$app/"
cat > "$app/Info.plist" <<P
<?xml version="1.0"?><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ashavid.folio.epubspike</string><key>CFBundleExecutable</key><string>EpubSpike</string>
<key>CFBundleName</key><string>EpubSpike</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string>
<key>CFBundlePackageType</key><string>APPL</string><key>MinimumOSVersion</key><string>17.0</string><key>UIDeviceFamily</key><array><integer>2</integer></array>
<key>UILaunchScreen</key><dict/><key>LSRequiresIPhoneOS</key><true/>
<key>UIAppFonts</key><array><string>Vazirmatn.ttf</string><string>CrimsonPro.ttf</string><string>Amiri.ttf</string></array>
</dict></plist>
P
codesign -s - -f "$app" 2>/dev/null
xcrun simctl bootstatus "$sim" -b >/dev/null
xcrun simctl install "$sim" "$app"
[ -z "$ONLY" ] || export SIMCTL_CHILD_ONLY="$ONLY"
 xcrun simctl launch --console-pty --terminate-running-process "$sim" com.ashavid.folio.epubspike
cp -R "$(xcrun simctl get_app_container "$sim" com.ashavid.folio.epubspike data)/Documents/." "$out/"
