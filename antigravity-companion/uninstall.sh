#!/bin/bash
# Removes the Antigravity companion LaunchAgent, plugin, statusLine hook (if ours) and snapshot directory.
set -euo pipefail

AGENT_LABEL="local.nommeter.antigravity-limits"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
TARGET_DIR="$HOME/.gemini/nommeter"
SCRIPT_DIR="$HOME/.local/share/nommeter"
SCRIPT="$SCRIPT_DIR/antigravity-limits.py"
OLD_SCRIPT="$TARGET_DIR/antigravity-limits.py"
SETTINGS="$HOME/.gemini/antigravity-cli/settings.json"

launchctl bootout "gui/$(id -u)/$AGENT_LABEL" 2>/dev/null || true
rm -f "$AGENT_PLIST"

if [ -f "$SETTINGS" ]; then
    python3 - "$SETTINGS" "$SCRIPT" "$OLD_SCRIPT" <<'PY'
import json, os, shlex, sys
settings_path, script_path, old_script = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(settings_path, "r", encoding="utf-8") as f:
        data = json.load(f)
except (OSError, ValueError):
    sys.exit(0)
if isinstance(data, dict) and isinstance(data.get("statusLine"), dict):
    if data["statusLine"].get("command") in (f"{shlex.quote(script_path)} statusline", f"{script_path} statusline", f"{old_script} statusline"):
        del data["statusLine"]
        tmp = settings_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
            f.write("\n")
        os.replace(tmp, settings_path)
        print(f"Removed statusLine from {settings_path}")
PY
fi

rm -rf "$HOME/.gemini/config/plugins/nommeter-limits"
rm -rf "$TARGET_DIR"
rm -f "$SCRIPT"
rmdir "$SCRIPT_DIR" 2>/dev/null || true
echo "Uninstalled Antigravity companion helper."
