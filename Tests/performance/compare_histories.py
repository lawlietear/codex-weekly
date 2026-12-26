#!/usr/bin/env python3
"""Compare full isolated history JSON files from baseline and optimized runs."""

import hashlib
import json
import math
from decimal import Decimal
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[2]
WORK = PROJECT / "temp/performance-20261031/work"
REPORTS = PROJECT / "reports/performance-20261031"


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def canonical(value):
    return json.dumps(normalize(value), ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def normalize(value):
    if isinstance(value, bool) or value is None or isinstance(value, str):
        return value
    if isinstance(value, (int, float)):
        if isinstance(value, float) and not math.isfinite(value):
            raise ValueError("non-finite JSON value")
        number = Decimal(str(value))
        text = "0" if not number else number.normalize().to_eng_string()
        return {"$number": text}
    if isinstance(value, list):
        return [normalize(item) for item in value]
    if isinstance(value, dict):
        return {key: normalize(item) for key, item in value.items()}
    raise TypeError(type(value).__name__)


def json_equal(left, right):
    if isinstance(left, bool) or isinstance(right, bool):
        return type(left) is type(right) and left == right
    if left is None or right is None or isinstance(left, str) or isinstance(right, str):
        return type(left) is type(right) and left == right
    if isinstance(left, (int, float)) and isinstance(right, (int, float)):
        return left == right
    if isinstance(left, list) and isinstance(right, list):
        return len(left) == len(right) and all(json_equal(a, b) for a, b in zip(left, right))
    if isinstance(left, dict) and isinstance(right, dict):
        return left.keys() == right.keys() and all(json_equal(left[key], right[key]) for key in left)
    return type(left) is type(right) and left == right


def evidence(left, right):
    a, b = read_json(left), read_json(right)
    ca, cb = canonical(a), canonical(b)
    return {
        "equal": json_equal(a, b),
        "leftPath": str(left.relative_to(PROJECT)),
        "rightPath": str(right.relative_to(PROJECT)),
        "canonicalSHA256": {
            "left": hashlib.sha256(ca).hexdigest(),
            "right": hashlib.sha256(cb).hexdigest(),
        },
        "canonicalBytes": {"left": len(ca), "right": len(cb)},
    }


def main():
    data = {}
    for label in ("baseline", "optimized"):
        data[label] = {
            "nativeVsPortable": evidence(WORK / label / "native-02.json", WORK / label / "python-02.json"),
            "seedBytes": (WORK / label / "synthetic-history.json").stat().st_size,
        }
    data["baselineVsOptimized"] = {
        engine: evidence(WORK / "baseline" / f"{engine}-02.json", WORK / "optimized" / f"{engine}-02.json")
        for engine in ("native", "python")
    }
    data["sameSyntheticSeed"] = evidence(
        WORK / "baseline" / "synthetic-history.json",
        WORK / "optimized" / "synthetic-history.json",
    )
    if not data["sameSyntheticSeed"]["equal"]:
        raise SystemExit("synthetic seed differs across runs")
    for label in ("baseline", "optimized"):
        if not data[label]["nativeVsPortable"]["equal"]:
            raise SystemExit(f"{label} native and portable histories differ")
    for engine, result in data["baselineVsOptimized"].items():
        if not result["equal"]:
            raise SystemExit(f"{engine} baseline and optimized histories differ")
    output = REPORTS / "history-json-equivalence.json"
    output.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"output": str(output), "sameSeed": data["sameSyntheticSeed"]["equal"],
                      "nativeHistoryEqual": data["baselineVsOptimized"]["native"]["equal"],
                      "portableHistoryEqual": data["baselineVsOptimized"]["python"]["equal"],
                      "crossPlatformBaselineEqual": data["baseline"]["nativeVsPortable"]["equal"],
                      "crossPlatformOptimizedEqual": data["optimized"]["nativeVsPortable"]["equal"]},
                     ensure_ascii=False))


if __name__ == "__main__":
    main()
