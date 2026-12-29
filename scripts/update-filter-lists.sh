#!/bin/bash
# Refreshes the bundled filter lists from their publishers.
#
#   scripts/update-filter-lists.sh
#
# Downloads EasyPrivacy (trackers) and EasyList (ads) from https://easylist.to
# (dual-licensed GPLv3 / CC BY-SA 3.0; each file keeps its license header)
# over HTTPS into
# Sources/ZeroBrowser/Resources/, after checking it is a filter list. The app
# converts it to WebKit rules (BrowserCore/FilterList.swift) the first time it
# runs with a new list version and keeps the compiled list in WebKit's store.
# Run `swift test --filter FilterListTests` afterwards: it checks the new list
# still converts within WebKit's limits. Nothing is downloaded at run time.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST=Sources/ZeroBrowser/Resources
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

fetch() { # name url title
  curl -fsS --proto '=https' --max-time 60 -o "$TMP/$1.txt" "$2"
  head -1 "$TMP/$1.txt" | grep -q '^\[Adblock Plus' || { echo "$1: not a filter list" >&2; exit 1; }
  grep -q "^! Title: $3\$" "$TMP/$1.txt" || { echo "$1: unexpected title" >&2; exit 1; }
  grep -q '^! Licence: https://easylist.to/pages/licence.html' "$TMP/$1.txt" || { echo "$1: license header missing" >&2; exit 1; }
  version="$(grep -m1 '^! Version:' "$TMP/$1.txt")" || { echo "$1: version line missing" >&2; exit 1; }
  echo "$1: $version ($(wc -l < "$TMP/$1.txt" | tr -d ' ') lines)"
}

# Both are fetched and checked before either replaces the bundled one: each
# compiled list carries the other's exceptions, so they go in together.
fetch easyprivacy https://easylist.to/easylist/easyprivacy.txt EasyPrivacy
fetch easylist https://easylist.to/easylist/easylist.txt EasyList
mv "$TMP/easyprivacy.txt" "$DEST/easyprivacy.txt"
mv "$TMP/easylist.txt" "$DEST/easylist.txt"
