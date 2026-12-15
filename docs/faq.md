# FAQ & Troubleshooting

## Claude Code limits aren't showing or look stale

Claude Code does not write plan limits into its local transcript logs, so Nommeter reads them from the optional `nommeter-limits` plugin (`claude-mod/`).

1. Install the plugin and restart Claude Code:
   ```bash
   claude plugin marketplace add shengzeding/nommeter
   claude plugin install nommeter-limits@nommeter-local
   ```
2. Choose a collection mode in **Dashboard → Accounts → Claude Code**:
   - **Local sessions only** *(default)*: Records limits Claude Code already receives with each reply. Makes zero extra network requests, though per-model weekly limits may not appear.
   - **Sessions + 15-min checks** *(optional)*: Has Claude Code query Anthropic's usage endpoint every 15 minutes while active, adding per-model weekly limits. Claude Code uses its own sign-in; the plugin never sees a token.
3. If readings stop updating after a Claude Code upgrade, update and validate the plugin:
   ```bash
   claude plugin update nommeter-limits@nommeter-local
   ./scripts/check-mod.py
   ```

## How do I set up Antigravity quota tracking?

Token and cost analytics work automatically from Antigravity's local transcripts (`~/.gemini/antigravity*/brain/`). For 5-hour and weekly quota limits, install the official `agy` CLI (v1.5.22+) and the companion helper:

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash
/Applications/Nommeter.app/Contents/Resources/antigravity-companion/install.sh
```

- **On-demand refresh**: There is no background polling timer. Nommeter requests a refresh via `~/.gemini/nommeter/requests/` when data is missing or older than your chosen interval (`5`, `15`, `30`, or `60` minutes in **Dashboard → Accounts → Antigravity**, default `15`), and the `Stop` hook can also request one after a reply.
- **Manual refresh**: Run `~/.local/share/nommeter/antigravity-limits.py refresh` anytime.
- **Menu panel model groups**: By default, the menu panel shows the `Gemini` group while keeping `Claude & GPT` visible in Dashboard Overview. Toggle either group in **Accounts → Antigravity → Model groups**.
- **Uninstall helper**: Run `./antigravity-companion/uninstall.sh`.

## Why do some models show as "Unpriced"?

Nommeter never guesses unknown model rates—unpriced models are flagged in the UI and excluded from dollar totals while their tokens are still counted.

- Open **Settings → Pricing** and click **Add price…** (or **Edit…** on an existing model) to set per-million-token rates in USD. Leave unknown cache-read rates blank, or enter `0` if cached reads are free.
- Saving updates both historical and future estimates; **Remove override…** restores the bundled rate.
- You can also enable optional daily price-table sync from GitHub in **Settings → Online features** (off by default).

## Can I hide dollar estimates and track tokens only?

Yes. Enable **Settings → General → Hide costs**. This switches the menu panel, Dashboard charts, Focus receipts, shareable PNG reports, and CSV exports to token-focused mode. Your pricing table stays intact if you turn costs back on later.

## How do backups, safety copies, and clearing history work?

All data controls live under **Settings → Data**:

- **Save backup… / Restore backup…**: Exports or restores a standalone `.nommeter` file (up to 512 MB) containing usage history, quota samples, and hashed account ordering—no chats, credentials, display names, or settings. Restoring previews the date range before merging, and existing local records take priority. Keep backup files private (they are unencrypted).
- **Clear one source**: Removes one provider's saved usage and quota history and automatically creates a **30-day safety copy** you can restore anytime within 30 days.
- **Clear History…**: Clears saved usage, quota history, and scan progress for all sources *without* an automatic safety copy—save a backup first if you might want it later. Neither clearing option deletes original tool logs or exported backups.
- **Export CSV**: Produces a spreadsheet-friendly daily summary (not restorable as a backup).

## How do I build a strictly offline binary with no network entitlement?

The default Nommeter release keeps both optional online features off until you enable them. If you prefer a binary with zero network capability enforced by the macOS App Sandbox, build from source with `--offline`:

```bash
./scripts/build-app.sh --offline
# Or build and install directly to ~/Applications:
./scripts/install.sh --offline
```

`--offline` omits `Sources/Community/`, compiles without `-D ONLINE`, omits `com.apple.security.network.client`, and runs `./scripts/check-offline.sh` to verify that neither `Nommeter.app` nor `Nommeter Widgets.appex` references networking APIs or entitlements.

## Why don't web or mobile chats appear in my token counts?

Nommeter only reads local logs stored on your Mac by supported CLI and desktop tools. Conversations in web or mobile apps (such as Claude web/mobile) do not write local transcripts, though they still count toward the plan limits reported by your provider.
