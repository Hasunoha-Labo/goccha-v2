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

## How long the posture takes, how long trailing parts lag, the finish floor once `low` arrives,
## and how long a mid-change reversal takes to turn [s, /s, s].
const GOES_DOWN := 0.32
const TRAIL_TIME := 0.048
const SETTLE_FLOOR := 0.55
const REVERSE_TIME := 0.12
## Longest step a crouched walk ever takes, even while slowing down from a run [m].
const MAX_STEP := 0.29
## Standing posture-change foot step intervals along the one clock (0 upright .. 1 low).
const FOOT_L_SPAN := Vector2(0.0, 0.24)
const FOOT_R_SPAN := Vector2(0.24, 0.92)
## Knee-catch dip below the low stand on going down, and rise settle [m].
const CATCH_DIP := 0.009
const RISE_SETTLE := 0.0025
## Forward weight shift over the front foot when pushing up from low [m, degrees].
const RISE_SHIFT_Z := 0.020
const RISE_LEAN_DEG := 3.8
const RISE_HEAD_DEG := 2.4
## Floor clearance kept for a one-handed weapon's bounds while standing or changing posture [m].
const WEAPON_CLEAR := 0.002
## Toe-roll pivot from the ankle, in ankle heights.
const TOES_PIVOT := Vector3(0.0, -1.0, 2.5)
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
const HELD := Vector3(-0.04, -0.05, 1.0)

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


## One posture clock (`low`, 0 upright .. 1 low), its lagging settle (`trail`), and direction (`way`).
class Change:
	var low := 0.0
	var trail := 0.0
	var way := -1.0

	func reset(crouched: bool) -> void:
		low = 1.0 if crouched else 0.0
		trail = low
		way = 1.0 if crouched else -1.0

	## Starts the clock from the posture and lag last drawn when another state interrupts it.
	func sync(low_shown: float, trail_shown: float) -> void:
		low = clampf(low_shown, 0.0, 1.0)
		trail = clampf(trail_shown, 0.0, 1.0)

	func step(crouched: bool, delta: float) -> void:
		if delta <= 0.0:
			return
		var want := 1.0 if crouched else 0.0
		var dir := 1.0 if crouched else -1.0
		if settled_upright() and crouched:
			way = 1.0
		elif settled_low() and not crouched:
			way = -1.0
		else:
			way = move_toward(way, dir, delta / REVERSE_TIME)
		low = move_toward(low, want, delta / GOES_DOWN)
		var step_trail := absf(low - trail) * (1.0 - exp(-delta / TRAIL_TIME))
		if is_equal_approx(low, want):
			step_trail = maxf(step_trail, delta * SETTLE_FLOOR)
		trail = move_toward(trail, low, step_trail)

	func settled_upright() -> bool:
		return low <= 0.0 and trail <= 0.0

	func settled_low() -> bool:
		return low >= 1.0 and trail >= 1.0


## Per-part weights handed to RestHold; blended across clip transitions just like `_shown_low`.
class Hold:
	var chest := 0.0
	var arm := 0.0
	var head := 0.0
	var dip := 0.0
	var free := 0.0

	static func uniform(low: float) -> Hold:
		var out := Hold.new()
		out.chest = low
		out.arm = low
		out.head = low
		return out

	static func from_sample(s: Dictionary) -> Hold:
		var out := Hold.new()
		out.chest = float(s.chest)
		out.arm = float(s.arm)
		out.head = float(s.head)
		out.dip = float(s.hold_dip)
		out.free = float(s.free_hips)
		return out

	func blend(to: Hold, alpha: float) -> Hold:
		var out := Hold.new()
		out.chest = lerpf(chest, to.chest, alpha)
		out.arm = lerpf(arm, to.arm, alpha)
		out.head = lerpf(head, to.head, alpha)
		out.dip = lerpf(dip, to.dip, alpha)
		out.free = lerpf(free, to.free, alpha)
		return out


## The step at a speed [m, m/s]: the slower, the shorter and the fewer. As fast as anybody goes low,
## it is one on each beat of 105 a minute, as the owner would have it (#120).
static func step_length(speed: float) -> float:
	return minf(0.137 + 0.286 * speed, MAX_STEP)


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


## Share of spare() for leg `index` during a standing posture change at `u`: planted legs keep `u`,
## while a foot lifted for its step fades smoothly to 0 so handovers with gait.gd never step.
static func spare_share(index: int, u: float) -> float:
	var span := FOOT_L_SPAN if index == 0 else FOOT_R_SPAN
	var lifted := smoothstep(span.x, span.x + 0.06, u) * (1.0 - smoothstep(span.y - 0.06, span.y, u))
	return u * (1.0 - lifted)


static func spare_shares(count: int, u: float) -> Array[float]:
	var shares: Array[float] = []
	for i in count:
		shares.append(spare_share(i, u))
	return shares


## Gives legs that a turn or a halt has folded further than legs go the room they need: the heel comes
## up over the toes, and the hips rise. `shares` gives how much of it is done for each leg.
static func spare(rig: Rig, legs: Array, shares: Array[float]) -> void:
	var sk := rig.skeleton
	var hips: int = rig.bone_index.pelvis
	for go in 4:
		var rises := 0.0
		var active: Array = []
		for i in legs.size():
			var w := shares[i]
			if w <= 0.0:
				continue
			var leg: RefCounted = legs[i]
			active.append(leg)
			leg.target = sk.get_bone_global_pose(leg.foot)
			var over := toes_up(sk, leg) - TOES
			if over > 0.0:
				var axes: Basis = leg.target.basis * leg.ankle_rest.basis.inverse()
				var toes: Vector3 = axes * TOES_PIVOT * leg.ankle_rest.origin.y
				var heel := Basis(axes.x.normalized(), deg_to_rad(over) * w)
				leg.target = Transform3D(heel * leg.target.basis, leg.target.origin + toes - heel * toes)
			var a: float = leg.upper.length()
			var b: float = leg.lower.length()
			var gap: Vector3 = sk.get_bone_global_pose(leg.thigh).origin - leg.target.origin
			var least := a * a + b * b + 2.0 * a * b * cos(deg_to_rad(KNEE)) - gap.x * gap.x - gap.z * gap.z
			rises = maxf(rises, (sqrt(maxf(least, 0.0)) - gap.y) * w)
		if active.is_empty():
			return
		var body := sk.get_bone_global_pose(hips)
		body.origin.y += rises
		sk.set_bone_global_pose(hips, body)
		for leg: RefCounted in active:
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


## Per-part weights and dynamic offsets over `change`. A finite `override_low` evaluates a static
## pose without standing settle impulses (used when a blow rises independently of the crouch toggle).
static func sample(change: Change, heft: float, override_low := NAN) -> Dictionary:
	var live := is_nan(override_low)
	var u := change.low if live else clampf(override_low, 0.0, 1.0)
	var s := change.trail if live else u
	var d := 0.5 + 0.5 * change.way if live else 0.5
	var p := 1.0 - u
	var q := 1.0 - s
	var h := clampf(heft, 0.0, 1.0)

	# Down (0 -> 1): hips fall first, chest leans after, head stays level longest, arms lag by heft.
	var vh := clampf(u / 0.86, 0.0, 1.0)
	var hips_y_d := vh * vh * (2.35 - 1.35 * vh)
	var hips_z_d := smoothstep(0.05, 0.88, u)
	var hips_r_d := smoothstep(0.06, 0.88, u)
	var chest_d := smoothstep(0.08, 0.94, 0.42 * u + 0.58 * s)
	var head_d := smoothstep(0.18, 0.96, s)
	var arm_d := smoothstep(lerpf(0.12, 0.22, h), 0.96, lerpf(0.28, 0.0, h) * u + lerpf(0.72, 1.0, h) * s)
	var cape_0_d := chest_d
	var cape_1_d := smoothstep(0.16, 0.97, s)

	# Up (1 -> 0): weight shifts over the front foot first, hips rise, chest straightens, head last.
	var hips_z_u := 1.0 - smoothstep(0.0, 0.54, p)
	var hips_y_u := 1.0 - smoothstep(0.14, 0.86, p)
	var hips_r_u := 1.0 - smoothstep(0.12, 0.86, p)
	var chest_u := 1.0 - smoothstep(0.26, 0.95, 0.45 * p + 0.55 * q)
	var head_u := 1.0 - smoothstep(0.22, 0.96, q)
	var arm_u := 1.0 - smoothstep(lerpf(0.20, 0.30, h), 0.96, lerpf(0.30, 0.0, h) * p + lerpf(0.70, 1.0, h) * q)
	var cape_0_u := 1.0 - smoothstep(0.28, 0.97, 0.35 * p + 0.65 * q)
	var cape_1_u := 1.0 - smoothstep(0.32, 0.98, q)

	# Settle and weight-shift pulses; all vanish at rest and fade through a reversal.
	var down_vel := clampf((u - s) / 0.17, 0.0, 1.15) if live else 0.0
	var up_vel := clampf((s - u) / 0.17, 0.0, 1.15) if live else 0.0
	var down_catch := smoothstep(0.58, 0.98, u) * down_vel
	var up_settle := smoothstep(0.62, 1.0, p) * up_vel
	var shift_pulse := (sin(PI * smoothstep(0.0, 0.58, p)) * smoothstep(0.0, 0.14, p)) if live else 0.0

	var pelvis_dy := d * (-CATCH_DIP * down_catch) + (1.0 - d) * (RISE_SETTLE * up_settle)
	var pelvis_dz := (1.0 - d) * RISE_SHIFT_Z * shift_pulse
	var chest_deg := d * (1.8 * down_catch) + (1.0 - d) * (RISE_LEAN_DEG * shift_pulse - 1.2 * up_settle)
	var head_deg := (1.0 - d) * (RISE_HEAD_DEG * shift_pulse)
	var cape_deg := d * (6.0 * down_vel * sin(PI * clampf(u, 0.0, 1.0)))
	var arm_trail := -d * (5.5 + 7.5 * h) * down_vel * sin(PI * clampf(u, 0.0, 1.0))
	arm_trail += (1.0 - d) * (4.0 + 6.0 * h) * up_vel * smoothstep(0.22, 0.58, p) * sin(PI * clampf(p, 0.0, 1.0))
	var hold_dip := d * (0.004 + 0.005 * h) * down_catch
	var free_hips := (smoothstep(0.0, 0.20, maxf(u, s)) * (1.0 - smoothstep(0.82, 1.0, minf(u, s)))) if live else 0.0

	return {
		"u": u,
		"hips_y": lerpf(hips_y_u, hips_y_d, d),
		"hips_z": lerpf(hips_z_u, hips_z_d, d),
		"hips_r": lerpf(hips_r_u, hips_r_d, d),
		"chest": lerpf(chest_u, chest_d, d),
		"head": lerpf(head_u, head_d, d),
		"arm": lerpf(arm_u, arm_d, d),
		"cape_0": lerpf(cape_0_u, cape_0_d, d),
		"cape_1": lerpf(cape_1_u, cape_1_d, d),
		"pelvis_dy": pelvis_dy,
		"pelvis_dz": pelvis_dz,
		"chest_deg": chest_deg,
		"head_deg": head_deg,
		"cape_deg": cape_deg,
		"arm_deg": arm_trail,
		"hold_dip": hold_dip,
		"free_hips": free_hips,
	}


## Captures global bone poses and local positions of the skeleton as posed.
static func snapshot_pose(rig: Rig) -> Dictionary:
	var sk := rig.skeleton
	var count := sk.get_bone_count()
	var global: Array[Transform3D] = []
	var local_pos := PackedVector3Array()
	local_pos.resize(count)
	for i in count:
		global.append(sk.get_bone_global_pose(i))
		local_pos[i] = sk.get_bone_pose_position(i)
	return {"global": global, "local_pos": local_pos}


## Poses `rig` between `up_pose` and `low_pose` by `s` (from sample()), lifting and setting each
## foot without floor penetration or bearing slide.
static func between(rig: Rig, legs: Array, up_pose: Dictionary, low_pose: Dictionary, s: Dictionary, reach: float) -> void:
	var sk := rig.skeleton
	var idx := rig.bone_index
	var up_g: Array = up_pose.global
	var lo_g: Array = low_pose.global
	var up_p: PackedVector3Array = up_pose.local_pos
	var lo_p: PackedVector3Array = low_pose.local_pos

	var pel: int = idx.pelvis
	var pel_up: Transform3D = up_g[pel]
	var pel_lo: Transform3D = lo_g[pel]
	var wy: float = s.hips_y
	var wz: float = s.hips_z
	var wr: float = s.hips_r
	var pel_origin := Vector3(
		lerpf(pel_up.origin.x, pel_lo.origin.x, wz),
		lerpf(pel_up.origin.y, pel_lo.origin.y, wy) + float(s.pelvis_dy),
		lerpf(pel_up.origin.z, pel_lo.origin.z, wz) + float(s.pelvis_dz),
	)
	var pel_basis := pel_up.basis.orthonormalized().slerp(pel_lo.basis.orthonormalized(), wr)
	sk.set_bone_global_pose(pel, Transform3D(pel_basis, pel_origin))

	_blend_bone(sk, idx.chest, up_g, lo_g, up_p, lo_p, float(s.chest), Basis(Vector3.RIGHT, deg_to_rad(float(s.chest_deg))))
	_blend_bone(sk, idx.head, up_g, lo_g, up_p, lo_p, float(s.head), Basis(Vector3.RIGHT, deg_to_rad(float(s.head_deg))))
	var cape_extra := Basis(Vector3.RIGHT, deg_to_rad(float(s.cape_deg)))
	_blend_bone(sk, idx.cape_0, up_g, lo_g, up_p, lo_p, float(s.cape_0), cape_extra)
	_blend_bone(sk, idx.cape_1, up_g, lo_g, up_p, lo_p, float(s.cape_1), cape_extra)
	var arm_extra := Basis(Vector3.RIGHT, deg_to_rad(float(s.arm_deg)))
	var w_arm: float = s.arm
	for side: String in ["l", "r"]:
		_blend_bone(sk, idx["arm_%s_up" % side], up_g, lo_g, up_p, lo_p, w_arm, arm_extra)
		_blend_bone(sk, idx["arm_%s_lo" % side], up_g, lo_g, up_p, lo_p, w_arm, arm_extra)
		_blend_bone(sk, idx["hand_%s" % side], up_g, lo_g, up_p, lo_p, w_arm, arm_extra)

	var u: float = s.u
	var spans: Array[Vector2] = [FOOT_L_SPAN, FOOT_R_SPAN]
	var targets: Array[Transform3D] = []
	var drop := 0.0
	for i in legs.size():
		var leg: RefCounted = legs[i]
		var ft := _step_foot(leg, up_g[leg.foot] as Transform3D, lo_g[leg.foot] as Transform3D, spans[i], u)
		targets.append(ft)
		var hip := sk.get_bone_global_pose(leg.thigh).origin
		var gap := hip - ft.origin
		var planar := Vector2(gap.x, gap.z).length()
		if planar < reach * 0.995:
			drop = maxf(drop, gap.y - sqrt(maxf(0.0, reach * reach * 0.99 - planar * planar)))
	if drop > 0.0:
		pel_origin.y -= drop
		sk.set_bone_global_pose(pel, Transform3D(pel_basis, pel_origin))
	for i in legs.size():
		var leg: RefCounted = legs[i]
		var saved: Transform3D = leg.target
		leg.target = targets[i]
		leg.solve(sk, Vector3.BACK.lerp(knee_way(leg.ankle_rest), wy))
		leg.target = saved
	if u > 0.0:
		spare(rig, legs, spare_shares(legs.size(), u))


static func _blend_bone(sk: Skeleton3D, i: int, up_g: Array, lo_g: Array, up_p: PackedVector3Array, lo_p: PackedVector3Array, w: float, extra: Basis) -> void:
	var parent := sk.get_bone_parent(i)
	var over := sk.get_bone_global_pose(parent) if parent >= 0 else Transform3D.IDENTITY
	var local_pos := up_p[i].lerp(lo_p[i], w)
	var up_b := (up_g[i] as Transform3D).basis.orthonormalized()
	var lo_b := (lo_g[i] as Transform3D).basis.orthonormalized()
	sk.set_bone_global_pose(i, Transform3D((extra * up_b.slerp(lo_b, w)).orthonormalized(), over * local_pos))


static func _step_foot(leg: RefCounted, up_ft: Transform3D, lo_ft: Transform3D, span: Vector2, u: float) -> Transform3D:
	if u <= span.x:
		return up_ft
	if u >= span.y:
		return lo_ft
	var share := clampf(inverse_lerp(span.x, span.y, u), 0.0, 1.0)
	# Lift off before horizontal travel begins and finish travel before touchdown.
	var t := smoothstep(0.06, 0.94, share)
	var roll := smoothstep(0.08, 0.85, share)
	var ankle := Transform3D(
		up_ft.basis.orthonormalized().slerp(lo_ft.basis.orthonormalized(), roll),
		up_ft.origin.lerp(lo_ft.origin, t)
	)
	var travel := Vector2(lo_ft.origin.x - up_ft.origin.x, lo_ft.origin.z - up_ft.origin.z).length()
	var lift := clampf(travel * 0.14, 0.006, 0.012)
	var sole := lerpf(maxf(leg.floor_height(up_ft), 0.0), maxf(leg.floor_height(lo_ft), 0.0), t)
	sole += lift * pow(sin(PI * share), 1.4)
	ankle.origin.y += sole - leg.floor_height(ankle)
	return ankle


## Lifts the right shoulder just enough to keep a one-handed weapon's bounds off the floor.
static func keep_weapon_clear(rig: Rig, gear: RefCounted) -> void:
	if gear.weapon() == null or gear.is_in_both_hands():
		return
	var held: RefCounted = gear.held()
	if held == null:
		return
	var sk := rig.skeleton
	var idx := rig.bone_index
	var hand: int = held.bone
	var shoulder: int = idx.arm_r_up
	var place: Transform3D = held.place
	var box: AABB = held.box
	for _pass in 2:
		var xf := sk.get_bone_global_pose(hand) * place
		var low_pt := Vector3(0.0, INF, 0.0)
		for ci in 8:
			var pt := xf * box.get_endpoint(ci)
			if pt.y < low_pt.y:
				low_pt = pt
		if low_pt.y >= WEAPON_CLEAR:
			return
		var pivot := sk.get_bone_global_pose(shoulder).origin
		var reach_v := low_pt - pivot
		var r_len := reach_v.length()
		if r_len < 0.01:
			return
		var need := WEAPON_CLEAR - low_pt.y
		var cur_y := reach_v.y
		var angle := asin(clampf((cur_y + need) / r_len, -1.0, 1.0)) - asin(clampf(cur_y / r_len, -1.0, 1.0))
		var axis := reach_v.cross(Vector3.UP)
		if axis.length_squared() < 1e-8:
			return
		var rot := Basis(axis.normalized(), angle)
		var sh_pose := sk.get_bone_global_pose(shoulder)
		sk.set_bone_global_pose(shoulder, Transform3D((rot * sh_pose.basis).orthonormalized(), sh_pose.origin))


## Turns a bone from how it is at rest, about the joint it hangs from.
static func _lay(rig: Rig, bone: String, turned: Basis) -> void:
	var i: int = rig.bone_index[bone]
	var sk := rig.skeleton
	var over := sk.get_bone_global_pose(sk.get_bone_parent(i))
	sk.set_bone_global_pose(i, Transform3D(turned * sk.get_bone_global_rest(i).basis, over * sk.get_bone_rest(i).origin))
