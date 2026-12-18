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
	_stroke(C, [UP, DOWN, UP])
	_check(d.phase == d.Phase.PAUSE and d.message == "Fizzle", "unknown shape fizzles")
	# Openings deal a random arrow prompt: no repeats or straight reversals
	var clean := true
	for i in 200:
		d._roll_qte()
		if d.qte_seq.size() < d.t("qte_min_len") or d.qte_seq.size() > d.t("qte_max_len"):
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
	_check(d.enemy_hp == hp and d.posture == d.t("qte_finisher_posture") and d.phase == d.Phase.PAUSE, "finishing the prompt: +%d posture, opening ends" % d.posture)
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
	_check(d.player_hp == 90 and d.phase == d.Phase.STRING and absf(beat - d.t("miss_flinch_ms")) < 1, "wrong parry hurts, then %d ms flinch" % beat)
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
