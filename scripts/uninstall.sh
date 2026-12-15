#!/bin/bash
# Removes the installed app, and with it Finder's Flatten Folder menu item.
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

osascript -e "tell application id \"$APP_ID\" to quit" >/dev/null 2>&1 || true
APP_PROCESS="$APP_NAME/Contents/MacOS/"
for _ in 1 2 3 4 5; do
    pgrep -f "$APP_PROCESS" >/dev/null || break
    sleep 1
done
if pgrep -f "$APP_PROCESS" >/dev/null; then
    echo "$APP_NAME is still running, perhaps in the middle of a flatten. Quit it, then run this again." >&2
    exit 1
fi

# Version 1.0 has a Finder extension inside: turn it off first.
OLD_APPEX="$DEST/Contents/PlugIns/FinderExtension.appex"
if [[ -d "$OLD_APPEX" ]]; then
    pluginkit -e ignore -i "$APP_ID.FinderExtension" || true
    pluginkit -r "$OLD_APPEX" || true
    pkill -f "$APP_NAME/Contents/PlugIns/FinderExtension.appex/Contents/MacOS/FinderExtension" >/dev/null 2>&1 || true
fi

"$LSREGISTER" -u "$DEST" || true
rm -rf "${DEST:?}"
/System/Library/CoreServices/pbs -update || true
echo "Removed $DEST."
