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

## Weathered fighters

The original two GLBs still include their equipped weapons for the current duel loader. Each has one non-skinned weapon mesh on a named child joint of RightHand. The bandit exposes Shortsword and the orc exposes BattleAxe. Hide that weapon before equipping a separate GLB via a socket.

The three additional characters ship unarmed as GLBs. Open the paired Godot scene to preview the equipped fighter. The scenes add a BoneAttachment3D by bone name, so reordering joints does not change the grip.

| Character | Equipped scene | Weapon |
| --- | --- | --- |
| Dwarf bandit | `dwarf_bandit.tscn` | Dagger |
| Elven mage | `elven_mage.tscn` | Crescent staff |
| Human knight | `human_knight.tscn` | Shortsword |

The scenes can be supplied as an enemy PackedScene through the arena's models_override. The three fighters are not registered in the enemy picker. Their attacks use one-handed blockout timing. The greatsword and spear are props pending two-hand animations.

- On every skeleton, look up `Socket_HandR`, `Socket_HandL`, `Socket_Back`, `Socket_Hip`, `Socket_Head` and `Socket_Chest` with find_bone. Each character has the same 29 combat clips.
- Body, Cloth_*, Armour_* and optional Mark_* meshes share a rig. These are fitted layers. Hiding a layer can reveal openings in the underlying mesh.
- Each character embeds a 1024 × 1024 wear texture. Vertex colours carry the base palette, ambient shading and mud. Godot may extract a *_TrailWear.png file during import. The GLB contains the source texture.
- Weapon GLBs in `weapons/` use the grip as their origin, +Y along the shaft and +Z toward the edge. Base and Tip mark the striking section. The greatsword and spear add Grip_Off. The matching transparent 384 × 384 icons are in `weapons/icons/`.

[Lineup](review/Steelbound-Lineup.jpg) · [Wear comparison](review/Steelbound-Wear.jpg) · [Wind-up silhouettes](review/Steelbound-Windups.png)

The review images were rendered from the GLBs. The silhouettes use the arena camera projection and common reference weapons for comparison. They exclude the foreground player and UI.
