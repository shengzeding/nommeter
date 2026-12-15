# Pricing, History, Backups & Remote Codex

## Pricing

Nommeter estimates API-equivalent costs using public standard-tier pricing (USD per million tokens). This reflects what the same tokens would cost via API, not your flat subscription fee.

- **Built-in table**: Ships in [`Resources/prices.json`](../Resources/prices.json). Model names act as prefixes, so one entry covers dated or `[1m]` variants.
- **Custom overrides**: In **Settings → Pricing**, choose **Edit…** on any model or **Add price…** for a new one. Leave unknown cache-read rates blank and enter `0` for free reads. Saving updates both historical and future estimates; **Remove override…** restores the built-in rate.
- **Unpriced models**: Flagged clearly in the UI and excluded from dollar totals instead of guessed.
- **Advanced editing**: Click **Show custom JSON file…** to edit `prices.json` directly. Supported fields:
  - Required: `input`, `cacheRead`, `output`
  - Optional: `cacheWrite5m`, `cacheWrite1h`, `fastMultiplier`, `longContextAbove`, `longContextInputMultiplier`, `longContextOutputMultiplier`, `bands`
- **Validation**: Run `./scripts/check-prices.py` to validate price files and check for unpriced models in your local logs.
- **Optional auto-updates**: In **Settings → Online features**, you can enable daily price-table sync from GitHub (off by default). Turning it off reverts immediately to the bundled table.

## History & retention

Coding tools prune or archive older session logs over time. To keep your long-term statistics intact:

- Nommeter maintains a local ledger (`ledger.json`) of per-reply usage records for the last **400 days**.
- Older entries whose source logs are gone roll up into daily totals per account and model, retained according to **Settings → Data → Keep history** (`400 days`, `2 years`, `5 years`, or `forever`; `forever` by default).
- Quota percentages are stored in `quota-history.json` for **90 days**.

## Backups, clearing & CSV export

All data controls live under **Settings → Data**:

- **Save backup…**: Exports a standalone `.nommeter` file (up to 512 MB) containing usage history, quota samples, and hashed account ordering—no chats, credentials, display names, settings, or custom prices. Keep the file private: it is unencrypted and rare record keys lacking a response ID may include local file paths.
- **Restore backup…**: Previews the date range and missing records before merging. Existing local records take priority, and retention limits still apply. Import cancels automatically if account ordering conflicts or daily totals partially overlap existing replies.
- **Clear one source**: Automatically saves a **30-day safety copy** before removing that source's saved usage and quota history. You can restore it anytime within 30 days.
- **Clear History…**: Removes saved usage, quota history, and scan progress for all sources without creating an automatic safety copy—save a backup first if you might need it. Both clearing actions leave original tool logs and exported backups untouched.
- **Export CSV**: Exports daily rows per provider, account, and model for spreadsheets (cannot be used to restore history). Hidden model names are blank; enabling **Settings → General → Hide costs** removes cost columns. Otherwise, `estimated_cost_usd` includes only priced usage and `unpriced_tokens` counts tokens with incomplete pricing.
- **Migrating from CodexBar**: Quit Nommeter first, then run `python3 scripts/import-codexbar-history.py` (optionally `--account <name>`) to import cached Codex counts into the ledger.

## Remote Codex usage (experimental)

Import Codex usage from a remote Linux/macOS machine over SSH without giving Nommeter network access to that host:

1. In **Settings → Data → Remote usage (Experimental)**, enter an SSH host alias from `~/.ssh/config` and copy the generated export command.
2. Run the command in Terminal on your Mac. The exported JSON is saved to `~/Nommeter Exports/`.
3. Back in Nommeter, open **Remote usage (Experimental)** and select the JSON file to preview missing, duplicate, conflicting, and unreadable records before importing.

From a source checkout, you can also run the exporter directly:

```sh
(umask 077; ssh my-host python3 - < scripts/export-codex-usage.py > remote-usage.json)
```

- Defaults to remote `CODEX_HOME` or `~/.codex`; pass `python3 - --codex-home /path/to/codex` to override.
- Compressed `.jsonl.zst` logs require `zstd` on the remote host.
- The JSON contains only usage metadata and response/deduplication IDs (no transcripts, paths, or credentials).
- Imported records appear under **Remote Codex (unassigned)**. Preview and import work completely offline.
