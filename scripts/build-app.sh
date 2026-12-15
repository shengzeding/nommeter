#!/bin/bash
# Builds the app from source and signs it locally (ad hoc) with the sandbox entitlements.
#   ./scripts/build-app.sh             default build: "build/Nommeter.app" (opt-in GitHub updates & price sync, off by default)
#   ./scripts/build-app.sh --offline   offline build: "build/Nommeter.app" (no network entitlement and no network code)
# Network code may only live in Sources/Community, which the --offline build never compiles.
set -euo pipefail
cd "$(dirname "$0")/.."

OFFLINE=0
case "${1:-}" in
    "") ;;
    --offline) OFFLINE=1 ;;
    *) echo "usage: $0 [--offline]" >&2; exit 2 ;;
esac

# Guard: network code may only live in Sources/Community, which the offline build never compiles.
# This is a best-effort early warning; check-offline.sh's sandbox and entitlement checks are the guarantee.
if grep -nE 'URLSession|URLRequest|NWConnection|NWPathMonitor|CFStream|CFSocket|socket\(|WKWebView|NSStream|getStreamsToHost|NetService|AsyncImage' \
        Sources/Nommeter/*.swift Sources/NommeterWidgets/*.swift Sources/Shared/*.swift; then
    echo "error: networking code found outside Sources/Community/" >&2
    exit 1
fi

# The price table ships as data; a broken one would leave every cost out.
if ! python3 scripts/check-prices.py --table-only > /dev/null; then
    python3 scripts/check-prices.py --table-only >&2
    echo "error: Resources/prices.json can't be used" >&2
    exit 1
fi

source scripts/sdk.sh
source scripts/zstd.sh

NAME="Nommeter"
EXECUTABLE="Nommeter"
BUNDLE_ID="local.nommeter"
URL_SCHEME="nommeter"
if [ "$OFFLINE" = 1 ]; then
    OUT="build/offline"
    FLAGS=()
    APP_SOURCES=()
else
    OUT="build/app"
    FLAGS=(-D ONLINE)
    APP_SOURCES=(Sources/Community/*.swift)
fi

# Plain swiftc (SwiftPM isn't required; Package.swift is there for opening the offline build in Xcode).
mkdir -p "$OUT/cache"
TARGET="$(uname -m)-apple-macosx14.0"
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} -module-name Nommeter -sdk "$SDK" -target "$TARGET" -module-cache-path "$OUT/cache" \
    -o "$OUT/Nommeter" "${ZSTD_FLAGS[@]}" Sources/Nommeter/*.swift Sources/Shared/*.swift ${APP_SOURCES[@]+"${APP_SOURCES[@]}"}
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} -parse-as-library -application-extension -module-name NommeterWidgets -sdk "$SDK" -target "$TARGET" -module-cache-path "$OUT/cache" \
    -Xlinker -e -Xlinker _NSExtensionMain -framework Foundation \
    -o "$OUT/NommeterWidgets" Sources/NommeterWidgets/*.swift Sources/Shared/*.swift

APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
# Its own executable name keeps `pkill -x Nommeter` (install.sh) from stopping the community build.
cp "$OUT/Nommeter" "$APP/Contents/MacOS/$EXECUTABLE"
mkdir -p "$APP/Contents/Resources"
cp Resources/OvenBell.wav Resources/{FocusOven,ShopkeeperPerched,ShopkeeperTray,ShopkeeperStamp,ShopkeeperStanding,ButterBag,BoxKitten}.webp "$APP/Contents/Resources/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Zstandard-LICENSE.txt "$APP/Contents/Resources/"
cp Resources/prices.json "$APP/Contents/Resources/prices.json"
cp scripts/export-codex-usage.py "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/antigravity-companion/plugin"
cp antigravity-companion/install.sh antigravity-companion/uninstall.sh antigravity-companion/antigravity-limits.py "$APP/Contents/Resources/antigravity-companion/"
cp antigravity-companion/plugin/plugin.json "$APP/Contents/Resources/antigravity-companion/plugin/"
chmod +x "$APP/Contents/Resources/antigravity-companion/install.sh" "$APP/Contents/Resources/antigravity-companion/uninstall.sh" "$APP/Contents/Resources/antigravity-companion/antigravity-limits.py"
WIDGET="$APP/Contents/PlugIns/Nommeter Widgets.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp "$OUT/NommeterWidgets" "$WIDGET/Contents/MacOS/NommeterWidgets"
mkdir -p "$WIDGET/Contents/Resources"
cp -R Resources/*.lproj "$WIDGET/Contents/Resources/"
cp Resources/{FocusOven,ShopkeeperPerched,ButterBag}.webp "$WIDGET/Contents/Resources/"

# Info.plist and entitlements come from Resources/; the default build adds the network entitlement
# and repository coordinates for opt-in GitHub update and price-table checks.
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/WidgetInfo.plist "$WIDGET/Contents/Info.plist"
ENTITLEMENTS="$OUT/Nommeter.entitlements"
WIDGET_ENTITLEMENTS="$OUT/NommeterWidgets.entitlements"
cp Resources/Nommeter.entitlements "$ENTITLEMENTS"
cp Resources/NommeterWidgets.entitlements "$WIDGET_ENTITLEMENTS"
plist() { /usr/libexec/PlistBuddy "$@" >/dev/null; }
# The project's repository (owner/name), linked from Settings → About and used by opt-in online features.
# Set NOMMETER_REPOSITORY="" to leave it unset; defaults to the upstream repository.
REPO="${NOMMETER_REPOSITORY-shengzeding/nommeter}"
if [ -n "$REPO" ]; then
    plist -c "Add :NommeterRepository string $REPO" "$APP/Contents/Info.plist"
fi
if [ "$OFFLINE" = 0 ]; then
    plist -c "Add :com.apple.security.network.client bool true" "$ENTITLEMENTS"
    if [ -n "$REPO" ]; then
        PRICES_PATH="${NOMMETER_PRICES_PATH:-Resources/prices.json}"
        plist -c "Add :NommeterPricesPath string $PRICES_PATH" "$APP/Contents/Info.plist"
    fi
fi

# Drop local symbols (about half of each binary). Imported symbols stay, so check-offline.sh still sees every API used.
strip -x "$APP/Contents/MacOS/$EXECUTABLE" "$WIDGET/Contents/MacOS/NommeterWidgets"
codesign --force --sign - --options runtime --entitlements "$WIDGET_ENTITLEMENTS" "$WIDGET"
codesign --force --sign - --options runtime --entitlements "$ENTITLEMENTS" "$APP"

echo "Built: $APP"
if [ "$OFFLINE" = 1 ]; then
    ./scripts/check-offline.sh "$APP"
fi
