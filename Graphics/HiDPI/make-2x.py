#!/usr/bin/python3
#
# Add a 2x page (144 dpi) to NEXTSPACE images that have only a 1x one,
# upscaled with waifu2x (https://github.com/nihui/waifu2x-ncnn-vulkan,
# MIT license; the models-cunet model). See README.md in this directory.
#
# Usage: make-2x.py <waifu2x-ncnn-vulkan> <nextspace-source-root> [path ...]
#
# Without paths, every file in images.list is done. A TIFF whose pages
# all have one size (NeXT images often have a gray page and a color one)
# becomes its most colorful page (1x) and that page upscaled (2x). A file
# already done has pages of two sizes and is left as it is.
#
# GNUstep (NSImage) chooses the page by the screen resolution (GSScaleFactor),
# Workspace's window manager uses the largest page at a scale factor above 1.

import os
import struct
import subprocess
import sys
import tempfile

from PIL import Image, TiffImagePlugin

HERE = os.path.dirname(os.path.abspath(__file__))


def load_list(path):
    entries = []
    with open(path) as f:
        for line in f:
            line = line.split("#", 1)[0].strip()
            if line:
                fields = line.split()
                entries.append((fields[0], int(fields[1]) if len(fields) > 1 else 0))
    return entries


RANK = ["Bilevel", "Grayscale", "GrayscaleAlpha", "Palette", "PaletteAlpha",
        "TrueColor", "TrueColorAlpha"]


def pages(path):
    """(index, width, height, type, depth) of each page"""
    out = subprocess.run(["identify", "-format", "%p %w %h %[type] %[bit-depth]\n", path],
                         capture_output=True, text=True).stdout
    result = []
    for line in out.split("\n"):
        if line.strip():
            i, w, h, t, d = line.split()
            result.append((int(i), int(w), int(h), t, int(d)))
    return result


def one_x_page(path):
    """The page to scale: all pages have the same size (old NeXT images have
    a gray page and a color one): the most colorful. None when the file
    has pages of different sizes (already hi-res, or different images)."""
    p = pages(path)
    if not p or len({(w, h) for _, w, h, _, _ in p}) > 1:
        return None
    rank = lambda e: (RANK.index(e[3]) if e[3] in RANK else 0, e[4])
    return max(p, key=rank)[0]


def read_next_gray(path):
    """The first page of an uncompressed gray TIFF with 1, 2 or 4 bits a
    sample, alpha in a plane of its own (PlanarConfiguration 2): old NeXT
    images that neither ImageMagick nor PIL read. None for other files."""
    with open(path, "rb") as f:
        d = f.read()
    e = {b"II": "<", b"MM": ">"}.get(d[:2])
    if e is None:
        return None
    ifd = struct.unpack(e + "I", d[4:8])[0]
    tags = {}
    for i in range(struct.unpack(e + "H", d[ifd:ifd + 2])[0]):
        tag, typ, count, at = struct.unpack(e + "HHI4s", d[ifd + 2 + 12 * i:ifd + 14 + 12 * i])
        fmt, size = {3: ("H", 2), 4: ("I", 4)}.get(typ, ("B", 1))
        raw = at if size * count <= 4 else d[struct.unpack(e + "I", at)[0]:][:size * count]
        tags[tag] = struct.unpack(e + fmt * count, raw[:size * count])
    w, h = tags[256][0], tags[257][0]
    bps, spp = tags.get(258, (1,))[0], tags.get(277, (1,))[0]
    if (tags.get(259, (1,))[0] != 1 or tags.get(262, (1,))[0] not in (0, 1)
            or bps not in (1, 2, 4) or spp > 2 or len(tags[273]) != spp
            or (spp == 2 and tags.get(284, (1,))[0] != 2)):
        return None
    white_is_zero = tags[262][0] == 0
    row = (w * bps + 7) // 8
    top = (1 << bps) - 1

    def plane(n):
        start = tags[273][n]
        out = []
        for y in range(h):
            line = d[start + y * row:start + (y + 1) * row]
            for x in range(w):
                bit = x * bps
                out.append((line[bit // 8] >> (8 - bps - bit % 8)) & top)
        return [v * 255 // top for v in out]

    gray = plane(0)
    if white_is_zero:
        gray = [255 - v for v in gray]
    alpha = plane(1) if spp == 2 else [255] * (w * h)
    im = Image.new("RGBA", (w, h))
    # NeXT alpha is premultiplied (associated)
    im.putdata([(0, 0, 0, 0) if a == 0 else ((g * 255 // a,) * 3 + (a,))
                for g, a in zip(gray, alpha)])
    return im


def page_png(path, index, tmp):
    """The page as RGBA (through ImageMagick: PIL can't read every TIFF)."""
    png = os.path.join(tmp, "in.png")
    try:
        subprocess.run(["convert", f"{path}[{index}]", "png32:" + png], check=True,
                       stderr=subprocess.DEVNULL)
    except subprocess.CalledProcessError:
        im = read_next_gray(path) if index == 0 else None
        if im is None:
            raise
        im.save(png)
    return Image.open(png).convert("RGBA"), png


def upscale(waifu2x, png, noise, tmp):
    out = os.path.join(tmp, "out.png")
    models = os.path.join(os.path.dirname(os.path.abspath(waifu2x)), "models-cunet")
    subprocess.run([waifu2x, "-i", png, "-o", out, "-s", "2", "-n", str(noise), "-m", models],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return Image.open(out).convert("RGBA")


def write_tiff(pages, dest):
    if os.path.islink(dest):
        os.unlink(dest)
    with TiffImagePlugin.AppendingTiffWriter(dest, new=True) as tf:
        for im, dpi in pages:
            im.save(tf, format="TIFF", dpi=(dpi, dpi), compression="tiff_lzw")
            tf.newFrame()


def main():
    waifu2x, root = sys.argv[1:3]
    entries = load_list(os.path.join(HERE, "images.list"))
    if len(sys.argv) > 3:
        wanted = set(sys.argv[3:])
        entries = [e for e in entries if e[0] in wanted]
    for rel, noise in entries:
        path = os.path.join(root, rel)
        if os.path.islink(path):
            print(f"{rel}: skipped (a link: its target is done)", flush=True)
            continue
        index = one_x_page(path)
        if index is None:
            print(f"{rel}: skipped (pages of different sizes)", flush=True)
            continue
        with tempfile.TemporaryDirectory() as tmp:
            try:
                one, png = page_png(path, index, tmp)
                two = upscale(waifu2x, png, noise, tmp)
            except (subprocess.CalledProcessError, OSError) as e:
                print(f"{rel}: skipped ({e})", flush=True)
                continue
            if two.size != (2 * one.width, 2 * one.height):
                sys.exit(f"{rel}: waifu2x gave {two.size}")
            # fully transparent pixels stay so (no halo from the model)
            alpha = two.getchannel("A").point(lambda a: 0 if a < 8 else a)
            two.putalpha(alpha)
            write_tiff([(one, 72), (two, 144)], path)
        print(f"{rel}: {one.width}x{one.height} + {two.width}x{two.height}", flush=True)


if __name__ == "__main__":
    main()
