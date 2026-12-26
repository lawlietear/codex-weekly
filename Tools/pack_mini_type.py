"""Trim the exporter output and pack Mini's typeset labels into one compact RGBA image."""
import json
from pathlib import Path
import sys

from PIL import Image

root = Path(sys.argv[1])
with Image.open(root / "type.png") as source:
    placements = {}
    tiles = []
    x = y = row_height = 0
    for key, (left, top, width, height) in json.loads((root / "type.json").read_text()).items():
        cell = source.crop((left, top, left + width, top + height))
        bounds = cell.getbbox()
        if bounds is None:
            raise ValueError(f"Empty type artwork: {key}")
        tile = cell.crop(bounds)
        if x + tile.width > 1024:
            x = 0
            y += row_height
            row_height = 0
        tiles.append((tile, (x, y)))
        placements[key] = [x, y, tile.width, tile.height, *bounds[:2], width]
        x += tile.width
        row_height = max(row_height, tile.height)
atlas = Image.new("RGBA", (1024, y + row_height))
for tile, position in tiles:
    atlas.paste(tile, position)
atlas.save(root / "type.png", optimize=True)
(root / "type.json").write_text(json.dumps(placements, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
