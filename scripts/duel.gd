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

## SETTLE: a strike was parried early; its swing still plays out to impact
## before the opening starts.
## MENU: picking an enemy before a duel.
enum Phase { PAUSE, STRING, OPENING, BREAK, WON, LOST, SETTLE, MENU }

const DIR_NAMES := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]

var tuning: Dictionary = {}
var spells: Array = []
var enemies: Array = []
var enemy_def: Dictionary = {}  # the chosen enemy; its "tuning" overrides tuning.json
var run_mode := false  # this duel was started from the map; ending it returns there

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
	spells = _load_json("res://data/spells.json").get("spells", [])
	enemies = _load_json("res://data/enemies.json").get("enemies", [])
	if not enemies.is_empty():
		enemy_def = enemies[0]
	var wdata := _load_json("res://data/weapons.json")
	for id in wdata.get("loadout", []):
		for wpn in wdata.get("weapons", []):
			if wpn["id"] == id:
				weapons.append(wpn)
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
	if et.has(key):
		return float(et[key])
	return float(tuning.get(key, 0))


## A number from the current weapon, falling back to tuning.json.
func w(key: String) -> float:
	var wpn := weapon()
	return float(wpn[key]) if wpn.has(key) else t(key)


func weapon() -> Dictionary:
	return weapons[weapon_idx] if weapon_idx < weapons.size() else {}


func _other_weapon() -> Dictionary:
	return weapons[(weapon_idx + 1) % weapons.size()] if weapons.size() > 1 else {}


func _is_human() -> bool:
	return str(tuning.get("player_race", "")) == "human"


func _reset() -> void:
	player_hp = t("player_max_health")
	enemy_hp = t("enemy_max_health")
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


## A duel on a map road: that enemy, starting at the health the run carries.
func start_run_duel(enemy_id: String, hp: float) -> void:
	for i in enemies.size():
		if enemies[i]["id"] == enemy_id:
			choose_enemy(i)
			break
	player_hp = clampf(hp, 1.0, t("player_max_health"))
	run_mode = true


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
	enemy_def = enemies[i]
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


func _resolve_strike(parried: bool, perfect: bool) -> void:
	strike_resolved.emit(strike_dir, parried, perfect)
	last_dir = strike_dir
	last_impact_ms = impact_ms
	if parried:
		perfects_this_string += 1 if perfect else 0
		_add_posture(t("posture_per_perfect") if perfect else t("posture_per_normal"))
		_flash(Color(1, 0.9, 0.4) if perfect else Color(0.6, 0.8, 1.0), "PERFECT" if perfect else "Parry")
		add_fx("spark_perfect" if perfect else "spark", 220)
	else:
		missed_this_string = true
		player_hp -= t("damage_taken_per_hit")
		_flash(Color(1, 0.2, 0.2), "Hit!")
		if player_hp <= 0:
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
	phase_end_ms = clock_ms + minf(length, t("opening_max_ms"))
	casting = false
	cast_input.clear()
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
	_flash(Color(1, 0.6, 0.1), "POSTURE BREAK")


func _add_posture(amount: float) -> void:
	if phase == Phase.BREAK:
		return  # already broken; don't restart the break timer
	if _shocked():
		amount *= t("shock_posture_mult")
	posture += amount
	if posture >= t("posture_max"):
		_enter_break()


func _damage_enemy(amount: float) -> void:
	enemy_hp -= amount
	if enemy_hp <= 0:
		phase = Phase.WON


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	var speed := float(tuning.get("game_speed", 1.0))
	if phase == Phase.OPENING:
		speed *= t("opening_time_scale")  # slow motion while the prompt plays out
	clock_ms += delta * 1000.0 * speed
	_tick_debuffs()
	effects = effects.filter(func(e): return clock_ms < e["t0"] + e["dur"])
	match phase:
		Phase.PAUSE:
			if clock_ms >= phase_end_ms:
				_start_string()
		Phase.STRING:
			if clock_ms > impact_ms + t("parry_late_ms"):
				_resolve_strike(false, false)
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
	if phase == Phase.MENU:
		if code >= KEY_1 and code <= KEY_9:
			choose_enemy(code - KEY_1)
		elif code == KEY_M:
			map_requested.emit()
		return
	if code == KEY_TAB or code == KEY_SHIFT:
		swap_weapon()
	elif code == KEY_R:
		spend_bar()
	elif keys.has(code):
		_on_swipe(keys[code])
	elif code == KEY_S or code == KEY_SPACE:
		_on_tap()
	elif code == KEY_G:
		show_guide = not show_guide


## A short touch: buttons first, then whatever a tap means in this phase.
func _on_tap_at(p: Vector2) -> void:
	if phase == Phase.MENU:
		if _map_button_rect().has_point(p):
			map_requested.emit()
			return
		for i in enemies.size():
			if _menu_card(i).has_point(p):
				choose_enemy(i)
		return
	if _in_guide_toggle(p):
		show_guide = not show_guide
	elif _swap_rect().has_point(p):
		swap_weapon()
	elif _is_human() and _bar_rect().has_point(p):
		spend_bar()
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


## Every swipe in an opening or a break is a hit. Swipes that follow a combo's
## symbol build toward its finisher; finishing one ends an opening (a break
## keeps running).
func _weapon_hit(dir: int) -> void:
	var broken := phase == Phase.BREAK
	var dmg := w("break_hit_damage") if broken else t("opening_hit_damage")
	_damage_enemy(dmg)
	attack_hit.emit(dir)
	_flash(Color(1, 0.6, 0.1) if broken else Color(1, 1, 1), "-%d" % int(dmg))
	if not _attack_window():
		return
	if not broken:
		_add_posture(t("opening_hit_posture"))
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
			_apply_effect(cmb["effect"], float(cmb["amount"]) * b["mult"] * b["times"])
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
	if w("qte_finisher_damage") > 0.0:
		_damage_enemy(w("qte_finisher_damage") * scale)
		if phase != Phase.OPENING:
			return
	_flash(Color(1, 0.85, 0.4), "Guard broken!" + b["note"])
	_add_posture(w("qte_finisher_posture") * scale)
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
	swap_ready_ms = clock_ms + t("swap_cooldown_ms")
	swap_bonus_armed = true
	if phase == Phase.OPENING:
		# Swapping eats into the opening, and the prompt is re-dealt for the new weapon.
		phase_end_ms -= t("swap_opening_cost_ms")
		_roll_qte()
	_flash(Color(0.85, 0.85, 0.95), weapon().get("name", ""))
	weapon_swapped.emit(weapon().get("id", ""))


## Human: every combo input adds to the bar.
func _gain_bar() -> void:
	if _is_human():
		human_bar = minf(human_bar + t("human_bar_per_input"), t("human_bar_max"))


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


func _apply_effect(effect: String, amount: float) -> void:
	match effect:
		"damage":
			_damage_enemy(amount)
		"posture":
			_add_posture(amount)
		"heal":
			player_hp = minf(player_hp + amount, t("player_max_health"))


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
	_apply_effect(s["effect"], float(s["amount"]))
	_flash(Color(0.5, 0.8, 1.0), s["name"])
	add_fx(s.get("fx", ""), 450)
	spell_cast.emit(s["name"])
	if s.has("debuff"):
		_apply_debuff(s["debuff"])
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
	_bar(Vector2((size.x - ebw) / 2.0, 44), ebw, enemy_hp / t("enemy_max_health"), Color(0.8, 0.3, 0.35), "Enemy", font)
	_bar(Vector2((size.x - ebw) / 2.0, 88), ebw, posture / t("posture_max"), Color(1, 0.7, 0.2), "Posture", font)
	_bar(Vector2(48, size.y - 70), size.x * 0.3, player_hp / t("player_max_health"), Color(0.3, 0.8, 0.5), "You", font)

	draw_string(font, Vector2(48, size.y - 22), build_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.35))

	# Guide toggle button
	var g := _guide_toggle_rect()
	draw_rect(g, Color(1, 1, 1, 0.12 if show_guide else 0.05))
	draw_string(font, g.position + Vector2(0, g.size.y * 0.62), "Guide " + ("ON" if show_guide else "OFF"), HORIZONTAL_ALIGNMENT_CENTER, g.size.x, 20, Color(1, 1, 1, 0.8 if show_guide else 0.45))

	# Phase info
	var info := ""
	match phase:
		Phase.OPENING:
			var left := (phase_end_ms - clock_ms) / 1000.0
			info = ("DRAWING  %.1fs" % left) if casting else "OPENING  follow the arrows, or draw a spell  %.1fs" % left
		Phase.BREAK:
			info = ("DRAWING  %.1fs" if casting else "BREAK  flick, combo or spell  %.1fs") % ((phase_end_ms - clock_ms) / 1000.0)
		Phase.WON:
			info = "Victory. Tap to continue" if run_mode else "Victory. Tap to choose a bounty"
		Phase.LOST:
			info = "Defeated. Tap to continue" if run_mode else "Defeated. Tap to choose a bounty"
	if info != "":
		draw_string(font, Vector2(0, 150), info, HORIZONTAL_ALIGNMENT_CENTER, size.x, 28)

	_draw_effects(center, font)
	_draw_debuffs(size, center, font)

	if phase == Phase.OPENING and not casting:
		_draw_qte(center)
	if phase != Phase.MENU:
		_draw_panels(size, font)
	if _attack_window():
		if touch_active and stroke.size() >= 2 and casting:
			draw_polyline(stroke, Color(0.45, 0.85, 1.0, 0.35), 16.0, true)
			draw_polyline(stroke, Color(0.75, 0.95, 1.0, 0.95), 5.0, true)

	if clock_ms < message_until_ms:
		draw_string(font, Vector2(center.x - 300, center.y + 140), message, HORIZONTAL_ALIGNMENT_CENTER, 600, 40, flash_color)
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
		draw_string(font, Vector2(0, size.y / 2.0), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, size.x, 36)


## Spells top left (blue), the weapon and its break combos on the right
## (gold), buttons bottom right. Lists dim when they can't be used now.
func _draw_panels(size: Vector2, font: Font) -> void:
	var blue := Color(0.45, 0.85, 1.0)
	var gold := Color(1, 0.8, 0.4)
	# Spells: usable in openings and breaks
	var spell_dim := 1.0 if _attack_window() else 0.4
	draw_string(font, Vector2(30, 34), "SPELLS  draw in one stroke", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(blue, 0.8 * spell_dim))
	_draw_move_list(spells, cast_input, casting, casting, 66, 30, 140, 40, 13.0, font, blue, spell_dim)
	# Weapon: name, style, break combos (usable in breaks)
	var x := size.x - 360.0
	var y := size.y * 0.3
	var wpn := weapon()
	draw_string(font, Vector2(x, y), str(wpn.get("name", "")).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, gold)
	draw_string(font, Vector2(x, y + 24), str(wpn.get("style", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.55))
	if swap_bonus_armed:
		draw_string(font, Vector2(x, y + 46), "First combo after swap +%d%%" % int(round((t("swap_bonus_mult") - 1.0) * 100)), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(gold, 0.9))
	var combo_dim := 1.0 if phase == Phase.BREAK else 0.4
	draw_string(font, Vector2(x, y + 78), "BREAK COMBOS  start anywhere, loop", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(gold, 0.8 * combo_dim))
	_draw_move_list(combos, combo_input, not casting, false, y + 110, x, x + 110, 40, 13.0, font, gold, combo_dim, true)
	_draw_buttons(size, font)


## A list of named arrow symbols. Steps entered so far light up on every entry
## that still matches; while casting, entries that can't match fade out.
func _draw_move_list(list: Array, input: Array, active: bool, fade_others: bool, y: float, name_x: float, arrows_x: float, step: float, r: float, font: Font, hi: Color, dim := 1.0, loop := false) -> float:
	var n := input.size()
	for item in list:
		var sym: Array = item["symbol"]
		var off := (_loop_offset(sym, input) if loop else (0 if sym.slice(0, n) == input else -1)) if n > 0 else -1
		var matching: bool = off >= 0
		var row_alpha := 0.25 if (fade_others and not matching and n > 0) else 1.0
		if not active and not fade_others and casting:
			row_alpha = 0.35
		row_alpha *= dim
		draw_string(font, Vector2(name_x, y + 7), item["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(1, 1, 1, 0.85 * row_alpha))
		for i in sym.size():
			var done := active and matching and posmod(i - off, sym.size()) < n
			var col := Color(hi, dim) if done else Color(1, 1, 1, 0.7 * row_alpha)
			_draw_arrow(Vector2(arrows_x + i * step, y), DIR_NAMES.find(sym[i]), r, col, 4.0 if done else 3.0)
		y += 36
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
		draw_string(font, r.position + Vector2(0, 24), "SWAP TO", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 14, Color(1, 1, 1, 0.6 if ready else 0.3))
		draw_string(font, r.position + Vector2(0, 50), str(_other_weapon().get("name", "")), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 20, Color(1, 1, 1, 0.95 if ready else 0.4))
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
		draw_string(font, b.position + Vector2(0, 24), label, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 14, Color(1, 1, 1, 0.7))
		draw_string(font, b.position + Vector2(0, 50), value, HORIZONTAL_ALIGNMENT_CENTER, b.size.x, 22, Color(1, 1, 1, 0.95))


func _menu_card(i: int) -> Rect2:
	var size := get_viewport_rect().size
	var gap := 40.0
	var cw := minf(380.0, (size.x - 80.0 - gap * (enemies.size() - 1)) / maxf(enemies.size(), 1))
	var ch := 220.0
	var total := enemies.size() * cw + (enemies.size() - 1) * gap
	return Rect2(Vector2((size.x - total) / 2.0 + i * (cw + gap), size.y * 0.36), Vector2(cw, ch))


func _draw_menu(size: Vector2, font: Font) -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.04, 0.06, 0.82))
	draw_string(font, Vector2(0, size.y * 0.24), "Choose your bounty", HORIZONTAL_ALIGNMENT_CENTER, size.x, 40)
	for i in enemies.size():
		var r := _menu_card(i)
		var e: Dictionary = enemies[i]
		draw_rect(r, Color(1, 1, 1, 0.08))
		draw_rect(r, Color(1, 0.8, 0.4, 0.7), false, 2.0)
		draw_string(font, r.position + Vector2(0, 62), str(e.get("name", e.get("id", ""))), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 34, Color(1, 0.85, 0.5))
		draw_multiline_string(font, r.position + Vector2(24, 110), str(e.get("blurb", "")), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 48, 20, 3, Color(1, 1, 1, 0.75))
		draw_string(font, r.position + Vector2(0, r.size.y - 24), "Tap to fight", HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 18, Color(1, 1, 1, 0.5))
	var m := _map_button_rect()
	draw_rect(m, Color(1, 0.8, 0.4, 0.15))
	draw_rect(m, Color(1, 0.8, 0.4, 0.8), false, 2.0)
	draw_string(font, m.position + Vector2(0, m.size.y / 2.0 + 9), "Back to the map", HORIZONTAL_ALIGNMENT_CENTER, m.size.x, 24, Color(1, 1, 1, 0.9))


func _map_button_rect() -> Rect2:
	var size := get_viewport_rect().size
	return Rect2(Vector2(size.x / 2.0 - 160, size.y * 0.36 + 250), Vector2(320, 60))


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
	draw_line(c - v * r, tip, col, width, true)
	draw_line(tip, tip - v.rotated(0.6) * r * 0.7, col, width, true)
	draw_line(tip, tip - v.rotated(-0.6) * r * 0.7, col, width, true)


func _bar(pos: Vector2, w: float, frac: float, col: Color, label: String, font: Font) -> void:
	draw_rect(Rect2(pos, Vector2(w, 18)), Color(1, 1, 1, 0.1))
	draw_rect(Rect2(pos, Vector2(w * clampf(frac, 0.0, 1.0), 18)), col)
	draw_string(font, pos + Vector2(0, -6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, 0.7))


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
		draw_string(font, Vector2(x, y), "BURN %.1fs" % ((burn_until - clock_ms) / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(1, 0.6, 0.2))
		x += 150.0
	if _shocked():
		var j := int(clock_ms / 60.0)
		for i in 3:
			var c := enemy_at + Vector2(sin(j * 3.1 + i * 2.0) * 50.0, cos(j * 1.7 + i) * 60.0)
			draw_line(c, c + Vector2(14, -10), Color(0.7, 0.9, 1.0, 0.9), 3.0, true)
			draw_line(c + Vector2(14, -10), c + Vector2(4, 12), Color(0.7, 0.9, 1.0, 0.9), 3.0, true)
		draw_string(font, Vector2(x, y), "SHOCK %.1fs" % ((shock_until - clock_ms) / 1000.0), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(0.6, 0.85, 1.0))
