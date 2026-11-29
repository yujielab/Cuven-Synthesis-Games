#!/usr/bin/env python3
"""Build App/Resources/characters.json from the set table and body-circle data.

Body circles were estimated from each PNG's alpha mask with
tools/estimate_body_circles.py and then hand-tuned (see OVERRIDES).
Coordinates are normalised to the 500x500 source image, y pointing down.

Usage: python3 -I tools/build_catalog.py > App/Resources/characters.json
"""
import json

NAMES = {
    1: "吉伊卡哇", 2: "小八", 3: "乌萨奇", 4: "栗子馒头", 5: "飞鼠", 6: "狮萨",
    7: "海獭师傅", 8: "古本屋", 9: "小桃", 10: "垂耳兔", 11: "风狮爷", 12: "劳克",
    13: "拔草人", 14: "蓝头巾", 15: "小白鼠", 16: "睡衣派对", 17: "劳动小帮手",
    18: "和消头", 19: "拉面师傅", 20: "海胆酱", 21: "星星", 22: "粉色小熊",
    23: "栗鼠", 24: "幽灵", 25: "武士", 26: "强盗", 27: "勇者", 28: "黑衣人",
    29: "天使", 30: "小恶魔", 31: "毛球", 32: "南瓜", 33: "仙人掌", 34: "机器君",
    35: "毛绒球", 36: "茶杯",
}

# Auto-estimated (largest inscribed circle grown to 93% opaque coverage).
CIRCLES = {
    1: (0.500, 0.452, 0.371), 2: (0.484, 0.492, 0.363), 3: (0.484, 0.596, 0.309),
    4: (0.492, 0.476, 0.384), 5: (0.508, 0.548, 0.347), 6: (0.508, 0.476, 0.408),
    7: (0.548, 0.476, 0.371), 8: (0.508, 0.532, 0.355), 9: (0.548, 0.532, 0.309),
    10: (0.500, 0.524, 0.328), 11: (0.516, 0.516, 0.389), 12: (0.500, 0.412, 0.304),
    13: (0.508, 0.484, 0.387), 14: (0.412, 0.484, 0.336), 15: (0.484, 0.556, 0.368),
    16: (0.484, 0.508, 0.403), 17: (0.476, 0.516, 0.333), 18: (0.492, 0.468, 0.392),
    19: (0.468, 0.460, 0.376), 20: (0.452, 0.508, 0.376), 21: (0.516, 0.540, 0.325),
    22: (0.500, 0.508, 0.395), 23: (0.508, 0.516, 0.400), 24: (0.484, 0.508, 0.392),
    25: (0.516, 0.436, 0.323), 26: (0.492, 0.484, 0.357), 27: (0.492, 0.508, 0.392),
    28: (0.508, 0.516, 0.349), 29: (0.540, 0.556, 0.312), 30: (0.452, 0.524, 0.301),
    31: (0.492, 0.548, 0.336), 32: (0.516, 0.556, 0.360), 33: (0.508, 0.548, 0.357),
    34: (0.540, 0.556, 0.341), 35: (0.508, 0.500, 0.368), 36: (0.500, 0.460, 0.336),
}

# Hand-tuned: the armour (12) reads as one body including the torso; the star (21)
# body is its centre mass; the robot (34) box is centred.
OVERRIDES = {
    12: (0.500, 0.470, 0.335),
    21: (0.500, 0.555, 0.335),
    34: (0.520, 0.560, 0.350),
}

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
        cx, cy, r = OVERRIDES.get(i, CIRCLES[i])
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
