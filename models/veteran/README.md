# Veteran orc motion study

Open `models/veteran/review.tscn` and run the scene with F6. Select a weapon and rotate the view. Drag the timeline to pause on a pose. The speed button cycles between full, half and quarter speed.

The default `flow` clip plays a choreographed sequence with advancing and recovering steps. The sword chains three cuts, the axe takes longer to recover and the daggers alternate hands across four lunges. The menu also exposes all 29 clips used by the arena, including the eight directional blocks. An individual strike starts at the end of its wind-up and ends in follow-through. Looping one strike in isolation jumps back to its start.

## Equipped scenes

| Scene | Equipment | GLB clip prefix |
| --- | --- | --- |
| `sword.tscn` | One shortsword in the right hand | None |
| `axe.tscn` | Long axe with the left palm on Grip_Off | `axe_` |
| `daggers.tscn` | One dagger per hand | `daggers_` |

Each scene mounts separate weapons on the same 39,902-triangle, 1.84 m character. Its AnimationPlayer exposes the selected set under the arena names. The axe scene corrects the support hand after animation sampling. Keep the scene wrapper for this correction. The bare GLB is unarmed.

Use any equipped scene as an enemy PackedScene through `models_override`. The regular arena still uses its own roster, combat timing and blends. It does not play the review sequences. The root stays at the origin. Steps move the hips and feet within the attack and do not change reach or hit detection. The source strikes include a sample at 0.12 seconds. The arena controls the actual parry window.
