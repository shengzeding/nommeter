# Privacy

Nommeter has no user accounts, no analytics, no crash reporting, and no backend server. The macOS App Sandbox restricts the main app and its widgets according to `Resources/Nommeter.entitlements` and `Resources/NommeterWidgets.entitlements`. The optional Claude Code plugin and Antigravity helper run separately.

## What it reads

Nommeter reads usage from the following locations. The two writable settings and request subfolders are listed under **What it writes**.

- `~/.codex/sessions/` and `~/.codex/archived_sessions/` (Codex logs in `.jsonl` and `.jsonl.zst` format, decompressed in memory)
- `~/.claude/projects/` (Claude Code transcripts)
- `~/.claude/nommeter/` (quota snapshots written by the Claude plugin)
- `~/.workbuddy-ai/projects/` (WorkBuddy session logs)
- `~/.local/share/opencode/` (OpenCode's local SQLite database)
- `~/.copilot/session-state/` (GitHub Copilot CLI session logs)
- `~/.qwen/projects/` (Qwen Code chat logs; only `chats/` and `chats/archive/` JSONL files are opened)
- `~/.qwen/usage/` (monthly `token-usage-YYYY-MM.jsonl` usage logs for automatic memory extraction)
- `~/.gemini/tmp/` (Gemini CLI JSONL chats only, including subagents)
- `~/.dsh/sessions/` (DeepSeek Harness session logs, plain or Zstandard-compressed JSONL)
- `~/.kimi/sessions/` and `~/.kimi-code/sessions/` (Kimi CLI `wire.jsonl` logs)
- `~/.gemini/antigravity/brain/`, `~/.gemini/antigravity-cli/brain/`, `~/.gemini/antigravity-ide/brain/` (Antigravity session transcripts)
- `~/.gemini/nommeter/` (optional Antigravity quota snapshots written by `antigravity-companion`)
- Any extra Codex, Claude, OpenCode, Copilot CLI, Kimi CLI or Antigravity folders you explicitly add in **Dashboard → Accounts** (stored as read-only security-scoped bookmarks)

The file picker also grants access to the files you select for backup, restore and export.

Nommeter never reads `~/.codex/auth.json`, `~/.claude/.credentials.json`, macOS Keychain items, browser cookies, or your source code.

### Fields decoded from logs

Although session logs contain conversations alongside usage metadata, Nommeter decodes only usage fields:

- **Codex & Claude Code**: model names, timestamps, token counts, response/turn IDs, plan names, reported quota limits, and account/organization IDs (hashed immediately into a 12-character one-way hex digest; raw IDs are never saved or displayed).
- **WorkBuddy**: session/response IDs, model name, timestamp, token counts, logged credit charges. Never decodes message text or reads WorkBuddy's database or sign-in files.
- **Antigravity**: only `transcript.jsonl` files under `.system_generated/logs/` (`PLANNER_RESPONSE` and `CHECKPOINT` compaction rows: timestamps, step index, model name, token counts) plus the optional numeric snapshot in `~/.gemini/nommeter/antigravity-limits.json`. Never decodes message text, thinking blocks, or tool calls, and never reads Antigravity's SQLite databases or connects to local services.
- **OpenCode**: read-only queries against its local SQLite database for response IDs, timestamps, model/provider IDs, and token counts. Never reads message text, tool output, prompts, or credentials.
- **Copilot CLI**: only `events.jsonl` (and legacy `<session>.jsonl`) files under `~/.copilot/session-state/` for `session.usage_record` and `session.shutdown` numeric fields (timestamps, model name, token counts, accounting/event IDs). Never decodes message text or tool output, and never reads `~/.copilot/data.db` or `~/.copilot/config.json`.
- **Qwen Code**: `type`, `uuid`, `sessionId`, `timestamp`, `model`, and numeric `usageMetadata` token counts on assistant lines. For automatic memory extraction it reads the request ID, source, timestamp, model, and token counts. Never decodes message text or reads Qwen settings or sign-in files.
- **Gemini CLI** uses message IDs, timestamps, model and token counts. It ignores chat content and does not query limits.
- **DeepSeek Harness** reads session IDs, timestamps, model, turn, step and token counts, retry and fork markers. It decompresses logs in memory and skips prompt and response content. It does not access Harness credentials or send data to Harness.
- **Kimi CLI**: turn and agent identifiers plus model names from `turn.prompt` and `turn.ended`, step numbers and numeric `step.end` token counts, turn-scoped `usage.record` rows (time, model, token counts) and legacy `StatusUpdate.token_usage` payloads (timestamp, message ID, token counts). Never decodes message text or reads Kimi config or credentials.

## What it writes

Inside its App Sandbox container (`~/Library/Containers/local.nommeter/`):

- `ledger.json`: per-reply usage records for the last 400 days (response ID, timestamp, account hash, model, token counts, logged WorkBuddy credits). Older replies without source logs roll up into daily totals per account and model according to **Settings → Data → Keep history**. Replies lacking a response ID are keyed by log file path (which may include your macOS username and project folder name).
- `quota-history.json`: recorded quota percentages (kept for 90 days).
- `scan-progress.json` (in `Library/Caches`): incremental scan state indexed by hashed log path, so restarts don't re-parse unchanged logs. Its cached state mirrors `ledger.json` keys, so rare replies lacking a response ID may still contain the log file path inside the cached state. Deleted by **Clear History** and rebuilt automatically if missing.
- Preferences: custom account names, account hashes, timer settings, and the latest focus session summary (overwritten when a new session starts).
- `prices.json`: created only if you edit custom prices.
- `Safety copies/` in the data folder holds a backup made before clearing one source. Copies expire after 30 days and are removed when Nommeter next checks the list. Clearing all history does not make a safety copy.
- If you enable optional price-table updates or version checks, Nommeter stores the downloaded price table in `prices-downloaded.json` and the latest release version and link in preferences.

Outside the container:

- `~/Library/Caches/local.nommeter.widgets/snapshot.json`: compact widget data (account names, quota percentages, reset/run-out estimates, 12-week daily token totals, active timer state, language, and widget preferences). The widget extension can read only this file and has no network or log access.
- `~/.claude/nommeter/settings/`: stores your chosen Claude limit collection mode for the plugin to read.
- `~/.gemini/nommeter/requests/`: contains the `refresh-request` timestamp and the `refresh-minutes` interval in minutes, two files the app writes when the optional Antigravity helper is installed (to ask for new limits and pass the chosen cooldown). The helper script itself lives in `~/.local/share/nommeter/` (plus the `nommeter-limits` `Stop` hook plugin under `~/.gemini/config/plugins/`), which the app cannot write.
- Saved report PNGs, CSV exports, and optional `.nommeter` backups, only in locations you explicitly choose. Backup files include a checksum, are unencrypted, may contain local file paths in record keys, and exclude chats and credentials. They are untouched by **Clear History**.

## What it sends

**By default: nothing.** Both optional online features in **Settings → Online features** start off and stay off unless you explicitly enable them:

| Feature | Endpoint | Frequency |
|---|---|---|
| Check for updates | `https://api.github.com/repos/<repository>/releases/latest` | On enable, then ~once daily |
| Auto-update price table | `https://raw.githubusercontent.com/<repository>/main/…/prices.json` | On enable, then ~once daily |

Both also run when you click **Check now**, and retry within an hour after a network failure. Requests send only `User-Agent: Nommeter/<version>`, an `Accept` header, and `Accept-Language: en`—no cookies, cache, account info, or usage data. As with any HTTPS request, GitHub sees your IP address.

Responses over 512 KB are dropped. Downloaded price tables are saved as `prices-downloaded.json` and removed if you disable auto-updates. Update checks never download or install binaries; they only open the GitHub release page when you click the notice.

**Offline source build (`./scripts/build-app.sh --offline`)**: omits `Sources/Community/` and the network entitlement completely, so macOS blocks every connection at the sandbox level. `scripts/check-offline.sh` also scans source code and binaries for networking APIs and fails the build if any are found.

## The Antigravity helper

The optional [companion installer](antigravity-companion/README.md) writes a LaunchAgent in `~/Library/LaunchAgents/`, installs the Stop hook, and configures the CLI status line in `~/.gemini/antigravity-cli/settings.json` unless a custom command is already set. The helper saves quota metadata in `~/.gemini/nommeter/antigravity-limits.json`. The app can request a refresh locally. The helper runs `agy usage --json` outside the app sandbox, so the official CLI may contact Google using its own sign-in even with the offline app. The Stop hook can request a refresh after a reply while the dashboard is closed.

## The Claude Code plugin

The `nommeter-limits` plugin runs inside Claude Code. It reads organization type and rate-limit tier from `~/.claude.json` (or `$CLAUDE_CONFIG_DIR/.claude.json` when configured) to label your plan. It saves limit percentages and reset times to `~/.claude/nommeter/claude-session-limits.json` (and `claude-limits.json` when periodic checks are on), keyed by session ID and transcript path so Nommeter can match accounts. Entries older than 8 days are pruned (capped at 100 sessions).

- **Local sessions only** (default): records limits Claude Code already receives, with zero extra network requests.
- **Sessions + 15-min checks**: asks Claude Code to query `https://api.anthropic.com/api/oauth/usage` every 15 minutes. Claude Code attaches its own sign-in; the plugin only receives an opaque handle and never sees a token. `scripts/check-mod.py` fails if the plugin references any other host or network call.

## Removing all data

1. Quit Nommeter and delete it from `~/Applications`.
2. Delete `~/Library/Containers/local.nommeter`, `~/Library/Caches/local.nommeter.widgets`, and `~/.claude/nommeter/`.
3. Uninstall the Claude plugin: `claude plugin uninstall nommeter-limits@nommeter-local`.
4. If installed, remove the Antigravity helper with `./antigravity-companion/uninstall.sh`.

### Remote Codex usage (experimental)

The optional exporter runs where the Codex logs are stored. Its JSON contains timestamps,
model names, token counts and response or deduplication identifiers. The package contains no
transcripts, paths or credentials. When invoked over SSH, the connection is made by the user's
SSH client. Nommeter opens the selected JSON locally and previews it before adding any entries.
