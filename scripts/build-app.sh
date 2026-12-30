#!/bin/sh
# Builds build/Faderwood.app, or the path it is given. Signed for this Mac only: there is no developer certificate in the project.
set -e
cd "$(dirname "$0")/.."
swift build -c release --product Faderwood
app=${1:-build/Faderwood.app}
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Faderwood" "$app/Contents/MacOS/Faderwood"
cp Support/Info.plist "$app/Contents/Info.plist"
cp Support/Faderwood.icns "$app/Contents/Resources/"
rm -rf "$app/Contents/Resources/Packs"; cp -R Support/Packs "$app/Contents/Resources/"
[ -f LICENSE ] && cp LICENSE "$app/Contents/Resources/"
codesign --force --sign - --entitlements Support/Faderwood.entitlements "$app"
echo "Built $app"
