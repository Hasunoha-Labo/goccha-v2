extends RefCounted
## Puts a many-legged body's soles where they are asked to be. Each leg is a femur turning
## at the hip and a tibia at the knee; both keep their length, so a sole out of reach stops
## short instead of stretching the leg. Points are in skeleton space. A foot's point is the
## middle of its sole, at the height of the sole's lowest corner.

const RigPose := preload("res://actor/rig_pose.gd")

## v1 took a limb's sole to be its vertices within 1.5 cm of its lowest one at rest [m].
const SOLE_DEPTH := 0.015
const PASSES := 5
## How near under its hip a foot may come to stand [m].
const CLEAR := 0.1
## How much further from its hip than folded right up a foot in the air this high is taken round it: from the
## first on less and less near, and never nearer than the second [of the length of its leg; m].
const FOLDS_UP := Vector2(0.18, 0.08)
const IN_THE_AIR := 0.03
## How much of its length a leg stretches to before its foot comes along.
const STRETCH := 0.97
## A miss that does not show [m].
const LEAST := 0.0005

## Whether a foot may be on any side of its hip and only has to keep clear of it, as those of a body that
## walks by many_legs.gd do, or no nearer than CLEAR on the side where the pose has it.
var any_way := false

var _skeleton: Skeleton3D
var _legs: Array[Dictionary] = []
static var _ends_cache := {}


func _init(skeleton: Skeleton3D, femurs: Array) -> void:
	_skeleton = skeleton
	var key := [RigPose.mesh_key(skeleton), femurs]
	var cached: Array = _ends_cache.get(key, [])
	if cached.is_empty():
		for femur_name: String in femurs:
			var femur := skeleton.find_bone(femur_name)
			var tibia := skeleton.get_bone_children(femur)[0]
			var foot := _foot_bone(tibia)
			var shin_data := _ends(tibia)
			var foot_data := shin_data if foot == tibia else _ends(foot)
			cached.append([foot_data[0], shin_data[1], foot_data[1], skeleton.get_bone_name(foot)])
		_ends_cache[key] = cached
	for i in femurs.size():
		var femur := skeleton.find_bone(femurs[i])
		var tibia := skeleton.get_bone_children(femur)[0]
		var foot := skeleton.find_bone(cached[i][3])
		_legs.append({"femur": femur, "tibia": tibia, "foot": foot, "corners": cached[i][0], "shin": cached[i][1], "foot_verts": cached[i][2]})


## A child of `tibia` that carries skinned vertices of its own (an articulated foot tip), or `tibia` itself.
func _foot_bone(tibia: int) -> int:
	for child: int in _skeleton.get_bone_children(tibia):
		if not _ends(child)[1].is_empty():
			return child
	return tibia


## Takes the soles from the pose the skeleton now stands in, for the shins that lie flat at rest, as those of a
## body folded up in its shell do: their lowest side at rest is their whole length and not a sole.
func measure_soles() -> void:
	for leg in _legs:
		if leg.foot == leg.tibia and _length(leg.corners) < 0.5 * _length(leg.shin):
			continue
		var pose := _skeleton.get_bone_global_pose(leg.foot)
		var heights := PackedFloat32Array(Array(leg.foot_verts).map(func(at: Vector3) -> float: return (pose * at).y))
		var low := Array(heights).min() as float
		var corners := PackedVector3Array()
		for i in heights.size():
			if heights[i] <= low + SOLE_DEPTH:
				corners.append(leg.foot_verts[i])
		leg.corners = corners


static func _length(points: PackedVector3Array) -> float:
	var box := AABB(points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(point)
	return box.get_longest_axis_size()


## The vertices of the sole and of the whole of a tibia, or of another bone, each once, in the bone's own frame.
func _ends(tibia: int) -> Array[PackedVector3Array]:
	var rest := PackedVector3Array()
	var local := PackedVector3Array()
	for node: MeshInstance3D in _skeleton.find_children("*", "MeshInstance3D", false, false):
		for bind in node.skin.get_bind_count():
			var bone := node.skin.get_bind_bone(bind)
			if bone < 0:
				bone = _skeleton.find_bone(node.skin.get_bind_name(bind))
			if bone != tibia:
				continue
			for surface in node.mesh.get_surface_count():
				var arrays := node.mesh.surface_get_arrays(surface)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
				var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
				var per := bones.size() / vertices.size()
				for i in vertices.size():
					for k in per:
						if bones[i * per + k] == bind and weights[i * per + k] > 0.5:
							rest.append(vertices[i])
							local.append(node.skin.get_bind_pose(bind) * vertices[i])
	var low := INF
	for point in rest:
		low = minf(low, point.y)
	var corners := PackedVector3Array()
	var shin := {}
	for i in rest.size():
		shin[local[i]] = true
		if rest[i].y <= low + SOLE_DEPTH:
			corners.append(local[i])
	return [corners, PackedVector3Array(shin.keys())]


func feet() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for leg in _legs:
		out.append(_foot(leg))
	return out


func bones() -> PackedInt32Array:
	var out := PackedInt32Array()
	for leg in _legs:
		out.append_array([leg.femur, leg.tibia])
	return out


func hips() -> PackedVector3Array:
	return PackedVector3Array(_legs.map(func(leg: Dictionary) -> Vector3: return _skeleton.get_bone_global_pose(leg.femur).origin))


func knees() -> PackedVector3Array:
	return PackedVector3Array(_legs.map(func(leg: Dictionary) -> Vector3: return _skeleton.get_bone_global_pose(leg.tibia).origin))


## How long each leg is, stretched [m].
func lengths() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for leg in _legs:
		var knee := _skeleton.get_bone_global_pose(leg.tibia).origin
		out.append(_skeleton.get_bone_global_pose(leg.femur).origin.distance_to(knee) + knee.distance_to(_middle(leg)))
	return out


## How far from its hip the foot of each leg is at the nearest, folded up [m].
func folds() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for leg in _legs:
		var knee := _skeleton.get_bone_global_pose(leg.tibia).origin
		out.append(absf(_skeleton.get_bone_global_pose(leg.femur).origin.distance_to(knee) - knee.distance_to(_middle(leg))))
	return out


func _outward(leg: Dictionary) -> Vector3:
	var out := _middle(leg) - _skeleton.get_bone_global_pose(leg.femur).origin
	out.y = 0.0
	return out


## How far each leg goes to either side of the plane it bends in, x its upper part and y its end [m].
func half_widths() -> PackedVector2Array:
	var out := PackedVector2Array()
	for leg in _legs:
		var side := Vector3.UP.cross(_middle(leg) - _skeleton.get_bone_global_pose(leg.femur).origin).normalized()
		out.append(Vector2(_half_width(leg.femur, _ends(leg.femur)[1], side), _half_width(leg.tibia, leg.shin, side)))
	return out


func _half_width(bone: int, points: PackedVector3Array, side: Vector3) -> float:
	var low := INF
	var high := -INF
	for at in points:
		var along := side.dot(_skeleton.get_bone_global_pose(bone) * at)
		low = minf(low, along)
		high = maxf(high, along)
	return 0.5 * (high - low)


func _middle(leg: Dictionary) -> Vector3:
	var pose := _skeleton.get_bone_global_pose(leg.foot)
	var sum := Vector3.ZERO
	for corner: Vector3 in leg.corners:
		sum += pose * corner
	return sum / (leg.corners as PackedVector3Array).size()


func _foot(leg: Dictionary) -> Vector3:
	var pose := _skeleton.get_bone_global_pose(leg.foot)
	var foot := _middle(leg)
	for corner: Vector3 in leg.corners:
		foot.y = minf(foot.y, (pose * corner).y)
	return foot


## Raises every foot whose leg is in the ground, `up` the way the ground faces, until none is: a leg
## that lies over goes in with more than its sole. Only dipped legs are moved, without kicking folded
## legs outward past their current clearance.
func keep_up(up: Vector3) -> void:
	var was_any := any_way
	any_way = false
	for attempt in PASSES:
		var deepest := 0.0
		for i in _legs.size():
			var pose := _skeleton.get_bone_global_pose(_legs[i].tibia)
			var deep := 0.0
			for at: Vector3 in _legs[i].shin:
				deep = maxf(deep, -(pose * at).dot(up))
			if _legs[i].foot != _legs[i].tibia:
				var fpose := _skeleton.get_bone_global_pose(_legs[i].foot)
				for at: Vector3 in _legs[i].foot_verts:
					deep = maxf(deep, -(fpose * at).dot(up))
			if deep >= LEAST:
				deepest = maxf(deepest, deep)
				_place_one(_legs[i], _foot(_legs[i]) + up * deep, STRETCH)
		if deepest < LEAST:
			break
	any_way = was_any


## Where the foot of a leg that is to stand at `target` can: one the hip has come over is dragged
## along the way the leg stands out, as a leg passing under its own hip would turn right round, and
## so is one out of reach, which would leave the ground.
func _within_reach(leg: Dictionary, target: Vector3, stretch := STRETCH) -> Vector3:
	var hip := _skeleton.get_bone_global_pose(leg.femur).origin
	var knee := _skeleton.get_bone_global_pose(leg.tibia).origin
	var under := Vector3(hip.x, target.y, hip.z)
	var way := target - under
	var out := way if any_way and way.length() > LEAST else _outward(leg)
	way += out.normalized() * maxf((CLEAR if any_way else minf(CLEAR, out.length())) - way.dot(out.normalized()), 0.0)
	var length := (hip.distance_to(knee) + knee.distance_to(_middle(leg))) * stretch
	var high := hip.y - target.y
	if any_way and target.y > 0.0:
		var asked := Vector2(way.length(), high).length()
		var room := (FOLDS_UP.x - FOLDS_UP.y) * length
		var short := absf(hip.distance_to(knee) - knee.distance_to(_middle(leg))) + FOLDS_UP.x * length - asked
		if short > 0.0:
			asked += short - room * (1.0 - exp(-short / room))
			var level := sqrt(maxf(asked * asked - high * high, 0.0))
			way += way.normalized() * maxf(level - way.length(), 0.0) * smoothstep(0.0, IN_THE_AIR, target.y)
	return under + way.limit_length(sqrt(maxf(length * length - high * high, 0.0)))


## Turns every hip and knee so the feet stand at `targets`, one per leg, or as near as they can.
func place(targets: Array[Vector3], stretch := STRETCH) -> void:
	for i in _legs.size():
		_place_one(_legs[i], targets[i], stretch)


func _place_one(leg: Dictionary, asked: Vector3, stretch: float) -> void:
	if asked.distance_to(_foot(leg)) < LEAST:
		return
	var target := _within_reach(leg, asked, stretch)
	# Turning the leg tilts the sole and moves its lowest corner, so settle in passes.
	for attempt in PASSES:
		var miss := target - _foot(leg)
		if miss.length() < LEAST:
			break
		_bend(leg, _middle(leg) + miss)


func _bend(leg: Dictionary, goal: Vector3) -> void:
	var hip := _skeleton.get_bone_global_pose(leg.femur).origin
	var flat := Vector3(1, 0, 1)
	# Swing about the vertical first, as v1's gait does, so the sole stays level.
	var now := (_middle(leg) - hip) * flat
	var aim := (goal - hip) * flat
	if now.length() > 0.001 and aim.length() > 0.001:
		_turn(leg.femur, Quaternion(Vector3.UP, now.signed_angle_to(aim, Vector3.UP)))
	var knee := _skeleton.get_bone_global_pose(leg.tibia).origin
	var thigh := hip - knee
	var shin := _middle(leg) - knee
	var hinge := thigh.cross(shin)
	if hinge.length() < 0.00001:
		return
	var a := thigh.length()
	var b := shin.length()
	var span := clampf(hip.distance_to(goal), absf(a - b) + 0.001, a + b - 0.001)
	var bent := acos(clampf((a * a + b * b - span * span) / (2.0 * a * b), -1.0, 1.0))
	_turn(leg.tibia, Quaternion(hinge.normalized(), bent - thigh.angle_to(shin)))
	var from := (_middle(leg) - hip).normalized()
	var to := (goal - hip).normalized()
	if from.cross(to).length() > 0.00001:
		_turn(leg.femur, Quaternion(from, to))


func _turn(bone: int, by: Quaternion) -> void:
	var pose := _skeleton.get_bone_global_pose(bone)
	_skeleton.set_bone_global_pose(bone, Transform3D(Basis(by) * pose.basis, pose.origin))
