extends SceneTree
## The skeleton's systems: godot --headless -s tests/run_test.gd
## Recruits and races, traits, spells and charges, enemy mechanics, world
## turns, fires, rewards, nemeses, retirement, the smith, favour, saving,
## and the map, hall and choice panel working together.

var r
var d
var ok := true
var ran := false


func _init() -> void:
	r = load("res://scripts/run.gd").new()
	r.save_enabled = false
	root.add_child(r)
	d = load("res://scripts/duel.gd").new()
	root.add_child(d)
	d.set_process(false)


func _process(_delta: float) -> bool:
	if ran:
		return true
	ran = true
	_run()
	return false


func _check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	ok = ok and cond


func _hero(race: String) -> void:
	var rec: Dictionary = r.make_recruit(race)
	rec["armour"] = "leathers"  # no Shrug, so hits land as the checks expect
	rec["techniques"] = []
	r.draft = [rec]
	r.hire(0)


## A duel against `base` with the current hero's kit, ready to poke at.
func _duel(base := "bandit", mods := []) -> void:
	d.start_run_duel({"base": base, "mods": mods}, r.max_hp(), r.duel_kit())
	d.phase = d.Phase.PAUSE


## Perfect bot: parries on the beat, finishes prompts, flicks in breaks,
## uses the race ability whenever it can.
func _bot_fight(base: String) -> String:
	d.start_run_duel({"base": base}, r.max_hp(), r.duel_kit())
	var step := 1.0 / 60.0
	for i in range(60 * 150):
		d._process(step)
		match d.phase:
			d.Phase.STRING:
				if absf(d.clock_ms - d.impact_ms) < 10:
					d._on_swipe(d.strike_dir)
			d.Phase.OPENING:
				d.use_ability()
				if d.phase == d.Phase.OPENING and d.qte_pos < d.qte_seq.size():
					d._on_swipe(d.qte_seq[d.qte_pos])
			d.Phase.BREAK:
				d.use_ability()
				if d.phase == d.Phase.BREAK:
					d._on_swipe(i % 8)
			d.Phase.FLURRY:
				d._on_swipe(d.flurry_dir)
		if d.phase in [d.Phase.WON, d.Phase.LOST]:
			break
	return d.Phase.keys()[d.phase]


func _run() -> void:
	# ---- draft and hire
	var dr: Array = r.roll_draft()
	_check(dr.size() == 3 and dr.all(func(x): return r.races.has(x["race"]) and x["weapons"].size() == 1 and x["spells"].size() == 1 and x["techniques"].size() == 1 and x["armour"] != ""), "draft: 3 recruits, each with race, weapon, spell, technique and armour")
	r.hire(1)
	_check(not r.hero.is_empty() and r.hero["hp"] == r.max_hp() and r.max_hp() > 100.0, "hiring sets health to max, armour adds health (%s)" % r.max_hp())

	# ---- every race beats a bandit with a perfect bot, through its own kit
	for race in ["human", "elf", "dwarf", "orc"]:
		_hero(race)
		r.hero["spells"] = ["Bolt"]
		var res := _bot_fight("bandit")
		_check(res == "WON", "%s hero with %s beats a bandit (%s)" % [race, r.weapon_name(r.hero["weapons"][0]), res])

	# ---- elf weave and flurry
	_hero("elf")
	r.hero["weapons"].append(r.make_weapon("sword", 0))
	_duel()
	d._fill_elf_slot("magic")
	d.weapon_idx = 0
	d._on_finisher()
	_check(not d._elf_full(), "elf: two of three slots is not enough")
	d.weapon_idx = 1
	d._on_finisher()
	_check(d._elf_full(), "elf: a spell and a finisher with each weapon fill the slots")
	d._enter_opening()
	d.use_ability()
	_check(d.phase == d.Phase.FLURRY, "elf: the ability starts a flurry in an opening")
	var hp0: float = d.enemy_hp
	d._on_swipe(d.flurry_dir)
	_check(d.flurry_count == 1 and d.enemy_hp < hp0, "elf: a matching flick in the flurry hits")
	d._on_swipe((d.flurry_dir + 1) % 8)
	_check(d.phase == d.Phase.PAUSE, "elf: the first miss ends the flurry")
	d._fill_elf_slot("magic")
	d._take_hit(1)
	_check(d.elf_slots.is_empty(), "elf: taking a hit clears the slots")

	# ---- dwarf second wind and burst
	_hero("dwarf")
	_duel()
	for i in 4:
		d._on_parried(true)
	var before: float = d.player_hp
	d.player_hp -= 30
	d._take_hit(10)
	_check(d.player_hp == before - 20 and d.dwarf_wind == 0.0, "dwarf: full second wind turns the next hit into healing")
	d.phase = d.Phase.STRING
	var p0: float = d.posture
	d.use_ability()
	_check(d.posture == p0 + d.t("dwarf_burst_posture") and d.ability_used, "dwarf: the burst adds posture once")

	# ---- orc rage and berserk
	_hero("orc")
	_duel()
	d.rage = 50
	d.player_hp = 100
	d._take_hit(10)
	_check(absf(d.player_hp - (100 - 10 * (1 - 0.4 * 0.5))) < 0.01, "orc: rage shrinks damage taken (%s)" % d.player_hp)
	d.phase = d.Phase.STRING
	d.use_ability()
	_check(d.berserk_until > d.clock_ms and d._orc_dealt_mult() == d.t("orc_berserk_dealt_mult"), "orc: the ability goes straight to berserk")
	d.clock_ms = d.berserk_until + 1
	d._tick_race(0.016)
	_check(d.rage == 0.0 and d.berserk_until < 0, "orc: berserk ends with rage drained to zero")

	# ---- traits
	_hero("human")
	r.hero["techniques"] = ["iron_skin", "riposte"]
	r.hero["armour"] = "mail"
	_duel()
	d.player_hp = 100
	d._take_hit(10)
	_check(d.player_hp == 100 and d.shrug_used, "heavy mail: the first hit of the duel does nothing")
	d.hits_this_string = 0
	d._take_hit(10)
	_check(d.player_hp == 95, "iron skin: the first hit of a string is halved (%s)" % d.player_hp)
	var e0: float = d.enemy_hp
	for i in 3:
		d._on_parried(true)
	_check(d.enemy_hp == e0 - 10, "riposte: three perfect parries in a row strike back")
	r.hero["weapons"] = [{"class": "spear", "rarity": 1, "traits": ["flip_bonus"]}]
	_duel()
	d._enter_break()
	d._on_swipe(0)
	var e1: float = d.enemy_hp
	d._on_swipe(4)
	_check(absf((e1 - d.enemy_hp) - 7 * 1.25 * 1.3) < 0.01, "spear flow and Whiplash: a flip in a break deals +25%% and +30%% (%s)" % (e1 - d.enemy_hp))

	# ---- enemies: armour, ward, feint
	r.hero["weapons"] = [{"class": "sword", "rarity": 0, "traits": []}]
	r.hero["spells"] = ["Bolt", "Shatter"]
	_duel("armoured")
	d._enter_break()
	var e2: float = d.enemy_hp
	d._on_swipe(0)
	_check(e2 - d.enemy_hp == 3.0, "armoured: weapon hits deal half")
	d._enter_opening()
	d.charges = 3
	d._cast_symbol(["E", "SW", "E"])
	_check(d.armour_mult == 1.0, "Shatter cracks armour")
	_duel("cultist")
	d._enter_opening()
	d.charges = 3
	var e3: float = d.enemy_hp
	d._cast_symbol(["NE", "SE", "NE"])
	_check(d.enemy_hp == e3 and not d._shocked(), "warded: Bolt deals nothing and shocks nothing")
	d.enemy_def["flags"]["feint_chance"] = 1.0
	d._next_strike(d.clock_ms)
	var first: int = d.strike_dir
	d.phase = d.Phase.STRING
	d.clock_ms = d.feint_at_ms + 1
	d._process(0.0)
	_check(d.strike_dir != first, "elite feint: the strike switches direction mid wind-up")

	# ---- spell charges, ward, enchant, new spells
	_hero("human")
	r.hero["spells"] = ["Bolt", "Ward", "Flame edge", "Mend"]
	_duel()
	d._enter_opening()
	d.charges = 0.0
	var e4: float = d.enemy_hp
	d._cast_symbol(["NE", "SE", "NE"])
	_check(d.enemy_hp == e4 and d.phase == d.Phase.OPENING, "no charge: the spell doesn't go off and the opening stays")
	d.charges = 0.0
	d._on_parried(true)
	d._on_parried(true)
	_check(d.charges == 1.0, "two perfect parries earn a charge")
	d._cast_symbol(["N", "S", "N"])
	d.player_hp = 100
	d._take_hit(10)
	_check(d.player_hp == 100 and d.ward_hits == 0, "Ward blocks the next hit")
	d._enter_opening()
	d.charges = 3
	d._cast_symbol(["W", "NE", "S"])
	d._enter_break()
	d._on_swipe(0)
	_check(d._burning() and d.enchant_hits == 2, "Flame edge: weapon hits set the enemy burning")

	# ---- world turns, ageing, raids
	r.new_world()
	_hero("human")
	_check(r.world["fires"].size() == 3, "the bounty board fills to 3 fires")
	var m0: int = r.world["month"]
	var heads: Array = r.world_turn()
	_check(r.world["month"] == m0 + 1 and heads.size() <= 3, "a world turn advances a month, at most 3 headlines")
	for i in 40:
		r.world_turn()
	_check(r.hero["ailments"].size() >= 2, "an ageing hero picks up ailments (%s at %d)" % [r.ailment_names(), int(r.hero["age"])])
	_check(r.duel_kit()["tuning_add"].size() >= 1, "ailments change the hero's duel numbers")
	r.new_world()
	r.world["fires"] = []
	var raid: Dictionary = r._make_raid("ashgrin")
	r.world["fires"] = [raid]
	r.world["month"] = int(raid["expires"]) + 1
	r._resolve_fires()
	_check(r.place_owner(raid["place"]) == "bandit", "an ignored raid hands the town to the raiders")

	# ---- rewards: coin and XP, level, drop and graft, bounty pick
	r.new_world()
	_hero("human")
	var coin0: int = r.hero["coin"]
	var evs: Array = r.on_duel_won({"base": "bandit", "mods": ["target"]}, {"hp": 50, "spells": 0, "hits": 5})
	_check(r.hero["coin"] > coin0 and r.hero["xp"] + r.hero["level"] > 1 and evs[0]["kind"] == "text", "a win pays coin and XP")
	_check(evs.any(func(e): return e["kind"] == "level"), "a bounty's XP is enough to level up")
	_check(evs.any(func(e): return e["kind"] == "bounty") and evs.any(func(e): return e["kind"] == "drop"), "a bounty target gives a reward pick and a weapon")
	r.resolve({"kind": "level"}, 0)
	_check(r.hero["stats"]["physique"] == 1 and r.duel_kit()["weapon_mult"] > 1.0, "a stat point in Physique raises weapon damage")
	r.hero["weapons"] = [{"class": "sword", "rarity": 2, "traits": ["quick_swap", "flip_bonus"]}]
	var follow: Array = r.resolve({"kind": "drop", "weapon": {"class": "dagger", "rarity": 0, "traits": []}}, 0)
	_check(r.hero["weapons"][0]["class"] == "dagger" and follow.size() == 1 and follow[0]["kind"] == "graft", "replacing a weapon offers a graft")
	r.resolve(follow[0], 1)
	_check(r.hero["weapons"][0]["traits"] == ["flip_bonus"], "grafting moves one trait onto the new weapon")
	r.resolve({"kind": "bounty", "options": ["riposte", "Ward"]}, 1)
	_check("Ward" in r.hero["spells"], "a bounty pick can teach a spell")

	# ---- nemesis: death promotes the killer, and again
	var n: Dictionary = r.on_death({"base": "bandit", "faction": "ashgrin"})
	_check(r.hero.is_empty() and r.world["wall"].size() == 1 and n["rank"] == 1, "death: badge on the wall, the killer becomes a rank 1 nemesis")
	_hero("orc")
	var n2: Dictionary = r.on_death(r.nemesis_spec(n))
	_check(n2["id"] == n["id"] and n2["rank"] == 2 and n2["adapt"].size() == 1, "dying to a nemesis ranks it up with an adaptation")
	var seen := false
	for i in 20:
		r.world["fires"] = []
		r.refresh_fires()
		seen = seen or r.world["fires"].any(func(f): return f["type"] == "nemesis" and f["target"]["rank"] == 2)
	_check(seen, "a nemesis turns up on the bounty board at its rank")

	# ---- retire and train, smith
	_hero("dwarf")
	r.hero["techniques"] = ["second_breath"]
	var tech: String = r.hero["techniques"][0]
	r.retire()
	_check(r.world["trainers"].size() == 1 and r.world["wall"][-1]["how"] == "retired", "retiring leaves a trainer and a badge")
	_hero("human")
	r.hero["techniques"] = []
	r.hero["coin"] = 200
	_check(r.train(0) and tech in r.hero["techniques"], "a trainer teaches their technique for coin")
	var t: String = r.smith_upgrade(0)
	_check(t != "" and r.hero["weapons"][0]["rarity"] == 1 and t in r.hero["weapons"][0]["traits"], "the smith raises rarity and adds a trait")

	# ---- favour
	r.new_world()
	_hero("orc")
	_check(r.is_friendly("bloodtusk") and not r.is_friendly("ashgrin"), "an orc hero is welcome with the orc tribe, not the bandits")
	_hero("human")
	_check(not r.is_friendly("bloodtusk"), "a human hero isn't")
	r.add_deed("lantern", 5)
	_check(r.is_friendly("lantern"), "good deeds can win a faction over")

	# ---- save and load
	r.save_enabled = true
	r.save_game()
	var name0: String = r.hero["name"]
	r.hero = {}
	_check(r.load_game() and r.hero["name"] == name0, "the world and hero save and load")
	r.reset_world()
	r.save_enabled = false
	_check(r.hero.is_empty() and r.world["wall"].is_empty(), "a new world wipes everything")

	_map_flow()
	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)


## Map, hall and choice panel together: draft, take a fire, settle it, die.
func _map_flow() -> void:
	var ch = load("res://scripts/choice.gd").new()
	root.add_child(ch)
	var hub = load("res://scripts/hub.gd").new()
	hub.run = r
	hub.choice = ch
	root.add_child(hub)
	var m = load("res://scripts/map.gd").new()
	m.duel = d
	m.run = r
	m.choice = ch
	m.hub = hub
	root.add_child(m)
	m.set_process(false)
	m._route_start()
	_check(hub.visible and ch.is_open() and ch.current["options"].size() == 3, "no hero: the hall opens with a draft of 3")
	ch.pick(0)
	_check(not r.hero.is_empty() and m.hp > 0, "picking a recruit hires them")
	# Take a fire at Millbrook and go there.
	r.world["fires"] = [{"id": "f1", "type": "contract", "faction": "ashgrin", "place": "millbrook", "expires": 99,
		"target": {"base": "bandit", "name": "Varka", "title": "the Red", "faction": "ashgrin", "mods": ["target"]}}]
	hub.press("Bounty board")
	hub.press(r.fire_text(r.world["fires"][0]))
	_check(r.world["active_fire"] == "f1", "tapping a fire on the board takes it")
	hub.press("Set out")
	m.open()
	_check(m.visible and not hub.visible, "Set out shows the map")
	m.select("millbrook")
	_check(m.chain[-1]["type"] == "target" and m.preview_text().contains("bounty target"), "the road into the fire's place ends with its target (%s)" % m.preview_text())
	m.chain = [m.chain[-1]]
	m.go()
	m.advance()
	_check(d.run_mode and d.enemy_def["name"].begins_with("Varka") and d.kit.size() > 0, "the target duel uses the hero's kit against the named target")
	d.phase = d.Phase.WON
	d._on_tap()
	_check(r.world["active_fire"] == "" and r.fire("f1").is_empty() and ch.is_open(), "beating the target settles the fire and shows spoils")
	var guard := 0
	while ch.is_open() and guard < 20:
		ch.pick(ch.current["options"].size() - 1)
		guard += 1
	m.advance()
	_check(m.at == "millbrook" and int(r.world["month"]) >= 1, "arriving ends the hop and turns the world")
	# Die on the next road.
	m.select("greywater")
	m.chain = [{"type": "duel", "enemy": "orc", "spec": {"base": "orc", "faction": "bloodtusk", "mods": []}, "text": "", "done": false}]
	m.go()
	m.advance()
	d.phase = d.Phase.LOST
	d._on_tap()
	_check(m.mode == m.Mode.DEAD and r.hero.is_empty() and r.world["nemeses"].size() >= 1, "dying ends the hero and makes a nemesis")
	m.tap_at(m.main_button_rect().get_center())
	_check(hub.visible and ch.is_open() and m.at == "hall", "back at the hall, the next draft waits")
