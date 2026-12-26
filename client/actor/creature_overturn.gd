extends RefCounted
## How a beetle dies: the blow squashes it onto its belly and throws it the way it was struck,
## rolling over its side. It comes down on its round back and rocks there while its legs beat the
## air, then they fold over its belly and it lies still. Every pose is a function of the seconds
## since the blow and of the blow's direction alone, so any frame rate and a replay show the same.
##
## Angles are in degrees about the axes of the body at rest: +Z ahead, +Y up. A leg's `fold` turns
## it at the hip from beside the back, outward, to under the belly; its `curl` does so at the knee.

const RigPose := preload("res://actor/rig_pose.gd")
const GRAVITY := 9.8
const SECONDS := 2.6
## Squashed until the first, thrown off the ground at the second [s].
const SQUASH := 0.07
const TOSS := 0.13
## How fast it leaves the ground [m/s], and how far over it has turned when its back meets it.
const TOSS_MPS := 1.8
const TIPPED := 14.0
const LANDS_AT := 148.0
## The rocking on its back: how often [Hz] and how quickly it dies away [1/s].
const ROCK_HZ := 1.55
const ROCK_DECAY := 2.7
const NOD_HZ := 2.1
const NOD_DECAY := 3.4
## It comes to lie a little to one side.
const LEAN := 7.0
## It rolls over a side, so the blow turns it that much of the way to where that side leads along
## it, and some more in any case; how quickly [1/s]; how far it is thrown [m]; and how far the end
## that was struck goes up first.
const TURNED := 0.55
const SPIN := 12.0
const SPIN_DECAY := 2.4
const THROWN := 0.2
const REARS := 16.0
## A blow this near its length [sine] rolls it to the side its id has it favour.
const HEAD_ON := 0.15
## The back is this far under the middle it turns about, which sets how far a rock rolls it [m].
const ROUND := 0.17
const KICK_HZ := 3.4
const KICK_ENDS := 1.75
const FOLD_BEGINS := 1.2

var landing_seconds := 0.0

## How far its nose comes to lie down [rad]: what stands out on its back keeps the round of it off level.
var _nose_down := 0.0
var _skeleton: Skeleton3D
var _to_node: Transform3D
var _body := -1
var _head := -1
## Per leg: its bones, the side it is on, and how far ahead it joins the body.
var _legs: Array[Dictionary] = []
## Per bone: the corners that can touch the ground, in the bone's own frame.
var _corners := {}
var _middle := Vector3.ZERO
var _favours := 1.0
## Of the blow at hand: its level direction, the side it rolls to and the angle it is turned by.
var _along := Vector3.FORWARD
var _side := 1.0
var _spin := 0.0
static var _measured := {}


func _init(rig: Node3D, skeleton: Skeleton3D, femurs: Array, id: int) -> void:
	_skeleton = skeleton
	_to_node = RigPose.transform_under(skeleton, rig)
	_favours = 1.0 if id % 2 == 0 else -1.0
	_body = skeleton.find_bone("body")
	_head = skeleton.find_bone("head")
	for femur_name: String in femurs:
		var femur := skeleton.find_bone(femur_name)
		var hip := _rest(femur).origin
		_legs.append({"femur": femur, "tibia": skeleton.get_bone_children(femur)[0], "side": signf(hip.x), "ahead": hip.z})
	var key := [RigPose.mesh_key(skeleton), _favours]
	if _measured.has(key):
		var c: Dictionary = _measured[key]
		_corners = c.corners
		_middle = c.middle
		landing_seconds = c.landing
		_nose_down = c.nose
		return
	_find_corners()
	var box := AABB(_rest(_body) * (_corners[_body] as PackedVector3Array)[0], Vector3.ZERO)
	for corner: Vector3 in _corners[_body]:
		box = box.expand(_rest(_body) * corner)
	_middle = box.get_center()
	landing_seconds = _back_down()
	_nose_down = _lying_still()
	_measured[key] = {"corners": _corners, "middle": _middle, "landing": landing_seconds, "nose": _nose_down}


func _rest(bone: int) -> Transform3D:
	return _to_node * _skeleton.get_bone_global_rest(bone)


## Of each bone's vertices, the convex outline of every slice across the body.
func _find_corners() -> void:
	var slices := {}
	for node: MeshInstance3D in _skeleton.find_children("*", "MeshInstance3D", false, false):
		for surface in node.mesh.get_surface_count():
			var arrays := node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := bones.size() / vertices.size()
			for i in vertices.size():
				for k in per:
					if weights[i * per + k] > 0.5:
						var bind := bones[i * per + k]
						var bone := node.skin.get_bind_bone(bind)
						if bone < 0:
							bone = _skeleton.find_bone(node.skin.get_bind_name(bind))
						var key := [bone, snappedf(vertices[i].z, 0.001)]
						if not slices.has(key):
							slices[key] = PackedVector2Array()
						slices[key].append(Vector2(vertices[i].x, vertices[i].y))
	for key: Array in slices:
		var into := _skeleton.get_bone_global_rest(key[0]).affine_inverse()
		if not _corners.has(key[0]):
			_corners[key[0]] = PackedVector3Array()
		for at: Vector2 in Geometry2D.convex_hull(slices[key]):
			_corners[key[0]].append(into * Vector3(at.x, at.y, key[1]))


## When the flight brings its back, turned as it lands, down to the ground.
func _back_down() -> float:
	var falls := _middle.y - _held_up(Basis(Vector3.BACK, -_side * deg_to_rad(LANDS_AT)))
	return TOSS + (TOSS_MPS + sqrt(TOSS_MPS ** 2 + 2.0 * GRAVITY * falls)) / GRAVITY


## A thing at rest has its middle as low as it can get.
func _lying_still() -> float:
	var best := 0.0
	var lowest := INF
	for degrees in range(-30, 31):
		var height := _held_up(Basis(Vector3.RIGHT, deg_to_rad(degrees)) * Basis(Vector3.BACK, -_side * deg_to_rad(180.0 + LEAN)))
		if height < lowest:
			lowest = height
			best = deg_to_rad(degrees)
	return best


## The height of the middle when the shell alone, turned like this, lies on the ground.
func _held_up(turn: Basis) -> float:
	var low := INF
	for corner: Vector3 in _corners[_body]:
		low = minf(low, (turn * (_rest(_body) * corner - _middle)).y)
	return -low


## Poses the whole body `seconds` after a blow that drove it along `push`, in the body's own frame.
func pose(seconds: float, push: Vector3) -> void:
	_along = Vector3(push.x, 0.0, push.z).normalized()
	_side = signf(_along.x) if absf(_along.x) > HEAD_ON else _favours
	_spin = TURNED * atan2(-_side * _along.z, absf(_along.x)) + _side * deg_to_rad(SPIN)
	_shape(seconds)
	var turn := _turn(seconds)
	var height := _support(turn)
	if seconds > TOSS and seconds < landing_seconds:
		height = maxf(height, _flight(seconds))
	var at := _middle + _slide(seconds)
	at.y = height
	var moved := Transform3D(turn, at) * Transform3D(Basis.IDENTITY, -_middle)
	_place(_body, _to_node.affine_inverse() * moved * _rest(_body))


## The height of the body's middle in free flight.
func _flight(seconds: float) -> float:
	var t := seconds - TOSS
	return _middle.y + TOSS_MPS * t - 0.5 * GRAVITY * t * t


## The height of the body's middle, turned like this, with its lowest corner on the ground.
func _support(turn: Basis) -> float:
	var body := _skeleton.get_bone_global_pose(_body).affine_inverse()
	var low := INF
	for bone: int in _corners:
		var under := _rest(_body) * body * _skeleton.get_bone_global_pose(bone)
		for corner: Vector3 in Transform3D(turn, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -_middle) * under * (_corners[bone] as PackedVector3Array):
			low = minf(low, corner.y)
	return -low


func _over(seconds: float) -> float:
	if seconds < TOSS:
		return TIPPED * (seconds / TOSS) ** 2
	var rate := (LANDS_AT - TIPPED) / (landing_seconds - TOSS)
	if seconds < landing_seconds:
		return TIPPED + rate * (seconds - TOSS)
	var t := seconds - landing_seconds
	var w := TAU * ROCK_HZ
	var short := LANDS_AT - 180.0 - LEAN
	var swing := (rate * 0.8 + ROCK_DECAY * short) / w
	return 180.0 + LEAN + exp(-ROCK_DECAY * t) * (short * cos(w * t) + swing * sin(w * t))


func _turn(seconds: float) -> Basis:
	var over := deg_to_rad(_over(seconds))
	var up := deg_to_rad(REARS) * _along.z * _bump(seconds, 0.03, 0.2, 0.5)
	if seconds > landing_seconds:
		var t := seconds - landing_seconds
		up += _nose_down * (1.0 - exp(-NOD_DECAY * t) * cos(TAU * NOD_HZ * t))
	return Basis(Vector3.UP, _turned(seconds)) * Basis(Vector3.RIGHT, up) * Basis(Vector3.BACK, -_side * over)


func _turned(seconds: float) -> float:
	return _spin * (1.0 - exp(-SPIN_DECAY * maxf(seconds - SQUASH, 0.0)))


## The blow carries it off its place, and rolling on its back to and fro.
func _slide(seconds: float) -> Vector3:
	var way := smoothstep(0.0, 1.0, (seconds - TOSS) / 0.42)
	var rocked := deg_to_rad(_over(seconds) - 180.0 - LEAN) * ROUND
	var rolling := smoothstep(LANDS_AT * 0.5, LANDS_AT, _over(seconds))
	return _along * THROWN * way + Basis(Vector3.UP, _turned(seconds)) * Vector3(_side * rocked * rolling, 0.0, 0.0)


## The head and the legs, whichever way the body is turned. A leg's joints are (fold, curl).
func _shape(seconds: float) -> void:
	# Relax the head slightly to the side it leans so the horn tip rests on the ground with the shell.
	var settled := smoothstep(FOLD_BEGINS, FOLD_BEGINS + 0.6, seconds)
	var droop := lerpf(30.0 * smoothstep(0.2, 0.75, seconds), 12.0, settled) - 24.0 * _bump(seconds, 0.0, 0.1, 0.4)
	var loll := -_side * 18.0 * settled
	_turn_bone(_head, Basis(Vector3.UP, deg_to_rad(loll)) * Basis(Vector3.RIGHT, deg_to_rad(droop)))
	var squashed := Vector2(-15.0, 0.0) * _bump(seconds, 0.0, SQUASH, TOSS) + Vector2(20.0, 0.0) * _bump(seconds, SQUASH, TOSS, TOSS + 0.12)
	# Fold the femurs under while keeping the tibias extended along the belly so they neither prop
	# the roll nor pierce the shell or head.
	var under := Vector2(160.0 * smoothstep(SQUASH, TOSS + 0.02, seconds), -85.0 * smoothstep(TOSS - 0.03, TOSS + 0.09, seconds))
	var over := Vector2(-18.0, -30.0) * smoothstep(TOSS, TOSS + 0.16, seconds)
	var upturned := smoothstep(0.42, 0.7, seconds)
	var kicking := _bump(seconds, 0.25, 0.55, KICK_ENDS)
	var twitch := Vector2(-10.0, -26.0) * _bump(seconds, 2.05, 2.13, 2.4)
	for i in _legs.size():
		var leg := _legs[i]
		# No two legs move together.
		var phase := fposmod(i * 0.618034, 1.0) * TAU
		var beat := TAU * KICK_HZ * seconds + phase
		var begins := FOLD_BEGINS + 0.35 * fposmod(i * 0.381966, 1.0)
		var folding := smoothstep(begins, begins + 0.6, seconds)
		var spread := Vector2(82.0 + 6.0 * sin(phase), -14.0)
		var folded := Vector2(72.0 + 5.0 * sin(phase), 58.0 + 8.0 * sin(phase + 1.0))
		var joints := squashed + (under if leg.side == _side else over).lerp(spread, upturned).lerp(folded, folding)
		joints += kicking * upturned * Vector2(20.0 * sin(beat), 26.0 * sin(beat + 1.9))
		if i % 3 == 1:
			joints += twitch
		var swing: float = 20.0 * kicking * cos(beat) - 20.0 * folding * leg.side * (leg.ahead - _middle.z)
		_turn_bone(leg.femur, Basis(Vector3.UP, deg_to_rad(swing)) * Basis(Vector3.BACK, deg_to_rad(-leg.side * joints.x)))
		_turn_bone(leg.tibia, Basis(Vector3.BACK, deg_to_rad(-leg.side * joints.y)))


## Turns a bone where it joins its parent, about the axes of the body at rest.
func _turn_bone(bone: int, by: Basis) -> void:
	var parent := _rest(_skeleton.get_bone_parent(bone)).basis.orthonormalized()
	_skeleton.set_bone_pose_rotation(bone, (parent.inverse() * by * _rest(bone).basis.orthonormalized()).get_rotation_quaternion())


func _place(bone: int, at: Transform3D) -> void:
	_skeleton.set_bone_pose_position(bone, at.origin)
	_skeleton.set_bone_pose_rotation(bone, at.basis.get_rotation_quaternion())


## 0 until `from`, 1 at `peak`, 0 again from `to`.
static func _bump(at: float, from: float, peak: float, to: float) -> float:
	return smoothstep(from, peak, at) * (1.0 - smoothstep(peak, to, at))
