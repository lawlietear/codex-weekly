"""Synthetic account-isolation and cache checks for local session quota import."""
import hashlib
import os
import shutil
import tempfile
import time
import unittest
from pathlib import Path

import quota_math
from session_quota import read_session_quota


ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "Tests" / "fixtures" / "session-quota"


class SessionQuotaImportTests(unittest.TestCase):
    def test_account_filtering_dedup_and_append_cache_invalidation(self):
        account_key = hashlib.sha256(b"synthetic-account-A").hexdigest()
        temp_root = ROOT / "temp"
        temp_root.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="session-quota-test.", dir=temp_root) as scratch:
            codex_home = Path(scratch) / "codex-home"
            shutil.copytree(FIXTURE, codex_home)

            samples = read_session_quota(account_key, root=codex_home)
            self.assertEqual(3, len(samples))
            self.assertCountEqual([0, 12, 12], [row["used"] for row in samples])
            self.assertTrue(all(row["duration"] == 10080 for row in samples))
            self.assertEqual(samples, read_session_quota(account_key, root=codex_home))

            data = {
                "today": "2026-10-12",
                "hourlySamples": [],
                "sessionQuotaSamples": samples,
                "currentQuota": {
                    "at": 1791770400,
                    "used": 12,
                    "reset": 1792371600,
                    "duration": 10080,
                    "limitId": "codex",
                },
            }
            self.assertEqual(2, len(quota_math.quota_readings(data)))
            self.assertEqual(12, quota_math.cumulative_quota(data, "2026-10-12", "2026-10-18")["points"])

            current = codex_home / "sessions" / "current.jsonl"
            with current.open("ab") as stream:
                stream.write((FIXTURE / "append-event.jsonl").read_bytes())
            future = time.time() + 20
            os.utime(current, (future, future))

            updated = read_session_quota(account_key, root=codex_home)
            self.assertEqual(4, len(updated))
            self.assertEqual(4, len(read_session_quota(account_key, root=codex_home)))
            updated_data = {**data, "sessionQuotaSamples": updated, "currentQuota": {
                **data["currentQuota"], "at": 1791774000, "used": 22,
            }}
            self.assertEqual(3, len(quota_math.quota_readings(updated_data)))
            self.assertEqual(22, quota_math.cumulative_quota(updated_data, "2026-10-12", "2026-10-18")["points"])


if __name__ == "__main__":
    unittest.main()
