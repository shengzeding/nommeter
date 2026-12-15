# nommeter-limits

A lightweight Claude Code plugin that writes numerical quota snapshots to `~/.claude/nommeter/` for Nommeter.

- **Local sessions**: Saves 5-hour and weekly limits to `claude-session-limits.json`, indexed by session transcript path so Nommeter can match accounts and plans. Reads only `oauthAccount.organizationType` and rate-limit tier from `.claude.json` to label the plan (Pro, Max 5x, Max 20x, Team, Enterprise)—never your name, email, or ID.
- **Optional 15-minute checks**: Writes `claude-limits.json` only when `settings/collection-mode` contains `session-and-poll` (configured in **Dashboard → Accounts → Claude**). Claude Code attaches its own authentication; the plugin only passes an opaque authorization handle.
- **Heartbeat & atomic writes**: Both files are written atomically. While a session is active, the plugin updates `checkedAt` every 1–2 minutes so Nommeter can warn if the plugin stops reporting.

Because Claude Code's plugin API is early access and can change between releases, run `./scripts/check-mod.py` after updating Claude Code. It validates and type-checks the plugin against your installed Claude Code, verifies it only contacts Anthropic's usage endpoint, and exits with status 1 if compatibility breaks.
