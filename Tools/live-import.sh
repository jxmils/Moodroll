#!/bin/bash
# Imports from real public links with the app's own code: a Pinterest board, a pin, an Are.na channel and a web page.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
source Tools/common.sh
swiftc ${FLAGS[@]+"${FLAGS[@]}"} Moodroll/Model/{ColorMath,ImageSignature,InspirationImport}.swift Tools/live/main.swift -o "$TMP/live"
"$TMP/live"
