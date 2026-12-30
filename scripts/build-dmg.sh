#!/bin/sh
# Builds build/release/Faderwood-<version>.dmg, for Apple silicon and Intel Macs.
# Signed ad hoc: without an Apple developer certificate, macOS asks people to confirm the first launch.
set -e
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Support/Info.plist)
out=build/release; app="$out/disk/Faderwood.app"; dmg="$out/Faderwood-$version.dmg"
swift build -c release --arch arm64 --arch x86_64 --product Faderwood
rm -rf "$out/disk" "$out/art" "$out/draft.dmg" "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$out/disk/.background" "$out/art"
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Faderwood" "$app/Contents/MacOS/Faderwood"
strip -S -x "$app/Contents/MacOS/Faderwood"     # leaves out the builder's own folder names
cp Support/Info.plist "$app/Contents/Info.plist"
cp Support/Faderwood.icns LICENSE "$app/Contents/Resources/"
cp -R Support/Packs "$app/Contents/Resources/"
codesign --force --sign - --entitlements Support/Faderwood.entitlements "$app"
ln -s /Applications "$out/disk/Applications"
# The window's picture, sharp on both kinds of screen, and the logo for the disk itself.
for k in 1 2; do swift scripts/make-disk-background.swift "$out/art/$k.png" $k; done
tiffutil -cathidpicheck "$out/art/1.png" "$out/art/2.png" -out "$out/disk/.background/background.tiff" >/dev/null
cp Support/Faderwood.icns "$out/disk/.VolumeIcon.icns"
# Finder keeps the layout and the logo on the disk, so they are set while it can still be written to.
hdiutil create -quiet -volname "Faderwood" -srcfolder "$out/disk" -format UDRW -fs HFS+ "$out/draft.dmg"
mount="$(pwd)/$out/mount"; mkdir -p "$mount"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$out/draft.dmg"
trap 'hdiutil detach -quiet "$mount" 2>/dev/null || true' EXIT
python3 scripts/disk-layout.py "$mount" "Faderwood"
SetFile -a C "$mount"
rm -rf "$mount/.fseventsd"
sync; hdiutil detach -quiet "$mount"; trap - EXIT
hdiutil convert -quiet "$out/draft.dmg" -format UDZO -imagekey zlib-level=9 -o "$dmg"
rm -rf "$out/disk" "$out/art" "$out/draft.dmg" "$mount"
echo "Built $dmg"
