#!/bin/bash
# Installs the built "Flatten Folder.app" and turns on its Finder extension.
#
#   scripts/install.sh                  # into ~/Applications
#   scripts/install.sh /Applications    # or anywhere else
#
# What it changes on this Mac:
#   • copies the app into the folder (replacing an older copy there)
#   • registers it with Launch Services, and unregisters the copy in build/ that Xcode registers
#     on every build, so Finder loads the installed extension
#   • enables the Finder extension (the same switch as in System Settings) and restarts it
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
EXT_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$BUILT/Contents/PlugIns/FinderExtension.appex/Contents/Info.plist")

echo "Installing $APP_NAME into $DEST_DIR"
APP_PROCESS="$APP_NAME/Contents/MacOS/"
EXT_PROCESS="$APP_NAME/Contents/PlugIns/FinderExtension.appex/Contents/MacOS/FinderExtension"
osascript -e "tell application id \"$APP_ID\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do
    pgrep -f "$APP_PROCESS" >/dev/null || break
    sleep 1
done
if pgrep -f "$APP_PROCESS" >/dev/null; then
    echo "$APP_NAME is still running, perhaps in the middle of a flatten. Quit it, then run this again." >&2
    exit 1
fi
# Stop this app's Finder extension (any copy of it; not other apps' extensions) before replacing it.
pkill -f "$EXT_PROCESS" >/dev/null 2>&1 || true

mkdir -p "$DEST_DIR"
if [[ -e "$DEST" ]]; then
    rm -rf "${DEST:?}"
fi
ditto "$BUILT" "$DEST"
# macOS caches an app's icon by the date of the app's own folder, which ditto preserves and which
# a rebuild doesn't change when only files inside it do. A fresh date makes the system read the
# icon again instead of showing a cached one (such as the placeholder from before it had an icon).
touch "$DEST"

APPEX="$DEST/Contents/PlugIns/FinderExtension.appex"
"$LSREGISTER" -u "$BUILT" >/dev/null 2>&1 || true
pluginkit -r "$BUILT/Contents/PlugIns/FinderExtension.appex" >/dev/null 2>&1 || true
"$LSREGISTER" -f -R -trusted "$DEST"

# Register the extension. The system applies this in the background, and right after a build it
# can still be catching up with the copies it saw come and go, then drop the new registration.
# So check that it took, and register again if not.
registered=false
for _ in 1 2 3 4 5 6 7 8 9 10; do
    pluginkit -a "$APPEX"
    sleep 1
    if pluginkit -m -v -i "$EXT_ID" | grep -qF "$APPEX"; then
        registered=true
        break
    fi
done
if [[ "$registered" != true ]]; then
    echo "The system didn't register the Finder extension. Run this script again in a minute." >&2
    exit 1
fi

running_copies() { { pgrep -f "$EXT_PROCESS" || true; } | wc -l | tr -d ' '; }

# Turn the extension off and on again, so Finder starts one fresh copy of the new version. Finder
# sometimes starts two, which shows the menu item twice: then stop both and start it again.
running=0
for _ in 1 2 3; do
    pluginkit -e ignore -i "$EXT_ID"
    sleep 1
    pluginkit -e use -i "$EXT_ID"
    for _ in 1 2 3 4 5 6 7 8; do
        sleep 1
        [[ "$(running_copies)" -gt 0 ]] && break
    done
    sleep 2  # a second copy shows up within a second of the first
    running=$(running_copies)
    [[ "$running" -eq 1 ]] && break
    pkill -f "$EXT_PROCESS" >/dev/null 2>&1 || true
    sleep 1
done

echo
pluginkit -m -v -i "$EXT_ID"
case "$running" in
    0) echo "Finder hasn't started the extension yet; it should when you next right-click a folder." ;;
    1) echo "Finder has started the extension." ;;
    *) echo "Warning: Finder keeps starting $running copies of the extension, so the menu item may" \
            "appear twice. Run this script again." ;;
esac
echo
echo "Done. In Finder, right-click a folder and choose “Flatten Folder”."
