extends Node
## Run and world state: the hero, the guild, factions, fires, nemeses, loot,
## levels, ageing and the save file. No drawing here; the map, the hall and
## the duel call into it. Every number comes from res://data/*.json.

signal changed

const SAVE_PATH := "user://steelbound_save.json"
const STATS := ["physique", "magic", "toughness", "speed"]

var races: Dictionary = {}
var traits: Dictionary = {}  # id -> trait
var loot: Dictionary = {}
var prog: Dictionary = {}
var fdata: Dictionary = {}
var factions: Dictionary = {}
var wdata: Dictionary = {}
var weapon_classes: Dictionary = {}  # class id -> template
var spells: Array = []
var enemies: Dictionary = {}  # id -> def
var modifiers: Dictionary = {}
var map_data: Dictionary = {}

var hero: Dictionary = {}  # empty: no hero, the hall drafts one
var world: Dictionary = {}
var draft: Array = []
var save_enabled := true


func _ready() -> void:
	load_data()
	if not save_enabled or not load_game():
		new_world()


func _json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Missing data file: " + path)
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func load_data() -> void:
	races = _json("res://data/races.json").get("races", {})
	for tr in _json("res://data/traits.json").get("traits", []):
		traits[tr["id"]] = tr
	loot = _json("res://data/loot.json")
	prog = _json("res://data/progression.json")
	fdata = _json("res://data/factions.json")
	factions = fdata.get("factions", {})
	wdata = _json("res://data/world.json")
	for wpn in _json("res://data/weapons.json").get("weapons", []):
		weapon_classes[wpn.get("class", wpn["id"])] = wpn
	spells = _json("res://data/spells.json").get("spells", [])
	var edata := _json("res://data/enemies.json")
	for e in edata.get("enemies", []):
		enemies[e["id"]] = e
	modifiers = edata.get("modifiers", {})
	map_data = _json("res://data/map.json")


# ---------------------------------------------------------------- world

func new_world() -> void:
	hero = {}
	world = {
		"month": 0,
		"at": str(map_data.get("home", "hall")),
		"cleared": {},
		"place_owner": {},
		"road_owner": {},
		"deeds": {},
		"power": {},
		"fires": [],
		"active_fire": "",
		"nemeses": [],
		"wall": [],
		"trainers": [],
		"headlines": [],
		"next_id": 1,
	}
	for f in factions:
		world["deeds"][f] = 0
		world["power"][f] = 0
	refresh_fires()
	save_game()


func _id() -> String:
	world["next_id"] = int(world["next_id"]) + 1
	return str(int(world["next_id"]))


func place(id: String) -> Dictionary:
	for p in map_data.get("places", []):
		if p["id"] == id:
			return p
	return {}


func place_owner(id: String) -> String:
	return str(world["place_owner"].get(id, place(id).get("owner", "")))


func road_key(r: Dictionary) -> String:
	return "%s|%s" % [r["a"], r["b"]]


func road_base_owner(r: Dictionary) -> String:
	return str(world["road_owner"].get(road_key(r), r["owner"]))


func faction_of_owner(owner_id: String) -> String:
	return str(map_data.get("owners", {}).get(owner_id, {}).get("faction", ""))


func owner_of_faction(f: String) -> String:
	return str(factions.get(f, {}).get("owner", ""))


## Hidden favour toward the current hero: alignment, shared race, deeds.
func favour(f: String) -> float:
	var fd: Dictionary = factions.get(f, {})
	var v := float(fdata.get("alignment_base", {}).get(fd.get("alignment", "neutral"), 0))
	if not hero.is_empty() and fd.get("race", "") == hero.get("race", ""):
		v += float(fdata.get("race_bonus", 30))
	v += float(world["deeds"].get(f, 0)) * float(fdata.get("deed_points", 5))
	return v


func is_friendly(f: String) -> bool:
	return f != "" and favour(f) >= float(fdata.get("friendly_at", 20))


func add_deed(f: String, n: int) -> void:
	if factions.has(f):
		world["deeds"][f] = int(world["deeds"].get(f, 0)) + n


func hostile_factions() -> Array:
	return factions.keys().filter(func(f): return not is_friendly(f))


func _headline(key: String, vals: Dictionary) -> void:
	var s: String = wdata.get("headlines", {}).get(key, key)
	for k in vals:
		s = s.replace("{%s}" % k, str(vals[k]))
	world["headlines"].append(s)


## One world turn: time passes, every faction acts, fires play out, the hero ages.
func world_turn() -> Array:
	world["headlines"] = []
	world["month"] = int(world["month"]) + 1
	for f in factions:
		_faction_act(f)
	_resolve_fires()
	_towns_recover()
	if not hero.is_empty():
		_age_hero()
	refresh_fires()
	var heads: Array = world["headlines"]
	var n := int(wdata.get("max_headlines", 3))
	if heads.size() > n:
		heads = heads.slice(heads.size() - n)
		world["headlines"] = heads
	changed.emit()
	return heads


func _pick(weights: Dictionary) -> String:
	var total := 0.0
	for k in weights:
		total += float(weights[k])
	var x := randf() * total
	for k in weights:
		x -= float(weights[k])
		if x <= 0.0:
			return k
	return weights.keys()[0] if not weights.is_empty() else ""


## Towns that fell to a raid can drive the raiders out on their own.
func _towns_recover() -> void:
	for pid in world["place_owner"].keys():
		if place(pid).get("owner", "") == "town" and world["place_owner"][pid] != "town":
			if randf() < float(wdata.get("town_recover_chance", 0.08)):
				var f := faction_of_owner(world["place_owner"][pid])
				world["place_owner"].erase(pid)
				_headline("recovered", {"place": place(pid).get("name", ""), "faction": factions.get(f, {}).get("name", "the raiders")})


func _faction_act(f: String) -> void:
	var name: String = factions[f]["name"]
	match _pick(wdata.get("faction_actions", {"idle": 1})):
		"grow":
			var p := int(world["power"].get(f, 0))
			if p < int(fdata.get("power_max", 5)):
				world["power"][f] = p + 1
				_headline("grow", {"faction": name})
		"take":
			var r := _road_to_take(f)
			if not r.is_empty():
				world["road_owner"][road_key(r)] = owner_of_faction(f)
				_headline("take", {"faction": name, "road": r["name"]})
		"raid":
			if world["fires"].size() < int(wdata.get("max_fires", 3)) and not is_friendly(f):
				var fire := _make_raid(f)
				if not fire.is_empty():
					world["fires"].append(fire)
					_headline("raid", {"faction": name, "place": place(fire["place"]).get("name", "")})


## A town or wild road next to one of the faction's places, not cleared.
func _road_to_take(f: String) -> Dictionary:
	var own := owner_of_faction(f)
	var options := []
	for r in map_data.get("roads", []):
		var bo := road_base_owner(r)
		if bo != "town" and bo != "wilds":
			continue
		if int(world["cleared"].get(road_key(r), 0)) > 0:
			continue
		if place_owner(r["a"]) == own or place_owner(r["b"]) == own:
			options.append(r)
	return options[randi() % options.size()] if not options.is_empty() else {}


# ---------------------------------------------------------------- fires

func fire(id: String) -> Dictionary:
	for f in world["fires"]:
		if f["id"] == id:
			return f
	return {}


func active_fire() -> Dictionary:
	return fire(str(world.get("active_fire", "")))


func refresh_fires() -> void:
	var guard := 0
	while world["fires"].size() < int(wdata.get("max_fires", 3)) and guard < 20:
		guard += 1
		var weights: Dictionary = wdata.get("fire_weights", {}).duplicate()
		if _free_nemeses().is_empty():
			weights.erase("nemesis")
		var f := {}
		match _pick(weights):
			"contract":
				f = _make_contract()
			"raid":
				var hf := hostile_factions()
				if not hf.is_empty():
					f = _make_raid(hf[randi() % hf.size()])
			"nemesis":
				f = _make_nemesis_fire()
		if not f.is_empty():
			world["fires"].append(f)


func _faction_places(f: String) -> Array:
	var own := owner_of_faction(f)
	return map_data.get("places", []).filter(func(p): return place_owner(p["id"]) == own).map(func(p): return p["id"])


func _enemy_pool(f: String) -> Dictionary:
	var out := {}
	for e in map_data.get("owners", {}).get(owner_of_faction(f), {}).get("enemies", []):
		out[e[0]] = e[1]
	return out


func _new_name() -> Array:
	var names: Array = wdata.get("target_names", ["Nameless"])
	var titles: Array = wdata.get("titles", [""])
	return [names[randi() % names.size()], titles[randi() % titles.size()]]


func _make_contract() -> Dictionary:
	var hf := hostile_factions()
	hf.shuffle()
	for f in hf:
		var places := _faction_places(f)
		if places.is_empty():
			continue
		var nm := _new_name()
		return {
			"id": _id(), "type": "contract", "faction": f,
			"place": places[randi() % places.size()],
			"target": {"base": _pick(_enemy_pool(f)), "name": nm[0], "title": nm[1], "faction": f, "mods": ["target"]},
			"expires": int(world["month"]) + int(wdata.get("contract_months", 6)),
		}
	return {}


func _make_raid(f: String) -> Dictionary:
	var towns: Array = map_data.get("places", []).filter(func(p): return place_owner(p["id"]) == "town")
	for x in world["fires"]:
		towns = towns.filter(func(p): return p["id"] != x.get("place", ""))
	if towns.is_empty() or _enemy_pool(f).is_empty():
		return {}
	var nm := _new_name()
	return {
		"id": _id(), "type": "raid", "faction": f,
		"place": towns[randi() % towns.size()]["id"],
		"target": {"base": _pick(_enemy_pool(f)), "name": nm[0], "title": nm[1], "faction": f, "mods": ["target", "elite"]},
		"expires": int(world["month"]) + int(wdata.get("raid_months", 3)),
	}


func _free_nemeses() -> Array:
	var on_board: Array = world["fires"].map(func(f): return f.get("nemesis", ""))
	return world["nemeses"].filter(func(n): return n.get("alive", true) and not (n["id"] in on_board))


func _make_nemesis_fire() -> Dictionary:
	var free := _free_nemeses()
	if free.is_empty():
		return {}
	var n: Dictionary = free[randi() % free.size()]
	var places := _faction_places(n.get("faction", ""))
	if places.is_empty():
		places = map_data.get("places", []).filter(func(p): return p["id"] != map_data.get("home", "hall")).map(func(p): return p["id"])
	return {
		"id": _id(), "type": "nemesis", "faction": n.get("faction", ""), "nemesis": n["id"],
		"place": places[randi() % places.size()],
		"target": nemesis_spec(n),
		"expires": int(world["month"]) + 99,
	}


func _resolve_fires() -> void:
	var keep := []
	for f in world["fires"]:
		if int(world["month"]) <= int(f["expires"]) or f["id"] == world["active_fire"] and f["type"] != "raid":
			keep.append(f)
			continue
		var fname: String = factions.get(f["faction"], {}).get("name", "")
		if f["type"] == "raid":
			world["place_owner"][f["place"]] = owner_of_faction(f["faction"])
			_headline("raid_fell", {"place": place(f["place"]).get("name", ""), "faction": fname})
		elif f["type"] == "contract":
			_headline("contract_expired", {"target": f["target"]["name"]})
		if f["id"] == world["active_fire"]:
			world["active_fire"] = ""
	world["fires"] = keep


func choose_fire(id: String) -> void:
	if not fire(id).is_empty():
		world["active_fire"] = id
		save_game()


func fire_text(f: Dictionary) -> String:
	var t: Dictionary = f.get("target", {})
	var who := "%s %s" % [t.get("name", ""), t.get("title", "")]
	var where: String = place(f.get("place", "")).get("name", "")
	var fname: String = factions.get(f.get("faction", ""), {}).get("name", "")
	var left := int(f.get("expires", 0)) - int(world["month"])
	match f.get("type", ""):
		"contract":
			return "Contract: %s (%s) at %s. %d months left." % [who, fname, where, left]
		"raid":
			return "Raid: %s leads %s on %s. Falls in %d months." % [who, fname, where, left]
		"nemesis":
			return "Nemesis: %s, rank %d, seen at %s." % [who, int(t.get("rank", 1)), where]
	return who


# ---------------------------------------------------------------- nemeses

func nemesis(id: String) -> Dictionary:
	for n in world["nemeses"]:
		if n["id"] == id:
			return n
	return {}


func nemesis_spec(n: Dictionary) -> Dictionary:
	return {
		"base": n["base"], "name": n["name"], "title": n["title"], "faction": n.get("faction", ""),
		"rank": int(n["rank"]), "nemesis": n["id"], "mods": ["target"] + Array(n.get("adapt", [])),
	}


## Your killer is promoted: a new nemesis at rank 1, or a known one ranks up
## with a new title and an adaptation.
func promote_killer(spec: Dictionary) -> Dictionary:
	var n := nemesis(str(spec.get("nemesis", "")))
	var nm := _new_name()
	if n.is_empty():
		n = {
			"id": _id(), "base": spec.get("base", "bandit"), "faction": spec.get("faction", ""),
			"name": spec.get("name", "") if spec.get("name", "") != "" else nm[0],
			"title": spec.get("title", "") if spec.get("title", "") != "" else nm[1],
			"rank": 1, "adapt": [], "alive": true, "kills": 1,
		}
		world["nemeses"].append(n)
	else:
		n["rank"] = mini(int(n["rank"]) + 1, int(wdata.get("nemesis_rank_max", 3)))
		n["title"] = nm[1]
		n["kills"] = int(n.get("kills", 0)) + 1
		_adapt(n, ["relentless", "baiter", "armoured", "warded"].pick_random())
	return n


func _adapt(n: Dictionary, a: String) -> void:
	var list: Array = n.get("adapt", [])
	if not (a in list):
		list.append(a)
	n["adapt"] = list


# ---------------------------------------------------------------- hero

func roll_draft() -> Array:
	draft = []
	# Two weighted toward races of factions that like the guild, one wild card.
	var weights := {}
	for r in races:
		weights[r] = 1.0
	for f in factions:
		if float(world["deeds"].get(f, 0)) > 0:
			var r: String = factions[f].get("race", "")
			if weights.has(r):
				weights[r] += float(world["deeds"][f])
	for i in 3:
		var race: String = _pick(weights) if i < 2 else races.keys().pick_random()
		draft.append(make_recruit(race))
	return draft


func make_recruit(race: String) -> Dictionary:
	var rd: Dictionary = races.get(race, {})
	var names: Array = rd.get("names", ["Recruit"])
	var age_r: Array = rd.get("age", [20, 30])
	var classes: Array = rd.get("classes", ["sword"])
	var starters := spells.filter(func(s): return s.get("starter", false))
	var techs := traits.values().filter(func(tr): return tr["kind"] == "technique")
	var armours: Array = loot.get("armour", [])
	var age := randi_range(int(age_r[0]), int(age_r[1]))
	return {
		"name": names[randi() % names.size()], "race": race,
		"age": float(age), "start_age": float(age),
		"level": 1, "xp": 0, "points": 0,
		"stats": {"physique": 0, "magic": 0, "toughness": 0, "speed": 0},
		"coin": 20, "hp": -1.0,
		"weapons": [make_weapon(classes[randi() % classes.size()], 0)],
		"spells": [starters[randi() % starters.size()]["name"]] if not starters.is_empty() else [],
		"techniques": [techs[randi() % techs.size()]["id"]] if not techs.is_empty() else [],
		"armour": armours[randi() % armours.size()]["id"] if not armours.is_empty() else "",
		"ailments": [], "ability_cd": 0, "kills": 0, "hops": 0,
	}


func hire(i: int) -> void:
	if i < 0 or i >= draft.size():
		return
	hero = draft[i]
	hero["hp"] = max_hp()
	draft = []
	world["at"] = str(map_data.get("home", "hall"))
	world["active_fire"] = ""
	save_game()
	changed.emit()


func make_weapon(cls: String, rarity: int) -> Dictionary:
	var pool := traits.values().filter(func(tr): return tr["kind"] == "weapon").map(func(tr): return tr["id"])
	pool.shuffle()
	return {"class": cls, "rarity": rarity, "traits": pool.slice(0, rarity)}


func random_drop() -> Dictionary:
	var w: Array = loot.get("drop_rarity_weights", [1])
	var rw := {}
	for i in w.size():
		rw[str(i)] = w[i]
	return make_weapon(weapon_classes.keys().pick_random(), int(_pick(rw)))


func weapon_name(wpn: Dictionary) -> String:
	var rar: Array = loot.get("rarities", ["Common"])
	var base: String = weapon_classes.get(wpn.get("class", ""), {}).get("name", wpn.get("class", ""))
	var r := int(wpn.get("rarity", 0))
	return base if r == 0 else "%s %s" % [rar[mini(r, rar.size() - 1)], base.to_lower()]


func trait_name(id: String) -> String:
	return str(traits.get(id, {}).get("name", id))


func weapon_line(wpn: Dictionary) -> String:
	var tr: Array = wpn.get("traits", []).map(func(x): return trait_name(x))
	return weapon_name(wpn) + ("" if tr.is_empty() else " (%s)" % ", ".join(tr))


func armour_def() -> Dictionary:
	for a in loot.get("armour", []):
		if a["id"] == hero.get("armour", ""):
			return a
	return {}


func stat(s: String) -> int:
	return int(hero.get("stats", {}).get(s, 0))


func _stat_cfg(s: String) -> Dictionary:
	return prog.get("stats", {}).get(s, {})


func max_hp() -> float:
	return float(prog.get("base_health", 100)) + stat("toughness") * float(_stat_cfg("toughness").get("health", 10)) + float(armour_def().get("health", 0))


func spell_slots() -> int:
	return int(prog.get("spell_slots", 2)) + int(floor(stat("magic") * float(prog.get("spell_slots_per_magic", 0.5))))


func race_ability_ready() -> bool:
	return int(hero.get("ability_cd", 0)) <= 0


## Everything the duel needs about the hero.
func duel_kit() -> Dictionary:
	var add := {}
	for s in STATS:
		for k in _stat_cfg(s).get("tuning_add", {}):
			add[k] = float(add.get(k, 0)) + float(_stat_cfg(s)["tuning_add"][k]) * stat(s)
	for aid in hero.get("ailments", []):
		for a in prog.get("ailments", []):
			if a["id"] == aid:
				for k in a.get("tuning_add", {}):
					add[k] = float(add.get(k, 0)) + float(a["tuning_add"][k])
	var wlist := []
	for i in hero.get("weapons", []).size():
		var inst: Dictionary = hero["weapons"][i]
		var d: Dictionary = weapon_classes.get(inst["class"], {}).duplicate(true)
		d["id"] = inst["class"]
		d["name"] = weapon_name(inst)
		d["traits"] = inst.get("traits", []).duplicate()
		wlist.append(d)
	var tlist: Array = hero.get("techniques", []).duplicate()
	var arm := armour_def()
	if arm.has("trait"):
		tlist.append(arm["trait"])
	var tvals := {}
	var tnames := {}
	for id in traits:
		tvals[id] = float(traits[id].get("value", 0))
		tnames[id] = str(traits[id].get("name", id))
	return {
		"race": hero.get("race", "human"),
		"weapons": wlist,
		"spells": hero.get("spells", []).duplicate(),
		"traits": tlist,
		"trait_values": tvals,
		"trait_names": tnames,
		"tuning_add": add,
		"max_hp": max_hp(),
		"weapon_mult": 1.0 + stat("physique") * float(_stat_cfg("physique").get("weapon_mult", 0.1)),
		"posture_mult": 1.0 + stat("physique") * float(_stat_cfg("physique").get("posture_mult", 0.05)),
		"spell_mult": 1.0 + stat("magic") * float(_stat_cfg("magic").get("spell_mult", 0.15)),
		"extra_charges": int(stat("magic") / maxi(int(_stat_cfg("magic").get("charges_per", 3)), 1)),
		"parry_heal": stat("toughness") * float(_stat_cfg("toughness").get("parry_heal", 0.5)),
		"ability_ready": race_ability_ready(),
	}


func _age_hero() -> void:
	var speed_cut := stat("speed") * float(_stat_cfg("speed").get("ageing_mult", 0.05))
	hero["age"] = float(hero["age"]) + float(prog.get("years_per_hop", 0.5)) * maxf(0.2, 1.0 - speed_cut)
	hero["hops"] = int(hero.get("hops", 0)) + 1
	var years := float(hero["age"]) - float(hero.get("start_age", hero["age"]))
	var due := 0
	for a in prog.get("ailment_ages", []):
		if years >= float(a):
			due += 1
	var have: Array = hero.get("ailments", [])
	if have.size() < due:
		var options: Array = prog.get("ailments", []).filter(func(a): return not (a["id"] in have))
		if not options.is_empty():
			var a: Dictionary = options[randi() % options.size()]
			have.append(a["id"])
			hero["ailments"] = have
			_headline("ailment", {"hero": hero["name"], "ailment": str(a["name"]).to_lower()})


func ailment_names() -> Array:
	var out := []
	for aid in hero.get("ailments", []):
		for a in prog.get("ailments", []):
			if a["id"] == aid:
				out.append(a["name"])
	return out


# ---------------------------------------------------------------- encounters and rewards

## A fighter for an encounter on ground the faction holds.
func make_spec(base: String, faction: String, elite := false) -> Dictionary:
	var spec := {"base": base, "faction": faction, "mods": ["elite"] if elite else [], "power": int(world["power"].get(faction, 0))}
	if elite:
		var nm := _new_name()
		spec["name"] = nm[0]
		spec["title"] = nm[1]
	return spec


## Health multiplier from faction power and nemesis rank.
func spec_health_mult(spec: Dictionary) -> float:
	var m := 1.0 + float(spec.get("power", 0)) * float(fdata.get("power_health_per", 0.08))
	m += float(spec.get("rank", 0)) * float(wdata.get("nemesis_health_per_rank", 0.15))
	return m


## A won duel. Returns the events to show, in order: text lines and choices
## (level, drop, bounty). result: won, hp, spells, hits from the duel.
func on_duel_won(spec: Dictionary, result: Dictionary) -> Array:
	var events := []
	hero["hp"] = maxf(1.0, float(result.get("hp", hero.get("hp", 1))))
	var mods: Array = spec.get("mods", [])
	var is_target := "target" in mods
	var is_elite := "elite" in mods
	var cr: Array = loot.get("coin_per_win", [5, 10])
	var coin := float(randi_range(int(cr[0]), int(cr[1])))
	if is_target:
		coin *= float(loot.get("target_coin_mult", 4))
	elif is_elite:
		coin *= float(loot.get("elite_coin_mult", 2.5))
	var xp := int(prog.get("xp_target" if is_target else ("xp_elite" if is_elite else "xp_per_win"), 10))
	hero["coin"] = int(hero.get("coin", 0)) + int(coin)
	hero["kills"] = int(hero.get("kills", 0)) + 1
	add_deed(str(spec.get("faction", "")), -1)
	events.append({"kind": "text", "text": "+%d coin, +%d XP" % [int(coin), xp]})
	events += gain_xp(xp)
	if hero.get("race", "") == "orc" and result.get("ability_used", false):
		hero["ability_cd"] = int(_tuning_num("orc_ability_cooldown_fights", 3))
	elif int(hero.get("ability_cd", 0)) > 0:
		hero["ability_cd"] = int(hero["ability_cd"]) - 1
	# Named enemies may flee and come back adapted to how you fought.
	if spec.get("name", "") != "" and randf() < float(wdata.get("flee_chance", 0.3)):
		var n := nemesis(str(spec.get("nemesis", "")))
		if n.is_empty():
			n = promote_killer(spec)
			n["kills"] = 0
		_adapt(n, "warded" if int(result.get("spells", 0)) > int(result.get("hits", 0)) else "armoured")
		_headline("fled", {"target": n["name"]})
		events.append({"kind": "text", "text": "%s %s escapes, swearing revenge." % [n["name"], n["title"]]})
	elif spec.has("nemesis"):
		nemesis(str(spec["nemesis"]))["alive"] = false
	var chance := float(loot.get("elite_drop_chance" if (is_elite or is_target) else "drop_chance", 0.25))
	if randf() < chance:
		events.append({"kind": "drop", "weapon": random_drop()})
	if is_target:
		events.append({"kind": "bounty", "options": bounty_options(spec)})
	save_game()
	return events


func _tuning_num(key: String, dflt: float) -> float:
	return float(_json("res://data/tuning.json").get(key, dflt))


func gain_xp(xp: int) -> Array:
	var events := []
	hero["xp"] = int(hero.get("xp", 0)) + xp
	var need := int(prog.get("xp_per_level", 30)) * int(hero["level"])
	while int(hero["xp"]) >= need:
		hero["xp"] = int(hero["xp"]) - need
		hero["level"] = int(hero["level"]) + 1
		hero["points"] = int(hero.get("points", 0)) + 1
		events.append({"kind": "level"})
		need = int(prog.get("xp_per_level", 30)) * int(hero["level"])
	return events


## 3 picks from what the target had: its 'teaches' list, topped up at random.
func bounty_options(spec: Dictionary) -> Array:
	var pool: Array = enemies.get(spec.get("base", ""), {}).get("teaches", []).duplicate()
	var have: Array = hero.get("techniques", []) + hero.get("spells", [])
	pool = pool.filter(func(x): return not (x in have))
	var extra := traits.values().filter(func(tr): return tr["kind"] == "technique" and not (tr["id"] in have) and not (tr["id"] in pool)).map(func(tr): return tr["id"])
	extra.shuffle()
	pool += extra
	return pool.slice(0, 3)


func is_spell(x: String) -> bool:
	return spells.any(func(s): return s["name"] == x)


func learn(x: String) -> void:
	if is_spell(x):
		var list: Array = hero.get("spells", [])
		if not (x in list):
			if list.size() >= spell_slots():
				list.pop_front()
			list.append(x)
		hero["spells"] = list
	else:
		var tl: Array = hero.get("techniques", [])
		if not (x in tl):
			tl.append(x)
		hero["techniques"] = tl


func option_text(x: String) -> String:
	if is_spell(x):
		for s in spells:
			if s["name"] == x:
				return "Spell: %s (%s)" % [x, " ".join(s["symbol"])]
	return "%s: %s" % [trait_name(x), traits.get(x, {}).get("text", "")]


## Apply a choice from an event. Returns follow-up events (a graft choice).
func resolve(ev: Dictionary, i: int) -> Array:
	match ev.get("kind", ""):
		"level":
			if i >= 0 and i < STATS.size() and int(hero.get("points", 0)) > 0:
				hero["stats"][STATS[i]] = stat(STATS[i]) + 1
				hero["points"] = int(hero["points"]) - 1
				if STATS[i] == "toughness":
					hero["hp"] = float(hero["hp"]) + float(_stat_cfg("toughness").get("health", 10))
		"bounty":
			var opts: Array = ev.get("options", [])
			if i >= 0 and i < opts.size():
				learn(opts[i])
		"drop":
			var ws: Array = hero.get("weapons", [])
			if i >= 0 and i < 2:
				var neww: Dictionary = ev["weapon"]
				if i >= ws.size():
					ws.append(neww)
				else:
					var old: Dictionary = ws[i]
					ws[i] = neww
					var graftable: Array = old.get("traits", []).filter(func(x): return not (x in neww.get("traits", [])))
					if not graftable.is_empty() and neww["traits"].size() < int(loot.get("graft_max_traits", 3)):
						return [{"kind": "graft", "weapon": neww, "options": graftable}]
				hero["weapons"] = ws
		"graft":
			var opts: Array = ev.get("options", [])
			if i >= 0 and i < opts.size():
				(ev["weapon"]["traits"] as Array).append(opts[i])
		"shop":
			return shop_buy(i)
	save_game()
	changed.emit()
	return []


func event_choice(ev: Dictionary) -> Dictionary:
	## Title, body and option labels for an event's pick-one panel.
	match ev.get("kind", ""):
		"text":
			return {"title": "Spoils", "body": ev["text"], "options": ["Continue"]}
		"level":
			var opts := []
			for s in STATS:
				opts.append("%s %d: %s" % [_stat_cfg(s).get("name", s), stat(s) + 1, _stat_cfg(s).get("text", "")])
			return {"title": "Level %d" % int(hero["level"]), "body": "Pick a stat to raise.", "options": opts}
		"drop":
			var w: Dictionary = ev["weapon"]
			var ws: Array = hero.get("weapons", [])
			var opts := []
			for i in 2:
				opts.append("Take it, replace %s" % weapon_name(ws[i]) if i < ws.size() else "Take it into the empty slot")
			opts.append("Leave it")
			return {"title": "Weapon found", "body": weapon_line(w) + "\n" + _traits_text(w.get("traits", [])), "options": opts}
		"graft":
			var opts: Array = ev["options"].map(func(x): return "Graft %s: %s" % [trait_name(x), traits.get(x, {}).get("text", "")])
			opts.append("Graft nothing")
			return {"title": "Graft a trait", "body": "Move one trait from the old weapon onto %s." % weapon_name(ev["weapon"]), "options": opts}
		"bounty":
			var opts: Array = ev["options"].map(func(x): return option_text(x))
			return {"title": "Bounty reward", "body": "Pick one thing you learned from the fight.", "options": opts + ["Take nothing"]}
		"shop":
			var s: Dictionary = loot.get("shop", {})
			return {"title": "Trader", "body": ("%s\n" % ev["note"] if ev.has("note") else "") + "You have %d coin." % int(hero.get("coin", 0)), "options": [
				"Bandages: heal %d%% (%d coin)" % [int(float(s.get("heal_frac", 0.4)) * 100), int(s.get("heal_cost", 10))],
				"A weapon off the rack (%d coin)" % int(s.get("weapon_cost", 30)),
				"A spell scroll (%d coin)" % int(s.get("spell_cost", 25)),
				"Move on"]}
	return {"title": "", "body": "", "options": ["Continue"]}


func _traits_text(list: Array) -> String:
	return "\n".join(list.map(func(x): return "• " + traits.get(x, {}).get("text", x)))


func shop_buy(i: int) -> Array:
	var s: Dictionary = loot.get("shop", {})
	var coin := int(hero.get("coin", 0))
	match i:
		0:
			if coin >= int(s.get("heal_cost", 10)):
				hero["coin"] = coin - int(s.get("heal_cost", 10))
				hero["hp"] = minf(max_hp(), float(hero["hp"]) + max_hp() * float(s.get("heal_frac", 0.4)))
				return [{"kind": "shop"}]
		1:
			if coin >= int(s.get("weapon_cost", 30)):
				hero["coin"] = coin - int(s.get("weapon_cost", 30))
				return [{"kind": "drop", "weapon": random_drop()}, {"kind": "shop"}]
		2:
			var unknown := spells.filter(func(x): return not (x["name"] in hero.get("spells", [])))
			if coin >= int(s.get("spell_cost", 25)) and not unknown.is_empty():
				hero["coin"] = coin - int(s.get("spell_cost", 25))
				var sp: String = unknown.pick_random()["name"]
				learn(sp)
				return [{"kind": "text", "text": "Learned %s." % sp}, {"kind": "shop"}]
	if i >= 0 and i < 3:
		return [{"kind": "shop", "note": "Not enough coin."}]
	return []


func cache_events() -> Array:
	var cr: Array = loot.get("cache_coin", [8, 20])
	var coin := randi_range(int(cr[0]), int(cr[1]))
	hero["coin"] = int(hero.get("coin", 0)) + coin
	var ev := [{"kind": "text", "text": "Found %d coin." % coin}]
	if randf() < float(loot.get("cache_drop_chance", 0.35)):
		ev.append({"kind": "drop", "weapon": random_drop()})
	return ev


## The fire's target was beaten.
func complete_fire(f: Dictionary) -> void:
	if f.get("type", "") == "raid":
		_headline("raid_saved", {"place": place(f["place"]).get("name", "")})
		for fid in factions:
			if owner_of_faction(fid) == "town":
				add_deed(fid, 2)
	else:
		add_deed(str(f.get("faction", "")), -2)
	if f.has("nemesis"):
		var n := nemesis(str(f["nemesis"]))
		if not n.is_empty() and n.get("alive", true):
			pass  # it fled; it stays on the loose
	world["fires"] = world["fires"].filter(func(x): return x["id"] != f["id"])
	world["active_fire"] = ""
	refresh_fires()


# ---------------------------------------------------------------- death, retirement, smith, trainer

func on_death(spec: Dictionary) -> Dictionary:
	var n := promote_killer(spec)
	world["wall"].append({
		"name": hero.get("name", ""), "race": hero.get("race", ""), "age": int(hero.get("age", 0)),
		"level": int(hero.get("level", 1)), "how": "fell", "by": "%s %s" % [n["name"], n["title"]],
		"month": int(world["month"]),
	})
	world["headlines"] = []
	_headline("promoted", {"target": n["name"], "hero": hero.get("name", ""), "rank": int(n["rank"])})
	hero = {}
	world["at"] = str(map_data.get("home", "hall"))
	world["active_fire"] = ""
	save_game()
	changed.emit()
	return n


func retire() -> void:
	if hero.is_empty():
		return
	world["wall"].append({
		"name": hero["name"], "race": hero["race"], "age": int(hero["age"]), "level": int(hero["level"]),
		"how": "retired", "by": "", "month": int(world["month"]),
	})
	if not hero.get("techniques", []).is_empty():
		world["trainers"].append({"name": hero["name"], "technique": hero["techniques"][0]})
	hero = {}
	save_game()
	changed.emit()


func smith_cost(i: int) -> int:
	var ws: Array = hero.get("weapons", [])
	if i >= ws.size():
		return -1
	var costs: Array = loot.get("smith_cost", [25, 50, 90])
	var r := int(ws[i].get("rarity", 0))
	return int(costs[r]) if r < costs.size() else -1


## Raise a weapon's rarity one step: one new trait roll. Legendary is done.
func smith_upgrade(i: int) -> String:
	var cost := smith_cost(i)
	if cost < 0 or int(hero.get("coin", 0)) < cost:
		return ""
	var wpn: Dictionary = hero["weapons"][i]
	var pool := traits.values().filter(func(tr): return tr["kind"] == "weapon" and not (tr["id"] in wpn["traits"])).map(func(tr): return tr["id"])
	if pool.is_empty():
		return ""
	hero["coin"] = int(hero["coin"]) - cost
	wpn["rarity"] = int(wpn["rarity"]) + 1
	var t: String = pool.pick_random()
	wpn["traits"].append(t)
	save_game()
	changed.emit()
	return t


func train(i: int) -> bool:
	var tr: Array = world.get("trainers", [])
	var cost := int(loot.get("trainer_cost", 40))
	if i < 0 or i >= tr.size() or int(hero.get("coin", 0)) < cost:
		return false
	var tech: String = tr[i]["technique"]
	if tech in hero.get("techniques", []):
		return false
	hero["coin"] = int(hero["coin"]) - cost
	learn(tech)
	save_game()
	changed.emit()
	return true


# ---------------------------------------------------------------- save

func save_game() -> void:
	if not save_enabled:
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"version": 1, "hero": hero, "world": world}))


func load_game() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	var parsed = JSON.parse_string(f.get_as_text()) if f != null else null
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) != 1:
		return false
	hero = parsed.get("hero", {})
	world = parsed.get("world", {})
	return not world.is_empty()


func reset_world() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(SAVE_PATH)
	new_world()
	changed.emit()
