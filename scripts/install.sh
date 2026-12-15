#!/bin/bash
# Builds the app, installs it to ~/Applications, restarts it, and turns on "Open at login".
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh "$@"
./scripts/migrate-from-old-ids.sh stop

DEST="$HOME/Applications/Nommeter.app"
# SIGTERM makes the app quit properly and save its history; wait for that before replacing it.
pkill -x Nommeter 2>/dev/null || true
for _ in $(seq 50); do pgrep -x Nommeter >/dev/null || break; sleep 0.2; done
if pgrep -x Nommeter >/dev/null; then
    echo "Nommeter is still saving or quitting. Installation stopped before replacing the app." >&2
    exit 1
fi
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
# The app used to be called "AI Usage", then "Kibble": remove those copies so only one is installed
# (same bundle ID, same data).
rm -rf "$HOME/Applications/AI Usage.app" "$HOME/Applications/Kibble.app"
cp -R "build/Nommeter.app" "$DEST"
# The widget extension keeps running the old build (even from a deleted copy) until it is stopped;
# WidgetKit starts the new one when a widget next needs it. After the copy, so none restarts from the old one.
pkill -f "$HOME/Applications/(Nommeter|Kibble|AI Usage)\.app/Contents/PlugIns/" 2>/dev/null || true
echo "Installed: $DEST"

if ! "$DEST/Contents/MacOS/Nommeter" --login-item on; then
    echo "Warning: could not enable Open at login (enable it in Settings → General)." >&2
fi
open "$DEST"
