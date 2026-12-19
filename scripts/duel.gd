extends Node2D
## One-enemy swipe duel: parry strike strings, cast spells in openings,
## break posture for free hits. All numbers come from res://data/*.json.

signal strike_resolved(dir: int, parried: bool, perfect: bool)
signal attack_hit(dir: int)
signal attack_blocked(dir: int)  # a prompt flick the enemy blocks
signal weapon_swapped(weapon_id: String)
signal enemy_chosen(enemy: Dictionary)
signal spell_cast(spell_name: String)
signal fizzled
signal exploded
## Run mode: a duel launched from the map ended (tap after WON or LOST).
signal duel_finished(won: bool, player_hp: float)
signal map_requested
## The player's weapons changed (a run kit or back to the practice loadout).
signal loadout_changed
signal look_changed(mode: int)  # 0 toon, 1 painted, 2 plain (models with a "look")
signal compare_changed(on: bool, tint: int)  # Practice menu > Compare looks
signal compare_pose_changed(rest: bool)  # Compare looks: Guard (the game's idle) or Rest (the bare model)

## SETTLE: a strike was parried early; its swing still plays out to impact
## before the opening starts.
## MENU: picking an enemy before a duel.
## FLURRY: the elf's streaming quick-time chain.
enum Phase { PAUSE, STRING, OPENING, BREAK, WON, LOST, SETTLE, MENU, FLURRY }

const DIR_NAMES := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]

var tuning: Dictionary = {}
var spells: Array = []  # the spells usable this duel
var all_spells: Array = []
var enemies: Array = []
var modifiers: Dictionary = {}  # enemies.json modifiers (elite, warded, ...)
var enemy_def: Dictionary = {}  # the chosen enemy; its "tuning" overrides tuning.json
var run_mode := false  # this duel was started from the map; ending it returns there
var practice_weapons: Array = []

# The hero's kit in a run duel (run.gd duel_kit()); empty in practice duels.
var kit: Dictionary = {}
var charges := 0.0
var ward_hits := 0
var enchant_hits := 0
var enchant_debuff := ""
var perfect_streak := 0
var hits_this_string := 0
var shrug_used := false
var hit_hist: Array = []  # last flick directions in this opening or break
var chain_count := 0  # dagger flow: combos finished in this break
var last_finisher_ms := -INF
var armour_mult := 1.0  # enemy armour: weapon damage multiplier until stripped
var feint_at_ms := -1.0
var feint_dir := 0
var stats := {"spells": 0, "hits": 0}  # how the player fought, for nemesis adaptations
var ability_used := false
# Elf: weave slots and the flurry
var elf_slots: Dictionary = {}
var elf_last := ""
var flurry_dir := 0
var flurry_count := 0
# Dwarf: second wind
var dwarf_wind := 0.0
# Orc: rage and berserk
var rage := 0.0
var berserk_until := -1.0

# Weapons: two slots (data/weapons.json "loadout"); combos are the current one's.
var weapons: Array = []
var weapon_idx := 0
var swap_ready_ms := 0.0
var swap_bonus_armed := false

# Human racial: the combo bar fills with combo inputs; spending it empowers the next combo.
var human_bar := 0.0
var empowered := 0.0  # bar spent and waiting for the next combo to land

var phase: Phase = Phase.PAUSE
var clock_ms := 0.0
var phase_end_ms := 0.0

var player_hp := 0.0
var enemy_hp := 0.0
var posture := 0.0

# Current string
var strikes_left := 0
var strike_dir := 0
var windup_start_ms := 0.0
var impact_ms := 0.0
var perfects_this_string := 0
var missed_this_string := false

# Debuffs on the enemy (clock_ms they run out)
var burn_until := -1.0
var next_burn_tick := 0.0
var shock_until := -1.0

# Short-lived screen effects: {"fx": name, "t0": clock_ms, "dur": ms}
var effects: Array = []

# The most recently resolved strike, so its swing can finish on screen.
var last_dir := 0
var last_impact_ms := -INF

# Opening / casting
var casting := false
var cast_input: Array = []
var combos: Array = []
var combo_input: Array = []
# Opening quick-time prompt: random directions to flick in order.
var qte_seq: Array = []  # direction indices
var qte_pos := 0
var opening_start_ms := 0.0

# Touch tracking
var touch_start := Vector2.ZERO
var touch_active := false
var stroke := PackedVector2Array()

# Feedback
var message := ""
var message_until_ms := 0.0
var flash_color := Color.TRANSPARENT
var flash_until_ms := 0.0

# Set by the 3D arena each frame. When has_3d is false, the 2D placeholder enemy is drawn.
var has_3d := false
var enemy_screen_pos := Vector2.ZERO
var show_guide := true
var look_mode := 1  # Painted by default
var comparing := false  # the Compare looks screen is up (phase stays MENU)
var compare_tint := 0
var compare_rest := false
const LOOK_NAMES := ["Toon", "Painted", "Plain"]
const HUD_OUTLINE := Color(0.08, 0.03, 0.07, 0.85)  # dark plum, never pure black
var build_label := "dev build"
var player_screen_pos := Vector2.ZERO
var fizzle_read: Array = []  # what a fizzled stroke was read as, shown under "Fizzle"
# Swipe feedback: how the last swipe was read and what it did (gold right,
# red wrong, white hit, grey ignored), shown briefly at the bottom of the screen.
var read_dir := -1
var read_ms := -INF
var read_col := Color.WHITE


func _ready() -> void:
	tuning = _load_json("res://data/tuning.json")
	all_spells = _load_json("res://data/spells.json").get("spells", [])
	spells = all_spells
	var edata := _load_json("res://data/enemies.json")
	enemies = edata.get("enemies", [])
	modifiers = edata.get("modifiers", {})
	if not enemies.is_empty():
		enemy_def = enemies[0]
	var wdata := _load_json("res://data/weapons.json")
	for id in wdata.get("loadout", []):
		for wpn in wdata.get("weapons", []):
			if wpn["id"] == id:
				practice_weapons.append(wpn)
	weapons = practice_weapons
	show_guide = bool(tuning.get("show_guide", true))
	# Written by the web build workflow; absent when running locally.
	if FileAccess.file_exists("res://data/build.json"):
		build_label = str(_load_json("res://data/build.json").get("label", build_label))
	_reset()


func _load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Missing data file: " + path)
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func t(key: String) -> float:
	var et: Dictionary = enemy_def.get("tuning", {})
	var v := float(et[key]) if et.has(key) else float(tuning.get(key, 0))
	# The hero's stats and ailments nudge player-side numbers (run duels only).
	return v + float(kit.get("tuning_add", {}).get(key, 0.0))


## The player's maximum health: the hero's in a run, tuning.json in practice.
func pmax() -> float:
	return float(kit.get("max_hp", t("player_max_health")))


## A trait the player has now: techniques, armour, or the current weapon's.
func _has(id: String) -> bool:
	return id in kit.get("traits", []) or id in weapon().get("traits", [])


func _tv(id: String) -> float:
	return float(kit.get("trait_values", {}).get(id, 0.0))


func _flag(key: String, dflt = null):
	return enemy_def.get("flags", {}).get(key, dflt)


func _charges_on() -> bool:
	return not kit.is_empty()


func _max_charges() -> float:
	return t("spell_charges_max") + float(kit.get("extra_charges", 0))


## A number from the current weapon, falling back to tuning.json.
func w(key: String) -> float:
	var wpn := weapon()
	return float(wpn[key]) if wpn.has(key) else t(key)


func weapon() -> Dictionary:
	return weapons[weapon_idx] if weapon_idx < weapons.size() else {}


func _other_weapon() -> Dictionary:
	return weapons[(weapon_idx + 1) % weapons.size()] if weapons.size() > 1 else {}


func _race() -> String:
	return str(kit.get("race", tuning.get("player_race", "human")))


func _is_human() -> bool:
	return _race() == "human"


func _reset() -> void:
	player_hp = pmax()
	enemy_hp = t("enemy_max_health")
	charges = t("spell_charges_start")
	ward_hits = 0
	enchant_hits = 0
	perfect_streak = 0
	shrug_used = false
	hit_hist.clear()
	chain_count = 0
	last_finisher_ms = -INF
	armour_mult = float(_flag("armour", 1.0))
	feint_at_ms = -1.0
	stats = {"spells": 0, "hits": 0}
	ability_used = false
	elf_slots = {}
	elf_last = ""
	dwarf_wind = 0.0
	rage = 0.0
	berserk_until = -1.0
	posture = 0.0
	casting = false
	cast_input.clear()
	burn_until = -1.0
	shock_until = -1.0
	effects.clear()
	weapon_idx = 0
	combos = weapon().get("combos", [])
	swap_ready_ms = 0.0
	swap_bonus_armed = false
	human_bar = 0.0
	empowered = 0.0
	weapon_swapped.emit(weapon().get("id", ""))  # keep the weapon in hand in step
	_enter_pause()


func show_menu() -> void:
	phase = Phase.MENU
	casting = false


## A duel on a map road. spec: an enemy id, or {base, name, title, rank, mods,
## health_mult} (run.gd). The hero's kit replaces the practice loadout.
func start_run_duel(spec, hp: float, hero_kit: Dictionary = {}) -> void:
	if spec is String:
		spec = {"base": spec}
	_apply_kit(hero_kit)
	_begin(build_enemy(spec))
	player_hp = clampf(hp, 1.0, pmax())
	run_mode = true


## An enemy def from its base plus modifiers (elite, target, adaptations).
func build_enemy(spec: Dictionary) -> Dictionary:
	var def: Dictionary = {}
	for e in enemies:
		if e["id"] == spec.get("base", ""):
			def = e.duplicate(true)
	if def.is_empty() and not enemies.is_empty():
		def = enemies[0].duplicate(true)
	var tun: Dictionary = def.get("tuning", {})
	var flags: Dictionary = def.get("flags", {})
	var hm := float(spec.get("health_mult", 1.0))
	var tags := []
	for m in spec.get("mods", []):
		var md: Dictionary = modifiers.get(m, {})
		tun.merge(md.get("tuning", {}), true)
		flags.merge(md.get("flags", {}), true)
		hm *= float(md.get("health_mult", 1.0))
		if m != "target" and m != "elite":
			tags.append(md.get("name", m))
		elif m == "elite":
			tags.append("elite")
	var base_hp := float(tun.get("enemy_max_health", tuning.get("enemy_max_health", 100)))
	tun["enemy_max_health"] = round(base_hp * hm)
	def["tuning"] = tun
	def["flags"] = flags
	if str(spec.get("name", "")) != "":
		def["name"] = "%s %s" % [spec["name"], spec.get("title", "")]
	if int(spec.get("rank", 0)) > 0:
		tags.push_front("rank %d nemesis" % int(spec["rank"]))
	def["tags"] = tags
	return def


func _apply_kit(k: Dictionary) -> void:
	kit = k
	weapons = k.get("weapons", []) if not k.get("weapons", []).is_empty() else practice_weapons
	spells = all_spells.filter(func(s): return s["name"] in k["spells"]) if k.has("spells") else all_spells
	weapon_idx = 0
	loadout_changed.emit()


## How the player fought, read by the run after the duel.
func result() -> Dictionary:
	return {"won": phase == Phase.WON, "hp": player_hp, "spells": stats["spells"], "hits": stats["hits"], "ability_used": ability_used}


## Tap after a win or loss: back to the map in run mode, else the menu.
func _after_result() -> void:
	if run_mode:
		run_mode = false
		var won := phase == Phase.WON
		var left := player_hp
		show_menu()
		duel_finished.emit(won, left)
	else:
		show_menu()


func choose_enemy(i: int) -> void:
	if i < 0 or i >= enemies.size():
		return
	if not kit.is_empty() or weapons != practice_weapons:
		_apply_kit({})
	_begin(enemies[i])


func _begin(def: Dictionary) -> void:
	enemy_def = def
	enemy_chosen.emit(enemy_def)
	_reset()


# ---------------------------------------------------------------- phases

func _enter_pause(length_ms: float = -1.0) -> void:
	phase = Phase.PAUSE
	casting = false
	cast_input.clear()
	combo_input.clear()
	phase_end_ms = clock_ms + (length_ms if length_ms >= 0.0 else t("pause_before_string_ms"))


func _start_string() -> void:
	phase = Phase.STRING
	strikes_left = randi_range(int(t("string_min_strikes")), int(t("string_max_strikes")))
	perfects_this_string = 0
	missed_this_string = false
	hits_this_string = 0
	_next_strike(clock_ms)


func _next_strike(start_ms: float) -> void:
	strikes_left -= 1
	if int(t("enemy_directions")) == 4:
		strike_dir = [0, 2, 4, 6][randi() % 4]
	else:
		strike_dir = randi() % 8
	var windup := randf_range(t("windup_min_ms"), t("windup_max_ms"))
	if randf() < t("delay_chance"):
		windup += t("delay_ms")
	windup_start_ms = start_ms
	impact_ms = start_ms + windup
	# Elite feints: the wind-up switches to another direction partway through.
	feint_at_ms = -1.0
	if randf() < float(_flag("feint_chance", 0.0)):
		feint_at_ms = start_ms + windup * t("feint_switch_frac")
		feint_dir = (strike_dir + [2, 6, 3, 5][randi() % 4]) % 8
		if int(t("enemy_directions")) == 4:
			feint_dir = (strike_dir + 2) % 8


func _resolve_strike(parried: bool, perfect: bool) -> void:
	strike_resolved.emit(strike_dir, parried, perfect)
	last_dir = strike_dir
	last_impact_ms = impact_ms
	if parried:
		perfects_this_string += 1 if perfect else 0
		_add_posture(t("posture_per_perfect") if perfect else t("posture_per_normal"))
		_flash(Color(1, 0.9, 0.4) if perfect else Color(0.6, 0.8, 1.0), "PERFECT" if perfect else "Parry")
		add_fx("spark_perfect" if perfect else "spark", 220)
		_on_parried(perfect)
		if phase == Phase.WON:
			return
	else:
		missed_this_string = true
		if _take_hit(t("damage_taken_per_hit")):
			phase = Phase.LOST
			return
	if phase == Phase.BREAK:
		return
	if strikes_left > 0:
		# A miss costs a short flinch, then the string carries on: the penalty
		# is the lost opening at the end, not a stop in the flow.
		# An early parry doesn't cut the swing short: the next strike waits
		# until this one has landed on the block.
		var gap := t("gap_between_strikes_ms") if parried else t("miss_flinch_ms")
		_next_strike(maxf(clock_ms, impact_ms) + gap)
	elif clock_ms < impact_ms:
		phase = Phase.SETTLE
		phase_end_ms = impact_ms + t("settle_after_impact_ms")
	else:
		_end_string()


## A string has finished. A clean string earns an opening; any miss in it
## means the enemy keeps the initiative and goes again after a short beat.
func _end_string() -> void:
	if missed_this_string and t("miss_cancels_opening") > 0.0:
		_flash(Color(1, 0.35, 0.3), "No opening")
		_enter_pause(t("pause_after_missed_string_ms"))
	else:
		_enter_opening()


func _enter_opening() -> void:
	phase = Phase.OPENING
	opening_start_ms = clock_ms
	var length := t("opening_base_ms") + perfects_this_string * t("opening_per_perfect_ms")
	var extra := 0.0
	for id in ["long_openings", "light_step"]:
		if _has(id):
			extra += _tv(id)
	phase_end_ms = clock_ms + minf(length, t("opening_max_ms")) + extra
	casting = false
	cast_input.clear()
	hit_hist.clear()
	_roll_qte()


## Random prompt for this opening. No direction twice in a row, and never a
## straight reversal, so each flick reads as a fresh move.
func _roll_qte() -> void:
	qte_seq.clear()
	qte_pos = 0
	var n := randi_range(int(w("qte_min_len")), int(w("qte_max_len")))
	var four := int(w("qte_directions")) == 4
	while qte_seq.size() < n:
		var d: int = ([0, 2, 4, 6][randi() % 4]) if four else randi() % 8
		if not qte_seq.is_empty() and (d == qte_seq[-1] or d == (qte_seq[-1] + 4) % 8):
			continue
		qte_seq.append(d)


func _enter_break() -> void:
	phase = Phase.BREAK
	phase_end_ms = clock_ms + t("break_ms")
	posture = 0.0
	combo_input.clear()
	hit_hist.clear()
	chain_count = 0
	_flash(Color(1, 0.6, 0.1), "POSTURE BREAK")


## kind "weapon" scales with Physique; spells and others don't.
func _add_posture(amount: float, kind := "") -> void:
	if phase == Phase.BREAK:
		return  # already broken; don't restart the break timer
	if kind == "weapon":
		amount *= float(kit.get("posture_mult", 1.0))
	if _shocked():
		amount *= t("shock_posture_mult")
	posture += amount
	if posture >= t("posture_max"):
		if phase == Phase.FLURRY:
			posture = t("posture_max")  # the break waits for the flurry to end
		else:
			_enter_break()


## kind: "weapon" (Physique, enemy armour, berserk, rage), "spell" (Magic,
## wards) or "" (burn, explosions, ripostes).
func _damage_enemy(amount: float, kind := "") -> void:
	if phase == Phase.WON or phase == Phase.LOST:
		return
	if kind == "weapon":
		amount *= float(kit.get("weapon_mult", 1.0)) * armour_mult * _orc_dealt_mult()
		stats["hits"] += 1
		if _race() == "orc":
			_gain_rage(t("orc_rage_per_attack"))
	elif kind == "spell":
		if _flag("ward", false):
			_flash(Color(0.7, 0.9, 0.7), "Warded")
			return
		amount *= float(kit.get("spell_mult", 1.0))
	enemy_hp -= amount
	if enemy_hp <= 0:
		phase = Phase.WON


## A strike that got through. Returns true if it killed the player.
func _take_hit(dmg: float) -> bool:
	hits_this_string += 1
	perfect_streak = 0
	if _race() == "elf":
		elf_slots = {}
	if ward_hits > 0:
		ward_hits -= 1
		add_fx("shield", 400)
		_flash(Color(0.6, 0.8, 1.0), "Ward holds")
		return false
	if _has("shrug") and not shrug_used:
		shrug_used = true
		_flash(Color(0.8, 0.8, 0.9), "Shrugged off")
		return false
	if _has("iron_skin") and hits_this_string == 1:
		dmg *= _tv("iron_skin")
	match _race():
		"orc":
			dmg *= _orc_taken_mult()
			_gain_rage(t("orc_rage_per_hit_taken"))
		"dwarf":
			if dwarf_wind >= t("dwarf_wind_max"):
				dwarf_wind = 0.0
				player_hp = minf(player_hp + dmg, pmax())
				_flash(Color(0.4, 1.0, 0.6), "Second wind!")
				return false
	player_hp -= dmg
	_flash(Color(1, 0.2, 0.2), "Hit!")
	return player_hp <= 0


## Perfect-parry rewards: charges, healing, riposte, second wind.
func _on_parried(perfect: bool) -> void:
	if not perfect:
		perfect_streak = 0
		return
	perfect_streak += 1
	charges = minf(charges + t("spell_charge_per_perfect"), _max_charges())
	var heal := float(kit.get("parry_heal", 0.0)) + (_tv("second_breath") if _has("second_breath") else 0.0)
	if heal > 0.0:
		player_hp = minf(player_hp + heal, pmax())
	if _race() == "dwarf":
		dwarf_wind = minf(dwarf_wind + t("dwarf_wind_per_perfect"), t("dwarf_wind_max"))
	if _has("riposte") and perfect_streak >= 3:
		perfect_streak = 0
		_damage_enemy(_tv("riposte"))
		attack_hit.emit(strike_dir)
		_flash(Color(1, 0.85, 0.4), "Riposte!")


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	var speed := float(tuning.get("game_speed", 1.0))
	if phase == Phase.OPENING:
		speed *= t("opening_time_scale")  # slow motion while the prompt plays out
	clock_ms += delta * 1000.0 * speed
	_tick_debuffs()
	_tick_race(delta * speed)
	effects = effects.filter(func(e): return clock_ms < e["t0"] + e["dur"])
	match phase:
		Phase.PAUSE:
			if clock_ms >= phase_end_ms:
				_start_string()
		Phase.STRING:
			if feint_at_ms >= 0.0 and clock_ms >= feint_at_ms:
				feint_at_ms = -1.0
				strike_dir = feint_dir
			if clock_ms > impact_ms + t("parry_late_ms"):
				_resolve_strike(false, false)
		Phase.FLURRY:
			if clock_ms >= phase_end_ms:
				_end_flurry()
		Phase.SETTLE:
			if clock_ms >= phase_end_ms:
				_end_string()
		Phase.OPENING, Phase.BREAK:
			if clock_ms >= phase_end_ms:
				if phase == Phase.OPENING and casting:
					_flash(Color(0.6, 0.6, 0.7), "Too slow")
				_enter_pause(t("after_opening_pause_ms"))
	queue_redraw()


# ---------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			touch_start = event.position
			touch_active = true
			stroke = PackedVector2Array([event.position])
		elif touch_active:
			touch_active = false
			stroke.append(event.position)
			var v: Vector2 = event.position - touch_start
			if v.length() < t("min_swipe_px") and _stroke_length() < t("min_swipe_px"):
				_on_tap_at(event.position)
			elif not _near_edge(touch_start):
				if _attack_window():
					casting = false
					cast_input.clear()
				_on_stroke(v)
			stroke.clear()
			if _attack_window():
				casting = false
				cast_input.clear()
	elif event is InputEventScreenDrag and touch_active:
		stroke.append(event.position)
		if _attack_window() and not _near_edge(touch_start):
			# Live feedback: once a stroke turns a corner it reads as a spell,
			# and the closest-fitting spell lights up step by step.
			var legs := _legs(stroke)
			casting = legs.size() >= 2
			cast_input = []
			if casting:
				var m := _match_spell(legs, true)
				if not m.is_empty():
					cast_input = (m["symbol"] as Array).slice(0, legs.size())
	elif event is InputEventKey and event.pressed and not event.echo:
		_on_key(event.keycode)


## A finished touch stroke. In an opening, one continuous stroke that turns
## enough corners is a spell; anything else is a single flick in its overall direction.
func _attack_window() -> bool:
	return phase == Phase.OPENING or phase == Phase.BREAK


func _on_stroke(v: Vector2) -> void:
	if _attack_window():
		var legs := _legs(stroke)
		if legs.size() >= int(t("spell_min_segments")):
			var m := _match_spell(legs)
			if m.is_empty():
				_fizzle(_leg_names(legs))
			else:
				_apply_spell(m)
			return
	var dir := _dir_index(v)
	var was := phase
	var qpos := qte_pos
	var hp := enemy_hp
	_on_swipe(dir)
	if was != Phase.STRING:
		read_dir = dir
		read_ms = clock_ms
		if was == Phase.OPENING and not casting:
			read_col = Color(1, 0.8, 0.35) if qte_pos > qpos or phase != Phase.OPENING and message != "Missed" else Color(1, 0.35, 0.3)
		elif was == Phase.BREAK:
			read_col = Color(1, 1, 1) if enemy_hp < hp else Color(0.6, 0.6, 0.65)
		else:
			read_col = Color(0.6, 0.6, 0.65)  # between attacks: ignored


## Breaks a drawn path into legs at its corners. Returns one unit direction
## per leg (screen space, y down). Legs keep their real angle so a steep
## zigzag can still match Bolt.
func _legs(points: PackedVector2Array) -> Array:
	# Resample into equal steps so speed and event rate don't matter.
	var steps: Array = []
	if points.size() < 2:
		return []
	var anchor := points[0]
	var step := t("stroke_step_px")
	for p in points:
		if p.distance_to(anchor) >= step:
			steps.append(p - anchor)
			anchor = p
	# Group steps into legs; a sharp change of heading starts a new leg.
	var legs: Array = []  # [summed vector, length]
	var corner := deg_to_rad(t("stroke_corner_deg"))
	for v in steps:
		if legs.is_empty() or absf(legs[-1][0].angle_to(v)) > corner:
			legs.append([v, v.length()])
		else:
			legs[-1][0] += v
			legs[-1][1] += v.length()
	# Drop short wobbles (rounded corners), then merge neighbours that now line up.
	var out: Array = []
	for leg in legs:
		if leg[1] < t("stroke_min_leg_px"):
			continue
		var dir: Vector2 = leg[0].normalized()
		if not out.is_empty() and absf(out[-1].angle_to(dir)) <= corner:
			out[-1] = (out[-1] + dir).normalized()
		else:
			out.append(dir)
	return out


func _dir_vec(name: String) -> Vector2:
	return Vector2.RIGHT.rotated(DIR_NAMES.find(name) * PI / 4.0)


## Best spell whose symbol fits the drawn legs within tolerance. With
## prefix=true, legs only need to fit the start of the symbol (live feedback).
func _match_spell(legs: Array, prefix := false) -> Dictionary:
	var best: Dictionary = {}
	var best_err := INF
	var tol := deg_to_rad(t("spell_leg_tolerance_deg"))
	for s in spells:
		var sym: Array = s["symbol"]
		if legs.size() > sym.size() or (not prefix and legs.size() != sym.size()):
			continue
		var err := 0.0
		var fits := true
		for i in legs.size():
			var e := absf((legs[i] as Vector2).angle_to(_dir_vec(sym[i])))
			if e > tol:
				fits = false
				break
			err += e
		if fits and err < best_err:
			best_err = err
			best = s
	return best


func _leg_names(legs: Array) -> Array:
	var names: Array = []
	for v in legs:
		names.append(DIR_NAMES[_dir_index(v)])
	return names


func _stroke_length() -> float:
	var total := 0.0
	for i in range(1, stroke.size()):
		total += stroke[i].distance_to(stroke[i - 1])
	return total


func _cast_symbol(symbol: Array) -> void:
	for s in spells:
		if s["symbol"] == symbol:
			_apply_spell(s)
			return
	_fizzle()


func _guide_toggle_rect() -> Rect2:
	var w := get_viewport_rect().size.x
	var s := t("guide_toggle_px")
	return Rect2(w - s - 24, 24, s, s * 0.45)


## Look button under the Guide button; only shown when the enemy model has a "look".
func _look_toggle_rect() -> Rect2:
	var g := _guide_toggle_rect()
	return Rect2(g.position + Vector2(0, g.size.y + 10), g.size)


func _has_look() -> bool:
	return phase != Phase.MENU and str(enemy_def.get("model", {}).get("look", "")) != ""


func cycle_look() -> void:
	look_mode = (look_mode + 1) % LOOK_NAMES.size()
	look_changed.emit(look_mode)
	queue_redraw()


func _in_guide_toggle(p: Vector2) -> bool:
	return _guide_toggle_rect().has_point(p)


func _near_edge(p: Vector2) -> bool:
	# Keeps swipes away from the browser's back/forward edge gestures on iPhone.
	var w := get_viewport_rect().size.x
	var m := t("edge_margin_px")
	return p.x < m or p.x > w - m


func _dir_index(v: Vector2) -> int:
	return posmod(int(round(v.angle() / (PI / 4.0))), 8)


func _on_key(code: int) -> void:
	# Q W E / A D / Z X C grid, S casts.
	var keys := {
		KEY_D: 0, KEY_C: 1, KEY_X: 2, KEY_Z: 3,
		KEY_A: 4, KEY_Q: 5, KEY_W: 6, KEY_E: 7,
	}
	if phase == Phase.MENU and comparing:
		if code == KEY_T:
			cycle_compare_tint()
		elif code == KEY_P:
			toggle_compare_pose()
		elif code == KEY_B or code == KEY_ESCAPE or code == KEY_V:
			close_compare()
		return
	if phase == Phase.MENU:
		if code == KEY_V:
			open_compare()
			return
		if code >= KEY_1 and code <= KEY_9:
			choose_enemy(code - KEY_1)
		elif code == KEY_M:
			map_requested.emit()
		return
	if code == KEY_TAB or code == KEY_SHIFT:
		swap_weapon()
	elif code == KEY_R:
		use_ability()
	elif keys.has(code):
		_on_swipe(keys[code])
	elif code == KEY_S or code == KEY_SPACE:
		_on_tap()
	elif code == KEY_G:
		show_guide = not show_guide
	elif code == KEY_L and _has_look():
		cycle_look()


## A short touch: buttons first, then whatever a tap means in this phase.
func _on_tap_at(p: Vector2) -> void:
	if phase == Phase.MENU and comparing:
		if _compare_back_rect().has_point(p):
			close_compare()
		elif _compare_tint_rect().has_point(p):
			cycle_compare_tint()
		elif _compare_pose_rect().has_point(p):
			toggle_compare_pose()
		return
	if phase == Phase.MENU:
		if _map_button_rect().has_point(p):
			map_requested.emit()
			return
		if _compare_button_rect().has_point(p):
			open_compare()
			return
		for i in enemies.size():
			if _menu_card(i).has_point(p):
				choose_enemy(i)
		return
	if _in_guide_toggle(p):
		show_guide = not show_guide
	elif _has_look() and _look_toggle_rect().has_point(p):
		cycle_look()
	elif _swap_rect().has_point(p):
		swap_weapon()
	elif _bar_rect().has_point(p) and phase not in [Phase.WON, Phase.LOST]:
		use_ability()
	elif phase == Phase.WON or phase == Phase.LOST:
		_after_result()


func _on_tap() -> void:
	match phase:
		Phase.WON, Phase.LOST:
			_after_result()
		Phase.OPENING:
			casting = true
			cast_input.clear()


func _on_swipe(dir: int) -> void:
	match phase:
		Phase.STRING:
			_try_parry(dir)
		Phase.OPENING:
			if casting:
				_cast_step(dir)
			else:
				_qte_step(dir)
		Phase.BREAK:
			_weapon_hit(dir)
		Phase.FLURRY:
			_flurry_step(dir)


## Every swipe in an opening or a break is a hit. Swipes that follow a combo's
## symbol build toward its finisher; finishing one ends an opening (a break
## keeps running).
func _weapon_hit(dir: int) -> void:
	var broken := phase == Phase.BREAK
	var dmg := w("break_hit_damage") if broken else t("opening_hit_damage")
	# Move vocabulary: a flip is opposite the last flick, a repeat the same.
	var prev: int = hit_hist[-1] if hit_hist.size() > 0 else -1
	var prev2: int = hit_hist[-2] if hit_hist.size() > 1 else -1
	var flip := prev >= 0 and dir == (prev + 4) % 8
	if broken and flip:
		if str(weapon().get("flow", "")) == "flip":
			dmg *= 1.0 + float(weapon().get("flow_value", 0.0))
		if _has("flip_bonus"):
			dmg *= 1.0 + _tv("flip_bonus")
		if _has("armour_breaker") and prev2 >= 0 and prev2 == prev and armour_mult < 1.0:
			_strip_armour()
	hit_hist.append(dir)
	var before := enemy_hp
	_damage_enemy(dmg, "weapon")
	_enchanted_hit()
	attack_hit.emit(dir)
	_flash(Color(1, 0.6, 0.1) if broken else Color(1, 1, 1), "-%d" % int(round(before - enemy_hp)))
	if not _attack_window():
		return
	if not broken:
		_add_posture(t("opening_hit_posture"), "weapon")
	if not _attack_window():
		return
	combo_input.append(DIR_NAMES[dir])
	if not _any_prefix(combos, combo_input):
		# Off-pattern: start over, counting this swipe if it opens a combo.
		combo_input = [DIR_NAMES[dir]]
		if not _any_prefix(combos, combo_input):
			combo_input.clear()
			return
	_gain_bar()
	for cmb in combos:
		var sym: Array = cmb["symbol"]
		if sym.size() == combo_input.size() and _loop_offset(sym, combo_input) >= 0:
			var b := _finisher_boost()
			var amount: float = float(cmb["amount"]) * b["mult"] * b["times"]
			if str(weapon().get("flow", "")) == "chain" and chain_count > 0:
				amount *= 1.0 + float(weapon().get("flow_value", 0.0)) * chain_count
				b["note"] += "  chain x%d" % (chain_count + 1)
			chain_count += 1
			if cmb["effect"] == "posture" and _has("heavy_finisher"):
				amount *= 1.0 + _tv("heavy_finisher")
			_apply_effect(cmb["effect"], amount, "weapon")
			_on_finisher()
			_flash(Color(1, 0.85, 0.4), cmb["name"] + "!" + b["note"])
			_combo_fx(cmb.get("fx", "slash_x"), b["times"])
			attack_hit.emit(dir)
			combo_input.clear()
			if phase == Phase.OPENING:
				_enter_pause(t("after_opening_pause_ms"))
			return


## A flick during an opening's prompt. All or nothing: the enemy blocks each
## correct flick, and only finishing the whole prompt breaks through for a
## chunk of posture. A wrong flick ends the opening with nothing.
func _qte_step(dir: int) -> void:
	if qte_pos >= qte_seq.size():
		return
	if dir != qte_seq[qte_pos]:
		_flash(Color(0.6, 0.6, 0.7), "Missed")
		elf_slots = {}
		_enter_pause(t("after_opening_pause_ms"))
		return
	qte_pos += 1
	_gain_bar()
	if qte_pos < qte_seq.size():
		attack_blocked.emit(dir)
		add_fx("spark", 180)
		add_fx("shield", t("qte_shield_ms"))
		return
	attack_hit.emit(dir)
	var b := _finisher_boost()
	_combo_fx("slash_x", b["times"])
	var scale: float = b["mult"] * b["times"]
	_on_finisher()
	if w("qte_finisher_damage") > 0.0:
		_damage_enemy(w("qte_finisher_damage") * scale, "weapon")
		if phase != Phase.OPENING:
			return
	_flash(Color(1, 0.85, 0.4), "Guard broken!" + b["note"])
	var post := w("qte_finisher_posture") * scale
	if _has("heavy_finisher"):
		post *= 1.0 + _tv("heavy_finisher")
	_add_posture(post, "weapon")
	if phase == Phase.OPENING:
		_enter_pause(t("after_opening_pause_ms"))


# ---------------------------------------------------------------- weapons and race

func swap_weapon() -> void:
	if weapons.size() < 2 or phase in [Phase.MENU, Phase.WON, Phase.LOST]:
		return
	if clock_ms < swap_ready_ms:
		_flash(Color(0.6, 0.6, 0.7), "Swap not ready")
		return
	weapon_idx = (weapon_idx + 1) % weapons.size()
	combos = weapon().get("combos", [])
	combo_input.clear()
	swap_ready_ms = clock_ms + t("swap_cooldown_ms") * (_tv("quick_swap") if _has("quick_swap") else 1.0)
	swap_bonus_armed = true
	if phase == Phase.OPENING:
		# Swapping eats into the opening, and the prompt is re-dealt for the new weapon.
		phase_end_ms -= t("swap_opening_cost_ms")
		_roll_qte()
	_flash(Color(0.85, 0.85, 0.95), weapon().get("name", ""))
	weapon_swapped.emit(weapon().get("id", ""))


## Human: every combo input adds to the bar. Orc: every attack builds rage.
func _gain_bar() -> void:
	if _is_human():
		human_bar = minf(human_bar + t("human_bar_per_input"), t("human_bar_max"))
	elif _race() == "orc" and phase == Phase.OPENING:
		_gain_rage(t("orc_rage_per_attack"))


## A weapon finisher landed (prompt or combo): finisher traits, the elf's slot,
## the spellblade window.
func _on_finisher() -> void:
	last_finisher_ms = clock_ms
	if _has("burning_finisher"):
		_apply_debuff("burn")
	_fill_elf_slot("w%d" % weapon_idx)


## Flame edge: the next few weapon hits carry its debuff.
func _enchanted_hit() -> void:
	if enchant_hits > 0:
		enchant_hits -= 1
		_apply_debuff(enchant_debuff)


func _strip_armour() -> void:
	if armour_mult < 1.0:
		armour_mult = 1.0
		_flash(Color(1, 0.9, 0.6), "Armour cracked!")
		add_fx("shatter", 450)


# ---------------------------------------------------------------- race abilities

## The race button (bottom right, R on keyboard).
func use_ability() -> void:
	if phase in [Phase.MENU, Phase.WON, Phase.LOST]:
		return
	match _race():
		"human":
			spend_bar()
		"elf":
			if _elf_full() and _attack_window():
				_start_flurry()
		"dwarf":
			if not ability_used:
				ability_used = true
				_flash(Color(1, 0.75, 0.3), "Stone burst")
				add_fx("shatter", 450)
				_add_posture(t("dwarf_burst_posture"))
		"orc":
			if not ability_used and bool(kit.get("ability_ready", true)) and berserk_until < clock_ms:
				ability_used = true
				rage = t("human_bar_max")
				_enter_berserk()


func _elf_needed() -> Array:
	var out := ["magic"]
	for i in mini(weapons.size(), 2):
		out.append("w%d" % i)
	return out


func _elf_full() -> bool:
	return _elf_needed().all(func(k): return elf_slots.has(k))


func _fill_elf_slot(key: String) -> void:
	if _race() != "elf" or not (key in _elf_needed()):
		return
	elf_slots[key] = true
	elf_last = key
	if _elf_full():
		_flash(Color(0.6, 1.0, 0.8), "Flurry ready")


func _start_flurry() -> void:
	phase = Phase.FLURRY
	casting = false
	cast_input.clear()
	flurry_count = 0
	elf_slots = {}
	flurry_dir = randi() % 8
	phase_end_ms = clock_ms + t("elf_flurry_step_ms")
	_flash(Color(0.6, 1.0, 0.8), "FLURRY")


## Each direction hit lands a strike; the first miss (or a timeout) ends it.
## Built around the slot filled last: a spell flurry or that weapon's hits.
func _flurry_step(dir: int) -> void:
	if dir != flurry_dir:
		_end_flurry()
		return
	flurry_count += 1
	if elf_last == "magic":
		_damage_enemy(t("elf_flurry_damage"), "spell")
	else:
		var wi := int(elf_last.substr(1)) if elf_last.begins_with("w") else weapon_idx
		var wd: Dictionary = weapons[wi] if wi < weapons.size() else weapon()
		_damage_enemy(float(wd.get("break_hit_damage", t("elf_flurry_damage"))), "weapon")
	_add_posture(t("elf_flurry_posture"))
	attack_hit.emit(dir)
	add_fx("spark_perfect", 180)
	if phase != Phase.FLURRY:
		return
	if flurry_count >= int(t("elf_flurry_max")):
		_end_flurry()
		return
	var d := flurry_dir
	while d == flurry_dir:
		d = randi() % 8
	flurry_dir = d
	phase_end_ms = clock_ms + t("elf_flurry_step_ms")


func _end_flurry() -> void:
	if phase != Phase.FLURRY:
		return
	_flash(Color(0.6, 1.0, 0.8), "Flurry x%d" % flurry_count)
	if posture >= t("posture_max"):
		_enter_break()
	else:
		_enter_pause(t("after_opening_pause_ms"))


func _gain_rage(x: float) -> void:
	if berserk_until >= clock_ms:
		return
	rage = minf(rage + x, t("human_bar_max"))
	if rage >= t("human_bar_max"):
		_enter_berserk()


func _enter_berserk() -> void:
	berserk_until = clock_ms + t("orc_berserk_ms")
	_flash(Color(1, 0.3, 0.2), "BERSERK")
	add_fx("empower", 500)


func _orc_dealt_mult() -> float:
	return t("orc_berserk_dealt_mult") if _race() == "orc" and berserk_until >= clock_ms else 1.0


func _orc_taken_mult() -> float:
	if berserk_until >= clock_ms:
		return t("orc_berserk_taken_mult")
	return 1.0 - t("orc_rage_max_reduction") * rage / maxf(t("human_bar_max"), 1.0)


## Rage decays, and drains to nothing when berserk ends.
func _tick_race(dt_s: float) -> void:
	if _race() != "orc" or phase in [Phase.MENU, Phase.WON, Phase.LOST]:
		return
	if berserk_until >= 0.0 and clock_ms > berserk_until:
		berserk_until = -1.0
		rage = 0.0
		_flash(Color(0.8, 0.6, 0.5), "Rage spent")
	elif berserk_until < 0.0:
		rage = maxf(0.0, rage - t("orc_rage_decay_per_s") * dt_s)


## Human ability: spend the whole bar; the next combo that lands is stronger
## the more was spent, and a full bar makes it fire twice.
func spend_bar() -> void:
	if not _is_human() or human_bar <= 0.0 or empowered > 0.0:
		return
	if phase in [Phase.MENU, Phase.WON, Phase.LOST]:
		return
	empowered = human_bar
	human_bar = 0.0
	var full := empowered >= t("human_bar_max")
	_flash(Color(1, 0.8, 0.3), "Next combo fires twice" if full else "Next combo +%d%%" % int(round(_partial_bonus(empowered) * 100)))
	add_fx("empower", 400)


func _partial_bonus(spent: float) -> float:
	return t("human_partial_bonus") * spent / maxf(t("human_bar_max"), 1.0)


## Bonuses waiting for the next combo to land (swap bonus, spent combo bar).
## Using them clears them. Returns mult, times (2 = fires twice) and a note.
func _finisher_boost() -> Dictionary:
	var mult := 1.0
	var times := 1
	var note := ""
	if swap_bonus_armed:
		mult *= t("swap_bonus_mult")
		swap_bonus_armed = false
		note += "  swap +%d%%" % int(round((t("swap_bonus_mult") - 1.0) * 100))
	if empowered > 0.0:
		if empowered >= t("human_bar_max"):
			times = 2
			note += "  x2"
		else:
			mult *= 1.0 + _partial_bonus(empowered)
			note += "  +%d%%" % int(round(_partial_bonus(empowered) * 100))
		empowered = 0.0
	return {"mult": mult, "times": times, "note": note}


## A finisher's slash; a combo that fires twice slashes again a beat later.
func _combo_fx(fx: String, times: int) -> void:
	add_fx(fx, 320)
	if times > 1:
		effects.append({"fx": "slash_plus" if fx == "slash_x" else "slash_x", "t0": clock_ms + 160.0, "dur": 320.0})


## Weapon combos loop: they can start at any step and wrap around, so Cross
## (N E S W) also takes E S W N, S W N E and W N E S.
func _any_prefix(list: Array, input: Array) -> bool:
	for item in list:
		if _loop_offset(item["symbol"], input) >= 0:
			return true
	return false


## The step of `sym` that `input` starts from when read as a loop, or -1.
func _loop_offset(sym: Array, input: Array) -> int:
	var n := sym.size()
	if input.size() > n or n == 0:
		return -1
	for k in n:
		var ok := true
		for j in input.size():
			if sym[(k + j) % n] != input[j]:
				ok = false
				break
		if ok:
			return k
	return -1


func _apply_effect(effect: String, amount: float, kind := "") -> void:
	match effect:
		"damage":
			_damage_enemy(amount, kind)
		"posture":
			_add_posture(amount, kind)
		"heal":
			player_hp = minf(player_hp + amount, pmax())
		"ward":
			ward_hits += int(amount)
		"enchant":
			enchant_hits = int(amount)


func _try_parry(dir: int) -> void:
	var dt := clock_ms - impact_ms
	if dt < -(t("parry_early_ms") + t("early_ignore_ms")):
		# Well before the strike (or between strikes): ignore, so leftover
		# swipes from a cast or a combo don't count as failed parries.
		return
	if dt < -t("parry_early_ms"):
		# Too early: the strike lands. Delayed strikes bait this.
		_resolve_strike(false, false)
		return
	if dir != strike_dir:
		_resolve_strike(false, false)
		return
	_resolve_strike(true, absf(dt) <= t("perfect_window_ms"))


func _cast_step(dir: int) -> void:
	cast_input.append(DIR_NAMES[dir])
	var n := cast_input.size()
	var still_possible := false
	for s in spells:
		var sym: Array = s["symbol"]
		if sym.slice(0, n) == cast_input:
			still_possible = true
			if sym.size() == n:
				_apply_spell(s)
				return
	if not still_possible:
		_fizzle()


func _apply_spell(s: Dictionary) -> void:
	if _charges_on():
		if charges < 1.0:
			_flash(Color(0.6, 0.6, 0.7), "No spell charge")
			casting = false
			cast_input.clear()
			return
		charges -= 1.0
	stats["spells"] += 1
	var amount := float(s["amount"])
	var note := ""
	if _has("spellblade") and clock_ms - last_finisher_ms <= t("spellblade_window_ms"):
		amount *= 1.0 + _tv("spellblade")
		note = "  spellblade"
	if s["effect"] == "heal" or s["effect"] == "posture":
		amount *= float(kit.get("spell_mult", 1.0)) if s["effect"] == "heal" else 1.0
	_apply_effect(s["effect"], amount, "spell")
	_flash(Color(0.5, 0.8, 1.0), s["name"] + note)
	add_fx(s.get("fx", ""), 450)
	spell_cast.emit(s["name"])
	if s.get("strips_armour", false):
		_strip_armour()
	if s["effect"] == "enchant":
		enchant_debuff = str(s.get("debuff", ""))
	elif s.has("debuff"):
		if _flag("ward", false):
			pass  # wards stop curses too
		else:
			_apply_debuff(s["debuff"])
	_fill_elf_slot("magic")
	casting = false
	cast_input.clear()
	if phase == Phase.OPENING:
		_enter_pause(t("after_opening_pause_ms"))


# ---------------------------------------------------------------- debuffs

func _burning() -> bool:
	return clock_ms < burn_until


func _shocked() -> bool:
	return clock_ms < shock_until


func _apply_debuff(debuff: String) -> void:
	if debuff == "burn":
		if not _burning():
			next_burn_tick = clock_ms + t("burn_tick_ms")
		burn_until = clock_ms + t("burn_ms")
	elif debuff == "shock":
		shock_until = clock_ms + t("shock_ms")
	# Fire and lightning together explode: big damage, both cleared.
	if _burning() and _shocked():
		burn_until = -1.0
		shock_until = -1.0
		_damage_enemy(t("explode_damage"))
		add_fx("explode", 600)
		_flash(Color(1, 0.75, 0.3), "EXPLOSION")
		message_until_ms = clock_ms + 1000
		exploded.emit()


func _tick_debuffs() -> void:
	if phase == Phase.WON or phase == Phase.LOST:
		return
	if _burning() and clock_ms >= next_burn_tick:
		next_burn_tick += t("burn_tick_ms")
		_damage_enemy(t("burn_tick_damage"))


func add_fx(fx: String, dur_ms: float) -> void:
	if fx != "":
		effects.append({"fx": fx, "t0": clock_ms, "dur": dur_ms})


func _hint(text: String) -> void:
	message = text
	message_until_ms = clock_ms + 900
	flash_color = Color(1, 1, 1, 0.8)


func _fizzle(read: Array = []) -> void:
	_flash(Color(0.5, 0.5, 0.5), "Fizzle")
	fizzle_read = read
	message_until_ms = clock_ms + 1500
	elf_slots = {}
	fizzled.emit()
	casting = false
	cast_input.clear()
	phase = Phase.PAUSE
	phase_end_ms = clock_ms  # enemy attacks again at once


func _flash(c: Color, text: String) -> void:
	flash_color = c
	flash_until_ms = clock_ms + 250
	message = text
	message_until_ms = clock_ms + 700


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	var size := get_viewport_rect().size
	var center := enemy_screen_pos if has_3d else Vector2(size.x / 2.0, size.y * 0.4)
	var font := ThemeDB.fallback_font
	if comparing and phase == Phase.MENU:
		_draw_compare(size, font)  # nothing of the duel's HUD on the compare screen
		return

	if clock_ms < flash_until_ms:
		var a := (flash_until_ms - clock_ms) / 250.0 * 0.25
		draw_rect(Rect2(Vector2.ZERO, size), Color(flash_color, a))

	# 2D stand-in enemy (only when there's no 3D arena)
	if not has_3d:
		var enemy_col := Color(1, 0.6, 0.1) if phase == Phase.BREAK else Color(0.75, 0.3, 0.35)
		draw_circle(center, 70, enemy_col)

	# Strike cue: glowing blade on the side the strike starts from, plus a guide line.
	if show_guide and phase == Phase.STRING and clock_ms >= windup_start_ms:
		var dvec := Vector2.RIGHT.rotated(strike_dir * PI / 4.0)
		var p := clampf((clock_ms - windup_start_ms) / maxf(impact_ms - windup_start_ms, 1.0), 0.0, 1.0)
		var base := center + dvec * 90
		var tip := center + dvec * (150 + 60 * p)
		for i in range(4, 0, -1):
			draw_line(base, tip, Color(1, 0.85, 0.4, 0.12 * p), 6 + i * 8)
		draw_line(base, tip, Color(1, 0.95, 0.8, 0.4 + 0.6 * p), 6)
		draw_dashed_line(center, center + dvec * 320, Color(1, 1, 1, 0.25), 2, 12)

	# Bars: enemy top centre, player bottom left (landscape layout)
	var ebw := size.x * 0.4
	_bar(Vector2((size.x - ebw) / 2.0, 44), ebw, enemy_hp / t("enemy_max_health"), Color(0.8, 0.3, 0.35), _enemy_label(), font)
	_bar(Vector2((size.x - ebw) / 2.0, 88), ebw, posture / t("posture_max"), Color(1, 0.7, 0.2), "Posture", font)
	_bar(Vector2(48, size.y - 70), size.x * 0.3, player_hp / pmax(), Color(0.3, 0.8, 0.5), _player_label(), font)

	_text(font, Vector2(48, size.y - 22), build_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.35))

	# Guide toggle button
	var g := _guide_toggle_rect()
	draw_rect(g, Color(1, 1, 1, 0.12 if show_guide else 0.05))
	_text(font, g.position + Vector2(0, g.size.y * 0.62), "Guide " + ("ON" if show_guide else "OFF"), HORIZONTAL_ALIGNMENT_CENTER, g.size.x, 20, Color(1, 1, 1, 0.8 if show_guide else 0.45))
	if _has_look():
		var lr := _look_toggle_rect()
		var plain := look_mode == LOOK_NAMES.size() - 1
		draw_rect(lr, Color(1, 1, 1, 0.05 if plain else 0.12))
		_text(font, lr.position + Vector2(0, lr.size.y * 0.62), LOOK_NAMES[look_mode], HORIZONTAL_ALIGNMENT_CENTER, lr.size.x, 18, Color(1, 1, 1, 0.45 if plain else 0.8))

	# Phase info
	var info := ""
	match phase:
		Phase.OPENING:
			var left := (phase_end_ms - clock_ms) / 1000.0
			info = ("DRAWING  %.1fs" % left) if casting else "OPENING  follow the arrows, or draw a spell  %.1fs" % left
		Phase.BREAK:
			info = ("DRAWING  %.1fs" if casting else "BREAK  flick, combo or spell  %.1fs") % ((phase_end_ms - clock_ms) / 1000.0)
		Phase.FLURRY:
			info = "FLURRY  follow the arrow  x%d" % flurry_count
		Phase.WON:
			info = "Victory. Tap to continue" if run_mode else "Victory. Tap to choose a bounty"
		Phase.LOST:
			info = "Defeated. Tap to continue" if run_mode else "Defeated. Tap to choose a bounty"
	if info != "":
		_text(font, Vector2(0, 150), info, HORIZONTAL_ALIGNMENT_CENTER, size.x, 28)

	_draw_effects(center, font)
	_draw_debuffs(size, center, font)

	if phase == Phase.OPENING and not casting:
		_draw_qte(center)
	if phase == Phase.FLURRY:
		_draw_flurry(center)
	if phase != Phase.MENU:
		_draw_panels(size, font)
	if _attack_window():
		if touch_active and stroke.size() >= 2 and casting:
			draw_polyline(stroke, Color(0.45, 0.85, 1.0, 0.35), 16.0, true)
			draw_polyline(stroke, Color(0.75, 0.95, 1.0, 0.95), 5.0, true)

	if clock_ms < message_until_ms:
		_text(font, Vector2(center.x - 300, center.y + 140), message, HORIZONTAL_ALIGNMENT_CENTER, 600, 40, flash_color)
		if message == "Fizzle" and not fizzle_read.is_empty():
			var x0 := center.x - (fizzle_read.size() - 1) * 25.0
			for i in fizzle_read.size():
				_draw_arrow(Vector2(x0 + i * 50, center.y + 180), DIR_NAMES.find(fizzle_read[i]), 15.0, Color(1, 1, 1, 0.7), 3.0)

	if clock_ms - read_ms < 450.0 and read_dir >= 0 and phase != Phase.MENU:
		var a := 1.0 - (clock_ms - read_ms) / 450.0
		var c := Vector2(size.x / 2.0, size.y - 70)
		draw_circle(c, 30, Color(0, 0, 0, 0.4 * a))
		_draw_arrow(c, read_dir, 20.0, Color(read_col, a), 5.0)
	if phase == Phase.MENU:
		_draw_menu(size, font)

	# The game is landscape; ask portrait players to turn the phone.
	if size.x < size.y:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.05, 0.08, 0.92))
		_text(font, Vector2(0, size.y / 2.0), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, size.x, 36)


## Spells top left (blue), the weapon and its break combos on the right
## (gold), buttons bottom right. Lists dim when they can't be used now.
func _draw_panels(size: Vector2, font: Font) -> void:
	var blue := Color(0.45, 0.85, 1.0)
	var gold := Color(1, 0.8, 0.4)
	# Spells: usable in openings and breaks
	var spell_dim := 1.0 if _attack_window() else 0.4
	var head := "SPELLS  draw in one stroke"
	if _charges_on():
		head = "SPELLS  charges %d / %d" % [int(charges), int(_max_charges())]
	var longest := 0
	for sp in spells:
		longest = max(longest, (sp["symbol"] as Array).size())
	_text(font, Vector2(30, 34), head, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(blue, 0.8 * spell_dim))
	# Compact rows so the last spell clears the player's head (about y 240).
	_draw_move_list(spells, cast_input, casting, casting, 60, 30, 150, 34, 11.0, font, blue, spell_dim, false, 29.0, 19)
	# Weapon: name, style, break combos (usable in breaks)
	var x := size.x - 360.0
	var y := size.y * 0.3
	var wpn := weapon()
	var top := y - (54.0 if not (wpn.get("traits", []) as Array).is_empty() else 30.0)
	var combo_len := 0
	for cb in combos:
		combo_len = max(combo_len, (cb["symbol"] as Array).size())
	_text(font, Vector2(x, y), str(wpn.get("name", "")).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, gold)
	_text(font, Vector2(x, y + 24), str(wpn.get("style", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.55))
	var wtr: Array = wpn.get("traits", [])
	if not wtr.is_empty():
		var tn: Dictionary = kit.get("trait_names", {})
		_text(font, Vector2(x, y - 30), "Traits: " + ", ".join(wtr.map(func(id): return tn.get(id, id))), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(gold, 0.8))
	if swap_bonus_armed:
		_text(font, Vector2(x, y + 46), "First combo after swap +%d%%" % int(round((t("swap_bonus_mult") - 1.0) * 100)), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(gold, 0.9))
	var combo_dim := 1.0 if phase == Phase.BREAK else 0.4
	_text(font, Vector2(x, y + 78), "BREAK COMBOS  start anywhere, loop", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(gold, 0.8 * combo_dim))
	_draw_move_list(combos, combo_input, not casting, false, y + 110, x, x + 110, 40, 13.0, font, gold, combo_dim, true)
	_draw_buttons(size, font)


## A list of named arrow symbols. Steps entered so far light up on every entry
## that still matches; while casting, entries that can't match fade out.
func _draw_move_list(list: Array, input: Array, active: bool, fade_others: bool, y: float, name_x: float, arrows_x: float, step: float, r: float, font: Font, hi: Color, dim := 1.0, loop := false, row_h := 36.0, name_size := 22) -> float:
	var n := input.size()
	for item in list:
		var sym: Array = item["symbol"]
		var off := (_loop_offset(sym, input) if loop else (0 if sym.slice(0, n) == input else -1)) if n > 0 else -1
		var matching: bool = off >= 0
		var row_alpha := 0.25 if (fade_others and not matching and n > 0) else 1.0
		if not active and not fade_others and casting:
			row_alpha = 0.35
		row_alpha *= dim
		_text(font, Vector2(name_x, y + 7), item["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, name_size, Color(1, 1, 1, 0.85 * row_alpha))
		for i in sym.size():
			var done := active and matching and posmod(i - off, sym.size()) < n
			var col := Color(hi, dim) if done else Color(1, 1, 1, 0.7 * row_alpha)
			_draw_arrow(Vector2(arrows_x + i * step, y), DIR_NAMES.find(sym[i]), r, col, 4.0 if done else 3.0)
		y += row_h
	return y


func _swap_rect() -> Rect2:
	var size := get_viewport_rect().size
	var bw := t("button_w_px")
	var bh := t("button_h_px")
	return Rect2(size.x - 48 - bw, size.y - 28 - bh, bw, bh)


func _bar_rect() -> Rect2:
	var r := _swap_rect()
	return Rect2(r.position.x - r.size.x - 16, r.position.y, r.size.x, r.size.y)


func _draw_buttons(_size: Vector2, font: Font) -> void:
	# Swap: shows the weapon you'd swap to; greyed while cooling down
	if weapons.size() > 1:
		var r := _swap_rect()
		var ready := clock_ms >= swap_ready_ms
		draw_rect(r, Color(1, 1, 1, 0.14 if ready else 0.05))
		if not ready:
			var k := clampf(1.0 - (swap_ready_ms - clock_ms) / maxf(t("swap_cooldown_ms"), 1.0), 0.0, 1.0)
			draw_rect(Rect2(r.position + Vector2(0, r.size.y - 5), Vector2(r.size.x * k, 5)), Color(1, 1, 1, 0.35))
		draw_rect(r, Color(1, 1, 1, 0.35 if ready else 0.15), false, 2.0)
		_text(font, r.position + Vector2(0, 24), "SWAP TO", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 14, Color(1, 1, 1, 0.6 if ready else 0.3))
		_text(font, r.position + Vector2(0, 50), str(_other_weapon().get("name", "")), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 20, Color(1, 1, 1, 0.95 if ready else 0.4))
	_draw_race_button(font)
	# Human combo bar: fills as a button; tap to spend
	if _is_human():
		var b := _bar_rect()
		var gold := Color(1, 0.78, 0.3)
		var frac := human_bar / maxf(t("human_bar_max"), 1.0)
		draw_rect(b, Color(1, 1, 1, 0.06))
		draw_rect(Rect2(b.position, Vector2(b.size.x * frac, b.size.y)), Color(gold, 0.35 if frac < 1.0 else 0.55 + 0.2 * sin(clock_ms / 90.0)))
		var label := "COMBO BAR"
		var value := "%d%%" % int(round(frac * 100))
		if empowered > 0.0:
			label = "EMPOWERED"
			value = "x2" if empowered >= t("human_bar_max") else "+%d%%" % int(round(_partial_bonus(empowered) * 100))
			draw_rect(b, Color(gold, 0.25 + 0.15 * sin(clock_ms / 90.0)))
		elif frac >= 1.0:
			value = "FULL"
		draw_rect(b, Color(gold, 0.7 if (frac > 0 or empowered > 0) else 0.3), false, 2.0)
		_text(font, b.position + Vector2(0, 24), label, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 14, Color(1, 1, 1, 0.7))
		_text(font, b.position + Vector2(0, 50), value, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 22, Color(1, 1, 1, 0.95))


func _menu_card(i: int) -> Rect2:
	var size := get_viewport_rect().size
	var gap := 24.0
	var per_row := 4
	var row := i / per_row
	var in_row := mini(per_row, enemies.size() - row * per_row)
	var cw := minf(280.0, (size.x - 80.0 - gap * (per_row - 1)) / per_row)
	var ch := 150.0
	var total := in_row * cw + (in_row - 1) * gap
	return Rect2(Vector2((size.x - total) / 2.0 + (i % per_row) * (cw + gap), size.y * 0.22 + row * (ch + gap)), Vector2(cw, ch))


func _draw_menu(size: Vector2, font: Font) -> void:
	if comparing:
		_draw_compare(size, font)
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.04, 0.06, 0.82))
	_text(font, Vector2(0, size.y * 0.15), "Practice duels", HORIZONTAL_ALIGNMENT_CENTER, size.x, 40)
	for i in enemies.size():
		var r := _menu_card(i)
		var e: Dictionary = enemies[i]
		draw_rect(r, Color(1, 1, 1, 0.08))
		draw_rect(r, Color(1, 0.8, 0.4, 0.7), false, 2.0)
		_text(font, r.position + Vector2(0, 40), str(e.get("name", e.get("id", ""))), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 26, Color(1, 0.85, 0.5))
		draw_multiline_string(font, r.position + Vector2(16, 76), str(e.get("blurb", "")), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 32, 17, 3, Color(1, 1, 1, 0.75))
	var m := _map_button_rect()
	draw_rect(m, Color(1, 0.8, 0.4, 0.15))
	draw_rect(m, Color(1, 0.8, 0.4, 0.8), false, 2.0)
	_text(font, m.position + Vector2(0, m.size.y / 2.0 + 9), "Back to the map", HORIZONTAL_ALIGNMENT_CENTER, m.size.x, 24, Color(1, 1, 1, 0.9))
	var cb := _compare_button_rect()
	draw_rect(cb, Color(1, 0.8, 0.4, 0.1))
	draw_rect(cb, Color(1, 0.8, 0.4, 0.6), false, 2.0)
	_text(font, cb.position + Vector2(0, cb.size.y / 2.0 + 8), "Compare looks", HORIZONTAL_ALIGNMENT_CENTER, cb.size.x, 20, Color(1, 1, 1, 0.85))


func _compare_button_rect() -> Rect2:
	var m := _map_button_rect()
	return Rect2(m.position + Vector2(m.size.x + 24, 6), Vector2(220, 48))


# ---------------------------------------------------------------- compare looks
## Practice menu > Compare looks (V): the arena shows the Tripo orc twice,
## Painted and Toon; Shadow (T) cycles the Toon shadow tint (arena.json
## "shadow_tints"); Back (B) returns to the menu.
func open_compare() -> void:
	comparing = true
	compare_changed.emit(true, compare_tint)


func close_compare() -> void:
	comparing = false
	compare_changed.emit(false, compare_tint)


func toggle_compare_pose() -> void:
	compare_rest = not compare_rest
	compare_pose_changed.emit(compare_rest)


func _compare_pose_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x / 2.0 + 240, size.y - 96), Vector2(200, 60))


func cycle_compare_tint() -> void:
	compare_tint = posmod(compare_tint + 1, maxi(_compare_tints().size(), 1))
	compare_changed.emit(true, compare_tint)


func _compare_tints() -> Array:
	if not has_meta("tints"):
		set_meta("tints", _load_json("res://data/arena.json").get("shadow_tints", []))
	return get_meta("tints")


## Extra models on the Compare looks screen (arena.json compare.extra), for the labels.
var _compare_extra_cache = null
func _compare_extras() -> Array:
	if _compare_extra_cache == null:
		var a: Dictionary = _load_json("res://data/arena.json")
		_compare_extra_cache = a.get("compare", {}).get("extra", []).filter(func(x): return ResourceLoader.exists(str(x.get("path", ""))))
	return _compare_extra_cache


## Subtitle for the Painted figure: compare.painted.sub when that model is set.
var _compare_painted_cache = null
func _compare_painted_sub() -> String:
	if _compare_painted_cache == null:
		var pa: Dictionary = _load_json("res://data/arena.json").get("compare", {}).get("painted", {})
		_compare_painted_cache = str(pa.get("sub", "the texture's own shading")) if ResourceLoader.exists(str(pa.get("path", ""))) else "the texture's own shading"
	return _compare_painted_cache


func _compare_back_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x / 2.0 + 20, size.y - 96), Vector2(200, 60))


func _compare_tint_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x / 2.0 - 420, size.y - 96), Vector2(420, 60))


func _draw_compare(size: Vector2, font: Font) -> void:
	var cols: Array = [["Painted", _compare_painted_sub()], ["Toon", "painted shading lifted, shader shadow"]]
	for x in _compare_extras():
		cols.append([str(x.get("label", "")), str(x.get("sub", ""))])
	var cw := size.x / float(cols.size())
	for i in cols.size():
		_text(font, Vector2(cw * i, 58), cols[i][0], HORIZONTAL_ALIGNMENT_CENTER, cw, 30, Color(1, 0.85, 0.5))
		_text(font, Vector2(cw * i, 88), cols[i][1], HORIZONTAL_ALIGNMENT_CENTER, cw, 17, Color(1, 1, 1, 0.75))
	var tints := _compare_tints()
	var tname := "Shadow"
	if not tints.is_empty():
		var tt: Dictionary = tints[posmod(compare_tint, tints.size())]
		tname = "Shadow: %s  (%d/%d)" % [tt.get("name", "?"), posmod(compare_tint, tints.size()) + 1, tints.size()]
	for pair in [[_compare_tint_rect(), tname], [_compare_back_rect(), "Back"], [_compare_pose_rect(), "Pose: Rest" if compare_rest else "Pose: Guard"]]:
		var r: Rect2 = pair[0]
		draw_rect(r, Color(0.06, 0.03, 0.08, 0.55))
		draw_rect(r, Color(1, 0.8, 0.4, 0.8), false, 2.0)
		var inset := 44.0 if r == _compare_tint_rect() else 0.0
		_text(font, r.position + Vector2(inset, r.size.y / 2.0 + 8), pair[1], HORIZONTAL_ALIGNMENT_CENTER, r.size.x - inset, 20, Color(1, 1, 1, 0.92))
	if not tints.is_empty():
		var sw := _compare_tint_rect()
		var swatch := Rect2(sw.position + Vector2(14, 14), Vector2(32, 32))
		draw_rect(swatch, Color(tints[posmod(compare_tint, tints.size())].get("color", "#5f5a8a")))
		draw_rect(swatch, Color(1, 1, 1, 0.6), false, 1.5)


func _map_button_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x / 2.0 - 160, size.y - 110), Vector2(320, 60))


## The opening's prompt: a row of big arrows over the enemy. Done ones turn
## gold, the current one is large and pulses, a bar under it shows time left.
func _draw_qte(center: Vector2) -> void:
	# Long prompts shrink to fit between the player and the spell list.
	var n := qte_seq.size()
	var gap := minf(96.0, 480.0 / maxf(n - 1, 1))
	var k := gap / 96.0
	var y := center.y - 30.0
	var right_limit := get_viewport_rect().size.x * 0.69 - 50.0
	var x0 := minf(center.x - (n - 1) * gap / 2.0, right_limit - (n - 1) * gap)
	var pulse := 0.5 + 0.5 * sin(clock_ms / 60.0)
	for i in qte_seq.size():
		var c := Vector2(x0 + i * gap, y)
		if i < qte_pos:
			_draw_arrow(c, qte_seq[i], 26.0 * k, Color(1, 0.8, 0.35, 0.9), 6.0 * k)
		elif i == qte_pos:
			draw_circle(c, 46.0, Color(0, 0, 0, 0.45))
			draw_arc(c, 46.0, 0, TAU, 40, Color(1, 1, 1, 0.5 + 0.5 * pulse), 3.0, true)
			_draw_arrow(c, qte_seq[i], 32.0, Color(1, 1, 1), 8.0)
		else:
			draw_circle(c, 34.0 * k, Color(0, 0, 0, 0.35))
			_draw_arrow(c, qte_seq[i], 22.0 * k, Color(1, 1, 1, 0.7), 4.0 * k)
	var total := maxf(phase_end_ms - opening_start_ms, 1.0)
	var frac := clampf((phase_end_ms - clock_ms) / total, 0.0, 1.0)
	var w := (n - 1) * gap + 80.0
	var bx := x0 - 40.0
	draw_rect(Rect2(Vector2(bx, y + 60), Vector2(w, 6)), Color(1, 1, 1, 0.15))
	draw_rect(Rect2(Vector2(bx, y + 60), Vector2(w * frac, 6)), Color(1, 0.8, 0.35, 0.9))


func _draw_arrow(c: Vector2, dir: int, r: float, col: Color, width: float) -> void:
	var v := Vector2.RIGHT.rotated(dir * PI / 4.0)
	var tip := c + v * r
	var segs := [[c - v * r, tip], [tip, tip - v.rotated(0.6) * r * 0.7], [tip, tip - v.rotated(-0.6) * r * 0.7]]
	var o := t("hud_outline_px")
	if o > 0.0:  # dark under-stroke so arrows read over bright scenery
		var oc := Color(HUD_OUTLINE, HUD_OUTLINE.a * minf(1.0, col.a * 2.0))
		for sg in segs:
			draw_line(sg[0], sg[1], oc, width + o * 2.0, true)
	for sg in segs:
		draw_line(sg[0], sg[1], col, width, true)


## draw_string with a thin dark outline (tuning hud_outline_px) so HUD text
## reads over bright scenery. Dimmed text keeps a stronger outline than fill.
func _text(font: Font, pos: Vector2, text: String, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0, size := 16, col := Color.WHITE) -> void:
	var o := int(round(t("hud_outline_px") * 2.0))
	if o > 0:
		draw_string_outline(font, pos, text, align, width, size, o, Color(HUD_OUTLINE, HUD_OUTLINE.a * minf(1.0, col.a * 2.0)))
	draw_string(font, pos, text, align, width, size, col)


func _bar(pos: Vector2, w: float, frac: float, col: Color, label: String, font: Font) -> void:
	draw_rect(Rect2(pos, Vector2(w, 18)), Color(1, 1, 1, 0.1))
	draw_rect(Rect2(pos, Vector2(w * clampf(frac, 0.0, 1.0), 18)), col)
	_text(font, pos + Vector2(0, -6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, 0.7))


# ---------------------------------------------------------------- effects
## Simple 2D placeholder effects drawn over the 3D scene.

func _draw_effects(enemy_at: Vector2, _font: Font) -> void:
	var hand := player_screen_pos if player_screen_pos != Vector2.ZERO else enemy_at + Vector2(-300, 150)
	for e in effects:
		if clock_ms < e["t0"]:
			continue  # scheduled for a moment later
		var k := clampf((clock_ms - e["t0"]) / e["dur"], 0.0, 1.0)  # 0 → 1 over its life
		var fade := 1.0 - k
		match e["fx"]:
			"empower":
				# Gold ring bursting out from the player's sword hand
				draw_arc(hand, 40.0 + 160.0 * k, 0, TAU, 48, Color(1, 0.8, 0.3, 0.8 * fade), 6.0 * fade + 1.0, true)
			"shield":
				# Blocked prompt hit: a shield pops over the enemy's head and fades.
				var sc := 1.0 + 0.35 * (1.0 - ease(minf(k * 4.0, 1.0), 0.4))
				var c := enemy_at + Vector2(0, -112)
				var w := 30.0 * sc
				var h := 36.0 * sc
				var pts := PackedVector2Array([
					c + Vector2(-w, -h), c + Vector2(w, -h), c + Vector2(w, h * 0.1),
					c + Vector2(w * 0.55, h * 0.65), c + Vector2(0, h),
					c + Vector2(-w * 0.55, h * 0.65), c + Vector2(-w, h * 0.1)])
				draw_colored_polygon(pts, Color(0.55, 0.7, 0.9, 0.55 * fade))
				var outline := pts.duplicate()
				outline.append(pts[0])
				draw_polyline(outline, Color(0.92, 0.96, 1.0, fade), 4.0, true)
				draw_line(c + Vector2(0, -h * 0.7), c + Vector2(0, h * 0.7), Color(0.92, 0.96, 1.0, 0.8 * fade), 3.0, true)
			"bolt":
				# Jagged lightning from above into the enemy, flickering
				var top := enemy_at + Vector2(-40, -420)
				var pts := PackedVector2Array([top])
				var seed_i := int(e["t0"]) + int(clock_ms / 40.0)
				for i in range(1, 8):
					var p := top.lerp(enemy_at, i / 8.0)
					p.x += sin(seed_i * 12.9898 + i * 78.233) * 28.0
					pts.append(p)
				pts.append(enemy_at)
				draw_polyline(pts, Color(0.5, 0.8, 1.0, 0.35 * fade), 18.0, true)
				draw_polyline(pts, Color(0.9, 0.97, 1.0, fade), 4.0, true)
				draw_circle(enemy_at, 50.0 * (0.6 + k), Color(0.6, 0.85, 1.0, 0.35 * fade))
			"fireball":
				# Travels from the player's hand for the first 40%, then bursts
				if k < 0.4:
					var p := hand.lerp(enemy_at, k / 0.4)
					draw_circle(p, 34.0, Color(1.0, 0.45, 0.1, 0.5))
					draw_circle(p, 20.0, Color(1.0, 0.85, 0.4, 0.95))
				else:
					var b := (k - 0.4) / 0.6
					draw_circle(enemy_at, 40.0 + 110.0 * b, Color(1.0, 0.45, 0.1, 0.45 * (1.0 - b)))
					draw_circle(enemy_at, 25.0 + 50.0 * b, Color(1.0, 0.85, 0.4, 0.7 * (1.0 - b)))
			"shatter":
				for i in 10:
					var v := Vector2.RIGHT.rotated(i * TAU / 10.0 + 0.3)
					draw_line(enemy_at + v * (30.0 + 80.0 * k), enemy_at + v * (60.0 + 150.0 * k), Color(0.8, 0.9, 1.0, fade), 5.0, true)
			"explode":
				draw_circle(enemy_at, 60.0 + 220.0 * k, Color(1.0, 0.55, 0.15, 0.4 * fade))
				draw_arc(enemy_at, 80.0 + 260.0 * k, 0, TAU, 48, Color(0.6, 0.85, 1.0, fade), 8.0, true)
				draw_circle(enemy_at, 70.0 * fade, Color(1, 1, 0.9, 0.9 * fade))
			"slash_x", "slash_plus":
				var r := 110.0 * (0.7 + 0.5 * k)
				var base := 0.25 * PI if e["fx"] == "slash_x" else 0.0
				for i in 2:
					var v := Vector2.RIGHT.rotated(base + i * PI / 2.0) * r
					draw_line(enemy_at - v, enemy_at + v, Color(1, 0.85, 0.45, 0.4 * fade), 22.0, true)
					draw_line(enemy_at - v, enemy_at + v, Color(1, 1, 0.9, fade), 6.0, true)
			"spark", "spark_perfect":
				var at := enemy_at.lerp(hand, 0.45)
				var col := Color(1, 0.9, 0.4, fade) if e["fx"] == "spark_perfect" else Color(0.8, 0.9, 1.0, fade)
				for i in 8:
					var v := Vector2.RIGHT.rotated(i * TAU / 8.0 + 0.2)
					draw_line(at + v * 12.0 * (1.0 + k), at + v * 50.0 * (0.4 + k), col, 3.0, true)


## Burn and shock: flicker on the enemy and timers under the enemy bars.
func _draw_debuffs(size: Vector2, enemy_at: Vector2, font: Font) -> void:
	var x := (size.x - size.x * 0.4) / 2.0
	var y := 132.0
	if _burning():
		for i in 5:
			var a := clock_ms / 90.0 + i * 1.3
			var p := enemy_at + Vector2(sin(a) * 45.0, -fmod(clock_ms / 6.0 + i * 37.0, 90.0) + 30.0)
			draw_circle(p, 7.0, Color(1.0, 0.5, 0.1, 0.8))
		_text(font, Vector2(x, y), "BURN %.1fs" % ((burn_until - clock_ms) / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(1, 0.6, 0.2))
		x += 150.0
	if _shocked():
		var j := int(clock_ms / 60.0)
		for i in 3:
			var c := enemy_at + Vector2(sin(j * 3.1 + i * 2.0) * 50.0, cos(j * 1.7 + i) * 60.0)
			draw_line(c, c + Vector2(14, -10), Color(0.7, 0.9, 1.0, 0.9), 3.0, true)
			draw_line(c + Vector2(14, -10), c + Vector2(4, 12), Color(0.7, 0.9, 1.0, 0.9), 3.0, true)
		_text(font, Vector2(x, y), "SHOCK %.1fs" % ((shock_until - clock_ms) / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(0.6, 0.85, 1.0))


# ---------------------------------------------------------------- run HUD

func _enemy_label() -> String:
	var parts := [str(enemy_def.get("name", "Enemy"))]
	parts += Array(enemy_def.get("tags", []))
	if _flag("ward", false) and not ("warded" in parts):
		parts.append("warded")
	if armour_mult < 1.0 and not ("armoured" in parts):
		parts.append("armoured")
	return "  ·  ".join(parts)


func _player_label() -> String:
	var parts := ["You"]
	if ward_hits > 0:
		parts.append("ward %d" % ward_hits)
	if enchant_hits > 0:
		parts.append("flame edge %d" % enchant_hits)
	if perfect_streak > 0 and _has("riposte"):
		parts.append("riposte %d/3" % perfect_streak)
	return "  ·  ".join(parts)


## Elf flurry: one big arrow to follow, with a ring for the time left.
func _draw_flurry(center: Vector2) -> void:
	var c := center + Vector2(0, -20)
	var frac := clampf((phase_end_ms - clock_ms) / maxf(t("elf_flurry_step_ms"), 1.0), 0.0, 1.0)
	draw_circle(c, 58.0, Color(0, 0, 0, 0.45))
	draw_arc(c, 58.0, -PI / 2.0, -PI / 2.0 + TAU * frac, 48, Color(0.6, 1.0, 0.8), 5.0, true)
	_draw_arrow(c, flurry_dir, 36.0, Color(1, 1, 1), 9.0)


## The race button left of Swap, for elves, dwarves and orcs (humans keep the combo bar).
func _draw_race_button(font: Font) -> void:
	var race := _race()
	if race == "human":
		return
	var b := _bar_rect()
	var col := Color(0.6, 1.0, 0.8)
	var label := ""
	var value := ""
	var frac := 0.0
	var ready := false
	match race:
		"elf":
			col = Color(0.6, 1.0, 0.8)
			var need := _elf_needed()
			frac = float(need.filter(func(k): return elf_slots.has(k)).size()) / maxf(need.size(), 1)
			ready = _elf_full()
			label = "WEAVE"
			value = "FLURRY" if ready else " ".join(need.map(func(k): return ("■" if elf_slots.has(k) else "□")))
		"dwarf":
			col = Color(1, 0.75, 0.35)
			frac = dwarf_wind / maxf(t("dwarf_wind_max"), 1.0)
			label = "WIND %d%%" % int(frac * 100)
			ready = not ability_used
			value = "BURST" if ready else "used"
		"orc":
			col = Color(1, 0.35, 0.25)
			frac = rage / maxf(t("human_bar_max"), 1.0)
			var bers := berserk_until >= clock_ms
			label = "BERSERK" if bers else "RAGE %d" % int(rage)
			ready = not ability_used and bool(kit.get("ability_ready", true)) and not bers
			value = "RAGE!" if ready else ("%.1fs" % ((berserk_until - clock_ms) / 1000.0) if bers else "rest")
	draw_rect(b, Color(1, 1, 1, 0.06))
	draw_rect(Rect2(b.position, Vector2(b.size.x * clampf(frac, 0.0, 1.0), b.size.y)), Color(col, 0.35))
	draw_rect(b, Color(col, 0.85 if ready else 0.35), false, 2.0)
	_text(font, b.position + Vector2(0, 24), label, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 14, Color(1, 1, 1, 0.7))
	_text(font, b.position + Vector2(0, 50), value, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 20, Color(1, 1, 1, 0.95 if ready else 0.5))
