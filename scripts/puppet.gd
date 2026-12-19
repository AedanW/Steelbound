extends Node3D
## A 2D cut-out puppet standing in the 3D arena: flat image parts (body, arms,
## axe) on joints, always turned to face the camera, animated by an
## AnimationPlayer built from art/puppets/<name>/puppet.json. The arena drives
## it like any model (same clip names); the drawing shows exactly as painted.
## Parts and clips come from tools/puppet_cut.py and tools/puppet_clips.py.

var px := 0.00272  # metres per source pixel
var joints := {}   # part name -> Node3D joint
var base_pos := {} # part name -> rest position of its joint


func setup(json_path: String) -> void:
	var f := FileAccess.open(json_path, FileAccess.READ)
	if f == null:
		push_warning("puppet: can't read %s" % json_path)
		return
	var def: Dictionary = JSON.parse_string(f.get_as_text())
	var folder := json_path.get_base_dir()
	var parts: Dictionary = def["parts"]
	px = float(def.get("height_m", 2.45)) / float(parts.get("source_px_height", 900))
	var feet: Array = parts.get("feet", [368, 945])
	for p in parts["parts"]:
		var parent_name = p.get("parent")
		var pivot: Array = p["pivot"]
		var joint := Node3D.new()
		joint.name = p["name"]
		var ref: Array = feet
		var parent_node: Node3D = self
		if parent_name != null:
			parent_node = joints[parent_name]
			ref = _pivot_of(parts["parts"], parent_name)
		parent_node.add_child(joint)
		joint.position = Vector3((pivot[0] - ref[0]) * px, -(pivot[1] - ref[1]) * px, 0.0)
		joints[p["name"]] = joint
		base_pos[p["name"]] = joint.position
		var s := Sprite3D.new()
		var tex: Texture2D = load(folder + "/" + p["image"])
		var img := tex.get_image()
		img.generate_mipmaps()
		s.texture = ImageTexture.create_from_image(img)
		s.pixel_size = px
		s.shaded = false
		s.double_sided = true
		s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		s.render_priority = int(p.get("z", 0))
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# the sprite's centre, relative to the joint (sheet y runs down)
		var cx := float(p["x0"]) + float(p["w"]) / 2.0
		var cy := float(p["y0"]) + float(p["h"]) / 2.0
		s.position = Vector3((cx - pivot[0]) * px, -(cy - pivot[1]) * px, 0.0)
		joint.add_child(s)
	_build_clips(def)


func _pivot_of(list: Array, name: String) -> Array:
	for p in list:
		if p["name"] == name:
			return p["pivot"]
	return [0, 0]


func _build_clips(def: Dictionary) -> void:
	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	add_child(ap)
	var lib := AnimationLibrary.new()
	var tracks: Dictionary = def["tracks"]
	for clip_name in def["clips"]:
		var c: Dictionary = def["clips"][clip_name]
		var a := Animation.new()
		a.length = float(c["length"])
		a.loop_mode = Animation.LOOP_LINEAR if c.get("loop", false) else Animation.LOOP_NONE
		var keys: Array = c["keys"]
		# rotation tracks, one per angle key
		for key in tracks:
			var path := _path_to(tracks[key]) + ":rotation"
			var ti := a.add_track(Animation.TYPE_VALUE)
			a.track_set_path(ti, path)
			a.track_set_interpolation_type(ti, Animation.INTERPOLATION_CUBIC)
			for k in keys:
				a.track_insert_key(ti, float(k[0]), Vector3(0, 0, deg_to_rad(float(k[1][key]))))
		# body bob and lunge
		var bi := a.add_track(Animation.TYPE_VALUE)
		a.track_set_path(bi, _path_to("body") + ":position")
		a.track_set_interpolation_type(bi, Animation.INTERPOLATION_CUBIC)
		for k in keys:
			a.track_insert_key(bi, float(k[0]), base_pos["body"] + Vector3(0, float(k[1]["bob"]), float(k[1]["lunge"])))
		# the axe arm's reach (foreshortening toward the camera)
		for arm in ["arm_r_upper", "arm_r_lower"]:
			var si := a.add_track(Animation.TYPE_VALUE)
			a.track_set_path(si, _path_to(arm) + ":scale")
			a.track_set_interpolation_type(si, Animation.INTERPOLATION_CUBIC)
			for k in keys:
				a.track_insert_key(si, float(k[0]), Vector3(1, float(k[1]["reach"]), 1))
		lib.add_animation(clip_name, a)
	ap.add_animation_library("", lib)


func _path_to(name: String) -> String:
	var n: Node = joints[name]
	return str(get_path_to(n)) if is_inside_tree() else _rel_path(n)


func _rel_path(n: Node) -> String:
	var bits: Array = []
	while n != self and n != null:
		bits.push_front(n.name)
		n = n.get_parent()
	return "/".join(bits)


func _process(_delta: float) -> void:
	# Always face the camera (turning about the vertical only).
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var d := cam.global_position - global_position
	var yaw := atan2(d.x, d.z)
	global_rotation = Vector3(0, yaw, 0)
