#!/usr/bin/env python3
"""Build App/Resources/characters.json from the set table and the character pictures.

Each character's circle is the smallest circle enclosing its whole picture (computed
from the PNG's alpha channel), so pieces in the jar never overlap visually.
Coordinates are normalised to the 500x500 source image, y pointing down.

Usage: python3 -I tools/build_catalog.py > App/Resources/characters.json
"""
import json
import math
import os
import random

from PIL import Image

NAMES = {
    1: "吉伊卡哇", 2: "小八", 3: "乌萨奇", 4: "栗子馒头", 5: "飞鼠", 6: "狮萨",
    7: "海獭师傅", 8: "古本屋", 9: "小桃", 10: "垂耳兔", 11: "风狮爷", 12: "劳克",
    13: "拔草人", 14: "蓝头巾", 15: "小白鼠", 16: "睡衣派对", 17: "劳动小帮手",
    18: "和消头", 19: "拉面师傅", 20: "海胆酱", 21: "星星", 22: "粉色小熊",
    23: "栗鼠", 24: "幽灵", 25: "武士", 26: "强盗", 27: "勇者", 28: "黑衣人",
    29: "天使", 30: "小恶魔", 31: "毛球", 32: "南瓜", 33: "仙人掌", 34: "机器君",
    35: "毛绒球", 36: "茶杯",
}

CHAR_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        "App", "Resources", "Characters")


def _hull(points):
    """Convex hull (monotone chain) of integer points."""
    pts = sorted(set(points))
    if len(pts) <= 2:
        return pts

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    lower, upper = [], []
    for p in pts:
        while len(lower) >= 2 and cross(lower[-2], lower[-1], p) <= 0:
            lower.pop()
        lower.append(p)
    for p in reversed(pts):
        while len(upper) >= 2 and cross(upper[-2], upper[-1], p) <= 0:
            upper.pop()
        upper.append(p)
    return lower[:-1] + upper[:-1]


def _circle2(a, b):
    cx, cy = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    return cx, cy, math.dist(a, (cx, cy))


def _circle3(a, b, c):
    ax, ay = a
    bx, by = b
    cx, cy = c
    d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
    if abs(d) < 1e-12:
        return max((_circle2(p, q) for p, q in ((a, b), (a, c), (b, c))), key=lambda k: k[2])
    ux = ((ax * ax + ay * ay) * (by - cy) + (bx * bx + by * by) * (cy - ay) + (cx * cx + cy * cy) * (ay - by)) / d
    uy = ((ax * ax + ay * ay) * (cx - bx) + (bx * bx + by * by) * (ax - cx) + (cx * cx + cy * cy) * (bx - ax)) / d
    return ux, uy, math.dist(a, (ux, uy))


def _min_circle(points):
    """Smallest enclosing circle (Welzl, incremental form)."""
    pts = list(points)
    random.Random(7).shuffle(pts)

    def inside(c, p):
        return c is not None and math.dist((c[0], c[1]), p) <= c[2] + 1e-9

    c = None
    for i, p in enumerate(pts):
        if inside(c, p):
            continue
        c = (p[0], p[1], 0.0)
        for j in range(i):
            q = pts[j]
            if inside(c, q):
                continue
            c = _circle2(p, q)
            for k in range(j):
                if not inside(c, pts[k]):
                    c = _circle3(p, q, pts[k])
    return c


def enclosing_circle(cid):
    """The smallest circle containing every visible pixel of the character's picture, so a
    sprite fitted to its physics circle never overlaps a neighbour (ears, props and halos
    included). Pixel corners are used, with a small safety margin."""
    im = Image.open(os.path.join(CHAR_DIR, f"c{cid:02d}.png")).convert("RGBA")
    w, h = im.size
    alpha = im.getchannel("A").load()
    corners = []
    for y in range(h):
        row = [x for x in range(w) if alpha[x, y] > 90]
        if row:
            for x in (row[0], row[-1]):
                corners += [(x, y), (x + 1, y), (x, y + 1), (x + 1, y + 1)]
    cx, cy, r = _min_circle(_hull(corners))
    r = r * 1.02 + 1
    return round(cx / w, 4), round(cy / h, 4), round(r / w, 4)


# (set, tier) -> skill id; must match SkillBook.standard in MergeCore/Skills.swift.
SKILLS = {
    ("A", 6): "guardian", ("A", 7): "spotlight", ("A", 12): "courage",
    ("B", 6): "armor", ("B", 7): "subjugate", ("B", 12): "bigJump",
    ("C", 6): "matchmaker", ("C", 7): "feast", ("C", 12): "snapshot",
}

SETS = [
    {"id": "A", "name": "毛茸茸睡衣派对", "theme": "fluffy",
     "tiers": [31, 33, 22, 21, 16, 6, 5, 23, 15, 11, 10, 1]},
    {"id": "B", "name": "万圣讨伐夜", "theme": "spooky",
     "tiers": [28, 30, 32, 25, 24, 12, 7, 9, 26, 27, 29, 3]},
    {"id": "C", "name": "打工点心铺", "theme": "snack",
     "tiers": [20, 36, 8, 35, 14, 34, 4, 17, 13, 18, 19, 2]},
]


def main():
    used = sorted(i for s in SETS for i in s["tiers"])
    assert used == list(range(1, 37)), "every character must be used exactly once"
    chars = []
    for i in range(1, 37):
        cx, cy, r = enclosing_circle(i)
        set_id, tier = next((s["id"], s["tiers"].index(i) + 1) for s in SETS if i in s["tiers"])
        entry = {
            "id": i, "name": NAMES[i], "file": f"c{i:02d}",
            "set": set_id, "tier": tier,
            "circle": {"cx": cx, "cy": cy, "r": r},
        }
        if (set_id, tier) in SKILLS:
            entry["skill"] = SKILLS[(set_id, tier)]
        chars.append(entry)
    print(json.dumps({"version": 1, "sets": SETS, "characters": chars},
                     ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
