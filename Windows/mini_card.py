"""Draw the Mac Mini face at 3x, then scale it to the window's DPI."""
import json
import math
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw

from desktop_card import _art

SCALE = 3
SIDE = 164
PAPER = (247, 237, 212)
COPPER = (235, 168, 110)


@lru_cache(maxsize=1)
def _type_art(root):
    folder = Path(root) / "Mini"
    with Image.open(folder / "type.png") as image:
        return image.convert("RGBA"), json.loads((folder / "type.json").read_text(encoding="utf-8"))


def _draw_words(face, art, words, top):
    sheet, placements = art
    x = (face.width - sum(placements[word][6] for word in words)) // 2
    for word in words:
        left, y, w, h, dx, dy, advance = placements[word]
        face.alpha_composite(sheet, (x + dx, top * SCALE + dy), (left, y, left + w, y + h))
        x += advance


def _weekly(usage):
    if not usage:
        return None, None
    if usage.get("windowDurationMins") == 10080:
        return usage.get("usedPercent"), usage.get("resetsAt")
    if usage.get("shortTermWindowDurationMins") == 10080:
        return usage.get("shortTermUsedPercent"), usage.get("shortTermResetsAt")
    return None, None


def _countdown(used, reset, now, unavailable):
    if used is None:
        return ["等待读取周额度" if unavailable else "正在读取…"]
    if not reset or reset < 0:
        return ["重置时间未知"]
    minutes = math.ceil((reset - now) / 60)
    if minutes <= 0:
        return ["重置待确认"]
    days, rest = divmod(minutes, 1440)
    hours, mins = divmod(rest, 60)
    if days:
        day_words = [str(days)] if days < 100 else list(str(days))
        return ["距重置  ", *day_words, " 天 ", str(hours), " 小时"]
    if hours:
        return ["距重置  ", str(hours), " 小时 ", str(mins), " 分"]
    return ["距重置  ", str(mins), " 分钟"]


@lru_cache(maxsize=1)
def _face(root):
    size = SIDE * SCALE
    art = _art(str(root), "storm")
    crop = art.crop((art.width-art.height, 0, art.width, art.height)).resize((size, size), Image.Resampling.LANCZOS)
    face = Image.blend(Image.new("RGB", crop.size, (17,17,17)), crop.convert("RGB"), .83)
    draw = ImageDraw.Draw(face, "RGBA")
    draw.ellipse((25*SCALE,25*SCALE,139*SCALE,139*SCALE), fill=(14,14,14,204))
    return face


def render_mini(resource_root, usage, error, refreshed_at, now, width):
    used, reset = _weekly(usage)
    remaining = 0 if used is None else max(0, min(100, 100-used))
    stale = used is not None and (error or not refreshed_at or now-refreshed_at > 600 or (reset and 0 < reset <= now))
    face = _face(resource_root).copy()
    draw = ImageDraw.Draw(face, "RGBA")

    def point(radius, fraction):
        angle = math.tau*fraction
        return ((82+radius*math.sin(angle))*SCALE, (82-radius*math.cos(angle))*SCALE)

    for i in range(50):
        inner, stroke = (46, 8) if i % 5 == 0 else (48.5, 6)
        start = point(inner, i/50)
        draw.line([start, point(54, i/50)], fill=(*PAPER, 56), width=stroke)
        fill = max(0, min(1, remaining/2-i))
        if fill:
            draw.line([start, point(inner+fill*(54-inner), i/50)], fill=(*PAPER, 145 if stale else 250), width=stroke)

    radius = 42
    bounds = tuple(v*SCALE for v in (82-radius,82-radius,82+radius,82+radius))
    draw.ellipse(bounds, outline=(*COPPER, 82), width=2)
    fraction = max(0, min(1, (reset-now)/604800)) if reset else 0
    if used is not None and fraction:
        draw.arc(bounds, -90, -90+360*fraction, fill=COPPER, width=4)
        x,y = point(radius, fraction)
        d = 2.7*SCALE
        draw.polygon([(x,y-d),(x+d,y),(x,y+d),(x-d,y)], fill=COPPER)

    face = face.convert("RGBA")
    art = _type_art(resource_root)
    _draw_words(face, art, ["title"], 0)
    _draw_words(face, art, ["—" if used is None else f"{remaining:.0f}%"], 52)
    _draw_words(face, art, ["上次余量" if stale else "本周余量"], 85)
    _draw_words(face, art, _countdown(used, reset, now, bool(error or usage)), 134)
    mask = Image.new("L", face.size)
    ImageDraw.Draw(mask).rounded_rectangle((0,0,face.width-1,face.height-1), radius=25*SCALE, fill=255)
    face.putalpha(mask)
    return face.resize((width,width), Image.Resampling.LANCZOS)
