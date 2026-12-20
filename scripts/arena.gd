extends Node3D
## 3D arena: For Honor-style over-the-shoulder camera with the player offset left.
## Fighters are placeholder mannequins built from primitives; poses are driven
## by the duel's state each frame. Layout numbers live in res://data/arena.json.

const DuelScript := preload("res://scripts/duel.gd")
const SceneSet := preload("res://scripts/scene_set.gd")

@onready var duel = $HUD/Duel

var cfg: Dictionary = {}
var camera: Camera3D
var player: Dictionary
var enemy: Dictionary

# Player reaction state (clock_ms timestamps)
var player_pose_until := -1.0
var player_pose_dir := Vector3.ZERO
var player_flinch_until := -1.0
var enemy_flinch_until := -1.0
var enemy_block_until := -1.0
var enemy_block_start := -1.0
var enemy_block_dir := 0

# Rigged models (optional). Tests can set models_override before _ready.
var models_cfg: Dictionary = {}
var models_override: Dictionary = {}
var player_anim := ""
var player_anim_start := 0.0

# Arena scenery from data/scenes.json (null when the file has no usable scene)
var scene_set: Node3D = null
var fighter_shadows: Array = []
var compare_root: Node3D = null
var compare_toon: Array = []  # ink parts of the Toon copy, for the shadow tint
var compare_models: Array = []
var compare_parts: Array = []  # every figure's ink parts, for the light presets
var saved_bg = null  # the world's background and ambient before a light preset


func _ready() -> void:
	cfg = duel._load_json("res://data/arena.json")
	_build_world()
	# Fighters face each other; front is local +Z.
	var to_enemy := _v3("enemy_pos") - _v3("player_pos")
	# enemy_turn_deg turns the enemy's front a little toward the camera.
	enemy = _make_fighter(Color(0.72, 0.28, 0.32), _v3("enemy_pos"), atan2(-to_enemy.x, -to_enemy.z) + deg_to_rad(c("enemy_turn_deg")))
	player = _make_fighter(Color(0.35, 0.55, 0.85), _v3("player_pos"), atan2(to_enemy.x, to_enemy.z))
	if scene_set != null:
		fighter_shadows = [scene_set.add_contact_shadow(enemy["root"], 1.2), scene_set.add_contact_shadow(player["root"])]
	duel.compare_changed.connect(_on_compare)
	duel.compare_pose_changed.connect(_on_compare_pose)
	models_cfg = duel._load_json("res://data/models.json")
	for side in ["enemy", "player"]:
		_attach_model(enemy if side == "enemy" else player, side)
	_setup_player_weapons()
	duel.has_3d = true
	duel.weapon_swapped.connect(_show_player_weapon)
	duel.loadout_changed.connect(_setup_player_weapons)
	duel.enemy_chosen.connect(_on_enemy_chosen)
	duel.show_menu()
	duel.strike_resolved.connect(_on_strike_resolved)
	duel.attack_hit.connect(_on_attack_hit)
	duel.attack_blocked.connect(_on_attack_blocked)
	duel.spell_cast.connect(_on_spell_cast)
	duel.look_changed.connect(set_look)


func c(key: String) -> float:
	return float(cfg.get(key, 0))


func _v3(key: String) -> Vector3:
	var a: Array = cfg.get(key, [0, 0, 0])
	return Vector3(a[0], a[1], a[2])


# ---------------------------------------------------------------- building

func _build_world() -> void:
	camera = Camera3D.new()
	camera.fov = c("camera_fov")
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	add_child(camera)
	camera.position = _v3("camera_pos")
	camera.look_at(_v3("camera_look"))

	var scene_def := SceneSet.load_def()
	if not scene_def.is_empty():
		scene_set = SceneSet.new()
		scene_set.name = "Scene"
		add_child(scene_set)
		scene_set.build(scene_def, camera)
		return
	_build_plain_world()


## The original bare floor and ring, used when data/scenes.json has no scene.
func _build_plain_world() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.07, 0.07, 0.1)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.55, 0.65)
	env.environment.ambient_light_energy = 0.6
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(14, 14)
	floor_mesh.mesh = plane
	floor_mesh.material_override = _mat(Color(0.16, 0.15, 0.17))
	add_child(floor_mesh)

	# Duel ring so depth reads on a flat floor
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 2.9
	torus.outer_radius = 3.0
	ring.mesh = torus
	ring.position = Vector3(0, 0.01, 1.3)
	ring.scale = Vector3(1, 0.05, 1)
	ring.material_override = _mat(Color(0.35, 0.3, 0.25))
	add_child(ring)


func _mat(col: Color, emission := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = 0.8
	if emission > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = emission
	return m


func _part(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


func _make_fighter(col: Color, pos: Vector3, yaw: float) -> Dictionary:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = yaw
	add_child(root)

	# Lean node tilts the upper body for flinches and staggers.
	var lean := Node3D.new()
	root.add_child(lean)

	var body_mat := _mat(col)
	var cap := CapsuleMesh.new()
	cap.radius = 0.27
	cap.height = 1.15
	var body := _part(lean, cap, Vector3(0, 1.0, 0), body_mat)
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.16
	head_mesh.height = 0.32
	_part(lean, head_mesh, Vector3(0, 1.78, 0), body_mat)
	for x in [-0.13, 0.13]:
		_part(root, _box(Vector3(0.14, 0.6, 0.14)), Vector3(x, 0.3, 0), body_mat)

	# Off arm, resting
	_part(lean, _box(Vector3(0.1, 0.5, 0.1)), Vector3(-0.33, 1.15, 0.05), body_mat)

	# Sword arm: pivot at the right shoulder; local +Y points down the arm and blade.
	var pivot := Node3D.new()
	# Held two-handed in front of the chest, so the blade stays visible in every direction.
	pivot.position = Vector3(0.0, 1.3, 0.3)
	lean.add_child(pivot)
	_part(pivot, _box(Vector3(0.05, 0.25, 0.05)), Vector3(0, 0.05, 0), _mat(Color(0.3, 0.25, 0.2)))
	_part(pivot, _box(Vector3(0.24, 0.04, 0.06)), Vector3(0, 0.19, 0), _mat(Color(0.3, 0.25, 0.2)))
	var blade_mat := _mat(Color(0.85, 0.87, 0.92), 0.15)
	var blade := _part(pivot, _box(Vector3(0.08, 1.05, 0.02)), Vector3(0, 0.73, 0), blade_mat)

	return {
		"root": root, "lean": lean, "body": body, "pivot": pivot,
		"blade": blade, "blade_mat": blade_mat, "body_mat": body_mat,
		"base_col": col, "aim": Vector3(0, 0.5, 1).normalized(),
	}


# ---------------------------------------------------------------- posing

## Screen direction index -> world-space vector in the plane facing the camera.
func _dir_world(d: int) -> Vector3:
	var v := Vector2.RIGHT.rotated(d * PI / 4.0)
	return Vector3(v.x, -v.y, 0)


## Normalized lerp between directions; robust and fine for placeholder poses.
func _nlerp(a: Vector3, b: Vector3, w: float) -> Vector3:
	var v := a.normalized().lerp(b.normalized(), w)
	return v.normalized() if v.length() > 0.001 else b.normalized()


func _aim(f: Dictionary, world_dir: Vector3, delta: float, rate: float) -> void:
	var root: Node3D = f["root"]
	var local := (root.global_basis.inverse() * world_dir).normalized()
	var cur: Vector3 = f["aim"]
	var k := 1.0 - exp(-rate * delta)
	cur = _nlerp(cur, local, k)
	f["aim"] = cur
	var axis := Vector3.UP.cross(cur)
	if axis.length() < 0.001:
		axis = Vector3.RIGHT
	(f["pivot"] as Node3D).quaternion = Quaternion(axis.normalized(), Vector3.UP.angle_to(cur))


func _process(delta: float) -> void:
	var now: float = duel.clock_ms
	var rate := c("pose_smoothing")
	_update_eye_sprites()

	# Enemy sword
	var enemy_guard := Vector3(-0.15, 0.45, 1.0)
	var target := enemy_guard
	var enemy_rate := rate
	var Ph = DuelScript.Phase
	if duel.phase == Ph.STRING and now >= duel.windup_start_ms:
		var d := _dir_world(duel.strike_dir)
		var windup_pose := (d + Vector3(0, 0, -c("windup_back"))).normalized()
		var swing_start: float = duel.impact_ms - c("swing_lead_ms")
		if now < swing_start:
			var span: float = maxf(swing_start - duel.windup_start_ms, 1.0)
			var p := clampf((now - duel.windup_start_ms) / (span * c("windup_reach")), 0.0, 1.0)
			target = _nlerp(enemy_guard, windup_pose, ease(p, 0.5))
		else:
			var s := clampf((now - swing_start) / c("swing_ms"), 0.0, 1.0)
			var through := (-d + Vector3(0, 0, 1.3)).normalized()
			target = _nlerp(windup_pose, through, s)
			enemy_rate = 60.0
	elif duel.phase == Ph.BREAK:
		target = Vector3(0.6, -0.8, 0.3)
	elif now < enemy_block_until:
		target = (_dir_world(enemy_block_dir) * 0.9 + Vector3(0, 0.2, 0.7)).normalized()
		enemy_rate = 60.0
	_aim(enemy, target, delta, enemy_rate)

	# Enemy lean: stagger back on break, small recoil on hits
	var enemy_lean := 0.0
	if duel.phase == Ph.BREAK:
		enemy_lean = -0.35
	if now < enemy_flinch_until:
		enemy_lean -= 0.2
	var el: Node3D = enemy["lean"]
	el.rotation.x = lerpf(el.rotation.x, enemy_lean, 1.0 - exp(-14.0 * delta))
	var ecol: Color = Color(1, 0.6, 0.15) if duel.phase == Ph.BREAK else enemy["base_col"]
	if now < enemy_flinch_until:
		ecol = Color(1, 1, 1)
	(enemy["body_mat"] as StandardMaterial3D).albedo_color = ecol

	# Player sword: guard toward the enemy, snap to a block or attack when reacting
	var player_target := Vector3(0.2, -0.45, -1.0)
	if now < player_pose_until:
		player_target = player_pose_dir
	elif duel.phase == Ph.OPENING and duel.casting:
		player_target = Vector3(0, 1, -0.3)
	_aim(player, player_target, delta, 45.0)

	var pl: Node3D = player["lean"]
	var player_lean := -0.3 if now < player_flinch_until else 0.0
	pl.rotation.x = lerpf(pl.rotation.x, player_lean, 1.0 - exp(-18.0 * delta))
	var pcol: Color = Color(1, 0.3, 0.3) if now < player_flinch_until else player["base_col"]
	(player["body_mat"] as StandardMaterial3D).albedo_color = pcol
	var glow := 2.5 if (duel.phase == Ph.OPENING and duel.casting) else 0.15
	(player["blade_mat"] as StandardMaterial3D).emission_energy_multiplier = glow

	if enemy.has("anim"):
		_drive_enemy_model(now)
	if player.has("anim"):
		_drive_player_model(now)

	duel.player_screen_pos = camera.unproject_position((player["root"] as Node3D).global_transform * Vector3(0.35, 1.3, 0.4))

	# Hand the enemy's on-screen position to the HUD for the guide line
	duel.enemy_screen_pos = camera.unproject_position(_v3("enemy_pos") + Vector3(0, 1.35, 0))


# ---------------------------------------------------------------- reactions

func _on_strike_resolved(dir: int, parried: bool, _perfect: bool) -> void:
	var now: float = duel.clock_ms
	if parried:
		# Block on the side the strike came from
		player_pose_dir = (_dir_world(dir) * 0.9 + Vector3(0, 0.2, -0.7)).normalized()
		player_pose_until = now + c("player_parry_pose_ms")
		_start_player_anim("block_" + DuelScript.DIR_NAMES[dir])
	else:
		player_flinch_until = now + c("flinch_ms")
		_start_player_anim("hit_react")


func _on_attack_hit(dir: int) -> void:
	enemy_flinch_until = duel.clock_ms + 120
	_player_swing(dir)


## The enemy covers the side the player's blade comes from: the flick's
## opposite (a downward flick is an overhead chop, blocked high).
func _on_attack_blocked(dir: int) -> void:
	enemy_block_dir = (dir + 4) % 8
	enemy_block_start = duel.clock_ms
	enemy_block_until = duel.clock_ms + c("enemy_block_ms")
	_player_swing(dir)


func _player_swing(dir: int) -> void:
	var now: float = duel.clock_ms
	player_pose_dir = (_dir_world(dir) + Vector3(0, 0, -1.2)).normalized()
	player_pose_until = now + c("player_attack_pose_ms")
	# A flick swings the blade from the opposite side of the screen. The
	# player's strike_* clips are named from the opponent's view (mirrored
	# left-right from behind), so opposite-then-mirror works out to (8 - dir) % 8.
	# Compressed to player_swing_ms so quick combos keep up.
	_start_player_anim("strike_" + DuelScript.DIR_NAMES[(8 - dir) % 8], c("player_swing_ms"))


## A different enemy was picked: swap the enemy's model for its own.
func _on_enemy_chosen(def: Dictionary) -> void:
	_frame_enemy(def.get("model", {}))
	if models_override.has("enemy"):
		return  # tests pin the model
	var old: Node3D = enemy.get("model")
	if old != null:
		old.get_parent().remove_child(old)
		old.queue_free()
	for key in ["anim", "model", "skel"]:
		enemy.erase(key)
	for child in (enemy["root"] as Node3D).get_children():
		(child as Node3D).visible = true  # mannequin back until a model loads
	_attach_entry(enemy, def.get("model", {}), "enemy")
	enemy_block_until = -1.0
	enemy_flinch_until = -1.0


## Tall enemies lift the camera so overhead wind-ups stay in frame: the model
## entry's "camera": {"pos_raise": m, "look_raise": m}, added to arena.json's
## camera_pos and camera_look heights. Other enemies get the plain camera.
func _frame_enemy(entry: Dictionary) -> void:
	if camera == null:
		return
	var cam: Dictionary = entry.get("camera", {})
	camera.position = _v3("camera_pos") + Vector3(0, float(cam.get("pos_raise", 0.0)), 0)
	camera.look_at(_v3("camera_look") + Vector3(0, float(cam.get("look_raise", 0.0)), 0))
	if scene_set != null:
		scene_set.align_backdrop(camera)


## Gives the player's model every loadout weapon on its weapon bone (copying
## the mesh out of the GLB that has it), then shows the current one.
func _setup_player_weapons() -> void:
	# Drop meshes copied in for an earlier loadout.
	for old in player.get("weapon_copies", []):
		if is_instance_valid(old):
			old.get_parent().remove_child(old)
			old.queue_free()
	player["weapon_copies"] = []
	player["weapon_meshes"] = {}
	var model: Node3D = player.get("model")
	if model == null:
		return
	var holders := model.find_children("*", "BoneAttachment3D", true, false)
	if holders.is_empty():
		return
	var holder: BoneAttachment3D = holders[0]
	for wpn in duel.weapons:
		var m: Dictionary = wpn.get("model", {})
		var node_name: String = m.get("node", "")
		if node_name == holder.name:
			for c in holder.get_children():
				if c is MeshInstance3D and not (c in player["weapon_copies"]):
					player["weapon_meshes"][wpn["id"]] = c
					break
			continue
		var path: String = m.get("glb", "")
		if path == "" or not ResourceLoader.exists(path):
			continue
		var src: Node = (load(path) as PackedScene).instantiate()
		var found := src.find_child(node_name, true, false)
		var mesh: MeshInstance3D = null
		if found is MeshInstance3D:
			mesh = found
		elif found != null:
			for c in found.get_children():
				if c is MeshInstance3D:
					mesh = c
		if mesh != null:
			var copy: MeshInstance3D = mesh.duplicate()
			copy.name = node_name
			holder.add_child(copy)
			player["weapon_meshes"][wpn["id"]] = copy
			player["weapon_copies"].append(copy)
		src.free()
	_show_player_weapon(duel.weapon().get("id", ""))


func _show_player_weapon(id: String) -> void:
	var meshes: Dictionary = player.get("weapon_meshes", {})
	if not meshes.has(id):
		return
	# The model's own weapon stays hidden when it isn't in the loadout.
	var model: Node3D = player.get("model")
	if model != null:
		for h in model.find_children("*", "BoneAttachment3D", true, false):
			for c in h.get_children():
				if c is MeshInstance3D and not (c in meshes.values()):
					(c as Node3D).visible = false
	for k in meshes:
		(meshes[k] as Node3D).visible = k == id


func _on_spell_cast(spell_name: String) -> void:
	if spell_name != "Mend":
		enemy_flinch_until = duel.clock_ms + 150


# ---------------------------------------------------------------- rigged models
## Models are posed by seeking their clips against the duel clock, never by
## free-running playback, so wind-ups and impacts stay locked to the combat
## timing (and to game_speed).

func _attach_model(f: Dictionary, side: String) -> void:
	var entry: Dictionary = models_cfg.get(side, {})
	if side == "enemy" and duel.enemy_def.has("model"):
		entry = duel.enemy_def["model"]
	_attach_entry(f, models_override.get(side, entry), side)


func _attach_entry(f: Dictionary, entry: Dictionary, side: String) -> void:
	var scene: PackedScene = entry.get("scene")
	if scene == null:
		var path: String = entry.get("path", "")
		if path == "" or not ResourceLoader.exists(path):
			return
		scene = load(path)
	var root: Node3D = f["root"]
	for child in root.get_children():
		(child as Node3D).visible = false  # hide the mannequin
	var model: Node3D = scene.instantiate()
	model.scale = Vector3.ONE * float(entry.get("scale", 1.0))
	model.rotation_degrees.y = float(entry.get("yaw_deg", 0.0))
	root.add_child(model)
	if entry.get("look", "") == "ink":
		_apply_ink(model, entry)
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty():
		push_warning("%s model has no AnimationPlayer; showing it unanimated" % side)
		return
	var ap: AnimationPlayer = players[0]
	ap.speed_scale = 0.0
	# Only update when we seek, so blended bone poses aren't overwritten.
	ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	f["anim"] = ap
	f["model"] = model
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		f["skel"] = skels[0]


## Graphic-novel look for painted models (a model entry's "look": "ink"):
## sharp texture, hard tinted shadow, warm rim, constant-width ink outline,
## and optional glow (entry "glow_mask": R eyes, G bone, B cloth; "eyes": eye
## points in mesh space for glow sprites). Numbers in arena.json "ink_look".
## The HUD's Look button switches look_mode: 0 toon (ink_look's numbers with
## toon_look's overrides: painted shadows lifted, the shader shades), 1 painted
## (painted_look's overrides: the texture as painted, no shader shadow, with the
## outline and glow), 2 plain (the model's own material).
var look_mode := 1  # Painted by default
var ink_parts: Array = []  # {mi, surface, toon, painted}
var ink_extras: Array = []  # eye glow sprites, hidden in plain mode
var eye_follow: Array = []  # {node, sk, v, bones, weights, binds}: sprites skinned like the face under them


func _apply_ink(model: Node, entry: Dictionary) -> Array:
	ink_parts = ink_parts.filter(func(p): return is_instance_valid(p["mi"]))
	ink_extras = ink_extras.filter(func(x): return is_instance_valid(x))
	var look: Dictionary = cfg.get("ink_look", {})
	var toon_look: Dictionary = cfg.get("toon_look", {})
	var painted_look: Dictionary = cfg.get("painted_look", {})
	var shader: Shader = load("res://shaders/ink.gdshader")
	var outline: Shader = load("res://shaders/ink_outline.gdshader")
	var mask: Texture2D = null
	var mask_path: String = entry.get("glow_mask", "")
	if mask_path != "" and ResourceLoader.exists(mask_path):
		mask = load(mask_path)
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	# the glow mask follows the body's UVs: the textured surface with the most vertices
	var body_mi: MeshInstance3D = null
	var body_surf := -1
	var most := 0
	for mi in meshes:
		for i in mi.mesh.get_surface_count():
			var bm := mi.mesh.surface_get_material(i) as BaseMaterial3D
			var n: int = mi.mesh.surface_get_array_len(i)
			if bm and bm.albedo_texture and n > most:
				most = n
				body_mi = mi
				body_surf = i
	for mi in meshes:
		var mesh: Mesh = mi.mesh
		for i in mesh.get_surface_count():
			var src := mesh.surface_get_material(i) as BaseMaterial3D
			var m := ShaderMaterial.new()
			m.shader = shader
			if src:
				m.set_shader_parameter("use_tex", src.albedo_texture != null)
				m.set_shader_parameter("albedo_tex", src.albedo_texture)
				m.set_shader_parameter("albedo", src.albedo_color)
				m.set_shader_parameter("use_vcol", src.vertex_color_use_as_albedo)
				if mask and mi == body_mi and i == body_surf:
					m.set_shader_parameter("use_glow", true)
					m.set_shader_parameter("glow_mask", mask)
			_set_look_params(m, look)
			_set_look_params(m, toon_look)
			var o := ShaderMaterial.new()
			o.shader = outline
			o.set_shader_parameter("width_px", float(look.get("outline_px", 2.2)))
			o.set_shader_parameter("ink", Color(look.get("ink", "#0a080d")))
			m.next_pass = o
			var pm := m.duplicate() as ShaderMaterial
			_set_look_params(pm, painted_look)
			pm.next_pass = o
			ink_parts.append({"mi": mi, "surface": i, "toon": m, "painted": pm})
	_eye_sprites(model, entry.get("eyes", []), look.get("eye_sprite", {}))
	set_look(look_mode)
	return ink_parts.filter(func(p): return model.is_ancestor_of(p["mi"]))


## Copies a look's numbers (arena.json ink_look / toon_look) into shader parameters.
func _set_look_params(m: ShaderMaterial, look: Dictionary) -> void:
	for key in look:
		var v = look[key]
		if key.begins_with("_") or key in ["outline_px", "ink", "eye_sprite"]:
			continue
		if v is Array:
			m.set_shader_parameter(key, Vector3(v[0], v[1], v[2]))
		elif v is String:
			m.set_shader_parameter(key, Color(v))
		else:
			m.set_shader_parameter(key, float(v))


## Soft additive glow on each eye. Each sprite is skinned with the weights of
## the face vertex nearest its point, so it stays on the painted eye in every
## pose (the face blends head, neck and spine; pinning to the head bone alone
## left the glows on the brow).
func _eye_sprites(model: Node, eyes: Array, sp: Dictionary) -> void:
	eye_follow = eye_follow.filter(func(e): return is_instance_valid(e["node"]))
	if eyes.is_empty():
		return
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		return
	var sk: Skeleton3D = skels[0]
	var sh := Shader.new()
	sh.code = "shader_type spatial; render_mode unshaded, blend_add, depth_draw_never, cull_disabled; uniform vec4 c:source_color; uniform float hot = 2.0; void vertex(){ MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]); MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX); } void fragment(){ float d = length(UV - 0.5) * 2.0; float a = pow(clamp(1.0 - d, 0.0, 1.0), 2.0); float core = pow(clamp(1.0 - d * 3.0, 0.0, 1.0), 2.0); ALBEDO = c.rgb * a * hot + vec3(1.0, 0.95, 0.8) * core * hot * (0.8 + 0.2 * sin(TIME * 2.2)); }"
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("c", Color(sp.get("color", "#ffb020")))
	mat.set_shader_parameter("hot", float(sp.get("strength", 2.0)))
	var size := float(sp.get("size", 0.05))
	var fwd: Array = sp.get("offset", [0, 0, 0.006])
	for e in eyes:
		var v := Vector3(e[0], e[1], e[2]) + Vector3(fwd[0], fwd[1], fwd[2])
		var w := _nearest_skin_weights(model, sk, v)
		if w.is_empty():
			continue
		var q := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(size, size)
		q.mesh = qm
		q.material_override = mat
		q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sk.add_child(q)
		ink_extras.append(q)
		w["node"] = q
		w["sk"] = sk
		w["v"] = v
		eye_follow.append(w)
	_update_eye_sprites()


## Bones, weights and bind poses of the skinned vertex nearest p (mesh space).
func _nearest_skin_weights(model: Node, sk: Skeleton3D, p: Vector3) -> Dictionary:
	var best := INF
	var out := {}
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var skin: Skin = (mi as MeshInstance3D).skin
		if skin == null:
			continue
		var bind_of := {}
		for k in skin.get_bind_count():
			var bi := skin.get_bind_bone(k)
			if bi < 0:
				bi = sk.find_bone(skin.get_bind_name(k))
			bind_of[k] = [bi, skin.get_bind_pose(k)]
		for s in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(s)
			if arr[Mesh.ARRAY_BONES] == null:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var bones = arr[Mesh.ARRAY_BONES]
			var wts = arr[Mesh.ARRAY_WEIGHTS]
			var per := int(bones.size() / verts.size())
			for i in verts.size():
				var d := verts[i].distance_squared_to(p)
				if d >= best:
					continue
				best = d
				var bl := []
				var wl := []
				var bp := []
				for j in per:
					var wt: float = wts[i * per + j]
					var k: int = bones[i * per + j]
					if wt > 0.0 and bind_of.has(k):
						bl.append(bind_of[k][0])
						wl.append(wt)
						bp.append(bind_of[k][1])
				out = {"bones": bl, "weights": wl, "binds": bp}
	return out


## Moves each eye sprite where the skin puts its point this frame.
func _update_eye_sprites() -> void:
	for e in eye_follow:
		if not is_instance_valid(e["node"]):
			continue
		var q: Node3D = e["node"]
		if not q.visible:
			continue
		var sk: Skeleton3D = e["sk"]
		var pos := Vector3.ZERO
		var total := 0.0
		for j in e["bones"].size():
			var wt: float = e["weights"][j]
			pos += (sk.get_bone_global_pose(e["bones"][j]) * (e["binds"][j] as Transform3D) * (e["v"] as Vector3)) * wt
			total += wt
		if total > 0.0:
			q.position = pos / total


func set_look(mode: int) -> void:
	look_mode = mode
	for p in ink_parts:
		if not is_instance_valid(p["mi"]):
			continue
		var mat: Material = [p["toon"], p["painted"], null][clampi(mode, 0, 2)]
		(p["mi"] as MeshInstance3D).set_surface_override_material(p["surface"], mat)
	for x in ink_extras:
		if is_instance_valid(x):
			x.visible = mode != 2


## Blend time when switching into a clip, by clip family (arena.json blend_ms).
func _blend_for(f: Dictionary, anim: String) -> float:
	var b: Dictionary = cfg.get("blend_ms", {})
	var key := anim
	if anim.begins_with("windup_"):
		key = "windup"
	elif anim.begins_with("strike_"):
		key = "player_strike" if f == player else "strike"
	elif anim.begins_with("block_"):
		key = "block"
	return float(b.get(key, 120.0))


## Show `anim` at `pos_s` seconds. Missing clips fall back to idle_guard.
## Switching clips crossfades bone poses over a short blend so changes ease
## instead of snapping.
func _pose(f: Dictionary, anim: String, pos_s: float, loop := false) -> void:
	var ap: AnimationPlayer = f["anim"]
	if not ap.has_animation(anim):
		if anim == "idle_guard" or not ap.has_animation("idle_guard"):
			return
		anim = "idle_guard"
		loop = true
	var length := ap.get_animation(anim).length
	pos_s = fposmod(pos_s, length) if loop else clampf(pos_s, 0.0, length)
	var now: float = duel.clock_ms
	if ap.current_animation != anim:
		_snapshot(f)
		f["blend_t0"] = now
		f["blend_ms"] = _blend_for(f, anim)
		ap.play(anim)
		ap.speed_scale = 0.0
	ap.seek(pos_s, true)
	var bms: float = f.get("blend_ms", 0.0)
	if bms > 0.0 and f.has("skel") and now - f["blend_t0"] < bms:
		var w := smoothstep(0.0, 1.0, (now - f["blend_t0"]) / bms)
		var sk: Skeleton3D = f["skel"]
		var snap: Array = f["snap"]
		for i in sk.get_bone_count():
			sk.set_bone_pose_position(i, snap[i][0].lerp(sk.get_bone_pose_position(i), w))
			sk.set_bone_pose_rotation(i, snap[i][1].slerp(sk.get_bone_pose_rotation(i), w))


func _snapshot(f: Dictionary) -> void:
	if not f.has("skel"):
		return
	var sk: Skeleton3D = f["skel"]
	var snap: Array = []
	for i in sk.get_bone_count():
		snap.append([sk.get_bone_pose_position(i), sk.get_bone_pose_rotation(i)])
	f["snap"] = snap


func _drive_enemy_model(now: float) -> void:
	var Ph = DuelScript.Phase
	var t_s := now / 1000.0
	if duel.phase == Ph.BREAK:
		_pose(enemy, "stagger", t_s, true)
		return
	var impact_s := float(models_cfg.get("strike_impact_s", 0.12))
	# A resolved strike (parried early or landed) keeps swinging to the end of its clip.
	var last_strike := "strike_" + str(DuelScript.DIR_NAMES[duel.last_dir])
	var last_into: float = (now - duel.last_impact_ms) / 1000.0 + impact_s
	var next_windup_begun: bool = duel.phase == Ph.STRING and now >= duel.windup_start_ms
	var eap: AnimationPlayer = enemy["anim"]
	if not next_windup_begun and eap.has_animation(last_strike) and last_into >= 0.0 and last_into <= eap.get_animation(last_strike).length:
		_pose(enemy, last_strike, last_into)
		return
	if duel.phase == Ph.STRING and now >= duel.windup_start_ms:
		var dname: String = DuelScript.DIR_NAMES[duel.strike_dir]
		var strike_start: float = duel.impact_ms - impact_s * 1000.0
		if now < strike_start:
			# The wind-up runs across the whole wind-up time, so the motion
			# itself is the timer, and flows straight into the swing.
			var span: float = maxf(strike_start - duel.windup_start_ms, 1.0)
			var p := clampf((now - duel.windup_start_ms) / (span * c("model_windup_reach")), 0.0, 1.0)
			var ap: AnimationPlayer = enemy["anim"]
			var clip := "windup_" + dname
			var length := ap.get_animation(clip).length if ap.has_animation(clip) else 0.5
			_pose(enemy, clip, p * length)
			return
		var into := (now - strike_start) / 1000.0
		var strike := "strike_" + dname
		var ap2: AnimationPlayer = enemy["anim"]
		if ap2.has_animation(strike) and into <= ap2.get_animation(strike).length:
			_pose(enemy, strike, into)
			return
	if now < enemy_block_until:
		var bclip := "block_" + str(DuelScript.DIR_NAMES[enemy_block_dir])
		if eap.has_animation(bclip):
			# Snap to the block and hold its end pose until the block is over.
			_pose(enemy, bclip, minf((now - enemy_block_start) / 1000.0, eap.get_animation(bclip).length))
			return
	if now < enemy_flinch_until:
		_pose(enemy, "hit_react", (now - (enemy_flinch_until - 150.0)) / 1000.0)
		return
	_pose(enemy, "idle_guard", t_s, true)


var player_anim_ms := -1.0  # >0: squeeze the clip into this many ms


func _start_player_anim(anim: String, squeeze_ms := -1.0) -> void:
	player_anim = anim
	player_anim_start = duel.clock_ms
	player_anim_ms = squeeze_ms


func _drive_player_model(now: float) -> void:
	var ap: AnimationPlayer = player["anim"]
	var into := (now - player_anim_start) / 1000.0
	if player_anim != "" and ap.has_animation(player_anim):
		var length := ap.get_animation(player_anim).length
		if player_anim_ms > 0.0:
			into *= length / (player_anim_ms / 1000.0)
		# Hold a block's end pose until the parried strike has landed on it.
		var hold: bool = player_anim.begins_with("block_") and now < duel.last_impact_ms + 60.0
		if into <= length or hold:
			_pose(player, player_anim, into)
			return
	elif player_anim != "" and player_anim.begins_with("strike_") and ap.has_animation("slash"):
		player_anim = "slash"
	player_anim = ""
	if duel._attack_window() and duel.casting:
		_pose(player, "cast", minf(now - player_anim_start, 500.0) / 1000.0)
		return
	_pose(player, "idle_guard", now / 1000.0, true)


# ---------------------------------------------------------------- compare looks
## Practice menu > Compare looks: the Tripo orc twice, facing the camera,
## idling: Painted on the left (the texture's own shading), Toon on the right
## (painted shading lifted, the shader's shadow in a tint from arena.json
## "light_presets": coloured key light, shadow, rim and background on every figure, cycled by the duel). Fighters are hidden meanwhile.
func _on_compare(on: bool, tint: int) -> void:
	if not on:
		if compare_root != null:
			compare_root.queue_free()
			compare_root = null
		compare_toon = []
		compare_models = []
		compare_parts = []
		_restore_background()
		_set_fighters_visible(true)
		camera.fov = c("camera_fov")
		_frame_enemy(duel.enemy_def.get("model", {}))
		set_look(look_mode)
		return
	if compare_root == null:
		_build_compare()
	_apply_light_preset(tint)


func _build_compare() -> void:
	var figs := compare_figures(cfg, duel.enemies)
	if figs.is_empty():
		return
	_set_fighters_visible(false)
	compare_root = Node3D.new()
	add_child(compare_root)
	var cc: Dictionary = cfg.get("compare", {})
	var n := figs.size()
	var spacing := float(cc.get("spacing_m", 2.0 * float(cc.get("gap_m", 0.95))))
	var looks: Array = []  # [parts, "painted" or "toon"] per figure, applied once all are built
	compare_toon = []
	for i in n:
		var f: Dictionary = figs[i]
		var holder := Node3D.new()
		compare_root.add_child(holder)
		holder.position = Vector3((float(i) - float(n - 1) / 2.0) * spacing, 0, 0)
		var model: Node3D = (load(str(f["path"])) as PackedScene).instantiate()
		holder.add_child(model)
		if f.has("height_m"):
			var h := _model_height(model)
			if h > 0.001:
				model.scale = Vector3.ONE * (float(f["height_m"]) / h)
		else:
			model.scale = Vector3.ONE * float(f.get("scale", 1.0))
		var parts: Array = _apply_ink(model, f.get("entry", {}))
		compare_parts.append_array(parts)
		var wpn: Dictionary = cc.get("weapon", {})
		if not wpn.is_empty():
			var wparts: Array = _arm_figure(model, f, wpn)
			parts.append_array(wparts)
			compare_parts.append_array(wparts)
		var look := str(f.get("look", "painted"))
		looks.append([parts, look])
		if look == "toon":
			compare_toon.append_array(parts)
		var aps := model.find_children("*", "AnimationPlayer", true, false)
		if not aps.is_empty():
			var ap: AnimationPlayer = aps[0]
			var idle := _compare_idle(ap)
			if idle != "":
				ap.get_animation(idle).loop_mode = Animation.LOOP_LINEAR
				ap.play(idle)
		compare_models.append(model)
		if scene_set != null:
			var sh = scene_set.add_contact_shadow(holder, 1.2)
			if sh != null:
				sh.reparent(compare_root)
	# _apply_ink resets every part to the HUD's look, so set each figure's look last
	for l in looks:
		for p in l[0]:
			(p["mi"] as MeshInstance3D).set_surface_override_material(p["surface"], p[l[1]])
	var cp: Array = cc.get("wide_camera_pos", cc.get("camera_pos", [0, 1.3, 4.6])) if n > 2 else cc.get("camera_pos", [0, 1.3, 4.6])
	var cl: Array = cc.get("camera_look", [0, 1.25, 0])
	camera.position = Vector3(cp[0], cp[1], cp[2])
	camera.look_at(Vector3(cl[0], cl[1], cl[2]))
	camera.fov = float(cc.get("fov", c("camera_fov")))
	if scene_set != null:
		scene_set.align_backdrop(camera)
	_on_compare_pose(duel.compare_rest)


## Puts the Compare weapon (arena.json compare.weapon) in a figure's right
## hand. Rigged figures: on the axe's weapon bone "BattleAxe" (hiding the axe),
## or, on rigs without it, a bone attachment on the right hand holding the
## weapon in the same skeleton-space direction (weapon.bone_rest_skeleton,
## Shaded OG's BattleAxe rest frame, with its offset from the hand). Unrigged figures: at
## the figure's "hand" point (model units), held point-down (weapon.hang_deg).
## The weapon's length is length_frac of the figure's height; grip is where the
## hand holds it, as a fraction of its height from the pommel.
func _arm_figure(model: Node3D, f: Dictionary, w: Dictionary) -> Array:
	if not ResourceLoader.exists(str(w.get("path", ""))):
		return []
	for n in w.get("hide_nodes", []):
		for x in model.find_children(str(n), "MeshInstance3D", true, false):
			(x as Node3D).visible = false
	var sword: Node3D = (load(str(w["path"])) as PackedScene).instantiate()
	var fig_h := _model_height(model)
	var length := float(w.get("length_frac", 0.5)) * fig_h
	var grip := float(w.get("grip", 0.32))
	var holder: Node3D
	var unit_xf := Transform3D()  # the holder's frame in world space, worked out from the rest pose
	var sk_list := model.find_children("*", "Skeleton3D", true, false)
	var basis_extra := Basis(Vector3.UP, deg_to_rad(float(w.get("edge_turn_deg", 90.0))))
	if sk_list.is_empty():
		holder = Node3D.new()
		model.add_child(holder)
		var hp: Array = f.get("hand", [0, 0.4, 0])
		holder.position = Vector3(hp[0], hp[1], hp[2])
		unit_xf = model.global_transform
		basis_extra = Basis(Vector3.RIGHT, deg_to_rad(float(w.get("hang_deg", 165.0)))) * basis_extra
	else:
		var sk: Skeleton3D = sk_list[0]
		var att := BoneAttachment3D.new()
		var axe_bone := sk.find_bone("BattleAxe")
		if axe_bone >= 0:
			att.bone_name = "BattleAxe"
			sk.add_child(att)
			holder = att
			unit_xf = sk.global_transform * sk.get_bone_global_rest(axe_bone)
		else:
			var hand := -1
			for b in sk.get_bone_count():
				if sk.get_bone_name(b).ends_with("RightHand"):
					hand = b
			if hand < 0:
				sword.queue_free()
				return []
			att.bone_name = sk.get_bone_name(hand)
			sk.add_child(att)
			var off := Node3D.new()
			att.add_child(off)
			# the weapon frame in skeleton space at rest (Shaded OG's axe bone), placed at
			# this rig's hand: the same direction on every rig, whatever its hand bone's axes
			var r: Array = w.get("bone_rest_skeleton", [])
			var hg := sk.get_bone_global_rest(hand)
			if r.size() == 12:
				var want := Transform3D(Basis(Vector3(r[0], r[1], r[2]), Vector3(r[3], r[4], r[5]), Vector3(r[6], r[7], r[8])), hg.origin + Vector3(r[9], r[10], r[11]))
				off.transform = hg.affine_inverse() * want
			holder = off
			unit_xf = sk.global_transform * sk.get_bone_global_rest(hand) * off.transform
	holder.add_child(sword)
	# scale in the holder's frame so the sword's world length is `length`
	var unit := unit_xf.basis.get_scale().y
	var s := length / maxf(unit, 0.0001)
	sword.transform = Transform3D(basis_extra.scaled(Vector3.ONE * s), basis_extra * Vector3(0, -grip * s, 0))
	return _apply_ink(sword, {})


## The Compare looks figures from arena.json compare.figures: each names an
## enemy id (its model, scale and look settings) or a GLB path (with height_m),
## plus a look ("painted" or "toon"), a label and a sub line. Missing files are
## skipped. Also used by the HUD for the labels.
static func compare_figures(arena_cfg: Dictionary, enemies: Array) -> Array:
	var out: Array = []
	for f in arena_cfg.get("compare", {}).get("figures", []):
		var d: Dictionary = (f as Dictionary).duplicate()
		if d.has("enemy"):
			for e in enemies:
				if e.get("id", "") == str(d["enemy"]):
					var m: Dictionary = e.get("model", {})
					d["entry"] = m
					d["path"] = m.get("path", "")
					if not d.has("height_m"):
						d["scale"] = float(m.get("scale", 1.0))
		if ResourceLoader.exists(str(d.get("path", ""))):
			out.append(d)
	return out


## Height of a model's meshes in world space (metres), for matching sizes.
func _model_height(model: Node3D) -> float:
	var lo := INF
	var hi := -INF
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var box: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		lo = minf(lo, box.position.y)
		hi = maxf(hi, box.end.y)
	return hi - lo if hi > lo else 0.0


## The clip Compare figures idle in: arena.json compare.idle_clip when the
## model has it (Aedan's menace_loop), else the duel's idle_guard.
func _compare_idle(ap: AnimationPlayer) -> String:
	var want := str(cfg.get("compare", {}).get("idle_clip", "idle_guard"))
	# Godot's importer drops a "_loop" suffix (and loops the clip): menace_loop -> menace
	for name in [want, want.trim_suffix("_loop")]:
		if ap.has_animation(name):
			return name
	return "idle_guard" if ap.has_animation("idle_guard") else ""


## Idle: compare.idle_clip (or the game's idle). Rest: no animation, the model's own bind pose
## (how it came out of Tripo, before the borrowed clips pose it).
func _on_compare_pose(rest: bool) -> void:
	for m in compare_models:
		if not is_instance_valid(m):
			continue
		var aps: Array = m.find_children("*", "AnimationPlayer", true, false)
		if aps.is_empty():
			continue
		var ap: AnimationPlayer = aps[0]
		if rest:
			ap.stop()
			for sk in m.find_children("*", "Skeleton3D", true, false):
				(sk as Skeleton3D).reset_bone_poses()
		elif _compare_idle(ap) != "":
			ap.play(_compare_idle(ap))


## Compare looks > Light (T): arena.json "light_presets", strongly coloured
## lights like the lighting test's meadow, dusk and night. Each sets the key
## light's colour (lit side; the whole figure in the Painted look), the shadow
## colour (Toon), the rim and the background, on every figure.
func _apply_light_preset(i: int) -> void:
	var presets: Array = cfg.get("light_presets", [])
	if presets.is_empty():
		return
	var p: Dictionary = presets[posmod(i, presets.size())]
	for part in compare_parts:
		for key in ["toon", "painted"]:
			var m: ShaderMaterial = part.get(key)
			if m == null:
				continue
			m.set_shader_parameter("light_color", Color(p.get("light", "#ffffff")))
			m.set_shader_parameter("shadow_tint", Color(p.get("shadow", "#8c85b8")))
			m.set_shader_parameter("rim_color", Color(p.get("rim", "#ffd18c")))
	var env := get_world_3d().environment
	if env != null:
		if saved_bg == null:
			saved_bg = [env.background_color, env.ambient_light_color]
		env.background_color = Color(p.get("background", "#101018"))
		env.ambient_light_color = Color(p.get("light", "#ffffff"))


func _restore_background() -> void:
	var env := get_world_3d().environment
	if env != null and saved_bg != null:
		env.background_color = saved_bg[0]
		env.ambient_light_color = saved_bg[1]
	saved_bg = null
	# the duel's own figures go back to the default light
	var ink: Dictionary = cfg.get("ink_look", {})
	for part in ink_parts:
		for key in ["toon", "painted"]:
			var m: ShaderMaterial = part.get(key)
			if m != null and is_instance_valid(m):
				m.set_shader_parameter("light_color", Color.WHITE)


func _set_fighters_visible(v: bool) -> void:
	(enemy["root"] as Node3D).visible = v
	(player["root"] as Node3D).visible = v
	for sh in fighter_shadows:
		if sh != null and is_instance_valid(sh):
			(sh as Node3D).visible = v
