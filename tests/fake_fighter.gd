extends RefCounted
## Builds a stand-in "rigged model": a box body with an arm pivot and an
## AnimationPlayer holding every clip the game expects. Used to test the
## model loader without real GLBs.

const DIRS := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]


static func build(color: Color) -> PackedScene:
	var root := Node3D.new()
	root.name = "Fake"
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.5, 1.6, 0.3)
	body.mesh = bm
	body.position.y = 0.8
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	body.material_override = mat
	root.add_child(body)
	var pivot := Node3D.new()
	pivot.name = "Pivot"
	pivot.position = Vector3(0, 1.35, 0.25)
	root.add_child(pivot)
	var arm := MeshInstance3D.new()
	var am := BoxMesh.new()
	am.size = Vector3(0.1, 1.2, 0.05)
	arm.mesh = am
	arm.position.y = 0.6
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(0.95, 0.95, 1.0)
	arm.material_override = amat
	pivot.add_child(arm)
	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	root.add_child(ap)
	var lib := AnimationLibrary.new()
	for i in DIRS.size():
		var a := i * PI / 4.0
		# Point the arm toward the direction as seen from in front of the model.
		var target := atan2(-cos(a), -sin(a))
		lib.add_animation("windup_" + DIRS[i], _rot_clip(0.0, target, 0.5))
		lib.add_animation("strike_" + DIRS[i], _rot_clip(target, target + PI, 0.25))
		lib.add_animation("block_" + DIRS[i], _rot_clip(target, target, 0.2))
	lib.add_animation("idle_guard", _rot_clip(0.3, 0.3, 2.0))
	lib.add_animation("stagger", _rot_clip(2.6, 2.6, 1.0))
	lib.add_animation("hit_react", _rot_clip(0.6, 0.0, 0.3))
	lib.add_animation("slash", _rot_clip(0.0, -2.0, 0.3))
	lib.add_animation("cast", _rot_clip(0.0, 0.0, 0.5))
	ap.add_animation_library("", lib)
	for n in [body, pivot, arm, ap]:
		n.owner = root
	var scene := PackedScene.new()
	scene.pack(root)
	root.free()
	return scene


static func _rot_clip(from_z: float, to_z: float, length: float) -> Animation:
	var anim := Animation.new()
	anim.length = length
	var tr := anim.add_track(Animation.TYPE_VALUE)
	anim.track_set_path(tr, NodePath("Pivot:rotation"))
	anim.track_insert_key(tr, 0.0, Vector3(0, 0, from_z))
	anim.track_insert_key(tr, length, Vector3(0, 0, to_z))
	return anim
