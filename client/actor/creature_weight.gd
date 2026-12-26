extends RefCounted
## Poses a creature's body for where its weight is (creature_joins.gd weight): the body goes back,
## down and forward over feet that stay where they stand, its trunk leans with it, and its head and
## what trails behind lag. The row's `weight` says how much of it each part takes. The blows it
## takes move it over the same feet (struck_sway.gd). It also keeps a pose halfway between two
## motions out of the ground.

const RigPose := preload("res://actor/rig_pose.gd")
const LegReach := preload("res://actor/leg_reach.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
## Less than this of a course shows nothing.
const LEAST := 0.0005
## A body that would tip so deep into the ground tips half as far and is raised for the rest [m];
## one whose legs let it rear higher says so (`rears` of its row).
const GIVES := 0.08
## The boxes about its parts may be so deep in the ground before one that comes down for its feet
## stops [m]: what is in them is not yet.
const SLACK := 0.012
## How near to the ground a blow may bring a knee: its leg lies flat on it then [m].
const KNEE_CLEAR := 0.05
## The flattest and tallest a soft body gets.
const SQUASHED := Vector2(0.55, 1.35)

## Per kind, as every body of it has the same: see _corners.
static var _known := {}

var _pose: RefCounted
var _skeleton: Skeleton3D
var _rig: Node3D
var _row: Dictionary
## The legs of a body with many (creature_legs.gd), or null.
var _many: RefCounted
## Upper, lower and end bone of each leg of any other, and every bone hanging from each foot end (toes, spurs).
var _legs: Array[PackedInt32Array] = []
var _foot_trees: Array[PackedInt32Array] = []
var _carrier := -1
## How far its weight has the body go now, in the rig's frame.
var _gone := Vector3.ZERO
## Corners of what each bone carries, in the bone's own frame, by bone: of the ends of the legs,
## and of all the rest that has no foot in it.
var _ends: Dictionary
var _rest: Dictionary
## Of those, what is no leg.
var _trunk := {}
## The bones of all its legs.
var limbs: PackedInt32Array
## The way a knee that is all but straight points, in the rig's frame.
var _knees := Vector3.FORWARD
## How far before the leg a knee must be (LegReach.bend).
var _ahead_of := -INF


func _init(kind: String, row: Dictionary, rig: Node3D, skeleton: Skeleton3D, pose: RefCounted, many: RefCounted) -> void:
	_row = row.weight
	_rig = rig
	_skeleton = skeleton
	_pose = pose
	_many = many
	if _row.get("knees", "back") == "ahead":
		_knees = Vector3.BACK
		_ahead_of = 0.0
	if _row.has("carrier"):
		_carrier = skeleton.find_bone(_row.carrier)
	var ends := PackedInt32Array()
	for leg: Array in _row.get("legs", []):
		_legs.append(PackedInt32Array(leg.map(skeleton.find_bone)))
		var tree := _descendants(skeleton, _legs[-1][2])
		_foot_trees.append(tree)
		ends.append_array(tree)
	for femur: String in row.planted:
		ends.append_array(_descendants(skeleton, skeleton.get_bone_children(skeleton.find_bone(femur))[0]))
	if not _known.has(kind):
		_known[kind] = _corners(ends)
	_ends = _known[kind][0]
	_rest = _known[kind][1]
	limbs = PackedInt32Array(row.planted.map(skeleton.find_bone))
	for leg in _legs:
		limbs.append_array(leg)
	for bone: int in _rest:
		if not bone in limbs:
			_trunk[bone] = _rest[bone]


static func _descendants(skeleton: Skeleton3D, root_bone: int) -> PackedInt32Array:
	var out := PackedInt32Array([root_bone])
	var i := 0
	while i < out.size():
		for child in skeleton.get_bone_children(out[i]):
			out.append(child)
		i += 1
	return out


func _foot_corners(leg_index: int) -> Dictionary:
	var out := {}
	for bone in _foot_trees[leg_index]:
		if _ends.has(bone):
			out[bone] = _ends[bone]
	return out


func _corners(ends: PackedInt32Array) -> Array[Dictionary]:
	var boxes := {}
	for mesh: MeshInstance3D in _skeleton.find_children("*", "MeshInstance3D", false, false):
		for surface in mesh.mesh.get_surface_count():
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := bones.size() / vertices.size()
			for i in vertices.size():
				for k in per:
					if weights[i * per + k] <= 0.5:
						continue
					var bind := bones[i * per + k]
					var bone := mesh.skin.get_bind_bone(bind)
					if bone < 0:
						bone = _skeleton.find_bone(mesh.skin.get_bind_name(bind))
					var at := mesh.skin.get_bind_pose(bind) * vertices[i]
					boxes[bone] = (boxes[bone] as AABB).expand(at) if boxes.has(bone) else AABB(at, Vector3.ZERO)
	for hook: BoneAttachment3D in _skeleton.find_children("*", "BoneAttachment3D", false, false):
		if hook.get_meta("held", false):
			continue
		var bone := _skeleton.find_bone(hook.bone_name)
		if bone < 0:
			continue
		for mesh: MeshInstance3D in hook.find_children("*", "MeshInstance3D", true, false):
			var to_bone := RigPose.transform_under(mesh, hook)
			for surface in mesh.mesh.get_surface_count():
				var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				for v in vertices:
					var at := to_bone * v
					boxes[bone] = (boxes[bone] as AABB).expand(at) if boxes.has(bone) else AABB(at, Vector3.ZERO)
	var out: Array[Dictionary] = [{}, {}]
	for bone: int in boxes:
		var points := PackedVector3Array()
		for i in 8:
			points.append((boxes[bone] as AABB).get_endpoint(i))
		out[0 if bone in ends else 1][bone] = points
	return out


## From the ground's own axes to the skeleton's. Lengths are the skeleton's, whatever its size.
func _to_skeleton() -> Basis:
	return RigPose.transform_under(_skeleton, _rig).basis.orthonormalized().inverse()


## How deep the lowest of `corners` is in the ground, or 0.
func _sunk(corners: Dictionary, upright: Basis) -> float:
	return maxf(-_lowest(corners, upright), 0.0)


## How high the lowest of `corners` is. A part scaled away is not there.
func _lowest(corners: Dictionary, upright: Basis) -> float:
	var low := INF
	for bone: int in corners:
		var pose := _skeleton.get_bone_global_pose(bone)
		if pose.basis.get_scale().x < 0.01:
			continue
		for corner: Vector3 in corners[bone]:
			low = minf(low, (upright * (pose * corner)).y)
	return low


## How high the lowest of the end of each leg is, as posed.
func heights() -> Array[float]:
	var upright := _to_skeleton().inverse()
	var out: Array[float] = []
	for i in _legs.size():
		out.append(_lowest(_foot_corners(i), upright))
	return out


func _shift(bone: int, by: Vector3) -> void:
	var parent := _skeleton.get_bone_parent(bone)
	var under := _skeleton.get_bone_global_pose(parent).basis.inverse() if parent >= 0 else Basis.IDENTITY
	_pose.remember_pre_layer(bone)
	_skeleton.set_bone_pose_position(bone, _skeleton.get_bone_pose_position(bone) + under * by)


## How deep the lowest non-foot part is in the ground in the current pose [m].
func rest_sunk() -> float:
	return _sunk(_rest, _to_skeleton().inverse())


## Raises the body until nothing it carries is deeper than `allow` in the ground, then bends each
## leg whose foot still is so that it stands on it.
func keep_up(allow := 0.0) -> void:
	var into := _to_skeleton()
	var deep := maxf(_sunk(_rest, into.inverse()) - allow, 0.0)
	if deep > 0.0:
		_shift(_carrier if _carrier >= 0 else _skeleton.get_parentless_bones()[0], into * (Vector3.UP * deep))
	for i in _legs.size():
		deep = _sunk(_foot_corners(i), into.inverse())
		if deep > 0.0:
			var foot := _skeleton.get_bone_global_pose(_legs[i][2])
			foot.origin += into * (Vector3.UP * deep)
			_reach(_legs[i], foot, into)
	if _many != null:
		_many.keep_up(into * Vector3.UP)


## Poses the body with its weight at `course`, but no further back than `room` [m], its feet kept
## where they are. What it returns moves the model of a body that has no bone to carry it, in the
## rig's frame, and shapes a soft one. The feet of many legs stay by the share `held`, and go along by the rest.
func sway(course: Vector2, room: float, held := 1.0) -> Transform3D:
	_gone = Vector3.ZERO
	if course.length() < LEAST:
		return Transform3D.IDENTITY
	var by := Vector3(0.0, -course.y * float(_row.sink), maxf(course.x * float(_row.shift), -room))
	_gone = by
	var into := _to_skeleton()
	var feet: Array[Transform3D] = []
	for leg in _legs:
		feet.append(_skeleton.get_bone_global_pose(leg[2]))
	var soles: Array[Vector3] = []
	if _many != null and held > 0.0:
		soles = _many.feet()
	var was := _sunk(_rest, into.inverse()) if _carrier >= 0 else 0.0
	if _carrier >= 0:
		_shift(_carrier, into * by)
	var turns := {}
	for bone: String in _row.lean:
		turns[bone] = Quaternion(Vector3.RIGHT, course.x * float(_row.lean[bone]))
	_pose.rotate_model_space(turns, PackedStringArray())
	if _carrier >= 0:
		# A body low to the ground comes down no deeper than the pose it started from.
		var more := _sunk(_rest, into.inverse()) - was
		if more > 0.0:
			_shift(_carrier, into * (Vector3.UP * more))
	for i in _legs.size():
		_reach(_legs[i], feet[i], into)
	if _many != null and held > 0.0:
		_many.place(_kept(soles, held))
	elif _many != null:
		_many.keep_up(into * Vector3.UP)
	var flat := clampf(1.0 - course.y * float(_row.get("squash", 0.0)), SQUASHED.x, SQUASHED.y)
	return Transform3D(Basis.from_scale(Vector3(1.0 / sqrt(flat), flat, 1.0 / sqrt(flat))), Vector3.ZERO if _carrier >= 0 else by)


## Has the body posed so far give way as `struck` (StruckSway.course) has it: a foot on the ground
## stays there and one in the air goes along. It stands `off` its place already, in the rig's
## frame. What it returns is for the model, as in `sway`.
func give_way(struck: Dictionary, off: Vector3, held := 1.0) -> Transform3D:
	var by := StruckSway.within(off + _gone, struck.shift)
	if _carrier < 0:
		_turn_by(struck.turns, 1.0)
		var flat := clampf(1.0 - float(struck.flat), SQUASHED.x, SQUASHED.y)
		return Transform3D(Basis.from_scale(Vector3(1.0 / sqrt(flat), flat, 1.0 / sqrt(flat))), by)
	var into := _to_skeleton()
	var up := into * Vector3.UP
	var feet: Array[Transform3D] = []
	var highs := heights()
	for leg in _legs:
		feet.append(_skeleton.get_bone_global_pose(leg[2]))
	var knees := LegReach.knees(_skeleton, _legs, up)
	var soles: Array[Vector3] = _many.feet() if _many != null and held > 0.0 else ([] as Array[Vector3])
	_shift(_carrier, into * by)
	var stood: Dictionary = _pose.snapshot()
	_turn_by(struck.turns, 1.0)
	var deep := _sunk(_trunk, into.inverse())
	if deep > 0.0:
		_pose.restore(stood)
		var gives: float = _row.get("rears", GIVES)
		_turn_by(struck.turns, gives / (gives + deep))
		_shift(_carrier, up * _sunk(_trunk, into.inverse()))
	for i in _legs.size():
		feet[i] = LegReach.kept(feet[i], _skeleton.get_bone_global_pose(_legs[i][2]), highs[i])
	if not feet.is_empty():
		_shift(_carrier, -up * LegReach.stretch(_skeleton, _legs, feet, up))
		_shift(_carrier, up * maxf(_sunk(_trunk, into.inverse()) - SLACK, 0.0))
		LegReach.stand(_pose, _skeleton, _legs, feet, into * _knees, up, knees, KNEE_CLEAR, func(more: Vector3) -> void: _shift(_carrier, more), _ahead_of)
	if _many != null and held > 0.0:
		# Feet that step by many_legs.gd go where they were going.
		if _many.any_way:
			soles = _kept(soles, held)
		else:
			var carried: Array[Vector3] = _many.feet()
			for i in soles.size():
				soles[i] = carried[i].lerp(soles[i], LegReach.planted(soles[i].y))
		_many.place(soles)
		# The hips of a body that tips come down too.
		deep = _sunk(_rest, into.inverse())
		if deep > 0.0:
			_shift(_carrier, up * deep)
			_many.place(soles)
		_many.keep_up(up)
	elif _many != null:
		_many.keep_up(up)
	return Transform3D.IDENTITY


## Where feet that stood at `soles` are once the body has moved: there by the share `held`, along with it by the rest.
func _kept(soles: Array[Vector3], held: float) -> Array[Vector3]:
	if held >= 1.0:
		return soles
	var out: Array[Vector3] = _many.feet()
	for i in out.size():
		out[i] = out[i].lerp(soles[i], held)
	return out


func _turn_by(turns: Dictionary, share: float) -> void:
	var by := {}
	for bone: String in turns:
		by[bone] = StruckSway.turned((turns[bone] as Vector3) * share)
	_pose.rotate_model_space(by, PackedStringArray())


## Carries the body so far, in the rig's frame, without pushing it deeper into the ground than the
## pose it started from; its legs are placed after.
func carry(by: Vector3) -> void:
	if by.length_squared() == 0.0:
		return
	_gone += by
	var into := _to_skeleton()
	var was := _sunk(_trunk, into.inverse())
	_shift(_carrier, into * by)
	var more := _sunk(_trunk, into.inverse()) - was
	if more > 0.0:
		_shift(_carrier, into * (Vector3.UP * more))


## Has the end of each leg stand so far, in the rig's frame, from where the pose has it. The body comes
## down for one out of reach.
func step(by: Array[Vector3]) -> void:
	var sized := RigPose.transform_under(_skeleton, _rig).basis.inverse()
	var feet: Array[Transform3D] = []
	for i in _legs.size():
		feet.append(_skeleton.get_bone_global_pose(_legs[i][2]).translated(sized * by[i]))
	_step(feet)


## The same with each of them as `feet` has it, in the frame of the rig.
func step_to(feet: Array[Transform3D]) -> void:
	var sized := RigPose.transform_under(_skeleton, _rig).affine_inverse()
	var out: Array[Transform3D] = []
	for i in _legs.size():
		out.append(sized * feet[i])
	_step(out)


func _step(feet: Array[Transform3D]) -> void:
	var into := _to_skeleton()
	var up := into * Vector3.UP
	_shift(_carrier, -up * LegReach.stretch(_skeleton, _legs, feet, up))
	for i in _legs.size():
		LegReach.swing(_pose, _skeleton, _legs[i], feet[i].origin)
		_reach(_legs[i], feet[i], into)
		var deep := _sunk(_foot_corners(i), into.inverse())
		if deep > 0.0:
			var raised := feet[i]
			raised.origin += up * deep
			_reach(_legs[i], raised, into)


## Bends one leg so that its end is as `foot` has it, or as near as it reaches.
func _reach(leg: PackedInt32Array, foot: Transform3D, into: Basis) -> void:
	LegReach.bend(_pose, _skeleton, leg, foot, into * _knees, _ahead_of)
