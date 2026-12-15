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
    -o build/check-dashboard "${ZSTD_FLAGS[@]}" "${files[@]}" Sources/Shared/*.swift Tests/Dashboard/main.swift
build/check-dashboard
