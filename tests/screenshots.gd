extends SceneTree
## Renders still frames of fixed duel states for visual checks.
## xvfb-run godot --rendering-driver opengl3 -s tests/screenshots.gd -- <out_dir>

var main: Node
var duel
var map
var run
var hub
var choice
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
	run = main.get_node("Run")
	run.save_enabled = false  # never touch a real save
	root.add_child(main)
	duel = main.get_node("HUD/Duel")
	map = main.get_node("MapLayer/Map")
	hub = main.get_node("HallLayer/Hub")
	choice = main.get_node("ChoiceLayer/Choice")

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
		["tripo_guard", 0, 0, -1, false],
		["tripo_windup_N", 1, 6, 330, false],
		["tripo_painted", 0, 0, -1, false],
		["compare", 7, 0, -1, false],
		["compare_tint", 7, 0, -1, false],
		["compare_red", 7, 0, -1, false],
		["compare_night", 7, 0, -1, false],
		["compare_rest", 7, 0, -1, false],
		["compare_t1.5", 7, 0, -1, false],
		["compare_t3", 7, 0, -1, false],
		["compare_t4.5", 7, 0, -1, false],
		["tripo_plain", 1, 6, 330, false],
		["menu", 7, 0, -1, false],
		["map_overview", 7, 0, -1, false],
		["map_preview", 7, 0, -1, false],
		["map_chain", 7, 0, -1, false],
		["map_dead", 7, 0, -1, false],
		["map_fire", 7, 0, -1, false],
		["hall_board", 7, 0, -1, false],
		["hall_hero", 7, 0, -1, false],
		["hall_draft", 7, 0, -1, false],
		["choice_drop", 7, 0, -1, false],
		["elf_break", 3, 0, -1, false],
		["flurry", 8, 0, -1, false],
		["dwarf_string", 1, 6, 330, false],
		["orc_opening", 2, 0, -1, false],
		["armoured_break", 3, 0, -1, false],
	]
	# --only=guard,tripo_guard renders just those stills (quick look checks)
	for a in args:
		if a.begins_with("--only="):
			var keep: PackedStringArray = a.substr(7).split(",")
			shots = shots.filter(func(sh): return sh[0] in keep)


var setup_done := false


## A fixed world and hero for the run screens (after the scene is ready).
func _setup_run() -> void:
	setup_done = true
	run.save_enabled = false
	seed(3)
	run.new_world()
	run.draft = [run.make_recruit("human")]
	run.hire(0)
	run.hero["weapons"].append(run.make_weapon("dagger", 2))
	run.hero["coin"] = 85
	run.hero["points"] = 1
	run.world["wall"] = [{"name": "Brug", "race": "orc", "age": 24, "level": 3, "how": "fell", "by": "Varka the Red", "month": 4}]
	run.world_turn()
	run.choose_fire(run.world["fires"][0]["id"])


func _process(_delta: float) -> bool:
	if not setup_done:
		_setup_run()
	var i := frame / 40
	var f := frame % 40
	frame += 1
	if i >= shots.size():
		return true
	var s: Array = shots[i]
	duel.set_process(false)  # the scene re-enables it on ready; keep the clock ours
	if f == 0:
		_set_map(s[0])
		_set_run(s[0])
		var want_axe: bool = s[0].begins_with("axe")
		if (duel.weapon()["id"] == "axe") != want_axe:
			duel.swap_ready_ms = 0.0
			duel.phase = duel.Phase.PAUSE
			duel.swap_weapon()
		duel.human_bar = 60.0 if s[0] == "axe_break" else 25.0
		if s[0] in ["elf_break", "flurry", "dwarf_string", "orc_opening", "armoured_break"]:
			pass
		elif s[0] == "bandit_enemy" and duel.enemy_def["id"] != "bandit" and not ("--fake-models" in OS.get_cmdline_user_args()):
			duel.choose_enemy(1)
		if s[0].begins_with("veteran") and duel.enemy_def["id"] != "veteran" and not ("--fake-models" in OS.get_cmdline_user_args()):
			duel.choose_enemy(2)
		if s[0].begins_with("tripo") and duel.enemy_def["id"] != "orc_tripo" and not ("--fake-models" in OS.get_cmdline_user_args()):
			for k in duel.enemies.size():
				if duel.enemies[k]["id"] == "orc_tripo":
					duel.choose_enemy(k)
		if s[0].begins_with("compare") and not duel.comparing:
			duel.open_compare()
		elif not s[0].begins_with("compare") and duel.comparing:
			duel.close_compare()
		if s[0] == "compare_rest" and not duel.compare_rest:
			duel.toggle_compare_pose()
		elif s[0] != "compare_rest" and duel.compare_rest:
			duel.toggle_compare_pose()
		var light_for := {"compare_tint": 5, "compare_red": 1, "compare_night": 6}
		if light_for.has(s[0]) and duel.compare_tint != light_for[s[0]]:
			duel.compare_tint = light_for[s[0]]
			duel.compare_changed.emit(true, duel.compare_tint)
		elif s[0] == "compare" and duel.compare_tint != 0:
			duel.compare_tint = 0
			duel.compare_changed.emit(true, 0)
		if s[0].begins_with("compare_t"):  # freeze the idle loop at that time (seconds)
			var at := float(s[0].substr(9))
			for fig in main.compare_models:
				for x in (fig as Node).find_children("*", "AnimationPlayer", true, false):
					var ap: AnimationPlayer = x
					ap.seek(at, true)
					ap.pause()
		if s[0].begins_with("tripo"):
			var want_look: int = {"tripo_plain": 2, "tripo_painted": 1}.get(s[0], 0)  # Toon, Painted or Plain
			if duel.look_mode != want_look:
				duel.look_mode = want_look
				duel.look_changed.emit(want_look)
	duel.phase = s[1]
	if s[0] == "flurry":
		duel.flurry_dir = 7
		duel.flurry_count = 4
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
	if s[0] == "flurry":
		duel.phase_end_ms = duel.clock_ms + 500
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
	if shot == "map_fire":
		var f: Dictionary = run.active_fire()
		f["place"] = "mill"
		map.at = "greywater"
		for n in map.neighbours("greywater"):
			if n[1] == f.get("place", ""):
				map.select(n[1])
				return
		map.at = "hall"
		map.select("millbrook")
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


## Run screens: the hall, the pick-one panel, and duels with a run kit.
func _set_run(shot: String) -> void:
	choice.queue = []
	choice.current = {}
	choice.visible = false
	hub.visible = shot.begins_with("hall") or shot == "choice_drop"
	if shot == "hall_board":
		hub.tab = "Bounty board"
	elif shot == "hall_hero":
		hub.tab = "Hero"
	elif shot == "hall_draft":
		seed(11)
		hub.tab = "Wall"
		var opts := []
		for r in run.roll_draft():
			opts.append(hub.recruit_line(r))
		choice.ask("Recruits at the door", "No one carries the guild's name. Pick who joins.", opts)
	elif shot == "choice_drop":
		hub.tab = "Hero"
		var c: Dictionary = run.event_choice({"kind": "drop", "weapon": {"class": "spear", "rarity": 2, "traits": ["flip_bonus", "burning_finisher"]}})
		choice.ask(c["title"], c["body"], c["options"])
	var races := {"elf_break": "elf", "flurry": "elf", "dwarf_string": "dwarf", "orc_opening": "orc", "armoured_break": "human"}
	if races.has(shot):
		var keep: Dictionary = run.hero
		run.hero = run.make_recruit(races[shot])
		run.hero["weapons"] = [run.make_weapon("spear", 1), run.make_weapon("sword", 0)]
		run.hero["spells"] = ["Bolt", "Ward"]
		var base := "armoured" if shot == "armoured_break" else "bandit"
		var spec := {"base": base, "name": "Varka", "title": "the Red", "rank": 2, "mods": ["target", "warded"]} if shot == "armoured_break" else {"base": base, "mods": ["elite"]}
		duel.start_run_duel(spec, 80.0, run.duel_kit())
		run.hero = keep
		duel.elf_slots = {"magic": true, "w0": true}
		duel.dwarf_wind = 75.0
		duel.rage = 60.0
		duel.charges = 2.0
		duel.ward_hits = 1


