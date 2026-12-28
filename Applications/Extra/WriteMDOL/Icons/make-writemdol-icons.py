#!/usr/bin/env python3
# WriteMDOL's icons, drawn in the manner of the NeXTSpirit icons with the
# helpers of Mail's and Facets' scripts:
#
#   WriteMDOL.tiff     a sheet with an outline (a heading, its items
#                      indented) and a pencil that writes on it
#   WriteMDOLDoc.tiff  a page with a folded corner and the outline on it
#
# Usage: make-writemdol-icons.py <source-dir>

import os
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "Facets", "Icons"))
from importlib import import_module  # noqa: E402

facets = import_module("make-facets-icons")
mail = facets.mail
canvas, shadow, fill, polymask = facets.canvas, facets.shadow, facets.fill, facets.polymask

INK = (24, 24, 30, 255)
LINE = (120, 122, 132, 255)
MARK = (30, 64, 150, 255)


def outline(im, x, y, w, k=1.0):
    """A heading (a # and a thick bar), then items, two of them deeper."""
    d = ImageDraw.Draw(im)

    def bar(x0, y0, x1, h, c):
        d.rectangle([x0, y0, x1, y0 + h * k], fill=c)

    # the # of Markdown
    s = 58 * k
    for t in (0.3, 0.7):
        d.line([(x + s * t + 5 * k, y), (x + s * t - 5 * k, y + s)], fill=MARK, width=int(10 * k))
        d.line([(x, y + s * t), (x + s, y + s * t)], fill=MARK, width=int(10 * k))
    bar(x + 80 * k, y + 16 * k, x + w * 0.86, 26, INK)
    rows = [(0, 0.80), (1, 0.92), (1, 0.70), (0, 0.88), (1, 0.62)]
    yy = y + 96 * k
    for deep, end in rows:
        xx = x + 6 * k + deep * 50 * k
        d.ellipse([xx, yy, xx + 20 * k, yy + 20 * k], fill=MARK if not deep else LINE)
        bar(xx + 36 * k, yy + 4 * k, x + w * end, 13, LINE)
        yy += 54 * k
    return im


def sheet():
    im = canvas()
    pts = [(70, 34), (410, 34), (410, 470), (70, 470)]
    im = fill(im, polymask(pts), (255, 255, 255, 255), (208, 208, 202, 255), 45)
    d = ImageDraw.Draw(im)
    d.line(pts + [pts[0]], fill=(20, 20, 24, 255), width=6)
    return outline(im, 104, 78, 290)


def app_icon():
    im = shadow(sheet(), 12, 14, 10, 0.5)
    p = shadow(mail.pencil(), 6, 8, 5, 0.45)
    p = p.rotate(35, resample=Image.BICUBIC, expand=True)
    p = p.resize((int(p.width * 0.8), int(p.height * 0.8)), Image.LANCZOS)
    layer = canvas()
    layer.paste(p, (190, 280), p)
    return Image.alpha_composite(im, layer)


def doc_icon():
    im = canvas()
    return Image.alpha_composite(facets.page(), outline(im, 130, 130, 260, 0.85))


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..")
    for name, im in [("WriteMDOL", app_icon()), ("WriteMDOLDoc", doc_icon())]:
        im = facets.tone(im, facets.GAMMA)
        dest = os.path.join(out, name + ".tiff")
        facets.write_tiff([(facets.fit(im, 48, 48), 72), (facets.fit(im, 96, 96), 144)], dest)
        print(dest)


if __name__ == "__main__":
    main()
