#!/bin/bash
# Builds "Flatten Folder.app" (Release) into build/DerivedData/Build/Products/Release.
# Uses Xcode through DEVELOPER_DIR, so `xcode-select` doesn't need changing.
set -euo pipefail
cd "$(dirname "$0")/.."

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodebuild -project FlattenFolder.xcodeproj -scheme "Flatten Folder" -configuration Release \
    -destination "platform=macOS,arch=arm64" -derivedDataPath build/DerivedData -quiet build

echo "Built: $PWD/build/DerivedData/Build/Products/Release/Flatten Folder.app"
