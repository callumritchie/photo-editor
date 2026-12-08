#!/usr/bin/env python3
"""Demo reel (dev only): stitch the component gallery's window strips and cut one tile per component.

scripts/capture-demo.sh snapshots the gallery (PE_GALLERY=1) at scroll offsets 0, 720 and 1440 pt, because a
window can't be taller than the screen. Each strip is the window at 2x, with the title bar over its top. This
joins them below the title bar, cuts each component group out of the joined page, trims it to its content and
writes <dir>/<name>.png (the worst-case variant as w-<name>.png) plus tiles.json (name -> [width, height])
for demo/src/ds.tsx.

Usage: gallery-tiles.py <dir with strip0.png strip1.png strip2.png> [demo|worst]   (needs Pillow)
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageChops

STEP = 1440  # 720 pt scroll step at 2x
TOP = 60     # below the title bar and its border line
BG = (22, 22, 24)  # bg-canvas as rendered
# Rough boxes on the joined page (px at 2x), in gallery order, generous enough for the worst-case data
# too; each is trimmed to its content.
BOXES = {
    "hud": (40, 225, 800, 580),
    "curve": (815, 235, 1450, 725),
    "buttons": (40, 755, 870, 1030),
    "icons": (40, 1070, 760, 1195),
    "title": (40, 1225, 700, 1345),
    "marks": (40, 1380, 950, 1485),
    "inspector": (40, 1510, 680, 2330),
    "toasts": (700, 1510, 1610, 1990),
    "empty": (40, 2350, 960, 3060),
    "nomatch": (975, 2350, 1900, 2800),
}


def main(folder: Path, variant: str) -> None:
    prefix = "w-" if variant == "worst" else ""
    strips = [Image.open(folder / f"strip{k}.png").convert("RGB") for k in range(3)]
    parts = [s.crop((0, TOP, s.width, TOP + STEP)) for s in strips]
    page = Image.new("RGB", (strips[0].width, STEP * 3), BG)
    for k, p in enumerate(parts):
        page.paste(p, (0, k * STEP))
    index = folder / "tiles.json"
    sizes = json.loads(index.read_text()) if index.exists() else {}
    for name, box in BOXES.items():
        crop = page.crop(box)
        diff = ImageChops.difference(crop, Image.new("RGB", crop.size, BG)).convert("L").point(lambda v: 255 if v > 3 else 0)
        x0, y0, x1, y1 = diff.getbbox()
        pad = 8
        tile = crop.crop((max(0, x0 - pad), max(0, y0 - pad), min(crop.width, x1 + pad), min(crop.height, y1 + pad)))
        tile.save(folder / f"{prefix}{name}.png")
        sizes[prefix + name] = list(tile.size)
    index.write_text(json.dumps(sizes, indent=1))
    for k in range(3):
        (folder / f"strip{k}.png").unlink()
    print(f"  gallery ({variant}): {len(BOXES)} tiles")


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else "demo")
