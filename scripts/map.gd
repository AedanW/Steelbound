extends Node2D
## Map traversal, first slice: a bare node graph. Tap a neighbouring place to
## preview the road, then play its chain of 3-5 encounters one at a time.
## Duels use the real duel scene; health carries between fights and hops.
## All numbers and places come from res://data/map.json.

signal opened
signal closed

enum Mode { HIDDEN, MAP, PREVIEW, CHAIN, DEAD }

const PANEL_W := 420.0
const NODE_R := 22.0
const TAP_R := 50.0

var data: Dictionary = {}
var places: Dictionary = {}  # id -> place
var roads: Array = []
var owners: Dictionary = {}

var mode: Mode = Mode.HIDDEN
var at := ""
var hp := 100.0
var max_hp := 100.0
var cleared: Dictionary = {}  # road key -> crossings left

# The hop being previewed or played
var sel_road: Dictionary = {}
var sel_to := ""
var chain: Array = []  # [{type, enemy, text, done}]
var step := 0
var banner := ""  # one line shown over the map (arrivals, defeats)

var duel = null  # set in _ready from the main scene, or by tests
var run = null  # run and world state (scripts/run.gd); null in the bare map test
var choice = null  # the shared pick-one panel
var hub = null  # the guild hall screen
var headlines: Array = []  # world news shown after a hop
var build_label := "dev build"
var press_in_map := false
var t_ms := 0.0


func _ready() -> void:
	data = _load_json("res://data/map.json")
	for p in data.get("places", []):
		places[p["id"]] = p
	roads = data.get("roads", [])
	owners = data.get("owners", {})
	at = str(data.get("home", "hall"))
	if duel == null:
		duel = get_node_or_null("../../HUD/Duel")
	if run == null:
		run = get_node_or_null("../../Run")
	if choice == null:
		choice = get_node_or_null("../../ChoiceLayer/Choice")
	if hub == null:
		hub = get_node_or_null("../../HallLayer/Hub")
	if duel != null:
		max_hp = duel.t("player_max_health")
		build_label = duel.build_label
		duel.duel_finished.connect(_on_duel_finished)
		duel.map_requested.connect(open)
	hp = max_hp
	if hub != null:
		hub.build_label = build_label
		hub.set_out.connect(open)
		hub.practice.connect(func(): hub.close(); close())
	if run != null:
		bind_run()
		# Wait until the hall and the choice panel are ready too.
		_route_start.call_deferred()
		return
	open()


func _route_start() -> void:
	if run.hero.is_empty() or at == str(data.get("home", "hall")):
		show_hall()
	else:
		open()


## Take position, cleared roads and health from the run (after loading or hiring).
func bind_run() -> void:
	at = str(run.world.get("at", data.get("home", "hall")))
	cleared = run.world["cleared"]
	if not run.hero.is_empty():
		max_hp = run.max_hp()
		hp = clampf(float(run.hero.get("hp", max_hp)), 1.0, max_hp)
		if float(run.hero.get("hp", -1)) <= 0.0:
			hp = max_hp


func _sync() -> void:
	if run != null and not run.hero.is_empty():
		run.hero["hp"] = hp
		run.world["at"] = at
		run.save_game()


## The guild hall screen over the map.
func show_hall() -> void:
	visible = false
	if duel != null:
		duel.show_menu()  # no duel runs behind the hall
	if hub != null:
		hub.open()


func _load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Missing data file: " + path)
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _process(delta: float) -> void:
	t_ms += delta * 1000.0
	if visible:
		queue_redraw()


# ---------------------------------------------------------------- state

func open() -> void:
	if hub != null:
		hub.close()
	if run != null and not run.hero.is_empty() and mode != Mode.CHAIN:
		bind_run()
	visible = true
	if mode == Mode.HIDDEN:
		mode = Mode.MAP
	if duel != null:
		duel.show_menu()
	opened.emit()


## Back to the duel practice menu.
func close() -> void:
	visible = false
	mode = Mode.HIDDEN
	sel_road = {}
	closed.emit()


func road_key(r: Dictionary) -> String:
	return "%s|%s" % [r["a"], r["b"]]


## [road, other place id] for every road touching this place.
func neighbours(id: String) -> Array:
	var out := []
	for r in roads:
		if r["a"] == id:
			out.append([r, r["b"]])
		elif r["b"] == id:
			out.append([r, r["a"]])
	return out


func road_between(a: String, b: String) -> Dictionary:
	for n in neighbours(a):
		if n[1] == b:
			return n[0]
	return {}


## Who the road's encounters roll from: its owner, or "cleared" while it's safe.
func road_owner(r: Dictionary) -> String:
	if int(cleared.get(road_key(r), 0)) > 0:
		return "cleared"
	if run == null:
		return str(r["owner"])
	var o: String = run.road_base_owner(r)
	return "friendly" if run.is_friendly(run.faction_of_owner(o)) else o


func place_owner(id: String) -> String:
	return run.place_owner(id) if run != null else str(places[id]["owner"])


func _pick(weights: Dictionary) -> String:
	var total := 0.0
	for k in weights:
		total += float(weights[k])
	var x := randf() * total
	for k in weights:
		x -= float(weights[k])
		if x <= 0.0:
			return k
	return weights.keys()[0]


func roll_chain(r: Dictionary) -> Array:
	var o: Dictionary = owners.get(road_owner(r), {})
	var n := randi_range(int(data.get("chain_min", 3)), int(data.get("chain_max", 5)))
	var out := []
	var enemy_w := {}
	for e in o.get("enemies", []):
		enemy_w[e[0]] = e[1]
	for i in n:
		var type := _pick(o.get("encounters", {"quiet": 1}))
		if (type == "duel" or type == "elite") and enemy_w.is_empty():
			type = "quiet"
		var e := {"type": type, "done": false, "enemy": "", "text": ""}
		match type:
			"duel", "elite":
				e["enemy"] = _pick(enemy_w)
				var fac := str(o.get("faction", ""))
				if run != null:
					e["spec"] = run.make_spec(e["enemy"], fac, type == "elite")
					e["spec"]["health_mult"] = run.spec_health_mult(e["spec"])
				elif type == "elite":
					e["spec"] = {"base": e["enemy"], "mods": ["elite"]}
			"rest":
				e["text"] = _line("rest_lines")
			"shop":
				e["text"] = _line("shop_lines")
			"cache":
				e["text"] = _line("cache_lines")
			_:
				e["text"] = _line("quiet_lines")
		out.append(e)
	return out


## The fire you took waits at the end of the road into its place.
func _add_target_step() -> void:
	if run == null:
		return
	var f: Dictionary = run.active_fire()
	if f.is_empty() or f.get("place", "") != sel_to:
		return
	var spec: Dictionary = f["target"].duplicate(true)
	spec["health_mult"] = run.spec_health_mult(spec)
	chain.append({"type": "target", "done": false, "enemy": spec["base"], "spec": spec, "fire": f["id"], "text": run.fire_text(f)})


func _line(key: String) -> String:
	var lines: Array = data.get(key, [""])
	return str(lines[randi() % lines.size()])


func count(type: String) -> int:
	return chain.filter(func(e): return e["type"] == type).size()


func preview_text() -> String:
	if sel_road.is_empty():
		return ""
	var o: Dictionary = owners.get(road_owner(sel_road), {})
	var parts := ["%s: %s" % [sel_road["name"], o.get("threat", "")]]
	for pair in [["target", "bounty target"], ["elite", "elite"], ["duel", "fight"], ["shop", "trader"], ["cache", "cache"], ["rest", "rest"], ["quiet", "quiet stretch"]]:
		var k := count(pair[0])
		if k > 0:
			parts.append("%d %s%s" % [k, pair[1], "" if k == 1 else ("es" if pair[1].ends_with("h") else "s")])
	return ", ".join(parts)


## Tap a place next to you to preview the road there.
func select(id: String) -> void:
	if mode != Mode.MAP and mode != Mode.PREVIEW:
		return
	var r := road_between(at, id)
	if r.is_empty():
		return
	sel_road = r
	sel_to = id
	chain = roll_chain(r)
	_add_target_step()
	mode = Mode.PREVIEW
	banner = ""


func cancel() -> void:
	if mode == Mode.PREVIEW:
		mode = Mode.MAP
		sel_road = {}


func go() -> void:
	if mode != Mode.PREVIEW:
		return
	mode = Mode.CHAIN
	step = 0
	_begin_step()


func _begin_step() -> void:
	var e: Dictionary = chain[step]
	match e["type"]:
		"rest":
			var heal := max_hp * float(data.get("rest_heal_frac", 0.3))
			hp = minf(max_hp, hp + heal)
			e["done"] = true
			_sync()
		"quiet":
			e["done"] = true
		"shop", "cache":
			if run == null:
				e["done"] = true


func current_enemy_name() -> String:
	var e: Dictionary = chain[step] if step < chain.size() else {}
	var spec: Dictionary = e.get("spec", {})
	if str(spec.get("name", "")) != "":
		return "%s %s" % [spec["name"], spec.get("title", "")]
	if duel != null:
		for en in duel.enemies:
			if en["id"] == e.get("enemy", ""):
				return str(en.get("name", en["id"]))
	return str(e.get("enemy", ""))


## The panel's button during a chain: fight the duel, or move on.
func advance() -> void:
	if mode != Mode.CHAIN:
		return
	var e: Dictionary = chain[step]
	if is_fight(e) and not e["done"]:
		_start_duel(e)
		return
	if (e["type"] == "shop" or e["type"] == "cache") and not e["done"]:
		e["done"] = true
		run.hero["hp"] = hp
		var evs: Array = [{"kind": "shop"}] if e["type"] == "shop" else run.cache_events()
		if choice != null:
			choice.present(run, evs, func(): hp = minf(float(run.hero["hp"]), run.max_hp()); max_hp = run.max_hp(); _sync())
		return
	step += 1
	if step >= chain.size():
		_arrive()
	else:
		_begin_step()


func is_fight(e: Dictionary) -> bool:
	return e["type"] in ["duel", "elite", "target"]


func _start_duel(e: Dictionary) -> void:
	visible = false
	if duel != null:
		var kit: Dictionary = run.duel_kit() if run != null and not run.hero.is_empty() else {}
		duel.start_run_duel(e.get("spec", e["enemy"]), hp, kit)


func _on_duel_finished(won: bool, player_hp: float) -> void:
	visible = true
	if mode != Mode.CHAIN:
		return
	var e: Dictionary = chain[step]
	if won:
		hp = maxf(1.0, player_hp)
		e["done"] = true
		e["text"] = "Won. %d health left." % int(ceil(hp))
		if run != null and not run.hero.is_empty():
			var res: Dictionary = duel.result() if duel != null else {"hp": hp}
			res["hp"] = hp
			var events: Array = run.on_duel_won(e.get("spec", {"base": e["enemy"]}), res)
			if e["type"] == "target":
				var f: Dictionary = run.fire(str(e.get("fire", "")))
				if not f.is_empty():
					run.complete_fire(f)
					e["text"] = "The bounty is settled."
			if choice != null:
				choice.present(run, events, func(): hp = minf(float(run.hero["hp"]), run.max_hp()); max_hp = run.max_hp(); _sync())
	else:
		mode = Mode.DEAD
		banner = "You fell on the %s." % sel_road.get("name", "road")
		if run != null and not run.hero.is_empty():
			var n: Dictionary = run.on_death(e.get("spec", {"base": e["enemy"]}))
			banner = "You fell on the %s. %s %s is now a rank %d nemesis." % [sel_road.get("name", "road"), n["name"], n["title"], int(n["rank"])]


func _arrive() -> void:
	var key := road_key(sel_road)
	if int(cleared.get(key, 0)) > 0:
		cleared[key] = int(cleared[key]) - 1
	elif count("duel") > 0:
		cleared[key] = int(data.get("cleared_crossings", 3))
	at = sel_to
	if at == str(data.get("home", "hall")):
		hp = max_hp
	banner = "Arrived at %s." % places[at]["name"]
	sel_road = {}
	chain = []
	mode = Mode.MAP
	if run != null and not run.hero.is_empty():
		headlines = run.world_turn()
		max_hp = run.max_hp()
		_sync()
		if at == str(data.get("home", "hall")):
			show_hall()


## After a defeat: back to the guild hall at full health (stands in for a run ending).
func return_home() -> void:
	at = str(data.get("home", "hall"))
	hp = max_hp
	sel_road = {}
	chain = []
	mode = Mode.MAP
	banner = "Back at the guild hall. Your badge goes on the wall."
	if run != null:
		show_hall()


# ---------------------------------------------------------------- layout

func _graph_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(70, 110), Vector2(size.x - PANEL_W - 120, size.y - 170))


func place_pos(id: String) -> Vector2:
	var g := _graph_rect()
	var p: Array = places[id]["pos"]
	return g.position + Vector2(p[0], p[1]) * g.size


func _panel_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x - PANEL_W - 30, 30), Vector2(PANEL_W, size.y - 60))


## The panel's main button (Go / Fight / Continue / Back to the hall).
func main_button_rect() -> Rect2:
	var p := _panel_rect()
	return Rect2(p.position + Vector2(24, p.size.y - 96), Vector2(p.size.x - 48, 72))


func cancel_button_rect() -> Rect2:
	var p := _panel_rect()
	return Rect2(p.position + Vector2(24, p.size.y - 180), Vector2(p.size.x - 48, 64))


func practice_button_rect() -> Rect2:
	var p := _panel_rect()
	return Rect2(p.position + Vector2(24, p.size.y - 96), Vector2(p.size.x - 48, 72))


func _main_label() -> String:
	match mode:
		Mode.PREVIEW:
			return "Set out"
		Mode.CHAIN:
			var e: Dictionary = chain[step]
			if is_fight(e) and not e["done"]:
				return "Fight"
			if e["type"] == "shop" and not e["done"]:
				return "Trade"
			if e["type"] == "cache" and not e["done"]:
				return "Search"
			return "Arrive" if step == chain.size() - 1 else "Continue"
		Mode.DEAD:
			return "Back to the guild hall"
	return ""


# ---------------------------------------------------------------- input

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			press_in_map = true
		elif press_in_map:
			press_in_map = false
			tap_at(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton or event is InputEventScreenDrag or event is InputEventMouseMotion:
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ENTER, KEY_SPACE:
				if mode == Mode.PREVIEW:
					go()
				elif mode == Mode.CHAIN:
					advance()
				elif mode == Mode.DEAD:
					return_home()
			KEY_ESCAPE:
				cancel()
			KEY_P:
				if mode == Mode.MAP:
					close()
		get_viewport().set_input_as_handled()


func tap_at(p: Vector2) -> void:
	match mode:
		Mode.PREVIEW:
			if main_button_rect().has_point(p):
				go()
				return
			if cancel_button_rect().has_point(p):
				cancel()
				return
		Mode.CHAIN:
			if main_button_rect().has_point(p):
				advance()
			return
		Mode.DEAD:
			if main_button_rect().has_point(p):
				return_home()
			return
		Mode.MAP:
			if practice_button_rect().has_point(p):
				if run != null and at == str(data.get("home", "hall")):
					show_hall()
				else:
					close()
				return
	# A place: the nearest within reach.
	var best := ""
	var best_d := TAP_R
	for id in places:
		var d := p.distance_to(place_pos(id))
		if d < best_d:
			best_d = d
			best = id
	if best == "" or best == at:
		cancel()
	elif not road_between(at, best).is_empty():
		select(best)


# ---------------------------------------------------------------- drawing

func _col(owner_id: String, a := 1.0) -> Color:
	var c: Array = owners.get(owner_id, {}).get("color", [0.8, 0.8, 0.8])
	return Color(c[0], c[1], c[2], a)


func _draw() -> void:
	var size := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.07, 0.075, 0.1))

	var pulse := 0.5 + 0.5 * sin(t_ms / 220.0)
	var near := {}
	for n in neighbours(at):
		near[n[1]] = true

	# Roads: owner colour; cleared roads dashed white; roads from here brighter.
	for r in roads:
		var a := place_pos(r["a"])
		var b := place_pos(r["b"])
		var from_here: bool = r["a"] == at or r["b"] == at
		var is_sel: bool = not sel_road.is_empty() and road_key(r) == road_key(sel_road)
		var owner_id := road_owner(r)
		if is_sel:
			draw_line(a, b, Color(1, 1, 1, 0.9), 9.0, true)
		if owner_id == "cleared":
			draw_dashed_line(a, b, Color(0.9, 0.9, 0.9, 0.75 if from_here else 0.4), 4.0, 14.0)
		else:
			draw_line(a, b, _col(owner_id, 0.85 if from_here else 0.35), 5.0 if from_here else 3.0, true)

	# Places
	for id in places:
		var pl: Dictionary = places[id]
		var c := place_pos(id)
		var reachable: bool = near.has(id) and (mode == Mode.MAP or mode == Mode.PREVIEW)
		if reachable:
			draw_arc(c, NODE_R + 8 + 4 * pulse, 0, TAU, 40, Color(1, 1, 1, 0.25 + 0.35 * pulse), 2.5, true)
		draw_circle(c, NODE_R, _col(place_owner(id), 0.9 if (reachable or id == at) else 0.45))
		_draw_fire_marker(c, id, font)
		draw_arc(c, NODE_R, 0, TAU, 40, Color(0, 0, 0, 0.6), 2.0, true)
		if id == sel_to and not sel_road.is_empty():
			draw_arc(c, NODE_R + 6, 0, TAU, 40, Color(1, 1, 1, 0.95), 3.0, true)
		if id == at:
			draw_arc(c, NODE_R + 7, 0, TAU, 40, Color(1, 0.82, 0.35), 4.0, true)
			draw_circle(c, 8, Color(1, 0.85, 0.4))
		var label_col := Color(1, 1, 1, 0.95 if (reachable or id == at) else 0.55)
		draw_string(font, c + Vector2(-110, NODE_R + 26), str(pl["name"]), HORIZONTAL_ALIGNMENT_CENTER, 220, 18, label_col)

	# Top bar: health and where you are
	var hb := Rect2(Vector2(70, 34), Vector2(320, 22))
	draw_rect(hb, Color(1, 1, 1, 0.1))
	draw_rect(Rect2(hb.position, Vector2(hb.size.x * clampf(hp / max_hp, 0, 1), hb.size.y)), Color(0.3, 0.8, 0.5))
	draw_string(font, hb.position + Vector2(8, 17), "Health %d / %d" % [int(ceil(hp)), int(max_hp)], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.95))
	draw_string(font, Vector2(410, 52), "At %s" % places[at]["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(1, 0.85, 0.5))
	if run != null and not run.hero.is_empty():
		var h: Dictionary = run.hero
		draw_string(font, Vector2(70, 24), "%s · %s · age %d · level %d · %d coin · month %d" % [h["name"], run.races.get(h["race"], {}).get("name", ""), int(h["age"]), int(h["level"]), int(h["coin"]), int(run.world["month"])], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.6))
	if banner != "" and mode != Mode.CHAIN:
		var line := banner
		if not headlines.is_empty() and mode == Mode.MAP:
			line += "  News: " + "  ".join(headlines)
		draw_string(font, Vector2(70, 92), line, HORIZONTAL_ALIGNMENT_LEFT, size.x - PANEL_W - 120, 18, Color(1, 1, 1, 0.8))
	draw_string(font, Vector2(48, size.y - 22), build_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.35))

	_draw_panel(font)

	if size.x < size.y:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.05, 0.08, 0.95))
		draw_string(font, Vector2(0, size.y / 2.0), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, size.x, 36)


func _button(r: Rect2, label: String, font: Font, strong := true) -> void:
	draw_rect(r, Color(1, 0.8, 0.4, 0.22 if strong else 0.08))
	draw_rect(r, Color(1, 0.8, 0.4, 0.9 if strong else 0.5), false, 2.0)
	draw_string(font, r.position + Vector2(0, r.size.y / 2.0 + 10), label, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 28, Color(1, 1, 1, 0.95))


func _draw_panel(font: Font) -> void:
	var p := _panel_rect()
	draw_rect(p, Color(1, 1, 1, 0.05))
	draw_rect(p, Color(1, 1, 1, 0.15), false, 1.5)
	var x := p.position.x + 24
	var wdt := p.size.x - 48
	var y := p.position.y + 50
	match mode:
		Mode.MAP:
			draw_string(font, Vector2(x, y), "Travel", HORIZONTAL_ALIGNMENT_LEFT, wdt, 32, Color(1, 0.85, 0.5))
			var hint := "Tap a glowing place next to you to see the road there."
			if run != null and not run.active_fire().is_empty():
				hint = run.fire_text(run.active_fire())
			draw_multiline_string(font, Vector2(x, y + 44), hint, HORIZONTAL_ALIGNMENT_LEFT, wdt, 20, 4, Color(1, 1, 1, 0.75))
			_draw_legend(font, x, y + 150)
			_button(practice_button_rect(), "Guild hall" if run != null and at == str(data.get("home", "hall")) else "Practice duels", font, false)
		Mode.PREVIEW:
			draw_string(font, Vector2(x, y), "To %s" % places[sel_to]["name"], HORIZONTAL_ALIGNMENT_LEFT, wdt, 30, Color(1, 0.85, 0.5))
			draw_multiline_string(font, Vector2(x, y + 44), preview_text(), HORIZONTAL_ALIGNMENT_LEFT, wdt, 22, 4, Color(1, 1, 1, 0.9))
			var o_id := road_owner(sel_road)
			draw_string(font, Vector2(x, y + 160), "Held by: %s" % owners.get(o_id, {}).get("name", o_id), HORIZONTAL_ALIGNMENT_LEFT, wdt, 20, _col(o_id))
			_draw_chain_row(Vector2(x, y + 200), wdt, false)
			_button(cancel_button_rect(), "Cancel", font, false)
			_button(main_button_rect(), _main_label(), font)
		Mode.CHAIN:
			draw_string(font, Vector2(x, y), sel_road.get("name", ""), HORIZONTAL_ALIGNMENT_LEFT, wdt, 30, Color(1, 0.85, 0.5))
			draw_string(font, Vector2(x, y + 36), "Step %d of %d to %s" % [step + 1, chain.size(), places[sel_to]["name"]], HORIZONTAL_ALIGNMENT_LEFT, wdt, 18, Color(1, 1, 1, 0.6))
			_draw_chain_row(Vector2(x, y + 70), wdt, true)
			var e: Dictionary = chain[step]
			var title := ""
			var body: String = e["text"]
			match e["type"]:
				"duel", "elite", "target":
					title = "%s blocks the road" % current_enemy_name()
					if e["type"] == "target":
						title = "Settle it: %s" % current_enemy_name()
					elif e["type"] == "elite":
						title = "Elite: %s" % current_enemy_name()
					if not e["done"]:
						body = "No way round. Fight with %d health." % int(ceil(hp))
				"shop":
					title = "Trader"
				"cache":
					title = "Something left behind"
				"rest":
					title = "Rest"
					body += "\nHealed to %d." % int(ceil(hp))
				_:
					title = "The road"
			draw_string(font, Vector2(x, y + 190), title, HORIZONTAL_ALIGNMENT_LEFT, wdt, 26, Color(1, 1, 1, 0.95))
			draw_multiline_string(font, Vector2(x, y + 228), body, HORIZONTAL_ALIGNMENT_LEFT, wdt, 20, 5, Color(1, 1, 1, 0.75))
			_button(main_button_rect(), _main_label(), font)
		Mode.DEAD:
			draw_string(font, Vector2(x, y), "Defeated", HORIZONTAL_ALIGNMENT_LEFT, wdt, 34, Color(1, 0.4, 0.35))
			draw_multiline_string(font, Vector2(x, y + 46), banner, HORIZONTAL_ALIGNMENT_LEFT, wdt, 22, 3, Color(1, 1, 1, 0.85))
			_button(main_button_rect(), _main_label(), font)


func _draw_legend(font: Font, x: float, y: float) -> void:
	for id in ["guild", "town", "bandit", "orc", "cult", "rival", "wilds", "friendly"]:
		if not owners.has(id):
			continue
		draw_line(Vector2(x, y - 6), Vector2(x + 36, y - 6), _col(id), 5.0)
		draw_string(font, Vector2(x + 50, y), "%s  (%s)" % [owners[id]["name"], owners[id]["threat"]], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.75))
		y += 26
	draw_dashed_line(Vector2(x, y - 6), Vector2(x + 36, y - 6), Color(0.9, 0.9, 0.9), 4.0, 10.0)
	draw_string(font, Vector2(x + 50, y), "Cleared, safe for a few crossings", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, 0.75))


## The chain as a row of marks: fight (red square), rest (green), quiet (grey).
## Past steps dim, the current one is ringed. In a preview all show plainly.
func _draw_chain_row(pos: Vector2, wdt: float, playing: bool) -> void:
	var n := chain.size()
	var gap := minf(72.0, wdt / maxf(n, 1))
	for i in n:
		var e: Dictionary = chain[i]
		var c := pos + Vector2(gap * 0.5 + i * gap, 22)
		var a := 1.0
		if playing and i < step:
			a = 0.35
		match e["type"]:
			"duel":
				draw_rect(Rect2(c - Vector2(16, 16), Vector2(32, 32)), Color(0.9, 0.35, 0.3, a))
			"elite":
				draw_rect(Rect2(c - Vector2(16, 16), Vector2(32, 32)), Color(0.9, 0.35, 0.3, a))
				draw_rect(Rect2(c - Vector2(20, 20), Vector2(40, 40)), Color(1, 0.8, 0.3, a), false, 3.0)
			"target":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -22), c + Vector2(22, 0), c + Vector2(0, 22), c + Vector2(-22, 0)]), Color(1, 0.75, 0.2, a))
			"shop":
				draw_circle(c, 15, Color(0.95, 0.85, 0.3, a))
			"cache":
				draw_rect(Rect2(c - Vector2(12, 10), Vector2(24, 20)), Color(0.75, 0.6, 0.4, a))
			"rest":
				draw_circle(c, 16, Color(0.4, 0.85, 0.5, a))
			_:
				draw_circle(c, 9, Color(0.75, 0.75, 0.8, a))
		if playing and i == step:
			draw_arc(c, 26, 0, TAU, 32, Color(1, 0.85, 0.4), 3.0, true)
		if i < n - 1:
			draw_line(c + Vector2(22, 0), c + Vector2(gap - 22, 0), Color(1, 1, 1, 0.2), 2.0)
	var font := ThemeDB.fallback_font
	draw_string(font, pos + Vector2(0, 70), "red: fight (gold ring elite)  diamond: bounty  yellow: trader  brown: cache  green: rest", HORIZONTAL_ALIGNMENT_LEFT, wdt, 13, Color(1, 1, 1, 0.45))


## Places with a fire: a red "!" (gold for the one you took).
func _draw_fire_marker(c: Vector2, id: String, font: Font) -> void:
	if run == null:
		return
	for f in run.world.get("fires", []):
		if f.get("place", "") == id:
			var mine: bool = f["id"] == run.world.get("active_fire", "")
			var col := Color(1, 0.8, 0.3) if mine else Color(1, 0.35, 0.3)
			var p := c + Vector2(NODE_R + 4, -NODE_R - 4)
			draw_circle(p, 12, col)
			draw_string(font, p + Vector2(-6, 7), "!", HORIZONTAL_ALIGNMENT_CENTER, 12, 20, Color(0, 0, 0))
			return
