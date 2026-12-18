# Character models

Drop rigged GLBs here. `data/models.json` maps them to sides; if a file is missing, that side keeps its mannequin.

| File | Side |
| --- | --- |
| `orc.glb` | Enemy |
| `bandit.glb` | Player |

Clips are posed by the game against the combat clock, so their length only sets the shape of the motion: wind-ups are stretched to the wind-up time the duel picks, and `strike_*` is placed so its impact (`strike_impact_s` in `models.json`, 0.12 s) lands exactly when the parry is judged. If a model faces the wrong way or is the wrong size, fix `yaw_deg` / `scale` in `models.json`.

## Brief for generating the models

```
Rig and animate this character for a Godot 4 duel game.

Export: one GLB, Y-up, metres, character about 1.8 m tall standing at the origin, facing +Z. One armature with standard humanoid bone names. Animations in place (no root motion), 30 fps. The weapon is a separate mesh parented to the right hand bone.

Directions: N, NE, E, SE, S, SW, W, NW. For enemy animations they are as seen by the opponent standing in front of the character (E = the opponent's right, N = overhead). For player animations they are as seen from behind the character (E = the character's own right).

Enemy animations (exact names):
- idle_guard: loop, 2 s, weapon held ready
- windup_N, windup_NE, windup_E, windup_SE, windup_S, windup_SW, windup_W, windup_NW: 0.5 s each, ending in a held pose with the weapon drawn far back toward that direction. Exaggerate it; the direction must read from silhouette alone, and neighbouring directions (N vs NE) must look clearly different.
- strike_ + the same 8 directions: 0.25 s, fast swing from that windup pose through the centre toward the opponent, impact at 0.12 s
- hit_react: 0.3 s flinch
- stagger: 1 s loop, off balance, weapon lowered (posture broken)

Player animations (exact names):
- idle_guard, hit_react (as above)
- block_ + the 8 directions: 0.2 s, weapon snapped to cover that side
- slash: 0.3 s generic attack swing
- cast: 0.5 s, free hand raised
```
