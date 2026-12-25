extends RefCounted
## How a body keeps low: the stand, and the walk made for it. It sits deep over bent legs, one foot
## ahead and flat and the other behind on its toes, with a round back, its head up between the
## shoulders and its hands ahead of it. Walking, its weight goes over to the foot in front before the
## one behind leaves the ground, heel first.
##
## The walk goes by the steps of gait.gd, which places the feet where foot() has them, so that body,
## soles and footsteps are one motion at any speed. `stride` is how far it is in a pair of steps,
## in whole ones: the left foot bears most at a quarter, the right one at three quarters.
##
## Angles are in the body's own axes [degrees]: how far a part leans ahead, and turns to its left.
## Lengths are in metres, +X to the side of the hand that holds the weapon and +Z ahead.

const Rig := preload("res://actor/rig.gd")

## How long it takes to get down or up [s].
const GOES_DOWN := 0.32
## The hips, standing and walking: how high and how far ahead of where the body stands. A leg on its
## way ahead has no room under hips as low as a stand has them.
const HIPS := Vector2(0.103, -0.050)
const HIPS_WALK := Vector2(0.118, -0.050)
## The chest leans no further than the neck can hold the head up from.
const LEANS := {"pelvis": 26.0, "chest": 38.0, "head": 17.0, "cape_0": 38.0, "cape_1": 12.0}
## Standing: where each foot is, to its own side and ahead, how far its heel is off the ground and
## how far it points outwards.
const FEET := {-1.0: [0.075, 0.045, 0.0, 8.0], 1.0: [0.075, -0.160, 50.0, 20.0]}
## How far a knee points to its own side for each metre ahead.
const KNEES := 0.35
## The way of each upper arm in the axes of the chest, where the arm of a leaning body keeps its
## shoulder off the jaw, of each forearm, and of what the hand holds: off the breast of an armour.
const ARMS := {"l": [Vector3(-0.33, -1.0, 0.45), Vector3(-0.01, -0.31, 0.95)],
		"r": [Vector3(0.30, -1.0, 0.48), Vector3(0.30, -0.43, 0.80)]}
const HELD := Vector3(-0.04, 0.06, 1.0)

## A knee bends at most this far, and the toes come up against the shin at most so far [degrees].
const KNEE := 152.0
const TOES := 47.0

## Standing its hips are turned to the foot behind [degrees]; it breathes, and looks about now and
## then [s, degrees].
const STANDS_TURNED := -10.0
const BREATH := Vector2(3.4, 1.4)
const LOOKS := Vector2(7.3, 7.0)

## Walking: how far the hips go over to the foot that bears, how far they wait behind and go ahead of
## an even pace as the weight goes from one foot to the other, how far they turn with the one in
## front, how far the shoulders turn against them, and how far the arms go with that.
const OVER := 0.026
const GOES := 0.008
const HIPS_TURN := 14.0
const CHEST_TURN := -4.0
const ARMS_GO := 4.0
## The middle of a foot's way under the body, to its side and ahead.
const TREADS := Vector2(0.071, -0.079)
## The longest way a foot goes back under the body while it bears, and for how much of a step it
## bears at least and at most. Over one, both feet bear for the rest, as they do as fast as the world
## has anybody go low.
const BEARS_FOR := 0.329
const BEARS := Vector2(0.7, 1.4)
## How far the toes are up as a foot comes down, how far the heel is once the body is over it, for an
## ankle does not bend as far as such a leg would have it, and how far as it leaves.
const COMES := 14.0
const BENEATH := 25.0
const LEAVES := 69.0
## In parts of a step: until when it rolls down, between when its heel comes up, and for how long
## before it leaves it rolls on over its toes. The last is for how much of its way ahead they hang.
const ROLLS := 0.2
const RISES := Vector2(0.21, 0.54)
const PARTS := 0.84
const HANGS := Vector2(0.30, 0.72)
const CLEARS := 0.02


## The step at a speed [m, m/s]: the slower, the shorter and the fewer. As fast as anybody goes low,
## it is one on each beat of 105 a minute, as the owner would have it (#120).
static func step_length(speed: float) -> float:
	return minf(0.137 + 0.286 * speed, 0.42)


static func bears(step: float) -> float:
	return clampf(BEARS_FOR / step, BEARS.x, BEARS.y)


## Poses the whole body, over whatever pose it is in: walking at `stride`, or standing where that is
## NAN. Its legs stand; a walk places them anew.
static func put(rig: Rig, legs: Array, stride: float, seconds: float, armed: bool) -> void:
	var sk := rig.skeleton
	var walks := not is_nan(stride)
	var over := sin(TAU * stride) if walks else 0.0
	var ahead := cos(TAU * stride) if walks else 0.0
	var breath := 0.0 if walks else BREATH.y * sin(TAU * seconds / BREATH.x)
	var look := 0.0 if walks else LOOKS.y * pow(sin(TAU * seconds / LOOKS.x), 3.0)
	var hips: int = rig.bone_index.pelvis
	# The body dwells over each foot.
	var side := -OVER * over * (1.4 - 0.4 * over * over)
	var goes := GOES * sin(2.0 * TAU * stride) if walks else 0.0
	var at := HIPS_WALK if walks else HIPS
	sk.set_bone_global_pose(hips, Transform3D(_turn(LEANS.pelvis, HIPS_TURN * ahead if walks else STANDS_TURNED) * sk.get_bone_global_rest(hips).basis,
			Vector3(side, at.x + rig.extra_leg_height(), at.y + goes)))
	var chest := CHEST_TURN * ahead
	var trunk := _turn(LEANS.chest - breath, chest)
	_lay(rig, "chest", trunk)
	_lay(rig, "head", _turn(LEANS.head, look))
	_lay(rig, "cape_0", _turn(LEANS.cape_0 - breath, chest))
	_lay(rig, "cape_1", _turn(LEANS.cape_1 + 3.0 * absf(ahead), chest))
	for arm: String in ARMS:
		var swings := _turn(ARMS_GO * ahead * (1.0 if arm == "l" else -1.0), 0.0)
		var upper := "arm_%s_up" % arm
		var lower := "arm_%s_lo" % arm
		var hand := "hand_" + arm
		var over_arm := _toward(trunk * (_rest(rig, lower) - _rest(rig, upper)), trunk * swings * (ARMS[arm][0] as Vector3)) * trunk
		_lay(rig, upper, over_arm)
		var fore := _toward(over_arm * (_rest(rig, hand) - _rest(rig, lower)), _turn(0.0, chest) * swings * (ARMS[arm][1] as Vector3)) * over_arm
		_lay(rig, lower, fore)
		if arm == "r" and armed:
			var held: Vector3 = rig.meta.socket_transform(rig.meta.socket("weapon")).basis.y
			fore = _toward(fore * sk.get_bone_global_rest(rig.bone_index[hand]).basis * held, HELD) * fore
		_lay(rig, hand, fore)
	for leg: RefCounted in legs:
		var target: Transform3D = leg.target
		leg.target = _stands(leg.ankle_rest)
		leg.solve(sk, knee_way(leg.ankle_rest))
		leg.target = target


static func knee_way(rest: Transform3D) -> Vector3:
	return Vector3(KNEES * signf(rest.origin.x), 0.0, 1.0)


## The middle of its way under the body of a foot that is at `rest` as the body is built.
static func tread(rest: Transform3D) -> Transform3D:
	return Transform3D(rest.basis, Vector3(TREADS.x * signf(rest.origin.x), rest.origin.y, TREADS.y))


## Where a foot is `t` steps after it came down, which bears for `support` of them and is up until the
## second is over, with the body going in `direction`.
static func foot(rest: Transform3D, t: float, step: float, support: float, direction: Vector3) -> Transform3D:
	var out := tread(rest)
	var half := step * support * 0.5
	var pitch := 0.0
	var z := half - step * t
	var lift := 0.0
	if t <= support:
		pitch = BENEATH * smoothstep(RISES.x, RISES.y, t) - COMES * (1.0 - smoothstep(0.0, ROLLS, t))
		pitch += (LEAVES - BENEATH) * smoothstep(support - PARTS, support, t)
	else:
		var up := 2.0 - support
		var u := (t - support) / up
		pitch = LEAVES * (1.0 - smoothstep(HANGS.x, HANGS.y, u)) - COMES * smoothstep(HANGS.y, 1.0, u)
		# It leaves the ground and meets it again already on its way back.
		var by := -step * up
		z = lerpf(-half, half, u * u * (3.0 - 2.0 * u)) + by * (u * pow(1.0 - u, 5.0) - (1.0 - u) * pow(u, 5.0))
		lift = CLEARS * pow(sin(PI * u), 1.1)
	return _rolled(out, deg_to_rad(pitch), direction * z + Vector3.UP * lift)


## Gives legs that a turn or a halt has folded further than legs go the room they need: the heel comes
## up over the toes, and the hips rise. `share` is how much of it is done.
static func spare(rig: Rig, legs: Array, share: float) -> void:
	var sk := rig.skeleton
	var hips: int = rig.bone_index.pelvis
	for go in 4:
		var rises := 0.0
		for leg: RefCounted in legs:
			leg.target = sk.get_bone_global_pose(leg.foot)
			var over := toes_up(sk, leg) - TOES
			if over > 0.0:
				var axes: Basis = leg.target.basis * leg.ankle_rest.basis.inverse()
				var toes: Vector3 = axes * Vector3(0.0, -1.0, 2.5) * leg.ankle_rest.origin.y
				var heel := Basis(axes.x.normalized(), deg_to_rad(over) * share)
				leg.target = Transform3D(heel * leg.target.basis, leg.target.origin + toes - heel * toes)
			var a: float = leg.upper.length()
			var b: float = leg.lower.length()
			var gap: Vector3 = sk.get_bone_global_pose(leg.thigh).origin - leg.target.origin
			var least := a * a + b * b + 2.0 * a * b * cos(deg_to_rad(KNEE)) - gap.x * gap.x - gap.z * gap.z
			rises = maxf(rises, (sqrt(maxf(least, 0.0)) - gap.y) * share)
		var body := sk.get_bone_global_pose(hips)
		body.origin.y += rises
		sk.set_bone_global_pose(hips, body)
		for leg: RefCounted in legs:
			leg.reach_to(sk, leg.target, 1.0)


## How far the toes of a leg are up against its shin [degrees].
static func toes_up(sk: Skeleton3D, leg: RefCounted) -> float:
	var shin: Basis = sk.get_bone_global_pose(leg.shin).basis * leg.knee_rest.basis.inverse()
	var foot: Basis = sk.get_bone_global_pose(leg.foot).basis * leg.ankle_rest.basis.inverse()
	return rad_to_deg(asin(clampf((shin.orthonormalized().inverse() * foot.orthonormalized() * Vector3.BACK).y, -1.0, 1.0)))


static func _stands(rest: Transform3D) -> Transform3D:
	var side := signf(rest.origin.x)
	var row: Array = FEET[side]
	var out := _rolled(Transform3D(rest.basis, Vector3(0.0, rest.origin.y, 0.0)), deg_to_rad(row[2]), Vector3.ZERO)
	var points := Basis(Vector3.UP, deg_to_rad(row[3]) * side)
	return Transform3D(points * out.basis, points * out.origin + Vector3(side * row[0], 0.0, row[1]))


## A foot rolled over its toes, or back over its heel where `pitch` is less than none, and carried `by`.
static func _rolled(flat: Transform3D, pitch: float, by: Vector3) -> Transform3D:
	var high := flat.origin.y
	var edge := high * (2.5 if pitch > 0.0 else -1.5)
	flat.origin += by + Vector3(0.0, edge * sin(pitch) + high * (cos(pitch) - 1.0) + 0.0005, edge * (1.0 - cos(pitch)) + high * sin(pitch))
	flat.basis = Basis(Vector3.RIGHT, pitch) * flat.basis
	return flat


static func _turn(leans: float, turns: float) -> Basis:
	return Basis(Vector3.UP, deg_to_rad(turns)) * Basis(Vector3.RIGHT, deg_to_rad(leans))


static func _toward(from: Vector3, to: Vector3) -> Basis:
	return Basis(Quaternion(from.normalized(), to.normalized()))


static func _rest(rig: Rig, bone: String) -> Vector3:
	return rig.skeleton.get_bone_global_rest(rig.bone_index[bone]).origin


## Turns a bone from how it is at rest, about the joint it hangs from.
static func _lay(rig: Rig, bone: String, turned: Basis) -> void:
	var i: int = rig.bone_index[bone]
	var sk := rig.skeleton
	var over := sk.get_bone_global_pose(sk.get_bone_parent(i))
	sk.set_bone_global_pose(i, Transform3D(turned * sk.get_bone_global_rest(i).basis, over * sk.get_bone_rest(i).origin))
