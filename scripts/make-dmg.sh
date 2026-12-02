#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# make-dmg.sh <Porthole.app> <out.dmg>: a disk image with the app, an arrow and Applications.
# Needs dmgbuild (pip install dmgbuild==2.0.0); set DMGBUILD to its path if it isn't on PATH.
set -euo pipefail
app=$1 out=$2
[ -d "$app" ] || { echo "No app at $app" >&2; exit 1; }
here=$(cd "$(dirname "$0")/dmg" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swift "$here/background.swift" "$tmp/background.tiff"
rm -f "$out"
"${DMGBUILD:-dmgbuild}" -s "$here/settings.py" -D app="$app" -D background="$tmp/background.tiff" Porthole "$out" >/dev/null
