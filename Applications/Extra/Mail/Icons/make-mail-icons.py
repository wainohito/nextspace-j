#!/usr/bin/env python3
# Mail's icons from NeXTSpirit (Galgot): the app icon (Mail, with the
# addresses and the stamp redrawn) and the buttons of the mailbox window
# (Recycler, FileManager, the envelope of Mail, with arrows, a pencil, a
# magnifying glass and a paper clip drawn here in the same manner).
#
# Usage: make-mail-icons.py <png-dir> <mail-source-dir>
#   <png-dir>  the 512x512 PNGs of NeXTSpirit (see
#              Graphics/NeXTSpirit/README.md), named after the .icns
#   writes Mail.tiff and Images/*.tiff into <mail-source-dir>

import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "..", "Graphics", "NeXTSpirit"))
from importlib import import_module  # noqa: E402

nsmake = import_module("make-icons")
tone, fit, write_tiff = nsmake.tone, nsmake.fit, nsmake.write_tiff

S = 512
GAMMA = 1.3   # as the other NeXTSpirit icons (icons.map)

FONTS = ["/usr/share/fonts/truetype/noto/", "/usr/share/fonts/opentype/noto/",
         "/usr/share/fonts/truetype/dejavu/"]


def font(names, size):
    for d in FONTS:
        for n in names:
            p = os.path.join(d, n)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def canvas():
    return Image.new("RGBA", (S, S), (0, 0, 0, 0))


def over(dst, src, xy=(0, 0)):
    layer = canvas() if dst.size == (S, S) else Image.new("RGBA", dst.size, (0, 0, 0, 0))
    layer.paste(src, xy, src)
    return Image.alpha_composite(dst, layer)


def shadow(im, dx=10, dy=12, blur=9, opacity=0.5):
    """im with a soft shadow to the bottom right."""
    a = im.split()[3].point(lambda v: int(v * opacity))
    sh = Image.new("RGBA", im.size, (0, 0, 0, 0))
    sh.putalpha(a)
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    out = Image.new("RGBA", im.size, (0, 0, 0, 0))
    out.paste(sh, (dx, dy), sh)
    return Image.alpha_composite(out, im)


def gradient(size, top, bottom, angle=90):
    """A linear gradient: angle 90 from top to bottom, 0 from left to right,
    45 from the top left to the bottom right."""
    w, h = size
    g = Image.new("RGBA", size)
    px = g.load()
    ca, sa = math.cos(math.radians(angle)), math.sin(math.radians(angle))
    span = abs(w * ca) + abs(h * sa) or 1
    for y in range(h):
        for x in range(w):
            t = ((x - (w if ca < 0 else 0)) * ca + (y - (h if sa < 0 else 0)) * sa) / span
            t = min(1.0, max(0.0, t))
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(4))
    return g


def fill(dst, mask, top, bottom, angle=90):
    g = gradient(dst.size, top, bottom, angle)
    layer = Image.new("RGBA", dst.size, (0, 0, 0, 0))
    layer.paste(g, (0, 0), mask)
    return Image.alpha_composite(dst, layer)


def polymask(points, size=(S, S)):
    m = Image.new("L", size, 0)
    if points:
        ImageDraw.Draw(m).polygon(points, fill=255)
    return m


# --- the envelope --------------------------------------------------------

def interpolate_rows(im, box):
    """Paints box with, on each row, a blend from the pixels left of it to
    those right of it (takes the writing away, keeps the shading)."""
    x0, y0, x1, y1 = box
    px = im.load()
    for y in range(y0, y1):
        left = [px[x0 - k, y] for k in range(1, 4)]
        right = [px[x1 + k, y] for k in range(0, 3)]
        lc = [sum(c[i] for c in left) / 3 for i in range(4)]
        rc = [sum(c[i] for c in right) / 3 for i in range(4)]
        for x in range(x0, x1):
            t = (x - x0) / max(1, x1 - x0)
            px[x, y] = tuple(int(lc[i] + (rc[i] - lc[i]) * t) for i in range(4))


def stamp(w, h):
    """An original stamp: a mountain under the sun, perforated."""
    st = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(st)
    d.rectangle([0, 0, w - 1, h - 1], fill=(250, 248, 240, 255))
    r = 2.6
    step = 7
    for x in range(int(step / 2), w, step):
        d.ellipse([x - r, -r, x + r, r], fill=(0, 0, 0, 0))
        d.ellipse([x - r, h - 1 - r, x + r, h - 1 + r], fill=(0, 0, 0, 0))
    for y in range(int(step / 2), h, step):
        d.ellipse([-r, y - r, r, y + r], fill=(0, 0, 0, 0))
        d.ellipse([w - 1 - r, y - r, w - 1 + r, y + r], fill=(0, 0, 0, 0))
    pic = (6, 6, w - 7, h - 16)
    sky = gradient((pic[2] - pic[0], pic[3] - pic[1]), (70, 120, 190, 255), (240, 200, 150, 255))
    st.paste(sky, pic[:2])
    d.ellipse([pic[2] - 22, pic[1] + 6, pic[2] - 8, pic[1] + 20], fill=(255, 230, 120, 255))
    d.polygon([(pic[0], pic[3]), (pic[0] + 18, pic[1] + 22), (pic[0] + 28, pic[1] + 30),
               (pic[0] + 40, pic[1] + 16), (pic[2], pic[3] - 12), (pic[2], pic[3])],
              fill=(70, 80, 110, 255))
    d.polygon([(pic[0] + 34, pic[1] + 22), (pic[0] + 40, pic[1] + 16), (pic[0] + 46, pic[1] + 22),
               (pic[0] + 40, pic[1] + 21)], fill=(245, 245, 250, 255))
    d.rectangle([pic[0], pic[3] - 8, pic[2], pic[3]], fill=(40, 100, 60, 255))
    d.rectangle(pic, outline=(60, 50, 50, 255))
    d.text((pic[0] + 2, pic[3] + 1), "80", font=font(["NotoSans-Bold.ttf", "DejaVuSans-Bold.ttf"], 10),
           fill=(150, 30, 30, 255))
    return st


def envelope(src):
    """Mail's icon with the addresses and the stamp redrawn."""
    im = src.copy()
    for box in [(18, 220, 202, 290), (106, 316, 340, 420), (386, 226, 448, 308)]:
        interpolate_rows(im, box)
    d = ImageDraw.Draw(im)
    sans = font(["NotoSans-Regular.ttf", "DejaVuSans.ttf"], 19)
    for i, line in enumerate(["NEXTSPACE-J", "Mail Room", "Tokyo, Japan"]):
        d.text((22, 226 + i * 21), line, font=sans, fill=(110, 92, 122, 255))
    serif = font(["NotoSerif-Regular.ttf", "DejaVuSerif.ttf"], 31)
    for i, line in enumerate(["Jane Doe", "12 Elm Street", "Springfield, 01234"]):
        d.text((114, 318 + i * 34), line, font=serif, fill=(28, 26, 32, 255))
    st = shadow(stamp(56, 72).rotate(4, resample=Image.BICUBIC, expand=True), 2, 3, 2, 0.4)
    im = over(im, st, (388, 228))
    # the postmark: a ring and waves over the stamp's left edge
    pm = Image.new("RGBA", im.size, (0, 0, 0, 0))
    p = ImageDraw.Draw(pm)
    p.ellipse([352, 238, 402, 288], outline=(40, 40, 50, 150), width=3)
    for k in range(3):
        y = 250 + k * 12
        pts = [(398 + t, y + 4 * math.sin(t / 6)) for t in range(0, 44, 2)]
        p.line(pts, fill=(40, 40, 50, 150), width=3)
    return Image.alpha_composite(im, pm)


# --- arrows --------------------------------------------------------------

BLACK = ((80, 80, 86, 255), (0, 0, 0, 255))
RED = ((240, 70, 50, 255), (140, 10, 10, 255))


def straight_arrow(x0, y0, x1, y1, width, colors=BLACK):
    dx, dy = x1 - x0, y1 - y0
    n = math.hypot(dx, dy)
    ux, uy = dx / n, dy / n
    nx, ny = -uy, ux
    head, hw, sw = width * 1.9, width * 1.6, width / 2
    bx, by = x1 - ux * head, y1 - uy * head
    pts = [(x0 + nx * sw, y0 + ny * sw), (bx + nx * sw, by + ny * sw), (bx + nx * hw, by + ny * hw),
           (x1, y1), (bx - nx * hw, by - ny * hw), (bx - nx * sw, by - ny * sw), (x0 - nx * sw, y0 - ny * sw)]
    return solid(pts, colors)


def bent_arrow(cx, cy, r, width, left=True):
    """From below, up and over: the head points left (reply) or right."""
    s = -1 if left else 1
    pts_out, pts_in = [], []
    for k in range(0, 91, 5):
        a = math.radians(k)
        pts_out.append((cx - s * (r + width / 2) * math.cos(a), cy - (r + width / 2) * math.sin(a)))
        pts_in.append((cx - s * (r - width / 2) * math.cos(a), cy - (r - width / 2) * math.sin(a)))
    # shaft from the bottom up to the arc
    bottom = cy + r * 0.9
    ox, ix = pts_out[0][0], pts_in[0][0]
    tipx = cx + s * width * 2.0
    head = [(cx, cy - r - width * 1.6), (tipx, cy - r), (cx, cy - r + width * 1.6)]
    shape = [(ox, bottom)] + pts_out + [head[0], head[1], head[2]] + pts_in[::-1] + [(ix, bottom)]
    return solid(shape, BLACK)


def solid(points, colors):
    m = polymask(points)
    im = fill(canvas(), m, colors[0], colors[1], 45)
    d = ImageDraw.Draw(im)
    d.line(points + [points[0]], fill=(0, 0, 0, 255), width=5, joint="curve")
    # a light edge on the top left
    hl = canvas()
    ImageDraw.Draw(hl).line(points + [points[0]], fill=(255, 255, 255, 120), width=3)
    hl = ImageChops.offset(hl, 3, 3)
    hl.putalpha(ImageChops.multiply(hl.split()[3], m))
    return shadow(Image.alpha_composite(im, hl), 8, 10, 7, 0.45)


# --- drawn things --------------------------------------------------------

def sheet():
    im = canvas()
    pts = [(120, 40), (340, 40), (400, 100), (400, 470), (120, 470)]
    im = fill(im, polymask(pts), (255, 255, 255, 255), (215, 215, 210, 255), 45)
    d = ImageDraw.Draw(im)
    d.polygon([(340, 40), (340, 100), (400, 100)], fill=(200, 200, 195, 255), outline=(60, 60, 60, 255))
    d.line(pts + [pts[0]], fill=(50, 50, 50, 255), width=4)
    for i in range(9):
        y = 140 + i * 34
        d.line([(150, y), (370 - (i % 3) * 40, y)], fill=(90, 90, 100, 255), width=6)
    return shadow(im, 10, 12, 9, 0.45)


def pencil():
    """Along x: the point at 0, the eraser at the end, 52 wide."""
    L, W = 400, 52
    im = Image.new("RGBA", (L, W + 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c = W / 2 + 2
    d.polygon([(0, c), (80, 2), (80, W + 2)], fill=(222, 182, 128, 255))
    d.polygon([(0, c), (26, c - 9), (26, c + 9)], fill=(40, 40, 44, 255))
    stripes = [(255, 226, 110), (240, 186, 30), (196, 136, 12)]
    for i, col in enumerate(stripes):
        d.rectangle([80, 2 + i * W / 3, 330, 2 + (i + 1) * W / 3], fill=col + (255,))
    for i in range(6):
        x = 330 + i * 7
        d.rectangle([x, 2, x + 6, W + 2], fill=(150 + (i % 2) * 70,) * 3 + (255,))
    d.rectangle([372, 2, L - 1, W + 2], fill=(236, 132, 140, 255))
    d.rectangle([372, 2, L - 1, 12], fill=(250, 175, 180, 255))
    d.line([(0, c), (80, 2), (L - 1, 2), (L - 1, W + 2), (80, W + 2), (0, c)], fill=(30, 30, 30, 255), width=3)
    return im


def magnifier():
    im = canvas()
    d = ImageDraw.Draw(im)
    # the handle
    handle = canvas()
    hd = ImageDraw.Draw(handle)
    hd.line([(318, 318), (455, 455)], fill=(15, 15, 18, 255), width=58)
    hd.line([(325, 318), (450, 443)], fill=(90, 90, 98, 255), width=10)
    im = Image.alpha_composite(im, handle)
    ring = polymask([])
    ImageDraw.Draw(ring).ellipse([40, 40, 360, 360], fill=255)
    im = fill(im, ring, (250, 250, 252, 255), (70, 70, 78, 255), 45)
    d = ImageDraw.Draw(im)
    d.ellipse([40, 40, 360, 360], outline=(20, 20, 20, 255), width=5)
    glass = polymask([])
    ImageDraw.Draw(glass).ellipse([78, 78, 322, 322], fill=255)
    im = fill(im, glass, (120, 150, 185, 255), (225, 238, 250, 255), 45)
    d = ImageDraw.Draw(im)
    d.ellipse([78, 78, 322, 322], outline=(40, 40, 46, 255), width=4)
    d.arc([110, 110, 290, 290], 190, 250, fill=(255, 255, 255, 255), width=14)
    return shadow(im, 10, 12, 9, 0.45)


def paperclip():
    im = canvas()
    pts = []
    def arc(cx, cy, r, a0, a1):
        for k in range(21):
            a = math.radians(a0 + (a1 - a0) * k / 20)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    pts.append((300, 360))
    arc(260, 120, 40, 0, -180)       # the top, inner
    pts.append((220, 400))
    arc(280, 400, 60, 180, 0)        # the bottom, outer
    pts.append((340, 100))
    arc(270, 100, 70, 0, -180)       # the top, outer
    pts.append((200, 330))
    for width, col in [(30, (30, 30, 34, 255)), (22, (150, 150, 158, 255)), (8, (240, 240, 245, 255))]:
        layer = canvas()
        ImageDraw.Draw(layer).line(pts, fill=col, width=width, joint="curve")
        if width == 8:
            layer = ImageChops.offset(layer, -3, -3)
        im = Image.alpha_composite(im, layer)
    im = im.rotate(-20, resample=Image.BICUBIC, center=(270, 250))
    return shadow(im, 9, 11, 7, 0.45)


def place(im, size, xy):
    """im (a 512 picture) scaled to size, at xy on a new canvas."""
    c = canvas()
    s = im.resize((size, size), Image.LANCZOS)
    c.paste(s, xy, s)
    return c


def main():
    png_dir, mail_dir = sys.argv[1:3]
    load = lambda n: tone(Image.open(os.path.join(png_dir, n + ".png")).convert("RGBA"), GAMMA)
    env = envelope(load("Mail"))
    recycler, cabinet = load("Recycler-512"), load("FileManager")
    os.makedirs(os.path.join(mail_dir, "Images"), exist_ok=True)
    env_s = lambda size, xy: place(env, size, xy)

    icons = {
        "Delete": recycler,
        "Mailboxes": cabinet,
        "Next": Image.alpha_composite(env_s(340, (86, -10)), straight_arrow(256, 250, 256, 500, 92)),
        "Previous": Image.alpha_composite(env_s(340, (86, 180)), straight_arrow(256, 270, 256, 12, 92)),
        "Compose": compose_pencil(sheet()),
        "Reply": Image.alpha_composite(env_s(360, (140, 150)), bent_arrow(250, 250, 110, 64, True)),
        "ReplyAll": Image.alpha_composite(Image.alpha_composite(env_s(360, (140, 150)), bent_arrow(310, 250, 100, 52, True)),
                                          bent_arrow(210, 270, 100, 52, True)),
        "Forward": Image.alpha_composite(env_s(360, (10, 150)), bent_arrow(260, 250, 110, 64, False)),
        "GetMail": Image.alpha_composite(env_s(380, (66, 150)), straight_arrow(256, 0, 256, 300, 100, RED)),
        "Deliver": Image.alpha_composite(env_s(380, (0, 130)), straight_arrow(250, 290, 500, 40, 90, RED)),
        "Find": magnifier(),
        "Attach": paperclip(),
    }
    for name, im in icons.items():
        dest = os.path.join(mail_dir, "Images", "Mail" + name + ".tiff")
        write_tiff([(fit(im, 48, 48), 72), (fit(im, 96, 96), 144)], dest)
        print(dest)
    # the app icon
    write_tiff([(fit(env, 48, 48), 72), (fit(env, 96, 96), 144)], os.path.join(mail_dir, "Mail.tiff"))
    print(os.path.join(mail_dir, "Mail.tiff"))


def compose_pencil(base):
    p = shadow(pencil(), 6, 8, 5, 0.45)
    p = p.rotate(50, resample=Image.BICUBIC, expand=True)
    c = canvas()
    c.paste(p, (150, 90), p)
    return Image.alpha_composite(base, c)


if __name__ == "__main__":
    main()
