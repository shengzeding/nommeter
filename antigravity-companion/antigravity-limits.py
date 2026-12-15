#!/usr/bin/env python3
"""Writes numerical Antigravity quota snapshots to ~/.gemini/nommeter/antigravity-limits.json.

Only uses official Antigravity CLI (`agy`) interfaces:
  - `statusline`: reads `agy` statusLine JSON from stdin and extracts only `quota` and `plan_tier`.
  - `refresh`: runs `agy usage --json` (zero tokens) and saves model-group limits and reset times.
  - `refresh --requested`: run by launchd when Nommeter touches `requests/refresh-request` (when you open
    the menu or Dashboard and the numbers are over 15 minutes old). Runs `refresh` at most once a minute.
  - `refresh --if-active`: kept for older installs; refreshes only after activity or a passed reset.
  - `hook-stop`: run by the Nommeter plugin's `Stop` hook (Antigravity 2.0, IDE and CLI) when a reply ends. Never
    runs `agy`; it only touches `requests/refresh-request` when the numbers are older than the chosen interval,
    and always prints `{}`.

No email addresses, account IDs, credentials, prompts or conversation text are ever written.
"""
import datetime
import glob
import json
import os
import shutil
import stat
from contextlib import contextmanager
import subprocess
import sys
import tempfile

HOME = os.path.expanduser("~")
OUT_DIR = os.path.join(HOME, ".gemini", "nommeter")
OUT_FILE = os.path.join(OUT_DIR, "antigravity-limits.json")
# The only place Nommeter may write. This script itself lives outside ~/.gemini/nommeter/ (see install.sh),
# so the sandboxed app can never change code that runs outside its sandbox.
REQUEST_FILE = os.path.join(OUT_DIR, "requests", "refresh-request")
INTERVAL_FILE = os.path.join(OUT_DIR, "requests", "refresh-minutes")
MIN_REQUESTED_SECONDS = 60
MIN_REFRESH_SECONDS = 15 * 60
AGY_TIMEOUT_SECONDS = 15

TRANSCRIPT_GLOBS = (
    os.path.join(HOME, ".gemini", "antigravity", "brain", "*", ".system_generated", "logs", "transcript.jsonl"),
    os.path.join(HOME, ".gemini", "antigravity-cli", "brain", "*", ".system_generated", "logs", "transcript.jsonl"),
    os.path.join(HOME, ".gemini", "antigravity-ide", "brain", "*", ".system_generated", "logs", "transcript.jsonl"),
)


def now_utc():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)


def iso_utc(dt):
    return dt.astimezone(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def parse_iso(value):
    if not isinstance(value, str) or not value:
        return None
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    try:
        dt = datetime.datetime.fromisoformat(text)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=datetime.timezone.utc)
    return dt.astimezone(datetime.timezone.utc)


def clean_fraction(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if value < 0 or value > 1:
        return None
    return float(value)


def window_minutes(window_name, bucket_id):
    w = (window_name or "").lower()
    b = (bucket_id or "").lower()
    if w in ("5h", "five_hour", "five-hour") or b.endswith("-5h") or "5h" in b:
        return 300
    if w in ("weekly", "7d", "seven_day", "seven-day") or "weekly" in b or "7d" in b:
        return 10080
    return None


def group_meta(group_name, bucket_id):
    raw = (group_name or "").strip()
    b = (bucket_id or "").lower()
    if b.startswith("gemini") or "gemini" in raw.lower():
        return ("gemini", raw or "Gemini Models")
    if b.startswith("3p") or "claude" in raw.lower() or "gpt" in raw.lower():
        return ("3p", raw or "Claude and GPT models")
    prefix = b.split("-")[0] if "-" in b else (b or "other")
    return (prefix, raw or prefix.capitalize())


def order_groups(groups_by_id):
    preferred = ["gemini", "3p"]
    keys = [k for k in preferred if k in groups_by_id] + sorted(k for k in groups_by_id if k not in preferred)
    out = []
    for k in keys:
        g = groups_by_id[k]
        windows = sorted(g["windows"], key=lambda w: (w["windowMinutes"], w["id"]))
        if windows:
            out.append({"id": g["id"], "name": g["name"], "windows": windows})
    return out


def load_existing():
    try:
        with open(OUT_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except (OSError, ValueError):
        return None


def write_snapshot(groups, source, plan=None):
    os.makedirs(OUT_DIR, mode=0o700, exist_ok=True)
    stamp = iso_utc(now_utc())
    existing = load_existing()
    if not plan and isinstance(existing, dict) and isinstance(existing.get("plan"), str):
        plan = existing["plan"]
    payload = {
        "format": 1,
        "source": source,
        "updatedAt": stamp,
        "checkedAt": stamp,
        "groups": groups,
    }
    if plan:
        payload["plan"] = plan
    fd, tmp_path = tempfile.mkstemp(prefix=".antigravity-limits-", suffix=".tmp", dir=OUT_DIR)
    try:
        os.chmod(tmp_path, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(payload, f, indent=2)
            f.write("\n")
        os.replace(tmp_path, OUT_FILE)
    finally:
        if os.path.exists(tmp_path):
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def find_agy():
    for candidate in (
        os.path.join(HOME, ".local", "bin", "agy"),
        shutil.which("agy"),
        "/opt/homebrew/bin/agy",
        "/usr/local/bin/agy",
    ):
        if candidate and os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


def latest_transcript_mtime():
    newest = 0.0
    for pattern in TRANSCRIPT_GLOBS:
        for path in glob.glob(pattern):
            try:
                m = os.path.getmtime(path)
                if m > newest:
                    newest = m
            except OSError:
                continue
    return newest


def should_refresh_if_active():
    existing = load_existing()
    if not existing or not existing.get("groups"):
        return True
    now = now_utc()
    checked = parse_iso(existing.get("checkedAt")) or parse_iso(existing.get("updatedAt"))
    if checked is None:
        return True
    if (now - checked).total_seconds() < MIN_REFRESH_SECONDS:
        return False
    # Refresh if any recorded reset time has elapsed.
    for g in existing.get("groups", []):
        for w in g.get("windows", []):
            reset = parse_iso(w.get("resetsAt"))
            if reset is not None and reset <= now:
                return True
    # Otherwise refresh only if local Antigravity transcripts were updated after the last snapshot.
    updated = parse_iso(existing.get("updatedAt")) or checked
    newest = latest_transcript_mtime()
    return newest > updated.timestamp()


def parse_usage_json(data):
    cmd = data.get("command") if isinstance(data, dict) else None
    body = cmd.get("data") if isinstance(cmd, dict) else None
    raw_groups = body.get("groups") if isinstance(body, dict) else None
    if not isinstance(raw_groups, list):
        return []
    groups_by_id = {}
    for g in raw_groups:
        if not isinstance(g, dict):
            continue
        g_name = g.get("name")
        for b in g.get("buckets") or []:
            if not isinstance(b, dict):
                continue
            bid = b.get("id")
            frac = clean_fraction(b.get("remaining_fraction"))
            mins = window_minutes(b.get("window"), bid)
            if not isinstance(bid, str) or frac is None or mins is None:
                continue
            gid, display_name = group_meta(g_name, bid)
            entry = {
                "id": bid,
                "windowMinutes": mins,
                "percentUsed": round(max(0.0, min(100.0, (1.0 - frac) * 100.0)), 2),
            }
            reset = parse_iso(b.get("reset_time"))
            if reset is not None:
                entry["resetsAt"] = iso_utc(reset)
            bucket_group = groups_by_id.setdefault(gid, {"id": gid, "name": display_name, "windows": []})
            bucket_group["windows"].append(entry)
    return order_groups(groups_by_id)


@contextmanager
def request_file(path, write=False):
    """Pin the directory and inspect the open descriptor before reading or truncating."""
    directory, name = os.path.split(path)
    parent = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        mode = os.O_WRONLY | os.O_CREAT if write else os.O_RDONLY
        fd = os.open(name, mode | os.O_NONBLOCK | os.O_NOFOLLOW, 0o600, dir_fd=parent)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid():
                raise OSError("Invalid request file")
            yield fd, info
        finally:
            os.close(fd)
    finally:
        os.close(parent)


def configured_interval_seconds():
    """The refresh interval chosen in Nommeter, else the 15-minute default."""
    try:
        with request_file(INTERVAL_FILE) as (fd, info):
            if info.st_size > 16:
                return MIN_REFRESH_SECONDS
            minutes = int(os.read(fd, 17).strip())
    except (OSError, ValueError):
        return MIN_REFRESH_SECONDS
    return minutes * 60 if minutes in (5, 15, 30, 60) else MIN_REFRESH_SECONDS


def run_hook_stop():
    """Fast and fail-open: asks for a refresh only when the numbers are old, then always prints {}."""
    try:
        try:
            sys.stdin.read()
        except Exception:
            pass
        now = now_utc()
        existing = load_existing()
        checked = None
        if isinstance(existing, dict):
            checked = parse_iso(existing.get("checkedAt")) or parse_iso(existing.get("updatedAt"))
        if checked is None or (now - checked).total_seconds() >= configured_interval_seconds():
            with request_file(REQUEST_FILE, write=True) as (fd, info):
                if info.st_size == 0 or now.timestamp() - info.st_mtime >= MIN_REQUESTED_SECONDS:
                    # Keep the inode watched by launchd.
                    os.ftruncate(fd, 0)
                    os.write(fd, (iso_utc(now) + "\n").encode("ascii"))
    except Exception:
        pass
    sys.stdout.write("{}\n")
    sys.stdout.flush()
    return 0


def should_refresh_requested():
    """Only when a request arrived after the last check, and not more than once a minute."""
    try:
        with request_file(REQUEST_FILE) as (_, info):
            requested = info.st_mtime
    except OSError:
        return False
    existing = load_existing()
    checked = parse_iso(existing.get("checkedAt")) if isinstance(existing, dict) else None
    if checked is None:
        return True
    if requested <= checked.timestamp():
        return False
    return (now_utc() - checked).total_seconds() >= MIN_REQUESTED_SECONDS


def run_refresh(if_active=False, requested=False):
    if if_active and not should_refresh_if_active():
        return 0
    if requested and not should_refresh_requested():
        return 0
    agy = find_agy()
    if not agy:
        return 1
    try:
        proc = subprocess.run(
            [agy, "usage", "--json"],
            capture_output=True,
            text=True,
            timeout=AGY_TIMEOUT_SECONDS,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return 1
    if proc.returncode != 0 or not proc.stdout:
        return 1
    try:
        data = json.loads(proc.stdout)
    except ValueError:
        return 1
    groups = parse_usage_json(data)
    if not groups:
        return 1
    write_snapshot(groups, source="agy-usage")
    return 0


def run_statusline():
    raw = sys.stdin.read()
    if not raw.strip():
        return 0
    try:
        data = json.loads(raw)
    except ValueError:
        return 0
    if not isinstance(data, dict):
        return 0
    quota = data.get("quota")
    plan = data.get("plan_tier") if isinstance(data.get("plan_tier"), str) else None
    if not isinstance(quota, dict) or not quota:
        return 0
    groups_by_id = {}
    for bid, item in quota.items():
        if not isinstance(bid, str) or not isinstance(item, dict) or item.get("disabled") is True:
            continue
        frac = clean_fraction(item.get("remaining_fraction"))
        mins = window_minutes(None, bid)
        if frac is None or mins is None:
            continue
        gid, display_name = group_meta(None, bid)
        entry = {
            "id": bid,
            "windowMinutes": mins,
            "percentUsed": round(max(0.0, min(100.0, (1.0 - frac) * 100.0)), 2),
        }
        reset = parse_iso(item.get("reset_time"))
        if reset is None and isinstance(item.get("reset_in_seconds"), (int, float)) and item["reset_in_seconds"] > 0:
            reset = now_utc() + datetime.timedelta(seconds=float(item["reset_in_seconds"]))
        if reset is not None:
            entry["resetsAt"] = iso_utc(reset)
        bucket_group = groups_by_id.setdefault(gid, {"id": gid, "name": display_name, "windows": []})
        bucket_group["windows"].append(entry)
    groups = order_groups(groups_by_id)
    if groups:
        write_snapshot(groups, source="agy-statusline", plan=plan)
    return 0


def main():
    args = sys.argv[1:]
    if not args or args[0] == "refresh":
        return run_refresh(if_active="--if-active" in args[1:], requested="--requested" in args[1:])
    if args[0] == "statusline":
        return run_statusline()
    if args[0] == "hook-stop":
        return run_hook_stop()
    sys.stderr.write("usage: antigravity-limits.py [refresh [--requested | --if-active] | statusline | hook-stop]\n")
    return 2


if __name__ == "__main__":
    sys.exit(main())
