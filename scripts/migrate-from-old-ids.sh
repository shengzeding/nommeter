#!/bin/bash
# One-time move from the old identifiers (local.aiusagemonitor, AIUsageMonitor, ai-usage-limits, ~/.claude/ai-usage,
# ~/.gemini/ai-usage) to Nommeter's. Only people who ran a pre-rename build need it; install.sh calls it and it
# does nothing when the old data is absent. Nothing old is deleted except the superseded plugin registration,
# LaunchAgent and login item; old containers stay for you to remove once everything looks right.
#   migrate-from-old-ids.sh stop    run BEFORE installing the new app: quits the old app, turns its login item off
#   migrate-from-old-ids.sh data    run AFTER the new app has been launched once and quit: copies data across
set -euo pipefail
OLD_ID="local.aiusagemonitor"; NEW_ID="local.nommeter"
OLD_BOX="$HOME/Library/Containers/$OLD_ID/Data/Library"
NEW_BOX="$HOME/Library/Containers/$NEW_ID/Data/Library"
APP="$HOME/Applications/Nommeter.app"

case "${1:-}" in
stop)
    if [ -x "$APP/Contents/MacOS/AIUsageMonitor" ]; then "$APP/Contents/MacOS/AIUsageMonitor" --login-item off || true; fi
    pkill -x AIUsageMonitor 2>/dev/null || true
    pkill -x AIUsageWidgets 2>/dev/null || true
    for _ in $(seq 50); do pgrep -x AIUsageMonitor >/dev/null || break; sleep 0.2; done
    if pgrep -x AIUsageMonitor >/dev/null; then echo "Old app is still quitting; try again." >&2; exit 1; fi
    ;;
data)
    if pgrep -x Nommeter >/dev/null; then echo "Quit Nommeter first." >&2; exit 1; fi
    if [ -d "$OLD_BOX/Application Support/AIUsageMonitor" ]; then
        [ -d "$NEW_BOX" ] || { echo "Open Nommeter once so macOS creates its container, quit it, then run this again." >&2; exit 1; }
        mkdir -p "$NEW_BOX/Application Support/Nommeter" "$NEW_BOX/Preferences"
        cp -Rp "$OLD_BOX/Application Support/AIUsageMonitor/." "$NEW_BOX/Application Support/Nommeter/"
        if [ -f "$OLD_BOX/Preferences/$OLD_ID.plist" ]; then cp -p "$OLD_BOX/Preferences/$OLD_ID.plist" "$NEW_BOX/Preferences/$NEW_ID.plist"; fi
        killall cfprefsd 2>/dev/null || true
        echo "Copied history and settings from the old container."
    fi
    # Folders shared with the Claude plugin and the Antigravity helper.
    for pair in ".claude/ai-usage:.claude/nommeter" ".gemini/ai-usage:.gemini/nommeter"; do
        old="$HOME/${pair%%:*}"; new="$HOME/${pair##*:}"
        if [ -d "$old" ]; then mkdir -p "$new"; cp -Rn "$old/." "$new/"; fi
    done
    # Antigravity helper: drop the old LaunchAgent; install.sh in antigravity-companion/ sets up the new one.
    old_label="$OLD_ID.antigravity-limits"
    launchctl bootout "gui/$(id -u)/$old_label" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/$old_label.plist"
    # Claude plugin: swap the old registration for the new one.
    if command -v claude >/dev/null; then
        claude plugin uninstall ai-usage-limits@ai-usage-local >/dev/null 2>&1 || true
        claude plugin marketplace remove ai-usage-local >/dev/null 2>&1 || true
    fi
    ;;
*) echo "usage: $0 stop|data" >&2; exit 2 ;;
esac
