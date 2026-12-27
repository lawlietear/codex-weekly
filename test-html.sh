#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$root/temp"
scratch=$(mktemp -d "$root/temp/html-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
report=${1:-"$root/reports/usage-analysis.html"}
output=${2:-"$root/temp/html-review"}
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Cocoa -framework WebKit -framework JavaScriptCore \
    "$root/Tests/test_analysis_ui.m" "$root/Sources/Analysis.m" "$root/Sources/Usage.m" "$root/Sources/SessionQuota.m" -o "$scratch/test-html"
if [ -n "${1:-}" ]; then
    set -- "$report" "$output"
else
    set -- "$report" "$output" "$root/Resources" "$scratch/current.html"
fi
status=0
"$scratch/test-html" "$@" >"$scratch/results.log" || status=$?
cat "$scratch/results.log"
[ "$status" -eq 0 ] || exit "$status"
grep -qx 'HTML interaction checks passed' "$scratch/results.log" || {
    echo "分析页交互检查提前结束，请检查 macOS 桌面会话是否可用。" >&2
    exit 1
}
