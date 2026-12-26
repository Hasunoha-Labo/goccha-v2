extends RefCounted
## A body going down limp, driven by the blow that felled it (fall_blow.gd) onto the ground and
## against the things about it (fall_ground.gd). Hero and creatures fall by this alone: weight,
## reach and joints are read off the body (fall_shape.gd), the way it goes off the blow.
##
## The pose is a function of the seconds since the fall began. It is worked out in fixed steps
## from the stance and the blow given at the start, so every frame rate, a pause and a second
## look show the same body in the same place, and after END it has come to rest. Nothing in the
## scene is read or written while it is worked out. Lengths are metres from the spot the body
## stood on, axes as the world's.
##
## Position-based dynamics as in v1: points at the joints and the ends of the body, sticks
## between them, limits on how far each joint bends, boxes that meet the ground.
## Ported from v1 @ 97d5acbc: src/view/voxel_ragdoll_3d.gd. New here: the first push comes from
## the blow, the ground may slope, things that stand about are solid, the body is held near its
## spot, and it is at rest by a known time.

const Shape := preload("res://actor/fall_shape.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Ground := preload("res://actor/fall_ground.gd")

const GRAVITY := 16.0
const STEPS_PER_SECOND := 240
const STEP := 1.0 / STEPS_PER_SECOND
## By then it lies still, whatever it was doing [s].
const END := 2.0
## From here to END what is left of its motion is taken out of it [s].
const STILL_FROM := 1.6
const LAST_STEP := int(END * STEPS_PER_SECOND)
## How far the middle of its weight may come to lie from the spot, level [m]: what it drops and
## the place it is searched from stay within reach. It is slowed as it nears that.
const ROOM := 0.45
const ROOM_RATE := 6.0
## How far a body that keeps to a way of its own may stray from it [m].
const STRAY := 0.01

const ITERATIONS := 6
const DAMPING := 0.985
## The damping grows from the first over the next [s], to the last.
const SETTLE_FROM := 0.8
const SETTLE_SECONDS := 0.6
const SETTLE_DAMPING := 0.93
## Share of its speed a point loses on the ground in 1/60 s, how much it bounces, and the least
## speed it bounces from [m/s].
const GROUND_FRICTION := 0.70
const BOUNCE := 0.12
const BOUNCE_MIN_SPEED := 0.6
## What is in the ground or a wall to begin with, and joints bent too far to begin with, are
## brought out over these [s].
const EASE_IN_SECONDS := 0.25
const LIMIT_EASE_SECONDS := 0.45
## How much of a joint's excess one iteration takes back: a trunk is firm, arms and heads loose.
const LIMIT_STIFFNESS := 0.48
const TRUNK_STIFFNESS := 0.85
const LEG_STIFFNESS := 0.78
## Speed and hop of a plain blow [m/s] for a small body and a large one, and those heights [m].
const KNOCK_SPEED := Vector2(3.0, 2.2)
const KNOCK_POP := Vector2(1.2, 0.8)
const SIZE_RANGE := Vector2(0.5, 2.0)
## Shares of the push that go the way the striking part went and away from the striker.
const ALONG_MOTION := 0.75
const ALONG_TOWARD := 0.6
## A blow into the ground: no faster down than the first [m/s], and that share of it comes back.
const DOWN_LIMIT := 0.6
const REBOUND := 0.35
## The fastest a blow turns a body [rad/s], and how much of that a strong one adds.
const TURN_LIMIT := 7.5
const TURN_FORCE := 1.2
const JITTER_SPEED := 0.25
## A body's own turn (`spread`) is made over about this long [s].
const SPREAD_SECONDS := 0.35
## Slower than the first for the second [s] it is at rest: at once, and once it has settled.
const CALM_SPEED := Vector2(0.08, 0.3)
const CALM_SECONDS := Vector2(0.3, 0.1)
const MIN_SEGMENT := 0.004
## A held thing whose end in the ground is no further aside from the grip than this stands [m].
const STANDS := 0.1
## How fast a box left in the ground is pushed out of it [m/s].
const HULL_PUSH_SPEED := 3.0
const HULL_OVERHANG := 0.25
const HULL_SWEEPS := 2
const SETTLE_SWEEPS := 3
## The least angle [sine] between two children that tells how their parent is turned.
const MIN_FRAME_SIN := 0.25
## How far each joint bends from rest [degrees], by the first of these its name contains. All
## others are limbs: by where they join the trunk, or further out.
const BEND_DEG := [
	["jaw", 30.0], ["fang", 30.0], ["palp", 35.0], ["pincer", 35.0], ["ear", 35.0],
	["antenna", 45.0], ["lid", 45.0], ["held", 65.0], ["hand", 65.0], ["foot", 50.0], ["paw", 55.0],
	["claw", 55.0], ["head", 48.0], ["neck", 40.0], ["spine", 20.0], ["chest", 20.0],
	["torso", 20.0], ["abdomen", 22.0], ["seg", 50.0], ["tail", 58.0], ["tongue", 55.0],
	["cape", 65.0], ["hem", 65.0],
]
const LEG_ROOT_DEG := 48.0
const LEG_HINGE_DEG := 68.0
const LIMB_ROOT_DEG := 88.0
const LIMB_HINGE_DEG := 95.0
const TRUNK_NAMES: Array[String] = ["spine", "chest", "torso", "abdomen"]
const LEG_NAMES: Array[String] = ["leg", "thigh", "hip", "shin", "calf", "knee"]


## Place and turn of each carrying bone under its parent. A turn is written the way it was come by:
## its sign goes on from the pose before, so one past half a turn is told from one short of it.
class Pose:
	var places := PackedVector3Array()
	var turns: Array[Quaternion] = []


class Joint:
	var parent := -1
	## Points: the joint itself, the end it points to, a second child that fixes its roll, and a
	## stay off that plane; -1 for none.
	var origin := -1
	var tip := -1
	var side := -1
	var brace := -1
	var basis := Basis.IDENTITY
	## From the plane of its points, or from its parent, to `basis`.
	var fit := Basis.IDENTITY
	var aim := Vector3.ZERO
	var scale := Vector3.ONE
	var span := 0.0
	## Corners of its box in `basis`, how far the furthest is, how deep each began in the ground,
	## and what the ground has stopped of its fall in this step.
	var hull := PackedVector3Array()
	var reach := 0.0
	var sunk := PackedFloat32Array()
	var spent := PackedFloat32Array()


## The stance it falls from.
var start := Pose.new()
## When the heaviest part of it first met the ground [s] and over which spot, or -1 before.
var landed := -1.0
var landed_at := Vector3.ZERO

var _shape: Shape.Shape
var _stand := Transform3D.IDENTITY
var _to_skeleton := Transform3D.IDENTITY
var _scales := PackedVector3Array()
var _blow: Blow
var _ground: Ground
var _room := ROOM
## The level way a body with a spread of its own keeps to, ZERO for any other, and how far aside.
var _line := Vector3.ZERO
var _aside := 0.0
var _own_way := false
## How far walls pushed the points of the body in this step, all told.
var _shoved := Vector3.ZERO
var _spin := 0.0
var _seed := 0

var _step := 0
var _resting := false
## The pose it comes to rest in and the step it does so, once known; -1 before.
var _final: Pose
## The turns of the last pose given.
var _turns: Array[Quaternion] = []
var _final_step := -1
var _calm := 0.0

var _joints: Array[Joint] = []
## Points: place, place a step ago, place as this step began, inverse and plain mass.
var _pos := PackedVector3Array()
var _prev := PackedVector3Array()
var _from := PackedVector3Array()
var _inv_mass := PackedFloat32Array()
var _mass := PackedFloat32Array()
var _weight := 0.0
var _heaviest := 0
## The first so many are the body's own; the rest are stays, which touch nothing.
var _solid := 0
var _radius := PackedFloat32Array()
var _radius_from := PackedFloat32Array()
var _girth := PackedFloat32Array()
var _widest := 0.0
## How far each fell in this step, how firmly it is on the ground and how far that raised it.
var _fell := PackedFloat32Array()
var _grip := PackedFloat32Array()
var _raised := PackedFloat32Array()
var _floors := PackedFloat32Array()
var _heights := PackedFloat32Array()
var _lift_follow := PackedVector3Array()
var _lift_touch := PackedVector3Array()
var _lift_ih := PackedVector3Array()
var _lift_denom := PackedFloat32Array()

var _stick_a := PackedInt32Array()
var _stick_b := PackedInt32Array()
var _stick_len := PackedFloat32Array()
## Bend limits as distances: a point of the parent to the end of the child.
var _limit_a := PackedInt32Array()
var _limit_b := PackedInt32Array()
var _limit_min := PackedFloat32Array()
var _limit_max := PackedFloat32Array()
var _limit_slack := PackedFloat32Array()
var _limit_stiff := PackedFloat32Array()
## Bend limits as cones about the rest axis: distances alone let a joint fold through a plane.
var _cone_joint := PackedInt32Array()
var _cone_rest := PackedVector3Array()
var _cone_bend := PackedFloat32Array()
var _cone_slack := PackedFloat32Array()
var _cone_stiff := PackedFloat32Array()
## Per solid how deep each point began in it, and the solids near the body in this step.
var _wedged: Array[PackedFloat32Array] = []
var _about := PackedInt32Array()


## The body as `skeleton` has it now is the stance it falls from; `stand` puts the skeleton where
## it stands, from the spot. `spread` is this body's own: how far aside of the blow it goes [rad],
## how far at most [m] and how far it turns [rad]; bodies felled alike on one spot differ by it.
## `held` is what it has in its hand, which falls with it.
func _init(skeleton: Skeleton3D, stand: Transform3D, blow: Blow, ground: Ground,
		spread := Vector3(0.0, ROOM, 0.0), seed_value := 0, held: Shape.Held = null) -> void:
	_shape = Shape.measure(skeleton)
	if held != null:
		_shape = Shape.holding(_shape, held)
	_stand = stand
	_to_skeleton = stand.affine_inverse()
	for part in _shape.parts:
		if part.bone < 0:
			start.places.append(held.place.origin)
			start.turns.append(held.place.basis.get_rotation_quaternion())
			_scales.append(held.place.basis.get_scale())
			continue
		start.places.append(skeleton.get_bone_pose_position(part.bone))
		start.turns.append(skeleton.get_bone_pose_rotation(part.bone))
		_scales.append(skeleton.get_bone_pose_scale(part.bone))
	_blow = blow.turned(spread.x)
	_ground = ground
	_room = minf(spread.y, ROOM)
	_spin = spread.z / SPREAD_SECONDS
	_own_way = spread.x != 0.0
	_seed = seed_value
	_begin()


## The pose so long after the fall began. An earlier moment than the last one asked for is worked
## out from the start again; the end, once reached, is kept.
func pose_at(seconds: float) -> Pose:
	var step := step_at(seconds)
	if _final_step >= 0 and step >= _final_step:
		return _final
	if step < _step:
		_begin()
	while _step < step:
		_advance()
		if _resting or _step == LAST_STEP:
			if landed < 0.0:
				landed = _step * STEP
				landed_at = middle() * Vector3(1.0, 0.0, 1.0)
			_final = _pose()
			_final_step = _step
			return _final
	return start if step == 0 else _pose()


## Works out one more step and gives its pose; `ended` tells when there is none left to do.
func next() -> Pose:
	return pose_at((_step + 1.5) * STEP)


func ended() -> bool:
	return _final_step >= 0


static func step_at(seconds: float) -> int:
	return clampi(floori(seconds * STEPS_PER_SECOND + 0.001), 0, LAST_STEP)


## A pose the skeleton showed (rig_pose.gd capture_displayed_pose), standing at `stand`, as this
## fall would have it: what a body was doing when the blow came passes into the fall from there.
func shown(pose: Dictionary, stand: Transform3D) -> Pose:
	var out := Pose.new()
	for part in _shape.parts:
		if part.bone < 0:
			out.places.append(start.places[-1])
			out.turns.append(start.turns[-1])
			continue
		var place: Vector3 = pose.pos[part.bone]
		var turn: Quaternion = pose.rot[part.bone]
		if part.parent < 0:
			var moved := _to_skeleton * stand
			place = moved * place
			turn = moved.basis.orthonormalized().get_rotation_quaternion() * turn
		out.places.append(place)
		out.turns.append(_going_on(start.turns[out.turns.size()], turn))
	return out


## Puts `pose` on the skeleton, `share` of the way from another.
func put(skeleton: Skeleton3D, pose: Pose, from: Pose = null, share := 1.0) -> void:
	for slot in _shape.parts.size():
		var bone := _shape.parts[slot].bone
		if bone < 0:
			continue
		var place := pose.places[slot]
		var turn := pose.turns[slot]
		if from != null and share < 1.0:
			place = from.places[slot].lerp(place, share)
			turn = _part_way(from.turns[slot], turn, share)
		skeleton.set_bone_pose_position(bone, place)
		skeleton.set_bone_pose_rotation(bone, turn)
		skeleton.set_bone_pose_scale(bone, _scales[slot])


## Where `pose` has the grip of what is held, in the space of the bone it hangs from.
func held_at(pose: Pose, from: Pose = null, share := 1.0) -> Transform3D:
	var place := pose.places[-1]
	var turn := pose.turns[-1]
	if from != null and share < 1.0:
		place = from.places[-1].lerp(place, share)
		turn = _part_way(from.turns[-1], turn, share)
	return Transform3D(Basis(turn).scaled_local(_scales[-1]), place)


## The same on `skeleton`, which put() has brought there. Between two poses, where nothing has looked
## to the ground, what is held would go into it: that much it is raised.
func held_clear(skeleton: Skeleton3D, pose: Pose, from: Pose, share: float) -> Transform3D:
	var held := held_at(pose, from, share)
	if from == null or share >= 1.0:
		return held
	var part: Shape.Part = _shape.parts[-1]
	var hand := _to_skeleton.affine_inverse() * skeleton.get_bone_global_pose(_shape.parts[part.parent].bone)
	var grip := hand * held
	for attempt in part.hull.size():
		var deepest := 0.0
		var arm := Vector3.ZERO
		for other in part.hull:
			var at := grip * other
			var deep := _ground.height(at.x, at.z) - at.y
			if deep > deepest:
				deepest = deep
				arm = at - grip.origin
		if deepest <= 0.0:
			break
		# What lies is turned up, what stands is lifted: turning it would swing its other end far.
		var aside := Vector3(arm.x, 0.0, arm.z).length()
		var angle := deepest * aside / (aside * aside + STANDS * STANDS)
		if aside > MIN_SEGMENT:
			grip.basis = Basis(arm.cross(Vector3.UP).normalized(), angle) * grip.basis
		grip.origin.y += deepest - aside * angle
	return hand.affine_inverse() * grip


## `turn` with the sign that has it go on from `last`.
static func _going_on(last: Quaternion, turn: Quaternion) -> Quaternion:
	return turn if last.dot(turn) >= 0.0 else -turn


## `share` of the way between two turns, the way round their signs tell. By the shorter way, as slerp()
## goes, a thing that has turned past half a turn would jump to the other side.
static func _part_way(from: Quaternion, to: Quaternion, share: float) -> Quaternion:
	var cosine := from.dot(to)
	var angle := acos(clampf(cosine, -1.0, 1.0))
	if cosine >= 0.0 or sin(angle) < 0.001:
		return from.slerp(to, share)
	return ((from * sin((1.0 - share) * angle) + to * sin(share * angle)) / sin(angle)).normalized()


## The middle of its weight now, from the spot: for tests and measurements.
func middle() -> Vector3:
	var sum := Vector3.ZERO
	for i in _solid:
		sum += _pos[i] * _mass[i]
	return sum / _weight


## The fastest any of its points moved in the last step [m/s]: for tests and measurements.
func fastest() -> float:
	var most := 0.0
	for i in _solid:
		most = maxf(most, _pos[i].distance_to(_from[i]))
	return most * STEPS_PER_SECOND


func points() -> PackedVector3Array:
	return _pos.slice(0, _solid)


# --- putting it together ----------------------------------------------------


func _begin() -> void:
	_step = 0
	landed = -1.0
	_resting = false
	_calm = 0.0
	_turns = start.turns
	_joints.clear()
	_wedged.clear()
	_weight = 0.0
	_widest = 0.0
	for list: Variant in [_pos, _prev, _inv_mass, _mass, _radius, _radius_from, _girth, _fell, _grip, _raised,
			_stick_a, _stick_b, _stick_len, _limit_a, _limit_b, _limit_min, _limit_max, _limit_slack, _limit_stiff,
			_cone_joint, _cone_rest, _cone_bend, _cone_slack, _cone_stiff]:
		list.clear()
	_capture()
	_kick()
	_from = _pos.duplicate()


## Points, sticks and limits from the stance.
func _capture() -> void:
	var parts := _shape.parts
	var scale := _uniform_scale(_stand)
	var mass := PackedFloat32Array()
	mass.resize(parts.size())
	var kids: Array[PackedInt32Array] = []
	var poses: Array[Transform3D] = []
	for slot in parts.size():
		var part := parts[slot]
		var joint := Joint.new()
		joint.parent = part.parent
		joint.origin = slot
		joint.scale = _scales[slot]
		joint.span = start.places[slot].length()
		var local := Transform3D(Basis(start.turns[slot]) * Basis.from_scale(joint.scale), start.places[slot])
		var pose := (poses[joint.parent] if joint.parent >= 0 else _stand) * local
		poses.append(pose)
		joint.basis = pose.basis.orthonormalized()
		_fit_hull(joint, pose, part.hull)
		_joints.append(joint)
		kids.append(PackedInt32Array())
		if joint.parent >= 0:
			kids[joint.parent].append(slot)
		_add_point(pose.origin, part.radius * scale, part.girth * scale)
		mass[slot] += part.mass * 0.5
	for slot in parts.size():
		var share := parts[slot].mass * 0.5
		for kid in kids[slot]:
			mass[kid] += share / kids[slot].size()
		if not kids[slot].is_empty():
			continue
		if parts[slot].tip.length() * scale >= MIN_SEGMENT:
			_joints[slot].tip = _add_point(poses[slot] * parts[slot].tip, parts[slot].radius * scale, parts[slot].girth * scale)
			mass.append(share)
		else:
			mass[slot] += share
	_solid = _pos.size()
	var heaviest := 0.000001
	for value in mass:
		heaviest = maxf(heaviest, value)
	for value in mass:
		_inv_mass.append(1.0 / clampf(value / heaviest, 0.06, 1.0))
	for slot in parts.size():
		_orient(slot, kids[slot])
		_link(slot, kids[slot])
	for i in _pos.size():
		_mass.append(1.0 / _inv_mass[i])
	_heaviest = 0
	for i in _solid:
		_weight += _mass[i]
		_heaviest = i if _mass[i] > _mass[_heaviest] else _heaviest
		_widest = maxf(_widest, _girth[i])
	_note_wedged()


## How deep each point begins in each solid. A wall is a row of solids, and a point that is in one of
## them is as deep in the next that goes on with the side it leaves by.
func _note_wedged() -> void:
	for k in _ground.solids.size():
		var depths := PackedFloat32Array()
		depths.resize(_solid)
		_wedged.append(depths)
	for i in _solid:
		var ways: Array[Vector2] = []
		for k in _ground.solids.size():
			ways.append(_way_out(k, i, true))
			_wedged[k][i] = ways[k].x
		for from in ways.size():
			if ways[from].x <= 0.0:
				continue
			for k in ways.size():
				if ways[k].x <= 0.0 and absf(_side_at(k, int(ways[from].y)) - _side_at(from, int(ways[from].y))) < Ground.EVEN:
					_wedged[k][i] = maxf(_wedged[k][i], ways[from].x)


## Where a side of a solid is, on the axis it faces along.
func _side_at(k: int, side: int) -> float:
	var solid := _ground.solids[k]
	return [solid.position.x, solid.end.x, solid.position.y, solid.end.y][side]


static func _uniform_scale(xf: Transform3D) -> float:
	return pow(absf(xf.basis.determinant()), 1.0 / 3.0)


func _add_point(at: Vector3, radius: float, girth: float) -> int:
	_pos.append(at)
	_prev.append(at)
	_radius.append(radius)
	_radius_from.append(minf(radius, at.y - _ground.height(at.x, at.z)))
	_girth.append(girth)
	_fell.append(0.0)
	_grip.append(0.0)
	_raised.append(0.0)
	return _pos.size() - 1


## The box's corners as `basis` has them, the bone's scale and any mirroring included.
func _fit_hull(joint: Joint, pose: Transform3D, corners: PackedVector3Array) -> void:
	var into := joint.basis.inverse() * pose.basis
	for corner in corners:
		var arm := into * corner
		var at := pose * corner
		joint.hull.append(arm)
		joint.spent.append(0.0)
		joint.reach = maxf(joint.reach, arm.length())
		joint.sunk.append(maxf(_ground.height(at.x, at.z) - at.y, 0.0))


## Which points tell how a joint is turned, and how far it may bend.
func _orient(slot: int, kids: PackedInt32Array) -> void:
	var joint := _joints[slot]
	var here := _pos[joint.origin]
	var reach := 0.0
	for kid in kids:
		var span := here.distance_to(_pos[kid])
		if span > reach and span >= MIN_SEGMENT:
			reach = span
			joint.tip = kid
	if joint.tip < 0:
		if joint.parent >= 0:
			joint.fit = _joints[joint.parent].basis.inverse() * joint.basis
		return
	var along := _pos[joint.tip] - here
	joint.aim = along.normalized()
	var widest := maxf(MIN_SEGMENT, along.length() * 0.15)
	for kid in kids:
		var across := _pos[kid] - here
		if kid == joint.tip or across.length() < MIN_SEGMENT:
			continue
		var apart := joint.aim.cross(across).length()
		if apart > widest and apart >= across.length() * MIN_FRAME_SIN:
			widest = apart
			joint.side = kid
	if joint.side >= 0:
		var across := _pos[joint.side] - here
		joint.fit = _frame(along, across).inverse() * joint.basis
		# Three points cannot keep the other children on their side of the plane; a fourth off it can.
		var out := along.cross(across).normalized() * (along.length() + across.length()) * 0.5
		joint.brace = _add_point(here + out, 0.0, 0.0)
		# Points that hold the shape and are lighter than the children would be swung about by them.
		var firm := minf(_inv_mass[joint.origin], minf(_inv_mass[joint.tip], _inv_mass[joint.side]))
		_inv_mass[joint.origin] = firm
		_inv_mass.append(firm)
	_limit_bend(slot)


func _limit_bend(slot: int) -> void:
	var joint := _joints[slot]
	if joint.parent < 0:
		return
	var parent := _joints[joint.parent]
	var rest_here := _shape.parts[slot].rest
	var rest_parent := _shape.parts[joint.parent].rest.basis.orthonormalized()
	var bend := deg_to_rad(_bend_deg(slot))
	var stiff := _stiffness(_shape.parts[slot].name)
	for point: int in [joint.tip, joint.side]:
		if point < 0:
			continue
		var rest_point := _shape.parts[point].rest.origin if point < _joints.size() else rest_here * _shape.parts[slot].tip
		var rest_way := rest_parent.inverse() * (rest_point - rest_here.origin)
		var relaxed := parent.basis * rest_way
		if relaxed.length() <= 0.000001:
			continue
		for anchor: int in [parent.origin, parent.tip, parent.side, parent.brace]:
			if anchor >= 0 and anchor != joint.origin:
				_limit_span(anchor, joint.origin, point, relaxed, bend, stiff)
		if point == joint.tip and parent.tip >= 0:
			_cone_joint.append(slot)
			_cone_rest.append(rest_way.normalized())
			_cone_bend.append(bend)
			_cone_slack.append(maxf(joint.aim.angle_to(relaxed) - bend, 0.0))
			_cone_stiff.append(stiff)


## Keeps the way from `hinge` to `point` within `bend` of `relaxed` by how far `point` is from
## `anchor`: held as a distance it keeps the momentum, and nothing flails.
func _limit_span(anchor: int, hinge: int, point: int, relaxed: Vector3, bend: float, stiff: float) -> void:
	var back := _pos[hinge].distance_to(_pos[anchor])
	if back < MIN_SEGMENT:
		return
	var along := _pos[hinge].distance_to(_pos[point])
	var angle := (_pos[anchor] - _pos[hinge]).angle_to(relaxed)
	var nearest := _third_side(back, along, maxf(angle - bend, 0.0))
	var furthest := _third_side(back, along, minf(angle + bend, PI))
	var now := _pos[anchor].distance_to(_pos[point])
	_limit_a.append(anchor)
	_limit_b.append(point)
	_limit_min.append(nearest)
	_limit_max.append(furthest)
	_limit_slack.append(now - clampf(now, nearest, furthest))
	_limit_stiff.append(stiff)


static func _third_side(a: float, b: float, angle: float) -> float:
	return sqrt(maxf(a * a + b * b - 2.0 * a * b * cos(angle), 0.0))


func _bend_deg(slot: int) -> float:
	var bone_name := _shape.parts[slot].name
	for row: Array in BEND_DEG:
		if bone_name.contains(row[0]):
			return row[1]
	var parent := _joints[_joints[slot].parent]
	var further_out := parent.parent >= 0 and parent.side < 0
	if _named(bone_name, LEG_NAMES):
		return LEG_HINGE_DEG if further_out else LEG_ROOT_DEG
	return LIMB_HINGE_DEG if further_out else LIMB_ROOT_DEG


static func _stiffness(bone_name: String) -> float:
	if _named(bone_name, TRUNK_NAMES):
		return TRUNK_STIFFNESS
	return LEG_STIFFNESS if _named(bone_name, LEG_NAMES) else LIMIT_STIFFNESS


static func _named(bone_name: String, names: Array[String]) -> bool:
	return names.any(func(part: String) -> bool: return bone_name.contains(part))


## Axes of the plane two edges span: along the first, and square to both.
static func _frame(along: Vector3, across: Vector3) -> Basis:
	var x := along.normalized()
	var z := x.cross(across).normalized()
	return Basis(x, z.cross(x), z)


## Sticks between a joint, its children and its end, so that they keep their shape. One with many
## children is firm by the sticks to the points that tell how it is turned.
func _link(slot: int, kids: PackedInt32Array) -> void:
	var joint := _joints[slot]
	var anchors := PackedInt32Array([joint.origin])
	for point: int in [joint.tip, joint.side, joint.brace]:
		if point >= 0:
			anchors.append(point)
	var others := PackedInt32Array()
	for kid in kids:
		if not anchors.has(kid):
			others.append(kid)
	for i in anchors.size():
		for j in range(i + 1, anchors.size()):
			_add_stick(anchors[i], anchors[j])
		for point in others:
			_add_stick(anchors[i], point)
	if anchors.size() < 3:
		for i in others.size():
			for j in range(i + 1, others.size()):
				_add_stick(others[i], others[j])


func _add_stick(a: int, b: int) -> void:
	_stick_a.append(a)
	_stick_b.append(b)
	_stick_len.append(_pos[a].distance_to(_pos[b]))


## The blow as one push on a free body: it carries the whole of it along and turns it about its
## own middle by how far off the middle it lands. High it throws the body over, low it sweeps it
## from under itself, off to a side it spins it.
func _kick() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(_seed)
	var large := smoothstep(SIZE_RANGE.x, SIZE_RANGE.y, _shape.height * _uniform_scale(_stand))
	var struck := (_blow.motion * ALONG_MOTION + _blow.toward * ALONG_TOWARD) \
			* lerpf(KNOCK_SPEED.x, KNOCK_SPEED.y, large) * _blow.force
	if _own_way:
		_line = Vector3(struck.x, 0.0, struck.z).normalized()
		var stands := middle() * Vector3(1.0, 0.0, 1.0)
		_aside = maxf(STRAY, (stands - _line * _line.dot(stands)).length())
	var push := struck
	push.y = maxf(struck.y, -DOWN_LIMIT) + maxf(-struck.y, 0.0) * REBOUND + lerpf(KNOCK_POP.x, KNOCK_POP.y, large)
	var whole := 0.0
	var centre := Vector3.ZERO
	for i in _pos.size():
		whole += _mass[i]
		centre += _pos[i] * _mass[i]
	centre /= whole
	var inertia := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	for i in _pos.size():
		var r := _pos[i] - centre
		var d := r.length_squared() + 0.004
		inertia.x += Vector3(d - r.x * r.x, -r.x * r.y, -r.x * r.z) * _mass[i]
		inertia.y += Vector3(-r.y * r.x, d - r.y * r.y, -r.y * r.z) * _mass[i]
		inertia.z += Vector3(-r.z * r.x, -r.z * r.y, d - r.z * r.z) * _mass[i]
	var turn := inertia.inverse() * (_blow.at - centre).cross(struck * whole)
	turn = turn.limit_length(TURN_LIMIT * minf(_blow.force, TURN_FORCE)) + Vector3.UP * _spin
	for i in _pos.size():
		var jitter := Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)) * JITTER_SPEED
		_prev[i] = _pos[i] - (push + turn.cross(_pos[i] - centre) + jitter) * STEP


# --- one step ---------------------------------------------------------------


func _advance() -> void:
	_step += 1
	var clock := _step * STEP
	var drop := Vector3.DOWN * GRAVITY * STEP * STEP
	var settled := smoothstep(SETTLE_FROM, SETTLE_FROM + SETTLE_SECONDS, clock)
	var keep := lerpf(DAMPING, SETTLE_DAMPING, settled)
	var eased := clampf(clock / EASE_IN_SECONDS, 0.0, 1.0)
	var loose := 1.0 - clampf(clock / LIMIT_EASE_SECONDS, 0.0, 1.0)
	_floors.resize(_solid)
	for i in _pos.size():
		var here := _pos[i]
		var velocity := (here - _prev[i]) * keep + drop
		_prev[i] = here
		_from[i] = here
		_pos[i] = here + velocity
		_fell[i] = velocity.y
		_grip[i] = 0.0
		_raised[i] = 0.0
	for i in _solid:
		_floors[i] = _ground.height(_pos[i].x, _pos[i].z) + lerpf(_radius_from[i], _radius[i], eased)
	for joint in _joints:
		joint.spent.fill(0.0)
	_look_about()
	_shoved = Vector3.ZERO
	for iteration in ITERATIONS:
		_solve_sticks()
		_solve_limits(loose)
		_solve_cones(loose)
		_solve_hulls(eased, false)
		_solve_walls(eased)
		for i in _solid:
			if _pos[i].y < _floors[i]:
				_raised[i] += _floors[i] - _pos[i].y
				_pos[i].y = _floors[i]
				_grip[i] = 1.0
	# What is still in the ground is pushed out by place alone, and the sticks set right after it.
	for sweep in SETTLE_SWEEPS:
		if not _solve_hulls(eased, true):
			break
		var before := _pos.duplicate()
		_solve_sticks()
		_solve_limits(loose)
		_solve_cones(loose)
		for i in _pos.size():
			_prev[i] += _pos[i] - before[i]
		for i in _solid:
			if _pos[i].y < _floors[i]:
				_prev[i].y += _floors[i] - _pos[i].y
				_pos[i].y = _floors[i]
	_solve_walls(eased)
	_touch_ground()
	if landed < 0.0 and _grip[_heaviest] > 0.0:
		landed = clock
		landed_at = middle() * Vector3(1.0, 0.0, 1.0)
	_hold_near()
	_still(smoothstep(STILL_FROM, END, clock))
	for joint in _joints:
		_update_basis(joint)
	_lift_out(eased)
	_settle(settled)


func _solve_sticks() -> void:
	for i in _stick_len.size():
		var a := _stick_a[i]
		var b := _stick_b[i]
		var span := _pos[b] - _pos[a]
		var length := span.length()
		if length < 0.000001:
			continue
		var push := span * ((length - _stick_len[i]) / (length * (_inv_mass[a] + _inv_mass[b])))
		_pos[a] += push * _inv_mass[a]
		_pos[b] -= push * _inv_mass[b]


## `loose` is how much of what the stance was already over is still let be (1 to 0).
func _solve_limits(loose: float) -> void:
	for i in _limit_min.size():
		var a := _limit_a[i]
		var b := _limit_b[i]
		var span := _pos[b] - _pos[a]
		var length := span.length()
		var slack := _limit_slack[i] * loose
		var target := clampf(length, _limit_min[i] + minf(slack, 0.0), _limit_max[i] + maxf(slack, 0.0))
		if target == length or length < 0.000001:
			continue
		var gain := (length - target) * _limit_stiff[i] / (length * (_inv_mass[a] + _inv_mass[b]))
		_pos[a] += span * (gain * _inv_mass[a])
		_pos[b] -= span * (gain * _inv_mass[b])


## Brings a joint bent out of its cone back toward the rim, along the way the angle changes
## fastest over every point that has a part in it, the parent's own included.
func _solve_cones(loose: float) -> void:
	for i in _cone_joint.size():
		var joint := _joints[_cone_joint[i]]
		var parent := _joints[joint.parent]
		_update_basis(parent)
		var axis := _pos[joint.tip] - _pos[joint.origin]
		var stem := _pos[parent.tip] - _pos[parent.origin]
		if axis.length() < MIN_SEGMENT or stem.length() < MIN_SEGMENT:
			continue
		var way := axis.normalized()
		var relaxed := (parent.basis * _cone_rest[i]).normalized()
		var angle := way.angle_to(relaxed)
		var excess := angle - _cone_bend[i] - _cone_slack[i] * loose
		if excess <= 0.0 or sin(angle) < 0.0001:
			continue
		var at_tip := (relaxed - way * way.dot(relaxed)) / axis.length()
		var at_origin := -at_tip
		var at_end := Vector3.ZERO
		var at_side := Vector3.ZERO
		var at_root := Vector3.ZERO
		if parent.side >= 0:
			var across := _pos[parent.side] - _pos[parent.origin]
			if stem.cross(across).length_squared() <= 1e-10:
				continue
			var frame := _frame(stem, across)
			var rise := across.dot(frame.y)
			if absf(rise) < MIN_SEGMENT:
				continue
			var twist := relaxed.cross(way)
			var roll := twist.dot(frame.x)
			at_end = (frame.y * twist.dot(frame.z) - frame.z * (twist.dot(frame.y) + roll * across.dot(frame.x) / rise)) / stem.length()
			at_side = frame.z * (roll / rise)
			at_root = -(at_end + at_side)
		else:
			var back := stem.normalized()
			at_end = way * relaxed.dot(back) - relaxed * way.dot(back)
			at_end = (at_end - back * at_end.dot(back)) / stem.length()
			at_root = -at_end
		# The joint is often one of the parent's own points.
		if parent.tip == joint.origin:
			at_origin += at_end
			at_end = Vector3.ZERO
		elif parent.side == joint.origin:
			at_origin += at_side
			at_side = Vector3.ZERO
		var total := _inv_mass[joint.tip] * at_tip.length_squared() + _inv_mass[joint.origin] * at_origin.length_squared() \
				+ _inv_mass[parent.tip] * at_end.length_squared() + _inv_mass[parent.origin] * at_root.length_squared()
		if parent.side >= 0:
			total += _inv_mass[parent.side] * at_side.length_squared()
		if total < 1e-12:
			continue
		var gain := excess * sin(angle) * _cone_stiff[i] / total
		_pos[joint.tip] += at_tip * (gain * _inv_mass[joint.tip])
		_pos[joint.origin] += at_origin * (gain * _inv_mass[joint.origin])
		_pos[parent.tip] += at_end * (gain * _inv_mass[parent.tip])
		_pos[parent.origin] += at_root * (gain * _inv_mass[parent.origin])
		if parent.side >= 0:
			_pos[parent.side] += at_side * (gain * _inv_mass[parent.side])


## Height of a box's corner above the ground, given the joint's own place.
func _clearance(joint: Joint, i: int, up: Vector3, eased: float) -> float:
	var at := _pos[joint.origin]
	var under := 0.0
	if not _ground.level:
		var arm := joint.basis * joint.hull[i]
		under = _ground.height(at.x + arm.x, at.z + arm.z)
	return at.y - under + up.dot(joint.hull[i]) + joint.sunk[i] * (1.0 - eased)


## Raises every joint whose box is in the ground: as far as it fell in this step, or, to
## `settle`, by place alone. True when any was.
func _solve_hulls(eased: float, settle: bool) -> bool:
	var lifted := false
	var rem := 1.0 - eased
	var level := _ground.level
	var highest := _ground.highest
	for joint in _joints:
		var hull := joint.hull
		if hull.is_empty() or _pos[joint.origin].y - highest >= joint.reach:
			continue
		_update_basis(joint)
		var basis := joint.basis
		var at := _pos[joint.origin]
		var up := Vector3(basis.x.y, basis.y.y, basis.z.y)
		var n := hull.size()
		if _heights.size() != n:
			_heights.resize(n)
		var sunk := joint.sunk
		var lowest := 0.0
		for i in n:
			var corner := hull[i]
			var under := 0.0
			if not level:
				var arm := basis * corner
				under = _ground.height(at.x + arm.x, at.z + arm.z)
			var h := at.y - under + up.dot(corner) + sunk[i] * rem
			_heights[i] = h
			lowest = minf(lowest, h)
		if lowest < 0.0:
			_lift_hull(joint, settle)
			lifted = true
	return lifted


## Raises the corners in the ground (`_heights`) one after another, counting what each does to the
## rest: averaged, two sides that sink together would cancel out and stay sunk.
func _lift_hull(joint: Joint, settle: bool) -> void:
	var points := PackedInt32Array([joint.origin, joint.tip, joint.side])
	var inverse := Vector3(_inv_mass[joint.origin], 0.0, 0.0)
	var falls := Vector3(_fell[joint.origin], 0.0, 0.0)
	for i in range(1, 3):
		if points[i] >= 0:
			inverse[i] = _inv_mass[points[i]]
			falls[i] = _fell[points[i]]
	var n := _heights.size()
	if _lift_follow.size() < n:
		_lift_follow.resize(n)
		_lift_touch.resize(n)
		_lift_ih.resize(n)
		_lift_denom.resize(n)
	var along := (_pos[joint.tip] - _pos[joint.origin]) if joint.tip >= 0 else Vector3.ZERO
	var reach := maxf(along.length_squared(), 0.000001)
	var across := (_pos[joint.side] - _pos[joint.origin]) if joint.tip >= 0 and joint.side >= 0 else Vector3.ZERO
	var normal := along.cross(across)
	var area := normal.length_squared()
	var use_side := joint.tip >= 0 and joint.side >= 0 and area > 1e-10
	var shear := along.dot(across) if use_side else 0.0
	for i in n:
		var at := Vector2.ZERO
		if joint.tip >= 0:
			var arm := joint.basis * joint.hull[i]
			var lever := (arm.dot(along) - arm.y * along.y) / reach
			if use_side:
				var roll := normal.y * arm.cross(Vector3.UP).dot(along) / area
				at = Vector2(lever - roll * shear / reach, roll)
			else:
				at = Vector2(lever, 0.0)
		var follow := Vector3(1.0 - at.x - at.y, at.x, at.y)
		var held := at.clampf(-HULL_OVERHANG, 1.0 + HULL_OVERHANG)
		var hold := Vector3(1.0 - held.x - held.y, held.x, held.y)
		var ih := inverse * hold
		_lift_follow[i] = follow
		_lift_touch[i] = hold.clampf(0.0, 1.0)
		_lift_ih[i] = ih
		_lift_denom[i] = maxf(ih.dot(follow), 0.000001)
	var lift := Vector3.ZERO
	var touch := Vector3.ZERO
	var spent := joint.spent
	for sweep in HULL_SWEEPS:
		for i in n:
			var follow := _lift_follow[i]
			var depth := -(_heights[i] + follow.dot(lift))
			if depth <= 0.0:
				continue
			touch = touch.max(_lift_touch[i])
			if not settle:
				depth = minf(depth, maxf(-follow.dot(falls) - spent[i], 0.0))
				spent[i] += depth
			lift += _lift_ih[i] * (depth / _lift_denom[i])
	if settle:
		lift = lift.clampf(-HULL_PUSH_SPEED * STEP, HULL_PUSH_SPEED * STEP)
	for i in 3:
		if points[i] >= 0:
			_raise(points[i], lift[i], settle)
			_grip[points[i]] = maxf(_grip[points[i]], touch[i])
	# The stay stands straight off the joint and goes up with it.
	if joint.brace >= 0:
		_raise(joint.brace, lift.x, settle)


func _raise(point: int, by: float, settle: bool) -> void:
	_pos[point].y += by
	if settle:
		_prev[point].y += by
	else:
		_raised[point] += by


## The solid things the body could touch in this step.
func _look_about() -> void:
	_about.clear()
	if _ground.solids.is_empty():
		return
	var over := Rect2(_pos[0].x, _pos[0].z, 0.0, 0.0)
	for i in _solid:
		over = over.expand(Vector2(_pos[i].x, _pos[i].z))
	over = over.grow(_widest + 0.05)
	for k in _ground.solids.size():
		if over.intersects(_ground.solids[k]):
			_about.append(k)


## How deep a point with its girth is in a solid and by which side it leaves (0 to 3: -x, +x, -z,
## +z), or no depth when it is clear of it or closed in on every side. One whose middle is outside
## leaves by the side it is on: when that is closed, what closes it has the point, and any other
## side would throw it across the solid. `any_side` tells that depth all the same: such a point is in
## the solid as soon as it slips round the corner, and is to be eased out of it like the rest.
func _way_out(k: int, i: int, any_side := false) -> Vector2:
	var solid := _ground.solids[k]
	var at := _pos[i]
	var girth := _girth[i]
	var ways := Vector4(at.x - solid.position.x + girth, solid.end.x + girth - at.x,
		at.z - solid.position.y + girth, solid.end.y + girth - at.z)
	var best := Vector2(INF, 0.0)
	for side in 4:
		if ways[side] <= 0.0:
			return Vector2.ZERO
		if _ground.ways_out[k][side] == 1 and ways[side] < best.x:
			best = Vector2(ways[side], side)
	var outside := minf(minf(ways.x, ways.y), minf(ways.z, ways.w)) <= girth
	return Vector2.ZERO if best.x == INF or (outside and best.x > girth and not any_side) else best


func _solve_walls(eased: float) -> void:
	for k in _about:
		for i in _solid:
			var out := _way_out(k, i)
			var push := out.x - _wedged[k][i] * (1.0 - eased)
			if out.x <= 0.0 or push <= 0.0:
				continue
			var before := _pos[i]
			match int(out.y):
				0: _pos[i].x -= push
				1: _pos[i].x += push
				2: _pos[i].z -= push
				3: _pos[i].z += push
			_shoved += _pos[i] - before


## Friction and bounce of what touches the ground; what raised it beyond its fall is no speed.
func _touch_ground() -> void:
	var lost := pow(1.0 - GROUND_FRICTION, STEP * 60.0) - 1.0
	var bounce_from := -BOUNCE_MIN_SPEED * STEP
	for i in _pos.size():
		var here := _pos[i]
		var pushed := _raised[i] - maxf(-_fell[i], 0.0)
		if pushed > 0.0:
			_prev[i].y += clampf(here.y - _prev[i].y, 0.0, pushed)
		elif _raised[i] < 0.0:
			_prev[i].y += clampf(here.y - _prev[i].y, _raised[i], 0.0)
		if _grip[i] <= 0.0:
			continue
		var before := here - (here - _prev[i]) * (1.0 + lost * _grip[i])
		if _fell[i] < bounce_from:
			before.y = here.y + _fell[i] * BOUNCE
		_prev[i] = before


## Slows the body as the middle of its weight nears the end of its room, and stops it there. One
## of a flock also keeps to its own way (`_line`), or it would roll into the place of another; where
## a wall pushes it off that way, the way is as much wider, or it would be drawn into the wall.
func _hold_near() -> void:
	var at := Vector3.ZERO
	var going := Vector3.ZERO
	for i in _solid:
		at += _pos[i] * _mass[i]
		going += (_pos[i] - _prev[i]) * _mass[i]
	at = Vector3(at.x, 0.0, at.z) / _weight
	going = Vector3(going.x, 0.0, going.z) / _weight
	var back := _beyond(at, _room)
	var slower := _slowed(at, going, _room)
	if _line != Vector3.ZERO:
		var aside := at - _line * _line.dot(at)
		if _shoved.dot(aside) > 0.0:
			_aside = maxf(_aside, aside.length())
		var straying := going - _line * _line.dot(going)
		back += _beyond(aside, _aside)
		slower += _slowed(aside, straying, _aside)
	if back == Vector3.ZERO and slower == Vector3.ZERO:
		return
	for i in _pos.size():
		_pos[i] -= back
		_prev[i] += slower - back


## What `at` is beyond `room` by.
static func _beyond(at: Vector3, room: float) -> Vector3:
	return at - at.limit_length(room)


## What of `going` takes `at` toward the end of `room` faster than there is room left for.
static func _slowed(at: Vector3, going: Vector3, room: float) -> Vector3:
	var out := at.normalized()
	return out * maxf(out.dot(going) - maxf(room - at.length(), 0.0) * ROOM_RATE * STEP, 0.0)


## Takes `share` of this step's motion out of it.
func _still(share: float) -> void:
	if share <= 0.0:
		return
	for i in _pos.size():
		var velocity := (_pos[i] - _prev[i]) * (1.0 - share)
		_pos[i] = _pos[i].lerp(_from[i], share)
		_prev[i] = _pos[i] - velocity


## The rotation of a bone from its points, kept from step to step: an axis alone is followed by
## the shortest turn, so the mesh never flips about it.
func _update_basis(joint: Joint) -> void:
	if joint.tip < 0:
		if joint.parent >= 0:
			joint.basis = _joints[joint.parent].basis * joint.fit
		return
	var along := _pos[joint.tip] - _pos[joint.origin]
	if along.length() < MIN_SEGMENT:
		return
	if joint.side >= 0:
		var across := _pos[joint.side] - _pos[joint.origin]
		if along.cross(across).length_squared() > 1e-10:
			joint.basis = (_frame(along, across) * joint.fit).orthonormalized()
		return
	var way := along.normalized()
	var axis := joint.aim.cross(way)
	var sine := axis.length()
	var cosine := joint.aim.dot(way)
	# Quaternion(from, to) gives no turn at all for a small one, which would add up.
	if sine > 0.0000001 and cosine > -0.9999:
		joint.basis = (Basis(Quaternion(axis / sine, atan2(sine, cosine))) * joint.basis).orthonormalized()
		joint.aim = way


## Whatever is left in the ground raises the whole body, at no speed and no turn.
func _lift_out(eased: float) -> void:
	var dip := 0.0
	for joint in _joints:
		if joint.hull.is_empty() or _pos[joint.origin].y - _ground.highest >= joint.reach:
			continue
		var up := Vector3(joint.basis.x.y, joint.basis.y.y, joint.basis.z.y)
		for i in joint.hull.size():
			dip = minf(dip, _clearance(joint, i, up, eased))
	if dip < 0.0:
		for i in _pos.size():
			_pos[i].y -= dip
			_prev[i].y -= dip


func _settle(settled: float) -> void:
	var limit := lerpf(CALM_SPEED.x, CALM_SPEED.y, settled) * STEP
	for i in _pos.size():
		if _pos[i].distance_squared_to(_from[i]) > limit * limit:
			_calm = 0.0
			return
	_calm += STEP
	_resting = _calm >= lerpf(CALM_SECONDS.x, CALM_SECONDS.y, settled)


## The bones as the points have them now. Each keeps its own distance from its parent, so what
## the sticks have left open does not show as a stretched body.
func _pose() -> Pose:
	var pose := Pose.new()
	var placed: Array[Transform3D] = []
	for joint in _joints:
		var above := placed[joint.parent] if joint.parent >= 0 else Transform3D.IDENTITY
		# A mirrored bone's sign is no part of its turn.
		var mirror := Basis.from_scale(Vector3(-1.0 if joint.scale.x < 0.0 else 1.0,
			-1.0 if joint.scale.y < 0.0 else 1.0, -1.0 if joint.scale.z < 0.0 else 1.0))
		var into := above.basis.inverse() * _to_skeleton.basis
		var local := (into * joint.basis * mirror).orthonormalized()
		if local.determinant() < 0.0:
			local = local * Basis.FLIP_X
		var turn := _going_on(_turns[pose.turns.size()], local.get_rotation_quaternion())
		var place := above.affine_inverse() * (_to_skeleton * _pos[joint.origin])
		if joint.parent >= 0 and place.length_squared() > 1e-12:
			place = place.normalized() * joint.span
		pose.places.append(place)
		pose.turns.append(turn)
		placed.append(above * Transform3D(Basis(turn) * Basis.from_scale(joint.scale), place))
	_turns = pose.turns
	return pose
