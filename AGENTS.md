# Steelbound: rules for AI agents

Swipe-duel roguelike prototype in Godot 4.3 (GDScript, Compatibility renderer, landscape 1280x720). More than one agent works in this repo: Claude handles code, data and tests; Astra handles character models and animation. These rules keep us from clashing.

## Working together

- **Don't push to `main` directly.** Every push to `main` builds and deploys the web game the owner tests on his iPhone (https://aedanw.github.io/Steelbound/). Work on a branch named after yourself (for example `astra/orc-final`) and open a pull request. Claude checks that models load and the tests pass before merging.
- **Stay in your area.** Astra: `models/` and, if a model's scale or facing changes, `data/models.json`. Code (`scripts/`), tuning (`data/tuning.json`, `data/arena.json`, `data/spells.json`, `data/weapons.json`) and `tests/` are Claude's. If you need a change outside your area, say so in the pull request rather than making it.
- **Pull before you start and before you push.** If git rejects a push, fetch and rebase; never force-push.
- **Keep commits small and described:** what changed and why, in plain words.

## Models and animation

- Follow `models/README.md` exactly: one GLB per character, Y-up, metres, about 1.8 m tall, facing +Z, standard humanoid bone names, animations in place at 30 fps.
- **Clip names must match the brief exactly** (`idle_guard`, `windup_N` ... `windup_NW`, `strike_*`, `block_*`, `hit_react`, `stagger`, `slash`, `cast`). The game looks clips up by name; a renamed clip silently falls back to `idle_guard`.
- Enemy directions are as seen by the opponent standing in front (E = the opponent's right, N = overhead). Player directions are as seen from behind the character.
- `strike_*` impact lands at 0.12 s. The game times parries to that frame.
- `block_*` clips should read clearly from the player's camera (low, behind the player's left shoulder): exaggerate the weapon moving to cover that side.
- When rigging a supplied mesh (for example a Tripo GLB), rig and animate that exact mesh. Don't remodel it.
- Keep each GLB reasonably small for a web build on a phone: aim under 10 MB.

## Project rules (everyone)

- **Tuning goes in data files, not code.**
- **Web export runs without threads** (`variant/thread_support=false`). Don't turn threads on.
- **Keep `textures/vram_compression/import_etc2_astc=true`** in `project.godot`; the web export fails without it.
- **Landscape, For Honor camera:** player large on the left, enemy centre-right.
- **Swipes near the left and right screen edges are ignored** (`edge_margin_px`) so Safari's back gesture can't eat them.

## Checking changes

```
godot --headless --import
godot --headless -s tests/sim_test.gd      # idle bot must lose, perfect bot must win
godot --headless -s tests/input_test.gd
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 -s tests/screenshots.gd -- /tmp/shots
```

For model changes, the screenshot stills are the main check: look at the guard, wind-up, opening and break poses.

For models made for the new art direction (stylized, toon-shaded; see the design doc's Art direction section), also render the lighting test with your model as the enemy and check that shadow falls in clean shapes and the glow reads in all three scenes:

```
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 -s tests/style/style_test.gd -- /tmp/style --enemy res://models/style_test/orc_style.glb
```

Name glowing materials `Glow_*` (`Glow_Eyes`, `Glow_Scars`, ...); the test lights any material with that prefix.
