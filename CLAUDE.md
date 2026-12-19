# Steelbound

Swipe-duel roguelike prototype in Godot 4.3 (GDScript, Compatibility renderer, landscape 1280x720). The design lives in Notion, in the **Soulbound** hub (https://app.notion.com/p/43b1f022d9b5815fb7bae90b0c73072c): one page per system, a Decisions log database (one row per decision: date, area, status, why) and a Concept art database. Read only the page a question needs; record design decisions as Decisions log rows and update that system's page. The old Claude design-doc artifact is retired. The claude.ai project "Soulbound" holds `claude/steelbound-dev-setup.md` (build and dev details); its `claude/design-notes.md` is an old snapshot.

## Task board

Several Claude chats work on this project and can't see each other. Before starting, read the task board, a Claude Sheet at https://claude.ai/artifact/VLsLg6gYhrHTCxzFW3gGeB (read and edit it with the Claude Docs tools), and `git log --oneline -15`. Set the task you take to In progress with your topic in Notes; when done, mark it Done and add any new tasks. Record shipped changes in the dev-setup doc's "Latest state" section.

## How the owner works

Mostly from an iPhone, testing the web build in Safari and asking for changes by chat or voice. Keep changes small, pushed and playable.

- Every push to `main` builds the web export and deploys it to https://aedanw.github.io/Steelbound/ (`.github/workflows/web.yml`). Deploys take about 2 minutes.
- Check runs via the public API: `curl -s https://api.github.com/repos/AedanW/Steelbound/actions/runs`.

## Layout

| Path | What's there |
| --- | --- |
| `data/tuning.json` | All timing, damage and posture numbers |
| `data/spells.json` | Spell symbols (N NE E SE S SW W NW), effects (damage, posture, heal, ward, enchant), starters |
| `data/weapons.json` | Weapon classes (sword, axe, dagger, spear): opening prompt, break hits, break combos, flow rule, mesh in hand; `loadout` is the practice kit |
| `data/enemies.json` | Enemies: model, tuning overrides, `flags` (ward, armour, feint_chance), what they teach as bounty targets; `modifiers` for elites, targets and nemesis adaptations |
| `data/races.json` | Playable races for the draft: names, ages, weapon leanings (race mechanics are tuned in `tuning.json`) |
| `data/traits.json` | Weapon traits, techniques and armour traits (effects coded in `duel.gd`, numbers here) |
| `data/loot.json` | Rarity, drops, coin, smith costs, shop prices, armour |
| `data/progression.json` | XP and levels, the four stats, ageing and ailments |
| `data/factions.json` | Factions, their map owner key, race, alignment; favour and power numbers |
| `data/world.json` | World turns, fires (bounty board), nemesis names and titles, headline templates |
| `data/arena.json` | Camera, fighter positions, placeholder animation timing |
| `data/map.json` | Map traversal: places, roads and their owners, encounter weights per owner |
| `data/models.json` | The player's rigged GLB (enemy models come from `enemies.json`), plus scale and facing |
| `models/` | Rigged character GLBs and the animation brief (`models/README.md`) |
| `scripts/duel.gd` | Combat state machine, input, 2D HUD |
| `scripts/arena.gd` | 3D arena: camera, primitive mannequins, poses driven by duel state |
| `scripts/map.gd` | Map overlay (own CanvasLayer over the duel): node graph, road previews, encounter chains (fights, elites, bounty targets, traders, caches, rests); launches duels in the duel's run mode with the hero's kit |
| `scripts/run.gd` | Run and world state, no drawing: hero, draft, kit for the duel, factions and favour, world turns, fires, nemeses, rewards, smith, trainers, save file (`user://steelbound_save.json`) |
| `scripts/hub.gd` | Guild hall screen: bounty board, hero, smith, trainers, wall, set out, retire, reset |
| `scripts/choice.gd` | The shared pick-one panel (drafts, spoils, level-ups, drops, grafts, shops, confirmations) |
| `scenes/main.tscn` | Main scene |
| `tests/sim_test.gd` | Headless bot test |
| `tests/map_test.gd` | Map traversal: previews, chains, duel hand-off, cleared roads, defeat |
| `tests/run_test.gd` | The skeleton's systems: races, traits, spells, enemy mechanics, world turns, fires, rewards, nemeses, favour, saving, and the hall/map/panel flow |
| `tests/input_test.gd` | Drives spells (drawn strokes), flicks and combos through simulated touch |
| `tests/screenshots.gd` | Renders still frames of set poses; add `--fake-models` to test the model loader, `--only=guard,tripo_guard` for just those stills |
| `tests/fake_fighter.gd` | Stand-in rigged model with every expected clip |
| `shaders/ink.gdshader` | Look for painted models (a model entry's `"look": "ink"`, e.g. the Tripo orc): ink_look numbers with toon_look's overrides in `arena.json`. Painted shadows are lifted and the shader's own hard shadow edge shades the form. The HUD's Look button (L) cycles Toon / Painted (the texture as painted, `painted_look`) / Plain |
| `data/scenes.json`, `scripts/scene_set.gd` | Arena scenery: Aedan's painted backdrop on a camera card (its horizon pinned to the floor's), the painted floor unlit with distance haze (`shaders/scene_floor.gdshader`), key light from the camera side, a rim light from the painted sun (fighters only), contact shadows. Scenes never change how characters are coloured |
| `scripts/puppet.gd`, `art/puppets/orc/` | 2D cut-out puppet test ("Drawn orc (2D test)" in Practice duels): Aedan's concept drawing cut into body, arms and axe (`tools/puppet_cut.py`), clips generated from editable poses (`tools/puppet_clips.py` writes `puppet.json`). A model entry's `"puppet"` path builds it; it always faces the camera and plays the same clip names as 3D models |
| `tests/style/` | Art direction lighting test (not used by the game): toon and outline shaders, and `style_test.gd`, which renders the duel camera in a meadow, at dusk and at night plus the current look; `--enemy <glb>` swaps the enemy; materials named `Glow_*` glow |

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
godot --headless -s tests/run_test.gd      # the run, world and hall systems
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 -s tests/screenshots.gd -- /tmp/shots
xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 -s tests/style/style_test.gd -- /tmp/style [--enemy res://models/x.glb]  # lighting test
godot --headless --export-release "Web" build/web/index.html
```

Run the sim test before pushing logic changes, and the run test for anything in run.gd, hub.gd or the map's run hooks.

## Skeleton (Build 36, Dec 18)

Every system has one small sample (spec: "Skeleton build spec (Dec 18)" in the design doc). New content should go in the data files; new mechanics get a hook in `duel.gd` (traits via `_has(id)`, enemy flags via `_flag(key)`) or `run.gd`. `map.gd` works without a run (the bare map test) and with one (`run != null`). Godot 4.3 and web templates are not preinstalled in a fresh session; download them from the godotengine/godot GitHub releases.
