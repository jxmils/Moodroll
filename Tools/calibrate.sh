#!/bin/bash
# Downloads ~20 images from each of five public Are.na channels with different looks, then measures how well
# Moodroll separates them (see Tools/calibrate/main.swift). Needs the network; takes about a minute.
set -euo pipefail
cd "$(dirname "$0")/.."
DATA=build/calibrate; mkdir -p "$DATA"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
for c in eco-beige b-w-film-photography aesthetic-night avant-basic-danish-pastel-aesthetic dark-academia-aesthetic-and-fashion; do
  mkdir -p "$DATA/$c"
  [[ $(ls "$DATA/$c"/*.img 2>/dev/null | wc -l) -ge 15 ]] && continue
  curl -s -m 30 -A "Moodroll/1.0 (calibration)" "https://api.are.na/v2/channels/$c/contents?per=40" | python3 -I -c '
import json, sys
for b in json.load(sys.stdin).get("contents", []):
    u = ((b.get("image") or {}).get("display") or {}).get("url")
    if u: print(u)' | head -22 > "$DATA/$c/urls.txt"
  n=0; while read -r u; do n=$((n+1)); curl -s -m 30 -o "$DATA/$c/$n.img" "$u"; done < "$DATA/$c/urls.txt"
  echo "$c: $n images"
done
source Tools/common.sh
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} Moodroll/Model/{ColorMath,ImageSignature,Aesthetic,InspirationImport}.swift Tools/calibrate/main.swift -o "$TMP/calibrate"
"$TMP/calibrate" "$DATA"
