#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
source scripts/zstd.sh
mkdir -p build/cache
files=()
for file in Sources/Nommeter/*.swift; do
    if [[ "$file" != Sources/Nommeter/main.swift ]]; then files+=("$file"); fi
done
swiftc -whole-module-optimization -Onone -sdk "$SDK" -module-cache-path build/cache \
    -o build/check-panel-layout "${ZSTD_FLAGS[@]}" "${files[@]}" Sources/Shared/*.swift Tests/PanelLayout/main.swift
build/check-panel-layout
