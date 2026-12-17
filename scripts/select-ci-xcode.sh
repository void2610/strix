#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_ENV:?Set GITHUB_ENV}"
# Keep CI on the iOS 26 toolchain until the project is verified on a newer SDK.
xcode="$(find /Applications -maxdepth 1 -name 'Xcode_26*.app' -print | sort -V | tail -n 1)"
[[ -n "$xcode" ]] || { echo "Xcode 26 is not installed on this runner." >&2; exit 1; }
echo "DEVELOPER_DIR=$xcode/Contents/Developer" >> "$GITHUB_ENV"
DEVELOPER_DIR="$xcode/Contents/Developer" xcodebuild -version
