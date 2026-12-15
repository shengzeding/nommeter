#!/usr/bin/env python3
"""Checks the price table the app ships with, and which models in your local logs have no price.

    ./scripts/check-prices.py               # the table, your own prices if any, and your logs
    ./scripts/check-prices.py --table-only  # just the bundled table (the build runs this)

The table is Resources/prices.json: USD per million tokens. A model name also covers longer names that
start with it (dated or [1m] variants), as in the app. Exits 1 when a price file can't be used.
Only model names are read from the logs, never their text.
"""
import datetime
import glob
import json
import math
import os
import re
import sqlite3
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "Resources/prices.json")
HOME = os.path.expanduser("~")
CONTAINERS = ["local.nommeter", "local.nommeter.community"]
AMOUNTS = ["input", "output"]
OPTIONAL_AMOUNTS = ["cacheWrite5m", "cacheWrite1h"]
MULTIPLIERS = ["fastMultiplier", "longContextInputMultiplier", "longContextOutputMultiplier"]
KNOWN = set(AMOUNTS + OPTIONAL_AMOUNTS + MULTIPLIERS + ["cacheRead", "longContextAbove", "bands"])
STALE_DAYS = 60
IGNORED = {"unknown", "codex-auto-review", "<synthetic>"}

problems = []


def ok(msg): print(f"  ok    {msg}")
def warn(msg): print(f"  WARN  {msg}")
def fail(msg):
    problems.append(msg)
    print(f"  FAIL  {msg}")


def number(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def valid_band(band):
    if not isinstance(band, dict):
        return False
    minimum = band.get("minimumPrompt")
    effective = band.get("effectiveFrom")
    if minimum is None and effective is None:
        return False
    if minimum is not None and (type(minimum) is not int or minimum < 0):
        return False
    if effective is not None:
        try:
            datetime.datetime.strptime(effective, "%Y-%m-%dT%H:%M:%SZ")
        except (TypeError, ValueError):
            return False
    return all(number(band.get(k)) and band[k] >= 0 for k in AMOUNTS) and (
        band.get("cacheRead") is None or (number(band["cacheRead"]) and band["cacheRead"] >= 0)
    )


def check_models(models, where):
    """Fails on prices the app would leave out; warns on ones that look mistyped."""
    good = {}
    for name, p in models.items():
        if not isinstance(p, dict):
            fail(f"{where}: {name} is not an object"); continue
        bad = [k for k in AMOUNTS if not (number(p.get(k)) and p[k] >= 0)]
        if "cacheRead" not in p or (p["cacheRead"] is not None and not (number(p["cacheRead"]) and p["cacheRead"] >= 0)):
            bad.append("cacheRead")
        bad += [k for k in OPTIONAL_AMOUNTS if k in p and p[k] is not None and not (number(p[k]) and p[k] >= 0)]
        bad += [k for k in MULTIPLIERS if k in p and p[k] is not None and not (number(p[k]) and p[k] > 0)]
        lca = p.get("longContextAbove")
        if lca is not None and not (number(lca) and float(lca).is_integer() and lca >= 0):
            bad.append("longContextAbove")
        bands = p.get("bands")
        if bands is not None and (not isinstance(bands, list) or not all(valid_band(band) for band in bands)):
            bad.append("bands")
        if bad:
            fail(f"{where}: {name}: missing or invalid " + ", ".join(bad)); continue
        unknown = set(p) - KNOWN
        if unknown: warn(f"{where}: {name}: unknown fields ignored: " + ", ".join(sorted(unknown)))
        if p["cacheRead"] is not None and p["cacheRead"] > p["input"]: warn(f"{where}: {name}: cache read costs more than input")
        if p["output"] < p["input"]: warn(f"{where}: {name}: output costs less than input")
        has_long = [k for k in ("longContextAbove", "longContextInputMultiplier", "longContextOutputMultiplier") if p.get(k) is not None]
        if has_long and "longContextAbove" not in has_long: warn(f"{where}: {name}: long-context multipliers without longContextAbove do nothing")
        good[name] = p
    return good


def load(path, where, bare_allowed):
    def reject(constant):  # the app's JSON reader refuses NaN and Infinity, and with them the whole file
        raise ValueError(f"{constant} isn't valid JSON")
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f, parse_constant=reject)
    except (OSError, ValueError) as e:
        fail(f"{where}: can't read: {e}")
        return None
    if isinstance(data, dict) and "models" in data:
        if not isinstance(data["models"], dict):
            fail(f"{where}: \"models\" isn't an object, so none of its prices are used")
            return None
        return data
    if bare_allowed and isinstance(data, dict):
        return {"models": data}
    fail(f"{where}: no \"models\" object")
    return None


def price_for(model, table):
    if model in table: return table[model]
    # Same rule as Pricing.priceKey: a known name plus only a date and/or a "[...]" tag.
    matches = [k for k in table if model.startswith(k)
               and re.fullmatch(r"(-\d{8}|-\d{4}-\d{2}-\d{2})?(\[[^\]]*\])?", model[len(k):])]
    return table[max(matches, key=len)] if matches else None


# --- 1. Bundled table ---------------------------------------------------------------------------------
print("Bundled price table")
table = {}
data = load(TABLE, "prices.json", bare_allowed=False)
if data is not None:
    if data.get("format") != 1: fail(f"prices.json: format is {data.get('format')!r}, the app reads format 1")
    updated = data.get("updated")
    try:
        day = datetime.date.fromisoformat(updated) if isinstance(updated, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", updated) else None
    except ValueError:
        day = None
    if day is None:
        fail(f"prices.json: \"updated\" should be a yyyy-mm-dd date, not {updated!r}")
    else:
        age = (datetime.date.today() - day).days
        if age < 0: fail(f"prices.json: updated {updated} is in the future")
        elif age > STALE_DAYS: warn(f"prices.json: updated {updated}, {age} days ago; check the vendors' price lists")
        else: ok(f"updated {updated} ({age} days ago)")
    if data.get("currency", "USD") != "USD": fail("prices.json: the app shows US dollars; currency must be USD")
    models = data.get("models")
    if not isinstance(models, dict) or not models:
        fail("prices.json: no models")
    else:
        table = check_models(models, "prices.json")
        if len(table) == len(models): ok(f"{len(table)} models priced")

if "--table-only" in sys.argv:
    sys.exit(1 if problems else 0)

# --- 2. Your own prices ---------------------------------------------------------------------------------
print("Your prices")
found = False
for container in CONTAINERS:
    path = os.path.join(HOME, "Library/Containers", container, "Data/Library/Application Support/Nommeter/prices.json")
    if not os.path.isfile(path): continue
    found = True
    where = f"{container} prices.json"
    custom = load(path, where, bare_allowed=True)
    if custom is None: continue
    good = check_models(custom["models"], where)
    real = sorted(k for k in good if k != "example-model-name")
    ok(f"{where}: " + (", ".join(real) if real else "no prices besides the example"))
    if container == CONTAINERS[0]: table.update(good)
if not found:
    ok("none (the app's Settings → Prices → Add price… creates the file)")

def clean_model(m):
    if isinstance(m, str) and len(m.encode()) <= 100 and re.fullmatch(r"[A-Za-z0-9._:/@\[\]<>-]+", m):
        return m
    return "unknown"


ANTIGRAVITY_BASES = (
    "gemini-4-carbon", "gemini-4-neon", "gemini-4-hydrogen",
    "gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.1-pro-preview",
    "claude-fable-5-2", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5", "claude-haiku-5-5",
)
ANTIGRAVITY_SUFFIXES = (
    "-minimal", "-low", "-medium", "-high", "-xhigh", "-thinking", "-tiered-high", "-tiered-xhigh",
)


def normalize_antigravity_model(m):
    cleaned = clean_model(m)
    for base in ANTIGRAVITY_BASES:
        if cleaned.startswith(base) and cleaned[len(base):] in ANTIGRAVITY_SUFFIXES:
            return base
    return cleaned


OPENCODE_ALIASES = {
    "deepseek-v4.1-flash-free": "deepseek-v4.1-flash",
    "glm-5.3-flash-free": "glm-5.3-flash",
    "hy3-free": "hy3",
    "hy4-flash-free": "hy4-flash",
    "minimax-m3.1-flash-free": "minimax-m3.1-flash",
    "qwen4-max-free": "qwen4-max",
    "mimo-v2.6-flash-free": "mimo-v2.6-flash",
    "muse-ember-1.1-free": "muse-ember-1.1",
    "subq-savant-1.4-free": "subq-savant-1.4",
    "gemini-3.1-pro": "gemini-3.1-pro-preview",
    "gemini-3.1-pro-preview-customtools": "gemini-3.1-pro-preview",
}
OPENCODE_STEALTH = {
    "big-pickle",
    "tidepool-alpha", "tidepool-alpha-free",
    "seaglass-alpha", "seaglass-alpha-free",
    "iceman", "iceman-free", "iceman-contributor-free",
    "tinsel-alpha", "tinsel-alpha-free",
    "cat-jam", "cat-jam-free",
    "space-bunny", "space-bunny-free",
    "ll-alpha", "ll-alpha-free",
    "ox-alpha", "ox-alpha-free", "x-preview-f", "x-preview-f-free",
    "crouton-alpha", "crouton-alpha-free",
    "fledge-alpha", "fledge-alpha-free",
    "pulse-alpha", "pulse-alpha-free",
    "exo", "exo-free",
    "union-alpha", "omen-alpha",
}
OPENCODE_VENDORS = (
    "anthropic/", "openai/", "google/", "deepseek/", "deepseek-ai/",
    "x-ai/", "xai/", "qwen/", "alibaba/", "moonshotai/", "z-ai/", "zai-org/",
    "minimax/", "tencent/",
)
OPENCODE_BEDROCK_REGIONS = ("global.", "us.", "eu.", "apac.", "au.", "ca.", "jp.", "in.")
OPENCODE_BEDROCK_VENDORS = (
    "anthropic.", "openai.", "moonshotai.", "xai.", "zai.", "qwen.", "deepseek.", "minimax.",
)


def hyphenate_claude_minor(m):
    return re.sub(r"^(claude-[a-z]+-\d+)\.(\d+)(?=$|-|\[)", r"\1-\2", m)


def price_key_for(model, table):
    if model in table:
        return model
    matches = [k for k in table if model.startswith(k)
               and re.fullmatch(r"(-\d{8}|-\d{4}-\d{2}-\d{2})?(\[[^\]]*\])?", model[len(k):])]
    return max(matches, key=len) if matches else None


def is_opencode_stealth(model):
    name = clean_model(model).lower()
    if name == "unknown":
        return False
    if "/" in name:
        name = name.rsplit("/", 1)[1]
    if name in OPENCODE_STEALTH:
        return True
    for tag in (":free", ":tee", "@default", "@default-fast"):
        if name.endswith(tag) and name[:-len(tag)] in OPENCODE_STEALTH:
            return True
    return False


def normalize_opencode_model(m, table):
    cleaned = clean_model(m)
    if cleaned == "unknown" or is_opencode_stealth(cleaned):
        return "unknown"
    if price_key_for(cleaned, table) is not None:
        return cleaned
    cand = cleaned.lower()
    if price_key_for(cand, table) is not None:
        return cand
    if cand.endswith("@default-fast"):
        cand = cand[:-len("@default-fast")] + "-fast"
    else:
        for tag in (":free", ":tee", "@default"):
            if cand.endswith(tag):
                cand = cand[:-len(tag)]
                break
    for vp in OPENCODE_VENDORS:
        if cand.startswith(vp):
            cand = cand[len(vp):]
            break
    else:
        tmp = cand
        for rp in OPENCODE_BEDROCK_REGIONS:
            if tmp.startswith(rp):
                tmp = tmp[len(rp):]
                break
        for bv in OPENCODE_BEDROCK_VENDORS:
            if tmp.startswith(bv):
                cand = re.sub(r"(-v\d+)?:\d+$", "", tmp[len(bv):])
                break
    if cand.endswith("-maas"):
        cand = cand[:-5]
    if cand.endswith("-fast"):
        stem = hyphenate_claude_minor(OPENCODE_ALIASES.get(cand[:-5], cand[:-5]))
        pk = price_key_for(stem, table)
        if pk is not None and table[pk].get("fastMultiplier") is not None:
            return pk
        return cleaned
    aliased = hyphenate_claude_minor(OPENCODE_ALIASES.get(cand, cand))
    return aliased if price_key_for(aliased, table) is not None else cleaned


# --- 3. Models in your logs -------------------------------------------------------------------------------
print("Models in your logs")
seen = {}
model_re = re.compile(r'"model"\s*:\s*"([^"]+)"')
files = glob.glob(os.path.join(HOME, ".claude/projects/**/*.jsonl"), recursive=True)
files += glob.glob(os.path.join(HOME, ".codex/sessions/**/*.jsonl"), recursive=True)
files += glob.glob(os.path.join(HOME, ".codex/archived_sessions/**/*.jsonl"), recursive=True)
for path in files:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"model"' not in line: continue
                if '"assistant"' not in line and '"turn_context"' not in line: continue
                for m in model_re.findall(line):
                    # Same rule as ModelName.clean: text that isn't a model id is never echoed.
                    m = clean_model(m)
                    seen[m] = seen.get(m, 0) + 1
    except OSError:
        continue
for path in glob.glob(os.path.join(HOME, ".workbuddy-ai/projects/**/*.jsonl"), recursive=True):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"rawUsage"' not in line: continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                pd = rec.get("providerData")
                if isinstance(pd, dict):
                    m = clean_model(pd.get("model"))
                    seen[m] = seen.get(m, 0) + 1
    except OSError:
        continue
for surface in (".gemini/antigravity", ".gemini/antigravity-cli", ".gemini/antigravity-ide"):
    for path in glob.glob(os.path.join(HOME, surface, "brain/*/.system_generated/logs/transcript.jsonl")):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                for line in f:
                    if '"PLANNER_RESPONSE"' not in line: continue
                    try:
                        rec = json.loads(line)
                    except ValueError:
                        continue
                    if rec.get("type") == "PLANNER_RESPONSE" and rec.get("status") == "DONE":
                        m = normalize_antigravity_model(rec.get("model"))
                        seen[m] = seen.get(m, 0) + 1
        except OSError:
            continue
copilot_files = glob.glob(os.path.join(HOME, ".copilot/session-state/*/events.jsonl"))
copilot_files += glob.glob(os.path.join(HOME, ".copilot/session-state/*.jsonl"))
for path in copilot_files:
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"session.usage_record"' not in line and '"session.shutdown"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                data = rec.get("data")
                if not isinstance(data, dict):
                    continue
                if rec.get("type") == "session.usage_record" and isinstance(data.get("usage"), dict):
                    raw_m = clean_model(data["usage"].get("model"))
                    for suf in ("-1m-internal", "-1m"):
                        if raw_m.endswith(suf):
                            raw_m = raw_m[:-len(suf)]
                            break
                    m = hyphenate_claude_minor(raw_m.lower()) if raw_m != "unknown" else "unknown"
                    seen[m] = seen.get(m, 0) + 1
                elif rec.get("type") == "session.shutdown" and isinstance(data.get("modelMetrics"), dict):
                    for raw_k in data["modelMetrics"].keys():
                        raw_m = clean_model(raw_k)
                        for suf in ("-1m-internal", "-1m"):
                            if raw_m.endswith(suf):
                                raw_m = raw_m[:-len(suf)]
                                break
                        m = hyphenate_claude_minor(raw_m.lower()) if raw_m != "unknown" else "unknown"
                        seen[m] = seen.get(m, 0) + 1
    except OSError:
        continue
def strip_prefix(model, prefixes):
    m = clean_model(model)
    if m == "unknown":
        return m
    m = m.lower()
    for p in prefixes:
        if m.startswith(p):
            return m[len(p):] or "unknown"
    return m
qwen_root = os.path.join(HOME, ".qwen/projects")
qwen_months = glob.glob(os.path.join(HOME, ".qwen/usage/token-usage-????-??.jsonl"))
for path in glob.glob(os.path.join(qwen_root, "*/chats/*.jsonl")) + glob.glob(os.path.join(qwen_root, "*/chats/archive/*.jsonl")) + qwen_months:
    monthly = path in qwen_months
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if ('"managed-auto-memory-extractor"' if monthly else '"usageMetadata"') not in line:
                    continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(rec, dict):
                    continue
                if (rec.get("source") == "managed-auto-memory-extractor" if monthly else
                        rec.get("type") == "assistant" and isinstance(rec.get("usageMetadata"), dict)):
                    m = strip_prefix(rec.get("model"), ("qwen/", "alibaba/", "dashscope/"))
                    seen[m] = seen.get(m, 0) + 1
    except OSError:
        continue
def kimi_models(lines):
    prefixes = ("kimi-code/", "moonshot/", "moonshotai/")
    def buckets(row):
        usage = row.get("usage")
        if isinstance(usage, dict):
            return tuple(usage.get(k, 0) for k in ("inputOther", "inputCacheRead", "inputCacheCreation", "output"))
    turn, pending, counts, by_step = None, [], [], {}
    for line in lines:
        if not any(tag in line for tag in ('"usage.record"', '"token_usage"', '"turn.prompt"', '"turn.ended"', '"step.end"')):
            continue
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if not isinstance(rec, dict):
            continue
        kind = rec.get("type")
        agent = rec.get("agentId")
        identity = (agent, rec.get("turnId"))
        if kind == "turn.prompt":
            yield from pending
            turn = identity if agent and isinstance(identity[1], int) else None
            pending, counts, by_step = [], [], {}
        elif kind == "context.append_loop_event" and isinstance(rec.get("event"), dict):
            event = rec["event"]
            if event.get("type") == "step.end" and turn == (agent, event.get("turnId")) and by_step is not None:
                step = event.get("step")
                if (not isinstance(step, int) or step in by_step or len(counts) != len(by_step) + 1
                        or not buckets(event) or buckets(event) != counts[-1]):
                    by_step = None
                else:
                    by_step[step] = len(counts) - 1
        elif kind == "turn.ended":
            reply, steps = rec.get("replyModel"), rec.get("modelSteps")
            if turn == identity and pending and isinstance(steps, list) and steps and all(isinstance(s, dict) for s in steps):
                names = [strip_prefix(s.get("model"), prefixes) for s in steps]
                if "unknown" not in names:
                    if (len(set(names)) == 1 and isinstance(reply, dict)
                            and strip_prefix(reply.get("model"), prefixes) == names[0]):
                        pending = [names[0]] * len(pending)
                    elif (by_step and len(steps) == len(pending)
                          and all(s.get("role") == "step" and isinstance(s.get("step"), int) for s in steps)
                          and len(by_step) == len(steps) and set(by_step) == {s["step"] for s in steps}):
                        for step, name in zip(steps, names):
                            pending[by_step[step["step"]]] = name
            yield from pending
            turn, pending = None, []
        elif kind == "usage.record" and rec.get("usageScope") == "turn":
            name = strip_prefix(rec.get("model") or "kimi-for-coding", prefixes)
            if turn and agent == turn[0]:
                pending.append(name)
                counts.append(buckets(rec))
            else:
                yield name
        elif isinstance(rec.get("message"), dict) and rec["message"].get("type") == "StatusUpdate":
            yield strip_prefix(rec.get("model") or "kimi-for-coding", prefixes)
    yield from pending

for base in (".kimi/sessions", ".kimi-code/sessions"):
    root = os.path.join(HOME, base)
    for path in glob.glob(os.path.join(root, "*/*/wire.jsonl")) + glob.glob(os.path.join(root, "*/*/agents/*/wire.jsonl")):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                for m in kimi_models(f):
                    seen[m] = seen.get(m, 0) + 1
        except OSError:
            continue
opencode_db = os.path.join(HOME, ".local/share/opencode/opencode.db")
if os.path.isfile(opencode_db) and os.access(opencode_db, os.R_OK):
    try:
        conn = sqlite3.connect(f"file:{opencode_db}?mode=ro", uri=True)
        try:
            rows = conn.execute("""
                SELECT json_extract(m.data, '$.model.id')
                FROM session_message AS m
                JOIN session_v2 AS s ON s.id = m.session_id
                WHERE m.type = 'assistant'
                  AND json_extract(m.data, '$.time.completed') IS NOT NULL
                  AND (s.fork_session_id IS NULL OR m.time_created >= s.time_created)
            """).fetchall()
            for (raw_model,) in rows:
                m = normalize_opencode_model(raw_model, table)
                seen[m] = seen.get(m, 0) + 1
        finally:
            conn.close()
    except sqlite3.Error:
        pass
missing = sorted((m for m in seen if m not in IGNORED and not m.startswith("<") and price_for(m, table) is None),
                 key=lambda m: -seen[m])
if not seen:
    ok("no logs found")
elif missing:
    for m in missing:
        warn(f"{m}: no price ({seen[m]} lines); its cost isn't counted")
else:
    ok(f"all {len(seen)} models have a price")

print()
print(f"{len(problems)} problem(s): a price file can't be used." if problems else "Prices are usable.")
sys.exit(1 if problems else 0)
