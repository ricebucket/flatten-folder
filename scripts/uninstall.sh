#!/bin/bash
# Turns off the Finder extension and removes the installed app.
#
#   scripts/uninstall.sh                  # from ~/Applications
#   scripts/uninstall.sh /Applications
set -euo pipefail

APP_NAME="Flatten Folder.app"
DEST_DIR="${1:-$HOME/Applications}"
DEST="$DEST_DIR/$APP_NAME"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

if [[ ! -d "$DEST" ]]; then
    echo "Not installed in $DEST_DIR." >&2
    exit 1
fi
APP_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DEST/Contents/Info.plist")
EXT_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DEST/Contents/PlugIns/FinderExtension.appex/Contents/Info.plist")

osascript -e "tell application id \"$APP_ID\" to quit" >/dev/null 2>&1 || true
pluginkit -e ignore -i "$EXT_ID" || true
pluginkit -r "$DEST/Contents/PlugIns/FinderExtension.appex" || true
pkill -f "$APP_NAME/Contents/PlugIns/FinderExtension.appex/Contents/MacOS/FinderExtension" >/dev/null 2>&1 || true
"$LSREGISTER" -u "$DEST" || true
rm -rf "${DEST:?}"
echo "Removed $DEST and turned off its Finder extension."
