#!/bin/bash
# Installs the built "Flatten Folder.app", which adds Flatten Folder to Finder's right-click menu
# for folders.
#
#   scripts/install.sh                  # into ~/Applications
#   scripts/install.sh /Applications    # or anywhere else
#
# What it changes on this Mac:
#   • copies the app into the folder (replacing an older copy there)
#   • registers it with Launch Services, and unregisters the copy in build/ that Xcode registers
#     on every build, so Finder's menu item opens the installed copy
#   • has the system read the app's menu item (a Service) now rather than later
#   • turns off and unregisters the Finder extension that version 1.0 used for the menu item, if
#     there is one
set -euo pipefail

DEST_DIR="${1:-$HOME/Applications}"
[[ "$DEST_DIR" == /* ]] || DEST_DIR="$PWD/$DEST_DIR"  # relative to where this was run from
cd "$(dirname "$0")/.."

APP_NAME="Flatten Folder.app"
BUILT="$PWD/build/DerivedData/Build/Products/Release/$APP_NAME"
DEST="$DEST_DIR/$APP_NAME"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

if [[ ! -d "$BUILT" ]]; then
    echo "No build found. Run scripts/build.sh first." >&2
    exit 1
fi
APP_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$BUILT/Contents/Info.plist")

echo "Installing $APP_NAME into $DEST_DIR"
APP_PROCESS="$APP_NAME/Contents/MacOS/"
osascript -e "tell application id \"$APP_ID\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do
    pgrep -f "$APP_PROCESS" >/dev/null || break
    sleep 1
done
if pgrep -f "$APP_PROCESS" >/dev/null; then
    echo "$APP_NAME is still running, perhaps in the middle of a flatten. Quit it, then run this again." >&2
    exit 1
fi

# In version 1.0, the menu item came from a Finder extension inside the app. Turn it off and
# unregister every copy the system knows of (this app's only), so Finder drops its menu item.
OLD_EXT_ID="$APP_ID.FinderExtension"
# Each copy is a line ending in a tab and its path; with none, pluginkit prints "(no matches)".
old_extensions=$(pluginkit -m -A -D -v -i "$OLD_EXT_ID" 2>/dev/null | awk -F'\t' 'NF > 1 && $NF ~ /^\// { print $NF }')
if [[ -n "$old_extensions" ]]; then
    echo "Removing the Finder extension of an earlier version"
    pluginkit -e ignore -i "$OLD_EXT_ID" || true
    while IFS= read -r appex; do
        pluginkit -r "$appex" >/dev/null 2>&1 || true
    done <<< "$old_extensions"
    pkill -f "$APP_NAME/Contents/PlugIns/FinderExtension.appex/Contents/MacOS/FinderExtension" >/dev/null 2>&1 || true
fi

mkdir -p "$DEST_DIR"
if [[ -e "$DEST" ]]; then
    rm -rf "${DEST:?}"
fi
ditto "$BUILT" "$DEST"
# macOS caches an app's icon by the date of the app's own folder, which ditto preserves and which
# a rebuild doesn't change when only files inside it do. A fresh date makes the system read the
# icon again instead of showing a cached one (such as the placeholder from before it had an icon).
touch "$DEST"

"$LSREGISTER" -u "$BUILT" >/dev/null 2>&1 || true
"$LSREGISTER" -f -R -trusted "$DEST"
/System/Library/CoreServices/pbs -update

echo
echo "Done. In Finder, right-click one or more folders and choose Flatten Folder."
if [[ -n "$old_extensions" ]]; then
    echo "If Finder still shows the earlier version's item as well, restart Finder (Option-right-click"
    echo "its Dock icon, then Relaunch) or log out and back in."
fi
