#!/usr/bin/env python3
# Facets' icons, drawn in the manner of the NeXTSpirit icons (Galgot) that
# NEXTSPACE-J uses: soft gradients, black outlines, a shadow to the bottom
# right, the same tone (gamma) and a 1x and a 2x page.
#
#   Facets.tiff     a worksheet as a cube: its three dimensions are the
#                   faces, each a grid of cells; in front, a category tile
#   FacetsDoc.tiff  a page with a folded corner and the cube on it
#
# Usage: make-facets-icons.py <facets-source-dir>
# (no pictures are needed: everything is drawn here; the drawing helpers
# are Mail's, Applications/Extra/Mail/Icons/make-mail-icons.py)

import os
import sys

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "Mail", "Icons"))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "..", "Graphics", "NeXTSpirit"))
from importlib import import_module  # noqa: E402

mail = import_module("make-mail-icons")
S, canvas, shadow, fill, polymask = mail.S, mail.canvas, mail.shadow, mail.fill, mail.polymask
tone, fit, write_tiff, GAMMA = mail.tone, mail.fit, mail.write_tiff, mail.GAMMA

INK = (20, 20, 24, 255)
GRID = (96, 96, 104, 255)
HEAD = ((206, 214, 230, 255), (170, 182, 204, 255))     # the names (Facets' header colour)
SEL = ((196, 214, 244, 255), (150, 178, 226, 255))      # selected cells
TYPED = (30, 64, 150, 255)                               # typed numbers are blue in Facets


def lerp(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def at(quad, u, v):
    """The point (u, v) in 0..1 of a quad (p00, p10, p11, p01)."""
    p00, p10, p11, p01 = quad
    return lerp(lerp(p00, p10, u), lerp(p01, p11, u), v)


# the grid lines of a face: a narrow first row and column (the names),
# then three cells
LINES = [0.0, 0.25, 0.5, 0.75, 1.0]
N = len(LINES) - 1


def cell(quad, i, j):
    """Cell (column i, row j) of the grid on the quad."""
    u0, u1, v0, v1 = LINES[i], LINES[i + 1], LINES[j], LINES[j + 1]
    return [at(quad, u0, v0), at(quad, u1, v0), at(quad, u1, v1), at(quad, u0, v1)]


def face(im, quad, colours, special=None, marks=()):
    """A face: its gradient, special cells (a dict (i, j) -> colours), the
    grid, a short bar in some cells (the figures)."""
    im = fill(im, polymask(quad), colours[0], colours[1], 45)
    for (i, j), c in (special or {}).items():
        im = fill(im, polymask(cell(quad, i, j)), c[0], c[1], 45)
    d = ImageDraw.Draw(im)
    for k in LINES[1:-1]:
        d.line([at(quad, k, 0), at(quad, k, 1)], fill=GRID, width=3)
        d.line([at(quad, 0, k), at(quad, 1, k)], fill=GRID, width=3)
    for (i, j) in marks:
        # a figure: a short thick line on the right of the cell
        u0, u1, v0, v1 = LINES[i], LINES[i + 1], LINES[j], LINES[j + 1]
        a = at(quad, u0 + (u1 - u0) * 0.35, v0 + (v1 - v0) * 0.55)
        b = at(quad, u0 + (u1 - u0) * 0.85, v0 + (v1 - v0) * 0.55)
        d.line([a, b], fill=TYPED, width=8)
    d.line(list(quad) + [quad[0]], fill=INK, width=6, joint="curve")
    return im


def cube(size=1.0, dx=0, dy=0):
    """The cube on a new canvas: top, left (front) and right faces."""
    def p(x, y):
        return (dx + 256 + (x - 256) * size, dy + 256 + (y - 256) * size)
    T, L, R, B = p(256, 40), p(52, 142), p(460, 142), p(256, 244)
    L2, B2, R2 = p(52, 372), p(256, 474), p(460, 372)
    im = canvas()
    # the top: the column names of the worksheet
    im = face(im, (L, T, R, B), ((255, 255, 255, 255), (214, 214, 210, 255)),
              special={(0, j): HEAD for j in range(N)})
    # the right: a darker face (the pages behind)
    im = face(im, (B, R, R2, B2), ((178, 178, 184, 255), (118, 118, 126, 255)),
              special={(i, 0): ((150, 160, 182, 255), (120, 130, 152, 255)) for i in range(N)})
    # the left (in front): row names, figures, a selected cell
    im = face(im, (L, B, B2, L2), ((250, 250, 250, 255), (198, 198, 196, 255)),
              special=dict([((0, j), HEAD) for j in range(N)] + [((i, 0), HEAD) for i in range(N)]
                           + [((2, 2), SEL)]),
              marks=[(i, j) for i in range(1, N) for j in range(1, N)])
    # a light edge along the top
    d = ImageDraw.Draw(im)
    d.line([L, T, R], fill=(255, 255, 255, 160), width=2)
    return im


def tile(w, h):
    """A category tile as Facets draws them: grey, raised, a bold name."""
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    im = fill(im, polymask([(0, 0), (w - 1, 0), (w - 1, h - 1), (0, h - 1)], (w, h)),
              (222, 222, 222, 255), (168, 168, 168, 255), 90)
    d = ImageDraw.Draw(im)
    b = 6
    d.rectangle([0, 0, w - 1, b - 1], fill=(255, 255, 255, 255))
    d.rectangle([0, 0, b - 1, h - 1], fill=(255, 255, 255, 255))
    d.rectangle([0, h - b, w - 1, h - 1], fill=(70, 70, 76, 255))
    d.rectangle([w - b, 0, w - 1, h - 1], fill=(70, 70, 76, 255))
    d.rectangle([0, 0, w - 1, h - 1], outline=INK, width=4)
    # the name: two thick dark bars
    d.rectangle([w * 0.16, h * 0.36, w * 0.56, h * 0.64], fill=(28, 28, 32, 255))
    d.rectangle([w * 0.62, h * 0.36, w * 0.82, h * 0.64], fill=(28, 28, 32, 255))
    return im


def app_icon():
    """The cube and, in front of it, a pencil (formulas are written)."""
    im = shadow(cube(0.94, -16, -14), 12, 14, 10, 0.5)
    p = shadow(mail.pencil(), 6, 8, 5, 0.45)
    p = p.rotate(35, resample=Image.BICUBIC, expand=True)
    p = p.resize((int(p.width * 0.72), int(p.height * 0.72)), Image.LANCZOS)
    layer = canvas()
    layer.paste(p, (196, 300), p)
    return Image.alpha_composite(im, layer)


def page():
    im = canvas()
    pts = [(96, 24), (336, 24), (416, 104), (416, 488), (96, 488)]
    im = fill(im, polymask(pts), (255, 255, 255, 255), (212, 212, 206, 255), 45)
    d = ImageDraw.Draw(im)
    d.polygon([(336, 24), (336, 104), (416, 104)], fill=(196, 196, 190, 255), outline=(50, 50, 50, 255))
    d.line(pts + [pts[0]], fill=(40, 40, 40, 255), width=5)
    return shadow(im, 10, 12, 9, 0.45)


def doc_icon():
    im = page()
    c = cube(0.64, 0, 40)
    return Image.alpha_composite(im, shadow(c, 6, 8, 6, 0.4))


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "..")
    for name, im in [("Facets", app_icon()), ("FacetsDoc", doc_icon())]:
        im = tone(im, GAMMA)
        dest = os.path.join(out, name + ".tiff")
        write_tiff([(fit(im, 48, 48), 72), (fit(im, 96, 96), 144)], dest)
        im.save(os.path.join(out, "Icons", name + "-512.png")) if os.environ.get("KEEP_PNG") else None
        print(dest)


if __name__ == "__main__":
    main()
