# Steelbound

Godot 4.3 prototype of a swipe-duel roguelike: parry enemy strike strings, cast spells in the openings, break posture for free hits.

## Playing

Every push to `main` builds the web version and publishes it to GitHub Pages. Open the Pages link on your phone. Use Safari's "Add to Home Screen" for a full-screen version.

Keyboard: Q W E / A D / Z X C for directions, S or Space to cast.

## Layout

| Path | What's there |
| --- | --- |
| `data/tuning.json` | Every timing and damage number. Change these first. |
| `data/spells.json` | Spell symbols and effects. |
| `data/arena.json` | Camera, positions and placeholder animation timing. |
| `scripts/duel.gd` | Combat logic, input and HUD. |
| `scripts/arena.gd` | 3D arena, mannequins and poses. |
| `scenes/main.tscn` | Main scene. |
| `.github/workflows/web.yml` | Web build and publish. |

## Notes

- Swipes that start within `edge_margin_px` of the left or right edge are ignored, so Safari's back gesture doesn't eat them. Keep this when adding UI.
- The web export runs without threads, so it works on GitHub Pages and iPhone Safari with no special server headers.
- Native builds (iOS via TestFlight, Android, desktop) use the same project with a different export preset; not set up yet.

## Testing

`godot --headless -s tests/sim_test.gd` runs two bots through a duel: one that never parries (should lose) and one that parries perfectly and casts Bolt (should win).
