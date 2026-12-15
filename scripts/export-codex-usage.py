#!/usr/bin/env python3
"""Extract Codex usage on the machine holding the logs; write only metadata to stdout."""
import argparse
from contextlib import contextmanager
import json
import os
from pathlib import Path
import subprocess
import sys


@contextmanager
def open_log(path):
    if path.suffix == ".zst":
        with subprocess.Popen(["zstd", "-qdc", "--", str(path)], stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL) as process:
            yield process.stdout
            if process.wait() != 0:
                raise OSError("Compressed log could not be read")
    else:
        with path.open("rb") as stream:
            yield stream


def metadata(timestamp, model, usage, **identity):
    input_tokens = usage.get("input_tokens", 0)
    output = usage.get("output_tokens", 0)
    cached = usage.get("cached_input_tokens", 0)
    if not all(type(value) is int and value >= 0 for value in (input_tokens, output, cached)):
        return None
    if not timestamp or not model or model in ("unknown", "codex-auto-review") or not input_tokens + output:
        return None
    return dict(timestamp=timestamp, model=model, input=input_tokens, cached=min(cached, input_tokens),
                output=output, **identity)


def scan(path):
    modern, legacy = [], []
    has_records = False
    model, cumulative = None, None
    models = {}
    with open_log(path) as stream:
        for line in stream:
            if not any(marker in line for marker in
                       (b'"turn_context"', b'"token_usage_record"', b'"token_count"')):
                continue
            try:
                event = json.loads(line)
            except (UnicodeError, ValueError):
                continue
            payload = event.get("payload") or {}
            kind = event.get("type")
            timestamp = event.get("timestamp")
            if kind == "turn_context":
                model = payload.get("model")
                if payload.get("turn_id"):
                    models[payload["turn_id"]] = model
            elif kind == "token_usage_record":
                has_records = True
                usage = payload.get("usage")
                if usage:
                    response_model = (models.get(payload.get("turn_id")) or models.get(payload.get("root_turn_id"))
                                      or payload.get("model") or model)
                    modern.append(metadata(timestamp, response_model, usage,
                                           responseID=payload.get("response_id"), total=usage.get("total_tokens")))
            elif not has_records and kind == "event_msg" and payload.get("type") == "token_count":
                info = payload.get("info") or {}
                total = (info.get("total_token_usage") or {}).get("total_tokens")
                usage = info.get("last_token_usage")
                if type(total) is int and total != cumulative and usage:
                    cumulative = total
                    legacy.append(metadata(timestamp, model, usage, cumulative=total))
    return [row for row in (modern if has_records else legacy) if row is not None]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--codex-home", type=Path,
                        default=Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex"))
    args = parser.parse_args()
    rows, skipped = [], 0
    for folder in ("sessions", "archived_sessions"):
        for path in sorted((args.codex_home.expanduser() / folder).rglob("rollout-*")):
            if not path.name.endswith((".jsonl", ".jsonl.zst")) or not path.is_file():
                continue
            try:
                rows.extend(scan(path))
            except (OSError, TypeError, ValueError, AttributeError):
                skipped += 1
    json.dump(dict(version=1, skippedFiles=skipped, rows=rows), sys.stdout, separators=(",", ":"))
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
