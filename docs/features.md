# Dashboard, Statistics, Themes & Widgets

## Menu panel & Dashboard

Click the menu bar icon for quick access to live limits, your focus timer, and today's summary. Click **Dashboard** in the footer (or open the app from Finder/Dock) for the full window:

- **Overview**: Live limits across accounts, Today & This Week totals, 30-day stacked daily bar chart, hourly cost breakdown, and per-model usage.
- **Statistics**: Deep historical analytics through yesterday (7-day, 30-day, and all-time ranges, filterable by provider, in either API-equivalent cost or token-only mode):
  - Summary KPIs (total cost or tokens, active days, average per active day, current & longest streaks, and period-over-period delta)
  - Daily cost trend with Theil–Sen trend line and 7-day moving average
  - Active hours heatmap (active share and replies per hour by weekday)
  - Cache efficiency, model mix, cost by weekday (median & middle 50%), cost concentration (top 10% replies), cost change breakdown waterfall, and 5-hour quota burn/cycle history
- **Reports**: Shareable **Weekly**, **Monthly**, and **Yearly** PNG exports in either **Biscuit Shop** or **Classic** style.
- **Style & layout**: Customize themes, tablecloths, quota meters, and menu panel module order.
- **Accounts** & **Settings**: Manage sources, custom folders, pricing, notifications, backups, and optional online features.

Keyboard shortcuts in the Dashboard: `⌘[` to go back, `⌘,` for Settings.

## Themes, tablecloths & meters

Open **Dashboard → Style & layout** (or **… → Customize panel…** in the menu panel):

- **Biscuit Shop**: Warm bakery aesthetic featuring Nom the shopkeeper, biscuit-tin meters, seven solid colors, plus gingham, sage plaid, and blue stripe tablecloths.
- **Classic**: Native macOS styling with System, Oat, Mint, Mist blue, and Lilac backgrounds in light and dark modes.
- **More themes & Customize look**: Mix any panel theme with any of the 10 quota meters (**Classic bars**, **Bear Biscuits**, **Butter Biscuit Bag**, **Box Kitten**, **Jewel Dial**, **Greenhouse**, **Lunar Port**, **Studio VU**, **Dot Matrix**, **Mountain Railway**).
- **Hide costs**: Prefer tracking tokens without dollar estimates? Turn on **Settings → General → Hide costs** to switch the panel, charts, receipts, reports, and CSV exports to token-focused mode.

## Focus timer

Nommeter includes a lightweight floating focus timer designed to pair with coding sessions without turning into a task manager:

- Appears as **Focus oven** in Biscuit Shop (and other bakery themes) and **Pomodoro** in Classic.
- Shares one live timer across the menu panel, floating window, Dashboard, and widgets—closing the window or switching themes never interrupts an active session.
- Configure default duration (1–90 minutes, default 25), chime sound, and notifications in **Settings → Focus**.
- When a session finishes, Nommeter summarizes the replies, tokens, and estimated API-equivalent cost from that focus block.

## Desktop widgets

Add widgets from macOS **Edit Widgets → Nommeter**:

| Widget | Sizes | What it shows |
|---|---|---|
| **Quota** | Medium | Live 5-hour and weekly limits across Codex, Claude, and Antigravity |
| **Activity** | Small | 12-week daily activity heatmap |
| **Double-decker Biscuit Tin** | Small | Biscuit-tin 5-hour & weekly quota display for your menu bar account |
| **Pomodoro** | Small | Classic focus dial with remaining and finish time |
| **Focus oven** | Small | Bakery oven timer |
| **Biscuit Shop Combo** | Medium, Large | Oven and biscuit tin (Large adds 12-week activity and token totals) |

Clicking any widget jumps straight to the focus timer, account details, active hours, or today's overview. The widget extension only reads a compact local snapshot (`~/Library/Caches/local.nommeter.widgets/snapshot.json`) and has no network or log access.
