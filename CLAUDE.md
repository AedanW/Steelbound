# Steelbound

Swipe-duel roguelike prototype in Godot 4.3 (GDScript, Compatibility renderer, portrait 720x1280). Design notes live in the claude.ai project "Roguelike Bounty Game" (`claude/design-notes.md`).

## How the owner works

Mostly from an iPhone, testing the web build in Safari and asking for changes by chat or voice. Keep changes small, pushed and playable.

- Every push to `main` builds the web export and deploys it to https://aedanw.github.io/Steelbound/ (`.github/workflows/web.yml`). Deploys take about 2 minutes.
- Check runs via the public API: `curl -s https://api.github.com/repos/AedanW/Steelbound/actions/runs`.

## Layout

| Path | What's there |
| --- | --- |
| `data/tuning.json` | All timing, damage and posture numbers |
| `data/spells.json` | Spell symbols (N NE E SE S SW W NW) and effects |
| `data/weapons.json` | Placeholder weapon combos and finishers |
| `data/arena.json` | Camera, fighter positions, placeholder animation timing |
| `data/models.json` | Which rigged GLB replaces each mannequin, plus scale and facing |
| `models/` | Rigged character GLBs and the animation brief (`models/README.md`) |
| `scripts/duel.gd` | Combat state machine, input, 2D HUD |
| `scripts/arena.gd` | 3D arena: camera, primitive mannequins, poses driven by duel state |
| `scenes/main.tscn` | Main scene |
| `tests/sim_test.gd` | Headless bot test |
| `tests/input_test.gd` | Drives spells (drawn strokes), flicks and combos through simulated touch |
| `tests/screenshots.gd` | Renders still frames of set poses; add `--fake-models` to test the model loader |
| `tests/fake_fighter.gd` | Stand-in rigged model with every expected clip |

## Rules

- **Tuning goes in data files, not code.** If a feel change needs a new number, add it to `tuning.json` and read it with `t("key")`.
- **Keep swipes away from screen edges.** Swipes starting within `edge_margin_px` of the left or right edge are ignored so Safari's back gesture can't eat them. Preserve this in any new input or UI.
- **Web export runs without threads** (`variant/thread_support=false`) so it works on GitHub Pages and iPhone Safari. Don't turn threads on.
- **Keep `textures/vram_compression/import_etc2_astc=true`** in `project.godot`; the web export fails without it.
- **Camera is decided:** third person over the shoulder, player offset to the left (For Honor style).
- **`game_speed` in tuning.json is a testing slow-down** (0.5 = half speed). Set it back to 1.0 for intended feel.
- **iPhone is the target device.** Native iOS later via TestFlight (needs a Mac build runner and an Apple developer account); not set up yet.

## Checking changes

```
godot --headless --import
godot --headless -s tests/sim_test.gd      # idle bot must lose, perfect bot must win
godot --headless -s tests/input_test.gd    # spells, flicks and combos through simulated touch
xvfb-run -s "-screen 0 720x1280x24" godot --rendering-driver opengl3 --resolution 720x1280 -s tests/screenshots.gd -- /tmp/shots
godot --headless --export-release "Web" build/web/index.html
```

Run the sim test before pushing logic changes. Godot 4.3 and web templates are not preinstalled in a fresh session; download them from the godotengine/godot GitHub releases.
