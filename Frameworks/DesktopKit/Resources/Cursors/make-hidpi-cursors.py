#!/usr/bin/python3
#
# Larger sizes of the NEXTSPACE cursors for scale factors (GSScaleFactor;
# Xcursor.size is set to 24 x the factor at login): images/<size>/<name>.png
# for 30, 36, 42 and 48 pixels. 48 is the 24 pixel image upscaled with
# waifu2x (https://github.com/nihui/waifu2x-ncnn-vulkan, MIT license,
# models-cunet), the others are that image scaled down.
#
# Usage: make-hidpi-cursors.py <waifu2x-ncnn-vulkan>   (in this directory)
# Then run xcursorgen.sh, which adds the sizes to each cursor file.

import os
import subprocess
import sys
import tempfile

from PIL import Image

SIZES = (30, 36, 42, 48)


def images():
    names = []
    for conf in ("xcursorgen.conf", "xanimcursor.conf"):
        for line in open(conf):
            fields = line.split()
            if len(fields) >= 4 and not line.startswith("#") and fields[3] not in names:
                names.append(fields[3])
    return names


def main():
    waifu2x = sys.argv[1]
    models = os.path.join(os.path.dirname(os.path.abspath(waifu2x)), "models-cunet")
    for size in SIZES:
        os.makedirs(os.path.join("images", str(size)), exist_ok=True)
    for path in images():
        name = os.path.basename(path)
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "out.png")
            subprocess.run([waifu2x, "-i", path, "-o", out, "-s", "2", "-n", "0", "-m", models],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            big = Image.open(out).convert("RGBA")
        alpha = big.getchannel("A").point(lambda a: 0 if a < 8 else a)
        big.putalpha(alpha)
        for size in SIZES:
            im = big if size == big.width else big.resize((size, size), Image.LANCZOS)
            im.save(os.path.join("images", str(size), name))
        print(f"{path}: {', '.join(map(str, SIZES))}")


if __name__ == "__main__":
    main()
