#!/usr/bin/env python3
"""Draws the panels of the boot screens into data/ (in the manner of a NeXT
computer's start, with our own mark):
  panel-testing.ppm   "Testing system..."    (GRUB's picture)
  panel-loading.ppm   "Loading from disk..." (from the display driver on)
  panel-progress.ppm  the NEXTSPACE panel with an empty progress bar
  panel-shutdown.ppm  "Shutting down..."     (when the computer stops)
  bar.txt             the bar in panel-progress: x y width height
(and *.png, the panels and whole 1600x768 screens to look at; not
installed).  From SpacePanel.tiff of Login.app and NEXTSPACE.tiff and
HDD.fs.tiff of Workspace.app; needs python3-pil and the URW fonts
(fonts-urw-base35).  The data/ files are in git: run it after a change."""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

W, H = 1600, 768
BG = (170, 170, 170)          # the light gray of the screen
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(HERE, "data")
FONT = "/usr/share/fonts/opentype/urw-base35/NimbusSans-Regular.otf"
os.makedirs(OUT, exist_ok=True)


def mark(size):
    """Our mark: a cube seen square-on from above (not tilted, no letters),
    dark faces, a small star on its front."""
    s = 4                      # drawn 4 times larger, then reduced
    n = size * s
    im = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    cx, top, r = n / 2, n * 0.06, n * 0.44
    h = r * 0.58               # the height of the top face's half
    t = (cx, top); l = (cx - r, top + h); rr = (cx + r, top + h); c = (cx, top + 2 * h)
    bl = (cx - r, l[1] + r * 1.05); br = (cx + r, rr[1] + r * 1.05); bc = (cx, c[1] + r * 1.05)
    d.polygon([t, rr, c, l], fill=(92, 92, 96, 255))           # top
    d.polygon([l, c, bc, bl], fill=(28, 28, 30, 255))          # left
    d.polygon([c, rr, br, bc], fill=(52, 52, 56, 255))         # right
    edge = (200, 200, 205, 255)
    for a, b in [(t, rr), (rr, c), (c, l), (l, t), (c, bc)]:
        d.line([a, b], fill=edge, width=s)
    # the star, on the right face
    sx, sy, sr = (c[0] + rr[0]) / 2, (c[1] + br[1]) / 2 + r * 0.08, r * 0.30
    pts = []
    for i in range(8):
        import math
        a = math.pi / 4 * i - math.pi / 2
        k = sr if i % 2 == 0 else sr * 0.28
        pts.append((sx + k * math.cos(a), sy + k * math.sin(a)))
    d.polygon(pts, fill=(245, 245, 250, 255))
    return im.resize((size, size), Image.LANCZOS)


def bevel_panel(w, h):
    """A light gray panel with a raised edge and a groove inside."""
    p = Image.new("RGBA", (w, h), (205, 205, 205, 255))
    d = ImageDraw.Draw(p)
    d.line([(0, 0), (w - 1, 0)], fill=(255, 255, 255)); d.line([(0, 0), (0, h - 1)], fill=(255, 255, 255))
    d.line([(1, 1), (w - 2, 1)], fill=(235, 235, 235)); d.line([(1, 1), (1, h - 2)], fill=(235, 235, 235))
    d.line([(0, h - 1), (w - 1, h - 1)], fill=(60, 60, 60)); d.line([(w - 1, 0), (w - 1, h - 1)], fill=(60, 60, 60))
    d.line([(1, h - 2), (w - 2, h - 2)], fill=(120, 120, 120)); d.line([(w - 2, 1), (w - 2, h - 2)], fill=(120, 120, 120))
    m = 9   # the groove
    d.rectangle([m, m, w - 1 - m, h - 1 - m], outline=(150, 150, 150))
    d.rectangle([m + 1, m + 1, w - m, h - m], outline=(240, 240, 240))
    return p


def message_panel(lines, icon):
    w, h = 420, 150
    p = bevel_panel(w, h)
    p.alpha_composite(mark(104), (22, (h - 104) // 2 - 2))
    ic = Image.open(os.path.join(ROOT, "Applications/Workspace/Resources", icon)).convert("RGBA").resize((64, 64), Image.LANCZOS)
    p.alpha_composite(ic, (w - 64 - 34, (h - 64) // 2))
    d = ImageDraw.Draw(p)
    f = ImageFont.truetype(FONT, 19)
    lh = 22
    y = (h - lh * len(lines)) // 2
    for line in lines:
        d.text((178, y), line, font=f, fill=(20, 20, 20))
        y += lh
    return p


def progress_panel():
    p = Image.open(os.path.join(ROOT, "Applications/Login/Resources/SpacePanel.tiff")).convert("RGBA")
    w, h = p.size  # 462 x 260
    d = ImageDraw.Draw(p)
    # the middle band (between the two lines of the panel, about 88..168):
    # the bar, sunken
    bx, by, bw, bh = 56, 116, w - 112, 14
    d.rectangle([bx - 1, by - 1, bx + bw, by + bh], outline=(70, 70, 70))
    d.line([(bx - 1, by + bh + 1), (bx + bw + 1, by + bh + 1)], fill=(220, 220, 220))
    d.line([(bx + bw + 1, by - 1), (bx + bw + 1, by + bh + 1)], fill=(220, 220, 220))
    d.rectangle([bx, by, bx + bw - 1, by + bh - 1], fill=(150, 150, 150))
    f = ImageFont.truetype(FONT, 15)
    t = "Starting system"
    tw = d.textlength(t, font=f)
    d.text(((w - tw) / 2, by + bh + 10), t, font=f, fill=(25, 25, 25))
    p.alpha_composite(mark(64), ((w - 64) // 2, 182))
    return p, (bx, by, bw, bh)


def screen(panel):
    s = Image.new("RGBA", (W, H), BG + (255,))
    x, y = (W - panel.width) // 2, (H - panel.height) // 2
    s.alpha_composite(panel, (x, y))
    return s.convert("RGB"), (x, y)


t = message_panel(["Testing", "system..."], "NEXTSPACE.tiff")
l = message_panel(["Loading", "from", "disk..."], "HDD.fs.tiff")
sd = message_panel(["Shutting", "down..."], "NEXTSPACE.tiff")
p, bar = progress_panel()
for name, panel in [("testing", t), ("loading", l), ("progress", p), ("shutdown", sd)]:
    panel.save(os.path.join(OUT, "panel-%s.png" % name))
    img, pos = screen(panel)
    img.save(os.path.join(OUT, "%s.png" % name))
with open(os.path.join(OUT, "bar.txt"), "w") as f:
    # the bar in the progress panel: x y width height
    f.write("%d %d %d %d\n" % bar)
for name in ("loading", "progress", "testing", "shutdown"):
    # the splash program reads binary PPM, flat on the gray
    q = Image.open(os.path.join(OUT, "panel-%s.png" % name)).convert("RGBA")
    g = Image.new("RGBA", q.size, BG + (255,)); g.alpha_composite(q)
    g.convert("RGB").save(os.path.join(OUT, "panel-%s.ppm" % name))
print("done", open(os.path.join(OUT, "bar.txt")).read().strip())
