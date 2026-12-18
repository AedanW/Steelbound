extends Node3D
## Each instance exposes one weapon set under the arena's canonical clip names.
@export_enum("Sword", "Axe", "Daggers") var loadout: int = 0

func _ready() -> void:
	var player := find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var source := player.get_animation_library("")
	var active := AnimationLibrary.new()
	var prefix: String = ["", "axe_", "daggers_"][loadout]
	for key in source.get_animation_list():
		var clip := String(key)
		if clip.begins_with("axe_") or clip.begins_with("daggers_"):
			continue
		if source.has_animation(prefix + clip):
			active.add_animation(key, source.get_animation(prefix + clip))
		elif clip == "RESET":
			active.add_animation(key, source.get_animation(key))
	player.remove_animation_library("")
	player.add_animation_library("", active)
	if loadout == 1:
		var rig := find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var handle := rig.find_bone("Socket_HandR")
		var hand := rig.find_bone("LeftHand")
		var palm := rig.get_bone_rest(rig.find_bone("Socket_HandL"))
		var marker := rig.get_node("MountR/Equipment").find_child("Grip_Off", true, false) as Node3D
		var offset := marker.transform * palm.affine_inverse()
		player.mixer_applied.connect(_align_grip.bind(rig, handle, hand, offset))

# Interpolating independent arm tracks can pull the palm off the haft between keys.
func _align_grip(rig: Skeleton3D, handle: int, hand: int, offset: Transform3D) -> void:
	var wrist := rig.get_bone_global_pose(handle) * offset
	var forearm := rig.get_bone_global_pose(rig.get_bone_parent(hand))
	var local := forearm.affine_inverse() * wrist
	rig.set_bone_pose_position(hand, local.origin)
	rig.set_bone_pose_rotation(hand, local.basis.get_rotation_quaternion())
