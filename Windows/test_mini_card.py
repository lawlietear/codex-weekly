import json
import os
from types import SimpleNamespace
from unittest.mock import MagicMock
import desktop_card
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from PIL import ImageChops

import codex_weekly as cw
from desktop_card import covers_monitor
from mini_card import _countdown, _weekly, render_mini

RESOURCES = Path(__file__).resolve().parents[1] / "Resources"
NOW = 1_800_000_000


class MiniCardTests(unittest.TestCase):
    def test_quota_window_in_either_slot(self):
        payload = dict(windowDurationMins=40320, usedPercent=77, resetsAt=NOW+1,
                       shortTermWindowDurationMins=10080, shortTermUsedPercent=14,
                       shortTermResetsAt=NOW+302400)
        self.assertEqual((14, NOW+302400), _weekly(payload))
        payload["shortTermWindowDurationMins"] = 300
        self.assertEqual((None, None), _weekly(payload))
        payload["windowDurationMins"] = 10080
        self.assertEqual((77, NOW+1), _weekly(payload))

    def test_independent_rings_and_labels(self):
        def draw(used, remaining_seconds, error=None, observed=NOW):
            return render_mini(RESOURCES, dict(usedPercent=used, windowDurationMins=10080,
                                               resetsAt=NOW+remaining_seconds), error, observed, NOW, 328)
        half = draw(14, 302400)
        def changed(a, b, box):
            return ImageChops.difference(a.convert("RGB"), b.convert("RGB")).crop(box).getbbox()
        # The half-cycle diamond is at six o'clock; the noon quota tick is separate.
        self.assertTrue(changed(half, draw(14, 151200), (155, 240, 172, 256)))
        self.assertFalse(changed(half, draw(0, 302400), (155, 240, 172, 256)))
        self.assertTrue(changed(draw(100, 302400), draw(0, 302400), (158, 53, 169, 71)))
        self.assertTrue(changed(half, draw(14, 302400, "offline"), (115, 182, 213, 214)))
        self.assertTrue(changed(half, draw(14, 302400, observed=NOW-601), (115, 182, 213, 214)))
        self.assertEqual((0,0,0,0), half.getpixel((0,0)))

    def test_missing_expired_and_end_of_cycle(self):
        for used, reset, unavailable, expected in [
            (None,None,False,"正在读取…"), (None,None,True,"等待读取周额度"),
            (0,None,False,"重置时间未知"), (0,NOW,False,"重置待确认"),
            (100,NOW+1,False,"距重置  1 分钟"), (14,NOW+302400,False,"距重置  3 天 12 小时"),
        ]:
            self.assertEqual(expected, "".join(_countdown(used, reset, NOW, unavailable)))

    def test_legacy_settings_and_mode_positions(self):
        with patch("builtins.open", unittest.mock.mock_open(read_data=json.dumps({"cardTheme":"letter"}))):
            self.assertEqual("standard", cw.load_settings("old.json")["cardMode"])
        save = Mock()
        card = cw.DisplayWindow(None,None,None,theme="letter",position=[20,40],mini_position=[-164,70],
                                on_card_change=save)
        card._toggle_mode()
        self.assertEqual(("mini", [-164,70]), (card.mode, card.position))
        card.position = [-200,120]
        card._toggle_mode()
        self.assertEqual(("standard", [20,40]), (card.mode, card.position))
        save.assert_called_with("letter", [20,40], "standard", [-200,120])

    def test_fullscreen_bounds(self):
        monitor = (-1920,0,0,1080)
        self.assertTrue(covers_monitor(monitor,monitor))
        self.assertFalse(covers_monitor((-1920,0,0,1040),monitor))
        self.assertFalse(covers_monitor((0,0,1920,1080),monitor))

    def test_auto_hide_restores_once_but_manual_close_destroys(self):
        tray = Mock()
        card = cw.DisplayWindow(None,None,None,position=[10,20],on_fullscreen=tray)
        card.window = Mock()
        with patch.object(cw, "foreground_fullscreen", side_effect=[True, True, False, False]), patch.object(card, "_apply_region"):
            for _ in range(4):
                card._sync_fullscreen()
        card.window.withdraw.assert_called_once()
        card.window.deiconify.assert_called_once()
        self.assertEqual([True,False],[args[0][0] for args in tray.call_args_list])
        card._close()
        card._pump()
        card.window.destroy.assert_called_once()


def foreground_result(*, window_class="ApplicationFrameWindow", pid=12345,
                      origin=(0, 0), client=(1920, 1080), monitor=(0, 0, 1920, 1080)):
    user = SimpleNamespace()
    user.GetForegroundWindow = MagicMock(return_value=7)

    def set_pid(_hwnd, pointer):
        pointer._obj.value = pid
        return 1

    def set_class(_hwnd, buffer, _length):
        buffer.value = window_class
        return len(window_class)

    def set_client(_hwnd, pointer):
        rect = pointer._obj
        rect.left = rect.top = 0
        rect.right, rect.bottom = client
        return 1

    def set_origin(_hwnd, pointer):
        pointer._obj.x, pointer._obj.y = origin
        return 1

    def set_monitor(_handle, pointer):
        rect = pointer._obj.monitor
        rect.left, rect.top, rect.right, rect.bottom = monitor
        return 1

    user.GetWindowThreadProcessId = MagicMock(side_effect=set_pid)
    user.GetClassNameW = MagicMock(side_effect=set_class)
    user.GetClientRect = MagicMock(side_effect=set_client)
    user.ClientToScreen = MagicMock(side_effect=set_origin)
    user.MonitorFromPoint = MagicMock(return_value=11)
    user.GetMonitorInfoW = MagicMock(side_effect=set_monitor)
    return user


class FullscreenDetectionTests(unittest.TestCase):
    def test_monitor_coverage_excludes_taskbar_gap_and_partial_windows(self):
        monitor = (0, 0, 1920, 1080)
        self.assertTrue(desktop_card.covers_monitor((0, 0, 1920, 1080), monitor))
        self.assertTrue(desktop_card.covers_monitor((-20, -10, 1940, 1090), monitor))
        self.assertFalse(desktop_card.covers_monitor((0, 0, 1920, 1040), monitor))
        self.assertFalse(desktop_card.covers_monitor((0, 0, 1919, 1080), monitor))

    def test_fullscreen_detection_uses_card_monitor_and_client_bounds(self):
        monitor = (-1920, 0, 0, 1080)
        user = foreground_result(origin=(-1920, 0), client=(1920, 1080), monitor=monitor)
        with patch.object(desktop_card.os, "name", "nt"), \
             patch.object(desktop_card.ctypes, "windll", SimpleNamespace(user32=user), create=True):
            self.assertTrue(desktop_card.foreground_fullscreen((-1500, 500)))

        point = user.MonitorFromPoint.call_args.args[0]
        self.assertEqual((-1500, 500), (point.x, point.y))

        taskbar_gap = foreground_result(
            origin=(-1920, 0), client=(1920, 1040), monitor=monitor,
        )
        with patch.object(desktop_card.os, "name", "nt"), \
             patch.object(desktop_card.ctypes, "windll", SimpleNamespace(user32=taskbar_gap), create=True):
            self.assertFalse(desktop_card.foreground_fullscreen((-1500, 500)))

    def test_desktop_and_own_process_are_not_fullscreen_apps(self):
        desktop = foreground_result(window_class="Progman")
        with patch.object(desktop_card.os, "name", "nt"), \
             patch.object(desktop_card.ctypes, "windll", SimpleNamespace(user32=desktop), create=True):
            self.assertFalse(desktop_card.foreground_fullscreen((500, 500)))
        desktop.GetClientRect.assert_not_called()

        own = foreground_result(pid=os.getpid())
        with patch.object(desktop_card.os, "name", "nt"), \
             patch.object(desktop_card.ctypes, "windll", SimpleNamespace(user32=own), create=True):
            self.assertFalse(desktop_card.foreground_fullscreen((500, 500)))
        own.GetClassNameW.assert_not_called()


if __name__ == "__main__":
    unittest.main()
