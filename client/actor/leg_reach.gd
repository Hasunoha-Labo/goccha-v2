extends RefCounted
## Bends legs of three bones, their upper, lower and end, so that the end is as asked for.

## A knee this far out of line tells by itself which way its leg bends, and one nearer in does so
## the less the nearer it is [m].
const KNEE := 0.03
## A foot this high above the ground stands on it no more, and one below the first does in full [m].
const LIFTED := Vector2(0.02, 0.1)
## A leg stretches to so much of its length before the body comes down for it.
const STRETCH := 0.99
## It comes down no further than this for them [m].
const BOWS := 0.08
## Raising the body brings a knee up by less, so it settles in passes.
const PASSES := 4
const LEAST := 0.0005


## How much a foot whose lowest point is so `high` stands on the ground.
static func planted(high: float) -> float:
	return 1.0 - smoothstep(LIFTED.x, LIFTED.y, high)


## Where a foot goes that stood at `foot` and that the body has `carried` along since, so `high` now.
static func kept(foot: Transform3D, carried: Transform3D, high: float) -> Transform3D:
	return carried.interpolate_with(foot, planted(high))


## How far a body comes down, against `up`, for `legs` to reach their `feet`; those it still leaves
## out of reach are dragged along level. It comes down by no more than `most`.
static func stretch(skeleton: Skeleton3D, legs: Array[PackedInt32Array], feet: Array[Transform3D], up: Vector3, most := BOWS) -> float:
	var lengths := PackedFloat32Array()
	var ways := PackedVector3Array()
	var down := 0.0
	for i in legs.size():
		var hip := skeleton.get_bone_global_pose(legs[i][0]).origin
		var knee := skeleton.get_bone_global_pose(legs[i][1]).origin
		lengths.append((hip.distance_to(knee) + knee.distance_to(skeleton.get_bone_global_pose(legs[i][2]).origin)) * STRETCH)
		ways.append(feet[i].origin - hip)
		down = maxf(down, -ways[i].dot(up) - _side(lengths[i], ways[i].slide(up).length()))
	down = most * (1.0 - exp(-down / most))
	for i in legs.size():
		var level := ways[i].slide(up)
		feet[i].origin += level.limit_length(_side(lengths[i], ways[i].dot(up) + down)) - level
	return down


static func knees(skeleton: Skeleton3D, legs: Array[PackedInt32Array], up: Vector3) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for leg in legs:
		out.append(skeleton.get_bone_global_pose(leg[1]).origin.dot(up))
	return out


## Bends `legs` to their `feet` and has `raise` bring the body up for knees that come nearer to the
## ground than `clear`, or than they `stood` before the body gave way. `ahead_of` as in `bend`.
static func stand(pose: RefCounted, skeleton: Skeleton3D, legs: Array[PackedInt32Array], feet: Array[Transform3D], ahead: Vector3, up: Vector3, stood: PackedFloat32Array, clear: float, raise: Callable, ahead_of := -INF) -> void:
	for attempt in PASSES:
		for i in legs.size():
			bend(pose, skeleton, legs[i], feet[i], ahead, ahead_of)
		var now := knees(skeleton, legs, up)
		var short := 0.0
		for i in legs.size():
			short = maxf(short, minf(stood[i], clear) - now[i])
		if short < LEAST:
			return
		raise.call(up * short)
	for i in legs.size():
		bend(pose, skeleton, legs[i], feet[i], ahead, ahead_of)


static func _side(slant: float, other: float) -> float:
	return sqrt(maxf(slant * slant - other * other, 0.0))


## Swings a leg as it is towards `foot`, so that its knee stays on the side of it that it was on however
## far the end has to go: bend() tells that side by where the knee is.
static func swing(pose: RefCounted, skeleton: Skeleton3D, leg: PackedInt32Array, foot: Vector3) -> void:
	pose.remember_pre_layer(leg[0])
	var hip := skeleton.get_bone_global_pose(leg[0]).origin
	turn(skeleton, leg[0], skeleton.get_bone_global_pose(leg[2]).origin - hip, foot - hip)


## `foot` is where the end goes, or as near as it reaches, and `ahead` the way the knee points
## when the leg is all but straight and does not tell; both in the skeleton's frame. A knee less than
## `ahead_of` before the line from hip to foot is brought KNEE before it, so that it does not flip
## backward when the hip goes past it: 0.0 for only a knee behind the line, KNEE for any nearer.
static func bend(pose: RefCounted, skeleton: Skeleton3D, leg: PackedInt32Array, foot: Transform3D, ahead: Vector3, ahead_of := -INF) -> void:
	for bone in leg:
		pose.remember_pre_layer(bone)
	var hip := skeleton.get_bone_global_pose(leg[0]).origin
	var knee := skeleton.get_bone_global_pose(leg[1]).origin
	var thigh := hip.distance_to(knee)
	var shin := knee.distance_to(skeleton.get_bone_global_pose(leg[2]).origin)
	var way := (foot.origin - hip).normalized()
	var span := clampf(hip.distance_to(foot.origin), absf(thigh - shin) + 0.001, thigh + shin - 0.0005)
	var want := ahead.slide(way)
	var side := (knee - hip).slide(way)
	var dir := want.normalized()
	if side.dot(dir) < ahead_of and want.length_squared() > 0.000001:
		side += dir * (KNEE - side.dot(dir))
	else:
		side += want * maxf(KNEE - side.length(), 0.0)
	var along := (thigh * thigh + span * span - shin * shin) / (2.0 * span)
	var bent := way * along + side.normalized() * sqrt(maxf(thigh * thigh - along * along, 0.0))
	turn(skeleton, leg[0], knee - hip, bent)
	knee = skeleton.get_bone_global_pose(leg[1]).origin
	turn(skeleton, leg[1], skeleton.get_bone_global_pose(leg[2]).origin - knee, hip + way * span - knee)
	skeleton.set_bone_global_pose(leg[2], Transform3D(foot.basis, skeleton.get_bone_global_pose(leg[2]).origin))


static func turn(skeleton: Skeleton3D, bone: int, from: Vector3, to: Vector3) -> void:
	if from.normalized().cross(to.normalized()).length() < 0.00001:
		return
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = Basis(Quaternion(from.normalized(), to.normalized())) * pose.basis
	skeleton.set_bone_global_pose(bone, pose)
