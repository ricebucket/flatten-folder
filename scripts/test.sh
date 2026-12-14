#!/bin/bash
# Runs the flattening engine's tests. They work in throwaway folders and never use the real Trash.
# To run them on another file system, point FLATTEN_TEST_DIR at a folder on it, e.g. a mounted
# exFAT disk image:  FLATTEN_TEST_DIR=/Volumes/TEST scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/../FlattenCore"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift test "$@"
