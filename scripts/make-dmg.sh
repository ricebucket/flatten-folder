#!/bin/bash
# Makes the disk image for a release: build/Flatten-Folder-<version>.dmg, holding the app and a
# shortcut to Applications to drag it onto. Builds the app first (scripts/build.sh).
#
#   scripts/make-dmg.sh
#
# The app is signed "to run locally" (ad hoc) and isn't notarized, so other Macs block it the first
# time it's opened, until it's allowed in System Settings › Privacy & Security (see the README).
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh

APP="build/DerivedData/Build/Products/Release/Flatten Folder.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="build/Flatten-Folder-$VERSION.dmg"

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/flatten-folder-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Flatten Folder.app"
# macOS caches an app's icon by the date of the app's own folder, which a rebuild doesn't change;
# a fresh date makes Macs with an older copy show this version's icon.
touch "$STAGE/Flatten Folder.app"
ln -s /Applications "$STAGE/Applications"
codesign --verify --deep --strict "$STAGE/Flatten Folder.app"

hdiutil create -volname "Flatten Folder" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"
hdiutil verify -quiet "$DMG"
echo "Made: $PWD/$DMG"
