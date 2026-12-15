#!/bin/bash
# Makes the disk image for a release: build/Flatten-Folder-<version>.dmg, holding the app and a
# link to Applications to drag it onto. Builds the app first (scripts/build.sh).
#
# Building registers the copy in build/ with the system; this unregisters it again however the
# script ends, so Finder's menu item keeps opening the installed copy.
#
#   scripts/make-dmg.sh 1.1
#
# The version given (1.1, or 1.1.2) becomes the app's version and build number.
#
# The app is signed "to run locally" (ad hoc) and isn't notarized, so other Macs block it the first
# time it's opened, until it's allowed in System Settings › Privacy & Security (see the README).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
if [[ $# -ne 1 || ! "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "Usage: scripts/make-dmg.sh <version>   (for example: scripts/make-dmg.sh 1.1)" >&2
    exit 64
fi

APP="$PWD/build/DerivedData/Build/Products/Release/Flatten Folder.app"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
STAGE=""
cleanup() {
    if [[ -n "$STAGE" ]]; then rm -rf "$STAGE"; fi
    "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
}
trap cleanup EXIT

scripts/build.sh MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$VERSION"

BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
if [[ "$BUILT" != "$VERSION" ]]; then
    echo "The app was built as version $BUILT, not $VERSION." >&2
    exit 1
fi
DMG="build/Flatten-Folder-$VERSION.dmg"

STAGE=$(mktemp -d "${TMPDIR:-/tmp}/flatten-folder-dmg.XXXXXX")
ditto "$APP" "$STAGE/Flatten Folder.app"
# macOS caches an app's icon by the date of the app's own folder, which a rebuild doesn't change;
# a fresh date makes Macs with an older copy show this version's icon.
touch "$STAGE/Flatten Folder.app"
ln -s /Applications "$STAGE/Applications"
codesign --verify --deep --strict "$STAGE/Flatten Folder.app"

hdiutil create -volname "Flatten Folder" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov -quiet "$DMG"
hdiutil verify -quiet "$DMG"
echo "Made: $PWD/$DMG"
