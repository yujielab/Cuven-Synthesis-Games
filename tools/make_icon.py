#!/usr/bin/env python3
"""Generate the original app icon: a glass jar holding stacked tier-coloured rings.

Usage: python3 -I tools/make_icon.py App/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
"""
import math
import sys

from PIL import Image, ImageDraw, ImageFilter

S = 1024


def main(out):
    img = Image.new("RGB", (S, S), "#FFF4E6")
    d = ImageDraw.Draw(img)
    # soft radial background
    for i in range(40, 0, -1):
        t = i / 40
        c = (int(255 - 25 * (1 - t)), int(236 - 30 * (1 - t)), int(214 - 10 * (1 - t)))
        r = int(S * 0.75 * t)
        d.ellipse([S / 2 - r, S / 2 - r, S / 2 + r, S / 2 + r], fill=c)

    # jar
    jx0, jx1, jy0, jy1 = 230, 794, 250, 860
    jar = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    jd = ImageDraw.Draw(jar)
    jd.rounded_rectangle([jx0, jy0, jx1, jy1], radius=110, fill=(255, 255, 255, 120),
                         outline=(90, 70, 60, 255), width=22)
    jd.rounded_rectangle([jx0 - 30, jy0 - 50, jx1 + 30, jy0 + 10], radius=30,
                         fill=(255, 183, 77, 255), outline=(90, 70, 60, 255), width=18)
    img.paste(jar, (0, 0), jar)

    # stacked balls (tier colours), each with a ring and a white sheen
    balls = [
        (360, 770, 70, "#9AA0A6"), (505, 785, 56, "#5CC46B"), (650, 760, 82, "#FF8FB8"),
        (430, 640, 92, "#FFD23F"), (620, 620, 104, "#5BC0EB"), (520, 470, 120, "#FF9F43"),
    ]
    for x, y, r, col in balls:
        sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(sh).ellipse([x - r + 8, y - r + 14, x + r + 8, y + r + 14], fill=(0, 0, 0, 60))
        sh = sh.filter(ImageFilter.GaussianBlur(10))
        img.paste(sh, (0, 0), sh)
        d.ellipse([x - r, y - r, x + r, y + r], fill=col, outline="#5A463C", width=12)
        d.ellipse([x - r * 0.55, y - r * 0.65, x - r * 0.1, y - r * 0.3], fill="#FFFFFF")

    # sparkles for the merge pop
    def sparkle(cx, cy, s, col):
        pts = []
        for k in range(8):
            a = k * math.pi / 4
            rr = s if k % 2 == 0 else s * 0.35
            pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
        d.polygon(pts, fill=col)

    sparkle(720, 400, 60, "#FFFFFF")
    sparkle(330, 450, 40, "#FFE066")
    sparkle(780, 520, 28, "#FFE066")
    img.save(out)
    print("wrote", out)


if __name__ == "__main__":
    main(sys.argv[1])
