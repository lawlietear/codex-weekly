"""Three desktop card themes; data and collection stay in codex_weekly."""

import ctypes
import os
from ctypes import wintypes
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

THEMES = {"storm": "暴雨监测仪", "archive": "基金会档案", "letter": "箱中来信"}
IVORY = "#e8e3d1"
INK = "#1f2621"


def card_theme(value):
    return value if isinstance(value, str) and value in THEMES else "storm"


def card_position(value):
    if isinstance(value, (list, tuple)) and len(value) == 2 and all(
        isinstance(n, int) and not isinstance(n, bool) for n in value
    ):
        return list(value)
    return None


def fit_position(position, size, work):
    """Keep the whole card inside this monitor's work area, including negatives."""
    left, top, right, bottom = work
    width, height = size
    x, y = position if position is not None else (left + 18, bottom - height - 18)
    return (max(left, min(x, right - width)), max(top, min(y, bottom - height)))


class MonitorInfo(ctypes.Structure):
    _fields_ = [("size", wintypes.DWORD), ("monitor", wintypes.RECT),
                ("work", wintypes.RECT), ("flags", wintypes.DWORD)]


def work_area(point, fallback):
    if os.name != "nt":
        return fallback

    user = ctypes.windll.user32
    user.MonitorFromPoint.argtypes = (wintypes.POINT, wintypes.DWORD)
    user.MonitorFromPoint.restype = ctypes.c_void_p
    user.GetMonitorInfoW.argtypes = (ctypes.c_void_p, ctypes.POINTER(MonitorInfo))
    user.GetMonitorInfoW.restype = wintypes.BOOL
    handle = user.MonitorFromPoint(wintypes.POINT(*(point or (0, 0))), 2)
    info = MonitorInfo()
    info.size = ctypes.sizeof(info)
    if user.GetMonitorInfoW(handle, ctypes.byref(info)):
        return (info.work.left, info.work.top, info.work.right, info.work.bottom)
    return fallback


def window_handle(window):
    user = ctypes.windll.user32
    user.GetParent.argtypes = (ctypes.c_void_p,)
    user.GetParent.restype = ctypes.c_void_p
    return user.GetParent(window.winfo_id()) or window.winfo_id()


def window_scale(window):
    if os.name == "nt":
        user = ctypes.windll.user32
        user.GetDpiForWindow.argtypes = (ctypes.c_void_p,)
        user.GetDpiForWindow.restype = ctypes.c_uint
        dpi = user.GetDpiForWindow(window_handle(window))
        if dpi:
            return dpi / 96
    return window.winfo_fpixels("1i") / 96


def round_window(window, width, height, scale, radius=16):
    if os.name != "nt":
        return
    gdi, user = ctypes.windll.gdi32, ctypes.windll.user32
    gdi.CreateRoundRectRgn.argtypes = (ctypes.c_int,) * 6
    gdi.CreateRoundRectRgn.restype = ctypes.c_void_p
    user.SetWindowRgn.argtypes = (ctypes.c_void_p, ctypes.c_void_p, wintypes.BOOL)
    user.SetWindowRgn.restype = ctypes.c_int
    gdi.DeleteObject.argtypes = (ctypes.c_void_p,)
    diameter = round(2 * radius * scale)
    region = gdi.CreateRoundRectRgn(0, 0, width + 1, height + 1, diameter, diameter)
    # Windows owns the region after a successful SetWindowRgn call.
    if region and not user.SetWindowRgn(window_handle(window), region, True):
        gdi.DeleteObject(region)


@lru_cache(maxsize=64)
def _font(size, display=False):
    candidates = ("times.ttf", "/System/Library/Fonts/Supplemental/Bodoni 72.ttc",
                  "DejaVuSerif.ttf") if display else (
        "simsun.ttc", "msyh.ttc", "/System/Library/Fonts/Supplemental/Songti.ttc",
        "/System/Library/Fonts/STHeiti Light.ttc", "DejaVuSans.ttf")
    for path in candidates:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default(size=size)


@lru_cache(maxsize=3)
def _art(resource_root, theme):
    with Image.open(Path(resource_root) / "Themes" / (theme + ".png")) as art:
        return art.convert("RGBA").resize((1200, 840), Image.Resampling.LANCZOS)


def render_card(resource_root, theme, *, remaining=None, benefit="等待读取",
                loss=False, cached=False, reset_date="下次重置时间待更新",
                countdown="正在读取…", status="正在读取…", short_lines=(),
                warning=None, width=360, weekly=True):
    """Render live labels over the shared artwork, with optional rows below it."""
    theme = card_theme(theme)
    archive, letter = theme == "archive", theme == "letter"
    extra = (42 if short_lines else 0) + (34 if warning else 0)
    height, factor = 280 + extra, 3
    base = "#e3dec9" if archive else "#1a4042" if letter else "#0e0e0e"
    ink = INK if archive else IVORY
    muted = "#66695c" if archive else "#b4b4a4"
    warm = "#9e3b2b" if archive else "#fab27d"
    image = Image.new("RGBA", (1200, height * factor), base)
    image.alpha_composite(_art(str(resource_root), theme))
    draw = ImageDraw.Draw(image)

    def text(x, y, value, size=12, color=None, display=False, max_width=None):
        font = _font(round(size * factor), display)
        if max_width and draw.textlength(value, font=font) > max_width * factor:
            size *= max_width * factor / draw.textlength(value, font=font)
            font = _font(max(1, round(size * factor)), display)
        draw.text((x * factor, y * factor), value, fill=color or ink, font=font, anchor="lt")

    def line(points, color, stroke=.5):
        draw.line([(round(x * factor), round(y * factor)) for x, y in points], fill=color, width=max(1, round(stroke * factor)))

    def spark(x, y, radius, color):
        draw.polygon([(x*3, (y-radius)*3), ((x+.7)*3, (y-.7)*3), ((x+radius)*3, y*3),
                      ((x+.7)*3, (y+.7)*3), (x*3, (y+radius)*3), ((x-.7)*3, (y+.7)*3),
                      ((x-radius)*3, y*3), ((x-.7)*3, (y-.7)*3)], fill=color)

    if archive:
        text(14, 9, "CODEX WEEKLY", 24, IVORY, True, 240)
        title, percent, bar = (23, 57), (19, 82, 104, 184), (19, 174, 190, 17)
        caption, metric = (278, 109), (276, 133, 119, 23)
        date_xy, count_xy, status_xy = (18, 204), (18, 224), (28, 247)
        line([(25, 240), (207, 240)], "#7b8070"); spark(25, 240, 3, INK)
        line([(280, 168), (386, 166)], "#ad6256", 1.2)
    elif letter:
        text(58, 22, "CODEX WEEKLY", 13, IVORY, True, 190)
        title, percent, bar = (25, 51), (23, 76, 88, 180), (14, 142, 202, 12)
        caption, metric = (29, 174), (108, 171, 96, 20)
        date_xy, count_xy, status_xy = (25, 211), (25, 234), (25, 259)
        line([(211, 26), (256, 26)], "#aeb6a5")
        line([(18, 249), (191, 249)], "#aeb6a5"); spark(17, 249, 2.5, IVORY)
        spark(30, 25, 7, IVORY)
        draw.ellipse((22*3,17*3,38*3,33*3), outline=IVORY, width=1)
    else:
        text(26, 24, "CODEX WEEKLY", 13, IVORY, True, 200)
        title, percent, bar = (42, 53), (51, 88, 99, 183), (29, 187, 331, 14)
        caption, metric = (265, 121), (265, 142, 127, 23)
        date_xy, count_xy, status_xy = (30, 214), (30, 239), (275, 239)
        line([(155, 30), (238, 30)], "#9d9b90")

    text(*title, ("上次剩余" if cached else "当前剩余") + ("（周额度）" if weekly else "（长周期）"), 12)
    px, py, size, available = percent
    quota_color = warm if remaining is not None and remaining <= 20 else ink
    if remaining is None:
        text(px, py, "—", size, quota_color, True, available)
    else:
        value = str(round(remaining))
        numeric, suffix = _font(round(size*3), True), _font(round(size*.55*3), True)
        required = draw.textlength(value, font=numeric) + draw.textlength("%", font=suffix)
        size *= min(1, available*3/max(1, required))
        numeric = _font(round(size*3), True)
        draw.text((px*3, py*3), value, font=numeric, fill=quota_color, anchor="lt")
        text(px+draw.textlength(value,font=numeric)/3, py+size*.32, "%", size*.55, quota_color, True)
    benefit_ink = INK if letter else IVORY
    text(*caption, "如果现在重置", 11 if letter else 12, benefit_ink)
    mx, my, mw, ms = metric
    text(mx, my, benefit, ms, ("#9e3b2b" if letter else "#fab27d") if loss else benefit_ink, max_width=mw)

    bx, by, bw, bh = bar
    bar_ink = "#6e7354" if archive else "#e0e8c9" if letter else "#dbd6c4"
    inset, gap = (9 if letter else 0), (3 if archive else 4)
    segment = (bw-2*inset-6*gap)/7
    if letter:
        line([(bx,by+bh/2),(bx+bw,by+bh/2)], bar_ink)
        spark(bx+2.5,by+bh/2,3,bar_ink); spark(bx+bw-2.5,by+bh/2,3,bar_ink)
    for i in range(7):
        x, y, h = bx+inset+i*(segment+gap), by+2, bh-4
        mask = Image.new("L", image.size, 0); md = ImageDraw.Draw(mask)
        r = (round(x*3),round(y*3),round((x+segment)*3),round((y+h)*3))
        if archive:
            md.polygon([(r[0],r[1]+9),(r[0]+9,r[1]),(r[2],r[1]),(r[2],r[3]-9),(r[2]-9,r[3]),(r[0],r[3])],fill=255)
        else:
            md.rounded_rectangle(r,radius=round((h/2 if letter else .7)*3),fill=255)
        image.paste(bar_ink, (0,0), mask.point(lambda a: round(a*.22)))
        if remaining is not None:
            fraction = max(0,min(1,remaining/100*7-i))
            fill = mask.copy(); ImageDraw.Draw(fill).rectangle((round((x+segment*fraction)*3),0,1200,height*3),fill=0)
            image.paste(warm if remaining<=20 else bar_ink,(0,0),fill)
        # A fine outline is visible even when the segment is empty or unknown.
        outline = mask.filter(ImageFilter.MinFilter(3))
        image.paste(bar_ink,(0,0),ImageChops.subtract(mask,outline).point(lambda a: round(a*.5)))
    draw = ImageDraw.Draw(image)
    text(*date_xy, reset_date, 11, max_width=234)
    text(*count_xy, countdown, 15 if theme=="storm" else 12, max_width=235 if theme=="storm" else 202)
    text(*status_xy, status, 10, warm if cached else muted, max_width=108 if theme=="storm" else 126)
    text(275 if theme=="storm" else 111 if letter else 152, 256 if theme=="storm" else 259 if letter else 247,
         "拖动 · 右键菜单", 9, muted, max_width=104)
    top = 286
    for index, value in enumerate(short_lines):
        text(22, top+index*18, value, 11 if index==0 else 10, max_width=356)
    if short_lines:
        top += 42
    if warning:
        text(22, top, warning, 10, warm, max_width=356)
        text(22, top+16, "右键复制诊断，查看原因", 10, warm, max_width=356)
    mask = Image.new("L",image.size,0)
    ImageDraw.Draw(mask).rounded_rectangle((0,0,1199,height*3-1),radius=54,fill=255)
    image.putalpha(mask)
    return image.resize((width,round(width*height/400)),Image.Resampling.LANCZOS)


def covers_monitor(client, monitor):
    left, top, right, bottom = client
    ml, mt, mr, mb = monitor
    return left <= ml and top <= mt and right >= mr and bottom >= mb


def foreground_fullscreen(point):
    """Compare the other app's client area with the card's monitor, in screen pixels."""
    if os.name != "nt":
        return False
    user = ctypes.windll.user32
    user.GetForegroundWindow.restype = wintypes.HWND
    hwnd = user.GetForegroundWindow()
    if not hwnd:
        return False
    pid = wintypes.DWORD()
    user.GetWindowThreadProcessId.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.DWORD))
    user.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    if pid.value == os.getpid():
        return False
    name = ctypes.create_unicode_buffer(256)
    user.GetClassNameW.argtypes = (wintypes.HWND, wintypes.LPWSTR, ctypes.c_int)
    user.GetClassNameW(hwnd, name, len(name))
    if name.value in ("Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"):
        return False

    rect = wintypes.RECT()
    user.GetClientRect.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.RECT))
    user.ClientToScreen.argtypes = (wintypes.HWND, ctypes.POINTER(wintypes.POINT))
    origin = wintypes.POINT()
    if not user.GetClientRect(hwnd, ctypes.byref(rect)) or not user.ClientToScreen(hwnd, ctypes.byref(origin)):
        return False
    info = MonitorInfo()
    info.size = ctypes.sizeof(info)
    user.MonitorFromPoint.argtypes = (wintypes.POINT, wintypes.DWORD)
    user.MonitorFromPoint.restype = ctypes.c_void_p
    user.GetMonitorInfoW.argtypes = (ctypes.c_void_p, ctypes.POINTER(MonitorInfo))
    handle = user.MonitorFromPoint(wintypes.POINT(*point), 2)
    if not user.GetMonitorInfoW(handle, ctypes.byref(info)):
        return False
    monitor = info.monitor
    return covers_monitor((origin.x, origin.y, origin.x+rect.right, origin.y+rect.bottom),
                          (monitor.left, monitor.top, monitor.right, monitor.bottom))
