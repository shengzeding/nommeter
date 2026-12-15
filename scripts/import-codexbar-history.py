#!/usr/bin/env python3 -I
"""One-time import of Codex usage that CodexBar cached before Codex deleted the session logs.

Reads CodexBar's local cache (read-only) and adds every request that Nommeter's ledger does not
have yet. Only numbers are copied: time, model, token counts. Usage:

    python3 -I scripts/import-codexbar-history.py [--account plus]

--account is the account to file the imported requests under (CodexBar's rows carry no account):
a plan, with #2, #3... for a second or third account on it. Quit Nommeter first, since it rewrites the
ledger from memory.
"""
import argparse, base64, json, os, plistlib, re, shutil, sqlite3, subprocess, sys, time

HOME = os.path.expanduser("~")
CODEXBAR_DB = f"{HOME}/Library/Caches/CodexBar/cost-usage/cost-usage.sqlite"
LEDGER = f"{HOME}/Library/Containers/local.nommeter/Data/Library/Application Support/Nommeter/ledger.json"
APPLE_EPOCH = 978307200  # Swift's default Date encoding counts seconds from 2001-01-01 UTC

ap = argparse.ArgumentParser()
ap.add_argument("--account", default="plus",
                help="the key of the Nommeter account to file them under, as saved in its history: a plan_type "
                     "(plus, pro, edu_plus...), with #2, #3... for a second or third account on it (default: plus)")
args = ap.parse_args()
if not re.fullmatch(r"[a-z_]+(#[2-9]|#[1-9][0-9]+)?", args.account):
    sys.exit("--account must be a plan_type such as plus, or plus#2 for the second Plus account.")

if subprocess.run(["pgrep", "-x", "Nommeter"], capture_output=True).returncode == 0:
    sys.exit("Nommeter is running. Quit it first: pkill -x Nommeter")
if not os.path.exists(CODEXBAR_DB):
    sys.exit("No CodexBar cache found.")

ledger = json.load(open(LEDGER)) if os.path.exists(LEDGER) else {}
# Display names ("Edu", "Plus 2") are not keys: refuse an account Nommeter doesn't know yet.
PREFS = f"{HOME}/Library/Containers/local.nommeter/Data/Library/Preferences/local.nommeter.plist"
accounts = {e.get("account") for e in ledger.values() if e.get("provider") == "Codex" and "|" not in e.get("account", "|")}
try:
    with open(PREFS, "rb") as f:
        slots = plistlib.load(f).get("codexAccountSlots", {})
    accounts |= {plan if i == 0 else f"{plan}#{i + 1}" for plan, tags in slots.items() for i in range(len(tags))}
except (OSError, plistlib.InvalidFileException, AttributeError):
    pass
accounts.discard(None)
if accounts and args.account not in accounts:
    sys.exit(f"No Codex account {args.account!r} in Nommeter. Use one of: {', '.join(sorted(accounts))}")
if not accounts and "#" in args.account:
    sys.exit("Nommeter knows no Codex account yet: use a plan_type alone, such as plus.")
db = sqlite3.connect(f"file:{CODEXBAR_DB}?mode=ro", uri=True)

# Requests Nommeter keeps as daily totals (older than 400 days, logs gone): the keys in them, and their days.
def fold_hash(key):
    h = 0xcbf29ce484222325
    for b in key.encode():
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h
folded, total_days = set(), set()
for k, e in ledger.items():
    if k.startswith("day:"):
        try:
            raw = base64.b64decode(e.get("folded") or "")
        except ValueError:
            raw = b""
        folded |= {int.from_bytes(raw[i:i + 8], "little") for i in range(0, len(raw) - 7, 8)}
        if e.get("provider") == "Codex":
            total_days.add(k.split("|")[0][4:])

# Requests Nommeter already has under its own key: the same token counts within two seconds.
seen = {}
for e in ledger.values():
    if e.get("provider") == "Codex":
        seen.setdefault((e.get("input", 0), e.get("cacheRead", 0), e.get("output", 0)), []).append(e.get("date", 0))

added, skipped, in_totals = 0, 0, 0
for file_id, row_index, payload in db.execute("select file_id, row_index, payload from usage_rows"):
    r = json.loads(bytes(payload))
    key = "codex:" + r["responseID"] if r.get("responseID") else f"codexbar:{file_id}#{row_index}"
    if key in ledger or fold_hash(key) in folded:
        skipped += 1
        continue
    inp, cached = int(r.get("input", 0)), int(r.get("cached", 0))
    cached = min(cached, inp)
    entry = {
        "date": r["timestampUnixMs"] / 1000 - APPLE_EPOCH,
        "provider": "Codex",
        "account": args.account,
        "model": r.get("model") or "unknown",
        "input": inp - cached,
        "cacheRead": cached,
        "cacheWrite5m": 0,
        "cacheWrite1h": 0,
        "output": int(r.get("output", 0)),  # includes reasoning tokens, as in Codex logs
        "fast": r.get("pricingMode") not in (None, "standard"),
    }
    if entry["input"] + entry["cacheRead"] + entry["output"] == 0:
        continue
    # Without a response ID it can't be matched against a daily total: leave those days as they are.
    if key.startswith("codexbar:") and time.strftime("%Y-%m-%d", time.localtime(entry["date"] + APPLE_EPOCH)) in total_days:
        in_totals += 1
        continue
    if key.startswith("codexbar:") and any(abs(d - entry["date"]) <= 2 for d in
                                           seen.get((entry["input"], entry["cacheRead"], entry["output"]), [])):
        skipped += 1
        continue
    ledger[key] = entry
    seen.setdefault((entry["input"], entry["cacheRead"], entry["output"]), []).append(entry["date"])
    added += 1

if added:
    os.makedirs(os.path.dirname(LEDGER), exist_ok=True)
    if os.path.exists(LEDGER):
        shutil.copy2(LEDGER, LEDGER + f".before-import-{time.strftime('%Y%m%d-%H%M%S')}")
    tmp = LEDGER + ".tmp"
    with open(tmp, "w") as f:
        json.dump(ledger, f)
    os.replace(tmp, LEDGER)
print(f"Imported {added} requests (account: {args.account}); {skipped} were already in the ledger.")
if in_totals:
    print(f"Left out {in_totals} requests without a response ID on days Nommeter keeps as daily totals.")
