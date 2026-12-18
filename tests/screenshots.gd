extends SceneTree
## Renders still frames of fixed duel states for visual checks.
## xvfb-run godot --rendering-driver opengl3 -s tests/screenshots.gd -- <out_dir>

var main: Node
var duel
var map
var shots: Array = []
var frame := 0
var out_dir := "/tmp/shots"


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and not args[0].begins_with("--"):
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	main = load("res://scenes/main.tscn").instantiate()
	if "--fake-models" in args:
		var Fake = load("res://tests/fake_fighter.gd")
		main.models_override = {
			"enemy": {"scene": Fake.build(Color(0.8, 0.3, 0.3))},
			"player": {"scene": Fake.build(Color(0.3, 0.5, 0.9))},
		}
	root.add_child(main)
	duel = main.get_node("HUD/Duel")
	map = main.get_node("MapLayer/Map")
	duel.set_process(false)
	duel.set_process_unhandled_input(false)
	# name, phase, strike dir, ms into wind-up (or -1), guide on
	shots = [
		["guard", 0, 0, -1, true],
		["windup_N_guide", 1, 6, 330, true],
		["windup_N", 1, 6, 330, false],
		["windup_E", 1, 0, 330, false],
		["windup_SW", 1, 3, 330, false],
		["windup_NW", 1, 5, 330, false],
		["swing_E", 1, 0, 540, false],
		["opening", 2, 0, -1, false],
		["opening_cast", 2, 0, -1, false],
		["opening_block", 2, 0, -1, false],
		["break", 3, 0, -1, false],
		["axe_opening", 2, 0, -1, false],
		["axe_break", 3, 0, -1, false],
		["bandit_enemy", 1, 5, 330, false],
		["veteran_guard", 0, 0, -1, false],
		["veteran_windup_N", 1, 6, 330, false],
		["veteran_windup_SW", 1, 3, 330, false],
		["veteran_opening_block", 2, 0, -1, false],
		["veteran_break", 3, 0, -1, false],
		["menu", 7, 0, -1, false],
		["map_overview", 7, 0, -1, false],
		["map_preview", 7, 0, -1, false],
		["map_chain", 7, 0, -1, false],
		["map_dead", 7, 0, -1, false],
	]


func _process(_delta: float) -> bool:
	var i := frame / 40
	var f := frame % 40
	frame += 1
	if i >= shots.size():
		return true
	var s: Array = shots[i]
	duel.set_process(false)  # the scene re-enables it on ready; keep the clock ours
	if f == 0:
		_set_map(s[0])
		var want_axe: bool = s[0].begins_with("axe")
		if (duel.weapon()["id"] == "axe") != want_axe:
			duel.swap_ready_ms = 0.0
			duel.phase = duel.Phase.PAUSE
			duel.swap_weapon()
		duel.human_bar = 60.0 if s[0] == "axe_break" else 25.0
		if s[0] == "bandit_enemy" and duel.enemy_def["id"] != "bandit" and not ("--fake-models" in OS.get_cmdline_user_args()):
			duel.choose_enemy(1)
		if s[0].begins_with("veteran") and duel.enemy_def["id"] != "veteran" and not ("--fake-models" in OS.get_cmdline_user_args()):
			duel.choose_enemy(2)
	duel.phase = s[1]
	duel.show_guide = s[4]
	duel.casting = s[0] == "opening_cast"
	duel.cast_input = ["NE", "SE"] if duel.casting else []
	duel.combo_input = ["S", "W"] if s[0] == "break" else []
	duel.qte_seq = [6, 0, 2, 4] if s[0].begins_with("axe") else [6, 0, 3, 5, 7, 2, 4, 1]
	duel.qte_pos = 3 if s[0] == "opening" or s[0].ends_with("opening_block") else (1 if s[0] == "axe_opening" else 0)
	if (s[0] == "opening_block" or s[0] == "veteran_opening_block") and f == 33:
		duel._qte_step(5)
	duel.opening_start_ms = duel.clock_ms - 600
	duel.touch_active = duel.casting
	duel.stroke = PackedVector2Array([Vector2(560, 470), Vector2(650, 380), Vector2(740, 470)]) if duel.casting else PackedVector2Array()
	duel.phase_end_ms = duel.clock_ms + 1000
	if s[3] >= 0:
		duel.strike_dir = s[2]
		# Hold the requested moment steady while the poses settle
		duel.windup_start_ms = duel.clock_ms - s[3]
		duel.impact_ms = duel.windup_start_ms + 500
	duel.clock_ms += 16.0
	duel.queue_redraw()
	if f == 39:
		var img := root.get_texture().get_image()
		img.save_png("%s/%02d_%s.png" % [out_dir, i, s[0]])
	return false


## Map shots: a fixed state on the map overlay; every other shot hides it.
func _set_map(shot: String) -> void:
	map.visible = shot.begins_with("map")
	if not map.visible:
		return
	seed(7)
	map.mode = map.Mode.MAP
	map.at = "greywater"
	map.hp = 64.0
	map.cleared = {"millbrook|greywater": 2}
	map.banner = "Arrived at Greywater."
	map.sel_road = {}
	map.chain = []
	if shot == "map_overview":
		return
	map.select("mill")
	map.chain = [
		{"type": "duel", "enemy": "bandit", "text": "", "done": true},
		{"type": "rest", "enemy": "", "text": "A dry barn for the night. You bind your cuts.", "done": true},
		{"type": "duel", "enemy": "bandit", "text": "", "done": false},
		{"type": "quiet", "enemy": "", "text": "Rain sets in.", "done": false},
	]
	if shot == "map_chain":
		map.mode = map.Mode.CHAIN
		map.step = 2
	elif shot == "map_dead":
		map.mode = map.Mode.DEAD
		map.banner = "You fell on the Mill road."
