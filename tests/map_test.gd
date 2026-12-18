extends SceneTree
## Map traversal logic: godot --headless -s tests/map_test.gd

var d
var m
var ok := true
var ran := false


func _init() -> void:
	d = load("res://scripts/duel.gd").new()
	root.add_child(d)
	d.set_process(false)
	m = load("res://scripts/map.gd").new()
	m.duel = d
	root.add_child(m)
	m.set_process(false)


func _process(_delta: float) -> bool:
	if ran:
		return true
	ran = true
	_run()
	return false


func _check(cond: bool, label: String) -> void:
	print(("PASS  " if cond else "FAIL  ") + label)
	ok = ok and cond


func _run() -> void:
	_check(m.visible and m.mode == m.Mode.MAP and m.at == "hall" and m.hp == 100.0, "starts on the map at the guild hall, full health")
	m.select("kraal")
	_check(m.mode == m.Mode.MAP, "a place with no road from here can't be picked")
	m.tap_at(m.place_pos("millbrook"))
	_check(m.mode == m.Mode.PREVIEW and m.sel_to == "millbrook" and m.chain.size() >= 3 and m.chain.size() <= 5, "tapping a neighbour previews a 3-5 step chain")
	_check(m.preview_text().begins_with("North lane: home ground"), "preview names the road and its threat (%s)" % m.preview_text())
	_check(m.count("duel") == 0, "guild roads roll no fights")
	m.tap_at(m.cancel_button_rect().get_center())
	_check(m.mode == m.Mode.MAP and m.sel_road.is_empty(), "cancel goes back to the map")

	# A bandit road with a set chain: fight, rest, quiet.
	m.at = "millbrook"
	m.select("greywater")
	m.chain = [
		{"type": "duel", "enemy": "bandit", "text": "", "done": false},
		{"type": "rest", "enemy": "", "text": "Barn.", "done": false},
		{"type": "quiet", "enemy": "", "text": "Mud.", "done": false},
	]
	_check(m.preview_text() == "Greywater road: bandit heavy, 1 fight, 1 rest, 1 quiet stretch", "preview counts the chain (%s)" % m.preview_text())
	m.hp = 70.0
	m.tap_at(m.main_button_rect().get_center())
	_check(m.mode == m.Mode.CHAIN and m.step == 0, "Set out starts the chain")
	m.advance()
	_check(not m.visible and d.run_mode and d.enemy_def["id"] == "bandit" and d.player_hp == 70.0, "Fight starts a real bandit duel at the carried health")
	d.player_hp = 52.0
	d.phase = d.Phase.WON
	d._on_tap()
	_check(m.visible and m.chain[0]["done"] and m.hp == 52.0 and not d.run_mode and d.phase == d.Phase.MENU, "winning returns to the map with the health left")
	m.advance()
	_check(m.step == 1 and m.hp == 82.0, "rest heals 30%% (%s)" % m.hp)
	m.advance()
	m.advance()
	_check(m.mode == m.Mode.MAP and m.at == "greywater" and m.cleared.get("millbrook|greywater", 0) == 3, "finishing the chain arrives and clears the road for 3 crossings")

	# Cleared roads roll no fights.
	var fights := 0
	for i in 50:
		m.select("millbrook")
		fights += m.count("duel")
		m.cancel()
	_check(fights == 0 and m.road_owner(m.road_between("greywater", "millbrook")) == "cleared", "a cleared road rolls no fights")
	m.select("millbrook")
	m.go()
	while m.mode == m.Mode.CHAIN:
		m.advance()
	_check(m.at == "millbrook" and m.cleared["millbrook|greywater"] == 2, "crossing a cleared road uses one crossing")

	# Losing a duel sends you home.
	m.select("mill")
	m.chain = [{"type": "duel", "enemy": "orc", "text": "", "done": false}]
	m.go()
	m.advance()
	_check(d.enemy_def["id"] == "orc", "the chain's enemy is the one fought")
	d.phase = d.Phase.LOST
	d._on_tap()
	_check(m.mode == m.Mode.DEAD and m.visible, "losing shows the defeat panel")
	m.tap_at(m.main_button_rect().get_center())
	_check(m.mode == m.Mode.MAP and m.at == "hall" and m.hp == 100.0, "back at the guild hall at full health")

	# Coming home heals.
	m.at = "millbrook"
	m.hp = 30.0
	m.select("hall")
	m.go()
	while m.mode == m.Mode.CHAIN:
		m.advance()
	_check(m.at == "hall" and m.hp == 100.0, "arriving at the guild hall heals fully")

	# Practice duels button and back.
	m.tap_at(m.practice_button_rect().get_center())
	_check(not m.visible and d.phase == d.Phase.MENU, "Practice duels opens the duel menu")
	d._on_tap_at(d._map_button_rect().get_center())
	_check(m.visible and m.mode == m.Mode.MAP, "the menu's map button returns to the map")

	# Every road's owner and every enemy exist.
	var ids := []
	for e in d.enemies:
		ids.append(e["id"])
	var data_ok := true
	for r in m.roads:
		data_ok = data_ok and m.owners.has(r["owner"]) and m.places.has(r["a"]) and m.places.has(r["b"])
	for o in m.owners.values():
		for e in o.get("enemies", []):
			data_ok = data_ok and e[0] in ids
	_check(data_ok and m.places.size() == 12, "map data: 12 places, every road and enemy resolves")

	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)
