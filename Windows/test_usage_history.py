import json
import copy
import re
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from datetime import datetime
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch, MagicMock

import codex_weekly
import quota_math
from usage_history import UsageHistory, account_key, analysis_resources, write_analysis, collection_status, daily_quota_status, quota_game_status
from quota_math import DAILY_REFERENCE
from test_codex_weekly import FakeProcess


ROOT = Path(__file__).resolve().parent.parent


def usage(used=20, reset=None, key="a"):
    if reset is None:
        reset = stamp("2026-10-20 10:00:00")
    return {"accountKey":key,"limitId":"codex","usedPercent":used,"resetsAt":reset,"windowDurationMins":10080}


def stamp(text):
    return datetime.fromisoformat(text).timestamp()


class HistoryTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "temp").mkdir(exist_ok=True)
        temporary = tempfile.TemporaryDirectory(dir=ROOT / "temp")
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name)
        self.history = UsageHistory(self.folder / "history.json")
        self.start = stamp("2026-10-13 10:00:00")

    def test_reset_today_uses_server_total_even_after_late_start(self):
        now = stamp("2026-10-13 16:00:00")
        reset = stamp("2026-10-20 13:33:25")
        self.history.record_usage(usage(32, reset), now)
        status = daily_quota_status(self.history.profile("a"), self.history.profile("a")["lastSample"], now)
        self.assertEqual(("reset_today", "今日重置后已用", 32), (status["kind"], status["label"], status["value"]))
        self.assertIn("推算", status["detail"])
        self.assertIn("不含今日重置前", status["detail"])

    def test_today_usage_requires_midnight_and_continuity(self):
        midnight = stamp("2026-10-13 00:00:00")
        reset = stamp("2026-10-19 13:33:25")
        self.history.record_usage(usage(20, reset), midnight)
        self.history.record_usage(usage(26, reset), midnight+3600)
        profile = self.history.profile("a")
        quota = dict(profile["lastSample"], at=midnight+3900, used=32)
        status = daily_quota_status(profile, quota, midnight+3900)
        self.assertEqual(("complete", "今日已用", 12), (status["kind"], status["label"], status["value"]))
        for field in ("quotaChanged", "gapObserved", "resetObserved", "discontinuity"):
            with self.subTest(field=field):
                changed = json.loads(json.dumps(profile))
                changed["days"]["2026-10-13"][field] = True
                self.assertEqual("complete", daily_quota_status(changed, quota, midnight+3900)["kind"])
        for overrides in ({"at":midnight+7601}, {"limitId":"other"}, {"duration":300}):
            with self.subTest(overrides=overrides):
                changed = dict(quota, **overrides)
                self.assertEqual("partial", daily_quota_status(profile, changed, changed["at"])["kind"])
        for overrides in ({"reset":reset+1}, {"used":19}):
            with self.subTest(overrides=overrides):
                changed = dict(quota, **overrides)
                status = daily_quota_status(profile, changed, changed["at"])
                expected = 6 if "used" in overrides else 12
                self.assertEqual(("complete",expected),(status["kind"],status["value"]))
        for field in ("firstAt", "firstReset"):
            changed = json.loads(json.dumps(profile))
            if field == "firstAt": changed["days"]["2026-10-13"][field] += 60
            else: changed["days"]["2026-10-13"].pop(field)
            status = daily_quota_status(changed, quota, midnight+3900)
            self.assertEqual(("complete",12), (status["kind"], status["value"]))
        missing_baseline = copy.deepcopy(profile)
        for field in ("firstAt", "firstUsedPercent", "firstReset", "lastAt", "lastUsedPercent", "lastReset"):
            missing_baseline["days"]["2026-10-13"].pop(field, None)
        missing_baseline["hourlySamples"] = {key:row for key,row in missing_baseline["hourlySamples"].items() if row["at"] != midnight}
        missing_baseline["quotaBaselines"].pop("2026-10-13")
        missing_baseline["recentQuotaSamples"] = [row for row in missing_baseline["recentQuotaSamples"] if row["at"] != midnight]
        self.assertEqual("partial", daily_quota_status(missing_baseline, quota, midnight+3900)["kind"])

    def test_cached_previous_day_is_not_today_usage(self):
        previous = stamp("2026-10-13 23:59:00")
        self.history.record_usage(usage(32, stamp("2026-10-20 13:33:25")), previous)
        profile = self.history.profile("a")
        self.assertEqual("partial", daily_quota_status(profile, profile["lastSample"], previous+120)["kind"])
        self.assertIsNone(daily_quota_status(None, None, previous)["value"])

    def test_zero_today_usage_is_known_with_complete_baseline(self):
        midnight = stamp("2026-10-13 00:00:00")
        self.history.record_usage(usage(20, stamp("2026-10-19 13:33:25")), midnight)
        profile = self.history.profile("a")
        self.assertEqual(0, daily_quota_status(profile, profile["lastSample"], midnight)["value"])

    def test_game_accounts_for_delay_and_does_not_confuse_daily_surplus_with_gain(self):
        now = stamp("2026-10-13 12:00:00")
        reset = now+5*86400
        q = {"at":now,"used":40,"duration":10080,"reset":reset,"limitId":"codex"}
        g = quota_game_status({},q,now)
        self.assertAlmostEqual(40-2*DAILY_REFERENCE,g["netPoints"])
        self.assertEqual(2,g["delayDays"])
        self.assertEqual("unknown",g["dailyLevel"])
        q.update(used=18,reset=now+2*86400)
        midnight=stamp("2026-10-13 00:00:00")
        profile={"days":{"2026-10-13":{"firstAt":midnight,"firstUsedPercent":0,"firstReset":q["reset"],"lastAt":now,"lastUsedPercent":18,"longDurationMins":10080,"limitId":"codex"}}}
        g = quota_game_status(profile,q,now)
        self.assertEqual("above",g["dailyLevel"])
        self.assertAlmostEqual(18-DAILY_REFERENCE,g["dailyGap"])
        self.assertAlmostEqual(18-5*DAILY_REFERENCE,g["netPoints"])
        self.assertEqual("loss",g["modelLevel"])

    def test_game_partial_low_use_never_becomes_a_full_day_warning(self):
        now=stamp("2026-10-13 12:00:00")
        q={"at":now,"used":5,"duration":10080,"reset":now+7*86400-7200,"limitId":"codex"}
        g=quota_game_status({},q,now)
        self.assertEqual("fragment_below",g["dailyLevel"])
        self.assertIn("全天未知",g["dailyText"])
        self.assertEqual("gain",g["modelLevel"])
        q["reset"]=now+5*86400
        profile={"days":{"2026-10-13":{"observedQuotaPoints":2,"longDurationMins":10080,"limitId":"codex"}}}
        self.assertEqual("unknown",quota_game_status(profile,q,now)["dailyLevel"])
        profile["hourlySamples"] = {
            "first":{"date":"2026-10-13","at":now-11.5*3600,"used":5,"reset":q["reset"],"duration":10080,"limitId":"codex"},
            "second":{"date":"2026-10-13","at":now-11*3600,"used":25,"reset":q["reset"],"duration":10080,"limitId":"codex"},
        }
        g=quota_game_status(profile,q,now)
        self.assertEqual("lower_bound",g["dailyKind"])
        self.assertEqual(20,g["dailyValue"])
        self.assertIn("至少",g["dailyText"])

    def test_game_handles_stale_missing_other_windows_and_fractional_days(self):
        now=stamp("2026-10-13 12:00:00")
        q={"at":now,"used":40,"duration":10080,"reset":now+4.5*86400,"limitId":"codex"}
        self.assertAlmostEqual(40-2.5*DAILY_REFERENCE,quota_game_status({},q,now)["netPoints"])
        for changed,t in ((dict(q,source="cached"),now),(q,now+3901),(dict(q,duration=300),now),(dict(q,reset=None),now),(dict(q,reset=now),now),(None,now)):
            self.assertIsNone(quota_game_status({},changed,t)["netPoints"])

    def test_reset_ledger_persists_and_uses_each_cycle_interval(self):
        t=self.start
        self.history.record_usage(usage(90,t+604800),t+86400-60)
        self.history.observe_usage(usage(2,t+86400+604800),t+86400+60)
        e=next(iter(self.history.profile("a")["resetEvents"].values()))
        self.assertAlmostEqual(90-DAILY_REFERENCE,e["netPoints"])
        self.assertNotIn("netUpper",e)
        self.assertEqual(1,e["elapsedDays"])
        self.assertEqual((t+86400,t+86400+60,t+86400-60,t+604800,t+86400+604800,90,2),
                         (e["at"],e["observedAt"],e["previousAt"],e["previousResetAt"],e["newResetAt"],e["beforeUsed"],e["afterUsed"]))
        self.history.observe_usage(usage(1,t+86400+604800),t+86400+120)
        self.history=UsageHistory(self.history.path)
        profile=self.history.profile("a")
        self.assertEqual(1,len(profile["resetEvents"]))
        self.assertEqual(1,len(profile["hourlySamples"]))
        e=next(iter(profile["resetEvents"].values()))
        self.assertAlmostEqual(90-DAILY_REFERENCE,e["netPoints"])
        self.assertEqual((90,2,t+86400,t+86400+60,t+86400-60,t+604800,t+86400+604800),
                         (e["beforeUsed"],e["afterUsed"],e["at"],e["observedAt"],e["previousAt"],e["previousResetAt"],e["newResetAt"]))
        self.history.observe_usage(usage(90,t+86400+604800),t+3*86400-60)
        self.history.observe_usage(usage(0,t+3*86400+604800),t+3*86400+60)
        e=list(self.history.profile("a")["resetEvents"].values())[-1]
        self.assertAlmostEqual(90-2*DAILY_REFERENCE,e["netPoints"])
        self.assertEqual(2,e["elapsedDays"])
        self.assertNotIn("netUpper",e)
        self.history.observe_usage(usage(0,t+4*86400+604800),t+4*86400+60)
        e=list(self.history.profile("a")["resetEvents"].values())[-1]
        self.assertEqual(2,len(self.history.profile("a")["resetEvents"]))
        self.assertAlmostEqual(90-2*DAILY_REFERENCE,e["netPoints"])
        self.assertEqual("estimate",e["status"])
        self.assertEqual(2,e["elapsedDays"])
        self.history.observe_usage(usage(40,t+4*86400+604801),t+4*86400+120)
        self.assertEqual(2,len(self.history.profile("a")["resetEvents"]))
        self.assertEqual(40,self.history.profile("a")["quotaObservation"]["used"])
        self.history.observe_usage(usage(0,t+5*86400+604800,key="b"),t+5*86400+60)
        self.assertEqual({},self.history.profile("b").get("resetEvents",{}))

    def test_reset_date_micro_adjustment_without_usage_reset_is_not_event(self):
        t=self.start
        self.history.observe_usage(usage(90,t+604800),t)
        self.history.observe_usage(usage(90,t+604800+300),t+6*86400)
        profile=self.history.profile("a")
        self.assertFalse(profile.get("resetEvents"))
        self.assertEqual(t+604800+300,profile["quotaObservation"]["reset"])

    def test_reset_ledger_scheduled_loss_and_atomic_failure(self):
        t=self.start
        self.history.observe_usage(usage(90,t+604800),t+604800-60)
        before=self.history.path.read_bytes()
        state=copy.deepcopy(self.history.data)
        with patch("usage_history.atomic_write",side_effect=OSError("blocked")):
            with self.assertRaises(OSError):
                self.history.observe_usage(usage(0,t+2*604800),t+604800+60)
        self.assertEqual(state,self.history.data)
        self.assertEqual(before,self.history.path.read_bytes())
        self.history.observe_usage(usage(0,t+2*604800),t+604800+60)
        e=next(iter(self.history.profile("a")["resetEvents"].values()))
        self.assertEqual("scheduled",e["kind"])
        self.assertAlmostEqual(90-7*DAILY_REFERENCE,e["netPoints"])

    def test_reset_ledger_single_value_cases_use_valid_weekly_cycles(self):
        base=stamp("2026-10-30 00:00:00")
        day=86400

        def q(day_offset,used,cycle,limit="codex"):
            return {"at":base+day_offset*day,"used":used,"reset":base+cycle*day+7*day,"duration":10080,"limitId":limit}

        def pair(days,before,after,limit="codex"):
            return [q(.1,0,0,limit),q(days-1/1440,before,0,limit),q(days+1/1440,after,days,limit)]

        one=quota_math.reset_history({"hourlySamples":pair(1,90,2)})[0]
        two=quota_math.reset_history({"hourlySamples":pair(2,90,2)})[0]
        negative=quota_math.reset_history({"hourlySamples":pair(1,10,2)})[0]
        zero=quota_math.reset_history({"hourlySamples":pair(2,200/7,2)})[0]
        self.assertAlmostEqual(90-DAILY_REFERENCE,one["netPoints"])
        self.assertEqual(1,one["elapsedDays"])
        self.assertAlmostEqual(90-2*DAILY_REFERENCE,two["netPoints"])
        self.assertEqual(2,two["elapsedDays"])
        self.assertAlmostEqual(10-DAILY_REFERENCE,negative["netPoints"])
        self.assertAlmostEqual(0,zero["netPoints"])
        self.assertTrue(all("netUpper" not in event for event in (one,two,negative,zero)))

        gap=quota_math.reset_history({"hourlySamples":[q(.1,20,0),q(1-4/24,90,0),q(1+4/24,2,1)]})[0]
        self.assertEqual("unknown_gap",gap["status"])
        self.assertIsNone(gap["netPoints"])

        boundary_rows=[q(.1,20,0),q(1-1/1440,90,0),q(1+1/1440,2,1),q(2-1/1440,10,1),q(2+1/1440,1,2)]
        events=quota_math.reset_history({"hourlySamples":boundary_rows})
        self.assertEqual(["2026-10-31","2026-11-01"],[event["date"] for event in events])
        in_week=[event for event in events if "2026-10-26" <= event["date"] <= "2026-11-01"]
        october=[event for event in events if "2026-10-01" <= event["date"] <= "2026-10-31"]
        november=[event for event in events if "2026-11-01" <= event["date"] <= "2026-11-30"]
        self.assertAlmostEqual((90-DAILY_REFERENCE)+(10-DAILY_REFERENCE),sum(e["netPoints"] for e in in_week))
        self.assertAlmostEqual(90-DAILY_REFERENCE,sum(e["netPoints"] for e in october))
        self.assertAlmostEqual(10-DAILY_REFERENCE,sum(e["netPoints"] for e in november))

        mixed=quota_math.reset_history({"hourlySamples":pair(1,90,2,"codex")+pair(1,80,1,"other")})
        self.assertEqual({"codex","other"},{event["limitId"] for event in mixed})

        legacy={"legacyResetEvents":[{"id":"old","limitId":"codex","at":base+day,"date":"2026-10-31",
            "observedAt":base+day+120,"previousAt":base+day-120,"previousResetAt":base+7*day,
            "newResetAt":base+8*day,"beforeUsed":90,"afterUsed":2,"netPoints":-999999,"netUpper":1000000}]}
        recalculated=quota_math.reset_history(legacy)[0]
        self.assertAlmostEqual(90-DAILY_REFERENCE,recalculated["netPoints"])
        self.assertNotIn("netUpper",recalculated)

    def test_hourly_save_survives_restart_and_manual_refresh(self):
        self.assertTrue(self.history.record_usage(usage(),self.start))
        self.assertFalse(self.history.record_usage(usage(21),self.start+3599))
        restarted = UsageHistory(self.history.path)
        self.assertFalse(restarted.is_record_due(self.start+3599,"a"))
        self.assertTrue(restarted.record_usage(usage(23),self.start+3600))
        profile = restarted.profile("a")
        self.assertEqual(2,len(profile["hourlySamples"]))
        self.assertEqual(3,profile["days"]["2026-10-13"]["observedQuotaPoints"])

    def test_cross_day_reset_and_incompatible_quota(self):
        previous_at = stamp("2026-10-13 22:00:00")
        reset = previous_at + 7*86400
        reset_at = previous_at + 1800
        self.history.record_usage(usage(90,reset),previous_at)
        self.history.record_usage(usage(2,reset+1800),stamp("2026-10-13 23:00:00"))
        row = self.history.profile("a")["days"]["2026-10-13"]
        self.assertEqual(2,row["observedQuotaPoints"])
        profile = self.history.profile("a")
        self.assertEqual(92,quota_math.cumulative_quota(quota_math.math_data(profile),"2026-10-13","2026-10-19")["points"])
        events = list(self.history.profile("a")["resetEvents"].values())
        self.assertEqual(1,len(events))
        self.assertEqual((90,2,reset_at),(events[0]["beforeUsed"],events[0]["afterUsed"],events[0]["at"]))
        self.history.record_usage(usage(7,reset+1800),stamp("2026-10-14 00:00:00"))
        self.assertEqual(0,self.history.profile("a")["days"]["2026-10-14"]["observedQuotaPoints"])
        different = usage(10,reset+1800)
        different["limitId"] = "another-window"
        self.history.record_usage(different,stamp("2026-10-14 01:00:00"))
        self.assertNotIn("observedQuotaPoints",self.history.profile("a")["days"]["2026-10-14"])

    def test_adjusted_reset_merges_cycle_and_sampling_gap_stays_partial(self):
        midnight=stamp("2026-10-13 00:00:00")
        reset=stamp("2026-10-19 13:33:25")
        self.history.record_usage(usage(20,reset),midnight)
        self.history.record_usage(usage(25,reset+10),midnight+4000)
        row = self.history.profile("a")["days"]["2026-10-13"]
        self.assertEqual(5,row["observedQuotaPoints"])
        profile = self.history.profile("a")
        self.assertEqual("partial",daily_quota_status(profile,profile["lastSample"],midnight+4000)["kind"])

    def test_quota_storage_migrates_legacy_ledger_and_round_trips_session_samples(self):
        old_ledger = {
            "id":"legacy-reset", "limitId":"legacy-meter", "at":stamp("2026-10-08 12:00:00"),
            "date":"2026-10-08", "observedAt":stamp("2026-10-08 12:01:00"),
            "previousAt":stamp("2026-10-08 11:59:00"),
            "previousResetAt":stamp("2026-10-15 11:59:00"),
            "newResetAt":stamp("2026-10-15 12:00:00"), "beforeUsed":88, "afterUsed":0,
        }
        self.history.path.write_text(json.dumps({"version":1,"accounts":{"a":{"days":{},"resetEvents":{"legacy-reset":old_ledger}}}}))
        history = UsageHistory(self.history.path)
        old_deadline = stamp("2026-10-17 12:00:00")
        new_deadline = stamp("2026-10-24 12:00:00")
        old_session = {"at":old_deadline-60,"used":90,"reset":old_deadline,"duration":10080,"limitId":"codex","source":"session"}
        new_session = {"at":old_deadline,"used":0,"reset":new_deadline,"duration":10080,"limitId":"codex","source":"session"}
        rows = [old_session,new_session,new_session]
        now = stamp("2026-10-20 00:05:00")
        sample = usage(20,new_deadline)
        sample["sessionQuotaSamples"] = rows
        self.assertTrue(history.record_usage(sample,now))
        profile = history.profile("a")
        session_event = next(event for event in profile["resetEvents"].values() if event["limitId"] == "codex")
        self.assertEqual(2,len(profile["sessionQuotaSamples"]))
        self.assertEqual(old_ledger,profile["legacyResetEvents"]["legacy-reset"])
        self.assertEqual(2,profile["quotaMathVersion"])
        self.assertEqual(20,profile["quotaBaselines"]["2026-10-20"]["used"])
        self.assertEqual(("session",stamp("2026-10-10 12:00:00"),"estimate"),
                         (session_event["detectedSource"],session_event["previousCycleAt"],session_event["status"]))
        self.assertAlmostEqual(7,session_event["elapsedDays"])
        self.assertAlmostEqual(100,session_event["costPoints"])
        self.assertFalse(history.is_record_due(now+3599,"a"))
        self.assertTrue(history.is_record_due(now+3600,"a"))

        observation = usage(21,new_deadline)
        observation["sessionQuotaSamples"] = rows
        history.observe_usage(observation,now+3600)
        history = UsageHistory(self.history.path)
        profile = history.profile("a")
        self.assertEqual(2,len(profile["sessionQuotaSamples"]))
        self.assertEqual(old_ledger,profile["legacyResetEvents"]["legacy-reset"])
        self.assertEqual(20,profile["quotaBaselines"]["2026-10-20"]["used"])
        self.assertEqual(1,len(profile["hourlySamples"]))
        self.assertEqual(21,profile["quotaObservation"]["used"])

        before = copy.deepcopy(history.data)
        before_bytes = history.path.read_bytes()
        with patch("usage_history.atomic_write",side_effect=OSError("blocked")):
            with self.assertRaises(OSError):
                history.record_usage(usage(30,new_deadline),now+3600)
        self.assertEqual(before,history.data)
        self.assertEqual(before_bytes,history.path.read_bytes())
        self.assertTrue(history.is_record_due(now+3600,"a"))

    def test_token_backfill_null_zero_and_account_isolation(self):
        sample = usage()
        sample["tokens"] = {"summary":{"lifetimeTokens":1000},"dailyUsageBuckets":[{"startDate":"2026-10-12","tokens":0},{"startDate":"2026-10-11","tokens":99},{"startDate":"20261010","tokens":9}]}
        self.history.record_usage(sample,self.start)
        missing = usage(21)
        missing["tokens"] = {"summary":{"lifetimeTokens":None},"dailyUsageBuckets":None}
        self.history.record_usage(missing,self.start+3600)
        self.history.record_usage(usage(80,key="b"),self.start)
        profile = self.history.profile("a")
        self.assertEqual(0,profile["days"]["2026-10-12"]["tokens"])
        self.assertNotIn("tokens",profile["days"]["2026-10-13"])
        self.assertNotIn("20261010",profile["days"])
        self.assertEqual(1000,profile["tokenSummary"]["lifetimeTokens"])
        self.assertEqual(1,len(self.history.profile("b")["days"]))

    def test_corrupt_history_is_not_overwritten(self):
        for contents in ("not JSON",'{"version":1,"accounts":{"a":{"days":[]}}}'):
            self.history.path.write_text(contents)
            broken = UsageHistory(self.history.path)
            with self.assertRaises(ValueError):
                broken.record_usage(usage(),self.start)
            self.assertEqual(contents,self.history.path.read_text())

    def test_invalid_quota_history_blocks_both_write_paths(self):
        for fields in ({"sessionQuotaSamples": []}, {"recentQuotaSamples": {}},
                       {"quotaBaselines": {"2026-10-13": {}}}, {"hourlySamples": {"1": None}},
                       {"legacyResetEvents": []}, {"lastSample": None}, {"activity": None}):
            with self.subTest(fields=fields):
                contents = json.dumps({"version": 1, "accounts": {"a": {"days": {}, **fields}}})
                self.history.path.write_text(contents)
                broken = UsageHistory(self.history.path)
                self.assertIsNotNone(broken.load_error)
                for write in (broken.record_usage, broken.observe_usage):
                    with self.assertRaises(ValueError):
                        write(usage(), self.start)
                    self.assertEqual(contents, self.history.path.read_text())

    def test_reset_estimate_expires_at_the_scheduled_boundary(self):
        q = dict(at=self.start, used=85, duration=10080, reset=self.start+60, limitId="codex")
        self.assertIsNotNone(quota_game_status(None, q, self.start+59)["netPoints"])
        self.assertIsNone(quota_game_status(None, q, self.start+60)["netPoints"])

    def test_disappearing_short_window_only_clears_the_latest_summary(self):
        self.history.record_usage(dict(usage(), shortTermUsedPercent=12), self.start)
        self.history.record_usage(usage(), self.start+3600)
        profile = self.history.profile("a")
        self.assertNotIn("shortUsedPercent", profile["days"]["2026-10-13"])
        self.assertEqual(12, profile["hourlySamples"][str(int(self.start//3600))]["shortUsedPercent"])

    def test_atomic_failure_does_not_advance_hourly_baseline(self):
        self.history.record_usage(usage(),self.start)
        before = self.history.path.read_bytes()
        with patch("usage_history.os.replace",side_effect=OSError("disk failure")):
            with self.assertRaises(OSError):
                self.history.record_usage(usage(23),self.start+3600)
        self.assertEqual(before,self.history.path.read_bytes())
        self.assertTrue(self.history.is_record_due(self.start+3600,"a"))
        self.assertEqual(self.start,self.history.profile("a")["lastSample"]["at"])
        self.assertFalse(self.history.path.with_suffix(".json.tmp").exists())

    def test_daily_activity_retains_earlier_title_after_next_day_update(self):
        sample = usage()
        sample["activity"] = {"threads":[{"id":"t1","title":"第一天修复","project":"项目","cwd":"/project","updatedDay":"2026-10-13","updatedAt":self.start}],"updatedAt":self.start}
        self.history.record_usage(sample,self.start)
        second = stamp("2026-10-14 10:00:00")
        sample["activity"]["threads"][0].update(title="第二天完善",updatedDay="2026-10-14",updatedAt=second)
        self.history.record_usage(sample,second)
        restarted = UsageHistory(self.history.path)
        days = restarted.profile("a")["activityDays"]
        self.assertEqual("第一天修复",days["2026-10-13"]["t1"]["title"])
        self.assertEqual("第二天完善",days["2026-10-14"]["t1"]["title"])
        self.assertFalse(days["2026-10-13"]["t1"]["inferred"])
        self.assertEqual(2,len(days))

    def test_legacy_activity_backfill_is_marked_and_failure_preserves_it(self):
        old = {"id":"old","title":"旧任务","updatedDay":"2026-10-12","updatedAt":self.start-86400}
        self.history.data["accounts"]["a"] = {"days":{},"activity":{"threads":[old]}}
        self.history.record_usage(usage(),self.start)
        self.assertTrue(self.history.profile("a")["activityDays"]["2026-10-12"]["old"]["inferred"])
        self.history.record_usage(usage(23),self.start+3600)
        self.assertEqual(1,len(self.history.profile("a")["activityDays"]))

    def test_panel_collection_status_keeps_save_age_without_token_date(self):
        sample = usage()
        sample["tokens"] = {"dailyUsageBuckets":[{"startDate":"2026-10-12","tokens":0}]}
        self.history.record_usage(sample,self.start)
        profile = self.history.profile("a")
        self.assertEqual(self.start,profile["tokensCheckedAt"])
        self.assertNotIn("Token",collection_status(profile,self.start+300))
        self.assertIn("距保存 80 分钟",collection_status(profile,self.start+4800))
        self.history.record_usage(usage(22),self.start+3600)
        self.assertEqual(self.start,self.history.profile("a")["tokensCheckedAt"])

    def test_partial_sampling_growth_stays_separate_from_daily_usage_and_cached_estimate(self):
        reset=stamp("2026-10-19 13:33:25")
        self.history.record_usage(usage(12,reset),self.start)
        self.history.record_usage(usage(30,reset),self.start+3600)
        profile = self.history.profile("a")
        self.assertEqual(18, profile["days"]["2026-10-13"]["observedQuotaPoints"])
        self.assertEqual("partial", daily_quota_status(profile,profile["lastSample"],self.start+3900)["kind"])
        cached = dict(profile["lastSample"],at=self.start+3900,used=31,source="cached")
        self.assertIsNone(quota_game_status(profile,cached,self.start+3900)["netPoints"])

    def test_opening_analysis_includes_fresh_quota_without_saving_an_extra_sample(self):
        self.history.record_usage(usage(12),self.start)
        self.history.record_usage(usage(30),self.start+3600)
        before = self.history.path.read_bytes()
        with patch.object(codex_weekly,"UsageHistory",return_value=self.history),patch.object(codex_weekly,"load_settings",return_value={}),patch.object(codex_weekly,"find_codex_cli",return_value=None):
            app = codex_weekly.CodexWeeklyWindows()
        app.usage = usage(31)
        app.last_refresh = self.start+3900
        with patch.object(codex_weekly.webbrowser,"open",return_value=True):
            app._show_analysis()
        html = self.history.analysis_path("a").read_text(encoding="utf-8")
        data = json.loads(re.search(r'<script type="application/json" id="usage-data">(.*?)</script>',html,re.S).group(1))
        self.assertEqual(31,data["currentQuota"]["used"])
        self.assertEqual("refresh",data["currentQuota"]["source"])
        self.assertEqual(self.start+3600,data["lastSavedAt"])
        self.assertEqual(before,self.history.path.read_bytes())

    def test_standalone_html_uses_exact_shared_assets_and_safe_titles(self):
        sample = usage()
        title = '</script><script>alert(1)</script> __CW_UI_JS__'
        sample["activity"] = {"threads":[{"title":title,"cwd":r"C:\\项目","project":"项目","updatedDay":"2026-10-13","updatedAt":self.start}],"updatedAt":self.start}
        self.history.record_usage(sample,self.start)
        report = write_analysis(self.history.profile("a"),self.folder/"report.html",now=self.start)
        html = report.read_text(encoding="utf-8")
        for name in ("analysis-data.js","analysis-ui.js"):
            self.assertIn((ROOT/"Resources"/name).read_text(encoding="utf-8"),html)
        payload = json.loads(re.search(r'<script type="application/json" id="usage-data">(.*?)</script>',html,re.S).group(1))
        self.assertEqual(title,payload["activity"]["threads"][0]["title"])
        self.assertNotIn('</script><script>alert(1)',html)
        self.assertEqual(1,len(payload["hourlySamples"]))
        self.assertEqual("2026-10-13",payload["today"])
        self.assertIn("以太灵摆",html)
        self.assertIn("data:image/jpeg;base64,",html)
        self.assertIn("CodexWeekly-以太灵摆-",(ROOT/"Resources/analysis-ui.js").read_text(encoding="utf-8"))

    def test_frozen_resources_use_pyinstaller_bundle(self):
        with patch.object(sys,"frozen",True,create=True),patch.object(sys,"_MEIPASS",str(self.folder),create=True):
            self.assertEqual(self.folder/"Resources",analysis_resources())

    def test_windows_packaging_includes_all_shared_analysis_files(self):
        script = (ROOT/"Windows"/"build.ps1").read_text(encoding="utf-8")
        for name in ("analysis.html","analysis-data.js","analysis-ui.js","analysis-cover.jpg"):
            self.assertIn("'{}');Resources".format(name),script)
        self.assertIn("'Themes');Resources/Themes",script)
        for theme in ("storm", "archive", "letter"):
            self.assertTrue((ROOT/"Resources"/"Themes"/(theme+".png")).is_file())

    def test_card_unknown_and_cached_states_do_not_invent_zero_usage(self):
        display = codex_weekly.DisplayWindow(None,None,None)
        display.window, display.canvas, display.image_item = MagicMock(), MagicMock(), 1
        rendered = []

        def capture(_resources, _theme, **kwargs):
            rendered.append(kwargs)
            return MagicMock(size=(360, 252))

        with patch.object(codex_weekly, "render_card", side_effect=capture), \
             patch.object(codex_weekly, "analysis_resources", return_value=self.folder), \
             patch.object(codex_weekly.ImageTk, "PhotoImage", return_value=object()), \
             patch.object(display, "_work_area", return_value=(0,0,1920,1080)), \
             patch.object(display, "_place_card"), patch.object(display, "_apply_region"):
            display.update()
            display._apply_latest_state()
            self.assertIsNone(rendered[-1]["remaining"])
            display.update(usage=usage(20, self.start+60), last_refresh=self.start)
            with patch.object(time, "time", return_value=self.start+61):
                display._apply_latest_state()
            self.assertTrue(rendered[-1]["cached"])
            self.assertEqual("重置待确认", rendered[-1]["countdown"])
            self.assertEqual("暂无法估算", rendered[-1]["benefit"])
            display.update(usage=usage(0, self.start+604799), last_refresh=self.start)
            with patch.object(time, "time", return_value=self.start):
                display._apply_latest_state()
            self.assertEqual("基本持平", rendered[-1]["benefit"])
            self.assertFalse(rendered[-1]["loss"])
            display.update(usage=usage(20),error="offline")
            display._apply_latest_state()

        self.assertEqual(80, rendered[-1]["remaining"])
        self.assertTrue(rendered[-1]["cached"])

    def test_analysis_entry_generates_then_opens_file_url(self):
        key = account_key({"type":"chatgpt","id":"fixture"})
        self.history.record_usage(usage(key=key),self.start)
        with patch.object(codex_weekly,"UsageHistory",return_value=self.history),patch.object(codex_weekly,"load_settings",return_value={}),patch.object(codex_weekly,"find_codex_cli",return_value=None):
            app = codex_weekly.CodexWeeklyWindows()
        app.usage = usage(key=key)
        with patch.object(codex_weekly.webbrowser,"open",return_value=True) as opener:
            app._show_analysis()
        self.assertEqual(self.history.analysis_path(key).resolve().as_uri(),opener.call_args.args[0])
        self.assertTrue(self.history.analysis_path(key).exists())
        display = codex_weekly.DisplayWindow(None,None,None,on_analysis=app._show_analysis)
        with patch.object(codex_weekly.webbrowser,"open",return_value=True) as opener:
            display._analyze()
        opener.assert_called_once()

    def test_refresh_updates_existing_html_only_when_hourly_save_is_due(self):
        key = account_key({"type":"chatgpt","id":"fixture"})
        sample = usage(key=key)
        self.history.record_usage(sample,self.start)
        report = self.history.write_analysis(key)
        before = report.read_bytes()
        with patch.object(codex_weekly,"UsageHistory",return_value=self.history),patch.object(codex_weekly,"load_settings",return_value={}),patch.object(codex_weekly,"find_codex_cli",return_value="codex"),patch.object(codex_weekly.os.path,"isfile",return_value=True),patch.object(codex_weekly,"read_weekly_usage",return_value=usage(25,key=key)),patch.object(codex_weekly.time,"time",return_value=self.start+300):
            app = codex_weekly.CodexWeeklyWindows()
            app.usage = sample
            app._perform_refresh()
            self.assertEqual(before,report.read_bytes())
            self.assertEqual(25,app.usage["usedPercent"])
            with patch.object(codex_weekly.time,"time",return_value=self.start+3600):
                app._perform_refresh()
        self.assertNotEqual(before,report.read_bytes())
        self.assertEqual(2,len(self.history.profile(key)["hourlySamples"]))

    def test_reset_event_refresh_updates_existing_analysis_before_hourly_save(self):
        t=self.start
        previous_reset=t+604800
        previous_at=t+86400-60
        sample=usage(90,previous_reset)
        self.history.record_usage(sample,previous_at)
        report=self.history.write_analysis("a")
        before=report.read_bytes()
        refreshed=usage(2,previous_reset+86400)
        refreshed_at=t+86400+60
        with patch.object(codex_weekly,"UsageHistory",return_value=self.history),patch.object(codex_weekly,"load_settings",return_value={}),patch.object(codex_weekly,"find_codex_cli",return_value="codex"),patch.object(codex_weekly.os.path,"isfile",return_value=True),patch.object(codex_weekly,"read_weekly_usage",return_value=refreshed),patch.object(codex_weekly.time,"time",return_value=refreshed_at):
            app=codex_weekly.CodexWeeklyWindows()
            app.usage=sample
            app._perform_refresh()
        profile=self.history.profile("a")
        html=report.read_text(encoding="utf-8")
        data=json.loads(re.search(r'<script type="application/json" id="usage-data">(.*?)</script>',html,re.S).group(1))
        self.assertNotEqual(before,report.read_bytes())
        self.assertEqual(1,len(profile["hourlySamples"]))
        self.assertEqual(1,len(profile["resetEvents"]))
        self.assertEqual(2,data["resetEvents"][0]["afterUsed"])
        self.assertEqual(98,100-data["resetEvents"][0]["afterUsed"])

    @unittest.skipUnless(sys.platform == "darwin" and (ROOT / "Sources/Usage.m").exists(),"原生 Mac 参考对照需要 macOS 与完整项目")
    def test_history_and_html_payload_match_native_mac_reference(self):
        first = usage()
        first["tokens"] = {"summary":{"lifetimeTokens":1000},"dailyUsageBuckets":[{"startDate":"2026-10-12","tokens":0}]}
        first["activity"] = {"threads":[{"id":"t1","title":"复核用量","cwd":"/project","project":"project","updatedDay":"2026-10-13","updatedAt":self.start}],"updatedAt":self.start,"lookbackDays":180,"truncated":False}
        changed = usage(20,stamp("2026-10-21 01:00:00"))
        changed["limitId"] = "another-window"
        next_day = usage(15,stamp("2026-10-21 00:00:00"))
        next_day["activity"] = {"threads":[{"id":"t1","title":"下一天继续","cwd":"/project","project":"project","updatedDay":"2026-10-14","updatedAt":stamp("2026-10-14 00:00:00")}],"updatedAt":stamp("2026-10-14 00:00:00")}
        events = [
            {"at":self.start,"usage":first},
            {"at":self.start+300,"usage":usage(21)},
            {"at":self.start+3600,"usage":usage(23)},
            {"at":self.start+7200,"usage":usage(2,stamp("2026-10-20 12:00:00"))},
            {"at":self.start+12000,"usage":usage(8,stamp("2026-10-20 12:00:00"))},
            {"at":stamp("2026-10-14 00:00:00"),"usage":next_day},
            {"at":stamp("2026-10-14 01:00:00"),"usage":changed},
            {"at":self.start,"usage":usage(80,key="b")},
        ]
        t=self.start
        events.extend([
            {"at":t+86400-60,"usage":usage(90,t+604800,key="c"),"observation":True},
            {"at":t+86400+60,"usage":usage(0,t+86400+604800,key="c"),"observation":True},
            {"at":t+86400+120,"usage":usage(1,t+86400+604800,key="c"),"observation":True},
        ])
        for event in events:
            if event.get("observation"):
                self.history.observe_usage(event["usage"],event["at"])
            else:
                self.history.record_usage(event["usage"],event["at"])
        fixture = self.folder/"fixture.json"
        fixture.write_text(json.dumps({"events":events,"reportAccount":"a"}))
        executable = self.folder/"native-reference"
        subprocess.run(["xcrun","clang","-fobjc-arc","-framework","Cocoa","-framework","JavaScriptCore",str(ROOT/"Tests/compare_history.m"),str(ROOT/"Sources/Usage.m"),str(ROOT/"Sources/Analysis.m"),str(ROOT/"Sources/SessionQuota.m"),"-o",str(executable)],check=True,capture_output=True)
        native_history = self.folder/"native-history.json"
        native_html = self.folder/"native.html"
        subprocess.run([str(executable),str(fixture),str(native_history),str(native_html),str(ROOT/"Resources")],check=True,capture_output=True)
        self.assertEqual(self.history.data,json.loads(native_history.read_text()))
        python_html = write_analysis(self.history.profile("a"),self.folder/"windows.html")
        def payload(path):
            data = json.loads(re.search(r'<script type="application/json" id="usage-data">(.*?)</script>',path.read_text(),re.S).group(1))
            data.pop("generatedAt")
            for name in ("days","hourlySamples","workRecords"):
                data[name] = sorted(data[name],key=lambda r:json.dumps(r,sort_keys=True))
            return data
        self.assertEqual(payload(native_html),payload(python_html))

    def test_browser_retry_clears_only_open_error_and_keeps_record_warning(self):
        self.history.record_usage(usage(),self.start)
        with patch.object(codex_weekly,"UsageHistory",return_value=self.history),patch.object(codex_weekly,"load_settings",return_value={}),patch.object(codex_weekly,"find_codex_cli",return_value=None):
            app = codex_weekly.CodexWeeklyWindows()
        app.usage = usage()
        app.data_error = "Token 暂未更新"
        with patch.object(codex_weekly.webbrowser,"open",side_effect=[False,True]):
            app._show_analysis()
            self.assertIn("未能打开浏览器",app.analysis_error)
            app._show_analysis()
        self.assertIsNone(app.analysis_error)
        self.assertEqual("Token 暂未更新",app.data_error)


class RPCTests(unittest.TestCase):
    def read(self, mode="normal", activity=True):
        key = "fixture"
        limits = {"accountId":key,"rateLimits":{"limitId":"codex","primary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":stamp("2026-10-20 10:00:00")}}}
        responses = [{"id":1,"result":{}},{"id":2,"result":limits}]
        if mode == "retry":
            responses[1] = {"id":2,"error":{"code":-32603,"message":"transport failure"}}
            responses.append({"id":6,"result":limits})
        if mode == "legacy":
            limits.pop("accountId")
            responses.append({"id":3,"result":{"account":{"type":"chatgpt","id":key}}})
        if mode == "tokens-error":
            responses.append({"id":4,"error":{"code":-32601,"message":"unsupported token endpoint"}})
        else:
            responses.append({"id":4,"result":{"summary":None,"dailyUsageBuckets":[{"startDate":"2026-10-12","tokens":0}]}})
        if mode == "verify-error":
            responses.append({"id":5,"error":{"code":-32603,"message":"offline"}})
        elif mode == "legacy":
            responses.append({"id":5,"result":{"account":{"type":"chatgpt","id":key}}})
        else:
            responses.append({"id":5,"result":{**limits,"accountId":"other" if mode=="switch" else key}})
        now = time.time()
        responses += [{"id":100,"result":{"data":[{"id":"t1","name":"修复统计","cwd":r"C:\\Work\\项目","updatedAt":now,"preview":"Do not store full prompts"}],"nextCursor":"next"}},{"id":101,"result":{"data":[{"id":"t2","name":"整理旧报告","cwd":r"C:\\Work\\项目","updatedAt":now}],"nextCursor":None}},{"id":102,"result":{"data":[{"id":"t1","name":"duplicate","cwd":"","updatedAt":now}],"nextCursor":None}}]
        if mode == "activity-error":
            responses[-3] = {"id":100,"error":{"code":-32601,"message":"thread listing unavailable"}}
        process = FakeProcess(b"".join(json.dumps(r).encode()+b"\n" for r in responses))
        with patch.object(codex_weekly.subprocess,"Popen",return_value=process), patch.object(codex_weekly,"read_session_quota",return_value=[]):
            result = codex_weekly.read_weekly_usage("codex",include_activity=activity)
        sent = [json.loads(line) for line in process.stdin.getvalue().splitlines()]
        return result,sent

    def test_tokens_and_paginated_local_titles(self):
        result,sent = self.read()
        self.assertEqual(account_key({"type":"chatgpt","id":"fixture"}),result["accountKey"])
        self.assertEqual({},result["tokens"]["summary"])
        self.assertEqual(2,len(result["activity"]["threads"]))
        self.assertEqual("项目",result["activity"]["threads"][0]["project"])
        self.assertNotIn("preview",result["activity"]["threads"][0])
        pages = [p for p in sent if p["method"] == "thread/list"]
        self.assertEqual("next",pages[1]["params"]["cursor"])
        self.assertTrue(pages[2]["params"]["archived"])

    def test_activity_limit_crossing_from_active_to_archive(self):
        now = time.time()
        for archived_count in (40, 100):
            def request(_identifier, _method, params):
                start = 960 if params["archived"] else int(params.get("cursor", 0))
                end = 960 + archived_count if params["archived"] else min(960, start+100)
                return {"data": [{"id":str(i), "updatedAt":now} for i in range(start,end)],
                        "nextCursor": str(end) if end<960 else None}

            result = codex_weekly._read_activity(request)
            self.assertEqual(1000, len(result["threads"]))
            self.assertEqual("999", result["threads"][-1]["id"])
            self.assertTrue(result["threads"][-1]["archived"])
            self.assertEqual(archived_count>40, result["truncated"])

    def test_optional_endpoint_failures_preserve_quota(self):
        for mode in ("tokens-error","activity-error","verify-error"):
            result,_ = self.read(mode)
            self.assertEqual(20,result["usedPercent"])
            self.assertTrue(result["accountKey"])
            self.assertTrue(result.get("tokenError") or result.get("activityError"))
        result,_ = self.read("verify-error")
        self.assertNotIn("tokens",result)

    def test_account_switch_discards_mixed_result(self):
        with self.assertRaisesRegex(codex_weekly.RPCError,"账户发生变化"):
            self.read("switch")

    def test_legacy_identity_params_and_bounded_retry(self):
        result,sent = self.read("legacy")
        self.assertTrue(result["accountKey"])
        self.assertEqual({"refreshToken":False},next(m for m in sent if m.get("id")==3)["params"])
        result,sent = self.read("retry")
        self.assertEqual(3,sum(m["method"]=="account/rateLimits/read" for m in sent))
        self.assertTrue(result["accountKey"])

    def test_hidden_windows_options_with_windows_api_stub(self):
        startup = SimpleNamespace(dwFlags=0,wShowWindow=99)
        with patch.object(codex_weekly.os,"name","nt"),patch.object(subprocess,"STARTUPINFO",return_value=startup,create=True),patch.object(subprocess,"STARTF_USESHOWWINDOW",1,create=True),patch.object(subprocess,"SW_HIDE",0,create=True),patch.object(subprocess,"CREATE_NO_WINDOW",0x08000000,create=True):
            options = codex_weekly._hidden_process_options()
        self.assertEqual(1,startup.dwFlags)
        self.assertEqual(0,startup.wShowWindow)
        self.assertEqual(0x08000000,options["creationflags"])

    def test_stopping_cancels_a_hanging_request_and_terminates_cli(self):
        exited = threading.Event()
        process = FakeProcess(b"")
        process.stdout = SimpleNamespace(readline=lambda: (exited.wait(timeout=2),b"")[1], close=MagicMock())
        process.terminate = exited.set
        stop = threading.Event()
        failures = []
        def run():
            try:
                codex_weekly.read_weekly_usage("codex",stop_event=stop)
            except codex_weekly.RPCError as exc:
                failures.append(str(exc))
        with patch.object(subprocess,"Popen",return_value=process):
            worker = threading.Thread(target=run)
            worker.start()
            time.sleep(0.05)
            stop.set()
            worker.join(timeout=1)
        self.assertFalse(worker.is_alive())
        self.assertTrue(exited.is_set())
        process.stdout.close.assert_called_once_with()
        self.assertTrue(process.stderr.closed)
        self.assertEqual(["读取已取消"],failures)


if __name__ == "__main__":
    unittest.main()
