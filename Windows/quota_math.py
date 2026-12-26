"""Quota mathematics mirrored by Resources/analysis-data.js; no file or account access."""
import math
from datetime import date, datetime, timedelta

WEEK = 604800
DAILY_REFERENCE = 100 / 7
RESET_TOLERANCE = 300
BASELINE_TOLERANCE = 600


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _values(value):
    return list(value.values()) if isinstance(value, dict) else list(value or [])


def math_data(profile, quota=None, timestamp=None):
    profile = profile or {}
    result = {key: _values(profile.get(key)) for key in (
        "days", "hourlySamples", "sessionQuotaSamples", "quotaBaselines", "resetEvents", "legacyResetEvents")}
    result["recentQuotaSamples"] = profile.get("recentQuotaSamples", [])
    result["currentQuota"] = quota or profile.get("quotaObservation") or profile.get("lastSample")
    result["today"] = datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d") if timestamp is not None else profile.get("today")
    return result


def quota_readings(data):
    evidence = []
    for row in data.get("days", []):
        # A mixed day's final meter cannot identify its first reading.
        if not row.get("quotaChanged"):
            evidence.append(dict(at=row.get("firstAt"),used=row.get("firstUsedPercent"),reset=row.get("firstReset"),duration=row.get("longDurationMins"),limitId=row.get("limitId"),source="daily"))
        reset = row.get("lastReset") if number(row.get("lastReset")) else row.get("firstReset") if not any(row.get(k) for k in ("resetObserved","discontinuity","quotaChanged")) else None
        evidence.append(dict(at=row.get("lastAt"),used=row.get("lastUsedPercent"),reset=reset,duration=row.get("longDurationMins"),limitId=row.get("limitId"),source="daily"))
    for e in data.get("resetEvents", []) + data.get("legacyResetEvents", []):
        if not isinstance(e, dict) or not isinstance(e.get("limitId"), str):
            continue
        if not all(number(e.get(k)) for k in ("previousAt", "at", "observedAt", "previousResetAt", "newResetAt")):
            continue
        if not e["previousAt"] < e["at"] <= e["observedAt"] or e["newResetAt"] <= e["previousResetAt"] or abs(e["newResetAt"]-e["at"]-WEEK) > 1:
            continue
        evidence.extend((
            dict(at=e["previousAt"], used=e.get("beforeUsed"), reset=e["previousResetAt"], duration=10080, limitId=e["limitId"]),
            dict(at=e["observedAt"], used=e.get("afterUsed"), reset=e["newResetAt"], duration=10080, limitId=e["limitId"])))
    unique = {}
    rows = sum((data.get(k, []) for k in ("hourlySamples", "sessionQuotaSamples", "quotaBaselines", "recentQuotaSamples")), [])
    for q in rows + [data.get("currentQuota")] + evidence:
        if not isinstance(q, dict) or q.get("source") == "cached" or not all(number(q.get(k)) for k in ("at", "used", "reset")):
            continue
        if not 0 <= q["used"] <= 100 or q.get("duration") != 10080 or not isinstance(q.get("limitId"), str) or not q["reset"]-WEEK <= q["at"] < q["reset"]:
            continue
        unique[(q["limitId"], q["at"], q["reset"], q["used"])] = q
    return sorted(unique.values(), key=lambda q: (q["at"], q["reset"]))


def is_quota_reset(previous, q, peak=None):
    peak = previous["used"] if peak is None else peak
    return (previous["limitId"] == q["limitId"] and previous["duration"] == q["duration"] == 10080
            and q["reset"]-previous["reset"] > RESET_TOLERANCE
            and previous["at"]-RESET_TOLERANCE <= q["reset"]-WEEK <= q["at"]
            and (q["at"] >= previous["reset"] or peak > 0 and (q["used"] < peak or q["reset"]-previous["reset"] > 3900)))


def quota_cycles(data):
    cycles, active = [], {}
    for q in quota_readings(data):
        current = active.get(q["limitId"])
        cycle = next((c for c in cycles if c["limitId"] == q["limitId"] and any(abs(r-q["reset"]) <= RESET_TOLERANCE for r in c["aliases"])), None)
        if cycle is not None and cycle is not current and q["at"] > current["firstAt"]+RESET_TOLERANCE:
            continue
        if cycle is None:
            if current is not None and q["reset"] < current["reset"]-RESET_TOLERANCE:
                continue
            if current is None or is_quota_reset(current["last"], q, current["peak"]):
                cycle = dict(limitId=q["limitId"], reset=q["reset"], initialReset=q["reset"], start=q["reset"]-WEEK,
                             firstAt=q["at"], last=q, peak=0, aliases=[], samples=[])
                cycles.append(cycle)
                active[q["limitId"]] = cycle
            else:
                cycle = current
        if q["reset"] not in cycle["aliases"]:
            cycle["aliases"].append(q["reset"])
        cycle["samples"].append(q)
        cycle["peak"] = max(cycle["peak"], q["used"])
        if q["at"] >= cycle["last"]["at"]:
            cycle.update(last=q, reset=q["reset"])
    return cycles


def _bounds(start, end):
    return datetime.fromisoformat(start).timestamp(), datetime.combine(date.fromisoformat(end)+timedelta(days=1), datetime.min.time()).timestamp()


def cumulative_quota(data, start, end):
    begin, finish = _bounds(start, end)
    points, known, kinds = 0, False, set()
    for cycle in quota_cycles(data):
        rows = [q for q in cycle["samples"] if begin <= q["at"] < finish]
        if not rows:
            continue
        kinds.add(cycle["limitId"])
        peak = max(q["used"] for q in rows)
        if begin <= cycle["start"] < finish:
            points += peak
            known = True
        elif len(rows) > 1:
            points += max(0, peak-rows[0]["used"])
            known = True
    return dict(points=None if len(kinds)>1 or not known else points, partial=True, incompatible=len(kinds)>1)


def sampling_growth(data, day, *, cycles=None):
    begin, finish = _bounds(day, day)
    windows = {(q.get("limitId"),q.get("duration")) for q in data.get("hourlySamples",[]) if isinstance(q,dict) and number(q.get("at")) and begin<=q["at"]<finish and number(q.get("used")) and 0<=q["used"]<=100}
    points, count, kinds = 0, 0, set()
    if cycles is None:
        cycles = quota_cycles({"hourlySamples": data.get("hourlySamples", [])})
    for cycle in cycles:
        rows = [q for q in cycle["samples"] if begin <= q["at"] < finish]
        if not rows:
            continue
        kinds.add(cycle["limitId"])
        peak = max(q["used"] for q in rows)
        points += peak if count and cycle["start"] >= begin else max(0, peak-rows[0]["used"])
        count += len(rows)
    incompatible = len(kinds)>1 or len(windows)>1
    return dict(points=None if incompatible or not count else points, partial=True, incompatible=incompatible)


def sampling_growth_by_day(data, days):
    cycles = quota_cycles({"hourlySamples": data.get("hourlySamples", [])})
    return {day: sampling_growth(data, day, cycles=cycles) for day in days}


def daily_quota_status(data, quota, day=None):
    day = day or data["today"]
    partial = dict(kind="partial", label="今日用量：部分记录", value=None, detail="缺少零点附近读数或连续记录，不能计算完整今日用量。")
    if not quota or quota.get("source") == "cached" or not number(quota.get("at")) or not number(quota.get("used")) or datetime.fromtimestamp(quota["at"]).strftime("%Y-%m-%d") != day:
        return partial
    cycles = quota_cycles({**data, "currentQuota": quota})
    cycle = next((c for c in cycles if c["limitId"] == quota.get("limitId") and any(q["at"] == quota["at"] and q["reset"] == quota.get("reset") for q in c["samples"])), None)
    start = cycle["start"] if cycle else quota["reset"]-quota["duration"]*60 if number(quota.get("reset")) and number(quota.get("duration")) else None
    if number(start) and start <= quota["at"] < quota["reset"] and datetime.fromtimestamp(start).strftime("%Y-%m-%d") == day:
        return dict(kind="reset_today", label="今日重置后已用", value=quota["used"], detail="周期起点按统一周期划分及服务端日程推算；不含今日重置前用量。")
    if not cycle:
        return partial
    midnight = datetime.fromisoformat(day).timestamp()
    baselines = sorted((q for q in cycle["samples"] if q["at"] <= quota["at"] and abs(q["at"]-midnight) <= BASELINE_TOLERANCE), key=lambda q: (abs(q["at"]-midnight), -q["at"]))
    if not baselines:
        return partial
    baseline = baselines[0]
    readings = [q for q in cycle["samples"] if baseline["at"] <= q["at"] <= quota["at"]]
    if any(q["at"]-readings[i-1]["at"] > 3900 for i,q in enumerate(readings) if i):
        return partial
    base_peak = max(q["used"] for q in cycle["samples"] if q["at"] <= baseline["at"])
    value, exact = max(0, max(q["used"] for q in readings)-base_peak), abs(baseline["at"]-midnight)<0.001
    detail = "从零点基线至本次读数的同周期连续增长。" if exact else "采用零点前后10分钟内最近读数（{}）估算；不等同精确全天用量。".format(datetime.fromtimestamp(baseline["at"]).strftime("%H:%M:%S"))
    return dict(kind="complete" if exact else "estimated", label="今日已用" if exact else "今日已用（约）", value=value, baselineAt=baseline["at"], detail=detail)


def cumulative_excess(data, start, end):
    through = min(end, data["today"]) if data.get("today") else end
    result = cumulative_quota(data, start, through)
    days = max(0, (date.fromisoformat(through)-date.fromisoformat(start)).days+1)
    reference = days*DAILY_REFERENCE
    return dict(**result, referenceDays=days, referencePoints=reference, netPoints=result["points"]-reference if number(result["points"]) else None)


def reset_history(data):
    previous, events = {}, []
    for cycle in quota_cycles(data):
        p = previous.get(cycle["limitId"])
        previous[cycle["limitId"]] = cycle
        if not p:
            continue
        candidates = sorted((q for q in p["samples"] if q["at"] < cycle["start"]), key=lambda q: (-q["used"], -q["at"]))
        before = candidates[0] if candidates else None
        prior_reset = before["reset"] if before else p["reset"]
        delta = cycle["start"]-p["start"]
        days = delta/86400
        known = bool(before and cycle["firstAt"]-before["at"] <= 3900 and 0 < days
                     and (days <= 7 or abs(delta-WEEK) <= RESET_TOLERANCE))
        cost = days*DAILY_REFERENCE
        events.append(dict(id="{}:{}".format(cycle["limitId"], format(cycle["firstAt"], ".15g")), limitId=cycle["limitId"], at=cycle["start"],
            date=datetime.fromtimestamp(cycle["start"]).strftime("%Y-%m-%d"), observedAt=cycle["firstAt"], previousAt=before["at"] if before else None,
            previousResetAt=prior_reset,previousCycleAt=p["start"], newResetAt=cycle["initialReset"], beforeUsed=before["used"] if before else None,
            afterUsed=cycle["samples"][0]["used"], threshold=DAILY_REFERENCE, kind="early" if cycle["start"]<prior_reset-RESET_TOLERANCE else "scheduled", partial=True,
            detectedSource=cycle["samples"][0].get("source","saved"),status="estimate" if known else "unknown_gap", elapsedDays=days if known else None, costPoints=cost if known else None,
            netPoints=before["used"]-cost if known else None))
    return sorted(events, key=lambda e:e["at"])


def quota_game_status(data, quota, timestamp):
    game = dict(threshold=DAILY_REFERENCE, dailyValue=None, dailyGap=None, dailyKind="partial", dailyLevel="unknown", dailyText="今日记录不全，暂不比较",
                delayDays=None, restoredPoints=None, costPoints=None, netPoints=None, originalResetAt=None, hypotheticalResetAt=None,
                modelLevel="unknown", modelText="如果现在重置：等待数据")
    if not quota or not number(quota.get("at")) or not number(quota.get("used")) or quota.get("source")=="cached" or not 0 <= timestamp-quota["at"] <= 3900:
        game["dailyText"]="数据未更新，暂不比较"
        return game
    if quota.get("duration") != 10080:
        game["dailyText"]="每日参照仅用于周额度"
        return game
    daily = daily_quota_status(data, quota)
    value, kind = daily["value"], daily["kind"]
    if not number(value):
        lower = cumulative_quota({**data,"currentQuota":quota}, data["today"], data["today"])
        if number(lower["points"]) and lower["points"] >= DAILY_REFERENCE:
            value, kind = lower["points"], "lower_bound"
    if number(value):
        gap = value-DAILY_REFERENCE
        scope = {"reset_today":"今天重置后", "lower_bound":"今日已记录", "estimated":"今日估算"}.get(kind,"今日")
        text = scope+"达到每日参照（100÷7）" if abs(gap)<0.005 else "{}超过每日参照{} {:.2f} 点".format(scope,"至少" if kind=="lower_bound" else "",gap) if gap>0 else "{}还差 {:.2f} 点{}".format(scope,-gap,"到每日参照" if kind=="complete" else "，全天未知")
        game.update(dailyValue=value,dailyGap=gap,dailyKind=kind,dailyLevel="even" if abs(gap)<0.005 else "above" if gap>0 else "below" if kind=="complete" else "fragment_below",dailyText=text)
    if number(quota.get("reset")):
        next_reset = quota["at"]+WEEK
        delay = (next_reset-quota["reset"])/86400
        if quota["reset"]>timestamp and 0<=delay<=7:
            cost=delay*DAILY_REFERENCE
            net=quota["used"]-cost
            game.update(delayDays=delay,restoredPoints=quota["used"],costPoints=cost,netPoints=net,originalResetAt=quota["reset"],hypotheticalResetAt=next_reset,
                        modelLevel="even" if abs(net)<0.005 else "gain" if net>0 else "loss",
                        modelText="如果现在重置，相当于{} {:.2f}%".format("多用" if net>=0 else "少用",0 if abs(net)<0.005 else abs(net)))
    return game
