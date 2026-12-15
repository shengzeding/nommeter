#!/bin/bash
# Checks that a built app can't reach the network. Run on the offline build (build-app.sh does this itself):
#   ./scripts/check-offline.sh "build/Nommeter.app"
# 1. The guarantee: the app and its widget run in the App Sandbox and have no network entitlement,
#    so macOS refuses every connection they try.
# 2. A second, best-effort check: neither executable refers to common networking APIs or links a
#    networking framework. Some APIs that can reach the network (Data(contentsOf:) with a web URL, say)
#    look the same as local file reads, so this part can't be complete; part 1 is what holds.
set -euo pipefail

APP="${1:?usage: $0 path/to/App.app}"
WIDGET="$APP/Contents/PlugIns/Nommeter Widgets.appex"
failed=0
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

entitlement() {  # entitlement <plist> <key>: prints the value, or nothing when the key is absent
    /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

for bundle in "$APP" "$WIDGET"; do
    name=$(basename "$bundle")
    [ -d "$bundle" ] || { echo "error: $bundle not found" >&2; exit 1; }
    plist="$scratch/$name.entitlements.plist"
    if ! codesign -d --entitlements :- "$bundle" > "$plist" 2>/dev/null; then
        echo "error: can't read the code signature of $name" >&2; exit 1
    fi
    if [ "$(entitlement "$plist" com.apple.security.app-sandbox)" != "true" ]; then
        echo "error: $name is not sandboxed" >&2; failed=1
    fi
    if grep -q "com.apple.security.network" "$plist"; then
        echo "error: $name has a network entitlement" >&2; failed=1
    fi

    executable=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$bundle/Contents/Info.plist")
    binary="$bundle/Contents/MacOS/$executable"
    [ -f "$binary" ] || { echo "error: $binary not found" >&2; exit 1; }
    symbols=$(nm -u "$binary")
    libraries=$(otool -L "$binary")
    found=$(grep -E 'URLSession|NSURLConnection|NSURLDownload|URLRequest|NSURLRequest|NSStream|getStreamsToHost|NetService|AsyncImage|nw_connection|nw_endpoint|nw_listener|nw_path_monitor|CFSocket|CFStream|CFHTTP|CFHost|WKWebView|_socket$|_connect$|_getaddrinfo$|_sendto$' <<<"$symbols" || true)
    if [ -n "$found" ]; then
        echo "error: $executable uses networking APIs:" >&2
        sed 's/^/  /' <<<"$found" >&2
        failed=1
    fi
    frameworks=$(grep -E '/(Network|WebKit|CFNetwork)\.framework/' <<<"$libraries" || true)
    if [ -n "$frameworks" ]; then
        echo "error: $executable links a networking framework:" >&2
        sed 's/^/  /' <<<"$frameworks" >&2
        failed=1
    fi
done

if [ "$failed" = 1 ]; then
    exit 1
fi
echo "Offline check passed: sandboxed, no network entitlement, no networking APIs found."
