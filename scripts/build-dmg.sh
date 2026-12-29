#!/bin/sh
# Builds build/release/Faderwood-<version>.dmg, for Apple silicon and Intel Macs.
# Signed ad hoc: without an Apple developer certificate, macOS asks people to confirm the first launch.
set -e
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)
out=build/release; app="$out/disk/Faderwood.app"; dmg="$out/Faderwood-$version.dmg"
swift build -c release --arch arm64 --arch x86_64 --product Faderwood
rm -rf "$out/disk" "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Faderwood" "$app/Contents/MacOS/Faderwood"
strip -S -x "$app/Contents/MacOS/Faderwood"     # leaves out the builder's own folder names
cp Support/Info.plist "$app/Contents/Info.plist"
cp Support/Faderwood.icns LICENSE "$app/Contents/Resources/"
cp -R Support/Packs "$app/Contents/Resources/"
codesign --force --sign - --entitlements Support/Faderwood.entitlements "$app"
ln -s /Applications "$out/disk/Applications"
hdiutil create -quiet -volname "Faderwood" -srcfolder "$out/disk" -format UDZO -fs HFS+ "$dmg"
rm -rf "$out/disk"
echo "Built $dmg"
