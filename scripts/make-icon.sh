#!/usr/bin/env bash
# Build app/Resources/AppIcon.icns from docs/design/brand/fixtone-app-icon.svg (the master from the design system).
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
swift scripts/render-icon.swift docs/design/brand/fixtone-app-icon.svg "$tmp/1024.png" >/dev/null
set=$tmp/AppIcon.iconset; mkdir -p "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$tmp/1024.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$tmp/1024.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p app/Resources
iconutil -c icns "$set" -o app/Resources/AppIcon.icns
rm -rf "$tmp"
echo "wrote app/Resources/AppIcon.icns"
