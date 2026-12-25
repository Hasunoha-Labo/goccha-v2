extends RefCounted
## A trial (#265): a line of parts on the ground that goes where its head went. The snake and the ants
## of the list are such lines (`trails` and `file` in tools/art/wildlife). Nothing in the game uses this.
##
## Whoever moves the body says where its HEAD is and which way that goes, not where its middle is: the
## body lies behind, on ground the head has been over. What is kept of a body is that way, a point every
## STEP metres as long as the body is, by the distance gone and not by the frame; so a pause, a slowed
## world and any frame rate show the same, and what stands still stays where it lies.
##
## Each frame: go() or go_after(), then the motion of the file (AnimationPlayer.advance), then pose(),
## which puts the parts on the way. Of the motion it keeps what is not a part's place: how the head
## looks about, how an ant sways, how its feet are lifted.

## A point of the way is kept so often [m].
const STEP := 1.0 / 32.0
## A chain's head looks this much of the way from where its neck lies to where it goes, as in the file.
const LEVEL := 0.75
## How far a chain's head turns on its neck [rad], and how fast [rad/s].
const NECK := deg_to_rad(55.0)
const LOOKS := deg_to_rad(260.0)
## What is put down farther off than this was not walked to [m].
const LEAP := 0.6
## How much faster than its kind goes a body makes up for what it is behind, and how near is there [m].
const HURRY := 1.35
const THERE := 0.01
## A foot that comes down lower than this stands, until it is lifted twice as high [m]; in the air it makes up for where the ground had left it, in about so long [s].
const LIFTED := 0.0015
const MAKES_UP := 0.035

## Where whoever moves it has the head, on the ground, and which way it goes [rad].
var at := Vector3.ZERO
var heading := 0.0
## The way the head has gone since it was put down [m].
var gone := 0.0
## The tightest bend its head may go round [m].
var radius := 0.0
var way := PackedVector3Array()
## By how much the ground rises to the left there [m a metre].
var leans := PackedFloat32Array()
## Where the head itself is: beside `at` by its weave.
var head := Vector3.ZERO
var lean := 0.0

var _skeleton: Skeleton3D
var _height: Callable
var _root := -1
## A chain: its links from the head on, how long one is, and the bone that looks.
var _links := PackedInt32Array()
var _long := 0.0
var _neck := -1
var _look := 0.0
var _wave := 0.0
var _wide := 0.0
var _phase := 0.0
var _wide_at_first := 0.0
## A file: its animals, how far behind the head each is, and half of what it stands on, to face along.
var _parts := PackedInt32Array()
var _behind := PackedFloat32Array()
var _half := 0.0
var _feet: Array[Foot] = []
var _rise := 0.0
var _count := 0
## How far the head had gone at the newest point kept [m], and the ground there.
var _kept := 0.0
var _ground := 0.0
var _steep := 1.0
var _askew := 0.0


## A set of feet on one bone: it stands where it came down until the motion lifts it.
class Foot:
	extends RefCounted
	var bone := -1
	var part := 0
	## Where it is under its animal at rest [m].
	var low := 0.0
	var stands := false
	var place := Transform3D.IDENTITY
	## How far the ground had left it, as it was lifted, from where the motion has it.
	var left := Vector3.ZERO
	var askew := 0.0


## `row` is the body's row of the list, `height` gives the ground's height at a point.
func _init(node: Node3D, row: Dictionary, tightest: float, height: Callable) -> void:
	_skeleton = node.find_children("*", "Skeleton3D", true, false)[0]
	_height = height
	radius = tightest
	_root = _skeleton.find_bone(row.trunk[0]) if row.loose.is_empty() else 0
	var length := 0.0
	if row.loose.is_empty():
		for joint: String in row.trunk:
			_links.append(_skeleton.find_bone(joint))
		_long = _skeleton.get_bone_rest(_links[1]).origin.length()
		length = _long * _links.size()
		_rise = _skeleton.get_bone_global_rest(_root).origin.y
		_neck = _skeleton.find_bone("head")
		_wave = row.motions.move.stride_m
		var move: Animation = (node.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer).get_animation("move")
		var track := move.find_track(NodePath(str(move.track_get_path(0)).get_slice(":", 0) + ":" + str(row.trunk[0])), Animation.TYPE_POSITION_3D)
		for key in move.track_get_key_count(track):
			_wide = maxf(_wide, absf((move.track_get_key_value(track, key) as Vector3).x))
	else:
		for one: Dictionary in row.motions.move.contacts:
			var foot := Foot.new()
			foot.bone = _skeleton.find_bone(one.joint)
			foot.low = _skeleton.get_bone_rest(foot.bone).origin.y
			var part := _skeleton.get_bone_parent(foot.bone)
			if part not in _parts:
				_parts.append(part)
				_behind.append(_skeleton.get_bone_global_rest(_parts[0]).origin.z - _skeleton.get_bone_global_rest(part).origin.z)
			foot.part = _parts.find(part)
			_feet.append(foot)
		_rise = _skeleton.get_bone_global_rest(_parts[0]).origin.y
		_half = float(row.trunk_m[1]) / 4.0
		length = _behind[-1] + 2.0 * _half
	_count = ceili(length / STEP) + 3


## How far before the middle of the body, its origin, the point is that is driven [m].
func before() -> float:
	return _skeleton.get_bone_global_rest(_root if _parts.is_empty() else _parts[0]).origin.z


## Puts it down where it has no way behind it: as it lies in the pose shown now, for a chain, or straight.
func lay(to: Vector3, facing: float) -> void:
	at = to
	heading = facing
	gone = 0.0
	_kept = 0.0
	_steep = 1.0
	_ground = _height.call(to)
	way.clear()
	leans.clear()
	var turn := Basis(Vector3.UP, facing)
	if _links.is_empty():
		head = _on(to)
		lean = _leaning(to, turn.x)
		for i in range(1, _count):
			way.append(_on(to - turn.z * STEP * i))
			leans.append(_leaning(way[-1], turn.x))
		for foot in _feet:
			foot.stands = false
			foot.left = Vector3.ZERO
			foot.askew = 0.0
		return
	var spots := PackedVector3Array()
	for link in _links:
		spots.append(_skeleton.get_bone_global_pose(link).origin)
	var last := _skeleton.get_bone_global_pose(_links[-1])
	spots.append(last * Vector3(0, 0, -_long))
	# The weave goes on from where the neck lies in it, as wide as that is, and comes to its own.
	var slope := (spots[0].x - spots[1].x) / (spots[0].z - spots[1].z) * _wave / TAU
	_wide_at_first = Vector2(spots[0].x, slope).length()
	_phase = atan2(spots[0].x, slope)
	for i in spots.size():
		var spot := turn * Vector3(spots[i].x, 0.0, spots[i].z - spots[0].z) + to
		if i == 0:
			head = _on(spot)
			lean = _leaning(spot, turn.x)
		else:
			way.append(_on(spot))
			leans.append(_leaning(spot, turn.x))


## The head goes on to `to`, on a way without a corner. Gives how far that was [m]: `move` is to run as fast
## as that, for its feet stand on the ground.
func go(to: Vector3, facing: float) -> float:
	var far := Vector2(to.x - at.x, to.z - at.z).length()
	if way.is_empty() or far > LEAP:
		lay(to, facing)
		return 0.0
	if far < 1e-6:
		return 0.0
	while _kept + STEP <= gone + far:
		var next := _kept + STEP
		var part := (next - gone) / far
		way.insert(0, _head(at.lerp(to, part), lerp_angle(heading, facing, part), next))
		leans.insert(0, lean)
		_kept = next
		_ground = way[0].y - _rise * _steep
	if way.size() > _count:
		way.resize(_count)
		leans.resize(_count)
	gone += far
	at = to
	heading = facing
	head = _head(at, heading, gone)
	_askew = 0.0
	return far


## The same after one who turns as it likes, on the spot too: the head goes round no tighter than it
## may, hurries, and is behind meanwhile. `pace` is how fast that one goes, `speed` how fast the kind does.
func go_after(to: Vector3, facing: float, pace: float, speed: float, delta: float) -> float:
	if way.is_empty() or Vector2(to.x - at.x, to.z - at.z).length() > maxf(LEAP, 6.0 * radius):
		lay(to, facing)
		return 0.0
	var ahead := Vector3(sin(heading), 0.0, cos(heading))
	var off := (to - at) * Vector3(1, 0, 1)
	var goes := pace
	if off.length() > THERE:
		goes = clampf(pace + 4.0 * off.dot(ahead), 0.6 * pace, HURRY * speed)
	_askew = angle_difference(heading, facing)
	if goes < 1e-4:
		return 0.0
	# To where that one will soon be, or as it faces once it is with it.
	var aim := off + Vector3(sin(facing), 0.0, cos(facing)) * 0.7 * radius * minf(pace / speed, 1.0)
	var turn := angle_difference(heading, atan2(aim.x, aim.z)) if aim.length() > THERE else _askew
	if off.length() <= THERE:
		turn = _askew
	var most := goes * delta / radius
	var facing_now := heading + clampf(turn, -most, most)
	var middle := (heading + facing_now) / 2.0
	var askew := _askew
	var far := go(at + Vector3(sin(middle), 0.0, cos(middle)) * goes * delta, facing_now)
	_askew = askew
	return far


## How far the head is from where it was sent [rad], for one that turns on the spot: it looks there.
func look_to(facing: float) -> void:
	_askew = angle_difference(heading, facing)


func _on(spot: Vector3) -> Vector3:
	return Vector3(spot.x, float(_height.call(spot)) + _rise, spot.z)


## By how much the ground rises to the left of a point.
func _leaning(spot: Vector3, left: Vector3) -> float:
	return (float(_height.call(spot + left * STEP)) - float(_height.call(spot - left * STEP))) / (2.0 * STEP)


## The head on the ground, a point farther than the last kept: over a slope the body is as high square to it.
func _over(spot: Vector3, left: Vector3) -> Vector3:
	var ground: float = _height.call(spot)
	var far := Vector2(spot.x - way[0].x, spot.z - way[0].z).length()
	if far > 0.3 * STEP:
		_steep = Vector2(1.0, (ground - _ground) / far).length()
	lean = _leaning(spot, left)
	return Vector3(spot.x, ground + _rise * _steep, spot.z)


func _head(spot: Vector3, facing: float, far: float) -> Vector3:
	var left := Vector3(cos(facing), 0.0, -sin(facing))
	if _links.is_empty():
		return _over(spot, left)
	var wide := lerpf(_wide_at_first, _wide, smoothstep(0.0, _wave / 2.0, far))
	return _over(spot + left * wide * sin(TAU * far / _wave + _phase), left)


## Puts the parts on the way, over the motion shown now.
func pose(delta: float) -> void:
	if _links.is_empty():
		_pose_file(delta)
	else:
		_pose_chain(delta)


func _pose_chain(delta: float) -> void:
	var here := _skeleton.global_transform.affine_inverse()
	var from := here * head
	_skeleton.set_bone_pose_position(_root, from)
	# How the motion has the head look, against its neck.
	var said := _skeleton.get_bone_pose_rotation(_neck)
	var gaze := _yaw(said)
	var glance := gaze + LEVEL * _yaw(_skeleton.get_bone_pose_rotation(_root))
	var next := 0
	var start := from
	var end := here * way[0]
	var before_it := Quaternion.IDENTITY
	for i in _links.size():
		# The next point of the way that is one link off: past the points that are nearer, then between two.
		while end.distance_squared_to(from) < _long * _long:
			next += 1
			start = end
			end = here * way[next] if next < way.size() else start + (start - here * way[next - 2]) * 4.0
		var along := end - start
		var off := start - from
		var a := along.length_squared()
		var b := off.dot(along)
		var spot := start + along * ((-b + sqrt(maxf(b * b - a * (off.length_squared() - _long * _long), 0.0))) / a)
		var ahead := (from - spot).normalized()
		var turn := _faced(ahead, leans[mini(next, leans.size() - 1)]).get_rotation_quaternion()
		_skeleton.set_bone_pose_rotation(_links[i], before_it.inverse() * turn)
		before_it = turn
		if i == 0:
			var lies := angle_difference(heading - _skeleton.global_rotation.y, atan2(ahead.x, ahead.z))
			var wanted := clampf(glance + _askew - LEVEL * lies if absf(_askew) < 0.01 else _askew - lies + glance, -NECK, NECK)
			_look = move_toward(_look, wanted, LOOKS * delta) if delta > 0.0 else wanted
		from = spot
	_skeleton.set_bone_pose_rotation(_neck, Quaternion(Vector3.UP, _look - gaze) * said)


## Looking ahead, its left side as much higher as the ground is there.
static func _faced(ahead: Vector3, leaning: float) -> Basis:
	var side := Vector3.UP.cross(ahead).normalized() + Vector3.UP * leaning
	side = (side - ahead * side.dot(ahead)).normalized()
	return Basis(side, ahead.cross(side), ahead)


static func _yaw(turn: Quaternion) -> float:
	var ahead := turn * Vector3.BACK
	return atan2(ahead.x, ahead.z)


## The point of the way so far behind the head; before it, straight on.
func _along(far: float) -> Vector3:
	if far <= 0.0:
		return _on(at - Vector3(sin(heading), 0.0, cos(heading)) * far) if far < 0.0 else head
	var last := gone - _kept
	if far < last:
		return head.lerp(way[0], far / last)
	var part := (far - last) / STEP
	var i := int(part)
	return way[i].lerp(way[i + 1], part - i)


func _pose_file(delta: float) -> void:
	var here := (_skeleton.global_transform * _skeleton.get_bone_pose(0)).affine_inverse()
	var placed: Array[Transform3D] = []
	for i in _parts.size():
		var before := _along(_behind[i] - _half)
		var after := _along(_behind[i] + _half)
		var middle := _along(_behind[i])
		# On a crest it lies on that, in a dip on its ends.
		middle.y = maxf(middle.y, (before.y + after.y) / 2.0)
		var spot := Transform3D(_faced((before - after).normalized(), leans[mini(int(_behind[i] / STEP), leans.size() - 1)] if i > 0 else lean), middle)
		spot.basis = spot.basis * Basis(_skeleton.get_bone_pose_rotation(_parts[i]))
		placed.append(spot)
		_skeleton.set_bone_pose(_parts[i], here * spot)
	var stays := exp(-delta / MAKES_UP)
	for foot in _feet:
		var body := placed[foot.part]
		var under := _skeleton.get_bone_pose(foot.bone)
		var shown := body * under
		if under.origin.y - foot.low < (2.0 * LIFTED if foot.stands else LIFTED):
			if not foot.stands:
				foot.stands = true
				foot.place = _made_up(foot, shown)
				_set_down(foot)
			_skeleton.set_bone_pose(foot.bone, body.affine_inverse() * foot.place)
			continue
		if foot.stands:
			foot.stands = false
			foot.left = foot.place.origin - shown.origin
			foot.left.y = 0.0
			foot.askew = angle_difference(_yaw(shown.basis.get_rotation_quaternion()), _yaw(foot.place.basis.get_rotation_quaternion()))
		else:
			foot.left *= stays
			foot.askew *= stays
		_skeleton.set_bone_pose(foot.bone, body.affine_inverse() * _made_up(foot, shown))


## On the ground under it, lying as that does between its four corners, and over what stands out there.
func _set_down(foot: Foot) -> void:
	var turn := foot.place.basis
	var ahead := Vector3(turn.z.x, 0.0, turn.z.z).normalized() * _half
	var left := Vector3.UP.cross(ahead) * 0.7
	var spot := foot.place.origin
	var heights := PackedFloat32Array()
	for off: Vector3 in [ahead + left, ahead - left, -ahead + left, -ahead - left]:
		heights.append(_height.call(spot + off))
	var middle := (heights[0] + heights[1] + heights[2] + heights[3]) / 4.0
	var steep := (heights[0] + heights[1]) / 2.0 - middle
	var leaning := (heights[0] + heights[2]) / 2.0 - middle
	foot.place.basis = _faced((ahead + Vector3.UP * steep).normalized(), leaning / left.length())
	var over := maxf(absf(heights[0] - middle - steep - leaning), float(_height.call(spot)) - middle)
	foot.place.origin.y = middle + maxf(over, 0.0) + (_rise + foot.low) / foot.place.basis.y.y


static func _made_up(foot: Foot, shown: Transform3D) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, foot.askew) * shown.basis, shown.origin + foot.left)
