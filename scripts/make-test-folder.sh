#!/bin/bash
# Builds a folder of sample files for trying Flatten Folder by hand (see "HOW TO TEST.txt" inside,
# or "测试说明.txt" in Chinese).
#
#   scripts/make-test-folder.sh                      # creates ~/Flatten Folder Test
#   scripts/make-test-folder.sh ~/Desktop/Try-It     # or somewhere else
#
# It refuses to touch a folder that already exists.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
exec xcrun swift "$HERE/make-test-folder.swift" "$@"
