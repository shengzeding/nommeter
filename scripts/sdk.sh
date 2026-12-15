# Sourced by build-app.sh and make-icon.sh; sets $SDK and $compiler_ver.
# Pick the newest installed macOS SDK that this swiftc can read (a half-updated Command Line
# Tools install can ship an SDK built by a newer compiler than the one installed).
compiler_ver=$(swiftc --version 2>&1 | sed -nE 's/.*Apple Swift version ([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' | head -1)
SDK=""
platform=$(xcrun --show-sdk-platform-path 2>/dev/null || true)
# Keep each SDK path intact, including spaces and shell metacharacters. Compare
# SDK versions across both roots instead of sorting by the parent directory.
best=""
for root in "${platform:+$platform/Developer/SDKs}" /Library/Developer/CommandLineTools/SDKs; do
    [ -n "$root" ] || continue
    for s in "$root"/MacOSX[0-9]*.sdk; do
        [ -d "$s" ] || continue
        iface=""
        for candidate in "$s"/usr/lib/swift/Swift.swiftmodule/*-apple-macos.swiftinterface; do
            if [ -r "$candidate" ]; then iface=$candidate; break; fi
        done
        [ -n "$iface" ] || continue
        sdk_ver=$(sed -nE 's/.*swift-compiler-version: Apple Swift version ([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' "$iface" | head -1)
        [ -n "$sdk_ver" ] || continue
        [ "$(printf '%s\n%s\n' "$sdk_ver" "$compiler_ver" | sort -V | tail -1)" = "$compiler_ver" ] || continue
        version=${s##*/MacOSX}
        version=${version%.sdk}
        if [ -z "$best" ] || [ "$(printf '%s\n%s\n' "$version" "$best" | sort -V | tail -1)" != "$best" ]; then
            best=$version
            SDK=$s
        fi
    done
done
[ -n "$SDK" ] || SDK=$(xcrun --show-sdk-path)
echo "swiftc $compiler_ver, SDK $(basename "$SDK")"
