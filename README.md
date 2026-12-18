# Steelbound

Godot 4.3 prototype of a swipe-duel roguelike, played in landscape. Parry the enemy's strike strings by swiping toward each wind-up, then hit back in the opening with flicks, combos or drawn spells, and break the enemy's posture for free hits.

## Playing

Every push to `main` builds the web version and publishes it to https://aedanw.github.io/Steelbound/. Open it on a phone held sideways; Safari's "Add to Home Screen" gives full screen. The build number shows bottom left.

- **Parry:** swipe toward where the strike starts.
- **Opening:** flick to hit. Cross (↑→↓←) and X (↗↘↙↖) are four-flick combos.
- **Spells:** draw one continuous stroke: Bolt ↗↘↗ (shock), Fireball ↖↓↗ (burn), Shatter →↙→ (posture break). Burn + shock explode.
- **Guide** button (top right) toggles the strike guide.

Keyboard: Q W E / A D / Z X C for directions, S or Space to cast, G for the guide.

## Working on it

See `CLAUDE.md` for the file layout, rules and test commands. Tuning lives in `data/*.json`; character models and their animation brief are in `models/`.
