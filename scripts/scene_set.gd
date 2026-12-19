extends Node3D
## Arena scenery: painted backdrop, lighting, ground and props, built from one
## entry of res://data/scenes.json. The duel camera never moves, so the far
## world is a painted image on a card filling the camera's view, and only the
## ground and a few props near the fighters are 3D.
##
## Props are placeholders built from primitives, keyed by "kind" (rock, tent,
## bonfire, banner, palisade). A "glb" prop loads a model file instead, which
## is where Tripo or Astra props go. Keep props out of the space behind the
## enemy, where the wind-ups happen.

var def: Dictionary = {}
var outline_px := 2.2
var ink := Color("#0a080d")
var backdrop: MeshInstance3D = null
var fires: Array = []  # {light, base_energy, flames: [MeshInstance3D], phase}
var _t := 0.0
var _rng := RandomNumberGenerator.new()


static func load_def(scene_id := "") -> Dictionary:
	var f := FileAccess.open("res://data/scenes.json", FileAccess.READ)
	if f == null:
		return {}
	var all = JSON.parse_string(f.get_as_text())
	if typeof(all) != TYPE_DICTIONARY:
		return {}
	var id: String = scene_id if scene_id != "" else str(all.get("default", ""))
	var scenes: Dictionary = all.get("scenes", {})
	if not scenes.has(id):
		return {}
	var d: Dictionary = scenes[id]
	d["id"] = id
	return d


func build(scene_def: Dictionary, camera: Camera3D) -> void:
	def = scene_def
	_rng.seed = 1234
	outline_px = float(def.get("outline_px", 2.2))
	ink = Color(def.get("ink", "#0a080d"))
	_build_environment()
	_build_sun()
	_build_rim()
	_build_backdrop(camera)
	_build_ground()
	for p in def.get("props", []):
		_build_prop(p)


func _process(delta: float) -> void:
	_t += delta
	for f in fires:
		var ph: float = f["phase"]
		var k := 1.0 + 0.12 * sin(_t * 9.1 + ph) + 0.08 * sin(_t * 13.7 + ph * 2.0) + 0.05 * sin(_t * 23.3)
		(f["light"] as OmniLight3D).light_energy = f["base_energy"] * k
		var i := 0
		for fl in f["flames"]:
			var s := 1.0 + 0.14 * sin(_t * (7.0 + i * 2.3) + ph + i) + 0.06 * sin(_t * 17.0 + i)
			(fl as Node3D).scale = Vector3(1.0, s, 1.0) * fl.get_meta("base_scale")
			i += 1


# ---------------------------------------------------------------- world

func _build_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(def.get("clear_color", "#101018"))
	var amb: Dictionary = def.get("ambient", {})
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(amb.get("color", "#8c8ca6"))
	e.ambient_light_energy = float(amb.get("energy", 0.6))
	env.environment = e
	add_child(env)


func _build_sun() -> void:
	var s: Dictionary = def.get("sun", {})
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(float(s.get("pitch_deg", -50)), float(s.get("yaw_deg", 35)), 0)
	sun.light_color = Color(s.get("color", "#ffffff"))
	sun.light_energy = float(s.get("energy", 1.0))
	sun.shadow_enabled = bool(s.get("shadows", true))
	sun.directional_shadow_max_distance = float(s.get("shadow_distance", 25.0))
	add_child(sun)


## Shadowless back light from the painted sun: a warm edge on the fighters.
func _build_rim() -> void:
	var r: Dictionary = def.get("rim", {})
	if r.is_empty():
		return
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(float(r.get("pitch_deg", -12)), float(r.get("yaw_deg", 160)), 0)
	rim.light_color = Color(r.get("color", "#ff9a52"))
	rim.light_energy = float(r.get("energy", 0.6))
	rim.shadow_enabled = false
	rim.light_cull_mask = 1  # fighters only; the floor sits on layer 2 (see _build_ground)
	add_child(rim)


## The painted backdrop on a card square to the camera, taller than its view
## (overscan) and moved so the painted horizon meets the floor's horizon.
func _build_backdrop(camera: Camera3D) -> void:
	var b: Dictionary = def.get("backdrop", {})
	var path: String = b.get("path", "")
	if path == "" or not ResourceLoader.exists(path):
		return
	var tex: Texture2D = load(path)
	var dist := float(b.get("distance", 45.0))
	var h := 2.0 * dist * tan(deg_to_rad(camera.fov * 0.5)) * float(b.get("overscan", 1.0))
	var w := h * float(tex.get_width()) / float(tex.get_height())
	var card := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	card.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = tex
	m.disable_fog = true
	card.material_override = m
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	camera.add_child(card)
	card.position = Vector3(0, 0, -dist)
	backdrop = card
	align_backdrop(camera)


## Puts the painted horizon (backdrop.horizon_frac from the top) on the
## camera's eye level, where the hazed floor meets the sky. Call after the
## camera tilts.
func align_backdrop(camera: Camera3D) -> void:
	if backdrop == null:
		return
	var b: Dictionary = def.get("backdrop", {})
	var dist := float(b.get("distance", 45.0))
	var h: float = (backdrop.mesh as QuadMesh).size.y
	var fwd := -camera.global_basis.z
	var pitch := asin(clampf(-fwd.y, -1.0, 1.0))  # radians below level
	var eye_y := dist * tan(pitch)  # eye level on the card plane, above its centre line
	var horizon_local := h * (0.5 - float(b.get("horizon_frac", 0.5)))
	backdrop.position = Vector3(0, eye_y - horizon_local, -dist)


func _build_ground() -> void:
	# The floor shows the painted texture as painted (unlit), so it matches the
	# backdrop's ground and fades into it (scene_floor.gdshader). Fighters get
	# contact shadows from add_contact_shadow.
	var g: Dictionary = def.get("ground", {})
	if g.is_empty():
		return  # no floor: the fighters stand in the void
	var size := float(g.get("size", 90.0))
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	mi.mesh = plane
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/scene_floor.gdshader")
	var path: String = g.get("texture", "")
	if path != "" and ResourceLoader.exists(path):
		m.set_shader_parameter("tex", load(path))
	m.set_shader_parameter("tint", Color(g.get("tint", "#ffffff")))
	m.set_shader_parameter("tiles_per_m", float(g.get("tiles_per_m", 0.3)))
	m.set_shader_parameter("haze", Color(g.get("haze", "#c26f6c")))
	m.set_shader_parameter("haze_start", float(g.get("haze_start", 8.0)))
	m.set_shader_parameter("haze_end", float(g.get("haze_end", 34.0)))
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.layers = 2  # out of the rim light's reach
	add_child(mi)



## A soft dark ellipse on the floor under a fighter, offset a little away
## from the key light. ground.contact_shadow: color, alpha, radius (m).
func add_contact_shadow(fighter_root: Node3D, size_mult := 1.0) -> MeshInstance3D:
	var cs: Dictionary = def.get("ground", {}).get("contact_shadow", {})
	if cs.is_empty():
		return null
	var q := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	var r := float(cs.get("radius", 0.55)) * size_mult
	plane.size = Vector2(r * 2.0, r * 2.0 * float(cs.get("stretch", 1.3)))
	q.mesh = plane
	var sh := Shader.new()
	sh.code = "shader_type spatial; render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled; uniform vec4 c : source_color; uniform float alpha = 0.5; void fragment(){ float d = length(UV - 0.5) * 2.0; ALBEDO = c.rgb; ALPHA = alpha * pow(clamp(1.0 - d, 0.0, 1.0), 1.4); }"
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("c", Color(cs.get("color", "#3c1e2a")))
	m.set_shader_parameter("alpha", float(cs.get("alpha", 0.5)))
	q.material_override = m
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# On the scene, not the fighter: loading a model hides the fighter root's
	# children (the mannequin). Fighters stand on fixed spots.
	add_child(q)
	q.global_position = fighter_root.global_position + Vector3(0, 0.004, -0.15)
	return q


## Toon material for scenery, with the scene's haze and an ink outline.
func _toon(col: Color, outlined := true, emission := Color(0, 0, 0)) -> ShaderMaterial:
	var g: Dictionary = def.get("ground", {})
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/scene_toon.gdshader")
	m.set_shader_parameter("albedo", col)
	m.set_shader_parameter("emission", emission)
	m.set_shader_parameter("threshold", float(def.get("toon_threshold", 0.05)))
	m.set_shader_parameter("haze", Color(g.get("haze", "#c77873")))
	m.set_shader_parameter("haze_start", float(g.get("haze_start", 8.0)))
	m.set_shader_parameter("haze_end", float(g.get("haze_end", 30.0)))
	if outlined and outline_px > 0.0:
		var o := ShaderMaterial.new()
		o.shader = load("res://shaders/scene_outline.gdshader")
		o.set_shader_parameter("width_px", outline_px)
		o.set_shader_parameter("ink", ink)
		for k in ["haze", "haze_start", "haze_end"]:
			o.set_shader_parameter(k, m.get_shader_parameter(k))
		m.next_pass = o
	return m


# ---------------------------------------------------------------- props

func _build_prop(p: Dictionary) -> void:
	var root := Node3D.new()
	var pos: Array = p.get("pos", [0, 0, 0])
	root.position = Vector3(pos[0], pos[1], pos[2])
	root.rotation_degrees.y = float(p.get("yaw_deg", 0))
	root.scale = Vector3.ONE * float(p.get("scale", 1.0))
	add_child(root)
	match str(p.get("kind", "")):
		"rock": _rock(root, p)
		"tent": _tent(root, p)
		"bonfire": _bonfire(root, p)
		"banner": _banner(root, p)
		"palisade": _palisade(root, p)
		"glb": _glb(root, p)
		_: push_warning("scenes.json: unknown prop kind %s" % p.get("kind"))


func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _cyl(r_top: float, r_bottom: float, h: float, segments := 6) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r_top
	c.bottom_radius = r_bottom
	c.height = h
	c.radial_segments = segments
	c.rings = 1
	return c


func _rock(root: Node3D, p: Dictionary) -> void:
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 7
	s.rings = 3
	var size: Array = p.get("size", [1.0, 0.6, 0.8])
	var mi := _mesh(root, s, Vector3(0, size[1] * 0.35, 0), _toon(Color(p.get("color", "#8a6a72"))))
	mi.scale = Vector3(size[0], size[1], size[2])


func _tent(root: Node3D, p: Dictionary) -> void:
	var r := float(p.get("radius", 1.4))
	var h := float(p.get("height", 2.4))
	_mesh(root, _cyl(0.06, r, h, 6), Vector3(0, h * 0.5, 0), _toon(Color(p.get("color", "#b0865a"))))
	var pole := _toon(Color(p.get("pole_color", "#4a2e26")))
	for i in 3:
		var a := TAU * i / 3.0
		var tilt := Vector3(cos(a), 0, sin(a)) * 18.0
		_mesh(root, _cyl(0.03, 0.03, h * 0.45, 5), Vector3(cos(a) * 0.08, h + h * 0.15, sin(a) * 0.08), pole, Vector3(tilt.z, 0, -tilt.x))
	# dark doorway flap facing the arena
	var door := _cyl(0.0, r * 0.45, h * 0.55, 3)
	_mesh(root, door, Vector3(0, h * 0.27, r * 0.62), _toon(Color(p.get("door_color", "#3a2232")), false), Vector3(-22, 0, 0))


func _banner(root: Node3D, p: Dictionary) -> void:
	var h := float(p.get("height", 3.0))
	_mesh(root, _cyl(0.04, 0.05, h, 5), Vector3(0, h * 0.5, 0), _toon(Color(p.get("pole_color", "#4a2e26"))))
	var cloth := BoxMesh.new()
	cloth.size = Vector3(0.7, 1.0, 0.03)
	_mesh(root, cloth, Vector3(0.38, h - 0.6, 0), _toon(Color(p.get("color", "#8c2a34"))))
	var skull := SphereMesh.new()
	skull.radius = 0.13
	skull.height = 0.24
	skull.radial_segments = 6
	skull.rings = 3
	_mesh(root, skull, Vector3(0, h + 0.1, 0), _toon(Color(p.get("bone_color", "#e8d8b4"))))


func _palisade(root: Node3D, p: Dictionary) -> void:
	var to: Array = p.get("to", [0, 0, 0])
	var start := root.position
	var end := Vector3(to[0], to[1], to[2])
	var gap := float(p.get("gap", 0.32))
	var count := int(start.distance_to(end) / gap) + 1
	var wood := _toon(Color(p.get("color", "#6b4434")))
	root.position = Vector3.ZERO
	for i in count:
		var at := start.lerp(end, float(i) / max(count - 1, 1))
		var h := float(p.get("height", 2.2)) * _rng.randf_range(0.85, 1.1)
		var stake := Node3D.new()
		stake.position = at
		stake.rotation_degrees = Vector3(_rng.randf_range(-6, 6), 0, _rng.randf_range(-6, 6))
		root.add_child(stake)
		_mesh(stake, _cyl(0.11, 0.12, h, 5), Vector3(0, h * 0.5, 0), wood)
		_mesh(stake, _cyl(0.0, 0.11, 0.35, 5), Vector3(0, h + 0.17, 0), wood)


func _bonfire(root: Node3D, p: Dictionary) -> void:
	var stone := _toon(Color(p.get("stone_color", "#7a6670")))
	var s := SphereMesh.new()
	s.radius = 0.16
	s.height = 0.22
	s.radial_segments = 6
	s.rings = 2
	for i in 8:
		var a := TAU * i / 8.0
		_mesh(root, s, Vector3(cos(a) * 0.5, 0.06, sin(a) * 0.5), stone)
	var wood := _toon(Color(p.get("log_color", "#5a3428")))
	for i in 4:
		var a := 45.0 + 90.0 * i
		var log_root := Node3D.new()
		log_root.rotation_degrees.y = a
		root.add_child(log_root)
		_mesh(log_root, _cyl(0.06, 0.07, 0.9, 5), Vector3(0, 0.25, 0.18), wood, Vector3(-60, 0, 0))
	# flame tongues: narrow cones leaning a little, hottest in the middle
	var flames: Array = []
	var tongues := [
		[Color("#ff4a1a"), 0.2, 0.75, Vector3(0.1, 0, 0.05), Vector3(0, 0, -10)],
		[Color("#ff4a1a"), 0.18, 0.6, Vector3(-0.12, 0, -0.04), Vector3(8, 0, 12)],
		[Color("#ff8a26"), 0.17, 0.95, Vector3(0, 0, 0), Vector3(0, 0, 4)],
		[Color("#ff8a26"), 0.12, 0.6, Vector3(0.06, 0, -0.1), Vector3(-10, 0, -8)],
		[Color("#ffd774"), 0.09, 0.6, Vector3(-0.02, 0, 0.02), Vector3(0, 0, -3)],
	]
	for tg in tongues:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = tg[0]
		m.disable_fog = true
		var pivot := Node3D.new()
		pivot.position = tg[3] + Vector3(0, 0.1, 0)
		pivot.rotation_degrees = tg[4]
		root.add_child(pivot)
		var fl := _mesh(pivot, _cyl(0.0, tg[1], tg[2], 5), Vector3(0, tg[2] * 0.5, 0), m)
		fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pivot.set_meta("base_scale", 1.0)
		flames.append(pivot)
	root.add_child(_glow(Vector3(0, 0.45, 0), 2.2, Color(p.get("light_color", "#ff9448"))))
	var light := OmniLight3D.new()
	light.light_color = Color(p.get("light_color", "#ff9448"))
	light.light_energy = float(p.get("light_energy", 2.0))
	light.omni_range = float(p.get("light_range", 5.5))
	light.position = Vector3(0, 0.7, 0)
	root.add_child(light)
	fires.append({"light": light, "base_energy": light.light_energy, "flames": flames, "phase": _rng.randf() * TAU})
	if int(p.get("embers", 0)) > 0:
		root.add_child(_embers(int(p["embers"])))


## Soft additive halo around a fire, always facing the camera.
func _glow(pos: Vector3, size: float, col: Color) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var sh := Shader.new()
	sh.code = "shader_type spatial; render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled; uniform vec4 c : source_color; void vertex(){ MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]); } void fragment(){ float d = length(UV - 0.5) * 2.0; ALBEDO = c.rgb * pow(clamp(1.0 - d, 0.0, 1.0), 2.2) * 0.55; }"
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("c", col)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = m
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _embers(amount: int) -> CPUParticles3D:
	var e := CPUParticles3D.new()
	e.amount = amount
	e.lifetime = 2.6
	e.preprocess = 2.6
	e.position = Vector3(0, 0.6, 0)
	e.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	e.emission_sphere_radius = 0.25
	e.direction = Vector3(0, 1, 0)
	e.spread = 25.0
	e.initial_velocity_min = 0.5
	e.initial_velocity_max = 1.1
	e.gravity = Vector3(-0.15, 0.2, 0.05)
	e.scale_amount_min = 0.6
	e.scale_amount_max = 1.3
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.85, 0.4, 1.0))
	ramp.set_color(1, Color(1.0, 0.25, 0.1, 0.0))
	e.color_ramp = ramp
	var q := QuadMesh.new()
	q.size = Vector2(0.035, 0.035)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.disable_fog = true
	q.material = m
	e.mesh = q
	e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return e


## A model file as a prop (Tripo or Astra). Its own textures are kept and
## lit by the scene; "toon": true swaps in the scenery toon shader with the
## surface's colour and texture.
func _glb(root: Node3D, p: Dictionary) -> void:
	var path: String = p.get("path", "")
	if path == "" or not ResourceLoader.exists(path):
		push_warning("scenes.json: prop model missing: %s" % path)
		return
	var model: Node = (load(path) as PackedScene).instantiate()
	root.add_child(model)
	if not bool(p.get("toon", true)):
		return
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i) as BaseMaterial3D
			var m := _toon(src.albedo_color if src else Color.WHITE)
			if src and src.albedo_texture:
				m.set_shader_parameter("use_tex", true)
				m.set_shader_parameter("tex", src.albedo_texture)
			mi.set_surface_override_material(i, m)
