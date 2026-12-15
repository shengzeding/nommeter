#!/bin/bash
# Regenerates Resources/AppIcon.icns from Resources/ButterBag.webp.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
tmp=$(mktemp -d)
swiftc -O -sdk "$SDK" -target "$(uname -m)-apple-macosx14.0" -o "$tmp/make-icon" scripts/make-icon.swift
"$tmp/make-icon" "$tmp/AppIcon.iconset"
iconutil -c icns "$tmp/AppIcon.iconset" -o Resources/AppIcon.icns
cp "$tmp/AppIcon.iconset/icon_512x512@2x.png" build/icon-preview.png 2>/dev/null || { mkdir -p build; cp "$tmp/AppIcon.iconset/icon_512x512@2x.png" build/icon-preview.png; }
echo "Wrote Resources/AppIcon.icns (preview: build/icon-preview.png)"
