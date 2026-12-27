import io
import json
import ntpath
import sys
import threading
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import MagicMock, mock_open, patch
from types import SimpleNamespace


sys.path.insert(0, str(Path(__file__).parent))
import codex_weekly
import usage_history


class CapturedInput(io.BytesIO):
    def close(self):
        # Preserve sent protocol messages after the real reader's cleanup.
        pass


class FakeProcess:
    def __init__(self, messages):
        self.stdin = CapturedInput()
        self.stdout = io.BytesIO(messages)
        self.stderr = io.BytesIO()

    def terminate(self):
        pass

    def wait(self, timeout=None):
        return 0

    def kill(self):
        pass


class CodexWeeklyTests(unittest.TestCase):
    def setUp(self):
        scratch = Path(__file__).resolve().parent.parent / "temp"
        scratch.mkdir(exist_ok=True)
        temporary = tempfile.TemporaryDirectory(dir=scratch)
        self.addCleanup(temporary.cleanup)
        factory = patch.object(codex_weekly, "UsageHistory", side_effect=lambda: usage_history.UsageHistory(Path(temporary.name) / "history.json"))
        factory.start()
        self.addCleanup(factory.stop)

    def test_app_icon_loads_shared_resource_in_source_and_frozen_modes(self):
        project_root = Path(__file__).resolve().parent.parent
        source_resource = project_root / "Resources" / "AppIcon.png"
        source_resources = source_resource.parent.resolve()

        with patch.object(codex_weekly.sys, "frozen", False, create=True):
            self.assertEqual(source_resources, usage_history.analysis_resources())
            source_open = codex_weekly.Image.open
            with patch.object(codex_weekly.Image, "open", wraps=source_open) as opened:
                icon = codex_weekly.create_tray_icon()
                high_resolution_icon = codex_weekly.create_tray_icon(1024)
            self.assertEqual((source_resource.resolve(), source_resource.resolve()), tuple(
                Path(call.args[0]).resolve() for call in opened.call_args_list
            ))
            self.assertEqual((64, 64), icon.size)
            self.assertEqual((1024, 1024), high_resolution_icon.size)

        task_temp = project_root / "temp" / "gpt-icon-20261024"
        task_temp.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=task_temp) as bundle:
            bundled_resources = Path(bundle) / "Resources"
            bundled_resources.mkdir()
            bundled_icon = bundled_resources / "AppIcon.png"
            bundled_icon.write_bytes(source_resource.read_bytes())
            with patch.object(codex_weekly.sys, "frozen", True, create=True), \
                 patch.object(codex_weekly.sys, "_MEIPASS", bundle, create=True):
                self.assertEqual(bundled_resources, usage_history.analysis_resources())
                bundled_open = codex_weekly.Image.open
                with patch.object(codex_weekly.Image, "open", wraps=bundled_open) as opened:
                    icon = codex_weekly.create_tray_icon()
                    high_resolution_icon = codex_weekly.create_tray_icon(1024)
                self.assertEqual((bundled_icon.resolve(), bundled_icon.resolve()), tuple(
                    Path(call.args[0]).resolve() for call in opened.call_args_list
                ))
                self.assertEqual((64, 64), icon.size)
                self.assertEqual((1024, 1024), high_resolution_icon.size)

    def test_source_runtime_icon_points_to_shared_ico(self):
        with patch.object(codex_weekly.os.path, "isfile", return_value=True):
            icon_path = codex_weekly._runtime_icon_path()

        self.assertEqual("CodexWeekly.ico", Path(icon_path).name)
        self.assertEqual("CodexWeekly.App", codex_weekly.APP_USER_MODEL_ID)

    def test_display_keeps_state_before_window_is_created(self):
        usage = {"usedPercent": 18, "resetsAt": 1779826837.0}
        display = codex_weekly.DisplayWindow(None, None, None)

        display.update(usage=usage, last_refresh="2026-07-24 10:30:00")

        self.assertEqual(usage, display.latest_usage)
        self.assertEqual("2026-07-24 10:30:00", display.latest_refresh)

    def test_display_appearance_settings_are_clamped_and_kept(self):
        display = codex_weekly.DisplayWindow(
            None, None, None, opacity=0.2, always_on_top=True,
        )

        self.assertEqual(0.60, display.opacity)
        self.assertTrue(display.always_on_top)

    def test_card_position_fits_primary_or_negative_monitor_work_area(self):
        from desktop_card import fit_position

        negative_monitor = (-1920, 0, 0, 1080)
        self.assertEqual((-1902, 810), fit_position(None, (360, 252), negative_monitor))
        self.assertEqual((-360, 0), fit_position((200, -80), (360, 252), negative_monitor))

    def test_legacy_settings_and_invalid_card_values_use_defaults(self):
        legacy = json.dumps({"codexPath": "codex.exe", "alwaysOnTop": True})
        with patch("builtins.open", mock_open(read_data=legacy)):
            loaded = codex_weekly.load_settings(path="settings.json")
        self.assertEqual("storm", loaded["cardTheme"])
        self.assertIsNone(loaded["cardPosition"])

        invalid = json.dumps({"cardTheme": "missing", "cardPosition": [1, True]})
        with patch("builtins.open", mock_open(read_data=invalid)):
            loaded = codex_weekly.load_settings(path="settings.json")
        self.assertEqual("storm", loaded["cardTheme"])
        self.assertIsNone(loaded["cardPosition"])

    def test_direct_python_launch_restarts_with_pythonw(self):
        with patch.object(codex_weekly.os, "name", "nt"), \
             patch.dict(codex_weekly.os.environ, {}, clear=True), \
             patch.object(codex_weekly.sys, "executable", r"C:\Python\python.exe"), \
             patch.object(codex_weekly.os.path, "dirname", side_effect=ntpath.dirname), \
             patch.object(codex_weekly.os.path, "join", side_effect=ntpath.join), \
             patch.object(codex_weekly.os.path, "isfile", return_value=True), \
             patch.object(codex_weekly, "_hidden_process_options", return_value={}), \
             patch.object(codex_weekly.subprocess, "Popen") as popen:
            self.assertTrue(codex_weekly._relaunch_without_console())

        command = popen.call_args.args[0]
        self.assertEqual(r"C:\Python\pythonw.exe", command[0])
        self.assertEqual("1", popen.call_args.kwargs["env"][codex_weekly._GUI_RELAUNCH_ENV])

    def test_usage_is_shown_as_remaining(self):
        usage = {"usedPercent": 18, "resetsAt": None}
        self.assertEqual("Codex 本周 82%", codex_weekly._format_status(usage))
        self.assertEqual("剩余 82%", codex_weekly._format_details(usage)[0])
        self.assertEqual("5 天 13 小时", codex_weekly._format_days_hours(133))

    def test_today_token_missing_and_real_zero_remain_distinct(self):
        now = time.time()
        today = time.strftime("%Y-%m-%d", time.localtime(now))
        self.assertIsNone(codex_weekly._today_tokens({}, {}, now))
        self.assertEqual(0, codex_weekly._today_tokens(
            {"tokens": {"dailyUsageBuckets": [{"startDate": today, "tokens": 0}]}}, {}, now))
        self.assertIsNone(codex_weekly._today_tokens(
            {"tokens": {"dailyUsageBuckets": [{"startDate": "2000-01-01", "tokens": 42}]}}, {}, now))

    def test_reset_details_separate_countdown_total_and_exact_time(self):
        now = 1_000_000
        resets_at = now + 133 * 3600
        primary, detail = codex_weekly._format_reset_details(resets_at, now=now)

        self.assertEqual("5天13小时后重置", primary)
        self.assertTrue(detail.startswith("共133小时 · "))

    def test_short_reset_does_not_repeat_total_hours(self):
        now = 1_000_000
        primary, detail = codex_weekly._format_reset_details(now + 2 * 3600, now=now)

        self.assertEqual("2小时后重置", primary)
        self.assertNotIn("共2小时", detail)

    def test_short_term_reset_details_use_recovery_wording(self):
        now = 1_000_000
        text = codex_weekly._format_short_reset_details(now + 2 * 3600, now=now)

        self.assertIn("2小时后恢复", text)
        self.assertIn("01月12日", text)

    def test_short_term_reset_details_handle_missing_time(self):
        self.assertEqual("5小时恢复时间未知", codex_weekly._format_short_reset_details(None))

    def test_weekly_countdown_does_not_round_up_to_seven_days(self):
        now = 1_000_000
        almost_seven_days = now + 7 * 24 * 3600 - 30

        primary, detail = codex_weekly._format_reset_details(almost_seven_days, now=now)

        self.assertEqual("6天23小时59分后重置", primary)
        self.assertTrue(detail.startswith("共167小时59分 · "))

    def test_countdown_shows_remaining_minutes(self):
        now = 1_000_000
        primary, _detail = codex_weekly._format_reset_details(now + 2 * 3600 + 17 * 60, now=now)

        self.assertEqual("2小时17分后重置", primary)

    def test_quota_visual_levels_match_remaining_amount(self):
        self.assertEqual("normal", codex_weekly._quota_level(35))
        self.assertEqual("warning", codex_weekly._quota_level(34))
        self.assertEqual("error", codex_weekly._quota_level(14))

    def test_threshold_animation_only_triggers_when_entering_lower_band(self):
        self.assertTrue(codex_weekly._crossed_quota_threshold(36, 34))
        self.assertTrue(codex_weekly._crossed_quota_threshold(15, 14))
        self.assertFalse(codex_weekly._crossed_quota_threshold(34, 20))
        self.assertFalse(codex_weekly._crossed_quota_threshold(14, 20))

    def test_relative_refresh_time(self):
        self.assertEqual("刚刚", codex_weekly._format_relative_time(995, now=1000))
        self.assertEqual("2分钟前", codex_weekly._format_relative_time(880, now=1000))

    def test_startup_diagnostic_is_returned_instead_of_timing_out(self):
        process = FakeProcess(b"")
        process.stderr = io.BytesIO(b"Error: failed to initialize sqlite state runtime\n")

        with patch.object(codex_weekly.subprocess, "Popen", return_value=process):
            with self.assertRaisesRegex(RuntimeError, "failed to initialize sqlite"):
                codex_weekly.read_weekly_usage("codex.exe")

    def test_diagnostic_json_cannot_satisfy_a_protocol_request(self):
        process = FakeProcess(b'{"id":1,"result":{}}\n')
        process.stderr = io.BytesIO(b'{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":80,"windowDurationMins":10080}}}}\n')
        with patch.object(codex_weekly.subprocess, "Popen", return_value=process) as popen:
            with self.assertRaises(codex_weekly.RPCError):
                codex_weekly.read_weekly_usage("codex.exe")
            self.assertEqual(codex_weekly.subprocess.PIPE, popen.call_args.kwargs["stderr"])

    def test_desktop_bundled_cli_is_found_without_path_alias(self):
        bundled_cli = r"C:\Users\test\AppData\Local\OpenAI\Codex\bin\current\codex.exe"
        with patch.dict(codex_weekly.os.environ, {"LOCALAPPDATA": r"C:\Users\test\AppData\Local"}, clear=True), \
             patch.object(codex_weekly.shutil, "which", return_value=None), \
             patch.object(codex_weekly, "glob", return_value=[bundled_cli]), \
             patch.object(codex_weekly.os.path, "isfile", return_value=True), \
             patch.object(codex_weekly.os.path, "getmtime", return_value=1):
            self.assertEqual(bundled_cli, codex_weekly.find_codex_cli())

    def test_current_handshake_and_weekly_limit_parsing(self):
        response = {
            "id": 2,
            "result": {
                "rateLimits": {
                    "limitId": "codex",
                    "primary": {"usedPercent": 7, "windowDurationMins": 300, "resetsAt": 1779459394},
                    "secondary": {"usedPercent": 18, "windowDurationMins": 10080, "resetsAt": 1779826837},
                },
                "rateLimitsByLimitId": {
                    "codex": {
                        "limitId": "codex",
                        "primary": {"usedPercent": 7, "windowDurationMins": 300, "resetsAt": 1779459394},
                        "secondary": {"usedPercent": 18, "windowDurationMins": 10080, "resetsAt": 1779826837},
                    }
                },
            },
        }
        messages = b'{"id": 1, "result": {}}\n' + json.dumps(response).encode("utf-8") + b"\n"
        process = FakeProcess(messages)

        startup = SimpleNamespace(wShowWindow=0)
        with patch.object(codex_weekly, "_hidden_process_options", return_value={"creationflags":0x08000000,"startupinfo":startup}), \
             patch.object(codex_weekly.subprocess, "Popen", return_value=process) as popen:
            usage = codex_weekly.read_weekly_usage("codex.exe")

        self.assertEqual(18, usage["usedPercent"])
        self.assertEqual(1779826837.0, usage["resetsAt"])
        self.assertEqual(7, usage["shortTermUsedPercent"])
        self.assertEqual(1779459394.0, usage["shortTermResetsAt"])
        self.assertEqual(10080, usage["windowDurationMins"])
        self.assertEqual(300, usage["shortTermWindowDurationMins"])
        self.assertEqual(["codex.exe", "app-server", "--stdio"], popen.call_args.args[0])
        self.assertEqual(0x08000000, popen.call_args.kwargs["creationflags"])
        self.assertIs(startup, popen.call_args.kwargs["startupinfo"])

        sent = [json.loads(line) for line in process.stdin.getvalue().decode("utf-8").splitlines()]
        self.assertEqual("initialize", sent[0]["method"])
        self.assertEqual("CodexWeekly", sent[0]["params"]["clientInfo"]["title"])
        self.assertEqual({"method": "initialized"}, sent[1])
        self.assertEqual({"id": 2, "method": "account/rateLimits/read"}, sent[2])

    def test_nonstandard_limit_id_falls_back_to_longest_window(self):
        usage = codex_weekly._parse_limits({
            "rateLimitsByLimitId": {
                "other": {
                    "primary": {"usedPercent": 40, "windowDurationMins": 120, "resetsAt": 1000},
                    "secondary": {"usedPercent": 55, "windowDurationMins": 10080, "resetsAt": 2000},
                }
            }
        })
        self.assertEqual(55, usage["usedPercent"])
        self.assertEqual(2000.0, usage["resetsAt"])
        self.assertEqual(40, usage["shortTermUsedPercent"])

    def test_invalid_buckets_do_not_mask_valid_windows(self):
        good = {"primary": {"usedPercent": 0, "windowDurationMins": 10080}}
        bad = {"primary": {"usedPercent": None, "windowDurationMins": 20160}}
        for result, expected in [
            ({"rateLimitsByLimitId": {"codex": {}, "extra": bad}, "rateLimits": good}, "codex"),
            ({"rateLimitsByLimitId": {"bad": bad, "valid": good}}, "valid"),
            ({"rateLimitsByLimitId": {"codex": bad, "valid": good}}, "valid"),
        ]:
            with self.subTest(expected=expected):
                parsed = codex_weekly._parse_limits(result)
                self.assertEqual((expected, 0), (parsed["limitId"], parsed["usedPercent"]))

    def test_custom_window_labels_and_per_account_notifications(self):
        usage = dict(usedPercent=90, windowDurationMins=1440, resetsAt=time.time()+3600,
                     shortTermUsedPercent=15, shortTermWindowDurationMins=120, accountKey="a")
        self.assertEqual("Codex 24小时 10% · 2小时 85%", codex_weekly._format_status(usage))
        with patch.object(codex_weekly, "UsageHistory"), patch.object(codex_weekly, "find_codex_cli"), \
             patch.object(codex_weekly, "load_settings", return_value={"notificationsEnabled": True}):
            app = codex_weekly.CodexWeeklyWindows()
        app.icon = MagicMock()
        app._maybe_notify(usage)
        app._maybe_notify(usage)
        app._maybe_notify(dict(usage, accountKey="b"))
        self.assertEqual(2, app.icon.notify.call_count)
        self.assertIn("24小时", app.icon.notify.call_args.args[0])
        app._maybe_notify(dict(usage, resetsAt=time.time()-1))
        self.assertEqual(2, app.icon.notify.call_count)

    def test_settings_round_trip(self):
        path = r"C:\\Temp\\CodexWeekly\\settings.json"
        settings = {
            "codexPath": r"C:\\Tools\\codex.exe",
            "notificationsEnabled": True,
            "windowOpacity": 0.74,
            "alwaysOnTop": True,
            "cardTheme": "letter",
            "cardPosition": [-1640, 120],
            "cardMode": "mini",
            "miniPosition": [42, 43],
        }
        writer = mock_open()
        with patch("builtins.open", writer), \
             patch.object(codex_weekly.os, "makedirs"), \
             patch.object(codex_weekly.os, "replace"):
            codex_weekly.save_settings(settings, path=path)
        written = "".join(call.args[0] for call in writer().write.call_args_list)

        with patch("builtins.open", mock_open(read_data=written)):
            loaded = codex_weekly.load_settings(path=path)

        self.assertEqual(settings, loaded)

    def test_card_theme_and_negative_position_persist_via_callback(self):
        with patch.object(codex_weekly, "load_settings", return_value={"cardTheme": "storm", "cardPosition": None}), \
             patch.object(codex_weekly, "find_codex_cli", return_value=None), \
             patch.object(codex_weekly, "save_settings") as save:
            app = codex_weekly.CodexWeeklyWindows()
            app._on_card_change("archive", [-1920, 300])

        self.assertEqual("archive", app.settings["cardTheme"])
        self.assertEqual([-1920, 300], app.settings["cardPosition"])
        save.assert_called_once_with(app.settings)

    def test_cli_path_dialog_initializes_and_prefills_saved_path(self):
        with patch.object(codex_weekly, "load_settings", return_value={"codexPath": r"C:\\Tools\\codex.exe"}), \
             patch.object(codex_weekly, "find_codex_cli", return_value=None):
            app = codex_weekly.CodexWeeklyWindows()
        app.display = SimpleNamespace(window=object())
        dialog, row, actions, entry = MagicMock(), MagicMock(), MagicMock(), MagicMock()

        with patch.object(codex_weekly.tk, "Toplevel", return_value=dialog), \
             patch.object(codex_weekly.tk, "Label", return_value=MagicMock()) as label, \
             patch.object(codex_weekly.tk, "Frame", side_effect=[row, actions]), \
             patch.object(codex_weekly.tk, "Entry", return_value=entry), \
             patch.object(codex_weekly.ttk, "Button", return_value=MagicMock()):
            app._configure_codex_path()

        dialog.title.assert_called_once_with("Codex CLI 路径")
        entry.insert.assert_called_once_with(0, r"C:\\Tools\\codex.exe")
        self.assertEqual(2, label.call_count)

    def test_card_update_before_window_exists_keeps_latest_state(self):
        display = codex_weekly.DisplayWindow(None, None, None)
        usage = {"usedPercent": 0, "resetsAt": 1779826837.0}
        display.update(usage=usage, error="network", last_refresh=123, notice="partial", refreshing=True)
        self.assertEqual(usage, display.latest_usage)
        self.assertEqual("network", display.latest_error)
        self.assertEqual(123, display.latest_refresh)
        self.assertEqual("partial", display.latest_notice)
        self.assertTrue(display.refreshing)

    def test_failed_refresh_keeps_last_successful_usage(self):
        first = {"usedPercent": 18, "resetsAt": 2000.0}
        with patch.object(codex_weekly, "load_settings", return_value={"codexPath": "", "notificationsEnabled": False}), \
             patch.object(codex_weekly, "find_codex_cli", return_value="codex.exe"), \
             patch.object(codex_weekly.os.path, "isfile", return_value=True), \
             patch.object(codex_weekly, "read_weekly_usage", side_effect=[first, RuntimeError("临时失败")]):
            app = codex_weekly.CodexWeeklyWindows()
            app._perform_refresh()
            successful_at = app.last_refresh
            app._perform_refresh()

        self.assertEqual(first, app.usage)
        self.assertEqual("临时失败", app.error)
        self.assertEqual(successful_at, app.last_refresh)

    def test_repeated_refresh_is_coalesced(self):
        entered = threading.Event()
        release = threading.Event()

        def blocking_read(_path, **_kwargs):
            entered.set()
            release.wait(timeout=2)
            return {"usedPercent": 20, "resetsAt": None}

        with patch.object(codex_weekly, "load_settings", return_value={"codexPath": "", "notificationsEnabled": False}), \
             patch.object(codex_weekly, "find_codex_cli", return_value="codex.exe"), \
             patch.object(codex_weekly.os.path, "isfile", return_value=True), \
             patch.object(codex_weekly, "read_weekly_usage", side_effect=blocking_read) as reader:
            app = codex_weekly.CodexWeeklyWindows()
            self.assertTrue(app.refresh())
            self.assertTrue(entered.wait(timeout=1))
            self.assertFalse(app.refresh())
            release.set()
            deadline = time.time() + 2
            while app.refresh_guard.locked() and time.time() < deadline:
                time.sleep(0.01)

        self.assertEqual(1, reader.call_count)
        self.assertFalse(app.refresh_guard.locked())

    def test_stopped_app_does_not_schedule_timer(self):
        with patch.object(codex_weekly, "load_settings", return_value={"codexPath": "", "notificationsEnabled": False}), \
             patch.object(codex_weekly, "find_codex_cli", return_value=None):
            app = codex_weekly.CodexWeeklyWindows()
        app.stop_event.set()
        app._schedule_refresh()
        self.assertIsNone(app.timer)

    def test_tray_show_item_is_default_for_left_click(self):
        with patch.object(codex_weekly, "load_settings", return_value={"codexPath": "", "notificationsEnabled": False}), \
             patch.object(codex_weekly, "find_codex_cli", return_value=None):
            app = codex_weekly.CodexWeeklyWindows()

        self.assertTrue(app._build_menu().items[0].default)


if __name__ == "__main__":
    unittest.main()
