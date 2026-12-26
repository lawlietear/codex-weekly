#!/usr/bin/env python3
"""Run one isolated 13-refresh benchmark with a selected source checkout."""

import argparse
import importlib
import json
import os
import resource
import sys
import time
import statistics
from datetime import datetime
from pathlib import Path


def stamp(text):
    return datetime.fromisoformat(text).timestamp()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--seed", type=Path, required=True)
    parser.add_argument("--history", type=Path, required=True)
    args = parser.parse_args()
    os.environ["TZ"] = "Asia/Shanghai"
    if hasattr(time, "tzset"):
        time.tzset()
    sys.path.insert(0, str(args.source / "Windows"))
    module = importlib.import_module("usage_history")
    args.history.parent.mkdir(parents=True, exist_ok=True)
    args.history.write_bytes(args.seed.read_bytes())
    history = module.UsageHistory(args.history)
    start = stamp("2026-10-31 00:00:00")
    reset = stamp("2026-11-02 13:33:25")
    byte_total = 0
    write_count = 0
    original = module.atomic_write

    def measured_write(path, text):
        nonlocal byte_total, write_count
        encoded = text.encode("utf-8")
        byte_total += len(encoded)
        write_count += 1
        return original(path, text)

    module.atomic_write = measured_write
    begin = time.perf_counter()
    for index in range(13):
        at = start + index * 300
        usage = {
            "accountKey": "synthetic-account",
            "limitId": "codex",
            "usedPercent": 35.0 + (index % 7) * 0.13,
            "resetsAt": reset,
            "windowDurationMins": 10080,
        }
        if history.is_record_due(at, "synthetic-account"):
            history.record_usage(usage, at)
        else:
            history.observe_usage(usage, at)
    elapsed = time.perf_counter() - begin
    peak_rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * (1 if sys.platform == "darwin" else 1024)
    profile = history.data["accounts"]["synthetic-account"]
    quota = profile["quotaObservation"]
    now = quota["at"]
    from usage_history import quota_game_status
    full = quota_game_status(profile, quota, now)["netPoints"]
    slim = quota_game_status(None, quota, now)["netPoints"]
    if full != slim:
        raise AssertionError("card netPoints changed when history is omitted")
    full_times, slim_times = [], []
    for _ in range(3):
        begin = time.perf_counter()
        quota_game_status(profile, quota, now)
        full_times.append(time.perf_counter() - begin)
        begin = time.perf_counter()
        quota_game_status(None, quota, now)
        slim_times.append(time.perf_counter() - begin)
    print(json.dumps({
        "seconds": elapsed,
        "refreshes": 13,
        "writes": write_count,
        "writeBytes": byte_total,
        "finalBytes": args.history.stat().st_size,
        "peakRSSBytes": peak_rss,
        "cardFullSeconds": statistics.median(full_times),
        "cardSlimSeconds": statistics.median(slim_times),
        "cardNetPoints": full,
    }, separators=(",", ":")))


if __name__ == "__main__":
    main()
