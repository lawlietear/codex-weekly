"""Cross-language fixtures for quota math shared with Resources/analysis-data.js."""
import json
import os
import time
import unittest
from datetime import date, timedelta
from pathlib import Path

import quota_math
from codex_weekly import _remaining_percent


ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "Tests" / "fixtures" / "quota-unification.json"


class QuotaMathFixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = json.loads(FIXTURE.read_text(encoding="utf-8"))
        cls.original_tz = os.environ.get("TZ")
        os.environ["TZ"] = cls.fixture["timezone"]
        if hasattr(time, "tzset"):
            time.tzset()

    @classmethod
    def tearDownClass(cls):
        if cls.original_tz is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = cls.original_tz
        if hasattr(time, "tzset"):
            time.tzset()

    def test_shared_cycles_and_period_totals(self):
        for case in self.fixture["cycleCases"]:
            with self.subTest(case=case["name"]):
                data = case["data"]
                start, end = case["range"]
                expected = case["expected"]
                cycles = quota_math.quota_cycles(data)
                actual = quota_math.cumulative_quota(data, start, end)
                self.assertEqual(expected["cycles"], len(cycles))
                self.assertAlmostEqual(expected["points"], actual["points"], places=9)
                if "resetEvents" in expected:
                    self.assertEqual(expected["resetEvents"], len(quota_math.reset_history(data)))
                if "samplingGrowth" in expected:
                    self.assertAlmostEqual(
                        expected["samplingGrowth"],
                        quota_math.sampling_growth(data, start)["points"],
                        places=9,
                    )
                if "septemberPoints" in expected:
                    september = quota_math.cumulative_quota(data, "2026-09-01", "2026-09-30")
                    self.assertAlmostEqual(expected["septemberPoints"], september["points"], places=9)

    def test_reset_history_cycle_anchor_and_schedule_boundaries(self):
        for case in self.fixture["resetHistoryCases"]:
            with self.subTest(case=case["name"]):
                events = quota_math.reset_history(case["data"])
                expected = case["expected"]
                self.assertEqual(1, len(events))
                event = events[0]
                for field in ("kind", "status", "previousCycleAt"):
                    if field in expected:
                        self.assertEqual(expected[field], event[field])
                for field in ("elapsedDays", "costPoints", "netPoints"):
                    if field in expected:
                        self.assertAlmostEqual(expected[field], event[field], places=9)

    def test_legacy_daily_quota_samples_use_unambiguous_cycle_boundaries(self):
        for case in self.fixture["legacyDailyCases"]:
            with self.subTest(case=case["name"]):
                start, end = case["range"]
                expected = case["expected"]
                data = case["data"]
                self.assertEqual(expected["readings"], len(quota_math.quota_readings(data)))
                self.assertEqual(expected["cycles"], len(quota_math.quota_cycles(data)))
                self.assertEqual(expected["points"], quota_math.cumulative_quota(data, start, end)["points"])

    def test_daily_estimation_boundary_and_real_zero(self):
        for case in self.fixture["dailyCases"]:
            with self.subTest(case=case["name"]):
                actual = quota_math.daily_quota_status(case["data"], case["quota"], case["today"])
                expected = case["expected"]
                self.assertEqual(expected["kind"], actual["kind"])
                self.assertEqual(expected["value"], actual["value"])
                if "labelContains" in expected:
                    self.assertIn(expected["labelContains"], actual["label"])
                if "cycles" in expected:
                    self.assertEqual(expected["cycles"], len(quota_math.quota_cycles(case["data"])))
                if "resetEvents" in expected:
                    self.assertEqual(expected["resetEvents"], len(quota_math.reset_history(case["data"])))

    def test_daily_reference_uses_exact_unrounded_value(self):
        self.assertEqual(self.fixture["dailyReference"], quota_math.DAILY_REFERENCE)
        start = "2026-10-12"
        for case in self.fixture["referenceCases"]:
            with self.subTest(days=case["elapsedDays"]):
                end = (date.fromisoformat(start) + timedelta(days=case["elapsedDays"] - 1)).isoformat()
                data = {
                    "today": end,
                    "hourlySamples": [{
                        "at": 1791738000,
                        "used": case["used"],
                        "reset": 1792339200,
                        "duration": 10080,
                        "limitId": "codex",
                    }],
                }
                actual = quota_math.cumulative_excess(data, start, end)
                self.assertEqual(case["elapsedDays"], actual["referenceDays"])
                self.assertAlmostEqual(case["expectedDifference"], actual["netPoints"], places=9)
                if case["elapsedDays"] < 7:
                    at = 1791738000
                    quota = {
                        "at": at,
                        "used": case["used"],
                        "reset": at + (7 - case["elapsedDays"]) * 86400,
                        "duration": 10080,
                        "limitId": "codex",
                        "source": "refresh",
                    }
                    game = quota_math.quota_game_status({"today": start, "hourlySamples": []}, quota, at)
                    self.assertAlmostEqual(case["elapsedDays"], game["delayDays"], places=9)
                    self.assertAlmostEqual(case["expectedDifference"], game["netPoints"], places=9)

    def test_display_remaining_matches_half_even_rounding(self):
        for case in self.fixture["remainingCases"]:
            with self.subTest(used=case["used"]):
                self.assertEqual(case["expectedRemaining"], _remaining_percent(case["used"]))
                self.assertEqual(100, case["expectedUsed"] + case["expectedRemaining"])

    def test_profile_adapter_retains_new_and_legacy_quota_sources(self):
        sample = {"at": 1791738000, "used": 0, "reset": 1792339200, "duration": 10080, "limitId": "codex"}
        profile = {
            "days": {"2026-10-12": {"date": "2026-10-12", "tokens": 0}},
            "hourlySamples": {"hour": sample},
            "sessionQuotaSamples": {"session": sample},
            "quotaBaselines": {"midnight": sample},
            "recentQuotaSamples": [sample],
            "resetEvents": {"current": {"id": "current"}},
            "legacyResetEvents": {"legacy": {"id": "legacy"}},
            "quotaObservation": sample,
        }
        converted = quota_math.math_data(profile, timestamp=1791738000)
        self.assertEqual([sample], converted["hourlySamples"])
        self.assertEqual([sample], converted["sessionQuotaSamples"])
        self.assertEqual([sample], converted["quotaBaselines"])
        self.assertEqual([{"id": "current"}], converted["resetEvents"])
        self.assertEqual([{"id": "legacy"}], converted["legacyResetEvents"])
        self.assertEqual(sample, converted["currentQuota"])
        self.assertEqual(0, converted["days"][0]["tokens"])


if __name__ == "__main__":
    unittest.main()
