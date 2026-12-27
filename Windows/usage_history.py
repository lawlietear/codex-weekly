"""Local hourly history and the shared, offline HTML analysis format."""

import base64
import copy
import hashlib
import json
import math
import os
import sys
import threading
from datetime import date, datetime, timedelta
from pathlib import Path
import quota_math


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def account_key(account):
    if not isinstance(account, dict) or account.get("type") != "chatgpt":
        return None
    identity = account.get("id") or account.get("email")
    return hashlib.sha256(identity.encode("utf-8")).hexdigest() if isinstance(identity, str) and identity else None


def data_directory():
    return Path(os.environ.get("LOCALAPPDATA") or Path.home()) / "CodexWeekly"


def analysis_resources():
    if getattr(sys, "frozen", False):
        return Path(sys._MEIPASS) / "Resources"
    return Path(__file__).resolve().parent.parent / "Resources"


def atomic_write(path, text):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    try:
        with temporary.open("w", encoding="utf-8", newline="") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        if temporary.exists():
            temporary.unlink()


def _valid_history(data):
    if not isinstance(data, dict) or data.get("version") != 1 or not isinstance(data.get("accounts"), dict):
        return False
    for profile in data["accounts"].values():
        if not isinstance(profile, dict) or not isinstance(profile.get("days"), dict):
            return False
        for key in ("tokenSummary", "activityDays", "quotaObservation", "lastSample", "activity"):
            if key in profile and not isinstance(profile[key], dict):
                return False
        for key in ("hourlySamples", "sessionQuotaSamples", "quotaBaselines", "resetEvents", "legacyResetEvents"):
            rows = profile.get(key, {})
            if not isinstance(rows, dict) or any(not isinstance(row, dict) for row in rows.values()):
                return False
        if any(not number(row.get("at")) for row in profile.get("quotaBaselines", {}).values()):
            return False
        recent = profile.get("recentQuotaSamples", [])
        if not isinstance(recent, list) or any(not isinstance(row, dict) for row in recent):
            return False
        activity = profile.get("activity")
        if activity is not None and not isinstance(activity.get("threads"), list):
            return False
        if any(not isinstance(rows, dict) or any(not isinstance(row, dict) for row in rows.values()) for rows in profile.get("activityDays", {}).values()):
            return False
        sample = profile.get("lastSample")
        if sample is not None and (
            not isinstance(sample.get("date"), str)
            or not isinstance(sample.get("limitId"), str)
            or not all(number(sample.get(k)) for k in ("at", "used", "duration"))
        ):
            return False
        observation=profile.get("quotaObservation")
        if observation is not None and (not isinstance(observation.get("date"),str) or not isinstance(observation.get("limitId"),str) or not all(number(observation.get(k)) for k in ("at","used","duration"))):
            return False
        for day, row in profile["days"].items():
            if not isinstance(row, dict) or row.get("date") != day:
                return False
            for field in ("samples", "observedQuotaPoints", "tokens", "firstAt", "lastAt", "lastUsedPercent", "longDurationMins"):
                if field in row and not number(row[field]):
                    return False
    return True


def _retain_activity(profile, activity, timestamp):
    today = datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d")
    if "activityDays" not in profile:
        profile["activityDays"] = {}
        profile["activityHistoryStartedAt"] = timestamp
        _retain_activity(profile, profile.get("activity", {}), timestamp)
    for task in activity.get("threads", []):
        if not isinstance(task, dict) or not isinstance(task.get("id"), str) or not isinstance(task.get("updatedDay"), str):
            continue
        day = task["updatedDay"]
        records = profile["activityDays"].setdefault(day, {})
        previous = records.get(task["id"], {})
        if previous.get("updatedAt", 0) > task.get("updatedAt", 0):
            continue
        row = copy.deepcopy(task)
        row.update(date=day, firstObservedAt=previous.get("firstObservedAt", timestamp), lastObservedAt=timestamp,
                   inferred=previous.get("inferred", day != today))
        records[task["id"]] = row


def collection_status(profile, timestamp):
    profile = profile or {}
    saved = profile.get("lastSample", {}).get("at")
    stamp = datetime.fromtimestamp(saved).strftime("%m-%d %H:%M") if number(saved) else "尚未保存"
    age = max(0, int((timestamp - saved) / 60)) if number(saved) else None
    continuity = "距保存 {} 分钟，请检查程序是否持续运行".format(age) if age is not None and age > 75 else "每小时保存"
    return "历史保存：{} · {}".format(stamp, continuity)


def sampling_growth_text(profile, timestamp):
    day = datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d")
    row = (profile or {}).get("days", {}).get(day, {})
    if row.get("quotaChanged"):
        return "采样期间额度口径有变，仅保留快照"
    if not row.get("samples"):
        return "采样增长：尚未保存（非全天用量）"
    if not number(row.get("observedQuotaPoints")):
        return "采样增长：尚无有效周额度增长记录（非全天用量）"
    first = datetime.fromtimestamp(row["firstAt"]).strftime("%m-%d %H:%M")
    last = datetime.fromtimestamp(row["lastAt"]).strftime("%m-%d %H:%M")
    return "采样增长：{:.2f} 百分点（非全天用量）\n{} 至 {} · 已保存的部分记录".format(row["observedQuotaPoints"], first, last)


def daily_quota_status(profile, quota, timestamp):
    return quota_math.daily_quota_status(quota_math.math_data(profile,quota,timestamp),quota)


def quota_game_status(profile, quota, timestamp):
    return quota_math.quota_game_status(quota_math.math_data(profile,quota,timestamp),quota,timestamp)


def _history_transaction(data, key, recording=False):
    # Copy only branches written by this transaction; publish after atomic_write.
    next_data = dict(data)
    accounts = next_data["accounts"] = dict(data["accounts"])
    profile = accounts[key] = dict(accounts.get(key, {"days": {}}))
    if recording:
        profile["days"] = {day: dict(row) for day, row in profile["days"].items()}
        profile["hourlySamples"] = dict(profile.get("hourlySamples", {}))
        if "activityDays" in profile:
            profile["activityDays"] = {day: dict(rows) for day, rows in profile["activityDays"].items()}
        if "tokenSummary" in profile:
            profile["tokenSummary"] = dict(profile["tokenSummary"])
    return next_data


def _observe_quota(profile, usage, timestamp):
    q=dict(at=timestamp,date=datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d"),used=usage["usedPercent"],reset=usage.get("resetsAt"),duration=usage["windowDurationMins"],limitId=usage["limitId"],source="refresh")
    if profile.get("quotaMathVersion") != 2:
        profile["legacyResetEvents"] = copy.deepcopy(profile.get("resetEvents",{}))
        profile["quotaMathVersion"] = 2
    if isinstance(usage.get("sessionQuotaSamples"),list):
        saved = profile["sessionQuotaSamples"] = dict(profile.get("sessionQuotaSamples",{}))
        for sample in usage["sessionQuotaSamples"]:
            identity = "{}:{}:{}:{}".format(sample["limitId"],sample["at"],sample["reset"],sample["used"])
            saved[identity] = sample
    recent = list(profile.get("recentQuotaSamples",[]))
    if not recent and profile.get("quotaObservation"):
        recent.append(profile["quotaObservation"])
    profile["recentQuotaSamples"] = (recent+[q])[-2:]
    midnight = datetime.fromtimestamp(timestamp).replace(hour=0,minute=0,second=0,microsecond=0)
    baselines = profile["quotaBaselines"] = dict(profile.get("quotaBaselines",{}))
    for boundary in (midnight,midnight+timedelta(days=1)):
        distance = abs(timestamp-boundary.timestamp())
        day = boundary.strftime("%Y-%m-%d")
        old = baselines.get(day)
        if distance<=600 and (old is None or distance<abs(old["at"]-boundary.timestamp())):
            baselines[day] = q
    profile["quotaObservation"] = q
    profile["resetEvents"] = {e["id"]:e for e in quota_math.reset_history(quota_math.math_data(profile,q,timestamp))}


class UsageHistory:
    def __init__(self, path=None):
        self.path = Path(path) if path is not None else data_directory() / "history.json"
        self.lock = threading.RLock()
        self.data = {"version": 1, "accounts": {}}
        self.load_error = None
        try:
            saved = json.loads(self.path.read_text(encoding="utf-8"))
            if not _valid_history(saved):
                raise ValueError("历史文件格式无效")
            self.data = saved
        except FileNotFoundError:
            pass
        except (OSError, ValueError) as exc:
            self.load_error = "{}，已保留原文件并停止写入；请备份后移走该文件再重试".format(exc)

    def profile(self, key):
        with self.lock:
            return copy.deepcopy(self.data["accounts"].get(key))

    def profile_metadata(self, key):
        with self.lock:
            profile = self.data["accounts"].get(key, {})
            return {"lastSample": dict(profile.get("lastSample", {})),
                    "hasActivity": bool(profile.get("activity")),
                    "resetEventCount": len(profile.get("resetEvents", {}))}

    def is_record_due(self, timestamp, key):
        with self.lock:
            profile = self.data["accounts"].get(key, {})
            return (
                "hourlySamples" not in profile or not profile.get("lastSample")
                or timestamp - profile["lastSample"]["at"] >= 3600
            )

    def record_usage(self, usage, timestamp):
        with self.lock:
            if self.load_error:
                raise ValueError(self.load_error)
            key = usage.get("accountKey")
            if not key:
                raise ValueError(usage.get("historyError") or "无法识别账户，未保存历史")
            if not self.is_record_due(timestamp, key):
                return False
            next_data = _history_transaction(self.data, key, recording=True)
            profile = next_data["accounts"][key]
            _observe_quota(profile,usage,timestamp)
            days = profile["days"]
            day = datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d")
            used = usage["usedPercent"]
            duration = usage["windowDurationMins"]
            limit_id = usage["limitId"]
            reset = usage.get("resetsAt")
            row = days.setdefault(day, {"date": day, "observedQuotaPoints": 0, "samples": 0, "partial": True})
            if "firstAt" not in row:
                row.update(firstAt=timestamp, firstUsedPercent=used, firstReset=reset)
            row.update(lastAt=timestamp, lastUsedPercent=used, longDurationMins=duration, limitId=limit_id, samples=row.get("samples", 0) + 1)
            row["lastReset"] = reset
            if number(usage.get("shortTermUsedPercent")):
                row["shortUsedPercent"] = usage["shortTermUsedPercent"]
            else:
                row.pop("shortUsedPercent", None)
            sample = {"date": day, "at": timestamp, "used": used, "reset": reset, "duration": duration, "limitId": limit_id}
            profile["lastSample"] = sample.copy()
            if number(usage.get("shortTermUsedPercent")):
                sample["shortUsedPercent"] = usage["shortTermUsedPercent"]
            profile["hourlySamples"][str(math.floor(timestamp / 3600))] = sample
            growths = quota_math.sampling_growth_by_day(
                {"hourlySamples": list(profile["hourlySamples"].values())}, days)
            for saved_day in days.values():
                if not saved_day.get("samples"):
                    continue
                growth = growths[saved_day["date"]]
                saved_day["quotaChanged"] = saved_day.get("quotaChanged", False) or growth["incompatible"]
                if not saved_day["quotaChanged"] and number(growth["points"]):
                    saved_day["observedQuotaPoints"] = growth["points"]
                else:
                    saved_day.pop("observedQuotaPoints",None)

            _retain_activity(profile, usage.get("activity") or {}, timestamp)
            if isinstance(usage.get("activity"), dict):
                profile["activity"] = usage["activity"]
            tokens = usage.get("tokens") or {}
            if "tokens" in usage:
                profile["tokensCheckedAt"] = timestamp
            if isinstance(tokens.get("summary"), dict):
                summary = profile.setdefault("tokenSummary", {})
                summary.update({metric: value for metric, value in tokens["summary"].items() if number(value)})
            buckets = tokens.get("dailyUsageBuckets")
            if isinstance(buckets, list):
                for bucket in buckets:
                    if not isinstance(bucket, dict) or not number(bucket.get("tokens")) or bucket["tokens"] < 0:
                        continue
                    token_day = bucket.get("startDate")
                    try:
                        if not isinstance(token_day, str) or date.fromisoformat(token_day).isoformat() != token_day:
                            continue
                    except ValueError:
                        continue
                    target = days.setdefault(token_day, {"date": token_day})
                    target.update(tokens=bucket["tokens"], tokensUpdatedAt=timestamp)
            atomic_write(self.path, json.dumps(next_data, ensure_ascii=False, separators=(",", ":"), allow_nan=False))
            self.data = next_data
            return True

    def observe_usage(self, usage, timestamp):
        with self.lock:
            if self.load_error:
                raise ValueError(self.load_error)
            key=usage.get("accountKey")
            if not key:
                raise ValueError("无法识别账户，未保存重置观察")
            next_data=_history_transaction(self.data,key)
            profile=next_data["accounts"][key]
            _observe_quota(profile,usage,timestamp)
            atomic_write(self.path,json.dumps(next_data,ensure_ascii=False,separators=(",", ":"),allow_nan=False))
            self.data=next_data

    def analysis_path(self, key):
        return self.path.parent / "analysis" / ("analysis-{}.html".format(key))

    def write_analysis(self, key, quota=None):
        with self.lock:
            return write_analysis(self.data["accounts"].get(key), self.analysis_path(key), quota=quota)


def write_analysis(profile, path, resources=None, now=None, quota=None):
    if profile is None:
        raise ValueError("当前账户还没有保存记录，请等候首次成功采集")
    resources = Path(resources) if resources is not None else analysis_resources()
    generated = now if now is not None else datetime.now().timestamp()
    payload = {
        "days": list(profile["days"].values()),
        "hourlySamples": list(profile.get("hourlySamples", {}).values()),
        "resetEvents": list(profile.get("resetEvents", {}).values()),
        "legacyResetEvents": list(profile.get("legacyResetEvents", {}).values()),
        "sessionQuotaSamples": list(profile.get("sessionQuotaSamples", {}).values()),
        "quotaBaselines": list(profile.get("quotaBaselines", {}).values()),
        "recentQuotaSamples": profile.get("recentQuotaSamples", []),
        "summary": profile.get("tokenSummary", {}),
        "activity": profile.get("activity", {}),
        "workRecords": [row for records in profile.get("activityDays", {}).values() for row in records.values()],
        "activityHistoryStartedAt": profile.get("activityHistoryStartedAt"),
        "tokensCheckedAt": profile.get("tokensCheckedAt"),
        "lastSavedAt": profile.get("lastSample", {}).get("at"),
        "currentQuota": quota or profile.get("quotaObservation") or profile.get("lastSample"),
        "generatedAt": generated,
        "today": datetime.fromtimestamp(generated).date().isoformat(),
    }
    html = (resources / "analysis.html").read_text(encoding="utf-8")
    html = html.replace("__CW_DATA_JS__", (resources / "analysis-data.js").read_text(encoding="utf-8"))
    html = html.replace("__CW_UI_JS__", (resources / "analysis-ui.js").read_text(encoding="utf-8"))
    html = html.replace("__CW_COVER__", base64.b64encode((resources / "analysis-cover.jpg").read_bytes()).decode("ascii"))
    html = html.replace("__CW_DATA__", json.dumps(payload, ensure_ascii=False, separators=(",", ":"), allow_nan=False).replace("<", "\\u003c"))
    atomic_write(path, html)
    return Path(path)
