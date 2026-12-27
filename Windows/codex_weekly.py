#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Compact Windows tray monitor for local Codex rate limits."""

import ctypes
import json
import ntpath
import os
import queue
import shutil
import subprocess
import sys
import threading
import time
import webbrowser
import tkinter as tk
from datetime import datetime
from glob import glob
from tkinter import filedialog, ttk

from usage_history import UsageHistory, account_key, number, collection_status, quota_game_status, analysis_resources

import pystray
from PIL import Image, ImageTk
from desktop_card import THEMES, card_theme, card_position, fit_position, work_area, window_scale, round_window, render_card
from desktop_card import foreground_fullscreen
from mini_card import render_mini
from session_quota import read_session_quota


REFRESH_INTERVAL_SEC = 5 * 60
REQUEST_TIMEOUT_SEC = 12
APP_NAME = "CodexWeekly"
APP_VERSION = "2.6.6"
APP_USER_MODEL_ID = "CodexWeekly.App"
SETTINGS_FILENAME = "settings.json"
_GUI_RELAUNCH_ENV = "CODEX_WEEKLY_GUI_RELAUNCHED"
MIN_WINDOW_OPACITY = 0.60


def _coerce_window_opacity(value):
    try:
        value = float(value)
    except (TypeError, ValueError):
        value = 1.0
    return round(max(MIN_WINDOW_OPACITY, min(1.0, value)), 2)


def _settings_file_path():
    base = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    return os.path.join(base, APP_NAME, SETTINGS_FILENAME)


def load_settings(path=None):
    """Load local settings, falling back to safe defaults."""
    defaults = {
        "codexPath": "",
        "notificationsEnabled": False,
        "windowOpacity": 1.0,
        "alwaysOnTop": False,
        "cardTheme": "storm",
        "cardPosition": None,
        "miniPosition": None,
        "cardMode": "standard",
    }
    try:
        with open(path or _settings_file_path(), "r", encoding="utf-8") as handle:
            saved = json.load(handle)
        if isinstance(saved, dict):
            defaults.update({key: saved[key] for key in defaults if key in saved})
    except (OSError, ValueError, TypeError):
        pass
    defaults["windowOpacity"] = _coerce_window_opacity(defaults["windowOpacity"])
    defaults["alwaysOnTop"] = bool(defaults["alwaysOnTop"])
    defaults["cardTheme"] = card_theme(defaults["cardTheme"])
    defaults["cardPosition"] = card_position(defaults["cardPosition"])
    defaults["miniPosition"] = card_position(defaults["miniPosition"])
    defaults["cardMode"] = "mini" if defaults["cardMode"] == "mini" else "standard"
    return defaults


def save_settings(settings, path=None):
    """Persist settings atomically without storing account or usage data."""
    target = path or _settings_file_path()
    os.makedirs(os.path.dirname(target), exist_ok=True)
    temporary = target + ".tmp"
    payload = {
        "codexPath": str(settings.get("codexPath") or ""),
        "notificationsEnabled": bool(settings.get("notificationsEnabled", False)),
        "windowOpacity": _coerce_window_opacity(settings.get("windowOpacity", 1.0)),
        "alwaysOnTop": bool(settings.get("alwaysOnTop", False)),
        "cardTheme": card_theme(settings.get("cardTheme")),
        "cardPosition": card_position(settings.get("cardPosition")),
        "miniPosition": card_position(settings.get("miniPosition")),
        "cardMode": "mini" if settings.get("cardMode") == "mini" else "standard",
    }
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, indent=2)
    os.replace(temporary, target)


def find_codex_candidates(settings=None):
    """Return valid Codex CLI candidates in preference order."""
    settings = settings or load_settings()
    raw_candidates = []
    explicit = os.environ.get("CODEX_CLI_PATH")
    if explicit:
        raw_candidates.append(explicit)
    if settings.get("codexPath"):
        raw_candidates.append(settings["codexPath"])

    desktop_pattern = os.path.join(
        os.environ.get("LOCALAPPDATA", ""), "OpenAI", "Codex", "bin", "*", "codex.exe"
    )
    desktop_candidates = [path for path in glob(desktop_pattern) if os.path.isfile(path)]
    desktop_candidates.sort(key=os.path.getmtime, reverse=True)
    raw_candidates.extend(desktop_candidates)

    from_path = shutil.which("codex")
    if from_path:
        raw_candidates.append(from_path)
    raw_candidates.extend([
        os.path.join(os.environ.get("APPDATA", ""), "npm", "codex.cmd"),
        os.path.join(os.environ.get("LOCALAPPDATA", ""), "npm", "codex.cmd"),
        os.path.join(os.environ.get("PROGRAMFILES", "C:\\Program Files"), "nodejs", "codex.cmd"),
        os.path.join(
            os.environ.get("PROGRAMFILES(X86)", "C:\\Program Files (x86)"), "nodejs", "codex.cmd"
        ),
    ])

    candidates = []
    seen = set()
    for value in raw_candidates:
        if not value:
            continue
        path = os.path.expandvars(os.path.expanduser(str(value).strip().strip('"')))
        key = os.path.normcase(os.path.abspath(path))
        if key not in seen and os.path.isfile(path):
            seen.add(key)
            candidates.append(path)
    return candidates


def find_codex_cli(settings=None):
    candidates = find_codex_candidates(settings)
    return candidates[0] if candidates else None


def _hidden_process_options():
    """Return subprocess options that suppress console windows on Windows."""
    if os.name != "nt":
        return {}
    startupinfo = subprocess.STARTUPINFO()
    startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startupinfo.wShowWindow = subprocess.SW_HIDE
    return {"creationflags": subprocess.CREATE_NO_WINDOW, "startupinfo": startupinfo}


class RPCError(RuntimeError):
    def __init__(self, message, code=None):
        super().__init__(message)
        self.code = code


def read_weekly_usage(codex_path, include_activity=False, stop_event=None):
    """Read quota, optional token history and local task metadata through the CLI."""
    proc = subprocess.Popen(
        [codex_path, "app-server", "--stdio"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=False,
        **_hidden_process_options(),
    )
    try:
        condition = threading.Condition()
        responses = {}
        closed = False
        diagnostics = []

        def log_diagnostic(message):
            with condition:
                diagnostics.append(message.strip())
                diagnostics[:] = diagnostics[-3:]

        def drain_stderr():
            # Keep diagnostics out of the JSON stream, including mid-response writes.
            with proc.stderr:
                for line in proc.stderr:
                    log_diagnostic(line.decode("utf-8", errors="replace"))

        errors = threading.Thread(target=drain_stderr, daemon=True)
        errors.start()

        def reader():
            nonlocal closed
            try:
                while True:
                    line = proc.stdout.readline()
                    if not line:
                        break
                    if not line.strip():
                        continue
                    try:
                        message = json.loads(line.decode("utf-8"))
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        log_diagnostic(line.decode("utf-8", errors="replace"))
                        continue
                    if isinstance(message, dict) and isinstance(message.get("id"), int):
                        with condition:
                            responses[message["id"]] = message
                            condition.notify_all()
            except Exception as exc:
                log_diagnostic(str(exc))
            finally:
                proc.stdout.close()
                errors.join(timeout=0.1)
                with condition:
                    closed = True
                    condition.notify_all()

        responses_thread = threading.Thread(target=reader, daemon=True)
        responses_thread.start()

        def send(payload):
            proc.stdin.write((json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8"))
            proc.stdin.flush()

        def request(identifier, method, params=None):
            if stop_event and stop_event.is_set():
                raise RPCError("读取已取消")
            payload = {"id": identifier, "method": method}
            if params is not None:
                payload["params"] = params
            try:
                send(payload)
            except (OSError, ValueError) as exc:
                raise RPCError("Codex CLI 管道已关闭") from exc
            deadline = time.monotonic() + REQUEST_TIMEOUT_SEC
            with condition:
                while identifier not in responses:
                    if stop_event and stop_event.is_set():
                        raise RPCError("读取已取消")
                    if closed:
                        raise RPCError("\n".join(diagnostics[-3:]) or "Codex CLI 在读取 {} 前退出".format(method))
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        raise RPCError("{}：{} 秒内未响应".format(method, REQUEST_TIMEOUT_SEC))
                    condition.wait(min(remaining, 0.25))
                message = responses.pop(identifier)
            error = message.get("error")
            if isinstance(error, dict):
                raise RPCError("{}：{}".format(method, _json_rpc_error(message)), error.get("code"))
            result = message.get("result")
            if not isinstance(result, dict):
                raise RPCError("{}：返回结构无效".format(method))
            return result

        request(1, "initialize", {
                "clientInfo": {"name": APP_NAME, "title": APP_NAME, "version": APP_VERSION},
                "capabilities": {},
        })
        send({"method": "initialized"})
        try:
            limits = request(2, "account/rateLimits/read")
        except RPCError as exc:
            if exc.code != -32603:
                raise
            limits = request(6, "account/rateLimits/read")
        usage = _parse_limits(limits)
        has_account_id = isinstance(limits.get("accountId"), str) and bool(limits["accountId"])
        try:
            account = {"type": "chatgpt", "id": limits["accountId"]} if has_account_id else request(3, "account/read", {"refreshToken": False}).get("account")
            key = account_key(account)
        except RPCError:
            key = None
        if key:
            usage["accountKey"] = key
        else:
            usage["historyError"] = "无法识别账户，暂停保存历史以避免混合账户"
        try:
            tokens = request(4, "account/usage/read")
            usage["tokens"] = {
                "summary": tokens.get("summary") if isinstance(tokens.get("summary"), dict) else {},
                "dailyUsageBuckets": tokens.get("dailyUsageBuckets") if isinstance(tokens.get("dailyUsageBuckets"), list) else [],
            }
        except RPCError as exc:
            usage["tokenError"] = str(exc)
        after_key = None
        try:
            after = request(5, "account/rateLimits/read") if has_account_id else request(5, "account/read", {"refreshToken": False})
            after_key = account_key({"type": "chatgpt", "id": after.get("accountId")}) if has_account_id else account_key(after.get("account"))
        except RPCError:
            pass
        if key and after_key and key != after_key:
            raise RPCError("读取期间账户发生变化，请重新刷新")
        if key and not after_key:
            usage.pop("tokens", None)
            if has_account_id:
                usage["tokenError"] = "账户复核暂失败，额度已记录，token 保留历史"
            else:
                usage.pop("accountKey", None)
                usage["historyError"] = "无法复核账户，本次仅更新额度，暂停保存历史"
        if include_activity:
            if usage.get("accountKey"):
                usage["sessionQuotaSamples"] = read_session_quota(usage["accountKey"])
            try:
                usage["activity"] = _read_activity(request)
            except RPCError as exc:
                usage["activityError"] = str(exc)
        return usage
    finally:
        if proc.stdin:
            try:
                proc.stdin.close()
            except BrokenPipeError:
                pass
        try:
            proc.terminate()
        except Exception:
            pass
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=2)
        responses_thread.join(timeout=0.25)


def _read_activity(request):
    threads = []
    ids = set()
    pages = 0
    identifier = 100
    truncated = False
    cutoff = time.time() - 180 * 86400
    for archived in (False, True):
        cursor = None
        while True:
            if pages >= 20:
                truncated = True
                break
            pages += 1
            params = {"limit": 100, "sortKey": "updated_at", "sourceKinds": ["cli", "vscode", "appServer"], "useStateDbOnly": True, "archived": archived}
            if cursor:
                params["cursor"] = cursor
            page = request(identifier, "thread/list", params)
            identifier += 1
            if not isinstance(page.get("data"), list):
                raise RPCError("本机任务列表格式无效")
            past_cutoff = False
            for thread in page["data"]:
                if not isinstance(thread, dict) or not isinstance(thread.get("id"), str) or not number(thread.get("updatedAt")):
                    continue
                if thread["updatedAt"] < cutoff:
                    past_cutoff = True
                    continue
                if thread["id"] in ids:
                    continue
                if len(threads) == 1000:
                    truncated = True
                    break
                ids.add(thread["id"])
                title = thread.get("name") if isinstance(thread.get("name"), str) and thread["name"] else "未命名任务"
                cwd = thread.get("cwd") if isinstance(thread.get("cwd"), str) else ""
                threads.append({"id": thread["id"], "title": title, "project": ntpath.basename(cwd.rstrip("\\/")) or "无项目", "cwd": cwd, "updatedAt": thread["updatedAt"], "updatedDay": datetime.fromtimestamp(thread["updatedAt"]).strftime("%Y-%m-%d"), "archived": archived})
            cursor = page.get("nextCursor") if isinstance(page.get("nextCursor"), str) else None
            if past_cutoff or truncated:
                break
            if not cursor:
                break
        if truncated:
            break
    return {"threads": threads, "updatedAt": time.time(), "lookbackDays": 180, "truncated": truncated}


def _json_rpc_error(message):
    error = message.get("error") if isinstance(message, dict) else None
    if not isinstance(error, dict):
        return None
    detail = error.get("message") or "未知错误"
    code = error.get("code")
    return "{}{}".format("[{}] ".format(code) if code is not None else "", detail)


def _normalise_window(window):
    if not isinstance(window, dict) or not number(window.get("usedPercent")) or not number(window.get("windowDurationMins")) or window["windowDurationMins"] < 1:
        return None
    resets_at = window.get("resetsAt")
    duration = window.get("windowDurationMins")
    return {
        "usedPercent": max(0, min(100, window["usedPercent"])),
        "resetsAt": float(resets_at) if number(resets_at) else None,
        "windowDurationMins": int(duration),
    }


def _parse_limits(result):
    """Extract both the shortest and longest rate-limit windows."""
    buckets = result.get("rateLimitsByLimitId") if isinstance(result, dict) else None
    snapshot = None
    limit_id = "codex"
    if isinstance(buckets, dict):
        longest = 0
        for key in sorted(buckets):
            candidate = buckets[key]
            if not isinstance(candidate, dict):
                continue
            duration = _longest_window_duration(candidate)
            if duration and (key == "codex" or duration > longest):
                snapshot, limit_id, longest = candidate, key, duration
                if key == "codex":
                    break
    if not isinstance(snapshot, dict):
        snapshot = result.get("rateLimits") if isinstance(result, dict) else None
        if isinstance(snapshot, dict) and isinstance(snapshot.get("limitId"), str):
            limit_id = snapshot["limitId"]
    if not isinstance(snapshot, dict):
        raise RuntimeError("账户没有返回用量")

    windows = [
        value for value in (
            _normalise_window(snapshot.get("primary")),
            _normalise_window(snapshot.get("secondary")),
        ) if value is not None
    ]
    if not windows:
        raise RuntimeError("账户没有返回用量")
    windows.sort(key=lambda value: value["windowDurationMins"])
    short = windows[0] if len(windows) > 1 else None
    weekly = windows[-1]
    return {
        "limitId": limit_id,
        "usedPercent": weekly["usedPercent"],
        "resetsAt": weekly["resetsAt"],
        "windowDurationMins": weekly["windowDurationMins"],
        "shortTermUsedPercent": short["usedPercent"] if short else None,
        "shortTermResetsAt": short["resetsAt"] if short else None,
        "shortTermWindowDurationMins": short["windowDurationMins"] if short else None,
    }


def _longest_window_duration(snapshot):
    durations = []
    for name in ("primary", "secondary"):
        window = _normalise_window(snapshot.get(name))
        if window:
            durations.append(window["windowDurationMins"])
    return max(durations, default=0)


def _remaining_percent(used_percent):
    return max(0, min(100, round(100 - used_percent)))


def _today_tokens(usage, profile, timestamp):
    day = datetime.fromtimestamp(timestamp).strftime("%Y-%m-%d")
    buckets = (usage or {}).get("tokens", {}).get("dailyUsageBuckets", [])
    for bucket in buckets:
        if bucket.get("startDate") == day and number(bucket.get("tokens")) and bucket["tokens"] >= 0:
            return bucket["tokens"]
    value = (profile or {}).get("days", {}).get(day, {}).get("tokens")
    return value if number(value) and value >= 0 else None


def _format_days_hours(hours):
    days, remaining_hours = divmod(max(0, int(hours)), 24)
    return "{} 天 {} 小时".format(days, remaining_hours)


def _format_reset_details(resets_at, now=None):
    if not resets_at:
        return "暂无重置时间", ""
    now = time.time() if now is None else now
    remaining_seconds = max(0, int(resets_at - now))
    total_minutes = remaining_seconds // 60
    days, remaining_minutes = divmod(total_minutes, 24 * 60)
    hours, minutes = divmod(remaining_minutes, 60)
    if resets_at <= now:
        primary = "重置待确认"
    elif total_minutes == 0:
        primary = "即将重置"
    elif days:
        minute_text = "{}分".format(minutes) if minutes else ""
        primary = "{}天{}小时{}后重置".format(days, hours, minute_text)
    elif hours:
        minute_text = "{}分".format(minutes) if minutes else ""
        primary = "{}小时{}后重置".format(hours, minute_text)
    else:
        primary = "{}分钟后重置".format(minutes)
    exact = datetime.fromtimestamp(resets_at).strftime("%m月%d日 %H:%M")
    if days:
        total_hours, detail_minutes = divmod(total_minutes, 60)
        minute_text = "{}分".format(detail_minutes) if detail_minutes else ""
        return primary, "共{}小时{} · {}".format(total_hours, minute_text, exact)
    return primary, exact


def _format_short_reset_details(resets_at, now=None, duration=300):
    if not resets_at:
        return f"{duration/60:g}小时恢复时间未知"
    primary, exact = _format_reset_details(resets_at, now=now)
    return "{} · {}".format(primary.replace("重置", "恢复"), exact)


def _quota_level(remaining_percent):
    """Return the visual severity for a remaining-quota percentage."""
    if remaining_percent < 15:
        return "error"
    if remaining_percent < 35:
        return "warning"
    return "normal"


def _crossed_quota_threshold(previous, current):
    """Report whether an update entered a lower quota band."""
    if previous is None:
        return False
    return (previous >= 35 > current) or (previous >= 15 > current)


def _animations_enabled():
    """Follow Windows' client-area animation preference when available."""
    if os.name != "nt":
        return True
    try:
        enabled = ctypes.c_int(1)
        success = ctypes.windll.user32.SystemParametersInfoW(
            0x1042, 0, ctypes.byref(enabled), 0
        )
        return bool(enabled.value) if success else True
    except Exception:
        return True


def _format_relative_time(timestamp, now=None):
    if not timestamp:
        return ""
    if isinstance(timestamp, str):
        try:
            timestamp = datetime.strptime(timestamp, "%Y-%m-%d %H:%M:%S").timestamp()
        except ValueError:
            return timestamp
    delta = max(0, int((time.time() if now is None else now) - timestamp))
    if delta < 10:
        return "刚刚"
    if delta < 60:
        return "{}秒前".format(delta)
    if delta < 3600:
        return "{}分钟前".format(delta // 60)
    if delta < 86400:
        return "{}小时前".format(delta // 3600)
    return datetime.fromtimestamp(timestamp).strftime("%m月%d日 %H:%M")


def _quota_label(usage):
    minutes = usage.get("windowDurationMins", 10080)
    return "本周" if minutes == 10080 else f"{minutes/60:g}小时"


def _reset_due(usage):
    reset = usage.get("resetsAt")
    return number(reset) and 0 < reset <= time.time()


def _format_status(usage, error=None, refreshing=False):
    if not usage:
        if refreshing:
            return "Codex -- · 正在读取…"
        return "Codex -- · {}".format(error or "等待刷新")
    remaining = _remaining_percent(usage["usedPercent"])
    short_used = usage.get("shortTermUsedPercent")
    short_text = ""
    if short_used is not None:
        short_text = " · {:g}小时 {}%".format(usage.get("shortTermWindowDurationMins", 300)/60, _remaining_percent(short_used))
    suffix = " · 更新失败，显示上次数据" if error else " · 重置待确认" if _reset_due(usage) else ""
    return "Codex {} {}%{}{}".format(_quota_label(usage), remaining, short_text, suffix)


def _format_details(usage, error=None, last_refresh=None):
    """Compatibility formatter used by tests and non-GUI consumers."""
    if not usage:
        return ("无法读取用量", error, last_refresh) if error else ("正在读取…", "请稍候", last_refresh)
    percent = _remaining_percent(usage["usedPercent"])
    reset_text, reset_detail = _format_reset_details(usage.get("resetsAt"))
    if error:
        reset_detail = "更新失败 · 显示上次数据"
    return "剩余 {}%".format(percent), "{}{}".format(
        reset_text, "（{}）".format(reset_detail) if reset_detail else ""
    ), last_refresh


def create_tray_icon(size=64):
    """Load the shared GPT-knot artwork; the packager requests the full-size master."""
    with Image.open(analysis_resources() / "AppIcon.png") as image:
        return image.convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)


def _set_windows_app_identity():
    """Give Windows a stable app identity for taskbar grouping and icons."""
    if os.name != "nt":
        return
    try:
        ctypes.windll.user32.SetProcessDpiAwarenessContext.argtypes = (ctypes.c_void_p,)
        ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    except AttributeError:
        ctypes.windll.user32.SetProcessDPIAware()
    try:
        setter = ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID
        setter.argtypes = (ctypes.c_wchar_p,)
        setter.restype = ctypes.c_long
        setter(ctypes.c_wchar_p(APP_USER_MODEL_ID))
    except Exception:
        pass


def _runtime_icon_path():
    """Return the ICO path used by the native Windows window icon."""
    if getattr(sys, "frozen", False):
        bundled = os.path.join(getattr(sys, "_MEIPASS", ""), "CodexWeekly.ico")
        if bundled and os.path.isfile(bundled):
            return bundled
        if os.path.isfile(sys.executable):
            return sys.executable

    source_icon = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".build", "CodexWeekly.ico")
    return source_icon if os.path.isfile(source_icon) else None


class DisplayWindow:
    """Borderless themed desktop card; the tray can always bring it back."""

    BG = "#10251f"
    PANEL = "#20332b"
    TEXT = "#e8e3d1"
    ACCENT = "#d3c193"
    ERROR = "#fab27d"

    def __init__(self, on_refresh, on_configure, on_close, opacity=1.0,
                 always_on_top=False, on_appearance_change=None, on_analysis=None,
                 theme="storm", position=None, on_card_change=None, on_history=None,
                 on_notifications=None, on_autostart=None, on_quit=None, options=None, mode="standard", mini_position=None, on_fullscreen=None):
        self.on_refresh, self.on_configure, self.on_close = on_refresh, on_configure, on_close
        self.on_analysis, self.on_history = on_analysis, on_history
        self.on_appearance_change, self.on_card_change = on_appearance_change, on_card_change
        self.on_notifications, self.on_autostart, self.on_quit = on_notifications, on_autostart, on_quit
        self.options = options
        self.opacity = _coerce_window_opacity(opacity)
        self.always_on_top = bool(always_on_top)
        self.theme = card_theme(theme)
        self.mode = "mini" if mode == "mini" else "standard"
        self.positions = {"mini": card_position(mini_position), "standard": card_position(position)}
        self.position = self.positions[self.mode]
        self.on_fullscreen = on_fullscreen
        self.fullscreen_hidden = False
        self.window, self.canvas, self.photo, self.window_icon = None, None, None, None
        self.context_menu = None
        self.display_width, self.display_height, self.scale = 360, 252, 1.0
        self.latest_usage = self.latest_error = self.latest_notice = None
        self.collection_profile = self.latest_refresh = self.latest_attempt = None
        self.refreshing, self.starting, self.dirty = False, False, True
        self.drag_start = None
        self.placed = False
        self.lock = threading.Lock()
        self.commands = queue.Queue()

    def _run_ui(self):
        try:
            self.window = tk.Tk()
            self.window.withdraw()
            self.window.title("CodexWeekly · 桌面卡片")
            self.window.overrideredirect(True)
            self.window.resizable(False, False)
            self.window.configure(bg=self.BG)
            self.window.attributes("-topmost", self.always_on_top)
            self.window.attributes("-alpha", self.opacity)
            self.window_icon = ImageTk.PhotoImage(create_tray_icon(), master=self.window)
            self.window.iconphoto(True, self.window_icon)
            icon_path = _runtime_icon_path()
            if os.name == "nt" and icon_path:
                self.window.iconbitmap(default=icon_path)
            self.canvas = tk.Canvas(self.window, highlightthickness=0, bd=0, bg=self.BG, takefocus=True)
            self.canvas.pack(fill=tk.BOTH, expand=True)
            self.image_item = self.canvas.create_image(0, 0, anchor="nw")
            self.canvas.bind("<Button-1>", self._drag_begin)
            self.canvas.bind("<B1-Motion>", self._drag_move)
            self.canvas.bind("<ButtonRelease-1>", self._drag_end)
            self.canvas.bind("<Button-3>", self._context_menu)
            self.window.bind("<F5>", lambda _event: self._refresh())
            self.window.bind("<Control-r>", lambda _event: self._refresh())
            self.window.bind("<Escape>", lambda _event: self._close())
            self.window.bind("<Configure>", self._on_configure)
            self.window.protocol("WM_DELETE_WINDOW", self._close)
            self.window.update_idletasks()
            self.scale = window_scale(self.window)
            self._apply_latest_state()
            self._place_card(self.position)
            if not self._sync_fullscreen():
                self.window.deiconify()
            self._apply_region()
            self.canvas.focus_set()
            self.starting = False
            self.window.after(150, self._pump)
            self.window.after(60000, self._minute_tick)
            self.window.after(500, self._check_fullscreen)
            self.window.mainloop()
        finally:
            with self.lock:
                self.window, self.canvas, self.photo, self.window_icon, self.starting = None, None, None, None, False
            if self.fullscreen_hidden and self.on_fullscreen:
                self.on_fullscreen(False)
            if self.on_close:
                self.on_close()

    def show(self):
        with self.lock:
            if self.window is not None or self.starting:
                self.commands.put("show")
                return
            self.starting = True
        threading.Thread(target=self._run_ui, daemon=True).start()

    def _pump(self):
        while not self.commands.empty():
            command = self.commands.get_nowait()
            if command == "close":
                self.window.destroy()
                return
            if isinstance(command, tuple):
                action, value = command
                if action == "mode":
                    self._toggle_mode()
                elif action == "theme":
                    self._change_theme(value)
                elif action == "opacity":
                    self._set_opacity(value)
                elif action == "topmost":
                    self._set_topmost(not self.always_on_top)
                elif action == "configure":
                    self._configure()
                elif action == "diagnostics":
                    self._copy_diagnostic()
                continue
            if command == "show" and not self._sync_fullscreen():
                self.window.deiconify()
                self._place_card(self.position)
                self.window.lift()
                self.canvas.focus_set()
        with self.lock:
            dirty = self.dirty
            self.dirty = False
        if dirty:
            self._apply_latest_state()
        self.window.after(150, self._pump)

    def _sync_fullscreen(self):
        x, y = self.position
        hidden = foreground_fullscreen((x+self.display_width//2, y+self.display_height//2))
        if hidden != self.fullscreen_hidden:
            self.fullscreen_hidden = hidden
            if hidden:
                self.window.withdraw()
            else:
                self.window.deiconify()
                self._apply_region()
            if self.on_fullscreen:
                self.on_fullscreen(hidden)
        return hidden

    def _check_fullscreen(self):
        self._sync_fullscreen()
        self.window.after(500, self._check_fullscreen)

    def _minute_tick(self):
        self._apply_latest_state()
        self.window.after(60000, self._minute_tick)

    def _work_area(self, point=None):
        return work_area(point, (0, 0, self.window.winfo_screenwidth(), self.window.winfo_screenheight()))

    def _place_card(self, position):
        x, y = fit_position(position, (self.display_width, self.display_height), self._work_area(position))
        self._move_window(x, y)
        self.position = [x, y]
        self.placed = True

    def _move_window(self, x, y):
        self.window.geometry("{}x{}".format(self.display_width, self.display_height))
        if os.name == "nt":
            from desktop_card import window_handle
            user = ctypes.windll.user32
            user.SetWindowPos.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int,
                                          ctypes.c_int, ctypes.c_int, ctypes.c_uint)
            user.SetWindowPos(window_handle(self.window), None, x, y, self.display_width, self.display_height, 0x14)
        else:
            self.window.geometry("{:+d}{:+d}".format(x, y))

    def _apply_region(self):
        round_window(self.window, self.display_width, self.display_height, self.scale,
                     radius=25 if self.mode == "mini" else 16)

    def _on_configure(self, event):
        if event.widget != self.window:
            return
        scale = window_scale(self.window)
        if abs(scale-self.scale) > .01:
            self.scale = scale
            with self.lock:
                self.dirty = True

    def _drag_begin(self, event):
        self.canvas.focus_set()
        self.drag_start = (event.x_root, event.y_root, self.window.winfo_x(), self.window.winfo_y())

    def _drag_move(self, event):
        if self.drag_start:
            px, py, x, y = self.drag_start
            self._move_window(x+event.x_root-px, y+event.y_root-py)

    def _drag_end(self, _event):
        if self.drag_start:
            self.drag_start = None
            self.scale = window_scale(self.window)
            self._apply_latest_state()
            self._place_card([self.window.winfo_x(), self.window.winfo_y()])
            self._persist_card()

    def _select_mode(self, mode):
        self.positions[self.mode] = self.position
        self.mode = mode
        self.position = self.positions[mode] or self.position
        self.placed = False
        self._apply_latest_state()
        self._persist_card()

    def _toggle_mode(self):
        self._select_mode("standard" if self.mode == "mini" else "mini")

    def _change_theme(self, value):
        self.theme = card_theme(value)
        self._select_mode("standard")

    def _persist_card(self):
        if self.on_card_change:
            self.positions[self.mode] = self.position
            self.on_card_change(self.theme, self.positions["standard"], self.mode, self.positions["mini"])

    def _context_menu(self, event):
        if self.context_menu:
            self.context_menu.destroy()
        menu = tk.Menu(self.window, tearoff=False)
        self.context_menu = menu
        menu.add_command(label="立即刷新", command=self._refresh, state="disabled" if self.refreshing else "normal")
        menu.add_command(label="用量分析", command=self._analyze)
        menu.add_command(label="每日历史", command=self.on_history or self._analyze)
        menu.add_separator()
        menu.add_command(label="切换到标准卡片" if self.mode == "mini" else "切换到 Mini 卡片",
                         command=self._toggle_mode)
        themes = tk.Menu(menu, tearoff=False)
        self.theme_var = tk.StringVar(master=self.window, value=self.theme)
        for key, name in THEMES.items():
            themes.add_radiobutton(label=name, variable=self.theme_var, value=key, command=lambda t=key: self._change_theme(t))
        menu.add_cascade(label="标准卡片主题" if self.mode == "mini" else "主题", menu=themes)
        settings = tk.Menu(menu, tearoff=False)
        self.top_var = tk.BooleanVar(master=self.window, value=self.always_on_top)
        settings.add_checkbutton(label="置顶", variable=self.top_var, command=self._toggle_topmost)
        options = self.options() if self.options else {}
        self.notify_var = tk.BooleanVar(master=self.window, value=options.get("notificationsEnabled", False))
        self.login_var = tk.BooleanVar(master=self.window, value=options.get("autostart", False))
        settings.add_checkbutton(label="低额度提醒", variable=self.notify_var, command=self.on_notifications)
        settings.add_checkbutton(label="登录时启动", variable=self.login_var, command=self.on_autostart)
        opacity = tk.Menu(settings, tearoff=False)
        self.opacity_var = tk.IntVar(master=self.window, value=round(self.opacity*100))
        for value in range(60, 101, 10):
            opacity.add_radiobutton(label="{}%".format(value), variable=self.opacity_var, value=value,
                                    command=lambda n=value: self._set_opacity(n/100))
        settings.add_cascade(label="透明度", menu=opacity)
        settings.add_command(label="Codex CLI 路径…", command=self._configure)
        menu.add_cascade(label="设置", menu=settings)
        menu.add_command(label="复制诊断", command=self._copy_diagnostic)
        menu.add_command(label="隐藏到托盘", command=self._close)
        menu.add_separator()
        menu.add_command(label="退出 CodexWeekly", command=self.on_quit)
        try:
            menu.tk_popup(event.x_root, event.y_root)
        finally:
            menu.grab_release()

    def _set_opacity(self, value):
        self.opacity = _coerce_window_opacity(value)
        self.window.attributes("-alpha", self.opacity)
        self._persist_appearance()

    def _toggle_topmost(self):
        self._set_topmost(self.top_var.get())

    def _set_topmost(self, enabled):
        self.always_on_top = enabled
        self.window.attributes("-topmost", self.always_on_top)
        self._persist_appearance()

    def _persist_appearance(self):
        if self.on_appearance_change:
            self.on_appearance_change(self.opacity, self.always_on_top)

    def _close(self):
        self.commands.put("close")

    def _refresh(self):
        if self.on_refresh:
            self.on_refresh()

    def _configure(self):
        if self.on_configure:
            self.on_configure()

    def _analyze(self):
        if self.on_analysis:
            self.on_analysis()

    def _copy_diagnostic(self):
        with self.lock:
            error, notice, refresh = self.latest_error, self.latest_notice, self.latest_refresh
        when = datetime.fromtimestamp(refresh).strftime("%Y-%m-%d %H:%M:%S") if number(refresh) else "无"
        value = "{} {}\n更新时间：{}\n额度错误：{}\n数据记录：{}\n{}".format(
            APP_NAME, APP_VERSION, when, error or "无错误", notice or "无提示", collection_status(self.collection_profile, time.time()))
        self.window.clipboard_clear()
        self.window.clipboard_append(value)

    def _apply_latest_state(self):
        if not self.window:
            return
        with self.lock:
            usage, error, refresh, refreshing = self.latest_usage, self.latest_error, self.latest_refresh, self.refreshing
            notice = self.latest_notice
        if self.mode == "mini":
            image = render_mini(analysis_resources(), usage, error, refresh, time.time(), round(164*self.scale))
            self.window.title("CodexWeekly Mini")
        else:
            image = self._standard_image(usage, error, refresh, refreshing, notice)
            self.window.title("CodexWeekly · 桌面卡片")
        old_height = self.display_height
        self.display_width, self.display_height = image.size
        self.photo = ImageTk.PhotoImage(image, master=self.window)
        self.canvas.itemconfigure(self.image_item, image=self.photo)
        if self.placed:
            # Keep the card's bottom edge fixed when optional rows appear.
            self.position = [self.window.winfo_x(), self.window.winfo_y()+old_height-self.display_height]
        self._place_card(self.position)
        self.window.update_idletasks()
        self._apply_region()

    def _standard_image(self, usage, error, refresh, refreshing, notice):
        remaining, benefit, loss, short = None, "等待读取", False, ()
        reset_date, countdown = "下次重置时间待更新", "正在读取…"
        if usage:
            remaining = _remaining_percent(usage["usedPercent"])
            quota = {"used":usage["usedPercent"], "at":refresh, "duration":usage["windowDurationMins"],
                     "reset":usage.get("resetsAt"), "limitId":usage["limitId"], "source":"cached" if error else "refresh"}
            # The card displays only the current-quota reset estimate.
            game = quota_game_status(None, quota, time.time())
            net = game["netPoints"]
            loss = game["modelLevel"] == "loss"
            if game["modelLevel"] == "even":
                benefit = "基本持平"
            else:
                benefit = "{} {:.2f}%".format("少用" if loss else "多用", abs(net)) if number(net) else "暂无法估算"
            countdown, _detail = _format_reset_details(usage.get("resetsAt"))
            if number(usage.get("resetsAt")):
                reset_date = "下次重置 " + datetime.fromtimestamp(usage["resetsAt"]).strftime("%m-%d %H:%M")
            if usage.get("shortTermUsedPercent") is not None:
                minutes = usage["shortTermWindowDurationMins"]
                short = ("{:g} 小时额度剩余 {}%".format(minutes/60, _remaining_percent(usage["shortTermUsedPercent"])),
                         _format_short_reset_details(usage.get("shortTermResetsAt"), duration=minutes))
        stale = bool(error or (usage and _reset_due(usage)))
        when = datetime.fromtimestamp(refresh).strftime("%H:%M") if number(refresh) else ""
        status = "{} {}".format("刷新中" if refreshing else "已过期" if stale else "更新于" if refresh else "等待读取", when).strip()
        warning = "额度读取失败 · 已保留上次数据" if error and usage else "额度读取失败" if error else "部分数据未更新" if notice else None
        return render_card(analysis_resources(), self.theme, remaining=remaining, benefit=benefit, loss=loss,
                            cached=stale, reset_date=reset_date, countdown=countdown, status=status,
                            short_lines=short, warning=warning, width=round(360*self.scale),
                            weekly=not usage or usage.get("windowDurationMins")==10080)

    def update(self, usage=None, error=None, last_refresh=None, last_attempt=None,
               refreshing=False, notice=None, collection_profile=None, **_ignored):
        with self.lock:
            self.latest_usage, self.latest_error, self.latest_notice = usage, error, notice
            self.collection_profile, self.latest_refresh, self.latest_attempt = collection_profile, last_refresh, last_attempt
            self.refreshing, self.dirty = refreshing, True

class SingleInstance:
    """Windows named mutex plus event used to focus the existing instance."""

    ERROR_ALREADY_EXISTS = 183
    WAIT_OBJECT_0 = 0

    def __init__(self):
        self.mutex = None
        self.event = None
        self.primary = True
        if os.name != "nt":
            return
        kernel32 = ctypes.windll.kernel32
        kernel32.CreateMutexW.restype = ctypes.c_void_p
        kernel32.CreateEventW.restype = ctypes.c_void_p
        kernel32.WaitForSingleObject.argtypes = (ctypes.c_void_p, ctypes.c_uint32)
        kernel32.SetEvent.argtypes = (ctypes.c_void_p,)
        kernel32.CloseHandle.argtypes = (ctypes.c_void_p,)
        kernel32.SetLastError(0)
        self.mutex = kernel32.CreateMutexW(None, False, "Local\\CodexWeekly.SingleInstance")
        self.primary = kernel32.GetLastError() != self.ERROR_ALREADY_EXISTS
        self.event = kernel32.CreateEventW(None, False, False, "Local\\CodexWeekly.ShowWindow")

    def signal_existing(self):
        if os.name == "nt" and self.event:
            ctypes.windll.kernel32.SetEvent(self.event)

    def listen(self, callback, stop_event):
        if os.name != "nt" or not self.event:
            return

        def wait_loop():
            while not stop_event.is_set():
                if ctypes.windll.kernel32.WaitForSingleObject(self.event, 500) == self.WAIT_OBJECT_0:
                    callback()
        threading.Thread(target=wait_loop, daemon=True).start()

    def close(self):
        if os.name == "nt":
            for handle in (self.event, self.mutex):
                if handle:
                    ctypes.windll.kernel32.CloseHandle(handle)
        self.event = None
        self.mutex = None


class CodexWeeklyWindows:
    def __init__(self):
        self.settings = load_settings()
        self.codex_path = find_codex_cli(self.settings)
        self.usage = None
        self.error = None
        self.last_refresh = None
        self.last_attempt = None
        self.refreshing = False
        self.icon = None
        self.display = None
        self.lock = threading.Lock()
        self.refresh_guard = threading.Lock()
        self.stop_event = threading.Event()
        self.timer = None
        self.notified = set()
        self.history = UsageHistory()
        self.data_error = None
        self.analysis_error = None

    def run(self):
        self.icon = pystray.Icon(
            APP_NAME, icon=create_tray_icon(), title="Codex --", menu=self._build_menu()
        )
        self.icon.run(self._setup)

    def _setup(self, icon):
        icon.visible = True
        self._show_window()
        self.refresh()
        self._schedule_refresh()

    def _build_menu(self):
        item = pystray.MenuItem
        menu = pystray.Menu
        def card_action(action, value=None):
            def invoke(_icon, _item):
                self._show_window()
                if self.display:
                    self.display.commands.put((action, value))
            return invoke

        def selected(key, value):
            return lambda _item: self.settings.get(key) == value

        themes = menu(*(item(name, card_action("theme", key), checked=selected("cardTheme", key), radio=True)
                        for key, name in THEMES.items()))
        opacity = menu(*(item(f"{n}%", card_action("opacity", n/100), checked=selected("windowOpacity", n/100), radio=True)
                         for n in range(60, 101, 10)))
        return menu(
            item("显示桌面卡片", self._on_show_window, default=True),
            item("立即刷新", self._on_refresh),
            item("用量分析", self._show_analysis),
            item("每日历史", lambda: self._open_analysis(fragment="periodRows")),
            menu.SEPARATOR,
            item(lambda _: "切换到标准卡片" if self.settings.get("cardMode") == "mini" else "切换到 Mini 卡片",
                 card_action("mode")),
            item(lambda _: "标准卡片主题" if self.settings.get("cardMode") == "mini" else "主题", themes),
            item("设置", menu(
                item("置顶", card_action("topmost"), checked=selected("alwaysOnTop", True)),
                item("登录时启动", self._on_toggle_autostart, checked=lambda _: _is_autostart_enabled()),
                item("低额度提醒", self._on_toggle_notifications, checked=selected("notificationsEnabled", True)),
                item("透明度", opacity),
                item("Codex CLI 路径…", card_action("configure")),
            )),
            item("复制诊断", card_action("diagnostics")),
            menu.SEPARATOR,
            item("退出 CodexWeekly", self._on_quit),
        )

    def _on_show_window(self, _icon=None, _item=None):
        self._show_window()

    def _on_refresh(self, _icon=None, _item=None):
        self.refresh()

    def _on_quit(self, icon=None, _item=None):
        self.stop_event.set()
        self._cancel_timer()
        if self.display:
            self.display._close()
        (icon or self.icon).stop()

    def _on_toggle_notifications(self, _icon=None, _item=None):
        self.settings["notificationsEnabled"] = not bool(self.settings.get("notificationsEnabled"))
        try:
            save_settings(self.settings)
        except OSError as exc:
            self.error = "设置保存失败：{}".format(exc)
        self._update_tray()

    def _on_toggle_autostart(self, _icon=None, _item=None):
        try:
            _set_autostart_enabled(not _is_autostart_enabled())
        except OSError as exc:
            with self.lock:
                self.error = "开机启动设置失败：{}".format(exc)
            self._update_display()
        self._update_tray()

    def _on_appearance_change(self, opacity, always_on_top):
        self.settings["windowOpacity"] = _coerce_window_opacity(opacity)
        self.settings["alwaysOnTop"] = bool(always_on_top)
        try:
            save_settings(self.settings)
        except OSError as exc:
            self.error = "外观设置保存失败：{}".format(exc)
        self._update_tray()

    def _on_card_change(self, theme, position, mode="standard", mini_position=None):
        self.settings["cardTheme"] = card_theme(theme)
        self.settings["cardPosition"] = card_position(position)
        self.settings["cardMode"] = mode
        self.settings["miniPosition"] = card_position(mini_position)
        try:
            save_settings(self.settings)
        except OSError as exc:
            self.data_error = "卡片设置保存失败：{}".format(exc)
            self._update_display()
        self._update_tray()

    def _on_fullscreen(self, hidden):
        if self.icon and not self.stop_event.is_set():
            self.icon.visible = not hidden

    def _card_options(self):
        return {"notificationsEnabled": bool(self.settings.get("notificationsEnabled")),
                "autostart": _is_autostart_enabled()}

    def _show_window(self):
        if self.stop_event.is_set():
            return
        if self.display is None:
            self.display = DisplayWindow(
                on_refresh=self.refresh,
                on_configure=self._configure_codex_path,
                on_close=lambda: setattr(self, "display", None),
                opacity=self.settings.get("windowOpacity", 1.0),
                always_on_top=self.settings.get("alwaysOnTop", False),
                on_appearance_change=self._on_appearance_change,
                on_analysis=self._show_analysis,
                theme=self.settings.get("cardTheme", "storm"),
                position=self.settings.get("cardPosition"),
                on_card_change=self._on_card_change,
                mode=self.settings.get("cardMode", "standard"),
                mini_position=self.settings.get("miniPosition"),
                on_fullscreen=self._on_fullscreen,
                on_history=lambda: self._open_analysis(fragment="periodRows"),
                on_notifications=self._on_toggle_notifications,
                on_autostart=self._on_toggle_autostart,
                on_quit=self._on_quit,
                options=self._card_options,
            )
            self.display.show()
        else:
            self.display.show()
        self._update_display()

    def _configure_codex_path(self):
        if not self.display or not self.display.window:
            return
        parent = self.display.window
        dialog = tk.Toplevel(parent)
        dialog.title("Codex CLI 路径")
        dialog.geometry("460x168")
        dialog.resizable(False, False)
        dialog.transient(parent)
        dialog.grab_set()
        dialog.configure(bg=DisplayWindow.BG)

        tk.Label(
            dialog, text="选择这台电脑上的 codex.exe 或 codex.cmd",
            bg=DisplayWindow.BG, fg=DisplayWindow.TEXT,
            font=("Microsoft YaHei UI", 9, "bold"),
        ).pack(anchor=tk.W, padx=14, pady=(13, 5))
        row = tk.Frame(dialog, bg=DisplayWindow.BG)
        row.pack(fill=tk.X, padx=14)
        entry = tk.Entry(
            row, bg=DisplayWindow.PANEL, fg=DisplayWindow.TEXT, insertbackground=DisplayWindow.TEXT,
            relief=tk.FLAT, font=("Segoe UI", 9),
        )
        entry.pack(side=tk.LEFT, fill=tk.X, expand=True, ipady=5)
        entry.insert(0, self.codex_path or self.settings.get("codexPath") or "")
        message = tk.Label(
            dialog, text="", bg=DisplayWindow.BG, fg=DisplayWindow.ERROR,
            font=("Microsoft YaHei UI", 8), anchor=tk.W,
        )
        message.pack(fill=tk.X, padx=14, pady=(5, 2))

        def browse():
            selected = filedialog.askopenfilename(
                parent=dialog, title="选择 Codex CLI",
                filetypes=[("Codex CLI", "codex.exe codex.cmd"), ("所有文件", "*.*")],
            )
            if selected:
                entry.delete(0, tk.END)
                entry.insert(0, selected)

        def save():
            value = os.path.expandvars(os.path.expanduser(entry.get().strip().strip('"')))
            if not os.path.isfile(value):
                message.config(text="路径无效，请选择存在的 codex.exe 或 codex.cmd")
                return
            self.settings["codexPath"] = value
            try:
                save_settings(self.settings)
            except OSError as exc:
                message.config(text="设置保存失败：{}".format(exc))
                return
            self.codex_path = value
            dialog.destroy()
            self.refresh()

        def auto_detect():
            self.settings["codexPath"] = ""
            found = find_codex_cli(self.settings)
            if not found:
                message.config(text="仍未找到 Codex CLI，请手动选择")
                return
            entry.delete(0, tk.END)
            entry.insert(0, found)
            message.config(text="已找到本机 Codex CLI", fg=DisplayWindow.ACCENT)

        ttk.Button(row, text="浏览…", command=browse, style="Secondary.TButton").pack(side=tk.LEFT, padx=(7, 0))
        actions = tk.Frame(dialog, bg=DisplayWindow.BG)
        actions.pack(fill=tk.X, padx=14, pady=(3, 10))
        ttk.Button(actions, text="自动查找", command=auto_detect, style="Secondary.TButton").pack(side=tk.LEFT)
        ttk.Button(actions, text="保存并刷新", command=save, style="Primary.TButton").pack(side=tk.RIGHT)

    def _schedule_refresh(self):
        if self.stop_event.is_set():
            return
        def callback():
            if self.stop_event.is_set():
                return
            self.refresh()
            self._schedule_refresh()
        timer = threading.Timer(REFRESH_INTERVAL_SEC, callback)
        timer.daemon = True
        with self.lock:
            if self.stop_event.is_set():
                return
            self.timer = timer
        timer.start()

    def _cancel_timer(self):
        with self.lock:
            timer = self.timer
            self.timer = None
        if timer:
            timer.cancel()

    def refresh(self):
        if self.stop_event.is_set() or not self.refresh_guard.acquire(blocking=False):
            return False
        with self.lock:
            self.refreshing = True
        self._update_tray()
        self._update_display()

        def worker():
            try:
                self._perform_refresh()
            finally:
                with self.lock:
                    self.refreshing = False
                self.refresh_guard.release()
                self._update_tray()
                self._update_display()
        threading.Thread(target=worker, daemon=True).start()
        return True

    def _perform_refresh(self):
        attempt = time.time()
        usage = None
        error = None
        path = self.codex_path
        if not path or not os.path.isfile(path):
            path = find_codex_cli(self.settings)
            self.codex_path = path
        try:
            if not path:
                raise RuntimeError("Codex CLI 未找到")
            with self.lock:
                current_key = self.usage.get("accountKey") if self.usage else None
            metadata = self.history.profile_metadata(current_key)
            include_activity = self.history.is_record_due(attempt, current_key) or not metadata["hasActivity"]
            usage = read_weekly_usage(path, include_activity=include_activity, stop_event=self.stop_event)
        except Exception as exc:
            error = str(exc)
        if self.stop_event.is_set():
            return
        refreshed_at = time.time()
        data_error = None
        if usage is not None:
            try:
                key = usage.get("accountKey")
                event_count=self.history.profile_metadata(key)["resetEventCount"]
                saved = self.history.record_usage(usage, refreshed_at)
                if not saved:
                    self.history.observe_usage(usage,refreshed_at)
                event_saved=self.history.profile_metadata(key)["resetEventCount"]!=event_count
                if (saved or event_saved) and self.history.analysis_path(key).exists():
                    self.history.write_analysis(key)
            except (OSError, ValueError) as exc:
                data_error = str(exc)
            data_error = data_error or usage.get("historyError") or usage.get("tokenError") or usage.get("activityError")
        with self.lock:
            self.last_attempt = attempt
            if usage is not None:
                self.usage = usage
                self.error = None
                self.last_refresh = refreshed_at
                self.data_error = data_error
            else:
                self.error = error
        if usage is not None:
            self._maybe_notify(usage)

    def _show_analysis(self, _icon=None, _item=None):
        self._open_analysis()

    def _open_analysis(self, fragment=None):
        if self.stop_event.is_set():
            return
        with self.lock:
            key = self.usage.get("accountKey") if self.usage else None
            quota = {"used":self.usage["usedPercent"],"at":self.last_refresh,"date":datetime.fromtimestamp(self.last_refresh).strftime("%Y-%m-%d"),"duration":self.usage["windowDurationMins"],"reset":self.usage.get("resetsAt"),"source":"cached" if self.error else "refresh","limitId":self.usage["limitId"]} if self.usage and self.last_refresh else None
        try:
            path = self.history.write_analysis(key, quota=quota)
            if not webbrowser.open(path.resolve().as_uri() + ("#"+fragment if fragment else "")):
                raise OSError("未能打开浏览器，可在记录目录双击 HTML 文件")
            with self.lock:
                self.analysis_error = None
        except (OSError, ValueError) as exc:
            with self.lock:
                self.analysis_error = str(exc)
        self._update_display()

    def _maybe_notify(self, usage):
        if not self.settings.get("notificationsEnabled") or not self.icon or _reset_due(usage):
            return
        remaining = 100 - usage["usedPercent"]
        threshold = 10 if remaining <= 10 else 20 if remaining <= 20 else None
        key = (usage.get("accountKey"), usage.get("limitId"), usage.get("windowDurationMins"), usage.get("resetsAt"), threshold)
        if threshold is None or key in self.notified:
            return
        try:
            self.icon.notify("{}额度仅剩 {:.0f}%".format(_quota_label(usage), remaining), "CodexWeekly 额度提醒")
            self.notified.add(key)
        except Exception:
            pass

    def _update_tray(self):
        if not self.icon:
            return
        with self.lock:
            self.icon.title = _format_status(self.usage, self.error, self.refreshing)
        try:
            self.icon.update_menu()
        except Exception:
            pass

    def _update_display(self):
        if not self.display:
            return
        with self.lock:
            self.display.update(
                usage=self.usage, error=self.error, last_refresh=self.last_refresh,
                last_attempt=self.last_attempt, refreshing=self.refreshing,
                notice=self.analysis_error or self.data_error,
                collection_profile=self.history.profile_metadata(self.usage.get("accountKey") if self.usage else None),
            )


def _startup_command():
    if getattr(sys, "frozen", False):
        return '"{}"'.format(sys.executable)
    pythonw = os.path.join(os.path.dirname(sys.executable), "pythonw.exe")
    executable = pythonw if os.path.isfile(pythonw) else sys.executable
    return '"{}" "{}"'.format(executable, os.path.abspath(__file__))


def _is_autostart_enabled():
    if os.name != "nt":
        return False
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run") as key:
            winreg.QueryValueEx(key, APP_NAME)
        return True
    except OSError:
        return False


def _set_autostart_enabled(enabled):
    if os.name != "nt":
        return
    import winreg
    with winreg.OpenKey(
        winreg.HKEY_CURRENT_USER,
        r"Software\Microsoft\Windows\CurrentVersion\Run",
        0,
        winreg.KEY_SET_VALUE,
    ) as key:
        if enabled:
            winreg.SetValueEx(key, APP_NAME, 0, winreg.REG_SZ, _startup_command())
        else:
            try:
                winreg.DeleteValue(key, APP_NAME)
            except FileNotFoundError:
                pass


def main():
    single = SingleInstance()
    if not single.primary:
        single.signal_existing()
        single.close()
        return
    app = CodexWeeklyWindows()
    single.listen(app._show_window, app.stop_event)
    try:
        app.run()
    finally:
        app.stop_event.set()
        app._cancel_timer()
        single.close()


def _relaunch_without_console():
    """Re-launch a directly opened .py file with pythonw so its console closes."""
    if os.name != "nt" or getattr(sys, "frozen", False) or os.environ.get(_GUI_RELAUNCH_ENV):
        return False
    pythonw = os.path.join(os.path.dirname(sys.executable), "pythonw.exe")
    if not os.path.isfile(pythonw):
        return False
    env = os.environ.copy()
    env[_GUI_RELAUNCH_ENV] = "1"
    try:
        subprocess.Popen(
            [pythonw, os.path.abspath(__file__), *sys.argv[1:]],
            env=env, close_fds=True, **_hidden_process_options(),
        )
    except OSError:
        return False
    return True


if __name__ == "__main__":
    if not _relaunch_without_console():
        _set_windows_app_identity()
        main()
