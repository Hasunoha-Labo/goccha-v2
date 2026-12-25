extends RefCounted
## What a creature carries that is not of its body: each thing is a model of its own, which hangs
## from a socket of the body's motion meta by the place it is gripped at, so that it can fall from
## the hand and be another's. A row of creature_bodies.gd names them by socket: `model`, its file;
## `grip`, the place in that model [m]; `held`, only for the one in its hand, which falls with it.

const FallShape := preload("res://actor/fall_shape.gd")
const RigPose := preload("res://actor/rig_pose.gd")

## The thing in its hand, or null.
var _hand: Node3D
var _held: FallShape.Held
var _grip := Vector3.ZERO


func _init(carried: Dictionary, skeleton: Skeleton3D, meta: RefCounted) -> void:
	for socket: String in carried:
		var thing: Dictionary = carried[socket]
		var sock: Dictionary = meta.socket(socket)
		var hook := BoneAttachment3D.new()
		hook.name = "Attach_" + socket
		hook.bone_name = sock.bone
		skeleton.add_child(hook)
		var model := (load(thing.model) as PackedScene).instantiate() as Node3D
		model.name = "Thing"
		hook.add_child(model)
		var place: Transform3D = meta.socket_transform(sock)
		model.transform = place.translated_local(-(thing.grip as Vector3))
		if thing.get("held", false):
			hook.set_meta("held", true)
			_hand = model
			_grip = thing.grip
			_held = FallShape.Held.new()
			_held.bone = skeleton.find_bone(sock.bone)
			_held.place = place
			_held.box = _bounds(model)
			_held.box.position -= _grip


## The thing in its hand as a falling body has it (fall_shape.gd holding), or null with none.
func held() -> FallShape.Held:
	return _held


## Where the place `at` of the thing in its hand is [m], in the space of the bone it hangs from.
func tip(at: Vector3) -> Vector3:
	return _held.place * (at - _grip)


## Has it hang loose, its grip at `place` in the hand's space, until hold() is called.
func hang(place: Transform3D) -> void:
	_hand.transform = place.translated_local(-_grip)


func hold() -> void:
	if _hand != null:
		hang(_held.place)


static func _bounds(model: Node3D) -> AABB:
	var out := AABB()
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var box := RigPose.transform_under(mesh, model) * mesh.get_aabb()
		out = box if out.size == Vector3.ZERO else out.merge(box)
	return out
