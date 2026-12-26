#!/usr/bin/env python3
"""Create and run a deterministic history write benchmark on frozen or current sources."""

import argparse
import json
import os
import shutil
import statistics
import subprocess
import time
from datetime import datetime, timedelta
from pathlib import Path


HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
PYTHON = PROJECT / "temp/mac-validation-venv/bin/python"
START = datetime(2026, 10, 31, 0, 0, 0)


def timestamp(value):
    return value.timestamp()


def next_monday(value):
    days = 7 - value.weekday()
    target = (value + timedelta(days=days)).replace(hour=13, minute=33, second=25, microsecond=0)
    return target


def make_seed(path):
    hours = {}
    for index in range(400):
        at = START - timedelta(hours=400-index)
        reset = next_monday(at)
        row = {
            "date": at.strftime("%Y-%m-%d"),
            "at": timestamp(at),
            "used": 20 + (index % 80) * 0.5,
            "reset": timestamp(reset),
            "duration": 10080,
            "limitId": "codex",
        }
        hours[str(int(timestamp(at) // 3600))] = row

    sessions = {}
    first_monday = datetime(2026, 10, 5, 0, 0, 0)
    per_cycle = 13334
    for index in range(40000):
        cycle = min(2, index // per_cycle)
        within = index % per_cycle
        at = first_monday + timedelta(days=7*cycle, seconds=within*4)
        reset = first_monday + timedelta(days=7*(cycle+1))
        sessions["synthetic:{:05d}".format(index)] = {
            "at": timestamp(at),
            "used": 35 + (within % 6000) / 1000,
            "reset": timestamp(reset),
            "duration": 10080,
            "limitId": "codex",
            "source": "session",
        }

    days = {}
    for offset in range(40, 0, -1):
        day = (START - timedelta(days=offset)).strftime("%Y-%m-%d")
        day_start = datetime.fromisoformat(day)
        reset = next_monday(day_start)
        days[day] = {
            "date": day,
            "firstAt": timestamp(day_start),
            "firstUsedPercent": 20,
            "firstReset": timestamp(reset),
            "lastAt": timestamp(day_start + timedelta(hours=23)),
            "lastUsedPercent": 24,
            "lastReset": timestamp(reset),
            "longDurationMins": 10080,
            "limitId": "codex",
            "samples": 5,
            "observedQuotaPoints": 4,
            "tokens": 10000 + offset,
            "tokensUpdatedAt": timestamp(day_start + timedelta(hours=23)),
            "partial": True,
        }

    activities = {}
    activity_threads = []
    for index in range(400):
        day = (START - timedelta(days=index % 40)).strftime("%Y-%m-%d")
        at = datetime.fromisoformat(day) + timedelta(minutes=index % 1440)
        row = {
            "id": "task-{:04d}".format(index),
            "title": "Synthetic task {:04d}".format(index),
            "project": "synthetic",
            "cwd": "/synthetic/project",
            "date": day,
            "updatedDay": day,
            "updatedAt": timestamp(at),
            "firstObservedAt": timestamp(at),
            "lastObservedAt": timestamp(START),
            "inferred": False,
        }
        activities.setdefault(day, {})[row["id"]] = row
        if index < 100:
            activity_threads.append(row)

    last_at = timestamp(START - timedelta(hours=1))
    last_reset = timestamp(next_monday(START - timedelta(hours=1)))
    last_sample = {
        "date": (START-timedelta(hours=1)).strftime("%Y-%m-%d"),
        "at": last_at,
        "used": 34,
        "reset": last_reset,
        "duration": 10080,
        "limitId": "codex",
    }
    profile = {
        "days": days,
        "lastSample": last_sample,
        "hourlySamples": hours,
        "sessionQuotaSamples": sessions,
        "quotaObservation": {
            "at": last_at,
            "date": last_sample["date"],
            "used": 34,
            "reset": last_reset,
            "duration": 10080,
            "limitId": "codex",
            "source": "refresh",
        },
        "recentQuotaSamples": [{"at": last_at, "date": last_sample["date"], "used": 34,
                                "reset": last_reset, "duration": 10080, "limitId": "codex", "source": "refresh"}],
        "quotaBaselines": {},
        "resetEvents": {},
        "legacyResetEvents": {},
        "activityDays": activities,
        "activityHistoryStartedAt": timestamp(START-timedelta(days=40)),
        "activity": {"threads": activity_threads, "updatedAt": timestamp(START), "lookbackDays": 180, "truncated": False},
        "tokenSummary": {"lifetimeTokens": 4000000},
        "tokensCheckedAt": timestamp(START-timedelta(minutes=5)),
        "quotaMathVersion": 2,
    }
    data = {"version": 1, "accounts": {"synthetic-account": profile}}
    path.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    return {
        "seedBytes": path.stat().st_size,
        "sessionQuotaSamples": len(sessions),
        "hourlySamples": len(hours),
        "tokenDays": sum("tokens" in day for day in days.values()),
        "activityRows": sum(len(rows) for rows in activities.values()),
    }


def median_results(rows):
    return {
        "secondsMedian": statistics.median(row["seconds"] for row in rows),
        "writeBytesMedian": statistics.median(row["writeBytes"] for row in rows),
        "peakRSSBytesMedian": statistics.median(row["peakRSSBytes"] for row in rows),
        "cardFullSecondsMedian": statistics.median(row["cardFullSeconds"] for row in rows),
        "cardSlimSecondsMedian": statistics.median(row["cardSlimSeconds"] for row in rows),
        "cardNetPoints": rows[0]["cardNetPoints"],
        "cardNetPointsEqual": all(row["cardNetPoints"] == rows[0]["cardNetPoints"] for row in rows),
        "refreshes": rows[0]["refreshes"],
        "repeats": len(rows),
        "raw": rows,
    }


def compile_native(source, binary):
    command = [
        "xcrun", "clang", "-fobjc-arc", "-O2", "-framework", "Cocoa", "-framework", "JavaScriptCore",
        "-I", str(source / "Sources"), str(HERE / "native_perf_probe.m"),
        str(source / "Sources/Usage.m"), str(source / "Sources/Analysis.m"),
        str(source / "Sources/SessionQuota.m"), "-o", str(binary),
    ]
    subprocess.run(command, check=True, cwd=PROJECT)


def run_probe(command, env):
    completed = subprocess.run(command, check=True, text=True, capture_output=True, cwd=PROJECT, env=env)
    return json.loads(completed.stdout.strip().splitlines()[-1])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True, help="project root or frozen baseline root")
    parser.add_argument("--label", required=True)
    parser.add_argument("--repeats", type=int, default=3)
    args = parser.parse_args()
    os.environ["TZ"] = "Asia/Shanghai"
    time.tzset()
    source = args.source.resolve()
    report_dir = PROJECT / "reports/performance-20261031"
    report_dir.mkdir(parents=True, exist_ok=True)
    work = PROJECT / "temp/performance-20261031/work" / args.label
    if work.exists():
        shutil.rmtree(work)
    work.mkdir(parents=True, exist_ok=True)
    seed = work / "synthetic-history.json"
    inputs = make_seed(seed)
    binary = work / "native-perf"
    compile_native(source, binary)

    env = os.environ.copy()
    env["TZ"] = "Asia/Shanghai"
    native_rows, python_rows = [], []
    for repeat in range(args.repeats):
        native_history = work / "native-{:02d}.json".format(repeat)
        native_rows.append(run_probe([str(binary), str(seed), str(native_history)], env))
        python_history = work / "python-{:02d}.json".format(repeat)
        python_rows.append(run_probe([
            str(PYTHON), "-B", str(HERE / "python_perf_probe.py"),
            "--source", str(source), "--seed", str(seed), "--history", str(python_history),
        ], env))

    result = {
        "label": args.label,
        "source": str(source),
        "input": inputs,
        "nativeMac": median_results(native_rows),
        "windowsPortablePython": median_results(python_rows),
    }
    output = report_dir / (args.label + ".json")
    output.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"result": str(output), "input": inputs, "native": result["nativeMac"], "windows": result["windowsPortablePython"]}, ensure_ascii=False))


if __name__ == "__main__":
    main()
