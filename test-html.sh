#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p "$root/temp"
scratch=$(mktemp -d "$root/temp/html-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
report=${1:-"$root/reports/usage-analysis.html"}
output=${2:-"$root/temp/html-review"}
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Cocoa -framework WebKit "$root/Tests/test_analysis_ui.m" -o "$scratch/test-html"
"$scratch/test-html" "$report" "$output"
