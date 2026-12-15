#!/bin/bash
# Run the release and price-update checks with synthetic responses and an isolated bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

# Verify an SDK path with spaces survives selection, and skip newer compiler interfaces.
(
    platform_path="$scratch/Test Xcode & Tools.app/Platforms/MacOSX.platform"
    sdks="$platform_path/Developer/SDKs"
    for v in 9 99 100; do
        folder="$sdks/MacOSX$v.sdk/usr/lib/swift/Swift.swiftmodule"
        mkdir -p "$folder"
        compiler=6.0
        if [ "$v" = 100 ]; then compiler=7.0; fi
        echo "// swift-compiler-version: Apple Swift version $compiler" > "$folder/test-apple-macos.swiftinterface"
    done
    xcrun() { [ "$1" = --show-sdk-platform-path ] && echo "$platform_path"; }
    swiftc() { echo "Apple Swift version 6.0"; }
    source scripts/sdk.sh
    [ "$SDK" = "$sdks/MacOSX99.sdk" ]
)
source scripts/sdk.sh
source scripts/zstd.sh
app="$scratch/Release Test.app/Contents"
mkdir -p "$app/MacOS" build/cache
cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ReleaseTest</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>CFBundleIdentifier</key><string>local.nommeter.release-test</string>
</dict></plist>
PLIST
files=()
for file in Sources/Nommeter/*.swift; do
    if [[ "$file" != Sources/Nommeter/main.swift ]]; then files+=("$file"); fi
done
swiftc -D ONLINE -whole-module-optimization -Onone -sdk "$SDK" -module-cache-path build/cache \
    -o "$app/MacOS/ReleaseTest" "${ZSTD_FLAGS[@]}" "${files[@]}" Sources/Shared/*.swift Sources/Community/*.swift Tests/Release/main.swift
"$app/MacOS/ReleaseTest" --unset
/usr/libexec/PlistBuddy -c "Add :NommeterRepository string example/nommeter" "$app/Info.plist"
"$app/MacOS/ReleaseTest"
