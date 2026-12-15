#!/usr/bin/env python3
"""Bakes the start screen's conveyor at build time, so the app never decodes a photo or makes ASCII at run time.

The prototype (docs/design/flow/terminal-atelier-v3.html, object `sort`, layout b) draws its conveyor in grey every frame and
turns it into Departure Mono glyphs. The app can't do that per frame, so this script renders the same scene in parts, each
shaded with the prototype's pipeline (3 x 3 linear-light regions per cell, tone ramp or line glyph, alpha), and cuts each part
to its own cells. The app moves the parts by whole cells and lets nearer parts hide the cells of farther ones, so every cell
still holds one glyph, as in the prototype:

  ret      the belt's return run (still)
  band     the top run with its cleats: 9 frames, one per column the cleats have moved (they repeat every 27 pt = 9 columns)
  rollers  the idler rollers: 24 frames over a third of a turn (three spokes)
  cards    the four photos, unread and read (the reader's wash), 8 frames
  gantry   the reader's posts and bar (over the cards)
  sweep    the reader's light, one column (over the cards)
  brackets the four corner brackets (over everything; they move out on drag)

No images are written. conv.bin holds, per part and frame, its cells as two uint8 planes: each cell's glyph (an index into
the manifest's glyphs; 0 for none), then its alpha. conv.json holds the geometry, the card labels, each glyph's 11 rows of
font pixels (bit x: column x inked), and per part its rect, frame count, each frame's cell range, its offset in conv.bin,
and, per frame (or one list for all), the rects of cells it hides (pt, box-body coordinates, at rest). The app draws those
glyphs in Paper at run time, at the exact device-pixel size of the window's layout (Conveyor.swift, ConveyorArt).

Each card has its own settings (CARDS; the owner's picks, docs/design/flow/ascii-cards/picked.html): `s`, the strength of
the quality study's row D fixes (docs/research/ascii-quality.md; 0 = the drawing as it was, 1 = row D), and `crop`, where the
card's crop sits down a tall photo (0 top, 1 bottom; none = centred). The bake moves each tone cell's alpha s of the way to
fix C's (ink tracks tone); the cards sheet carries s per frame as `lin`, and the app blends its box filter s of the way to
linear light (fix B). Every other part is drawn as before.

Usage: bake_card.py <photos dir> <DepartureMono-Regular.otf> <out dir>   (the cards: CARDS, from <photos dir> and cards/)
"""
import json
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

GW, GH, GF = 6, 11, 1                      # cell in backing px (the font's own grid), backing px per font px
BW, BH = 1100, 852                         # box body, backing px (2x)
COLS, ROWS = BW // GW, BH // GH
OX, OY = (BW - COLS * GW) >> 1, (BH - ROWS * GH) >> 1       # grid origin, backing px
GX0, GY0 = OX / 2, OY / 2                  # grid origin, pt
CW, CH = GW / 2, GH / 2                    # cell, pt
SXc, SYc = 12 / GW, 12 / GH                # scene samples per pt (6 x 6 per cell)
F = 4                                      # supersampling of the scene, per sample
RAMP_CH, EDGE_CH = ' .-:~+=*coO@', '.,:;\'"`^-_=<>!|/\\()[]'
QL, AL, FIT, NS = 24, .4, .3, 19683
GAIN, E, EDGE, T0 = 1, 1.6, .7, .35         # the conveyor's shading
HERE = os.path.dirname(os.path.abspath(__file__))
# The belt's four photos in order, bright and dark in turn, the file names its label shows, and each card's settings (above).
# A bare name is in <photos dir> (docs/design/assets/photos); cards/ (next to this file) holds the photos credited in
# cards/CREDITS.md, kept out of that folder, which the engine checks run on.
CARDS = [('cards/hiker-ridge', 'img_012.jpg', {}), ('cards/car-road-01', 'img_026.jpg', {'s': .5, 'crop': .8}),
         ('cards/silhouette-sunset-03', 'img_031.jpg', {}), ('cards/ferris-dusk-05', 'img_038.jpg', {'s': .5})]


def rnd(v):  # JS Math.round
    return math.floor(v + .5)


def lin(c):
    c = np.asarray(c, np.float64) / 255
    return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)


def srgb(v):
    v = np.clip(v, 0, 1)
    return np.where(v <= .0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - .055)


def srgb8(v):
    return int(round(255 * float(srgb(v))))


# ---------- geometry (the prototype's sort.frame, layout b) ----------
UO = 8.5 * GF / 2                                                  # the underscore's row inside a cell
sx = lambda x: GX0 + (rnd((x - GX0) / CW - .5) + .5) * CW          # | at column centres
sy = lambda y: GY0 + rnd((y - GY0 - UO) / CH) * CH + UO            # _ on its row
HW, HH, K = 170, 113, 1
DS = 2 * HW + 56 * K
RX = sx(275)
BT = sy(213 - (41.5 * K - 15) / 2 + HH + 4)
CY = BT - 4 - HH
CT, CB = sy(CY - HH) - CY, sy(CY + HH) - CY
B2, RY, BR = sy(BT + 11 * K), BT + 38 * K, sy(BT + 71.5 * K)
CL, RS = 27 * K, 70 * K
NCL, NR = math.ceil(600 / CL), math.ceil(560 / RS) + 1
GT, PX = sy(CY - HH - 30 * K), HW + 18 * K
row = lambda y: int((y - GY0) // CH)                               # the cell row a y (pt) falls in


# ---------- glyph atlas: Departure Mono at 11 px, one font pixel per backing pixel ----------
def atlas(font_path):
    chars = list(dict.fromkeys(' ' + RAMP_CH + EDGE_CH))
    font = ImageFont.truetype(font_path, 11)
    bms = []
    for ch in chars:
        im = Image.new('L', (40, 16))
        d = ImageDraw.Draw(im)
        d.fontmode = '1'
        d.text((8, 9), ch, font=font, fill=255, anchor='ls')   # baseline on row 9: cap top on row 0
        bms.append(np.asarray(im)[:11] > 127)
    xs = [np.nonzero(b.any(0))[0] for b in bms if b.any()]
    x0, x1 = min(x.min() for x in xs), max(x.max() for x in xs)
    iw = x1 - x0 + 1
    assert iw * GF < GW, 'glyph ink wider than the cell'
    hx, hy = iw / 3, 11 / 3
    ov = lambda a, b, lo, hi: max(0, min(b, hi) - max(a, lo))
    v = np.zeros((len(chars), 9))
    ink = []
    for k, b in enumerate(bms):
        ys, xs_ = np.nonzero(b)
        for x, y in zip(xs_, ys):
            for j in range(3):
                for i in range(3):
                    v[k, j * 3 + i] += ov(x - x0, x - x0 + 1, i * hx, (i + 1) * hx) * ov(y, y + 1, j * hy, (j + 1) * hy)
        ink.append((ys, xs_ - x0))
    v /= hx * hy
    v /= v.max()
    gmn = v.mean(1)
    ramp = sorted((chars.index(c) for c in RAMP_CH), key=lambda k: gmn[k])
    edge = [chars.index(c) for c in EDGE_CH]
    return chars, v, gmn, ramp, edge, ink


# ---------- photo: softened, perceptual luminance, clarity, stretch and equalisation (prototype lumStretch), an S-curve ----------
def box_blur(Y, rx, ry):
    def along(a, r, axis):
        r = int(r)
        n = a.shape[axis]
        idx = np.clip(np.arange(-r, n + r), 0, n - 1)
        p = np.take(a, idx, axis=axis)
        c = np.cumsum(p, axis=axis, dtype=np.float64)
        c = np.concatenate([np.zeros_like(np.take(c, [0], axis=axis)), c], axis=axis)
        hi = np.take(c, np.arange(2 * r + 1, n + 2 * r + 1), axis=axis)
        lo = np.take(c, np.arange(0, n), axis=axis)
        return (hi - lo) / (2 * r + 1)
    return along(along(Y, rx, 1), ry, 0)


def grey(path, crop=None, w=640, eq=.35, clar=.9):
    """The photo's tone for the card. Softened first (a 3 px Gaussian at the 640 px working width, and no unsharp term) and
    given a logistic S-curve (k 6) at the end: subjects read as clean silhouettes instead of scattered line glyphs (the card
    study, 2026-12-14: its tweak T2). `crop` (0..1): first cut the photo to the card's aspect there instead of the centre."""
    im = ImageOps.exif_transpose(Image.open(path)).convert('RGB')
    if crop is not None:
        W, H, ar = im.width, im.height, 2 * HW / (CB - CT)
        if W / H < ar:
            y0 = round((H - W / ar) * crop)
            im = im.crop((0, y0, W, y0 + round(W / ar)))
        else:
            x0 = round((W - H * ar) * crop)
            im = im.crop((x0, 0, x0 + round(H * ar), H))
    h = round(w * im.height / im.width)
    d = np.asarray(im.resize((w, h), Image.LANCZOS).filter(ImageFilter.GaussianBlur(3)), np.float64)
    Y = (.2126 * lin(d[..., 0]) + .7152 * lin(d[..., 1]) + .0722 * lin(d[..., 2])) ** (1 / 2.2)
    cx, cy = rnd(w / 16), rnd(h / 16)
    C = box_blur(box_blur(Y, cx, cy), cx, cy)
    Y = np.clip(Y + clar * (Y - C), 0, 1)
    n = Y.size
    bucket = (Y * 255).astype(int)
    H = np.cumsum(np.bincount(bucket.ravel(), minlength=256))      # H[k]: values in buckets <= k
    s = np.sort(Y.ravel())
    lo = s[int(n * .01)]
    hi = max(lo + .05, s[int(n * .99)])
    T = (1 - eq) * np.clip((Y - lo) / (hi - lo), 0, 1) + eq * H[bucket] / n
    f = lambda x: 1 / (1 + np.exp(-6 * (x - .5)))
    Y = ((f(T) - f(0)) / (f(1) - f(0))) ** 2.2
    return Image.fromarray((255 * srgb(Y) + .5).astype(np.uint8), 'L')


# ---------- scene: drawn in grey (sRGB 8-bit) on a supersampled canvas, box-body pt coordinates ----------
class Scene:
    def __init__(self):
        self.im = Image.new('L', (COLS * 6 * F, ROWS * 6 * F), 0)
        self.dr = ImageDraw.Draw(self.im)

    @staticmethod
    def P(x, y):
        return ((x - GX0) * SXc * F, (y - GY0) * SYc * F)

    def rect(self, x, y, w, h, v):
        P = self.P
        self.dr.polygon([P(x, y), P(x + w, y), P(x + w, y + h), P(x, y + h)], fill=srgb8(v))

    def seg(self, x0, y0, x1, y1, lw, v):            # butt caps
        dx, dy = x1 - x0, y1 - y0
        L = math.hypot(dx, dy) or 1
        nx, ny = -dy / L * lw / 2, dx / L * lw / 2
        P = self.P
        self.dr.polygon([P(x0 + nx, y0 + ny), P(x1 + nx, y1 + ny), P(x1 - nx, y1 - ny), P(x0 - nx, y0 - ny)], fill=srgb8(v))

    def disc(self, x, y, r, v):
        (a, b), (c, d) = self.P(x - r, y - r), self.P(x + r, y + r)
        self.dr.ellipse([a, b, c, d], fill=srgb8(v))

    def stroke_rect(self, x, y, w, h, lw, v):        # miter joins
        e = lw / 2
        self.rect(x - e, y - e, w + lw, lw, v); self.rect(x - e, y + h - e, w + lw, lw, v)
        self.rect(x - e, y - e, lw, h + lw, v); self.rect(x + w - e, y - e, lw, h + lw, v)

    def regions(self):                                # 3 x 3 per cell, each 2 x 2 samples, averaged in linear light
        return lin(np.asarray(self.im)).reshape(ROWS * 3, 2 * F, COLS * 3, 2 * F).mean((1, 3))

    # ---- the conveyor's parts ----
    def belt(self, cleat=0, ang=0.):                  # cleat: columns the cleats have moved (0..8); ang: roller turn (rad)
        self.rect(-10, BT, 570, B2 - BT, .02); self.rect(-10, BR, 570, CH, .02)
        self.seg(-10, BT, 560, BT, 1.4, .7); self.seg(-10, B2, 560, B2, 1.4, .32); self.seg(-10, BR, 560, BR, 1.4, .32)
        for q in range(-1, NCL):
            x = sx(q * CL - 22) + cleat * CW
            self.seg(x, BT + 3, x, B2 - 3, 1.2, .24)
        for q in range(NR):
            x = 275 + RS * (q - (NR - 1) / 2)
            self.disc(x, RY, 21 * K + .7, .45); self.disc(x, RY, 21 * K - .7, .02)
            for r in range(3):
                c, s = math.cos(ang + r * 2.094), math.sin(ang + r * 2.094)
                self.seg(x + 6 * K * c, RY + 6 * K * s, x + 17 * K * c, RY + 17 * K * s, 1.2, .3)
            self.disc(x, RY, 3.5 * K, .55)

    def gantry(self):
        self.seg(sx(RX - PX), GT + CH, sx(RX - PX), BT, 1.4, .5); self.seg(sx(RX + PX), GT + CH, sx(RX + PX), BT, 1.4, .5)
        self.rect(RX - PX - 9, GT, 2 * PX + 18, CH, .06)
        self.seg(RX - PX - 9, GT, RX + PX + 9, GT, 1.4, .55); self.seg(RX - PX - 9, GT + CH, RX + PX + 9, GT + CH, 1.4, .55)

    def card(self, g, wash):                         # the photo cropped to fill, the read wash, a 1.3 pt edge
        x, y, w, h = RX - HW, CY + CT, 2 * HW, CB - CT
        ia, a = g.width / g.height, w / h
        sw, sh = (g.height * a, g.height) if ia > a else (g.width, g.width / a)
        (X0, Y0), (X1, Y1) = self.P(x, y), self.P(x + w, y + h)
        box = (round(X0), round(Y0), round(X1), round(Y1))
        t = np.asarray(g.resize((box[2] - box[0], box[3] - box[1]), Image.BILINEAR,
                                box=((g.width - sw) / 2, (g.height - sh) / 2, (g.width + sw) / 2, (g.height + sh) / 2)), np.float64)
        if wash:
            t = t + (255 - t) * .14
        self.im.paste(Image.fromarray((t + .5).astype(np.uint8)), box[:2])
        self.stroke_rect(x, y, w, h, 1.3, .9)

    def sweep(self, lx):                             # the reader's line; its soft glow is left out (it would hide the card under it)
        self.seg(lx, GT + 8, lx, BT - 3, 2, 1)

    def bracket(self, i, g=9):
        lw, bl = 1.6, 14 * K
        cx, cy, dx, dy = ((RX - HW - g, CY - HH - g + 4, 1, 1), (RX + HW + g, CY - HH - g + 4, -1, 1),
                          (RX - HW - g, CY + HH + g - 4, 1, -1), (RX + HW + g, CY + HH + g - 4, -1, -1))[i]
        X, Y = sx(cx), sy(cy)
        self.seg(X - dx * lw / 2, Y, X + dx * bl, Y, lw, .95)
        self.seg(X, Y - dy * lw / 2, X, Y + dy * bl, lw, .95)


# ---------- shade: regions -> glyph and alpha per cell ----------
class Shader:
    def __init__(self, font_path):
        self.chars, self.GV, self.GMN, self.RAMP, self.EDGEG, self.INK = atlas(font_path)
        GMN, RAMP = self.GMN, self.RAMP
        self.GTOP = GMN[RAMP[-1]]
        self.FLO, self.FHI, self.FFR = np.zeros(1024, int), np.zeros(1024, int), np.zeros(1024)
        for i in range(1024):
            ink = i / 1023 * self.GTOP
            k = 0
            while k < len(RAMP) - 2 and GMN[RAMP[k + 1]] <= ink:
                k += 1
            lo, hi = GMN[RAMP[k]], GMN[RAMP[k + 1]]
            self.FLO[i], self.FHI[i], self.FFR[i] = RAMP[k], RAMP[k + 1], min(1, max(0, (ink - lo) / (hi - lo)))
        self.TGL = (np.arange(1024) / 1023) ** .6
        self.SHP = [min(2, rnd(2 * (i / 255) ** E)) for i in range(256)]
        self.AS = [rnd(255 * float(srgb(i / 255))) for i in range(256)]
        self.lut = {}

    def nearest(self, key):
        sk, m = key % NS, (key // NS + .5) / QL * self.GTOP
        t = []
        for _ in range(9):
            t.append(m * (sk % 3) / 2)
            sk //= 3
        t = np.array(t)
        best, be = 0, 1e9
        for gq in self.EDGEG:
            w = self.GV[gq]
            gg, gt = (w * w).sum(), (w * t).sum()
            a = min(1, max(AL, gt / gg)) if gg > 0 else 0
            e = ((a * w - t) ** 2).sum()
            if e < be - 1e-9:
                be, best = e, gq
        return 254 if be > FIT * (t * t).sum() else best

    def shade(self, R, rows=(0, ROWS), fix=0.):
        G, A = np.zeros((ROWS, COLS), int), np.zeros((ROWS, COLS), int)
        TGL, GV, GTOP = self.TGL, self.GV, self.GTOP
        for r in range(*rows):
            for c in range(COLS):
                V9 = TGL[np.minimum(1023, (R[r * 3:r * 3 + 3, c * 3:c * 3 + 3] * GAIN * 1023).astype(int))].ravel()
                m, mn, s = V9.max(), V9.min(), V9.sum()
                if m < .025:
                    continue
                gq = 254
                if m - mn > EDGE * m and m - mn > .2:                     # a real edge: match its shape with a line glyph
                    im_ = 254.99 / m
                    key = 0
                    for q in range(8, -1, -1):
                        key = key * 3 + self.SHP[int(V9[q] * im_)]
                    key += min(QL - 1, int(m * QL)) * NS
                    if key not in self.lut:
                        self.lut[key] = self.nearest(key)
                    gq = self.lut[key]
                    if gq != 254:
                        w = GV[gq]
                        gg = (w * w).sum()
                        a = (w * V9 * GTOP).sum() / gg if gg else 0
                if gq == 254:                                             # tone: dithered between the two ramp glyphs either side
                    t = min(1, s / 9)
                    i = int(t * 1023 + .5)
                    ign = (52.9829189 * ((.06711056 * c + .00583715 * r) % 1)) % 1
                    gq = self.FHI[i] if self.FFR[i] > ign else self.FLO[i]
                    a = (1 - fix) * (T0 + (1 - T0) * t) + fix * (t * GTOP / self.GMN[gq] if gq else 0)   # fix: toward fix C
                    if not gq:
                        continue
                G[r, c], A[r, c] = gq, self.AS[int(min(1, max(AL, a)) * 255)]
        return G, A


def ptrect(rect):
    """The whole-pt rect (box-body coordinates) round a cell range: where the app places the part's image."""
    (c0, r0, c1, r1) = rect
    x0, y0 = int(math.floor(GX0 + c0 * CW)), int(math.floor(GY0 + r0 * CH))
    x1, y1 = int(math.ceil(GX0 + c1 * CW)), int(math.ceil(GY0 + r1 * CH))
    return [x0, y0, x1 - x0, y1 - y0]


def runs(G, rect):
    """Rects (pt, box-body coordinates) of the ink cells in rect, merged along rows, then runs with the same columns merged down:
    where this part hides the parts under it."""
    (c0, r0, c1, r1) = rect
    out = []
    for r in range(r0, r1):
        c = c0
        while c < c1:
            if G[r, c]:
                s = c
                while c < c1 and G[r, c]:
                    c += 1
                below = [o for o in out if o[0] == GX0 + s * CW and o[2] == (c - s) * CW and abs(o[1] + o[3] - (GY0 + r * CH)) < 1e-6]
                if below:
                    below[0][3] += CH
                else:
                    out.append([GX0 + s * CW, GY0 + r * CH, (c - s) * CW, CH])
            else:
                c += 1
    return out


def main(photos, font_path, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    sh = Shader(font_path)
    allc = lambda r0, r1: (0, r0, COLS, r1)

    # row bands, each part's own: gantry and cards above the top run, then the top run, rollers, return run
    r_bt, r_b2, r_ro0, r_ro1, r_br = row(BT), row(B2), row(RY - 21 * K - .7), row(RY + 21 * K + .7), row(BR)
    band_rows, roll_rows, ret_rows = (r_bt, r_b2 + 1), (r_b2 + 1, r_br), (r_br, r_br + 2)
    assert r_ro0 >= band_rows[1] and r_ro1 < ret_rows[0], (band_rows, r_ro0, r_ro1, ret_rows)
    # each glyph's ink: 11 rows, bit x set where the font pixel at column x of the cell is inked
    glyphs = [[int(sum(1 << int(x) for y, x in zip(ys, xs) if y == j)) for j in range(GH)] for ys, xs in sh.INK]
    man = {'grid': [GX0, GY0, CW, CH, UO], 'rx': RX, 'cy': CY, 'hw': HW, 'hh': HH, 'ds': DS, 'bt': BT, 'gt': GT,
           'labels': [n for _, n, _ in CARDS], 'glyphs': glyphs, 'sheets': {}}
    blob = bytearray()

    def sheet(name, frames, rects, occ=None, at=None):
        """frames: (G, A) per frame; rects: each frame's cell range (one for all, or one per frame, all one size)."""
        rects = rects if isinstance(rects, list) else [rects] * len(frames)
        man['sheets'][name] = {'rect': ptrect(rects[0]) if at is None else [0, 0] + ptrect(rects[0])[2:], 'n': len(frames),
                               'occ': occ or [], 'cells': [list(r) for r in rects], 'off': len(blob), **({'at': at} if at else {})}
        for (G, A), (c0, r0, c1, r1) in zip(frames, rects):
            blob.extend(G[r0:r1, c0:c1].astype(np.uint8).tobytes())
            blob.extend(A[r0:r1, c0:c1].astype(np.uint8).tobytes())

    # still parts: the return run
    s = Scene(); s.belt()
    sheet('ret', [sh.shade(s.regions(), ret_rows)], allc(*ret_rows))

    # the top run with its cleats (and the posts' feet), one frame per column of cleat travel
    fr = []
    for k in range(9):
        s = Scene(); s.belt(cleat=k); s.gantry()
        fr.append(sh.shade(s.regions(), band_rows))
    sheet('band', fr, allc(*band_rows))

    # rollers over a third of a turn
    fr = []
    for k in range(24):
        s = Scene(); s.belt(ang=k * 2 * math.pi / 3 / 24)
        fr.append(sh.shade(s.regions(), roll_rows))
    sheet('rollers', fr, allc(*roll_rows))

    # gantry, over the cards: its ink cells hide whatever is under them
    top = (0, band_rows[0])
    s = Scene(); s.gantry()
    G, A = sh.shade(s.regions(), top)
    sheet('gantry', [(G, A)], allc(*top), occ=[runs(G, allc(*top))])

    # cards: unread, read. The card's whole rect hides what is under it
    cx0, cx1 = int((RX - HW - .65 - GX0) // CW), int(math.ceil((RX + HW + .65 - GX0) / CW))
    cr0, cr1 = row(CY + CT - .65), row(CY + CB + .65) + 1
    crect = (cx0, cr0, cx1, cr1)
    fr = []
    for f, _, fx in CARDS:
        g = grey(os.path.join(HERE if '/' in f else photos, f + '.jpg'), fx.get('crop'))
        for wash in (False, True):
            s = Scene(); s.card(g, wash)
            fr.append(sh.shade(s.regions(), (cr0, cr1), fx.get('s', 0.)))
    sheet('cards', fr, crect, occ=[[[GX0 + cx0 * CW, GY0 + cr0 * CH, (cx1 - cx0) * CW, (cr1 - cr0) * CH]]])
    man['sheets']['cards']['lin'] = [fx.get('s', 0.) for _, _, fx in CARDS for _ in (0, 1)]

    # the reader's light at the card's centre column; the app moves it by whole columns
    s = Scene(); s.sweep(RX)
    G, A = sh.shade(s.regions(), top)
    nz = np.nonzero(G.any(0))[0]
    srect = (int(nz.min()), 0, int(nz.max()) + 1, top[1])
    sheet('sweep', [(G, A)], srect, occ=[runs(G, srect)])

    # brackets at rest (g = 9); each its own frame of one size, cut around its corner
    fr, rects, occ, at = [], [], [], []
    for i in range(4):
        s = Scene(); s.bracket(i)
        G, A = sh.shade(s.regions())
        rs, cs = np.nonzero(G)
        brect = (int(cs.min()), int(rs.min()), int(cs.min()) + 7, int(rs.min()) + 5)
        assert rs.max() < brect[3] and cs.max() < brect[2], 'bracket larger than its frame'
        fr.append((G, A)); rects.append(brect); occ.append(runs(G, brect)); at.append(ptrect(brect)[:2])
    sheet('brackets', fr, rects, occ=occ, at=at)
    assert cr1 <= band_rows[0], 'cards reach the top run'

    with open(os.path.join(out_dir, 'conv.json'), 'w') as f:
        json.dump(man, f, separators=(',', ':'))
    with open(os.path.join(out_dir, 'conv.bin'), 'wb') as f:
        f.write(blob)
    print(f'baked {out_dir}: ' + ', '.join(f"{k} {v['n']}" for k, v in man['sheets'].items()) +
          f'; {len(blob)} bytes of cells; RX {RX} CY {CY} BT {BT} GT {GT} DS {DS}')


if __name__ == '__main__':
    main(*sys.argv[1:4])
