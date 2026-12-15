# antigravity-companion

Writes numerical Antigravity quota snapshots to `~/.gemini/nommeter/antigravity-limits.json` for Nommeter using only the official `agy` CLI.

- **Keeps Nommeter offline**: The offline app stays sandboxed with no network access. The separate helper uses the signed-in CLI, which can contact Google. Within the helper’s data directory, Nommeter reads `~/.gemini/nommeter/antigravity-limits.json` and can write only inside `~/.gemini/nommeter/requests/`, where it writes a timestamp to `refresh-request` and the selected interval to `refresh-minutes`. The helper script itself lives in `~/.local/share/nommeter/`, which the app cannot write, so the app can never change code that runs outside its sandbox.
- **Three official channels**:
  - **`Stop` hook plugin (`nommeter-limits`)**: installed in `~/.gemini/config/plugins/`. Antigravity 2.0 (desktop), the IDE and the CLI all load it. After a reply, the hook writes a request if the snapshot is missing or the chosen interval has elapsed. It never runs `agy` itself and always lets Antigravity continue.
  - **`statusline` hook**: Configures `~/.gemini/antigravity-cli/settings.json` (`"stack_with_default": true`) to record quota buckets and `plan_tier` while you use `agy` in the terminal.
  - **On-demand refresh** uses `~/Library/LaunchAgents/local.nommeter.antigravity-limits.plist`. The agent watches `requests/refresh-request` without a timer. Opening the menu or dashboard can request a refresh when data is missing or old. The Stop hook can also request one after a reply. Choose 5, 15, 30 or 60 minutes in **Accounts → Antigravity** (default 15). The agent runs `agy usage --json` for a new request subject to a one-minute cooldown.
- **Privacy**: Quota snapshots contain check and observation times, source, model-group names, window durations (5h / weekly), percentages, reset timestamps, and optional plan tier. Never writes emails, credentials, or conversation text.

## Install

Requires the official Antigravity CLI (`agy` v1.5.22+):

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
./antigravity-companion/install.sh
```

To refresh manually at any time:

```bash
~/.local/share/nommeter/antigravity-limits.py refresh
```

## Uninstall

```bash
./antigravity-companion/uninstall.sh
```
