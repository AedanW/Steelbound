extends Node3D

const FIGHTERS := [preload("sword.tscn"), preload("axe.tscn"), preload("daggers.tscn")]
const WEAPONS := ["1H Sword", "2H Axe", "Dual daggers"]
const SPEEDS := [1.0, 0.5, 0.25]
const ANGLES := [15.0, 75.0, 165.0, -65.0, 0.0]
const GOLD := Color("efbd78")

var fighter: Node3D
var player: AnimationPlayer
var weapon_buttons: Array[Button] = []
var motions: OptionButton
var pause_button: Button
var speed_button: Button
var scrubber: HSlider
var speed := 0
var view := 0
var paused := false
var elapsed := 0.0
var duration := 1.0

func _ready() -> void:
	_stage()
	_controls()
	equip(0)

func _stage() -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(0, 2.25, 6.3)
	camera.look_at(Vector3(0, 1.105, 0))
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.51
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("1c2733")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color("c3d7ec")
	camera.environment.ambient_light_energy = 0.55
	for i in 2:
		var light := DirectionalLight3D.new()
		add_child(light)
		light.rotation_degrees = [Vector3(-44, -38, 0), Vector3(-26, 132, 0)][i]
		light.light_color = [Color("fff1d9"), Color("ffc486")][i]
		light.light_energy = [1.45, 1.8][i]
		light.shadow_enabled = i == 0
		light.directional_shadow_max_distance = 12
	var floor_mesh := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.height = 0.07
	disc.top_radius = 1.59
	disc.bottom_radius = 1.63
	floor_mesh.mesh = disc
	floor_mesh.position.y = -0.037
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color("394556")
	floor_mesh.material_override = stone
	add_child(floor_mesh)

func _button(row: HBoxContainer, title: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.custom_minimum_size = Vector2(146, 52)
	button.add_theme_font_size_override("font_size", 19)
	button.pressed.connect(action)
	row.add_child(button)
	return button

func _controls() -> void:
	var ui := CanvasLayer.new()
	add_child(ui)
	var bar := VBoxContainer.new()
	ui.add_child(bar)
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.offset_left = 32
	bar.offset_right = -32
	bar.offset_bottom = -16
	scrubber = HSlider.new()
	scrubber.step = 0.001
	scrubber.custom_minimum_size.y = 32
	scrubber.value_changed.connect(_scrub)
	bar.add_child(scrubber)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	bar.add_child(row)
	for i in WEAPONS.size():
		weapon_buttons.append(_button(row, WEAPONS[i], equip.bind(i)))
	motions = OptionButton.new()
	motions.custom_minimum_size.x = 202
	motions.add_theme_font_size_override("font_size", 18)
	motions.item_selected.connect(_motion)
	row.add_child(motions)
	_button(row, "Rotate", _rotate)
	speed_button = _button(row, "Speed 1×", _speed)
	pause_button = _button(row, "Pause", _pause)

func equip(index: int) -> void:
	if fighter:
		fighter.free()
	fighter = FIGHTERS[index].instantiate()
	add_child(fighter)
	fighter.rotation_degrees.y = ANGLES[view]
	for i in weapon_buttons.size():
		weapon_buttons[i].modulate = GOLD if index == i else Color.WHITE
	player = fighter.find_children("*", "AnimationPlayer", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var selected := maxi(motions.selected, 0)
	motions.clear()
	motions.add_item("flow")
	for clip in player.get_animation_list():
		if clip != "flow" and clip != "RESET":
			motions.add_item(clip)
	motions.select(selected)
	_motion(selected)

func _motion(index: int) -> void:
	var clip := motions.get_item_text(index)
	duration = player.get_animation(clip).length
	scrubber.max_value = duration
	elapsed = 0.0
	player.play(clip)
	_show_frame()

func _show_frame() -> void:
	player.seek(elapsed, true)
	scrubber.set_value_no_signal(elapsed)

func _scrub(seconds: float) -> void:
	elapsed = seconds
	paused = true
	pause_button.text = "Play"
	_show_frame()

func _rotate() -> void:
	view = (view + 1) % ANGLES.size()
	fighter.rotation_degrees.y = ANGLES[view]

func _speed() -> void:
	speed = (speed + 1) % SPEEDS.size()
	speed_button.text = "Speed %s×" % SPEEDS[speed]

func _pause() -> void:
	paused = not paused
	pause_button.text = "Play" if paused else "Pause"

func _process(delta: float) -> void:
	if not paused:
		elapsed = fposmod(elapsed + delta * SPEEDS[speed], duration)
		_show_frame()
