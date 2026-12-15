#!/usr/bin/env python3
"""Checks that the nommeter-limits mod still fits the installed Claude Code.

The mod API is early access and can change in any Claude Code release, so run this after an update:

    ./scripts/check-mod.py              (or pass another copy of the mod's folder)

It checks three things, all on this Mac and none over the network:
  1. Claude Code's own validator (`claude plugin validate`) accepts the mod, which hooks the events and
     calls it is expected to: a renamed event or call, or a pattern the engine now refuses, fails here.
     The validator also type-checks the mod against the installed Claude Code, so a renamed field fails.
  2. The type declarations Claude Code last wrote still have the fields the mod reads
     (rateLimits, kind, percentUsed, resetsAt). The engine writes them only beside a mod opened from a
     folder the person owns, so they can be older than the installed Claude Code; the script says so.
  3. The mod reaches the network in one place only: Anthropic's usage endpoint, through Claude Code's
     own http.fetch with the session's authorization handle. Any other address or network API fails.
  4. The installed copy of the mod is the same as this one (and passes both checks if not), and when
     it last checked in.

Exits 1 when something is broken, 0 otherwise (warnings included). Prints numbers and versions only.
"""
import glob
import hashlib
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone

# The only address the mod may contact, and only through $.http.fetch.
ALLOWED_URLS = {"https://api.anthropic.com/api/oauth/usage"}
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MOD = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(ROOT, "claude-mod")
PLUGIN_KEY = "nommeter-limits@nommeter-local"
HOME = os.path.expanduser("~")

# What register.ts relies on. Update these together with the mod.
EVENTS = {"session.start", "session.measure"}
CALLS = {"clock.every", "clock.now", "env.get", "fs.list", "fs.read", "fs.remove", "fs.rename", "fs.write",
         "http.fetch", "session.authorize", "session.info", "session.usage"}

problems, warnings = [], []


def fail(msg): problems.append(msg); print("  FAIL  " + msg)
def warn(msg): warnings.append(msg); print("  WARN  " + msg)
def ok(msg): print("  ok    " + msg)


def version(text):
    m = re.search(r"(\d+)\.(\d+)\.(\d+)", text or "")
    return tuple(int(x) for x in m.groups()) if m else None


def show(v): return ".".join(map(str, v)) if v else "unknown"


def run(args):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.TimeoutExpired) as e:
        return subprocess.CompletedProcess(args, 127, "", str(e))


# --- 1. Claude Code's validator -------------------------------------------------------------------
print("Claude Code's validator")
cli = run(["claude", "--version"])
cli_version = version(cli.stdout)
if cli.returncode != 0 or not cli_version:
    fail("could not run `claude --version`; is Claude Code installed and on PATH?")
else:
    ok(f"Claude Code {show(cli_version)}")

def validate(folder, where):
    """Runs Claude Code's validator on one copy of the mod. It also type-checks the module against the
    installed Claude Code's own declarations, reporting type errors among its warnings."""
    report = run(["claude", "plugin", "validate", folder, "--json"])
    try:
        data = json.loads(report.stdout)
    except json.JSONDecodeError:
        data = None
    if not isinstance(data, dict):
        fail(f"{where}: the validator gave no JSON report: " + (report.stderr or report.stdout).strip()[:300])
        return
    before = len(problems)
    for part in [data.get("manifest") or {}] + (data.get("contents") or []):
        name = os.path.basename(part.get("file") or "?")
        for e in (part.get("errors") or []):
            fail(f"{where}: {name}: {e.get('message', e) if isinstance(e, dict) else e}")
        for w in (part.get("warnings") or []):
            message = w.get("message", "") if isinstance(w, dict) else str(w)
            if "error TS" in message: fail(f"{where}: {name}: {message.strip()[:300]}")
    modules = [m for c in (data.get("contents") or []) for m in (c.get("modules") or [])]
    if not modules and len(problems) == before:
        fail(f"{where}: the validator found no hooks module; the engine would not load register.ts")
    for m in modules:
        uses = m.get("uses") or {}
        events, calls = set(uses.get("events") or []), set(uses.get("calls") or [])
        if events == EVENTS:
            ok(f"{where}: hooks " + ", ".join(sorted(events)))
        else:
            fail(f"{where}: hooks {sorted(events)}, expected {sorted(EVENTS)}")
        if calls == CALLS:
            ok(f"{where}: calls " + ", ".join(sorted(calls)))
        else:
            if CALLS - calls: fail(f"{where}: calls no longer seen: " + ", ".join(sorted(CALLS - calls)))
            if calls - CALLS: warn(f"{where}: new calls, update CALLS in this script if intended: " + ", ".join(sorted(calls - CALLS)))
    if report.returncode != 0 and len(problems) == before:
        fail(f"{where}: the validator exited {report.returncode}")
    if len(problems) == before:
        ok(f"{where}: no type errors against Claude Code {show(cli_version)}")


if not os.path.isfile(os.path.join(MOD, ".claude-plugin/plugin.json")):
    print(f"{MOD} is not a copy of the mod (no .claude-plugin/plugin.json).")
    sys.exit(1)


def network(folder, where):
    """The mod's code may name one address and reach it only through $.http.fetch(USAGE_URL, ...)."""
    sources = sorted(glob.glob(os.path.join(folder, "**", "*.[jt]s"), recursive=True)
                     + glob.glob(os.path.join(folder, "**", "*.[mc][jt]s"), recursive=True))
    sources = [f for f in sources if not f.endswith(".d.ts")]
    before = len(problems)
    for path in sources:
        with open(path, encoding="utf-8") as f:
            text = f.read()
        name = os.path.relpath(path, folder)
        for url in sorted(set(re.findall(r"[a-z][a-z0-9+.-]*://[^\s'\"`)]+", text))):
            if url not in ALLOWED_URLS:
                fail(f"{where}: {name} names an address other than the usage endpoint: {url}")
        for pattern, what in [(r"(?<![.\w])fetch\s*\(", "a global fetch()"), (r"\bXMLHttpRequest\b", "XMLHttpRequest"),
                              (r"\bWebSocket\b", "WebSocket"), (r"\bEventSource\b", "EventSource"),
                              (r"\bimport\s*\(", "a dynamic import"), (r"\brequire\s*\(", "require()"),
                              (r"from\s+['\"](?!claude-code['\"])", "an import other than claude-code's types")]:
            if re.search(pattern, text):
                fail(f"{where}: {name} uses {what}")
        for call in re.findall(r"\$\.http\.(\w+)\s*\(([^,)]*)", text):
            if call[0] != "fetch" or call[1].strip() != "USAGE_URL":
                fail(f"{where}: {name} calls $.http.{call[0]}({call[1].strip()}...), not the usage endpoint")
    if not sources:
        fail(f"{where}: no mod code found")
    elif len(problems) == before:
        ok(f"{where}: reaches only {', '.join(sorted(ALLOWED_URLS))}, through Claude Code's http.fetch")


validate(MOD, "this copy" if len(sys.argv) > 1 else "repository")

# --- Network ---------------------------------------------------------------------------------------
print("Network")
network(MOD, "this copy" if len(sys.argv) > 1 else "repository")

# --- 2. Type declarations -------------------------------------------------------------------------
# The validator already type-checks against the installed Claude Code; this reads the written
# declarations as a second look at the fields the mod relies on.
print("Type declarations")
candidates = glob.glob(os.path.join(HOME, ".claude/dev-mods/*/*/.claude-plugin/types/claude-code/index.d.ts"))
candidates += glob.glob(os.path.join(MOD, ".claude-plugin/types/claude-code/index.d.ts"))
typed = []
for path in candidates:
    try:
        with open(path, encoding="utf-8") as f:
            first = f.readline()
    except OSError:
        continue
    v = version(first) if "Written by Claude Code" in first else None
    if v: typed.append((v, path))
if not typed:
    warn("no type declarations found; open the mod as a dev mod once to have Claude Code write them")
else:
    types_version, path = max(typed)
    with open(path, encoding="utf-8") as f:
        dts = f.read()

    def block(name):
        m = re.search(r"export type " + name + r" = \{(.*?)\n  \};", dts, re.S)
        return m.group(1) if m else None

    def code(text):  # the block without its comments
        return re.sub(r"/\*.*?\*/", "", text, flags=re.S)

    note = f"from Claude Code {show(types_version)}"
    if cli_version and types_version < cli_version:
        note += f", older than the installed {show(cli_version)} (the validator above used the installed one)"
        ok("type declarations " + note)
    else:
        ok("type declarations " + note)
    rate = block("SessionRateLimit")
    if rate is None:
        fail("type SessionRateLimit is gone")
    else:
        fields = code(rate)
        for field, pattern in [("kind: string", r"\bkind: string;"), ("percentUsed: number", r"\bpercentUsed: number;"),
                               ("resetsAt?: string", r"\bresetsAt\??: string;")]:
            (ok if re.search(pattern, fields) else fail)(f"SessionRateLimit.{field}" + ("" if re.search(pattern, fields) else " changed or gone"))
        for kind in ("five_hour", "seven_day"):
            if f"`{kind}`" not in rate: fail(f"SessionRateLimit no longer documents the {kind} window")
    for name in ("SessionMeasureInput", "SessionUsage"):
        b = block(name)
        if b is None: fail(f"type {name} is gone")
        elif re.search(r"\brateLimits: SessionRateLimit\[\];", code(b)): ok(f"{name}.rateLimits")
        else: fail(f"{name}.rateLimits changed or gone")
    info = block("SessionInfo")
    if info is None: fail("type SessionInfo is gone")
    elif re.search(r"\btranscriptPath: string;", code(info)): ok("SessionInfo.transcriptPath")
    else: fail("SessionInfo.transcriptPath changed or gone")

# --- 3. Sign-in lines in transcripts ----------------------------------------------------------------
# The app tells accounts apart by the sign-in line each transcript records (an attachment of type
# credential_org). Claude Code doesn't document it, so look at the newest transcripts. Only counts are
# shown, never the IDs.
print("Transcripts")
recent = sorted(glob.glob(os.path.join(HOME, ".claude/projects/*/*.jsonl")), key=os.path.getmtime, reverse=True)[:20]
signed = with_account = 0
for path in recent:
    org = acct = False
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"credential_org"' not in line: continue
                try: a = json.loads(line).get("attachment") or {}
                except ValueError: continue
                if a.get("type") == "credential_org" and a.get("organizationUuid"):
                    org = True
                    acct = acct or bool(a.get("accountUuid"))
    except OSError:
        continue
    signed += org
    with_account += acct
if not recent:
    ok("no transcripts yet")
elif signed == 0:
    warn(f"none of the {len(recent)} newest transcripts has a sign-in line; Claude accounts can't be told apart"
         " (normal with an API key or a cloud provider)")
else:
    ok(f"{signed} of the {len(recent)} newest transcripts have a sign-in line, {with_account} of them with the account")

# --- 5. Installed copy ------------------------------------------------------------------------------
print("Installed mod")
with open(os.path.join(MOD, ".claude-plugin/plugin.json"), encoding="utf-8") as f:
    repo_version = version(json.load(f).get("version"))
try:
    with open(os.path.join(HOME, ".claude/plugins/installed_plugins.json"), encoding="utf-8") as f:
        installed = json.load(f)
    entries = [e for e in installed.get("plugins", installed).get(PLUGIN_KEY, []) if version(e.get("version"))]
    newest = max(entries, key=lambda e: version(e.get("version")), default=None)
    installed_version = version(newest.get("version")) if newest else None
    install_path = newest.get("installPath") if newest else None
except (OSError, json.JSONDecodeError, AttributeError, TypeError):
    installed_version, install_path = None, None


def digest(folder):
    """The files the engine loads, so a changed mod with an unchanged version still shows."""
    h = hashlib.sha256()
    for rel in (".claude-plugin/plugin.json", "hooks/hooks.json", "hooks/register.ts"):
        try:
            with open(os.path.join(folder, rel), "rb") as f: h.update(rel.encode() + b"\0" + f.read())
        except OSError:
            h.update(rel.encode() + b"\0missing")
    return h.hexdigest()
if installed_version is None:
    warn(f"{PLUGIN_KEY} is not installed")
elif installed_version != repo_version:
    warn(f"installed {show(installed_version)}, this repository has {show(repo_version)}: run "
         "`claude plugin marketplace update nommeter-local && claude plugin update " + PLUGIN_KEY + "`, then restart Claude Code")
elif install_path and digest(install_path) != digest(MOD):
    warn(f"installed {show(installed_version)} differs from this copy at the same version: bump the version in "
         "plugin.json, then update the plugin")
else:
    ok(f"installed {show(installed_version)}, same files as this copy")
# The installed copy is the one Claude Code runs, so check it too when it isn't the same files.
if install_path and os.path.isdir(install_path) and digest(install_path) != digest(MOD):
    validate(install_path, "installed copy")
    network(install_path, "installed copy")
try:
    with open(os.path.join(HOME, ".claude/nommeter/claude-session-limits.json"), encoding="utf-8") as f:
        session = json.load(f)
    stamp = session.get("checkedAt") or session.get("updatedAt")
    age = datetime.now(timezone.utc) - datetime.fromisoformat(stamp.replace("Z", "+00:00"))
    minutes = int(age.total_seconds() // 60)
    label = "checked in" if session.get("checkedAt") else "last wrote (no check-ins yet: 0.1.3+ after a restart)"
    if minutes > 10:
        warn(f"{label} {minutes} min ago. Expected while no Claude Code session with plan limits is open; "
             "if one is, the mod has likely stopped")
    else:
        ok(f"{label} {minutes} min ago")
except (OSError, json.JSONDecodeError, AttributeError, TypeError, ValueError):
    warn("no session limits file yet")

print()
if problems:
    print(f"{len(problems)} problem(s): the mod probably won't work with this Claude Code.")
    sys.exit(1)
print("The mod fits this Claude Code." + (f" {len(warnings)} warning(s)." if warnings else ""))
