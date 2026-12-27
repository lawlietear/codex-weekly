#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$root/temp"
scratch=$(mktemp -d "$root/temp/mac-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Foundation "$root/Tests/mock_cli.m" -o "$scratch/mock-cli"
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -I "$root/Sources" -framework Cocoa -framework UserNotifications -framework JavaScriptCore "$root/Tests/test_usage.m" "$root/Sources/StormDial.m" "$root/Tests/test_history_performance.m" "$root/Sources/Usage.m" "$root/Sources/Analysis.m" "$root/Sources/SessionQuota.m" -o "$scratch/tests"
if [ "$#" -gt 0 ]; then
    "$scratch/tests" "$scratch" "$scratch/mock-cli" "$@"
else
    # AppKit can exit with status zero before completing the desktop checks.
    status=0
    "$scratch/tests" "$scratch" "$scratch/mock-cli" >"$scratch/results.log" || status=$?
    cat "$scratch/results.log"
    [ "$status" -eq 0 ] || exit "$status"
    grep -Eq '^[0-9]+ native checks passed$' "$scratch/results.log" || {
        echo "原生检查提前结束，请检查 macOS 桌面会话是否可用。" >&2
        exit 1
    }
fi
