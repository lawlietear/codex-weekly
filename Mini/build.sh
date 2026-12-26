#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app="build/CodexWeekly Mini.app"
mkdir -p temp "$app/Contents/MacOS" "$app/Contents/Resources"
scratch=$(mktemp -d temp/mini-build.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
minimum=$(plutil -extract LSMinimumSystemVersion raw -o - Mini/Info.plist)
xcrun clang -fobjc-arc -mmacosx-version-min="$minimum" -Wall -Wextra -Wno-unused-parameter -framework Cocoa Mini/main.m -o "$app/Contents/MacOS/CodexWeeklyMini"
mkdir "$scratch/AppIcon.iconset"
xcrun clang -fobjc-arc -framework Cocoa Tools/make_icon.m -o "$scratch/make-icon"
"$scratch/make-icon" "$scratch/AppIcon.iconset" Resources/AppIcon.png
iconutil -c icns "$scratch/AppIcon.iconset" -o "$app/Contents/Resources/StormGPTPlainIcon.icns"
cp Mini/Info.plist "$app/Contents/Info.plist"

codesign --force --sign - "$app"
