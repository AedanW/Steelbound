extends SceneTree
## Headless logic check: godot --headless -s tests/sim_test.gd

func _init() -> void:
	var ok := true
	ok = _run("idle", false) and ok
	ok = _run("perfect parries + Bolt", true) and ok
	print("ALL PASS" if ok else "FAILURES")
	quit(0 if ok else 1)


func _run(label: String, skilled: bool) -> bool:
	var d = load("res://scripts/duel.gd").new()
	d._ready()
	var step := 1.0 / 60.0
	var parries := 0
	var breaks := 0
	var last_phase = d.phase
	for i in range(60 * 120):
		d._process(step)
		if skilled:
			if d.phase == d.Phase.STRING and absf(d.clock_ms - d.impact_ms) < 10:
				d._on_swipe(d.strike_dir)
				parries += 1
			elif d.phase == d.Phase.OPENING:
				d._on_tap()
				for dir in [7, 1, 7]:  # Bolt NE SE NE
					d._on_swipe(dir)
			elif d.phase == d.Phase.BREAK:
				d._on_swipe(0)
		if d.phase == d.Phase.BREAK and last_phase != d.Phase.BREAK:
			breaks += 1
		last_phase = d.phase
		if d.phase in [d.Phase.WON, d.Phase.LOST]:
			break
	var result: String = d.Phase.keys()[d.phase]
	print("%s: %s after %.1fs, player %d, enemy %d, parries %d, breaks %d" % [label, result, d.clock_ms / 1000.0, d.player_hp, d.enemy_hp, parries, breaks])
	d.free()
	return result == ("WON" if skilled else "LOST")
