extends RefCounted
## How both hands hold a thing at rest (standing, walking, running, hurt), from its properties: grip spread,
## length, heft and whether it is top-heavy. one_hold_test.gd holds it to the joints' ranges.

const AttackPose := preload("res://actor/attack_pose.gd")
const CombatGear := preload("res://actor/combat_gear.gd")
const Crouch := preload("res://actor/crouch.gd")
const HandHold := preload("res://actor/hand_hold.gd")
const Heft := preload("res://actor/weapon_heft.gd")
const LegReach := preload("res://actor/leg_reach.gd")
const Rig := preload("res://actor/rig.gd")
const RigPose := preload("res://actor/rig_pose.gd")

const ARMS := [["arm_l_up", "arm_l_lo", "hand_l"], ["arm_r_up", "arm_r_lo", "hand_r"]]
## An arm stretches to so much of its length (attack_pose.gd STRETCH).
const STRETCH := 0.985
## The left fist goes no nearer to the butt than this, and stays within these spreads [m].
const FIST := 0.08594
const APART := Vector2(9.0 / 128.0, 22.0 / 128.0)
## Natural forearm-to-haft slant limits, matching attack_pose.gd.
const ASLANT := 30.0 * PI / 180.0
const ASLANT_BACK := 12.0 * PI / 180.0
const IN_LINE := 75.0 * PI / 180.0
const ACROSS := 95.0 * PI / 180.0
## Hinge alignment thresholds; an elbow is a pure hinge so the upper arm aligns to its bend plane.
const BENT := Vector2(5.0 * PI / 180.0, 20.0 * PI / 180.0)
const UPPER_ARM := Vector2(-PI, PI)
## Natural elbow pole directions (in rig space, rotated with the chest stance).
const ELBOW_R := Vector3(0.50, -0.85, -0.20)
const ELBOW_L := Vector3(-0.60, -0.70, -0.35)
## Forward shoulder protraction when bringing both hands together in front of the chest [m]:
## this rig has no collarbone bones (tools/art/joints/plans.py), matching Idle_TwoHand's reach.
const PROTRACT := Vector2(0.036, 0.028)
## How far behind the right fist the butt goes, which leaves room for armour on the chest [m].
const BUTT := 0.045
const PASSES := 32
## How the chest and what is held give way to the steps, with no load at all and with the most there is. The
## chest turns against the hips by so much [rad]; what is held sinks by so much at the hands as a foot takes
## the weight [m], and its end dips by so much more [rad].
const COUNTERS := Vector2(0.115, 0.075)
const COUNTER_LATE := 0.16
const TILTS := 0.035
const SINKS := Vector2(0.014, 0.009)
const DIPS := 0.070
## How long the arms take to bring it along; its end takes longer [s].
const TAKES := Vector2(0.03, 0.10)
const END_TAKES := 1.5
## The hips turn below what is held: the hands go up by so much, out of their way [m], and hold it so much
## more level [rad]. Any further ahead both arms would be straight, with nothing left to give way.
const OVER_HIPS := 0.05
const LEVELS := 6.0 * PI / 180.0
## A body that keeps low has it low as well: the right hand is so far from between the shoulders, the butt so
## far behind that hand, for the back leans over it [m].
const LOW_HAND := Vector3(0.085, -0.12, 0.185)
const LOW_BUTT := 0.083
## That hand is no lower than this over the ground, standing [m]. A step lifts it with the whole body, and what is
## held with it as it lies: its end does not go after each jolt.
const LOW_HIGH := 0.125
## Both shoulders hang by so much, clear of the head that is down between them [m].
const DROPS := 0.014
## It lies level there, or hangs by up to so much [rad], as low as leaves so much room below what stands out
## furthest from it [m].
const HANGS := 10.0 * PI / 180.0
const CLEAR := 0.03
## A forearm that goes ahead and down has the edge look ahead more than down: so much of its breadth goes down.
const EDGE_DOWN := 0.5
## The head keeps so much of the turning and tilting that it has with empty hands.
const HEAD_KEEPS := 0.5


## The steps the body above the hips goes along with: where it is in its stride, eased where the feet
## start, stop or change pace, so that nothing jumps with them.
class Steps:
	const FADES := 0.24
	const EASES := 0.10
	## The hips pitch no faster than this as it walks or runs straight on, only where it whirls round [rad/s].
	const PITCHES := 120.0 * PI / 180.0
	## 0 standing or turning on the spot, 1 walking or running.
	var share := 0.0
	## Of the stride, 0 with the hips turned as far to +X as they go [rad].
	var angle := 0.0
	## Strides [rad/s].
	var rate := 0.0
	var _fade := 0.0
	## How fast the body above the hips follows them, up to 1 for at once, and where it is.
	var _follows := 1.0
	var _hips: Variant = null
	var _pitch: Variant = null
	var _seconds := 0.0

	func clear() -> void:
		share = 0.0
		_fade = 0.0
		_hips = null
		_pitch = null

	## Whether the feet `step`, and `much` how far the hips swing with them as in a walk [0 to 1]: from half of
	## it on the body goes along in full. `legs` is the angle they are at and `paced` how fast it goes.
	func advance(delta: float, step: bool, much: float, legs: float, paced: float) -> void:
		_seconds = delta
		var go := step and much > 0.0
		var ease := 1.0 - exp(-delta / EASES)
		_follows = ease if step else move_toward(_follows, 1.0, delta / FADES)
		if go:
			if _fade <= 0.0:
				rate = paced
				angle = legs
			else:
				# Feet that hurry or begin anew are caught up with.
				rate = lerpf(rate, paced, ease)
				angle += rate * delta
				angle += angle_difference(angle, legs) * ease
		else:
			# Runs out with the legs.
			rate *= 1.0 - ease
			angle += rate * delta
		_fade = move_toward(_fade, minf(much * 2.0, 1.0) if step else 0.0, delta / FADES)
		share = smoothstep(0.0, 1.0, _fade)

	## How the hips are turned for the body above them, once a frame: it does not go with the jerk of a first
	## step, and has caught up with them once it stands.
	func hips(turn: Basis) -> Basis:
		_hips = turn if _hips == null else (_hips as Basis).slerp(turn, _follows).orthonormalized()
		return _hips

	## How far the hips pitch for the body above them, once a frame: not with the jerks of whirling round.
	func pitch(to: float) -> float:
		_pitch = to if _pitch == null else move_toward(_pitch, to, PITCHES * _seconds)
		return _pitch

	## What follows `times` a stride and takes `late` seconds to be brought along: as much of it as is left, and later.
	func follow(times: float, late: float, from := 0.0) -> float:
		var lag := rate * times * late
		return share * cos(times * (angle - from) - atan(lag)) / sqrt(1.0 + lag * lag)


## Poses the arms, the chest and the head round what is held in both hands, by `weight` (0 to 1) over the pose
## of the clip and gait. What one hand holds goes where that hand does (hand_hold.gd).
##
## Two-handed ready guard derived from the weapon's heft, length, top-heaviness and grip spread.
## Held up to the side of the weapon hand in front of the chest, turned as far forward as its butt
## leaves room for armour: there both wrists are near straight. The left arm is nearly stretched,
## since these arms are short beside the depth of the chest.
##
## With the body `low` (0 to 1) the same guard comes down: chest and head stay as crouch.gd has them, and what
## is held lies level beside the knees, over the ground.
##
## Over `steps` the chest leaves the hips to the legs and turns a little against them, the head stays on
## the way ahead, and what is held follows the chest late: the harder it is to swing, the later and the less.
## `hold` carries the per-part posture weights (uniform for steady poses, lagged while changing posture).
static func apply(rig: Rig, gear: CombatGear, weight := 1.0, steps: Steps = null, hold: Crouch.Hold = null) -> void:
	if weight <= 0.0 or not gear.is_in_both_hands():
		return
	var w := hold if hold != null else Crouch.Hold.uniform(0.0)
	var low := clampf(w.chest, 0.0, 1.0)
	var arm_low := clampf(w.arm, 0.0, 1.0)
	var neck_low := clampf(w.head, 0.0, 1.0)
	var hold_dip := w.dip
	var free_hips := w.free
	var sk := rig.skeleton
	var idx := rig.bone_index
	var into := RigPose.transform_under(sk, rig)
	var out := into.affine_inverse()
	var heft: Heft = gear.heft()
	var much := heft.heft()
	var long_f := clampf((heft.above - 0.5) / 0.5, 0.0, 1.0)
	var top := 1.0 if heft.is_top_heavy() else 0.0

	var arm_bones: Array[int] = []
	var saved_rot: Array[Quaternion] = []
	for side in 2:
		for bone_name: String in ARMS[side]:
			var b: int = idx[bone_name]
			rig.pose.remember_pre_layer(b)
			arm_bones.append(b)
			saved_rot.append(sk.get_bone_pose_rotation(b))

	# Athletic forward guard stance relative to the pelvis: keeps breathing and walk bob alive while
	# carrying the hands and weapon with the chest during walks and runs.
	var guard := clampf(0.55 * much + 0.30 * long_f + 0.15 * top, 0.0, 1.0)
	var stance_yaw := deg_to_rad(lerpf(4.0, 8.0, guard))
	var stance_pitch := deg_to_rad(lerpf(6.0, 10.0, guard))
	var guard_basis := (Basis(Vector3.UP, stance_yaw) * Basis(Vector3.RIGHT, stance_pitch)).orthonormalized()
	var pelvis_turn := (into.basis * sk.get_bone_global_pose(idx.pelvis).basis * sk.get_bone_global_rest(idx.pelvis).basis.inverse() * into.basis.inverse()).orthonormalized()
	var chest_now := (into.basis * sk.get_bone_global_pose(idx.chest).basis * sk.get_bone_global_rest(idx.chest).basis.inverse() * into.basis.inverse()).orthonormalized()
	var head_now := (into.basis * sk.get_bone_global_pose(idx.head).basis * sk.get_bone_global_rest(idx.head).basis.inverse() * into.basis.inverse()).orthonormalized()
	var going := steps.share if steps != null else 0.0
	var pitch := -asin(clampf((pelvis_turn * Vector3.BACK).y, -1.0, 1.0))
	if steps != null:
		pitch = steps.pitch(pitch)
		pelvis_turn = steps.hips(pelvis_turn)
	var carried := pelvis_turn
	var chest_sways := Basis.IDENTITY
	var counter := -lerpf(COUNTERS.x, COUNTERS.y, much)
	if going > 0.0:
		carried = pelvis_turn.slerp(Basis(Vector3.RIGHT, pitch), going).orthonormalized()
		chest_sways = Basis.from_euler(Vector3(0.0, counter * steps.follow(1.0, 0.0, COUNTER_LATE), TILTS * steps.follow(1.0, 0.0, 0.5 * PI)))
	var free := clampf(free_hips, 0.0, 1.0) * (1.0 - going) * smoothstep(0.0, 0.08, absf(pitch))
	var chest_base := carried.slerp(chest_now, free)
	var chest_goal := (chest_sways * chest_base * guard_basis).orthonormalized()
	var chest_target := chest_now.slerp(chest_goal, 0.85 * weight * (1.0 - low)).orthonormalized()
	var head_base := pelvis_turn.slerp(head_now, free)
	var head_goal := (head_base * Basis(Vector3.UP, stance_yaw * 0.15) * Basis(Vector3.RIGHT, stance_pitch * 0.25)).orthonormalized()
	var head_ahead := head_now * Vector3.BACK
	var head_level := Basis(Vector3.RIGHT, -asin(clampf(head_ahead.y, -1.0, 1.0)))
	head_goal = head_goal.slerp(head_level, going)
	var head_target := head_now.slerp(head_goal, lerpf(0.85, 1.0 - HEAD_KEEPS, going) * weight * (1.0 - neck_low)).orthonormalized()
	for bone_pair: Array in [["chest", chest_target], ["head", head_target]]:
		var b: int = idx[bone_pair[0]]
		rig.pose.remember_pre_layer(b)
		var b_basis: Basis = out.basis * (bone_pair[1] as Basis) * into.basis * sk.get_bone_global_rest(b).basis
		sk.set_bone_global_pose(b, Transform3D(b_basis.orthonormalized(), sk.get_bone_global_pose(b).origin))

	_shift_shoulders(rig, PROTRACT * weight, DROPS * arm_low * weight)

	var middle := into * ((sk.get_bone_global_pose(idx.arm_l_up).origin + sk.get_bone_global_pose(idx.arm_r_up).origin) * 0.5)
	var el := deg_to_rad(lerpf(35.0, 41.0, guard)) - LEVELS * going
	var az := acos(clampf(BUTT / (maxf(heft.below, 0.01) * cos(el)), 0.0, 1.0))
	var chest_delta := (chest_target * guard_basis.inverse()).orthonormalized()
	var hands_turn := chest_delta
	var end_turn := chest_delta
	var sinks := 0.0
	if going > 0.0:
		var late := lerpf(TAKES.x, TAKES.y, much)
		hands_turn = chest_delta.slerp(Basis(Vector3.UP, counter * steps.follow(1.0, late, COUNTER_LATE)) * carried, going)
		end_turn = chest_delta.slerp(Basis.from_euler(Vector3(DIPS * steps.follow(2.0, late * END_TAKES), counter * steps.follow(1.0, late * END_TAKES, COUNTER_LATE), 0.0)) * carried, going)
		sinks = lerpf(SINKS.x, SINKS.y, much) * steps.follow(2.0, late)
	var points := (end_turn * Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))).normalized()
	var grip := middle + hands_turn * Vector3(lerpf(0.135, 0.150, long_f), lerpf(0.005, 0.020, long_f), 0.175) + Vector3.UP * (OVER_HIPS * going - sinks)

	if arm_low > 0.0:
		var sways := counter * steps.follow(1.0, lerpf(TAKES.x, TAKES.y, much) * END_TAKES, COUNTER_LATE) if going > 0.0 else 0.0
		var hand := middle + LOW_HAND - Vector3.UP * (sinks + hold_dip)
		hand.y = maxf(hand.y, CLEAR + heft.breadth * 0.5 * EDGE_DOWN)
		var hangs := asin(clampf((CLEAR + _end_breadth(gear) * EDGE_DOWN - LOW_HIGH) / maxf(heft.above, 0.01), -sin(HANGS), 0.0))
		var round := acos(clampf(LOW_BUTT / (maxf(heft.below, 0.01) * cos(hangs)), 0.0, 1.0)) + sways
		points = points.slerp(Vector3(sin(round) * cos(hangs), sin(hangs), cos(round) * cos(hangs)), arm_low).normalized()
		grip = grip.lerp(hand, arm_low)

	var lowest_apart := maxf(heft.below - FIST, APART.x)
	var want_apart := clampf(gear.default_apart(), APART.x, minf(APART.y, lowest_apart))
	var left_sh := _shoulder(rig, 0, into)
	var right_sh := _shoulder(rig, 1, into)
	var reach_l := _reaches(rig, 0)
	var reach_r := _reaches(rig, 1)
	grip = _within_reach(left_sh, right_sh, reach_l, reach_r, grip, points, want_apart, lowest_apart)
	var stance_q := chest_target.get_rotation_quaternion()
	_reach(rig, 1, out * grip, out.basis * (stance_q * ELBOW_R).normalized())
	_hold_hand(rig, gear, 1, points, into, false, arm_low)

	var apart := _along(left_sh, reach_l, grip, points, want_apart, lowest_apart)
	gear.apart = apart
	_reach(rig, 0, out * (grip - points * apart), out.basis * (stance_q * ELBOW_L).normalized())
	_hold_hand(rig, gear, 0, points, into, true, arm_low)

	if weight < 0.999:
		for i in arm_bones.size():
			var b := arm_bones[i]
			sk.set_bone_pose_rotation(b, saved_rot[i].slerp(sk.get_bone_pose_rotation(b), weight).normalized())
		if arm_low > 0.0:
			_off_the_ground(sk, idx.hand_r, gear, into)


## Lets both shoulders of a body on its way between its low stand and a blow hang: the arms are up beside the head
## there, before it is up from between them or as it comes back down.
static func hang_shoulders(rig: Rig, low: float) -> void:
	_shift_shoulders(rig, Vector2.ZERO, DROPS * 4.0 * low * (1.0 - low))


## Moves the shoulders `ahead` [left, right] and `down` in the chest's frame, for collarbones that are not there [m].
static func _shift_shoulders(rig: Rig, ahead: Vector2, down: float) -> void:
	var sk := rig.skeleton
	var chest: int = rig.bone_index.chest
	var out := RigPose.transform_under(sk, rig).affine_inverse().basis
	var turn := sk.get_bone_global_rest(chest).basis.inverse() * out
	for side in 2:
		var bone: int = rig.bone_index[ARMS[side][0]]
		var shift := (turn * Vector3.BACK).normalized() * ahead[side] - (turn * Vector3.UP).normalized() * down
		sk.set_bone_pose_position(bone, sk.get_bone_pose_position(bone) + shift)


## Turns the hand of a body that is still taking hold down low, if either end of what it holds would go into the ground.
static func _off_the_ground(sk: Skeleton3D, hand: int, gear: CombatGear, into: Transform3D) -> void:
	var pose := into * sk.get_bone_global_pose(hand)
	var held := pose * gear.in_hand()
	var points := held.basis.y.normalized()
	var axis := points.cross(Vector3.UP)
	var least := (CLEAR - held.origin.y) / maxf(gear.heft().above, 0.01)
	for part in gear.parts:
		for end: Vector3 in [part.start, part.stop]:
			least = maxf(least, (CLEAR + absf(end.x) - held.origin.y) / maxf(end.y - gear.grip().y, 0.01))
	var most := maxf((held.origin.y - CLEAR) / maxf(gear.heft().below, 0.01), least)
	var to := clampf(points.y, least, most)
	if is_equal_approx(to, points.y) or axis.length() < 0.001:
		return
	pose.basis = Basis(axis.normalized(), asin(clampf(to, -1.0, 1.0)) - asin(clampf(points.y, -1.0, 1.0))) * pose.basis
	sk.set_bone_global_pose(hand, into.affine_inverse() * pose)


## How far what strikes of it stands out from its haft [m].
static func _end_breadth(gear: CombatGear) -> float:
	var out := 0.0
	for part in gear.parts:
		out = maxf(out, maxf(absf(part.start.x), absf(part.stop.x)))
	return out


static func _hold_hand(rig: Rig, gear: CombatGear, side: int, points: Vector3, into: Transform3D, allow_slant: bool, low: float) -> void:
	var sk := rig.skeleton
	var idx := rig.bone_index
	var names: Array = ARMS[side]
	var bones := PackedInt32Array([idx[names[0]], idx[names[1]], idx[names[2]]])
	_on_its_hinge(rig, bones, -1.0, UPPER_ARM if side == 1 else Vector2(-UPPER_ARM.y, -UPPER_ARM.x), into)
	var hand := bones[2]
	var forearm := into.basis * (sk.get_bone_global_pose(hand).origin - sk.get_bone_global_pose(bones[1]).origin)
	var bent := forearm.angle_to(points)
	var aslant := 0.0
	if allow_slant or bent < IN_LINE - deg_to_rad(5.0) or bent > ACROSS + deg_to_rad(13.0):
		aslant = clampf(IN_LINE - bent, 0.0, ASLANT) - clampf(bent - ACROSS, 0.0, ASLANT_BACK)
	var fist := HandHold.fist_basis(forearm, points, 0.0, aslant)
	var own := gear.hand().frame()
	sk.set_bone_global_pose(hand, Transform3D((into.basis.inverse() * fist * own.inverse()).orthonormalized(), sk.get_bone_global_pose(hand).origin))
	AttackPose.share_twist(sk, bones, side, low)
	if side == 1:
		if absf(aslant) > 0.0001:
			var fingers := HandHold.fingers_for(forearm, points)
			var weapon := Basis(fingers, points, fingers.cross(points))
			gear.lies = (fist.inverse() * weapon).get_rotation_quaternion()
		else:
			gear.lies = Quaternion.IDENTITY


static func _on_its_hinge(rig: Rig, limb: PackedInt32Array, folds: float, most: Vector2, into: Transform3D) -> void:
	var sk := rig.skeleton
	var b0 := limb[0]
	var b1 := limb[1]
	var b2 := limb[2]
	var p0 := sk.get_bone_global_pose(b0)
	var p1 := sk.get_bone_global_pose(b1)
	var p2 := sk.get_bone_global_pose(b2)
	var along: Vector3 = (into * p1.origin - into * p0.origin).normalized()
	var on: Vector3 = (into * p2.origin - into * p1.origin).normalized()
	var weight := smoothstep(BENT.x, BENT.y, along.angle_to(on))
	if weight <= 0.0:
		return
	var r0 := sk.get_bone_global_rest(b0)
	var r1 := sk.get_bone_global_rest(b1)
	var r2 := sk.get_bone_global_rest(b2)
	var into_inv := into.basis.inverse()
	var t0 := into.basis * p0.basis * r0.basis.inverse() * into_inv
	var t1 := into.basis * p1.basis * r1.basis.inverse() * into_inv
	var sideways := (t0 * Vector3.RIGHT).slide(along).normalized()
	var by := clampf(sideways.signed_angle_to(along.cross(on) * folds, along), most.x, most.y) * weight
	var upper := Basis(along, by) * t0
	var rest: Vector3 = into.basis * (r2.origin - r1.origin)
	var lower := Basis(Quaternion((upper * rest).normalized(), on)) * upper
	lower = Basis(t1.get_rotation_quaternion().slerp(lower.get_rotation_quaternion(), weight))
	lower = Basis(Quaternion((lower * rest).normalized(), on)) * lower
	sk.set_bone_global_pose(b0, Transform3D(into_inv * upper * into.basis * r0.basis, p0.origin))
	sk.set_bone_global_pose(b1, Transform3D(into_inv * lower * into.basis * r1.basis, p1.origin))
	sk.set_bone_global_pose(b2, p2)


static func _shoulder(rig: Rig, side: int, into: Transform3D) -> Vector3:
	return into * rig.skeleton.get_bone_global_pose(rig.bone_index[ARMS[side][0]]).origin


static func _reaches(rig: Rig, side: int) -> float:
	var sk := rig.skeleton
	var idx := rig.bone_index
	var elbow := sk.get_bone_global_rest(idx[ARMS[side][1]]).origin
	return (elbow.distance_to(sk.get_bone_global_rest(idx[ARMS[side][0]]).origin)
			+ elbow.distance_to(sk.get_bone_global_rest(idx[ARMS[side][2]]).origin)) * STRETCH


static func _within_reach(left: Vector3, right: Vector3, reach_l: float, reach_r: float, grip: Vector3, along: Vector3, apart: float, lowest_apart: float) -> Vector3:
	for _attempt in PASSES:
		var was := grip
		if apart > 0.0:
			var other := along * _along(left, reach_l, grip, along, apart, lowest_apart)
			grip = left + (grip - other - left).limit_length(reach_l) + other
		grip = right + (grip - right).limit_length(reach_r)
		if grip.distance_squared_to(was) < 1e-10:
			break
	return grip


static func _along(left: Vector3, reach_l: float, grip: Vector3, along: Vector3, apart: float, lowest_apart: float) -> float:
	var from := left - grip
	var down := -from.dot(along)
	var off := (from + along * down).length()
	var room := sqrt(maxf(reach_l * reach_l - off * off, 0.0))
	return clampf(clampf(apart, down - room, down + room), APART.x, maxf(lowest_apart, APART.x))


static func _reach(rig: Rig, side: int, hand: Vector3, side_way: Vector3) -> void:
	var sk := rig.skeleton
	var idx := rig.bone_index
	var names: Array = ARMS[side]
	var b0: int = idx[names[0]]
	var b1: int = idx[names[1]]
	var b2: int = idx[names[2]]
	var from := sk.get_bone_global_pose(b0).origin
	var elbow := sk.get_bone_global_pose(b1).origin
	var upper := from.distance_to(elbow)
	var lower := elbow.distance_to(sk.get_bone_global_pose(b2).origin)
	var way := hand - from
	var span := clampf(way.length(), absf(upper - lower) + 0.002, upper + lower - 0.0005)
	way = way.normalized()
	var on := (upper * upper + span * span - lower * lower) / (2.0 * span)
	var bent := way * on + side_way.slide(way).normalized() * sqrt(maxf(upper * upper - on * on, 0.0))
	LegReach.turn(sk, b0, elbow - from, bent)
	elbow = sk.get_bone_global_pose(b1).origin
	LegReach.turn(sk, b1, sk.get_bone_global_pose(b2).origin - elbow, from + way * span - elbow)
