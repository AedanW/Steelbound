extends Node2D
## One-enemy swipe duel: parry strike strings, cast spells in openings,
## break posture for free hits. All numbers come from res://data/*.json.

signal strike_resolved(dir: int, parried: bool, perfect: bool)
signal attack_hit(dir: int)
signal attack_blocked(dir: int)  # a prompt flick the enemy blocks
signal spell_cast(spell_name: String)
signal fizzled
signal exploded

## SETTLE: a strike was parried early; its swing still plays out to impact
## before the opening starts.
enum Phase { PAUSE, STRING, OPENING, BREAK, WON, LOST, SETTLE }

const DIR_NAMES := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]

var tuning: Dictionary = {}
var spells: Array = []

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


func _ready() -> void:
	tuning = _load_json("res://data/tuning.json")
	spells = _load_json("res://data/spells.json").get("spells", [])
	combos = _load_json("res://data/weapons.json").get("combos", [])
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
	return float(tuning.get(key, 0))


func _reset() -> void:
	player_hp = t("player_max_health")
	enemy_hp = t("enemy_max_health")
	posture = 0.0
	casting = false
	cast_input.clear()
	burn_until = -1.0
	shock_until = -1.0
	effects.clear()
	_enter_pause()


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
	var n := randi_range(int(t("qte_min_len")), int(t("qte_max_len")))
	var four := int(t("qte_directions")) == 4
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
				if _in_guide_toggle(event.position):
					show_guide = not show_guide
				elif phase == Phase.WON or phase == Phase.LOST:
					_reset()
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
	_on_swipe(_dir_index(v))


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
	if keys.has(code):
		_on_swipe(keys[code])
	elif code == KEY_S or code == KEY_SPACE:
		_on_tap()
	elif code == KEY_G:
		show_guide = not show_guide


func _on_tap() -> void:
	match phase:
		Phase.WON, Phase.LOST:
			_reset()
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
	var dmg := t("break_hit_damage") if broken else t("opening_hit_damage")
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
	for cmb in combos:
		var sym: Array = cmb["symbol"]
		if sym == combo_input:
			_apply_effect(cmb["effect"], float(cmb["amount"]))
			_flash(Color(1, 0.85, 0.4), cmb["name"] + "!")
			add_fx(cmb.get("fx", "slash_x"), 320)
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
	if qte_pos < qte_seq.size():
		attack_blocked.emit(dir)
		add_fx("spark", 180)
		add_fx("shield", t("qte_shield_ms"))
		return
	attack_hit.emit(dir)
	add_fx("slash_x", 320)
	if t("qte_finisher_damage") > 0.0:
		_damage_enemy(t("qte_finisher_damage"))
		if phase != Phase.OPENING:
			return
	_flash(Color(1, 0.85, 0.4), "Guard broken!")
	_add_posture(t("qte_finisher_posture"))
	if phase == Phase.OPENING:
		_enter_pause(t("after_opening_pause_ms"))


func _any_prefix(list: Array, input: Array) -> bool:
	for item in list:
		var sym: Array = item["symbol"]
		if sym.slice(0, input.size()) == input:
			return true
	return false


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
			info = "Victory. Tap to restart"
		Phase.LOST:
			info = "Defeated. Tap to restart"
	if info != "":
		draw_string(font, Vector2(0, 150), info, HORIZONTAL_ALIGNMENT_CENTER, size.x, 28)

	_draw_effects(center, font)
	_draw_debuffs(size, center, font)

	if phase == Phase.OPENING and not casting:
		_draw_qte(center)
	if _attack_window():
		_draw_spell_list(size, font)
		if touch_active and stroke.size() >= 2 and casting:
			draw_polyline(stroke, Color(0.45, 0.85, 1.0, 0.35), 16.0, true)
			draw_polyline(stroke, Color(0.75, 0.95, 1.0, 0.95), 5.0, true)

	if clock_ms < message_until_ms:
		draw_string(font, Vector2(center.x - 300, center.y + 140), message, HORIZONTAL_ALIGNMENT_CENTER, 600, 40, flash_color)
		if message == "Fizzle" and not fizzle_read.is_empty():
			var x0 := center.x - (fizzle_read.size() - 1) * 25.0
			for i in fizzle_read.size():
				_draw_arrow(Vector2(x0 + i * 50, center.y + 180), DIR_NAMES.find(fizzle_read[i]), 15.0, Color(1, 1, 1, 0.7), 3.0)

	# The game is landscape; ask portrait players to turn the phone.
	if size.x < size.y:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.05, 0.08, 0.92))
		draw_string(font, Vector2(0, size.y / 2.0), "Turn your phone sideways", HORIZONTAL_ALIGNMENT_CENTER, size.x, 36)


## Combo and spell lists with arrows. Steps entered so far light up on every
## entry that still matches; while casting, entries that can't match fade out.
func _draw_spell_list(size: Vector2, font: Font) -> void:
	var y := size.y * 0.3
	if phase == Phase.BREAK:  # weapon combos are a break thing; openings use the prompt
		y = _draw_move_list(combos, combo_input, not casting, false, y, size, font, Color(1, 0.8, 0.4))
		y += 10
	_draw_move_list(spells, cast_input, casting, casting, y, size, font, Color(0.45, 0.85, 1.0))


func _draw_move_list(list: Array, input: Array, active: bool, fade_others: bool, y: float, size: Vector2, font: Font, hi: Color) -> float:
	var n := input.size()
	var name_x := size.x * 0.69
	var arrows_x := size.x * 0.8
	for item in list:
		var sym: Array = item["symbol"]
		var matching: bool = n > 0 and sym.slice(0, n) == input
		var row_alpha := 0.25 if (fade_others and not matching and n > 0) else 1.0
		if not active and not fade_others and casting:
			row_alpha = 0.35
		draw_string(font, Vector2(name_x, y + 8), item["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color(1, 1, 1, 0.85 * row_alpha))
		for i in sym.size():
			var done := active and matching and i < n
			var col := hi if done else Color(1, 1, 1, 0.7 * row_alpha)
			_draw_arrow(Vector2(arrows_x + i * 50, y), DIR_NAMES.find(sym[i]), 16.0, col, 4.0 if done else 3.0)
		y += 42
	return y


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
		var k := clampf((clock_ms - e["t0"]) / e["dur"], 0.0, 1.0)  # 0 → 1 over its life
		var fade := 1.0 - k
		match e["fx"]:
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
