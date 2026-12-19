"""Write a 2D puppet's clips (art/puppets/<name>/puppet.json) from its poses.

Usage: python3 tools/puppet_clips.py art/puppets/orc

Poses are angles in degrees, counter-clockwise as seen from the camera:
  ru, rl: his right (axe) arm, upper and lower; 0 hangs straight down, -90
          points to screen left, +90 to screen right, -180 straight up.
  ax:     the axe relative to the forearm; 180 continues the forearm's line.
  lu, ll: his left arm, the same way.
  lean:   the whole body about the feet; positive tips the top to screen left.
  bob:    metres up (negative crouches). lunge: metres toward the camera.
  reach:  the axe arm's length scale (below 1 foreshortens it toward the camera).
Directions are as the player sees them: E = screen right, N = overhead.
Strikes are built from each wind-up: through an impact pose at
strike_impact_s (lunging, arm reaching at the camera) to the opposite side.
"""
import json, sys

folder = sys.argv[1]
parts = json.load(open(f"{folder}/parts.json"))

REST = dict(ru=4, rl=6, ax=178, lu=-4, ll=-6, lean=0, bob=0, lunge=0, reach=1.0)

WINDUP = {  # held pose at the end of each wind-up: the axe out in that direction
    "N":  dict(ru=-172, rl=-10, ax=150, lu=-14, ll=-24, lean=0, bob=0.05),
    "NW": dict(ru=-138, rl=-18, ax=168, lu=-8, ll=-14, lean=4, bob=0.03),
    "W":  dict(ru=-92, rl=-26, ax=184, lu=-6, ll=-10, lean=5),
    "SW": dict(ru=-46, rl=-22, ax=192, lu=-4, ll=-6, lean=3, bob=-0.05),
    "S":  dict(ru=14, rl=16, ax=182, lu=-10, ll=-30, lean=0, bob=-0.09),
    "SE": dict(ru=42, rl=22, ax=182, lu=-14, ll=-20, lean=-3, bob=-0.05),
    "E":  dict(ru=82, rl=14, ax=184, lu=-18, ll=-24, lean=-5),
    "NE": dict(ru=112, rl=36, ax=172, lu=-12, ll=-20, lean=-4, bob=0.03),
}
OPPOSITE = {"N": "S", "S": "N", "E": "W", "W": "E", "NE": "SW", "SW": "NE", "NW": "SE", "SE": "NW"}
IMPACT = dict(lunge=0.38, reach=0.62)

TRACKS = ["ru", "rl", "ax", "lu", "ll", "lean", "bob", "lunge", "reach"]


def pose(**kw):
    p = dict(REST)
    p.update(kw)
    return p


def lerp(a, b, t):
    return {k: a[k] + (b[k] - a[k]) * t for k in TRACKS}


def follow(d):
    """Where a strike from d ends: low on the opposite side, axe trailing."""
    o = pose(**WINDUP[OPPOSITE[d]])
    o["ru"] = o["ru"] * 0.55
    o["rl"] = o["rl"] * 0.5
    o["bob"] = -0.04
    o["lean"] = -o["lean"] * 0.5
    return o


clips = {}
clips["idle_guard"] = {"length": 2.0, "loop": True, "keys": [
    [0.0, pose()],
    [1.0, pose(ru=8, rl=12, ax=172, lu=-8, ll=-10, bob=-0.015, lean=0.6)],
    [2.0, pose()],
]}
for d, w in WINDUP.items():
    wp = pose(**w)
    # wind-up: a quick dip, then out to the held pose (the game stretches it to the wind-up time)
    clips["windup_" + d] = {"length": 0.5, "loop": False, "keys": [
        [0.0, pose()],
        [0.12, lerp(pose(), wp, 0.25) | {"bob": -0.03}],
        [0.5, wp],
    ]}
    # an overhead chop comes straight at the camera: stay high, foreshorten
    imp = lerp(wp, follow(d), 0.1 if d == "N" else 0.5) | IMPACT | ({"reach": 0.4} if d == "N" else {})
    clips["strike_" + d] = {"length": 0.25, "loop": False, "keys": [
        [0.0, wp],
        [0.12, imp],
        [0.25, follow(d) | {"lunge": 0.2}],
    ]}
    # block on the side the player's blade comes from: axe haft up across that side
    side = -1 if d in ("W", "NW", "SW") else (1 if d in ("E", "NE", "SE") else 0)
    clips["block_" + d] = {"length": 0.2, "loop": False, "keys": [
        [0.0, pose()],
        [0.2, pose(ru=-60 if side < 0 else (60 if side > 0 else -110), rl=-60 if side < 0 else (60 if side > 0 else -40),
                   ax=90 if side >= 0 else 270, lean=-2 * side, bob=-0.02)],
    ]}
clips["hit_react"] = {"length": 0.3, "loop": False, "keys": [
    [0.0, pose()],
    [0.08, pose(lean=-5, bob=-0.04, lunge=-0.12, ru=-12, lu=12)],
    [0.3, pose()],
]}
clips["stagger"] = {"length": 1.0, "loop": True, "keys": [
    [0.0, pose(lean=4, bob=-0.08, ru=14, rl=24, ax=196, lu=10, ll=8)],
    [0.5, pose(lean=-3, bob=-0.06, ru=20, rl=30, ax=200, lu=4, ll=2)],
    [1.0, pose(lean=4, bob=-0.08, ru=14, rl=24, ax=196, lu=10, ll=8)],
]}

out = {
    "_note": "2D puppet built by tools/puppet_cut.py (parts) and tools/puppet_clips.py (clips). Edit poses in puppet_clips.py and rerun.",
    "height_m": 2.45,
    "parts": parts,
    "tracks": {"ru": "arm_r_upper", "rl": "arm_r_lower", "ax": "axe", "lu": "arm_l_upper", "ll": "arm_l_lower", "lean": "body"},
    "clips": clips,
}
json.dump(out, open(f"{folder}/puppet.json", "w"), indent=1)
print("clips:", len(clips))
