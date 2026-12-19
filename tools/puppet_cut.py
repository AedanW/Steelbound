"""Cut Aedan's orc concept (front view) into puppet parts for the 2D enemy test.

Usage: python3 tools/puppet_cut.py art/puppets/orc
Inputs in <folder>/source: front.jpg (the concept's front view) and
sheet_v1.png (the sheet whose battle axe we borrow). Writes the PNG parts and
parts.json (sheet-pixel crop offsets and joint pivots) into <folder>.
Then run tools/puppet_clips.py to (re)write puppet.json.
"""
import json, sys
import numpy as np
import cv2
from PIL import Image, ImageDraw

out = sys.argv[1]
src = out + "/source"


def cutout(rgb: np.ndarray, bg_tol=14, soft=22) -> np.ndarray:
    """Alpha from the grey background: flood fill from the border, soft edge."""
    h, w = rgb.shape[:2]
    bg = np.median(np.concatenate([rgb[0], rgb[-1], rgb[:, 0], rgb[:, -1]]), axis=0)
    dist = np.abs(rgb.astype(int) - bg).sum(2)
    near = (dist < bg_tol * 3).astype(np.uint8)
    mask = np.zeros((h + 2, w + 2), np.uint8)
    seeds = [(x, 0) for x in range(0, w, 7)] + [(x, h - 1) for x in range(0, w, 7)] + \
            [(0, y) for y in range(0, h, 7)] + [(w - 1, y) for y in range(0, h, 7)]
    ff = near.copy()
    for sx, sy in seeds:
        if ff[sy, sx] == 1:
            cv2.floodFill(ff, mask, (sx, sy), 2)
    outside = ff == 2
    # soft alpha: background pixels reachable from outside fade by distance from bg colour
    a = np.where(outside, np.clip((dist - bg_tol) / soft, 0, 1), 1.0)
    a = (a * 255).astype(np.uint8)
    a = cv2.erode(a, np.ones((3, 3), np.uint8))  # trim the grey fringe
    return cv2.GaussianBlur(a, (3, 3), 0)


def poly_mask(size, pts):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return np.asarray(m) > 0


def save_part(name, rgba, keep, parts, pivot, parent=None, z=0):
    a = rgba[..., 3].copy()
    a[~keep] = 0
    ys, xs = np.where(a > 8)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    crop = rgba[y0:y1, x0:x1].copy()
    crop[..., 3] = a[y0:y1, x0:x1]
    Image.fromarray(crop, "RGBA").save(f"{out}/{name}.png")
    parts.append({"name": name, "image": f"{name}.png", "x0": int(x0), "y0": int(y0),
                  "w": int(x1 - x0), "h": int(y1 - y0), "pivot": pivot, "parent": parent, "z": z})


front = np.asarray(Image.open(src + "/front.jpg").convert("RGB"))
H, W = front.shape[:2]
alpha = cutout(front)
rgba = np.dstack([front, alpha])

# Arms (sheet pixels). "r" = his right arm, the axe arm, on screen left.
arm_r_full = [(140, 150), (262, 150), (256, 335), (230, 358), (226, 630), (80, 630), (80, 150)]
arm_r_cut = [(80, 235), (213, 235), (238, 335), (228, 358), (226, 630), (80, 630)]
arm_l_full = [(598, 150), (476, 150), (482, 335), (500, 360), (494, 630), (660, 630), (660, 150)]
arm_l_cut = [(660, 235), (525, 235), (500, 335), (500, 360), (494, 630), (660, 630)]
elbow_y = 352

full_r = poly_mask((W, H), arm_r_full)
full_l = poly_mask((W, H), arm_l_full)
yy = np.arange(H)[:, None].repeat(W, 1)

parts = []
body_keep = ~(poly_mask((W, H), arm_r_cut) | poly_mask((W, H), arm_l_cut))
save_part("body", rgba, body_keep, parts, pivot=[368, 940], z=0)
save_part("arm_l_upper", rgba, full_l & (yy < elbow_y + 4), parts, pivot=[525, 215], parent="body", z=1)
save_part("arm_l_lower", rgba, full_l & (yy >= elbow_y - 4), parts, pivot=[552, elbow_y], parent="arm_l_upper", z=2)
save_part("arm_r_upper", rgba, full_r & (yy < elbow_y + 4), parts, pivot=[205, 215], parent="body", z=4)
save_part("arm_r_lower", rgba, full_r & (yy >= elbow_y - 4), parts, pivot=[168, elbow_y], parent="arm_r_upper", z=6)

# The battle axe from the v1 sheet, scaled to the front view's pixels.
sheet = np.asarray(Image.open(src + "/sheet_v1.png").convert("RGB"))
ax0, ay0 = 0, 620
crop = sheet[ay0:ay0 + 400, ax0:ax0 + 300]
a = cutout(crop)
keep = poly_mask((300, 400), [(10, 10), (192, 10), (192, 117), (129, 117), (129, 185), (95, 185), (95, 390), (10, 390)])
a[~keep] = 0
axe = np.dstack([crop, a])
# axe length in sheet ~350 px; make it ~1.15 m on a 2.45 m (900 px) orc -> ~420 px
scale = 420 / 350
axe_img = Image.fromarray(axe, "RGBA")
axe_img = axe_img.resize((int(300 * scale), int(400 * scale)), Image.LANCZOS)
axe_np = np.asarray(axe_img)
ys, xs = np.where(axe_np[..., 3] > 8)
x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
Image.fromarray(axe_np[y0:y1, x0:x1], "RGBA").save(f"{out}/axe.png")
# grip on the handle's lower third (crop 55,300 before scaling), placed in the right hand
grip = [55 * scale - x0, 300 * scale - y0]
hand = [168, 560]
parts.append({"name": "axe", "image": "axe.png", "x0": round(hand[0] - grip[0]), "y0": round(hand[1] - grip[1]),
              "w": int(x1 - x0), "h": int(y1 - y0), "pivot": hand, "parent": "arm_r_lower", "z": 5})

json.dump({"source_px_height": 900, "feet": [368, 945], "parts": parts}, open(f"{out}/parts.json", "w"), indent=1)

print("parts:", [(p["name"], p["w"], p["h"]) for p in parts])
