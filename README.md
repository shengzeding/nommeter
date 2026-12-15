<div align="center">
  <img src="Resources/ShopkeeperTray.webp" alt="Nom the shopkeeper" width="76" />
  <h1>Nommeter</h1>
  <p>Local-first AI plan limits, deep usage analytics, and a lightweight focus timer for macOS.</p>
  <p>
    <a href="https://github.com/shengzeding/nommeter/releases/latest/download/Nommeter-arm64.dmg"><strong>↓ Download for Mac (Apple silicon)</strong></a>
    · <a href="https://github.com/shengzeding/nommeter/releases/latest">Releases &amp; checksums</a>
    · <a href="docs/README.md">Docs</a>
    · <a href="PRIVACY.md">Privacy</a>
  </p>
</div>

<table align="center">
  <tr>
    <td align="center">
      <img src="docs/images/menu-biscuit-shop.png" alt="Nommeter Biscuit Shop menu panel" width="230" /><br />
      <sub><strong>Biscuit Shop</strong></sub>
    </td>
    <td align="center">
      <img src="docs/images/menu-classic.png" alt="Nommeter Classic menu panel" width="230" /><br />
      <sub><strong>Classic</strong></sub>
    </td>
  </tr>
</table>

<br />

## Deep Local Statistics

Track 7-day, 30-day, and all-time trends, active-hours heatmaps, cache efficiency, model mix, cost concentration, and 5-hour quota cycles—in API-equivalent cost or token-only mode—plus shareable weekly, monthly, and yearly PNG reports.

<p align="center">
  <img src="docs/images/statistics.png" alt="Nommeter Statistics bento showing 30-day summary, daily cost trend, active hours heatmap, model mix, cache efficiency, and 5-hour burn rate" width="820" />
</p>

<details>
  <summary>Preview a shareable Weekly report</summary>
  <p align="center">
    <br />
    <img src="docs/images/weekly-report.png" alt="Nommeter Biscuit Shop Weekly report poster" width="340" />
  </p>
</details>

## Interactive Meters & In-App Fitting Room

Handcrafted quota meters come alive when you poke them—mix 10 tablecloths, Classic light/dark looks, and 10 interactive meters live in **Dashboard → Style & layout**.

<p align="center">
  <img src="docs/images/meters-showcase.gif" alt="Interactive tap animations across handcrafted Nommeter quota meters" width="760" /><br />
  <sub>Interactive tap animations across handcrafted meters.</sub>
</p>

<p align="center">
  <img src="docs/images/fitting-room.gif" alt="Nommeter in-app Fitting Room switching tablecloths, quota meters, and live preview slider" width="760" /><br />
  <sub>Live in-app <strong>Style &amp; layout</strong> fitting room for tablecloths, meters, and quota previews.</sub>
</p>

## Lightweight Focus Oven & Desktop Widgets

Pair coding sessions with a floating **Focus oven** (or **Pomodoro** in Classic) that wraps each block with a receipt of replies, tokens, and estimated cost—alongside macOS desktop widgets for live limits, 12-week activity, and focus.

<p align="center">
  <img src="docs/images/oven-timelapse.gif" alt="Nommeter Focus oven baking timelapse ending with a focus summary receipt" width="420" />
</p>

## Supported Platforms

| Platform | Plan limits | Tokens &amp; cost | Setup |
|---|---|---|---|
| **Codex** | 5h &amp; weekly (per account) | Local session logs | Works out of the box |
| **Claude Code** | 5h &amp; weekly (per account) | Local transcripts | Optional [Claude plugin](#claude-limits-plugin) for limits |
| **Antigravity** | 5h &amp; weekly (per model group) | Local transcripts | Optional [Antigravity helper](antigravity-companion/) for limits |

> Preview support for additional local AI CLI tools is available in **Dashboard → Accounts → More sources**.

## Install on Mac

Open the [DMG](https://github.com/shengzeding/nommeter/releases/latest/download/Nommeter-arm64.dmg) and drag **Nommeter** to **Applications**. Intel Mac users can [build from source](#build-from-source).

### Claude limits plugin

Because Claude Code doesn't write plan limits to its logs, the small `nommeter-limits` plugin (`claude-mod/`) records them under `~/.claude/nommeter/`:

```bash
claude plugin marketplace add shengzeding/nommeter
claude plugin install nommeter-limits@nommeter-local
```

Restart Claude Code, then choose a mode in **Dashboard → Accounts → Claude Code**:

- **Local sessions only** *(default)*: Records limits Claude Code already reports with each reply. Makes no network requests.
- **Sessions + 15-min checks** *(optional)*: Has Claude Code query Anthropic's usage endpoint every 15 minutes while active, adding per-model weekly limits. The plugin never sees your token.

Run `./scripts/check-mod.py` after Claude Code updates to validate the plugin.

### Antigravity limits helper

For optional Antigravity quota tracking, install the companion helper in [antigravity-companion/](antigravity-companion/), which calls the official `agy` CLI on demand without reading credentials or scanning processes.

## Privacy

Nommeter has no user accounts, no analytics, and no backend server. It reads only usage metadata from local logs—never conversations, code, or credentials—and optional online features in **Settings → Online features** (daily GitHub release check and `prices.json` sync) start off. See [PRIVACY.md](PRIVACY.md).

## Build from Source

Requires macOS 14+, Xcode (or Command Line Tools), and Zstandard (`brew install zstd` or `ZSTD_PREFIX`).

```bash
# Build, install to ~/Applications, and launch
./scripts/install.sh

# Build a strictly offline binary (no network entitlement or network code, verified by check-offline.sh)
./scripts/build-app.sh --offline

# Package a locally signed DMG for this Mac's architecture
./scripts/build-dmg.sh
```

See the [full documentation](docs/README.md) for [platforms & preview sources](docs/sources.md), [dashboard & widgets](docs/features.md), [pricing, backups & remote Codex](docs/data-and-pricing.md), [FAQ & troubleshooting](docs/faq.md), and [development notes](docs/development.md).

## License

[MIT](LICENSE).
