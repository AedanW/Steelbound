"""Paints the placeholder art for the orc war camp at dusk.

Writes art/scenes/orc_camp_dusk/backdrop.png (2400x1000, the painted sky and
far camp seen behind the 3D arena) and ground.png (1024x1024, tileable earth).
These are stand-ins: a real painting from the image generator replaces
backdrop.png as long as it keeps the same size and horizon line.

Layout rules (match data/scenes.json and the duel camera):
- The image fills the screen's height; a 16:9 screen shows the middle 1728 px.
- The 3D horizon sits at y = 319 (screen y 230 of 720).
- x 1000-1600 sits behind the enemy and his wind-ups: keep it calm, no
  shapes taller than the far ridge, no smoke or tents.

python3 tools/paint_orc_camp.py
"""
import math
import os
import random

import cairocffi as cairo
import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(__file__), "..", "art", "scenes", "orc_camp_dusk")
W, H = 2400, 1000
HORIZON = 319
QUIET = (1000, 1600)
HAZE = (0.78, 0.47, 0.45)  # far-ground haze; data/scenes.json ground.haze must match


def hexc(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def periodic_noise(n, scale, seed):
    """Tileable value noise from filtered white noise (FFT keeps it periodic)."""
    rng = np.random.default_rng(seed)
    f = np.fft.fft2(rng.standard_normal((n, n)))
    ky = np.fft.fftfreq(n)[:, None]
    kx = np.fft.fftfreq(n)[None, :]
    k = np.sqrt(kx * kx + ky * ky)
    filt = np.exp(-(k * n / scale) ** 2)
    out = np.real(np.fft.ifft2(f * filt))
    out -= out.min()
    return out / out.max()


def ridge(ctx, pts, col, alpha=1.0):
    ctx.move_to(pts[0][0], H)
    for x, y in pts:
        ctx.line_to(x, y)
    ctx.line_to(pts[-1][0], H)
    ctx.close_path()
    ctx.set_source_rgba(*col, alpha)
    ctx.fill()


def mesa_profile(x0, x1, base, rnd, heights):
    """Flat-topped buttes and slopes, as a list of points."""
    pts = [(x0, base)]
    x = x0
    while x < x1:
        w = rnd.uniform(60, 180)
        h = heights(x + w / 2) * rnd.uniform(0.6, 1.0)
        slope = rnd.uniform(14, 40)
        pts += [(x + slope, base - h), (x + w - slope, base - h + rnd.uniform(-4, 4)), (x + w, base - h * rnd.uniform(0.2, 0.5))]
        x += w
    pts.append((x1, base))
    return pts


def quiet_falloff(x, tall, low):
    """Tall at the sides, low behind the enemy."""
    a, b = QUIET
    if a - 150 < x < b + 150:
        d = min(abs(x - (a - 150)), abs(x - (b + 150)))
        if a < x < b:
            return low
        return low + (tall - low) * (1 - d / 150)
    return tall


def tent(ctx, x, base, w, h, col):
    ctx.move_to(x - w / 2, base)
    ctx.line_to(x - w * 0.06, base - h)
    ctx.line_to(x + w * 0.06, base - h)
    ctx.line_to(x + w / 2, base)
    ctx.close_path()
    ctx.set_source_rgb(*col)
    ctx.fill()
    # poles crossing at the top
    ctx.set_line_width(max(1.5, w * 0.04))
    for s in (-1, 1):
        ctx.move_to(x + s * w * 0.02, base - h)
        ctx.line_to(x + s * w * 0.16, base - h - h * 0.35)
    ctx.stroke()


def banner(ctx, x, base, h, col, cloth):
    ctx.set_source_rgb(*col)
    ctx.set_line_width(3)
    ctx.move_to(x, base)
    ctx.line_to(x, base - h)
    ctx.stroke()
    ctx.move_to(x, base - h)
    ctx.line_to(x + h * 0.32, base - h + h * 0.08)
    ctx.line_to(x + h * 0.22, base - h + h * 0.2)
    ctx.line_to(x + h * 0.3, base - h + h * 0.34)
    ctx.line_to(x, base - h + h * 0.36)
    ctx.close_path()
    ctx.set_source_rgb(*cloth)
    ctx.fill()


def smoke(ctx, x, base, height, rnd, col):
    y = base
    cx = x
    r = 6
    while y > base - height:
        a = 0.3 * (1 - (base - y) / height) + 0.03
        g = cairo.RadialGradient(cx, y, 0, cx, y, r)
        g.add_color_stop_rgba(0, *col, a)
        g.add_color_stop_rgba(1, *col, 0)
        ctx.set_source(g)
        ctx.arc(cx, y, r, 0, 2 * math.pi)
        ctx.fill()
        y -= r * 0.35
        r += 0.55
        cx += 0.9 + math.sin(y * 0.02) * 0.6 + rnd.uniform(-0.4, 0.4)


def paint_backdrop():
    rnd = random.Random(7)
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, W, H)
    ctx = cairo.Context(surf)

    # sky: plum overhead, rose, then a hot orange band at the horizon
    g = cairo.LinearGradient(0, 0, 0, HORIZON)
    for stop, col in [(0.0, "#5a2f62"), (0.35, "#8e3f6e"), (0.62, "#c95a62"), (0.82, "#ef8a55"), (1.0, "#ffc27e")]:
        g.add_color_stop_rgb(stop, *hexc(col))
    ctx.set_source(g)
    ctx.rectangle(0, 0, W, HORIZON + 2)
    ctx.fill()

    # low sun on the far right, mostly sunk behind the ridge
    sun = (2080, HORIZON - 18)
    g = cairo.RadialGradient(*sun, 0, *sun, 520)
    g.add_color_stop_rgba(0, 1.0, 0.93, 0.7, 0.85)
    g.add_color_stop_rgba(0.12, 1.0, 0.78, 0.45, 0.55)
    g.add_color_stop_rgba(1, 1.0, 0.55, 0.35, 0)
    ctx.set_source(g)
    ctx.rectangle(0, 0, W, HORIZON)
    ctx.fill()
    ctx.set_source_rgb(1.0, 0.95, 0.78)
    ctx.arc(*sun, 30, 0, 2 * math.pi)
    ctx.fill()

    # long thin clouds: lit undersides, plum tops; none behind the enemy
    for _ in range(16):
        y = rnd.uniform(40, 230)
        x = rnd.uniform(-200, W)
        w = rnd.uniform(220, 620)
        if x + w > QUIET[0] - 60 and x < QUIET[1] + 60:
            continue
        hgt = rnd.uniform(6, 14)
        lit = y / HORIZON
        top = tuple(a * (1 - lit) + b * lit for a, b in zip(hexc("#6e3768"), hexc("#b4506a")))
        under = tuple(a * (1 - lit) + b * lit for a, b in zip(hexc("#d06a6a"), hexc("#ffb27a")))
        for col, dy, a in [(top, -hgt * 0.4, 0.55), (under, hgt * 0.35, 0.6)]:
            ctx.save()
            ctx.translate(x + w / 2, y + dy)
            ctx.scale(w / 2, hgt / 2)
            ctx.arc(0, 0, 1, 0, 2 * math.pi)
            ctx.restore()
            ctx.set_source_rgba(*col, a)
            ctx.fill()

    # far ridge: hazy rose buttes, low behind the enemy
    far = mesa_profile(-40, W + 40, HORIZON + 4, rnd, lambda x: quiet_falloff(x, 70, 14))
    ridge(ctx, far, hexc("#c36c76"))
    # nearer ridge, sides only
    near_l = mesa_profile(-40, QUIET[0] - 120, HORIZON + 4, rnd, lambda x: 46 if x < 700 else 30)
    near_r = mesa_profile(QUIET[1] + 160, W + 40, HORIZON + 4, rnd, lambda x: 40)
    for pts in (near_l, near_r):
        ridge(ctx, pts, hexc("#9a4d67"))

    # distant war camp silhouettes on the sides: tents, banners, smoke
    camp = hexc("#5e2c4f")
    for x0, x1 in [(380, 900), (1760, 2200)]:
        x = x0
        while x < x1:
            w = rnd.uniform(26, 46)
            tent(ctx, x, HORIZON + 4, w, w * rnd.uniform(0.75, 1.0), camp)
            if rnd.random() < 0.35:
                banner(ctx, x + w * 0.7, HORIZON + 4, rnd.uniform(46, 70), camp, hexc("#7c2a3a"))
            x += w * rnd.uniform(1.1, 2.0)
    ctx.set_source_rgb(*camp)
    for x0, x1 in [(300, 960), (1700, 2260)]:  # palisade
        x = x0
        while x < x1:
            h = rnd.uniform(14, 22)
            ctx.move_to(x, HORIZON + 4)
            ctx.line_to(x, HORIZON + 4 - h)
            ctx.line_to(x + 3, HORIZON + 4 - h - 6)
            ctx.line_to(x + 6, HORIZON + 4 - h)
            ctx.line_to(x + 6, HORIZON + 4)
            ctx.close_path()
            ctx.fill()
            x += 7.5
    for x in (520, 760, 1880, 2120):
        smoke(ctx, x, HORIZON - 10, rnd.uniform(170, 240), rnd, hexc("#e2a6a0"))
        # campfire glow at the base
        g = cairo.RadialGradient(x, HORIZON, 0, x, HORIZON, 40)
        g.add_color_stop_rgba(0, 1.0, 0.75, 0.35, 0.8)
        g.add_color_stop_rgba(1, 1.0, 0.5, 0.2, 0)
        ctx.set_source(g)
        ctx.arc(x, HORIZON, 40, 0, 2 * math.pi)
        ctx.fill()

    # haze band where the 3D ground fades out, then far ground below
    g = cairo.LinearGradient(0, HORIZON - 6, 0, HORIZON + 30)
    g.add_color_stop_rgba(0, *HAZE, 0)
    g.add_color_stop_rgba(1, *HAZE, 1)
    ctx.set_source(g)
    ctx.rectangle(0, HORIZON - 6, W, 36)
    ctx.fill()
    ctx.set_source_rgb(*HAZE)
    ctx.rectangle(0, HORIZON + 30, W, H)
    ctx.fill()

    surf.flush()
    arr = np.ndarray((H, W, 4), np.uint8, surf.get_data())[:, :, [2, 1, 0]].copy()
    # light grain so it reads painted rather than vector-flat
    grain = (periodic_noise(1024, 300, 3)[np.arange(H) % 1024][:, np.arange(W) % 1024] - 0.5) * 10
    arr = np.clip(arr.astype(np.int16) + grain[:, :, None].astype(np.int16), 0, 255).astype(np.uint8)
    Image.fromarray(arr).save(os.path.join(OUT, "backdrop.png"))


def paint_ground():
    n = 1024
    base = np.array(hexc("#94704f"))
    dark = np.array(hexc("#6a4a3a"))
    light = np.array(hexc("#b58f66"))
    big = periodic_noise(n, 6, 1)
    mid = periodic_noise(n, 24, 2)
    fine = periodic_noise(n, 120, 4)
    v = 0.5 * big + 0.35 * mid + 0.15 * fine
    col = base[None, None, :] * np.ones((n, n, 1))
    col = np.where((v < 0.42)[:, :, None], col * 0.6 + dark * 0.4, col)
    col = np.where((v > 0.62)[:, :, None], col * 0.6 + light * 0.4, col)
    col *= (0.9 + 0.2 * fine)[:, :, None]
    img = Image.fromarray((np.clip(col, 0, 1) * 255).astype(np.uint8))

    # pebbles and dry grass tufts, wrapped so the tile repeats cleanly
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, n, n)
    ctx = cairo.Context(surf)
    rnd = random.Random(11)
    for _ in range(260):
        x, y, r = rnd.uniform(0, n), rnd.uniform(0, n), rnd.uniform(2, 6)
        for ox in (-n, 0, n):
            for oy in (-n, 0, n):
                ctx.save()
                ctx.translate(x + ox, y + oy)
                ctx.scale(1, 0.7)
                ctx.arc(0, 0, r, 0, 2 * math.pi)
                ctx.restore()
                ctx.set_source_rgba(*hexc("#c9a07a"), 0.8)
                ctx.fill_preserve()
                ctx.set_source_rgba(*hexc("#4e2c28"), 0.6)
                ctx.set_line_width(1.2)
                ctx.stroke()
    for _ in range(70):
        x, y = rnd.uniform(0, n), rnd.uniform(0, n)
        blades = [(rnd.uniform(-1, 1), rnd.uniform(8, 20)) for _ in range(rnd.randint(5, 9))]
        for ox in (-n, 0, n):
            for oy in (-n, 0, n):
                for dx, ln in blades:
                    ctx.move_to(x + ox, y + oy)
                    ctx.line_to(x + ox + dx * ln * 0.6, y + oy - ln)
                ctx.set_source_rgba(*hexc("#c8a25a"), 0.9)
                ctx.set_line_width(2)
                ctx.stroke()
    surf.flush()
    over = np.ndarray((n, n, 4), np.uint8, surf.get_data())
    over_rgba = over[:, :, [2, 1, 0, 3]]
    o = Image.fromarray(over_rgba.copy(), "RGBA")
    img = img.convert("RGBA")
    img.alpha_composite(o)
    img.convert("RGB").save(os.path.join(OUT, "ground.png"))


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    paint_backdrop()
    paint_ground()
    print("painted", os.path.abspath(OUT))
