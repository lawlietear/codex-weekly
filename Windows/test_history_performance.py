"""Focused regressions for copy-on-write history and quota-only card calculations."""

import copy
import json
import os
import sys
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
SOURCE = Path(os.environ.get("HISTORY_TEST_SOURCE", ROOT)).resolve()
sys.path.insert(0, str(SOURCE / "Windows"))

import quota_math
import usage_history
from usage_history import UsageHistory, quota_game_status


def stamp(value):
    return datetime.fromisoformat(value).timestamp()


def legacy_history():
    old_at = stamp("2026-10-30 23:05:00")
    old_reset = stamp("2026-11-06 23:05:00")
    last = {"date": "2026-10-30", "at": old_at, "used": 20, "reset": old_reset, "duration": 10080, "limitId": "codex"}
    legacy = {
        "id": "legacy-event",
        "date": "2026-10-24",
        "at": stamp("2026-10-24 12:00:00"),
        "observedAt": stamp("2026-10-24 12:01:00"),
        "previousAt": stamp("2026-10-24 11:59:00"),
        "previousResetAt": stamp("2026-10-31 11:59:00"),
        "newResetAt": stamp("2026-10-31 12:00:00"),
        "beforeUsed": 88,
        "afterUsed": 0,
        "limitId": "codex",
    }
    prior = {
        "id": "older", "title": "既有任务", "project": "demo", "cwd": "/synthetic/demo",
        "updatedDay": "2026-10-29", "updatedAt": stamp("2026-10-29 10:00:00"),
    }
    old_baseline_at = stamp("2026-10-30 23:50:00")
    prior_update = stamp("2026-10-31 00:04:00")
    existing_activity = {
        "id": "newer", "title": "旧标题", "project": "demo", "cwd": "/synthetic/demo",
        "date": "2026-10-31", "updatedDay": "2026-10-31", "updatedAt": prior_update,
        "firstObservedAt": prior_update, "lastObservedAt": prior_update, "inferred": False,
    }
    profile = {
        "days": {
            "2026-10-30": {
                "date": "2026-10-30", "firstAt": old_at, "lastAt": old_at, "lastUsedPercent": 20,
                "longDurationMins": 10080, "limitId": "codex", "samples": 1, "observedQuotaPoints": 0, "partial": True,
            }
        },
        "lastSample": last,
        "hourlySamples": {str(int(old_at // 3600)): last},
        "sessionQuotaSamples": {
            "legacy:1": {"at": old_at - 3600, "used": 18, "reset": old_reset, "duration": 10080, "limitId": "codex", "source": "session"}
        },
        "quotaBaselines": {
            "2026-10-31": {"at": old_baseline_at, "date": "2026-10-30", "used": 19,
                           "reset": stamp("2026-11-06 23:50:00"), "duration": 10080, "limitId": "codex"}
        },
        "resetEvents": {"legacy-event": legacy},
        "activity": {"threads": [prior]},
        "activityDays": {
            "2026-10-31": {
                "newer": existing_activity,
                "retained": {"id": "retained", "title": "保留记录", "date": "2026-10-31", "updatedDay": "2026-10-31", "updatedAt": prior_update},
            }
        },
        "tokenSummary": {"lifetimeTokens": 700, "promptTokens": 250},
    }
    other = {
        "days": {"2026-10-30": {"date": "2026-10-30", "tokens": 12}},
        "tokenSummary": {"lifetimeTokens": 12},
        "activityDays": {"2026-10-30": {"other": {"id": "other", "date": "2026-10-30"}}},
    }
    return {"version": 1, "accounts": {"a": profile, "b": other}}


def refresh_usage(now):
    return {
        "accountKey": "a", "limitId": "codex", "usedPercent": 2,
        "resetsAt": stamp("2026-11-07 12:00:00"), "windowDurationMins": 10080,
        "shortTermUsedPercent": 3,
        "sessionQuotaSamples": [
            {"at": stamp("2026-10-31 11:59:00"), "used": 90, "reset": stamp("2026-10-31 12:00:00"),
             "duration": 10080, "limitId": "codex", "source": "session"},
            {"at": stamp("2026-10-31 12:00:00"), "used": 0, "reset": stamp("2026-11-07 12:00:00"),
             "duration": 10080, "limitId": "codex", "source": "session"},
            {"at": stamp("2026-10-31 12:00:00"), "used": 0, "reset": stamp("2026-11-07 12:00:00"),
             "duration": 10080, "limitId": "codex", "source": "session"},
        ],
        "tokens": {"summary": {"lifetimeTokens": 1000},
                   "dailyUsageBuckets": [{"startDate": "2026-10-30", "tokens": 500}]},
        "activity": {
            "updatedAt": now,
            "threads": [{
                "id": "newer", "title": "本次任务", "project": "demo", "cwd": "/synthetic/demo",
                "updatedDay": "2026-10-31", "updatedAt": now,
            }],
        },
    }


class HistoryPerformanceTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "temp").mkdir(exist_ok=True)
        temporary = tempfile.TemporaryDirectory(prefix="history-performance-", dir=ROOT / "temp")
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name)
        self.path = self.folder / "history.json"
        self.path.write_text(json.dumps(legacy_history(), ensure_ascii=False), encoding="utf-8")

    def test_existing_history_failure_keeps_references_input_and_disk_then_retries(self):
        now = stamp("2026-10-31 00:05:00")
        history = UsageHistory(self.path)
        old_data = history.data
        old_profile = history.data["accounts"]["a"]
        old_second_profile = history.data["accounts"]["b"]
        old_snapshot = copy.deepcopy(old_data)
        original_bytes = self.path.read_bytes()
        usage = refresh_usage(now)
        input_snapshot = copy.deepcopy(usage)

        with patch.object(usage_history, "atomic_write", side_effect=OSError("synthetic write failure")):
            with self.assertRaises(OSError):
                history.record_usage(usage, now)

        self.assertIs(history.data, old_data)
        self.assertIs(history.data["accounts"]["a"], old_profile)
        self.assertIs(history.data["accounts"]["b"], old_second_profile)
        self.assertEqual(old_snapshot, history.data)
        self.assertEqual(original_bytes, self.path.read_bytes())
        self.assertEqual(input_snapshot, usage)

        self.assertTrue(history.record_usage(usage, now))
        profile = history.data["accounts"]["a"]
        self.assertEqual(2, profile["quotaBaselines"]["2026-10-31"]["used"])
        self.assertEqual(1000, profile["tokenSummary"]["lifetimeTokens"])
        self.assertEqual(500, profile["days"]["2026-10-30"]["tokens"])
        self.assertEqual(now, profile["quotaBaselines"]["2026-10-31"]["at"])
        self.assertEqual(250, profile["tokenSummary"]["promptTokens"])
        self.assertEqual("本次任务", profile["activityDays"]["2026-10-31"]["newer"]["title"])
        self.assertIn("retained", profile["activityDays"]["2026-10-31"])
        self.assertEqual(3, len(profile["sessionQuotaSamples"]))
        self.assertEqual(old_snapshot["accounts"]["a"]["resetEvents"]["legacy-event"],
                         profile["legacyResetEvents"]["legacy-event"])
        self.assertEqual(old_snapshot, old_data)
        self.assertEqual(old_snapshot["accounts"]["a"], old_profile)
        self.assertEqual(old_snapshot["accounts"]["b"], old_second_profile)
        self.assertEqual(old_snapshot["accounts"]["b"], history.data["accounts"]["b"])

    def test_observation_failure_keeps_nested_state_input_and_disk_then_retries(self):
        now = stamp("2026-10-31 00:05:00")
        history = UsageHistory(self.path)
        old_data = history.data
        old_profile = history.data["accounts"]["a"]
        old_second_profile = history.data["accounts"]["b"]
        old_snapshot = copy.deepcopy(old_data)
        original_bytes = self.path.read_bytes()
        usage = {"accountKey": "a", "limitId": "codex", "usedPercent": 5,
                 "resetsAt": stamp("2026-11-07 12:00:00"), "windowDurationMins": 10080}
        input_snapshot = copy.deepcopy(usage)

        with patch.object(usage_history, "atomic_write", side_effect=OSError("synthetic observe failure")):
            with self.assertRaises(OSError):
                history.observe_usage(usage, now)

        self.assertIs(history.data, old_data)
        self.assertIs(history.data["accounts"]["a"], old_profile)
        self.assertIs(history.data["accounts"]["b"], old_second_profile)
        self.assertEqual(old_snapshot, history.data)
        self.assertEqual(original_bytes, self.path.read_bytes())
        self.assertEqual(input_snapshot, usage)
        history.observe_usage(usage, now)
        self.assertEqual(5, history.data["accounts"]["a"]["quotaObservation"]["used"])
        self.assertEqual(old_snapshot, old_data)
        self.assertEqual(old_snapshot["accounts"]["a"], old_profile)
        self.assertEqual(old_snapshot["accounts"]["b"], old_second_profile)

    def test_writing_second_account_keeps_other_profile_reference_and_contents(self):
        history = UsageHistory(self.path)
        profile_a_before = copy.deepcopy(history.data["accounts"]["a"])
        usage = refresh_usage(stamp("2026-10-31 00:05:00"))
        usage["accountKey"] = "b"

        self.assertTrue(history.record_usage(usage, stamp("2026-10-31 00:05:00")))
        self.assertEqual(profile_a_before, history.data["accounts"]["a"])

    def test_batched_sampling_tracks_peaks_through_unselected_days(self):
        start = stamp("2026-10-30 00:00:00")

        def sample(day, hour, used):
            return {"at": start + day * 86400 + hour * 3600, "used": used,
                    "reset": start + 7 * 86400, "duration": 10080, "limitId": "codex"}

        data = {"hourlySamples": [
            sample(0, 0, 10), sample(0, 1, 18), sample(1, 0, 30),
            sample(2, 0, 20), sample(2, 1, 32), sample(3, 0, 33), sample(3, 1, 33),
            sample(4, 0, 40), dict(sample(4, 1, 42), limitId="other"),
        ]}
        days = ["2026-10-30", "2026-11-01", "2026-11-02", "2026-11-03", "2026-11-04"]
        batch = quota_math.sampling_growth_by_day(data, days)
        self.assertEqual(set(days), set(batch))
        self.assertEqual([8, 2, 0, None, None], [batch[day]["points"] for day in days])
        self.assertTrue(batch["2026-11-03"]["incompatible"])
        self.assertFalse(batch["2026-11-04"]["incompatible"])

    def test_card_net_points_match_full_history_for_current_quota_only(self):
        full_profile = legacy_history()["accounts"]["a"]
        now = stamp("2026-10-31 00:05:00")
        valid = {"at": now, "used": 24, "reset": now + 5 * 86400, "duration": 10080, "limitId": "codex"}
        expired = dict(valid, at=now - 4000)
        cross_day_at = stamp("2026-10-31 23:59:00")
        cross_day = {"at": cross_day_at, "used": 24, "reset": cross_day_at + 5 * 86400,
                     "duration": 10080, "limitId": "codex"}

        cases = [
            (full_profile, valid, now),
            (full_profile, expired, now),
            (full_profile, cross_day, cross_day_at + 300),
            ({"days": {}, "hourlySamples": {}}, valid, now),
        ]
        for profile, quota, timestamp in cases:
            with self.subTest(at=quota["at"], timestamp=timestamp):
                full = quota_game_status(profile, quota, timestamp)["netPoints"]
                slim = quota_game_status(None, quota, timestamp)["netPoints"]
                self.assertEqual(full, slim)


if __name__ == "__main__":
    unittest.main()
