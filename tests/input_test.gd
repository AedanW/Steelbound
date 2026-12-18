extends SceneTree
## Drives the duel through simulated touch: godot --headless -s tests/input_test.gd

var d
var ok := true
var ran := false
const C := Vector2(640, 400)
const UP := Vector2(0, -110)
const DOWN := Vector2(0, 110)
const LEFT := Vector2(-110, 0)
const RIGHT := Vector2(110, 0)
const UR := Vector2(80, -80)
const DR := Vector2(80, 80)
const DL := Vector2(-80, 80)
const UL := Vector2(-80, -80)


func _init() -> void:
	d = load("res://scripts/duel.gd").new()
	root.add_child(d)
	d.set_process(false)


func _process(_delta: float) -> bool:
	if ran:
		return true
	ran = true
	_run()
	return false


func _run() -> void:
	# Spells are one continuous stroke
	_open()
	var hp: float = d.enemy_hp
	_stroke(C, [UR, DR, UR])
	_check(d.enemy_hp == hp - 8 and d.phase == d.Phase.PAUSE, "Bolt stroke deals 8 and ends the opening")
	_open()
	hp = d.enemy_hp
	_stroke(C, [UL, DOWN, UR])
	_check(d.enemy_hp == hp - 6 and d._burning(), "Fireball deals 6 and burns")
	# Burn ticks, then Bolt's shock sets off the explosion
	d.clock_ms += 1000.0
	d._tick_debuffs()
	d._tick_debuffs()
	_check(d.enemy_hp == hp - 6 - 2, "burn ticks 1 per 0.5 s (hp %s)" % d.enemy_hp)
	d.phase = d.Phase.OPENING
	d.phase_end_ms = d.clock_ms + 5000
	hp = d.enemy_hp
	_stroke(C, [UR, DR, UR])
	_check(d.enemy_hp == hp - 8 - 20 and not d._burning() and not d._shocked(), "burn + shock explode for 20, both cleared (hp %s -> %s)" % [hp, d.enemy_hp])
	# Shock alone boosts posture gain
	d.burn_until = -1.0
	d._apply_debuff("shock")
	d.posture = 0
	d._add_posture(10)
	_check(d.posture == 15, "shock makes posture gain x1.5 (%s)" % d.posture)
	d.shock_until = -1.0
	_open()
	d.posture = 0
	_stroke(C, [RIGHT, DL, RIGHT])
	_check(d.phase == d.Phase.BREAK, "Shatter stroke breaks posture")
	# Sloppy hand-drawn versions still match: steep Bolt, wide Mend
	_open()
	hp = d.enemy_hp
	_stroke(C, [Vector2(35, -90), Vector2(35, 90), Vector2(35, -90)])
	_check(d.enemy_hp == hp - 8, "steep zigzag still casts Bolt")
	_open()
	d.burn_until = -1.0
	_stroke(C, [Vector2(-70, -50), Vector2(10, 100), Vector2(70, -60)])
	_check(d._burning(), "wide V still casts Fireball")
	d.burn_until = -1.0
	# A 3-corner stroke that isn't a spell fizzles
	_open()
	_stroke(C, [Vector2(-120, 0), Vector2(120, 0), Vector2(-120, 0)])  # W E W: not a spell
	_check(d.phase == d.Phase.PAUSE and d.message == "Fizzle", "unknown shape fizzles")
	# Openings deal a random arrow prompt: no repeats or straight reversals
	var clean := true
	for i in 200:
		d._roll_qte()
		if d.qte_seq.size() < d.w("qte_min_len") or d.qte_seq.size() > d.w("qte_max_len"):
			clean = false
		for j in range(1, d.qte_seq.size()):
			if d.qte_seq[j] == d.qte_seq[j - 1] or d.qte_seq[j] == (d.qte_seq[j - 1] + 4) % 8:
				clean = false
	_check(clean, "prompt length in range, no repeats or reversals")
	# All or nothing: the enemy blocks each prompt flick; finishing breaks through for posture
	_open()
	_set_qte([UP, RIGHT, DL])
	hp = d.enemy_hp
	var blocks := [0]
	d.attack_blocked.connect(func(_dir): blocks[0] += 1)
	_stroke(C, [UP])
	_stroke(C, [Vector2(110, 0), Vector2(45, -45)])  # a slightly bent flick still reads
	_check(d.enemy_hp == hp and d.posture == 0 and blocks[0] == 2 and d.phase == d.Phase.OPENING and d.qte_pos == 2, "prompt flicks are blocked: no damage or posture yet")
	_stroke(C, [DL])
	_check(d.enemy_hp == hp and d.posture == d.w("qte_finisher_posture") and d.phase == d.Phase.PAUSE, "finishing the prompt: +%d posture, opening ends" % d.posture)
	# A wrong flick ends the opening with no damage
	_open()
	_set_qte([UP, RIGHT, DL])
	hp = d.enemy_hp
	_stroke(C, [LEFT])
	_check(d.enemy_hp == hp and d.phase == d.Phase.PAUSE and d.message == "Missed", "wrong flick ends the opening")
	# Flick, then a spell, in one opening
	_open()
	_set_qte([LEFT, UP, RIGHT])
	hp = d.enemy_hp
	_stroke(C, [LEFT])
	_stroke(C, [UR, DR, UR])
	_check(d.enemy_hp == hp - 8, "blocked flick then Bolt (hp %s -> %s)" % [hp, d.enemy_hp])
	# During a posture break: combos and spells work and the break keeps going
	_open()
	d.phase = d.Phase.BREAK
	hp = d.enemy_hp
	for v in [UP, RIGHT, DOWN, LEFT]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 4 * 6 - 10 and d.phase == d.Phase.BREAK, "Cross in a break: 4 break hits + finisher, break continues (hp %s -> %s)" % [hp, d.enemy_hp])
	hp = d.enemy_hp
	_stroke(C, [RIGHT, DL, RIGHT])
	_check(d.phase == d.Phase.BREAK and d.enemy_hp == hp, "Shatter in a break doesn't restart it")
	_stroke(C, [UR, DR, UR])
	_check(d.enemy_hp == hp - 8 and d.phase == d.Phase.BREAK, "Bolt in a break")
	d.shock_until = -1.0
	# Leftover swipe well before a strike is ignored
	d.phase = d.Phase.STRING
	d.strikes_left = 2
	d.windup_start_ms = d.clock_ms
	d.impact_ms = d.clock_ms + 1000
	d.player_hp = 100
	_stroke(C, [RIGHT])
	_check(d.player_hp == 100, "early swipe ignored (hp %s)" % d.player_hp)
	# A failed parry hurts, then a short flinch (after the swing lands) and the string carries on
	d.missed_this_string = false
	d.clock_ms = d.impact_ms - 100
	var landed: float = d.impact_ms
	_stroke(C, [Vector2.RIGHT.rotated((d.strike_dir + 4) * PI / 4.0) * 110])
	var beat: float = d.windup_start_ms - landed
	_check(d.player_hp == 100 - d.t("damage_taken_per_hit") and d.phase == d.Phase.STRING and absf(beat - d.t("miss_flinch_ms")) < 1, "wrong parry hurts, then %d ms flinch (hp %s, phase %s)" % [beat, d.player_hp, d.phase])
	# A string with a miss in it ends with no opening
	d.strikes_left = 0
	d.clock_ms = d.impact_ms
	d._try_parry(d.strike_dir)
	_check(d.phase == d.Phase.PAUSE, "missed string: no opening (%s)" % d.Phase.keys()[d.phase])
	# A clean string still earns one
	d._start_string()
	d.strikes_left = 0
	d.clock_ms = d.impact_ms
	d._try_parry(d.strike_dir)
	_check(d.phase == d.Phase.OPENING, "clean string: opening (%s)" % d.Phase.keys()[d.phase])
	# Weapon swap: in an opening it costs time and re-deals the prompt for the new weapon
	_open()
	d.weapon_idx = 0
	d.combos = d.weapon()["combos"]
	d.swap_ready_ms = 0.0
	d.swap_bonus_armed = false
	var end_before: float = d.phase_end_ms
	d.swap_weapon()
	var cardinal: bool = d.qte_seq.all(func(x): return x % 2 == 0)
	_check(d.weapon()["id"] == "axe" and d.combos[0]["name"] == "Chop" and d.phase_end_ms == end_before - d.t("swap_opening_cost_ms") and d.qte_seq.size() <= 5 and cardinal, "swap to axe: new combos, 4-direction prompt, opening shortened")
	d.swap_weapon()
	_check(d.weapon()["id"] == "axe" and d.message == "Swap not ready", "swap has a cooldown")
	# First combo after a swap gets the swap bonus: axe finisher 12 dmg / 20 posture x1.25
	hp = d.enemy_hp
	d.posture = 0
	d.human_bar = 0
	for x in d.qte_seq.duplicate():
		d._on_swipe(x)
	_check(d.enemy_hp == hp - 15 and d.posture == 25 and not d.swap_bonus_armed, "axe prompt with swap bonus: 15 damage, 25 posture (%s, %s)" % [hp - d.enemy_hp, d.posture])
	# Human combo bar: +5 per combo input
	var n_inputs: int = d.qte_seq.size()
	_check(d.human_bar == 5 * n_inputs, "combo bar +5 per prompt flick (%s)" % d.human_bar)
	# Spending half a bar: next combo +37.5%
	_open()
	d.posture = 0
	d.human_bar = 50
	d.spend_bar()
	_check(d.human_bar == 0 and d.empowered == 50, "spending the bar arms it")
	for x in d.qte_seq.duplicate():
		d._on_swipe(x)
	_check(d.enemy_hp == 100 - 12 * 1.375 and d.empowered == 0, "half bar: finisher +37.5%% (%s damage)" % (100 - d.enemy_hp))
	# Full bar: the next combo fires twice
	_open()
	d.posture = 0
	d.human_bar = 100
	d.spend_bar()
	for x in d.qte_seq.duplicate():
		d._on_swipe(x)
	_check(d.enemy_hp == 100 - 24 and d.posture == 40, "full bar: finisher fires twice (%s damage, %s posture)" % [100 - d.enemy_hp, d.posture])
	# Full bar in a break: axe Chop (16) fires twice
	_open()
	d.phase = d.Phase.BREAK
	d.human_bar = 100
	d.spend_bar()
	hp = d.enemy_hp
	for v in [UP, DOWN, UP, DOWN]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 4 * 9 - 32, "break: axe hits 9, Chop fires twice for 32 (%s)" % (hp - d.enemy_hp))
	# Picking an enemy: the bandit's numbers override tuning.json
	d.show_menu()
	var card: Rect2 = d._menu_card(1)
	_tap(card.get_center())
	_check(d.enemy_def["id"] == "bandit" and d.enemy_hp == 90 and d.t("string_max_strikes") == 5 and d.weapon()["id"] == "sword", "tapping the bandit card starts a bandit duel with the sword")
	d.choose_enemy(0)
	_check(d.enemy_hp == 120 and d.t("string_max_strikes") == 3, "orc: 120 health, short strings")
	# Swap button tap
	d.phase = d.Phase.PAUSE
	d.swap_ready_ms = 0.0
	_tap(d._swap_rect().get_center())
	_check(d.weapon()["id"] == "axe", "swap button swaps")
	# Combos loop: Cross can start anywhere (S W N E)
	_open()
	d.weapon_idx = 0
	d.combos = d.weapon()["combos"]
	d.swap_bonus_armed = false
	d.empowered = 0
	d.phase = d.Phase.BREAK
	hp = d.enemy_hp
	for v in [DOWN, LEFT, UP, RIGHT]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 4 * 6 - 10, "Cross from the middle (S W N E) lands (hp %s -> %s)" % [hp, d.enemy_hp])
	hp = d.enemy_hp
	for v in [RIGHT, DOWN, LEFT, UP]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 4 * 6 - 10, "Cross from E (E S W N) lands")
	hp = d.enemy_hp
	for v in [RIGHT, LEFT, UP, DOWN]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 4 * 6, "out of order (E W N S) is not a combo")
	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)


func _set_qte(vs: Array) -> void:
	d.qte_seq = vs.map(func(v): return d._dir_index(v))
	d.qte_pos = 0


func _open() -> void:
	d.qte_seq = [0, 2, 4]
	d.qte_pos = 0
	d.enemy_hp = 100.0
	d.burn_until = -1.0
	d.shock_until = -1.0
	d.posture = 0.0
	d.phase = d.Phase.OPENING
	d.phase_end_ms = d.clock_ms + 5000
	d.casting = false
	d.cast_input.clear()
	d.combo_input.clear()


func _tap(p: Vector2) -> void:
	var t := InputEventScreenTouch.new()
	t.position = p
	t.pressed = true
	_send(t)
	var u := InputEventScreenTouch.new()
	u.position = p
	u.pressed = false
	_send(u)


func _send(e: InputEvent) -> void:
	d._unhandled_input(e)


## Press at start, drag through each leg in 10 px steps, release.
func _stroke(start: Vector2, legs: Array) -> void:
	var t := InputEventScreenTouch.new()
	t.position = start
	t.pressed = true
	_send(t)
	var p := start
	for leg in legs:
		var steps := int(leg.length() / 10.0)
		for i in steps:
			p += leg / steps
			var dr := InputEventScreenDrag.new()
			dr.position = p
			_send(dr)
	var up := InputEventScreenTouch.new()
	up.position = p
	up.pressed = false
	_send(up)


func _check(cond: bool, label: String) -> void:
	print(("ok   " if cond else "FAIL ") + label)
	ok = ok and cond
