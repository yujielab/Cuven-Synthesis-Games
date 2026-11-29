#!/usr/bin/env python3
"""Install the real character art (from the private zip) over the placeholders.

The zip contains files named like "01-吉伊卡哇.png". Each is copied to
App/Resources/Characters/cNN.png according to its leading number.

Usage: python3 -I tools/install_characters.py <zip-or-dir> App/Resources/Characters
"""
import io
import os
import re
import sys
import zipfile

from PIL import Image

PATTERN = re.compile(r"(?:^|/)(\d{2})-[^/]*\.png$", re.IGNORECASE)


def iter_sources(src):
    if os.path.isdir(src):
        for name in sorted(os.listdir(src)):
            with open(os.path.join(src, name), "rb") as fh:
                yield name, fh.read()
    else:
        with zipfile.ZipFile(src) as zf:
            for info in zf.infolist():
                name = info.filename
                if info.flag_bits & 0x800 == 0:
                    # Non-UTF-8 names: only the numeric prefix matters.
                    name = name.encode("cp437", "replace").decode("utf-8", "replace")
                yield name, zf.read(info)


def main(src, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    found = set()
    for name, data in iter_sources(src):
        m = PATTERN.search(name)
        if not m:
            continue
        idx = int(m.group(1))
        if not 1 <= idx <= 36:
            continue
        img = Image.open(io.BytesIO(data)).convert("RGBA")
        if img.size != (500, 500):
            img = img.resize((500, 500), Image.NEAREST)
        img.save(os.path.join(out_dir, f"c{idx:02d}.png"), optimize=True)
        found.add(idx)
    missing = sorted(set(range(1, 37)) - found)
    print(f"installed {len(found)} characters; missing: {missing}")
    if missing:
        sys.exit(1)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
