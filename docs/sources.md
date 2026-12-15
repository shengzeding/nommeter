# Platforms & Data Sources

Nommeter reads local session logs already written to disk by your AI coding tools. It never reads account credentials, cookies, Keychain items, or conversation text.

## Primary platforms

### Codex
- **Plan limits**: 5-hour and weekly limits for every Codex account present in your local logs. Accounts are separated by session sign-in and default to their plan name (a second account on the same plan displays as `Plus 2`). Numbers reflect your last Codex reply.
- **Usage & cost**: Read from `~/.codex/sessions/` and `~/.codex/archived_sessions/` (`.jsonl` and Zstandard-compressed `.jsonl.zst`, decompressed in memory).
- **Setup**: Works out of the box.

### Claude Code
- **Usage & cost**: Read from local transcripts under `~/.claude/projects/`.
- **Plan limits**: Claude Code does not write plan limits to its transcript logs. Install the optional `nommeter-limits` plugin (`claude-mod/`) to record limits under `~/.claude/nommeter/`:
  ```bash
  claude plugin marketplace add shengzeding/nommeter
  claude plugin install nommeter-limits@nommeter-local
  ```
  Restart Claude Code, then choose a collection mode in **Dashboard → Accounts → Claude Code**:
  - **Local sessions only** *(default)*: Records limits Claude Code already receives with each reply. Makes zero extra network requests.
  - **Sessions + 15-min checks** *(optional)*: Has Claude Code query Anthropic's usage endpoint every 15 minutes while active, adding per-model weekly limits. Claude Code attaches its own authentication; the plugin only receives an opaque handle and never sees a token.
- Stale readings are flagged in the panel, menu bar, and widgets. If readings go stale after a Claude Code update, run `claude plugin update nommeter-limits@nommeter-local` and validate with `./scripts/check-mod.py`.
- *Not tracked*: Claude web/mobile chats outside Claude Code have no local logs, though they still count toward your plan limits.

### Antigravity
- **Usage & cost**: Read from `transcript.jsonl` files under `~/.gemini/antigravity*/brain/` (including context-compaction `CHECKPOINT` calls).
- **Plan limits**: Optional 5-hour and weekly model-group limits are read from `~/.gemini/nommeter/antigravity-limits.json`, kept fresh on demand by [antigravity-companion](../antigravity-companion/) via the official `agy` CLI (`Stop` hook plugin across Desktop, IDE, and CLI + `statusLine` + `WatchPaths` LaunchAgent).
- Supports alerts, 90-day quota history, widgets, and menu bar icons in **Dashboard → Accounts → Antigravity** (single account only).
- By default, the menu panel shows the `Gemini` model group (`Claude & GPT` is hidden in the menu panel but visible in Overview); toggle per-group menu visibility in **Accounts → Antigravity → Model groups**.

## Preview sources

Enable or inspect additional local CLI sources in **Dashboard → Accounts → More sources**. You can add any source to the main Accounts sidebar, or disable **Count usage and cost** to exclude it from totals without deleting saved history.

- **OpenCode**: Reads usage metadata from `~/.local/share/opencode/opencode.db` (SQLite, read-only). Codenames are hidden by default (toggleable in **Accounts → OpenCode**); unidentified models stay hidden and receive no price. Never reads message text or tool output.
- **Copilot CLI**: Reads `events.jsonl` and legacy session logs under `~/.copilot/session-state/`. No plan limits. Never reads `~/.copilot/data.db` or `~/.copilot/config.json`.
- **Gemini CLI**: Reads local JSONL chats and subagent messages under `~/.gemini/tmp/<project>/chats/`. Cached input is counted once and output includes thinking. No plan limits.
- **Qwen Code**: Reads replies from `~/.qwen/projects/*/chats/` and automatic memory extraction calls from `~/.qwen/usage/token-usage-YYYY-MM.jsonl`. Each recorded model response counts once without duplicating chat replies.
- **Kimi CLI**: Reads `wire.jsonl` under `~/.kimi/sessions/` and `~/.kimi-code/sessions/`. For mixed-model turns, Nommeter matches each usage record to its step by agent, turn, step number, and token counts.
- **DeepSeek Harness**: Reads session events from `~/.dsh/sessions/` (plain or Zstandard-compressed JSONL). Counts assistant usage and skips inherited history and background title generation without recorded usage. Custom `DSH_HOME` paths and plan limits are not supported.
- **WorkBuddy**: Reads per-model token totals and logged credits from `~/.workbuddy-ai/projects/`. Quota display is retired; check **WorkBuddy → Settings → Plan & Credits** for credit balance.

## Additional log folders

To include extra data locations (such as additional Codex homes or `CLAUDE_CONFIG_DIR` directories):

1. Open **Dashboard → Accounts** and select **Codex**, **Claude Code**, **Antigravity**, **OpenCode**, **Copilot CLI**, or **Kimi CLI** (or find it under **More sources**).
2. Add the folder that holds that tool's data.

Nommeter stores a read-only security-scoped bookmark and scans the selected folder alongside the default paths.
