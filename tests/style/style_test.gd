extends SceneTree
## Lighting test for the art direction (design doc, Art direction, Dec 18):
## the duel camera, an enemy and the bandit under the toon shader in a bright
## meadow, at dusk and at night, plus the current look. Not part of the game.
##
## xvfb-run -s "-screen 0 1280x720x24" godot --rendering-driver opengl3 --resolution 1280x720 \
##     -s tests/style/style_test.gd -- <out_dir> [--enemy res://models/style_test/orc_style.glb]
##
## Options: --enemy-height M (scale the enemy to M metres), --painted (the enemy's
## texture carries drawn shading; the shader only tints, rims and shades lightly),
## --delight A (lift drawn shadows 0-1 and use full toon shading), --key-yaw D
## (move the key light; about 40 suits --delight), --frames N (dark-flame animation).
##
## Any material named Glow_* (Glow_Eyes, Glow_Scars, ...) glows in the scene's
## glow colour. Models without one fall back to the orc's amber eye material
## plus a mock halo.

var out_dir := "/tmp/style"
var enemy_path := "res://models/orc.glb"
var painted := false         # --painted: enemy texture carries its own shading; the shader only tints, rims and shades lightly
var delight := -1.0          # --delight A: lift the enemy texture's painted shadows (0-1) and use full toon shading
var key_yaw := -999.0        # --key-yaw D: override the key light's yaw (degrees) in every preset
var enemy_height := 0.0      # --enemy-height M: scale the enemy so it stands M metres tall
var anim_frames := 0          # --frames N: render N frames of the dark-flame preset only
var anim_i := 0
var flames: Array = []
var dark_flame := preload("res://tests/style/dark_flame.gdshader")
var frame := 0
var idx := 0
var stage: Node3D
var cfg: Dictionary
var toon := preload("res://tests/style/toon.gdshader")
var outline := preload("res://tests/style/outline.gdshader")

# name, toon?, sky top, sky bottom, ground, far shapes, shadow (ambient), key colour, key energy, key rot, rim, eye colour, ink
var presets := [
	{"name": "0_current", "toon": false},
	{"name": "1_meadow", "toon": true,
		"sky_top": Color(0.55, 0.82, 0.95), "sky_bot": Color(1.0, 0.93, 0.7),
		"ground": Color(0.62, 0.74, 0.38), "far": Color(0.45, 0.66, 0.6),
		"shadow": Color(0.38, 0.52, 0.78), "key": Color(1.0, 0.96, 0.85), "key_e": 0.75,
		"key_rot": Vector3(-30, 115, 0), "rim": Color(1.0, 0.95, 0.75), "eye": Color(1.0, 0.55, 0.1),
		"ink": Color(0.06, 0.12, 0.18)},
	{"name": "1b_meadow_dark_eyes", "toon": true, "eye_style": "dark_flame",
		"sky_top": Color(0.55, 0.82, 0.95), "sky_bot": Color(1.0, 0.93, 0.7),
		"ground": Color(0.62, 0.74, 0.38), "far": Color(0.45, 0.66, 0.6),
		"shadow": Color(0.38, 0.52, 0.78), "key": Color(1.0, 0.96, 0.85), "key_e": 0.75,
		"key_rot": Vector3(-30, 115, 0), "rim": Color(1.0, 0.95, 0.75), "eye": Color(0.0, 0.0, 0.0),
		"ink": Color(0.06, 0.12, 0.18)},
	{"name": "2_dusk", "toon": true,
		"sky_top": Color(0.42, 0.22, 0.5), "sky_bot": Color(1.0, 0.55, 0.3),
		"ground": Color(0.5, 0.3, 0.36), "far": Color(0.32, 0.16, 0.34),
		"shadow": Color(0.5, 0.3, 0.62), "key": Color(1.0, 0.72, 0.45), "key_e": 0.8,
		"key_rot": Vector3(-14, 120, 0), "rim": Color(1.0, 0.7, 0.4), "eye": Color(1.0, 0.85, 0.3),
		"ink": Color(0.12, 0.04, 0.12)},
	{"name": "3_night", "toon": true,
		"sky_top": Color(0.04, 0.06, 0.2), "sky_bot": Color(0.12, 0.18, 0.42),
		"ground": Color(0.1, 0.13, 0.3), "far": Color(0.07, 0.09, 0.24),
		"shadow": Color(0.2, 0.24, 0.5), "key": Color(0.6, 0.8, 1.0), "key_e": 0.7,
		"key_rot": Vector3(-35, 125, 0), "rim": Color(0.6, 0.85, 1.0), "eye": Color(1.0, 0.25, 0.15),
		"ink": Color(0.02, 0.02, 0.08)},
]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and not args[0].begins_with("--"):
		out_dir = args[0]
	var e := args.find("--enemy")
	if e >= 0 and e + 1 < args.size():
		enemy_path = args[e + 1]
	var h := args.find("--enemy-height")
	if h >= 0 and h + 1 < args.size():
		enemy_height = float(args[h + 1])
	painted = args.has("--painted")
	var ky := args.find("--key-yaw")
	if ky >= 0 and ky + 1 < args.size():
		key_yaw = float(args[ky + 1])
	var dl := args.find("--delight")
	if dl >= 0 and dl + 1 < args.size():
		delight = float(args[dl + 1])
	var f := args.find("--frames")
	if f >= 0 and f + 1 < args.size():
		anim_frames = int(args[f + 1])
		presets = presets.filter(func(x): return x.get("eye_style", "") == "dark_flame")
	DirAccess.make_dir_recursive_absolute(out_dir)
	cfg = JSON.parse_string(FileAccess.get_file_as_string("res://data/arena.json"))
	_build(presets[0])


func _process(_d: float) -> bool:
	frame += 1
	if anim_frames > 0:
		for fl in flames:
			fl.set_shader_parameter("t", anim_i / 15.0)
		if frame >= 6:
			var im := root.get_viewport().get_texture().get_image()
			im.save_png("%s/flame_%03d.png" % [out_dir, anim_i])
			anim_i += 1
			if anim_i >= anim_frames:
				quit()
		return false
	if frame == 6:
		var img := root.get_viewport().get_texture().get_image()
		img.save_png("%s/%s.png" % [out_dir, presets[idx]["name"]])
		print("saved ", presets[idx]["name"])
		idx += 1
		if idx >= presets.size():
			quit()
			return false
		stage.queue_free()
		_build(presets[idx])
		frame = 0
	return false


func _v3(k: String) -> Vector3:
	var a: Array = cfg[k]
	return Vector3(a[0], a[1], a[2])


func _build(p: Dictionary) -> void:
	flames.clear()
	stage = Node3D.new()
	root.add_child(stage)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	stage.add_child(env)
	var sun := DirectionalLight3D.new()
	stage.add_child(sun)

	if p["toon"]:
		env.environment.background_color = p["sky_bot"]
		env.environment.ambient_light_color = p["shadow"]
		env.environment.ambient_light_energy = 1.0
		sun.light_color = p["key"]
		sun.light_energy = p["key_e"]
		sun.rotation_degrees = p["key_rot"]
		if key_yaw > -999.0:
			sun.rotation_degrees.y = key_yaw
		sun.shadow_enabled = true
		_backdrop(p)
	else:
		env.environment.background_color = Color(0.07, 0.07, 0.1)
		env.environment.ambient_light_color = Color(0.55, 0.55, 0.65)
		env.environment.ambient_light_energy = 0.6
		sun.rotation_degrees = Vector3(-50, 35, 0)
		sun.light_energy = 1.1
		sun.shadow_enabled = true
		var fl := MeshInstance3D.new()
		var pl := PlaneMesh.new()
		pl.size = Vector2(14, 14)
		fl.mesh = pl
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.16, 0.15, 0.17)
		fl.material_override = m
		stage.add_child(fl)

	var cam := Camera3D.new()
	cam.fov = cfg["camera_fov"]
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	stage.add_child(cam)
	cam.transform = Transform3D(Basis(), _v3("camera_pos")).looking_at(_v3("camera_look"), Vector3.UP)
	cam.current = true

	var to_enemy := _v3("enemy_pos") - _v3("player_pos")
	_fighter(enemy_path, _v3("enemy_pos"),
		atan2(-to_enemy.x, -to_enemy.z) + deg_to_rad(cfg["enemy_turn_deg"]), "windup_NE", 0.45, p, true)
	_fighter("res://models/bandit.glb", _v3("player_pos"),
		atan2(to_enemy.x, to_enemy.z), "idle_guard", 0.3, p, false)


func _backdrop(p: Dictionary) -> void:
	# Painted-style backdrop: vertical gradient card far behind, flat ground, a few far shapes.
	var card := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(60, 24)
	card.mesh = q
	card.position = Vector3(0, 8, -18)
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = "shader_type spatial; render_mode unshaded; uniform vec4 top:source_color; uniform vec4 bot:source_color; void fragment(){ ALBEDO = mix(top.rgb, bot.rgb, smoothstep(0.1, 0.62, UV.y)); }"
	sm.shader = sh
	sm.set_shader_parameter("top", p["sky_top"])
	sm.set_shader_parameter("bot", p["sky_bot"])
	card.material_override = sm
	stage.add_child(card)

	var fl := MeshInstance3D.new()
	var pl := PlaneMesh.new()
	pl.size = Vector2(60, 40)
	fl.mesh = pl
	fl.position = Vector3(0, 0, -8)
	fl.material_override = _toon_flat(p["ground"], p)
	stage.add_child(fl)

	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 9:
		var b := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var h := rng.randf_range(2.0, 6.0)
		bm.size = Vector3(rng.randf_range(1.0, 2.5), h, 1.0)
		b.mesh = bm
		b.position = Vector3(-14 + i * 3.4 + rng.randf_range(-0.8, 0.8), h * 0.5, -10 - rng.randf_range(0, 4))
		b.rotation_degrees.y = rng.randf_range(-25, 25)
		var u := StandardMaterial3D.new()
		u.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		u.albedo_color = p["far"]
		b.material_override = u
		stage.add_child(b)


func _toon_flat(col: Color, p: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = toon
	m.set_shader_parameter("use_tex", false)
	m.set_shader_parameter("use_vcol", false)
	m.set_shader_parameter("albedo", col)
	m.set_shader_parameter("rim_strength", 0.0)
	return m


func _fighter(path: String, pos: Vector3, yaw: float, clip: String, t: float, p: Dictionary, is_enemy: bool) -> void:
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation.y = yaw
	stage.add_child(holder)
	var model: Node3D = load(path).instantiate()
	holder.add_child(model)
	var ap := _find_ap(model)
	if ap and ap.has_animation(clip):
		ap.play(clip)
		ap.seek(t, true)
		ap.pause()
	if is_enemy and enemy_height > 0.0:
		var top := _mesh_top(model, Transform3D())
		if top > 0.0:
			model.scale = Vector3.ONE * (enemy_height / top)
	if p["toon"]:
		_apply_toon(model, p, is_enemy)
		if is_enemy and not _has_glow_material(model):
			_eye_glow(model, p)


func _find_ap(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r := _find_ap(c)
		if r:
			return r
	return null


func _apply_toon(n: Node, p: Dictionary, is_enemy: bool) -> void:
	if n is MeshInstance3D:
		var mesh: Mesh = n.mesh
		for i in mesh.get_surface_count():
			var src = mesh.surface_get_material(i)
			var m := ShaderMaterial.new()
			m.shader = toon
			var tex: Texture2D = null
			var col := Color.WHITE
			var emissive := false
			if src is StandardMaterial3D:
				tex = src.albedo_texture
				col = src.albedo_color
				emissive = src.emission_enabled
			if src and src.resource_name.begins_with("Glow_"):
				emissive = true
			var arrs := mesh.surface_get_arrays(i)
			if arrs[Mesh.ARRAY_COLOR] == null:
				m.set_shader_parameter("use_vcol", false)
				m.set_shader_parameter("blur_lod", 2.0)
			if tex:
				m.set_shader_parameter("albedo_tex", tex)
			else:
				m.set_shader_parameter("use_tex", false)
			m.set_shader_parameter("albedo", col)
			m.set_shader_parameter("rim_color", p["rim"])
			if delight >= 0.0 and is_enemy:
				m.set_shader_parameter("delight", delight)
				m.set_shader_parameter("blur_lod", 0.0)
				m.set_shader_parameter("saturate_by", 1.0)
				m.set_shader_parameter("threshold", 0.15)
			if painted and is_enemy:
				m.set_shader_parameter("shade_amount", 0.3)
				m.set_shader_parameter("blur_lod", 0.0)
				m.set_shader_parameter("saturate_by", 1.0)
			if emissive:
				m.set_shader_parameter("emission_color", p["eye"])
				m.set_shader_parameter("emission_energy", 3.0)
			var o := ShaderMaterial.new()
			o.shader = outline
			o.set_shader_parameter("ink", p["ink"])
			var sc: float = 1.0
			var up: Node = n
			while up:
				if up is Node3D:
					sc *= (up as Node3D).scale.x
				up = up.get_parent()
			o.set_shader_parameter("width", (0.009 if is_enemy else 0.007) / maxf(sc, 0.0001))
			m.next_pass = o
			n.set_surface_override_material(i, m)
	for c in n.get_children():
		_apply_toon(c, p, is_enemy)


## Mock glow: two emissive points with a soft halo where the orc's amber eye
## material sits, pinned to the nearest bone so it follows the pose.
func _eye_glow(model: Node, p: Dictionary) -> void:
	var body: MeshInstance3D = model.find_child("Body", true, false)
	var sk := _find_sk(model)
	if body == null or sk == null:
		return
	var arr := body.mesh.surface_get_arrays(1)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var top := 0.0
	for v in verts: top = maxf(top, v.y)
	var groups := {-1: [], 1: []}
	for v in verts:
		if v.y > top - 0.12:
			groups[1 if v.x > 0 else -1].append(v)
	var head := -1
	for i in sk.get_bone_count():
		if sk.get_bone_name(i).to_lower().contains("head"):
			head = i
			break
	if head < 0:
		return
	var rest := sk.get_bone_global_rest(head)
	var att := BoneAttachment3D.new()
	sk.add_child(att)
	att.bone_idx = head
	for side in groups:
		var g: Array = groups[side]
		if g.is_empty(): continue
		var cen := Vector3.ZERO
		for v in g: cen += v
		cen /= g.size()
		var local := rest.affine_inverse() * cen
		if p.get("eye_style", "") == "dark_flame":
			var fl := MeshInstance3D.new()
			var fq := QuadMesh.new()
			fq.size = Vector2(0.18, 0.3)
			fl.mesh = fq
			var fm := ShaderMaterial.new()
			fm.shader = dark_flame
			fm.set_shader_parameter("t", 0.0)
			fm.set_shader_parameter("seed", 2.0 if side > 0 else 0.0)
			fl.material_override = fm
			flames.append(fm)
			fl.position = local + Vector3(0, 0.085, 0.04)
			att.add_child(fl)
			continue
		var core := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.022
		sm.height = 0.03
		core.mesh = sm
		var cm := StandardMaterial3D.new()
		cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cm.albedo_color = p["eye"].lightened(0.5)
		core.material_override = cm
		core.position = local + Vector3(0, 0, 0.01)
		att.add_child(core)
		var halo := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.22, 0.22)
		halo.mesh = q
		var hm := ShaderMaterial.new()
		var hs := Shader.new()
		hs.code = "shader_type spatial; render_mode unshaded, blend_add, depth_draw_never, cull_disabled; uniform vec4 c:source_color; void vertex(){ MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]); } void fragment(){ float d = length(UV - 0.5) * 2.0; float a = pow(clamp(1.0 - d, 0.0, 1.0), 2.2); ALBEDO = c.rgb * a * 1.6; }"
		hm.shader = hs
		hm.set_shader_parameter("c", p["eye"])
		halo.material_override = hm
		halo.position = core.position
		att.add_child(halo)


func _find_sk(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_sk(c)
		if r:
			return r
	return null


func _has_glow_material(n: Node) -> bool:
	if n is MeshInstance3D:
		for i in n.mesh.get_surface_count():
			var m = n.mesh.surface_get_material(i)
			if m and m.resource_name.begins_with("Glow_"):
				return true
	for c in n.get_children():
		if _has_glow_material(c):
			return true
	return false


## Highest point of the model's meshes in its own space (rest pose).
func _mesh_top(n: Node, xf: Transform3D) -> float:
	var top := 0.0
	var here := xf
	if n is Node3D:
		here = xf * n.transform
	if n is MeshInstance3D:
		var ab: AABB = n.get_aabb()
		for i in 8:
			top = maxf(top, (here * ab.get_endpoint(i)).y)
	for c in n.get_children():
		top = maxf(top, _mesh_top(c, here))
	return top
