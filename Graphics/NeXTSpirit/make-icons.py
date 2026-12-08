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
            fields = line.split()
            dest, source, heritage, gamma = fields[:4]
            # optional: the size the icon is drawn at (1x) when it fills its
            # whole canvas but should leave a margin like the one it replaces
            content = int(fields[4]) if len(fields) > 4 else None
            entries.append((dest, source, None if heritage == "-" else heritage, float(gamma),
                            content))
    return entries


def tone(im, gamma):
    if gamma == 1.0:
        return im
    lut = [round(255 * (i / 255) ** gamma) for i in range(256)]
    r, g, b, a = im.split()
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def fit(src, w, h, side=None):
    """The square icon scaled to side (default: into w x h), centered in
    w x h, with a light sharpening."""
    side = side or min(w, h)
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
    for dest, source, heritage, gamma, content in load_map(os.path.join(HERE, "icons.map")):
        path = os.path.join(root, dest)
        # the size of the icon it replaces (first page; PIL can't read 2-bit pages)
        # (identify may exit with 1 on warnings about private tags)
        w, h = map(int, subprocess.run(["identify", "-format", "%w %h", path + "[0]"],
                                       capture_output=True, text=True).stdout.split())
        # "Name@degrees": the icon turned clockwise (frames of an animation)
        source, _, angle = source.partition("@")
        src = tone(Image.open(os.path.join(png_dir, source + ".png")).convert("RGBA"), gamma)
        if angle and content:
            # on a larger canvas, so that the corners are not cut off
            side = content + 4
            canvas = Image.new("RGBA", [round(n * side / content) for n in src.size], (0, 0, 0, 0))
            canvas.paste(src, ((canvas.width - src.width) // 2, (canvas.height - src.height) // 2))
            src = canvas.rotate(-float(angle), resample=Image.BICUBIC)
            content = side
        if heritage and (w, h) == (48, 48):
            one = Image.open(os.path.join(heritage_dir, heritage)).convert("RGBA")
        else:
            one = fit(src, w, h, content)
        two = fit(src, 2 * w, 2 * h, content and 2 * content)
        write_tiff([(one, 72), (two, 144)], path)
        print(f"{dest}: {w}x{h} + {2 * w}x{2 * h} <- {source}" + (f" (1x: {heritage})" if heritage and (w, h) == (48, 48) else ""))


if __name__ == "__main__":
    main()
