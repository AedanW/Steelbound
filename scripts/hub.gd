extends Node2D
## The guild hall: draft a recruit, pick a fire from the bounty board, look at
## the hero, upgrade weapons at the smith, learn from retired heroes, read the
## wall, retire, or set out onto the map. Plain text and big buttons.

signal set_out
signal practice

const TABS := ["Bounty board", "Hero", "Smith", "Trainers", "Wall"]

var run = null
var choice = null
var tab := "Bounty board"
var press_inside := false
var build_label := "dev build"


func _init() -> void:
	visible = false


func _ready() -> void:
	if run == null:
		run = get_node_or_null("/root/Main/Run")
	if choice == null:
		choice = get_node_or_null("/root/Main/ChoiceLayer/Choice")


func open() -> void:
	visible = true
	if run != null and run.hero.is_empty():
		draft()
	queue_redraw()


func close() -> void:
	visible = false


func draft() -> void:
	if choice == null or choice.is_open():
		return
	var opts := []
	for r in run.roll_draft():
		opts.append(recruit_line(r))
	choice.ask("Recruits at the door", "No one carries the guild's name. Pick who joins.", opts, func(i: int):
		run.hire(i)
		tab = "Hero"
		queue_redraw())


func recruit_line(r: Dictionary) -> String:
	var rd: Dictionary = run.races.get(r["race"], {})
	var tech: String = run.trait_name(r["techniques"][0]) if not r["techniques"].is_empty() else ""
	var arm := ""
	for a in run.loot.get("armour", []):
		if a["id"] == r["armour"]:
			arm = a["name"]
	return "%s, %s, %d. %s, %s, %s, %s." % [r["name"], rd.get("name", r["race"]), int(r["age"]), run.weapon_name(r["weapons"][0]), ", ".join(r["spells"]), tech, arm]


# ---------------------------------------------------------------- buttons

## Every button on screen: [{label, rect, action}]. Drawing, taps and tests
## all use this list.
func buttons() -> Array:
	var out := []
	var size := get_viewport_rect().size
	var x := 40.0
	var y := 120.0
	if run == null:
		return out
	if run.hero.is_empty():
		out.append({"label": "Draft recruits", "rect": Rect2(x, y, 260, 64), "action": draft})
		y += 80
	else:
		for t in TABS:
			out.append({"label": t, "rect": Rect2(x, y, 260, 56), "action": func(): tab = t; queue_redraw()})
			y += 66
		y += 14
		out.append({"label": "Set out", "rect": Rect2(x, y, 260, 64), "action": func(): set_out.emit()})
		y += 80
	out.append({"label": "Practice duels", "rect": Rect2(x, size.y - 170, 260, 50), "action": func(): practice.emit()})
	if not run.hero.is_empty():
		out.append({"label": "Retire", "rect": Rect2(x, size.y - 110, 125, 50), "action": confirm_retire})
	out.append({"label": "Reset", "rect": Rect2(x + 135, size.y - 110, 125, 50), "action": confirm_reset})
	if not run.hero.is_empty():
		out += _tab_buttons()
	return out


func _content_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(340, 110), Vector2(size.x - 380, size.y - 150))


func _tab_buttons() -> Array:
	var out := []
	var c := _content_rect()
	var x := c.position.x + 24
	var wdt := c.size.x - 48
	var y := c.position.y + 70
	match tab:
		"Bounty board":
			for f in run.world.get("fires", []):
				var id: String = f["id"]
				out.append({"label": run.fire_text(f), "rect": Rect2(x, y, wdt, 64), "action": func(): run.choose_fire(id); queue_redraw(), "active": id == run.world.get("active_fire", "")})
				y += 76
		"Hero":
			if int(run.hero.get("points", 0)) > 0:
				out.append({"label": "Spend %d stat point%s" % [int(run.hero["points"]), "" if int(run.hero["points"]) == 1 else "s"], "rect": Rect2(x, c.position.y + c.size.y - 84, 360, 60), "action": spend_point})
		"Smith":
			for i in run.hero.get("weapons", []).size():
				var cost: int = run.smith_cost(i)
				var label := "%s: upgrade for %d coin" % [run.weapon_line(run.hero["weapons"][i]), cost] if cost >= 0 else "%s: legendary, done" % run.weapon_line(run.hero["weapons"][i])
				var idx: int = i
				out.append({"label": label, "rect": Rect2(x, y, wdt, 64), "action": func(): smith(idx)})
				y += 76
		"Trainers":
			var tr: Array = run.world.get("trainers", [])
			for i in tr.size():
				var idx: int = i
				out.append({"label": "%s teaches %s (%d coin)" % [tr[i]["name"], run.trait_name(tr[i]["technique"]), int(run.loot.get("trainer_cost", 40))], "rect": Rect2(x, y, wdt, 64), "action": func(): run.train(idx); queue_redraw()})
				y += 76
	return out


func press(label: String) -> bool:
	for b in buttons():
		if b["label"] == label:
			b["action"].call()
			return true
	return false


func spend_point() -> void:
	choice.present(run, [{"kind": "level"}], queue_redraw)


func smith(i: int) -> void:
	var tr: String = run.smith_upgrade(i)
	var msg := "The smith reforges it. New trait: %s." % run.trait_name(tr) if tr != "" else "Not enough coin, or nothing left to add."
	choice.ask("Smith", msg, ["Continue"])


func confirm_retire() -> void:
	choice.ask("Retire %s?" % run.hero.get("name", ""), "They hang up their blade here. Their technique stays as a trainer in the hall, and a new recruit takes their place.", ["Retire", "Not yet"], func(i: int):
		if i == 0:
			run.retire()
			tab = "Wall"
			draft()
		queue_redraw())


func confirm_reset() -> void:
	choice.ask("Start a new world?", "Wipes the map, the factions, the wall and the hero.", ["Wipe and start over", "Cancel"], func(i: int):
		if i == 0:
			run.reset_world()
			draft()
		queue_redraw())


func _input(event: InputEvent) -> void:
	if not visible or (choice != null and choice.is_open()):
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			press_inside = true
		elif press_inside:
			press_inside = false
			for b in buttons():
				if (b["rect"] as Rect2).has_point(event.position):
					b["action"].call()
					break
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton or event is InputEventScreenDrag or event is InputEventMouseMotion or event is InputEventKey:
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if visible:
		queue_redraw()


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if run == null:
		return
	var size := get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var gold := Color(1, 0.85, 0.5)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.07, 0.06))
	draw_string(font, Vector2(40, 64), "Guild hall", HORIZONTAL_ALIGNMENT_LEFT, -1, 38, gold)
	var h: Dictionary = run.hero
	if not h.is_empty():
		var rd: Dictionary = run.races.get(h["race"], {})
		draw_string(font, Vector2(260, 64), "%s, %s, age %d · level %d · %d coin · health %d / %d · month %d" % [h["name"], rd.get("name", h["race"]), int(h["age"]), int(h["level"]), int(h["coin"]), int(ceil(float(h["hp"]))), int(run.max_hp()), int(run.world["month"])], HORIZONTAL_ALIGNMENT_LEFT, size.x - 300, 20, Color(1, 1, 1, 0.8))
	for b in buttons():
		var r: Rect2 = b["rect"]
		var hot: bool = b.get("active", false) or b["label"] == tab
		draw_rect(r, Color(1, 0.8, 0.4, 0.25 if hot else 0.08))
		draw_rect(r, Color(1, 0.8, 0.4, 0.9 if hot else 0.45), false, 2.0)
		draw_multiline_string(font, r.position + Vector2(14, minf(r.size.y / 2.0 + 7, 30)), b["label"], HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 28, 19, 2, Color(1, 1, 1, 0.95))
	if h.is_empty():
		_draw_wall(font, _content_rect(), "The guild has no one in the field.")
	else:
		_draw_tab(font)
	draw_string(font, Vector2(40, size.y - 22), build_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.35))
	if size.x < size.y:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.05, 0.08, 0.95))
		draw_string(font, Vector2(0, size.y / 2.0), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, size.x, 36)


func _lines(font: Font, pos: Vector2, wdt: float, lines: Array, fs := 19) -> float:
	var y := pos.y
	for l in lines:
		draw_multiline_string(font, Vector2(pos.x, y), str(l), HORIZONTAL_ALIGNMENT_LEFT, wdt, fs, 3, Color(1, 1, 1, 0.82))
		y += fs + 10 + 22 * int(font.get_string_size(str(l), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x / maxf(wdt, 1))
	return y


func _draw_tab(font: Font) -> void:
	var c := _content_rect()
	draw_rect(c, Color(1, 1, 1, 0.04))
	draw_rect(c, Color(1, 1, 1, 0.12), false, 1.5)
	var x := c.position.x + 24
	var wdt := c.size.x - 48
	draw_string(font, Vector2(x, c.position.y + 44), tab, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color(1, 0.85, 0.5))
	var y := c.position.y + 70
	var h: Dictionary = run.hero
	match tab:
		"Bounty board":
			var n: int = run.world.get("fires", []).size()
			y += n * 76 + 10
			var lines := ["Tap a fire to take it, then Set out. Its target waits on the last road into that place. The others play out while you travel."]
			var heads: Array = run.world.get("headlines", [])
			if not heads.is_empty():
				lines.append("News: " + "  ".join(heads))
			_lines(font, Vector2(x, y + 10), wdt, lines, 18)
		"Hero":
			var rd: Dictionary = run.races.get(h["race"], {})
			var st: Dictionary = h.get("stats", {})
			var lines := [
				"%s the %s. %s" % [h["name"], str(rd.get("name", "")).to_lower(), rd.get("ability", "")],
				"Weapons: " + ", ".join(h.get("weapons", []).map(func(w): return run.weapon_line(w))),
				"Spells (%d slots): %s" % [run.spell_slots(), ", ".join(h.get("spells", []))],
				"Techniques: " + ", ".join(h.get("techniques", []).map(func(t): return "%s (%s)" % [run.trait_name(t), run.traits.get(t, {}).get("text", "")])),
				"Armour: %s (+%d health, %s)" % [run.armour_def().get("name", "none"), int(run.armour_def().get("health", 0)), run.trait_name(run.armour_def().get("trait", ""))],
				"Physique %d · Magic %d · Toughness %d · Speed %d · XP %d / %d" % [int(st.get("physique", 0)), int(st.get("magic", 0)), int(st.get("toughness", 0)), int(st.get("speed", 0)), int(h["xp"]), int(run.prog.get("xp_per_level", 30)) * int(h["level"])],
				"Ailments: " + (", ".join(run.ailment_names()) if not h.get("ailments", []).is_empty() else "none yet"),
			]
			_lines(font, Vector2(x, y + 6), wdt, lines, 18)
		"Smith":
			var n: int = h.get("weapons", []).size()
			_lines(font, Vector2(x, y + n * 76 + 16), wdt, ["Each upgrade raises rarity one step and rolls one new trait. Legendary is the cap.", "When you swap a weapon for a found one, you can graft one trait across."], 18)
		"Trainers":
			var n: int = run.world.get("trainers", []).size()
			if n == 0:
				_lines(font, Vector2(x, y + 10), wdt, ["No retired heroes yet. A hero who retires here stays on as a trainer and teaches their technique."], 18)
		"Wall":
			_draw_wall(font, c, "")


func _draw_wall(font: Font, c: Rect2, lead: String) -> void:
	var x := c.position.x + 24
	var wdt := c.size.x - 48
	var lines := []
	if lead != "":
		lines.append(lead)
	var wall: Array = run.world.get("wall", [])
	if wall.is_empty():
		lines.append("The wall is bare.")
	for b in wall.slice(maxi(0, wall.size() - 6)):
		if b["how"] == "retired":
			lines.append("%s (%s), retired at %d, level %d." % [b["name"], b["race"], int(b["age"]), int(b["level"])])
		else:
			lines.append("%s (%s), fell at %d, level %d. Killed by %s." % [b["name"], b["race"], int(b["age"]), int(b["level"]), b["by"]])
	var nem: Array = run.world.get("nemeses", []).filter(func(n): return n.get("alive", true))
	if not nem.is_empty():
		lines.append("Nemeses at large: " + "; ".join(nem.map(func(n): return "%s %s, rank %d%s" % [n["name"], n["title"], int(n["rank"]), (" (" + ", ".join(n.get("adapt", [])) + ")") if not n.get("adapt", []).is_empty() else ""])))
	_lines(font, Vector2(x, c.position.y + 80), wdt, lines, 18)
