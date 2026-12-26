#!/bin/bash
# Exercise the logic without launching Blackout or changing hardware settings.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -z ${DEVELOPER_DIR:-} && -x /Library/Developer/CommandLineTools/usr/bin/clang ]]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for source in Test*.m; do
    test_bin="$tmp/${source%.m}"
    clang -fobjc-arc -Wall -Wextra -Wno-unused-function -Wno-unused-parameter \
        -framework Cocoa -framework Carbon -framework IOKit -framework ServiceManagement \
        "$source" -o "$test_bin"
    "$test_bin"
done
