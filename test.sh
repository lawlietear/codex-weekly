#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$root/temp"
scratch=$(mktemp -d "$root/temp/mac-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Foundation "$root/Tests/mock_cli.m" -o "$scratch/mock-cli"
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -I "$root/Sources" -framework Cocoa -framework UserNotifications -framework JavaScriptCore "$root/Tests/test_usage.m" "$root/Sources/StormDial.m" "$root/Tests/test_history_performance.m" "$root/Sources/Usage.m" "$root/Sources/Analysis.m" "$root/Sources/SessionQuota.m" -o "$scratch/tests"
"$scratch/tests" "$scratch" "$scratch/mock-cli" "$@"
