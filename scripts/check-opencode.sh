#!/bin/bash
# Focused OpenCode checks: model normalization, stealth codenames, pricing, the SQLite scanner
# and saved-entry migration. Compiles only the files the scanner needs, so it can run while
# other sources are being edited.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh
mkdir -p build/cache
swiftc -whole-module-optimization -Onone -sdk "$SDK" -module-cache-path build/cache \
    -o build/check-opencode \
    Sources/Nommeter/Models.swift \
    Sources/Nommeter/Pricing.swift \
    Sources/Nommeter/OpenCodeScanner.swift \
    Sources/Nommeter/LogReading.swift \
    Sources/Shared/AppLanguage.swift \
    Sources/Shared/AppCalendar.swift \
    Tests/OpenCode/main.swift
build/check-opencode
