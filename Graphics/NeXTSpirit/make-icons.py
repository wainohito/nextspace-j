#!/usr/bin/python3
#
# Build NEXTSPACE icons (TIFF with 1x and 2x pages) from the NeXTSpirit
# icon sets by Gaël Élégoët (Galgot). See README.md in this directory.
#
# Usage: make-icons.py <png-dir> <heritage-48-dir> <nextspace-source-root>
#
#   <png-dir>          1024x1024 PNGs extracted from the NeXTSpirit RETINA
#                      .icns files, named after the .icns (without -RETINA)
#   <heritage-48-dir>  the author's 48x48 TIFFs (NextSpiritForGnustep, also
#                      in gnustep/themes Heritage_Artwork)
#   <nextspace-source-root>  files listed in icons.map are written there
#
# Each TIFF gets two pages: the original size of the icon at 72 dpi and
# twice that size at 144 dpi. GNUstep (NSImage) chooses the page by the
# screen resolution (GSScaleFactor); Workspace's window manager uses the
# largest page at a scale factor above 1.
#
# The author's 48x48 versions are darker than the hi-res originals (tuned
# for the GNUstep "Heritage" theme). Pages made from the hi-res originals
# get the same tone (gamma, per icon in icons.map) so 1x and 2x match.

import os
import subprocess
import sys

from PIL import Image, ImageFilter, TiffImagePlugin

HERE = os.path.dirname(os.path.abspath(__file__))


def load_map(path):
    entries = []
    with open(path) as f:
        for line in f:
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            dest, source, heritage, gamma = line.split()
            entries.append((dest, source, None if heritage == "-" else heritage, float(gamma)))
    return entries


def tone(im, gamma):
    if gamma == 1.0:
        return im
    lut = [round(255 * (i / 255) ** gamma) for i in range(256)]
    r, g, b, a = im.split()
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def fit(src, w, h):
    """The square icon scaled into w x h (centered), with a light sharpening."""
    side = min(w, h)
    im = src.resize((side, side), Image.LANCZOS)
    im = im.filter(ImageFilter.UnsharpMask(radius=0.6, percent=60, threshold=2))
    if (side, side) != (w, h):
        canvas = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        canvas.paste(im, ((w - side) // 2, (h - side) // 2))
        im = canvas
    return im


def write_tiff(pages, dest):
    """One page per (image, dpi), each with its own resolution."""
    # some icons are symlinks to a generic one (common_Folder.tiff): each
    # gets its own file
    if os.path.islink(dest):
        os.unlink(dest)
    with open(dest, "w+b") as f:
        with TiffImagePlugin.AppendingTiffWriter(f) as tf:
            for im, dpi in pages:
                im.convert("RGBA").save(tf, format="TIFF", dpi=(dpi, dpi),
                                        compression="tiff_lzw")
                tf.newFrame()


def main():
    png_dir, heritage_dir, root = sys.argv[1:4]
    for dest, source, heritage, gamma in load_map(os.path.join(HERE, "icons.map")):
        path = os.path.join(root, dest)
        # the size of the icon it replaces (first page; PIL can't read 2-bit pages)
        # (identify may exit with 1 on warnings about private tags)
        w, h = map(int, subprocess.run(["identify", "-format", "%w %h", path + "[0]"],
                                       capture_output=True, text=True).stdout.split())
        src = tone(Image.open(os.path.join(png_dir, source + ".png")).convert("RGBA"), gamma)
        if heritage and (w, h) == (48, 48):
            one = Image.open(os.path.join(heritage_dir, heritage)).convert("RGBA")
        else:
            one = fit(src, w, h)
        two = fit(src, 2 * w, 2 * h)
        write_tiff([(one, 72), (two, 144)], path)
        print(f"{dest}: {w}x{h} + {2 * w}x{2 * h} <- {source}" + (f" (1x: {heritage})" if heritage and (w, h) == (48, 48) else ""))


if __name__ == "__main__":
    main()
