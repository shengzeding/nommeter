#!/bin/bash
# Installs the Antigravity companion helper for Nommeter:
#   1. Copies antigravity-limits.py to ~/.local/share/nommeter/ (outside anything Nommeter can write)
#   2. Adds a non-destructive statusLine entry to ~/.gemini/antigravity-cli/settings.json (stack_with_default: true)
#      unless you already configured a different custom statusLine
#   3. Installs an on-demand user LaunchAgent: it never runs on a timer. launchd starts it only when Nommeter
#      touches ~/.gemini/nommeter/requests/refresh-request (when you open the menu or Dashboard and the numbers are over
#      15 minutes old); it then runs `agy usage --json` once
#   4. Installs the "nommeter-limits" Antigravity plugin (a `Stop` hook) into ~/.gemini/config/plugins/. Antigravity 2.0,
#      the IDE and the CLI all load it; when a reply ends it only touches the request file if the numbers are old
#   5. Runs one immediate refresh so Nommeter shows your current limits right away
set -euo pipefail
cd "$(dirname "$0")"

TARGET_DIR="$HOME/.gemini/nommeter"
REQUEST_DIR="$TARGET_DIR/requests"
# The helper runs outside Nommeter's sandbox, so it lives where the app has no write access.
SCRIPT_DIR="$HOME/.local/share/nommeter"
SCRIPT="$SCRIPT_DIR/antigravity-limits.py"
OLD_SCRIPT="$TARGET_DIR/antigravity-limits.py"
CLI_DIR="$HOME/.gemini/antigravity-cli"
SETTINGS="$CLI_DIR/settings.json"
AGENT_DIR="$HOME/Library/LaunchAgents"
AGENT_LABEL="local.nommeter.antigravity-limits"
AGENT_PLIST="$AGENT_DIR/$AGENT_LABEL.plist"
PLUGIN_DIR="$HOME/.gemini/config/plugins/nommeter-limits"

mkdir -p "$TARGET_DIR" "$REQUEST_DIR" "$SCRIPT_DIR" "$CLI_DIR" "$AGENT_DIR"
if [[ -L "$TARGET_DIR" || -L "$REQUEST_DIR" ]]; then echo "Refusing a linked request folder" >&2; exit 1; fi
chmod 700 "$TARGET_DIR" "$REQUEST_DIR" "$SCRIPT_DIR"
cp antigravity-limits.py "$SCRIPT"
chmod 700 "$SCRIPT"
# Earlier versions kept the helper inside the folder the app can write; remove that copy.
rm -f "$OLD_SCRIPT" "$TARGET_DIR/refresh-request"

# The Antigravity plugin: a Stop hook that never runs agy itself.
mkdir -p "$PLUGIN_DIR"
chmod 700 "$PLUGIN_DIR"
cp plugin/plugin.json "$PLUGIN_DIR/plugin.json"
python3 - "$PLUGIN_DIR/hooks.json" "$SCRIPT" <<'PYTHON'
import json, shlex, sys
hook = {"type": "command", "command": "/usr/bin/python3 " + shlex.quote(sys.argv[2]) + " hook-stop", "timeout": 5}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump({"nommeter-limits": {"Stop": [hook]}}, f, indent=2)
PYTHON
chmod 600 "$PLUGIN_DIR/plugin.json" "$PLUGIN_DIR/hooks.json"
AGY="$HOME/.local/bin/agy"
[ -x "$AGY" ] || AGY="$(command -v agy || true)"
if [ -n "$AGY" ] && [ -x "$AGY" ]; then
    "$AGY" plugin validate "$PLUGIN_DIR" || echo "Warning: agy could not validate the plugin; check $PLUGIN_DIR" >&2
else
    echo "agy not found: the plugin is installed but not validated." >&2
fi

python3 - "$SETTINGS" "$SCRIPT" "$OLD_SCRIPT" <<'PY'
import json, os, shlex, sys
settings_path, script_path, old_script = sys.argv[1], sys.argv[2], sys.argv[3]
data = {}
if os.path.isfile(settings_path):
    try:
        with open(settings_path, "r", encoding="utf-8") as f:
            loaded = json.load(f)
        if isinstance(loaded, dict):
            data = loaded
    except (OSError, ValueError):
        print(f"Skipping {settings_path}: invalid JSON", file=sys.stderr)
        sys.exit(0)
existing = data.get("statusLine")
cmd = f"{shlex.quote(script_path)} statusline"
if isinstance(existing, dict) and existing.get("command") and existing.get("command") not in (cmd, f"{script_path} statusline", f"{old_script} statusline"):
    print(f"Kept existing custom statusLine in {settings_path}")
else:
    data["statusLine"] = {
        "type": "command",
        "command": cmd,
        "stack_with_default": True,
        "enabled": True,
    }
    tmp = settings_path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(tmp, settings_path)
    print(f"Configured agy statusLine in {settings_path}")
PY

python3 - "$AGENT_PLIST" "$AGENT_LABEL" "$SCRIPT" "$REQUEST_DIR" <<'PYTHON'
import os, plistlib, sys
path, label, script, requests = sys.argv[1:]
with open(path, "wb") as f:
    plistlib.dump({
        "Label": label,
        "ProgramArguments": ["/usr/bin/python3", script, "refresh", "--requested"],
        "EnvironmentVariables": {"PATH": os.path.expanduser("~/.local/bin") + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"},
        "WatchPaths": [os.path.join(requests, "refresh-request")],
        "ThrottleInterval": 60,
    }, f)
PYTHON

launchctl bootout "gui/$(id -u)/$AGENT_LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"

if /usr/bin/python3 "$SCRIPT" refresh; then
    echo "Updated: $TARGET_DIR/antigravity-limits.json"
else
    echo "Installed helper, but 'agy usage --json' did not return limits yet. Run 'agy' once to sign in, then re-run '$SCRIPT refresh'." >&2
fi
