extends SceneTree
## Drives casting through the real touch-input path: godot --headless -s tests/input_test.gd

var d
var ok := true


func _init() -> void:
	d = load("res://scripts/duel.gd").new()
	root.add_child(d)
	d.set_process(false)


var ran := false


func _process(_delta: float) -> bool:
	if ran:
		return true
	ran = true
	_run()
	return false


func _run() -> void:
	# Bolt: NE SE NE, starting mid-screen
	_open()
	_tap(Vector2(360, 700))
	_check(d.casting, "tap starts casting")
	var hp_before: float = d.enemy_hp
	for v in [Vector2(80, -80), Vector2(80, 80), Vector2(80, -80)]:
		_swipe(Vector2(360, 700), v)
	_check(d.enemy_hp == hp_before - 8, "Bolt deals 8 (hp %s -> %s)" % [hp_before, d.enemy_hp])
	# Mend: NW S NE
	_open()
	d.player_hp = 50
	_tap(Vector2(360, 700))
	for v in [Vector2(-80, -80), Vector2(0, 100), Vector2(80, -80)]:
		_swipe(Vector2(360, 700), v)
	_check(d.player_hp == 62, "Mend heals 12 (hp %s)" % d.player_hp)
	# Shatter: E SW E
	_open()
	_tap(Vector2(360, 700))
	for v in [Vector2(100, 0), Vector2(-80, 80), Vector2(100, 0)]:
		_swipe(Vector2(360, 700), v)
	_check(d.phase == d.Phase.BREAK, "Shatter breaks posture")
	# Plain swipe in an opening is a weapon hit, and casting still works after it
	_open()
	var before: float = d.enemy_hp
	_swipe(Vector2(360, 700), Vector2(100, 0))
	_check(d.enemy_hp == before - 3 and d.phase == d.Phase.OPENING, "swipe hits for 3, opening continues")
	_tap(Vector2(360, 700))
	for v in [Vector2(80, -80), Vector2(80, 80), Vector2(80, -80)]:
		_swipe(Vector2(360, 700), v)
	_check(d.enemy_hp == before - 11, "Bolt after a hit (hp %s)" % d.enemy_hp)
	# Cross combo: N E S W = 4 hits of 3 plus a 10 finisher, then the opening ends
	_open()
	before = d.enemy_hp
	for v in [Vector2(0, -100), Vector2(100, 0), Vector2(0, 100), Vector2(-100, 0)]:
		_swipe(Vector2(360, 700), v)
	_check(d.enemy_hp == before - 22 and d.phase == d.Phase.PAUSE, "Cross combo deals 22 and ends opening (hp %s -> %s)" % [before, d.enemy_hp])
	# X combo: NE SE SW NW = 4 hits plus 25 posture
	_open()
	d.posture = 0
	for v in [Vector2(80, -80), Vector2(80, 80), Vector2(-80, 80), Vector2(-80, -80)]:
		_swipe(Vector2(360, 700), v)
	_check(d.posture == 33, "X combo adds 8 + 25 posture (%s)" % d.posture)
	# Leftover swipe well before a strike is ignored, not a failed parry
	d.phase = d.Phase.STRING
	d.strikes_left = 2
	d.windup_start_ms = d.clock_ms
	d.impact_ms = d.clock_ms + 1000
	d.player_hp = 100
	_swipe(Vector2(360, 700), Vector2(100, 0))
	_check(d.player_hp == 100, "early swipe ignored (hp %s)" % d.player_hp)
	# A failed parry gives the enemy a reset beat before the next strike
	d.clock_ms = d.impact_ms - 100
	_swipe(Vector2(360, 700), Vector2.RIGHT.rotated((d.strike_dir + 4) * PI / 4.0) * 100)
	var beat: float = d.windup_start_ms - d.clock_ms
	_check(d.player_hp == 90 and beat >= 600, "wrong parry hurts, then %d ms reset" % beat)
	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)


func _open() -> void:
	d.phase = d.Phase.OPENING
	d.phase_end_ms = d.clock_ms + 5000
	d.casting = false
	d.cast_input.clear()


func _touch(p: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.position = p
	e.pressed = pressed
	d._unhandled_input(e)


func _tap(p: Vector2) -> void:
	_touch(p, true)
	_touch(p, false)


func _swipe(start: Vector2, v: Vector2) -> void:
	_touch(start, true)
	_touch(start + v, false)


func _check(cond: bool, label: String) -> void:
	print(("ok   " if cond else "FAIL ") + label)
	ok = ok and cond
