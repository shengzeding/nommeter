# Development & Building from Source

## Prerequisites

- macOS 14+
- Xcode or Xcode Command Line Tools (with macOS SDK)
- Zstandard: `brew install zstd` (or set `ZSTD_PREFIX` to your Zstandard installation prefix; the decoder is linked statically so packaged apps require no external dependencies)

## Building & installing

Run commands from the `nommeter/` directory:

```bash
# Build, install to ~/Applications/Nommeter.app, launch, and enable Launch at login
./scripts/install.sh

# Build without installing (outputs build/Nommeter.app)
./scripts/build-app.sh

# Build a strictly offline binary (no network entitlement, no Sources/Community, verified by check-offline.sh)
./scripts/build-app.sh --offline

# Package a locally signed DMG and SHA-256 checksum for this Mac's architecture
./scripts/build-dmg.sh
```

`--offline` can also be passed to `./scripts/install.sh --offline` and `./scripts/build-dmg.sh --offline`.

### Repository configuration

The default build sets `NommeterRepository` in `Info.plist` to `shengzeding/nommeter` (used for the project link in **About** and the opt-in GitHub update/price checks). Forks can override or clear it at build time:

```bash
NOMMETER_REPOSITORY=owner/name ./scripts/build-app.sh
NOMMETER_REPOSITORY=owner/name NOMMETER_PRICES_PATH=Resources/prices.json ./scripts/build-app.sh
NOMMETER_REPOSITORY="" ./scripts/build-app.sh
```

### Offline sandbox build (`--offline`)

`./scripts/build-app.sh --offline` compiles without `-D ONLINE`, omits `Sources/Community/*.swift`, and omits the `com.apple.security.network.client` entitlement. At the end of the build, `./scripts/check-offline.sh` verifies that:

1. Both `Nommeter.app` and `Nommeter Widgets.appex` are App Sandbox signed with no network entitlement.
2. Neither binary references networking APIs or links `Network`, `WebKit`, or `CFNetwork` frameworks.

## Codebase layout

- `Sources/Nommeter/`: macOS menu bar app, Dashboard, Statistics, Reports, Settings, and log parsers
- `Sources/NommeterWidgets/`: WidgetKit extension
- `Sources/Shared/`: Shared models, snapshot encoding, and views
- `Sources/Community/`: Opt-in GitHub release check and `prices.json` sync client (the only directory allowed to use networking APIs; omitted in `--offline` builds)
- `Resources/`: Assets, `prices.json`, entitlements, `Info.plist`, and localizations (`en.lproj`, `zh-Hans.lproj`)
- `claude-mod/`: Optional Claude Code `nommeter-limits` plugin
- `antigravity-companion/`: Optional Antigravity `agy` CLI helper and LaunchAgent installer

## Verification scripts

| Script | Purpose |
|---|---|
| `./scripts/check-offline.sh build/Nommeter.app` | Verifies sandbox, absence of network entitlement, and absence of networking APIs |
| `python3 scripts/check-strings.py` | Verifies localization keys and format specifiers across `Resources/*.lproj/` |
| `python3 scripts/check-prices.py` | Validates `Resources/prices.json` and checks local logs for unpriced models (`--table-only` skips local logs) |
| `./scripts/check-release.sh` | Tests SDK selection, GitHub release link validation, and tiered price-table downloads offline |
| `./scripts/check-opencode.sh` | Verifies OpenCode SQLite usage parsing |
| `./scripts/check-dashboard.sh` | Verifies Dashboard logic and views |
| `./scripts/check-panel-layout.sh` | Verifies customizable menu panel layouts |
| `./scripts/check-backup.sh` | Verifies `.nommeter` backup and restore behavior |
| `./scripts/check-mod.py` | Validates the Claude Code plugin and confirms it only contacts Anthropic's usage endpoint |
| `python3 scripts/check-companion.py` | Tests Antigravity companion installation, refresh requests, and removal in a temporary home |

CI (`.github/workflows/build.yml`) runs string, price-table, and OpenCode checks, builds both `--offline` and default apps, and uploads `Nommeter.zip`.

## Handy utilities

- **Dump computed usage to stdout**:
  ```bash
  "build/Nommeter.app/Contents/MacOS/Nommeter" --dump
  ```
- **Regenerate app icon** from `Resources/ButterBag.webp`:
  ```bash
  ./scripts/make-icon.sh
  ```
- **Localization**: Edit `Resources/en.lproj/Localizable.strings` and `Resources/zh-Hans.lproj/Localizable.strings`, then run `python3 scripts/check-strings.py`.
