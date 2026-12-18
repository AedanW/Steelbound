# Steelbound

Swipe-duel roguelike prototype in Godot 4.3 (GDScript, Compatibility renderer, landscape 1280x720). The design doc is the live doc at https://claude.ai/artifact/Jarve9F8YP2znnB56q8jDf: read it for design questions and record design decisions there. The claude.ai project "Roguelike Bounty Game" holds `claude/steelbound-dev-setup.md` (build and dev details); its `claude/design-notes.md` is only a pointer to the live doc.

## How the owner works

Mostly from an iPhone, testing the web build in Safari and asking for changes by chat or voice. Keep changes small, pushed and playable.

- Every push to `main` builds the web export and deploys it to https://aedanw.github.io/Steelbound/ (`.github/workflows/web.yml`). Deploys take about 2 minutes.
- Check runs via the public API: `curl -s https://api.github.com/repos/AedanW/Steelbound/actions/runs`.

## Layout

| Path | What's there |
| --- | --- |
| `data/tuning.json` | All timing, damage and posture numbers |
| `data/spells.json` | Spell symbols (N NE E SE S SW W NW) and effects |
| `data/weapons.json` | The player's two weapon slots: opening prompt, break hits and break combos per weapon, and which mesh to show in hand |
| `data/enemies.json` | Enemies on the start menu: name, model and per-enemy overrides of any `tuning.json` key |
| `data/arena.json` | Camera, fighter positions, placeholder animation timing |
| `data/map.json` | Map traversal: places, roads and their owners, encounter weights per owner |
| `data/models.json` | The player's rigged GLB (enemy models come from `enemies.json`), plus scale and facing |
| `models/` | Rigged character GLBs and the animation brief (`models/README.md`) |
| `scripts/duel.gd` | Combat state machine, input, 2D HUD |
| `scripts/arena.gd` | 3D arena: camera, primitive mannequins, poses driven by duel state |
| `scripts/map.gd` | Map overlay (own CanvasLayer over the duel): node graph, road previews, encounter chains; launches duels in the duel's run mode |
| `scenes/main.tscn` | Main scene |
| `tests/sim_test.gd` | Headless bot test |
| `tests/map_test.gd` | Map traversal: previews, chains, duel hand-off, cleared roads, defeat |
| `tests/input_test.gd` | Drives spells (drawn strokes), flicks and combos through simulated touch |
| `tests/screenshots.gd` | Renders still frames of set poses; add `--fake-models` to test the model loader |
| `tests/fake_fighter.gd` | Stand-in rigged model with every expected clip |

## Other agents

Astra (another AI agent) works on character models in this repo under `AGENTS.md`: on its own branches, in `models/` and `data/models.json`, through pull requests. Fetch and rebase before every push to `main`; never force-push. When asked to merge an Astra pull request, run the tests and render the screenshot stills (with the new models) first.

## Rules

- **Tuning goes in data files, not code.** If a feel change needs a new number, add it to `tuning.json` and read it with `t("key")`. `t()` checks the chosen enemy's overrides first; `w("key")` reads the current weapon, then falls back to `t()`.
- **Keep swipes away from screen edges.** Swipes starting within `edge_margin_px` of the left or right edge are ignored so Safari's back gesture can't eat them. Preserve this in any new input or UI.
- **Web export runs without threads** (`variant/thread_support=false`) so it works on GitHub Pages and iPhone Safari. Don't turn threads on.
- **Keep `textures/vram_compression/import_etc2_astc=true`** in `project.godot`; the web export fails without it.
- **Landscape, For Honor camera:** low and close behind the player's shoulder, player large on the left, enemy centre-right. Portrait shows a "turn your phone" screen.
- **`game_speed` in tuning.json is a testing slow-down** (0.5 = half speed). Set it back to 1.0 for intended feel.
- **iPhone is the target device.** Native iOS later via TestFlight (needs a Mac build runner and an Apple developer account); not set up yet.

## Checking changes

```
godot --headless --import
godot --headless -s tests/sim_test.gd      # idle bot must lose, perfect bot must win
godot --headless -s tests/input_test.gd    # spells, flicks and combos through simulated touch
godot --headless -s tests/map_test.gd      # map traversal and the duel hand-off
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 -s tests/screenshots.gd -- /tmp/shots
godot --headless --export-release "Web" build/web/index.html
```

Run the sim test before pushing logic changes. Godot 4.3 and web templates are not preinstalled in a fresh session; download them from the godotengine/godot GitHub releases.
