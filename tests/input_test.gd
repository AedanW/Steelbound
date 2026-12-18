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
	d.player_hp = 50
	_stroke(C, [UL, DOWN, UR])
	_check(d.player_hp == 62, "Mend stroke heals 12 (hp %s)" % d.player_hp)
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
	d.player_hp = 50
	_stroke(C, [Vector2(-70, -50), Vector2(10, 100), Vector2(70, -60)])
	_check(d.player_hp == 62, "wide V still casts Mend")
	# A 3-corner stroke that isn't a spell fizzles
	_open()
	_stroke(C, [UP, DOWN, UP])
	_check(d.phase == d.Phase.PAUSE and d.message == "Fizzle", "unknown shape fizzles")
	# Single flicks are weapon hits; a slightly bent flick is still one hit
	_open()
	hp = d.enemy_hp
	_stroke(C, [RIGHT])
	_stroke(C, [Vector2(110, 0), Vector2(45, -45)])
	_check(d.enemy_hp == hp - 6 and d.phase == d.Phase.OPENING, "flicks hit for 3 each, opening continues")
	# Cross combo: four separate flicks, then the opening ends
	_open()
	hp = d.enemy_hp
	for v in [UP, RIGHT, DOWN, LEFT]:
		_stroke(C, [v])
	_check(d.enemy_hp == hp - 22 and d.phase == d.Phase.PAUSE, "Cross combo deals 22 (hp %s -> %s)" % [hp, d.enemy_hp])
	_open()
	d.posture = 0
	for v in [UR, DR, DL, UL]:
		_stroke(C, [v])
	_check(d.posture == 33, "X combo adds 8 + 25 posture (%s)" % d.posture)
	# Flicks, then a spell, in one opening
	_open()
	hp = d.enemy_hp
	_stroke(C, [LEFT])
	_stroke(C, [UR, DR, UR])
	_check(d.enemy_hp == hp - 11, "flick then Bolt (hp %s -> %s)" % [hp, d.enemy_hp])
	# Leftover swipe well before a strike is ignored
	d.phase = d.Phase.STRING
	d.strikes_left = 2
	d.windup_start_ms = d.clock_ms
	d.impact_ms = d.clock_ms + 1000
	d.player_hp = 100
	_stroke(C, [RIGHT])
	_check(d.player_hp == 100, "early swipe ignored (hp %s)" % d.player_hp)
	# A failed parry gives the enemy a reset beat before the next strike
	d.clock_ms = d.impact_ms - 100
	_stroke(C, [Vector2.RIGHT.rotated((d.strike_dir + 4) * PI / 4.0) * 110])
	var beat: float = d.windup_start_ms - d.clock_ms
	_check(d.player_hp == 90 and beat >= 600, "wrong parry hurts, then %d ms reset" % beat)
	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)


func _open() -> void:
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
