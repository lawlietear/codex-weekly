#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
app="$root/build/CodexWeekly.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p "$app/Contents/Resources" "$root/temp"
scratch=$(mktemp -d "$root/temp/mac-build.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/AppIcon.iconset"
xcrun clang -fobjc-arc -framework Cocoa "$root/Tools/make_icon.m" -o "$scratch/make-icon"
"$scratch/make-icon" "$scratch/AppIcon.iconset" "$root/Resources/AppIcon.png"
iconutil -c icns "$scratch/AppIcon.iconset" -o "$app/Contents/Resources/StormGPTPlainIcon.icns"
rm -f "$app/Contents/Resources/AppIcon.icns" "$app/Contents/Resources/StormGPTIcon.icns"

minimum=$(plutil -extract LSMinimumSystemVersion raw -o - "$root/Resources/Info.plist")
xcrun clang -fobjc-arc -mmacosx-version-min="$minimum" -DCW_BUNDLED_APP -Wall -Wextra -Wno-unused-parameter -framework Cocoa -framework UserNotifications -framework JavaScriptCore "$root/Sources/main.m" "$root/Sources/StormDial.m" "$root/Sources/Usage.m" "$root/Sources/SessionQuota.m" "$root/Sources/Analysis.m" -o "$app/Contents/MacOS/CodexWeekly"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$root/Resources/analysis.html" "$root/Resources/analysis-data.js" "$root/Resources/analysis-ui.js" "$root/Resources/analysis-cover.jpg" "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/Themes"
cp "$root/Resources/Themes/"*.png "$app/Contents/Resources/Themes/"
codesign --force --sign - "$app"
echo "Built: $app"
