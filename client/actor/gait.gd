extends RefCounted
## Procedural legs for the run: the whole body plays the clip once per step at a
## fixed time, while the feet are placed by IK to the step length that the
## ground speed calls for, and a planted foot holds its spot on the floor.
## Stopping lifts each foot and sets it down at the idle stance.
## Ported from v1 src/view/voxel_gait.gd @ ba6af630 (collapse handling dropped).
## 合成人型の移動。全身は一歩ごとに一定の時間で再生し、足の送りだけを歩幅に合わせる。
## 接地中は床上の目標を保持する。脚長を超える踏み替えでは拘束を解く。

const Rig := preload("res://actor/rig.gd")
const RigPose := preload("res://actor/rig_pose.gd")
const Crouch := preload("res://actor/crouch.gd")

const TRANSFER_TIME := 0.25
## 引き継ぎで腰を脚に合わせ終える時間の割合。腰の回転の惰性もここで止まる。
const CARRY_END := 0.68
## 待機へ移るときは、止まった足を床で引きずらず、一歩ずつ持ち上げて待機の位置へ置き直す [秒]。
## 上体のクロスフェードもこの長さに合わせ、足と一緒に収める。
const STEP_TIME := 0.32
const FIRST_STEP := Vector2(0.0, 0.17)
const SECOND_STEP := Vector2(0.14, STEP_TIME)
const MAX_TWIST := 0.6
## How much faster than the body a foot that is up goes low, as the body turns.
const SWINGS := 5.0
## A foot that stands off its way as a low body turns: how near to the middle of the body it may be,
## and how far ahead of its way its heel does not come up any more [m].
const CROSSES := 0.025
const FLATTER := 0.08
const MAX_DIP := 0.012
const FLATTEN_TIME := 0.06
## 減速するときに、歩幅と姿勢を決める速度を実際の速度へ寄せる時定数 [秒]。止まる前の端数の tick で
## 速度が段差で落ちても、姿勢は段差なく変わる。加速はすぐ追う（旋回の踏み替えを遅らせない）。
## 位相も同じ歩幅で進めるので、接地中の足は速度が変わる間も地面と同じ速さで後ろへ送られる。
const PACE_TIME := 0.1
## A sole drawn higher than the second is off the ground, and comes down once it is as low as the
## first [m].
const TOUCHES := Vector2(0.002, 0.005)
## For a body that is carried. What it turns over one step at most [rad], the fewest and the most
## steps it takes while it goes or turns [1/s], and how far it turns over a foot that bears before that
## foot turns with it where it stands [rad].
const TURN_STEP := 1.1
const SLOWEST := 3.0
const QUICKEST := 7.5
const OVER_FOOT := 1.0
## How fast the steps go at most while the body leaves a foot behind that still bears [1/s].
const LIFTS := 20.0
## How fast it has to turn for its feet to step [rad/s].
const TURNS := 0.05
## How fast the steps take up how it goes [m/s²] and turns [rad/s²]. One that turns back would else
## make a foot jump that is about to come down.
const TAKES_UP := Vector2(15.0, 250.0)
const ACTIVITY_GAITS := ["Walk_Relaxed", "Sneak_Move", "Flee_Run"]
const IDLE_CLIPS := ["Idle_Ready", "Sneak_Idle"]
const LEFT_CONTACT_PHASE := 2.0 / 30.0


class Leg:
	var thigh: int
	var shin: int
	var foot: int
	var hip_rest: Transform3D
	var knee_rest: Transform3D
	var ankle_rest: Transform3D
	var upper: Vector3
	var lower: Vector3
	var last: Transform3D
	var anchor: Transform3D
	## Where it stood as a walk began.
	var began: Transform3D
	var planted := false
	## How far a foot that keeps low has come to stand off its way under the body.
	var strays := Transform3D.IDENTITY
	## Whether it was low at any time as this foot last bore: what it strays then goes as the foot goes ahead.
	var bore_low := false
	## Whether it steps as in a low walk, which does not change under a foot that bears.
	var low := false
	## Whether a turn has left it behind where it should be, which it makes up for after the turn as well.
	var behind := false
	var target: Transform3D
	var start_hip: Basis
	var start_knee: Quaternion
	var start_ankle: Transform3D
	var home: Transform3D
	var lifted := false
	## For a body that is carried: where the foot was drawn last in the world, and what a lifted one still
	## has to make up of where it left from.
	var held: Transform3D
	var lag := Vector3.ZERO
	var lag_turn := 0.0
	var swinging := false
	## Progress through the current swing (0 at lift-off, 1 at touchdown / while planted).
	var swing_t := 1.0
	## How many steps it still bears for.
	var bears := 0.0
	## World ground height locked when this foot planted, lift-off ground height, smoothed swing
	## landing ground height, and current ground height.
	var plant_y := NAN
	var lift_y := NAN
	var swing_end_y := NAN
	var ground_y := NAN

	func _init(bones: Skeleton3D, chain: Array[String]) -> void:
		thigh = bones.find_bone(chain[2])
		shin = bones.find_bone(chain[1])
		foot = bones.find_bone(chain[0])
		hip_rest = bones.get_bone_global_rest(thigh)
		knee_rest = bones.get_bone_global_rest(shin)
		ankle_rest = bones.get_bone_global_rest(foot)
		upper = knee_rest.origin - hip_rest.origin
		lower = ankle_rest.origin - knee_rest.origin

	## The middle of the sole from the ankle, in heights of the ankle.
	func center() -> Vector3:
		return Vector3(signf(ankle_rest.origin.x) * 0.5, -1.0, 0.5)

	func floor_height(ankle: Transform3D) -> float:
		var axes := ankle.basis * ankle_rest.basis.inverse()
		var middle := center()
		var edge := (axes * middle).y - 1.5 * absf(axes.x.y) - 2.0 * absf(axes.z.y)
		return ankle.origin.y + edge * ankle_rest.origin.y

	func remember(bones: Skeleton3D) -> void:
		start_hip = bones.get_bone_global_pose(thigh).basis
		start_knee = bones.get_bone_pose_rotation(shin)
		start_ankle = bones.get_bone_global_pose(foot)

	func settle(bones: Skeleton3D, t: float, start: Vector3) -> void:
		var hip := bones.get_bone_global_pose(thigh)
		var ankle := bones.get_bone_global_pose(foot)
		var end := ankle.origin
		hip.basis = start_hip.slerp(hip.basis, t)
		bones.set_bone_global_pose(thigh, hip)
		var knee := start_knee.slerp(bones.get_bone_pose_rotation(shin), t)
		var travel := minf(start.distance_to(end) / (upper.length() + lower.length()), 1.0)
		var bend := 0.26 * sin(PI * t) * travel
		var axis := (knee_rest.basis.inverse() * Vector3.RIGHT).normalized()
		bones.set_bone_pose_rotation(shin, knee * Quaternion(axis, bend))
		var aim := start.lerp(end, t)
		var vec := bones.get_bone_global_pose(foot).origin - hip.origin
		var direction := aim - hip.origin
		var adjust := Quaternion(vec.normalized(), direction.normalized())
		hip.basis = Basis(adjust) * hip.basis
		bones.set_bone_global_pose(thigh, hip)
		ankle.origin = bones.get_bone_global_pose(foot).origin
		ankle.basis = start_ankle.basis.slerp(ankle.basis, t)
		bones.set_bone_global_pose(foot, ankle)

	## 関節を t まで次の姿勢へ寄せ、膝の曲げ方を保ったまま足首を ankle に正確に届かせる。
	func reach_to(bones: Skeleton3D, ankle: Transform3D, t: float) -> void:
		var hip := bones.get_bone_global_pose(thigh)
		hip.basis = start_hip.slerp(hip.basis, t)
		bones.set_bone_global_pose(thigh, hip)
		bones.set_bone_pose_rotation(
			shin, start_knee.slerp(bones.get_bone_pose_rotation(shin), t).normalized()
		)
		var knee := bones.get_bone_global_pose(shin)
		var up := hip.origin - knee.origin
		var down := bones.get_bone_global_pose(foot).origin - knee.origin
		var a := up.length()
		var b := down.length()
		var d := clampf(
			hip.origin.distance_to(ankle.origin), absf(a - b) + 0.0001, (a + b) * 0.9999
		)
		var axis := up.cross(down)
		axis = axis.normalized() if axis.length() > a * b * 0.02 else hip.basis.x.normalized()
		var bend := acos(clampf((a * a + b * b - d * d) / (2.0 * a * b), -1.0, 1.0))
		knee.basis = Basis(axis, bend - up.angle_to(down)) * knee.basis
		bones.set_bone_global_pose(shin, knee)
		var current := bones.get_bone_global_pose(foot).origin - hip.origin
		var aim := ankle.origin - hip.origin
		hip.basis = Basis(Quaternion(current.normalized(), aim.normalized())) * hip.basis
		bones.set_bone_global_pose(thigh, hip)
		var sole := Transform3D(ankle.basis, bones.get_bone_global_pose(foot).origin)
		bones.set_bone_global_pose(foot, sole)

	func solve(bones: Skeleton3D, points := Vector3.BACK) -> void:
		var hip := bones.get_bone_global_pose(thigh).origin
		var axis := target.origin - hip
		var length := axis.length()
		if length < 0.0001:
			return
		axis /= length
		var a := upper.length()
		var b := lower.length()
		var d := clampf(length, absf(a - b) + 0.0001, (a + b) * 0.998)
		var along := (a * a - b * b + d * d) / (2.0 * d)
		var bend := points.slide(axis).normalized()
		var knee := hip + axis * along + bend * sqrt(maxf(0.0, a * a - along * along))
		target.origin = hip + axis * d
		var thigh_rot := Quaternion(upper.normalized(), (knee - hip).normalized())
		var shin_rot := Quaternion(lower.normalized(), (target.origin - knee).normalized())
		bones.set_bone_global_pose(thigh, Transform3D(Basis(thigh_rot) * hip_rest.basis, hip))
		bones.set_bone_global_pose(shin, Transform3D(Basis(shin_rot) * knee_rest.basis, knee))
		bones.set_bone_global_pose(foot, target)


## The feet of a body that strikes. The blow has a pose of its own and no gait, but the body may still
## have to turn to whom it strikes. Each foot stands where it is in the world while the body turns over
## it, and one after the other they step to where they stand once it points there, the one the blow steps
## out with last.
class Stance:
	## How long a step takes at least and at most, and with no blow to be done by [s].
	const TAKES := Vector2(0.07, 0.133)
	const UNHURRIED := 0.1
	## How far the body turns over one step [rad].
	const TURN := 0.87
	## How far round ahead of the body a foot is set down at most: the body still turns over it [rad].
	const AHEAD := 0.9
	## So near to its place a foot is there [m, rad]. One higher than the first stands on nothing.
	const THERE := Vector2(0.004, 0.05)
	## How high a step goes [m].
	const LIFT := 0.022
	## At this part of a step it is settled where it comes down.
	const SETTLED := 0.5
	## A step that ends no sooner than this before the blow already goes out with it [s].
	const EARLY := 0.05

	class Foot:
		## As it is drawn, in the world.
		var at: Transform3D
		## Where it has to go.
		var there := false
		## Of a step: where it left from, where it goes, first under the body and then in the world, how
		## long it takes and how long it has gone on, or 0 and 0.
		var from: Transform3D
		var goal: Transform3D
		var to: Transform3D
		var takes := 0.0
		var gone := 0.0

	var feet: Array[Foot] = []
	## Whether one stands stepped out with a blow, or is on its way there.
	var out := false
	var _legs: Array[Leg]
	var _seconds: float
	var _body: Transform3D
	## How fast it turns and how far it still has to [rad/s, rad].
	var _spin := 0.0
	var _off := 0.0

	## Of a body that stood on `legs` as `drawn` in the world at `seconds`.
	func _init(legs: Array[Leg], drawn: Array[Transform3D], body: Transform3D, seconds: float) -> void:
		_legs = legs
		_seconds = seconds
		_body = body
		for at in drawn:
			var foot := Foot.new()
			foot.at = at
			feet.append(foot)

	## Brings the feet to where they are at `seconds` in the world, under a `body` that has `off` still
	## to turn and stands on them at `rest`. The one that `leads`, or -1, goes `to` there instead if that is
	## given, last of all and to be down in `due` seconds, 0 for at once.
	func step(seconds: float, body: Transform3D, off: float, rest: Array[Transform3D], leads := -1, to: Variant = null, due := 0.0) -> void:
		var delta := maxf(seconds - _seconds, 0.0)
		if delta > 0.0:
			_spin = _yaw(_body.basis, body.basis) / delta
		_seconds = seconds
		_body = body
		_off = off
		var goals := rest.duplicate()
		if to != null and due <= UNHURRIED:
			goals[leads] = to
		var aim := Transform3D(Basis(Vector3.UP, off) * body.basis, body.origin)
		var spare := delta
		for i in feet.size():
			var foot := feet[i]
			if foot.takes > 0.0:
				foot.gone += delta
				if foot.gone >= foot.takes:
					spare = foot.gone - foot.takes
					_carry(i, 1.0)
					foot.takes = 0.0
			foot.there = foot.takes == 0.0 and _is_there(foot.at, aim * goals[i])
			if foot.takes == 0.0:
				foot.goal = goals[i]
		var next := _next(aim, leads if to != null else -1, due, spare)
		if next >= 0 and next == leads and to != null and due - feet[next].takes <= EARLY:
			feet[next].goal = to
		for i in feet.size():
			if feet[i].takes > 0.0:
				_carry(i, feet[i].gone / feet[i].takes)
			else:
				_turn_under(feet[i], _legs[i])

	## The body has taken a foot along to `at`. One that is off the ground by that takes its next step at
	## once.
	func take(i: int, at: Transform3D) -> void:
		if feet[i].takes == 0.0 and feet[i].at.origin.distance_to(at.origin) > THERE.x:
			feet[i].at = at

	## Has the next foot step, `spare` seconds ago, and says which, or -1. One that has nothing under it
	## does not wait for the other.
	func _next(aim: Transform3D, leads: int, due: float, spare: float) -> int:
		var waits: Array[int] = []
		var stands := true
		for i in feet.size():
			if feet[i].takes > 0.0:
				stands = false
			elif not feet[i].there:
				waits.append(i)
		var into := _body.affine_inverse()
		for i in waits:
			if _legs[i].floor_height(into * feet[i].at) > THERE.x:
				_begin(feet[i], UNHURRIED, spare)
				stands = false
		if waits.is_empty() or not stands:
			return -1
		var left := maxi(waits.size(), ceili(absf(_off) / TURN))
		var next := waits[0]
		if waits.size() > 1:
			var far := waits.map(func(i: int) -> float: return feet[i].at.origin.distance_to((aim * feet[i].goal).origin))
			next = waits[0] if far[0] >= far[1] else waits[1]
			if leads >= 0:
				next = leads if left % 2 == 1 else 1 - leads
		var takes := UNHURRIED if due <= 0.0 else clampf((due + spare) / left, TAKES.x, TAKES.y)
		if next == leads and left == 1 and due > 0.0:
			# It comes down with the blow and not before.
			if due > UNHURRIED:
				return -1
			takes = clampf(due + spare, TAKES.x, UNHURRIED)
		_begin(feet[next], takes, spare)
		return next

	static func _begin(foot: Foot, takes: float, gone: float) -> void:
		foot.from = foot.at
		foot.to = Transform3D.IDENTITY
		foot.takes = takes
		foot.gone = minf(gone, takes * 0.9)

	## Has a foot be `share` of its step on.
	func _carry(i: int, share: float) -> void:
		var foot := feet[i]
		if share < SETTLED or foot.to == Transform3D.IDENTITY:
			var turns := clampf(_spin * foot.takes * (1.0 - share), -absf(_off), absf(_off))
			turns += clampf(_off - turns, -AHEAD, AHEAD)
			foot.to = Transform3D(Basis(Vector3.UP, turns) * _body.basis, _body.origin) * foot.goal
		var to := foot.to
		# It goes round the body and not through under it, the way the body turns.
		var round := _yaw(foot.from.basis, to.basis)
		if absf(round) > PI * 0.75 and round * _off < 0.0:
			round += TAU * signf(_off)
		var over := smoothstep(0.1, 0.9, share)
		var back := Basis(Vector3.UP, -round)
		var by := Basis(Vector3.UP, round * over)
		var at := foot.from.origin - _body.origin
		foot.at.origin = _body.origin + by * at.lerp(back * (to.origin - _body.origin), over)
		foot.at.origin.y += LIFT * smoothstep(0.0, 0.3, share) * (1.0 - smoothstep(0.7, 1.0, share))
		foot.at.basis = by * foot.from.basis.orthonormalized().slerp((back * to.basis).orthonormalized(), over)

	## One the body has turned over as far as it can turns with it, under the middle of its sole.
	func _turn_under(foot: Foot, leg: Leg) -> void:
		var over := _yaw(_body.basis * leg.ankle_rest.basis, foot.at.basis)
		if absf(over) <= OVER_FOOT:
			return
		var by := Basis(Vector3.UP, clampf(over, -OVER_FOOT, OVER_FOOT) - over)
		var middle := foot.at.basis * leg.ankle_rest.basis.inverse() * leg.center() * leg.ankle_rest.origin.y
		foot.at = Transform3D(by * foot.at.basis, foot.at.origin + middle - by * middle)

	static func _is_there(at: Transform3D, goal: Transform3D) -> bool:
		return at.origin.distance_to(goal.origin) < THERE.x and absf(_yaw(at.basis, goal.basis)) < THERE.y

	static func _yaw(from: Basis, to: Basis) -> float:
		return from.x.signed_angle_to(to.x, Vector3.UP)


var rig_identity: String
var legs: Array[Leg] = []
var phase_offset := 0.0
var period := 1.0
var landing := 0.0
var reach := 0.0
var speed := 0.0
var step := 0.0
var elapsed := 0.0
var last_root := Transform3D.IDENTITY
## Where the body was one picture earlier.
var stood := Transform3D.IDENTITY
var frame_distance := 0.0
var direction := Vector3.BACK
var pivot := 0.0
var stopped := 0.0
var active := false
var from_rest := false
## Whether this walk began while low (or still rising), kept for the walk-entry blend.
var _began_low := false
## How far down the body is, 0 upright to 1 low; owned and advanced by the figure.
var crouch := 0.0
var swing_blend := 1.0
var _walk_weight := 0.0
var _solved := false
var _body: Transform3D
var _prior_body: Transform3D
var _tracked := 0
var _frame_dt := 0.0
var _spin := Vector3.ZERO
## 歩きの腕振りで書いた骨のローカル回転（ボーン番号 → 回転）。今と 1 つ前の更新。
var _swung: Dictionary = {}
var _swung_prior: Dictionary = {}
var _transfer_clip := ""
var _transfer_time := 0.0
var _support := 0
var _stepping := false
var _step_landed: Array[bool] = [false, false]
var _low := false
var _start_crouch := 0.0
var _home_body: Transform3D
var _extra_height := 0.0
## The legs whose feet came down in the pose shown last. Whatever tells of a step goes by this.
var landed: Array[int] = []
## For a body whose turning is the world's. Its feet cover all that the body does over the ground,
## going and turning alike: one that bears stays where it stands in the world.
var carried := false
## How it goes over the ground [m/s], in the world, how fast it turns [rad/s], how far it still has
## to [rad] and whether it is to go on.
var _drift := Vector3.ZERO
var _spin_now := 0.0
var _off := 0.0
var _intent := false
## The same as the steps are laid out by, each easing off.
var _flow := Vector3.ZERO
var _spun := 0.0
## How long a step takes [s].
var _beat := 0.4
## Steps that it takes now [1/s].
var cadence := 0.0
## Optional per-foot ground query: func(world_point: Vector3) -> Dictionary {y, stair, tread_z, grade}.
var foot_ground: Callable
## Whether the feet go by the ground under each of them. Only treads do that (has_tread), and what this
## walk still has to give back after it has left them. On all other ground the body goes as over a plane.
var _treads := false
var _near_treads := false
## Smoothly filtered vertical climb ratio on stairs: >0 going up, <0 going down, 0 on flat ground.
var _climb := 0.0
## Smoothly filtered stair factor (0..1) so stair support/posture ease cleanly on and off steps.
var _stair_blend := 0.0
## Smooth world-space ground height carrying the pelvis over steps without discrete snaps.
var _pelvis_ground_y := NAN
## Smoothly filtered stair reach drop so abrupt foot plant/liftoff transitions never snap the pelvis.
var _stair_drop := 0.0
## Whether the body is currently walking across treads, and that flight's dy/dz grade.
var _on_stair := false
var _stair_grade := 0.0
## Height difference between left and right foot targets [m], for hip roll and chest counter-roll.
var _step_diff := 0.0


func _init(rig: Rig, clip: String, cycles: int) -> void:
	rig_identity = rig.identity
	for chain: Array[String] in [rig.leg_l_chain, rig.leg_r_chain]:
		legs.append(Leg.new(rig.skeleton, chain))
	_fit_legs(rig.extra_leg_height())
	configure(rig, clip, cycles)


func _fit_legs(height: float) -> void:
	_extra_height = height
	_solved = false
	for leg: Leg in legs:
		leg.upper = leg.knee_rest.origin - leg.hip_rest.origin - Vector3.UP * height * 0.5
		leg.lower = leg.ankle_rest.origin - leg.knee_rest.origin - Vector3.UP * height * 0.5
	reach = legs[0].upper.length() + legs[0].lower.length()


static func supports(rig: Rig, clip: String) -> bool:
	return (
		not rig.meta.cycle_distances(clip).is_empty()
		or (clip in ACTIVITY_GAITS and rig.has_action(clip))
	)


func configure(rig: Rig, clip: String, cycles: int) -> void:
	period = rig.action_length(clip) / cycles
	landing = 0.0
	for event: Dictionary in rig.meta.events(clip, period):
		if event.name == "footstep_l":
			landing = event.t
	# 上半身は元の時刻で再生し、脚だけ共通走行の左足接地に合わせる。
	phase_offset = 0.0
	if clip in ACTIVITY_GAITS:
		phase_offset = period * LEFT_CONTACT_PHASE - landing
		landing += phase_offset


## 基本体型で歩行、ジョグ、高速走の一歩。速度は体の倍率で割った値。
static func step_length(v: float) -> float:
	if v < 1.0:
		return lerpf(0.12, 0.25, v)
	if v < 2.4:
		return lerpf(0.25, 0.48, (v - 1.0) / 1.4)
	return lerpf(0.48, 0.50, clampf((v - 2.4) / 1.2, 0.0, 1.0))


func advance(
	phase: float,
	distance: float,
	delta: float,
	world: Transform3D,
	entering: bool,
	stride_mult: float = 1.0
) -> float:
	_solved = false
	if carried:
		return _carry(phase, distance, delta, world, entering, stride_mult)
	if _treads:
		_leave_treads()
	stopped = stopped + delta if distance <= 0.0 else 0.0
	_frame_dt = delta
	_swung_prior = _swung
	_swung = {}
	if entering:
		_tracked = 0
		elapsed = 0.0
		pivot = 0.0
		direction = Vector3.BACK
		_began_low = from_rest and crouch > 0.0
		for leg: Leg in legs:
			leg.planted = false
		if from_rest:
			# 待機中は両足が腰の下。選んだ側の支持中央から踏み出す。
			phase = (
				(floorf((phase + phase_offset) * 2.0 / period) + 0.5) * period * 0.5 - phase_offset
			)
	var moved := world.origin - last_root.origin
	moved.y = 0.0
	if active and not entering and moved.length_squared() > 0.00000001:
		direction = world.basis.orthonormalized().inverse() * moved.normalized()
		var turning := 1.0 - smoothstep(0.6, 0.98, direction.z)
		pivot = maxf(turning, pivot - delta * 9.0)
		# 胴が追いつくまでは進行方向と正面の間へ小さく踏み込む。
		# Low, the feet that bear stay where they are and the next one comes down where the body will face.
		direction = direction.lerp(Vector3.BACK, pivot * lerpf(0.3, 1.0, crouch))
	active = true
	frame_distance = distance
	last_root = world
	elapsed += delta
	if distance > 0.0:
		var measured := distance / maxf(delta, 0.00001)
		var easing := 1.0 - exp(-delta / PACE_TIME)
		if entering or measured > speed:
			# Low its steps get longer over time as well, and are as long as they should be once it is up.
			easing = 1.0 if entering else minf(1.0, maxf(easing, delta / maxf(crouch * Crouch.GOES_DOWN, 0.00001)))
		speed = lerpf(speed, measured, easing)
		step = lerpf(step_length(speed), Crouch.step_length(speed), crouch) * stride_mult
		var target := 1.0 - smoothstep(0.8, 1.9, speed)
		_walk_weight = target if entering else move_toward(_walk_weight, target, delta * 8.0)
	if entering and _began_low:
		# Low it stands on its left foot, flat, with the right one behind on its toes: that one goes first.
		phase = (Crouch.ROLLS * 0.5 + 0.5 - Crouch.bears(step) * 0.5) * period * 0.5 - phase_offset
	if entering or distance <= 0.0:
		return phase
	cadence = speed / maxf(step, 0.01)
	return phase + period * distance / (2.0 * step)


## For a carried body, before the pose of a frame is made: how it moves, and by `rig` and `world` where
## its feet were drawn last.
func carry(rig: Rig, world: Transform3D, drift: Vector3, spin: float, off: float, intent: bool) -> void:
	_drift = drift
	_spin_now = spin
	_off = off
	_intent = intent
	for leg: Leg in legs:
		leg.held = world * rig.skeleton.get_bone_global_pose(leg.foot)


func turns() -> bool:
	return absf(_spin_now) > TURNS


## How much of the swing of a walk the hips have in the steps: none in those that turn it on the spot.
func swings() -> float:
	return smoothstep(0.0, 0.9, speed) if carried else 1.0


func _carry(phase: float, distance: float, delta: float, world: Transform3D, entering: bool, stride: float) -> float:
	_frame_dt = delta
	_swung_prior = _swung
	_swung = {}
	pivot = 0.0
	var going := distance > 0.0 or turns()
	stopped = 0.0 if going else stopped + delta
	if entering:
		_tracked = 0
		elapsed = 0.0
		_flow = Vector3.ZERO
		_spun = 0.0
		speed = 0.0
		_began_low = from_rest and crouch > 0.0
		for leg: Leg in legs:
			leg.planted = false
			leg.swinging = false
			leg.swing_t = 1.0
			leg.bears = 0.0
			leg.anchor = leg.held
	_mind_treads(world, delta, entering)
	var body_info := _sample_ground(world.origin)
	_on_stair = body_info.stair and is_finite(float(body_info.tread_z))
	if entering and _on_stair:
		_stair_blend = 1.0
	_stair_grade = float(body_info.grade) if _on_stair else 0.0
	_stair_blend = lerpf(_stair_blend, 1.0 if _on_stair else 0.0, 1.0 - exp(-delta * 10.0))
	var ease := 1.0 - exp(-delta / PACE_TIME)
	var now := world.basis.orthonormalized().inverse() * _drift
	now.y = 0.0
	_flow = _flow.move_toward(now, TAKES_UP.x * delta) if now.length() >= _flow.length() else _flow.lerp(now, ease)
	var further := absf(_spin_now) >= absf(_spun)
	_spun = move_toward(_spun, _spin_now, TAKES_UP.y * delta) if further else lerpf(_spun, _spin_now, ease)
	speed = _flow.length()
	if speed > 0.02:
		direction = _flow / speed
	var target_climb := 0.0
	if _on_stair and speed > 0.04:
		target_climb = clampf((_drift.z * float(body_info.grade)) / maxf(speed, 0.4), -1.0, 1.0)
	_climb = lerpf(_climb, target_climb, 1.0 - exp(-delta * 12.0))
	var walk_step := lerpf(step_length(speed), Crouch.step_length(speed), crouch) * stride
	if _on_stair:
		# Steps as long as the treads are deep (0.144–0.15 m), so that both feet sit squarely on them.
		walk_step = minf(walk_step, lerpf(0.112, 0.18, smoothstep(1.1, 2.4, speed)))
	# Upright keeps SLOWEST; low keeps Crouch.step_length's slower beat while walking,
	# and still steps at least at SLOWEST when pivoting in place.
	var min_rate := lerpf(SLOWEST, SLOWEST * (1.0 - smoothstep(0.01, 0.05, speed)), crouch)
	var rate := maxf(speed / walk_step, clampf(absf(_spun) / TURN_STEP, min_rate, QUICKEST))
	_beat = 1.0 / rate
	step = maxf(speed * _beat, 0.02)
	# A foot that bears is lifted before the body has gone out of its reach. `bears` is as of the last
	# frame, what is left of its reach as of this one.
	for leg: Leg in legs:
		if leg.bears > 0.0 and not entering:
			var foot := world.affine_inverse() * leg.held.origin
			var hip_at := Vector3(leg.ankle_rest.origin.x, 0.0, lerpf(0.0, Crouch.HIPS_WALK.y, crouch))
			var gap := foot - hip_at
			gap.y = 0.0
			# How fast the body leaves it behind, by going and by turning.
			var leaves := gap.normalized().dot(-now - Vector3.UP.cross(foot) * _spin_now)
			var spare := maxf(reach * 0.74 - gap.length(), 0.0)
			if (spare == 0.0 and (crouch <= 0.0 or leaves > 0.0)) or leaves > 0.02:
				rate = maxf(rate, minf(leg.bears / (delta + spare / maxf(leaves, 0.02)), LIFTS))
	cadence = rate
	var walk_goal := 1.0 - smoothstep(0.8, 1.9, speed)
	if _on_stair:
		walk_goal = maxf(walk_goal, 0.85)
	_walk_weight = walk_goal if entering else move_toward(_walk_weight, walk_goal, delta * 8.0)
	active = true
	frame_distance = distance
	last_root = world
	elapsed += delta
	if entering:
		var support := lerpf(minf(1.14, reach * 1.42 / step), Crouch.bears(step), crouch)
		if _began_low and absf(_off) < TURN_STEP * 0.5:
			# Low it stands on its left foot, flat, with the right one behind on its toes: that one goes first.
			return (Crouch.ROLLS * 0.5 + 0.5 - support * 0.5) * period * 0.5 - phase_offset
		# The foot goes first that stands farthest from where the body is about to be.
		var soon := Basis(Vector3.UP, clampf(_off, -TURN_STEP, TURN_STEP))
		var by := soon * Vector3.BACK * (reach if _intent else 0.0)
		var late := legs.map(func(leg: Leg) -> float:
			var gap := world.affine_inverse() * leg.held.origin - (soon * _rest(leg).origin + by)
			return Vector2(gap.x, gap.z).length())
		var bears := 1 if late[0] > late[1] else 0
		legs[bears].planted = true
		return (bears + support * 0.5 - 0.5 + 0.02) * period * 0.5 - phase_offset
	return phase + period * delta * rate * 0.5 if going else phase


## Where a foot that stands at `rest` in the middle of its support is `ahead` steps before that.
func _carried(rest: Transform3D, ahead: float) -> Transform3D:
	# Never set down farther round than the body still turns.
	var by := _spun * _beat * ahead
	if ahead > 0.0:
		by = signf(by) * minf(absf(by), absf(_off))
	var turned := Basis(Vector3.UP, by)
	return Transform3D(turned * rest.basis, turned * rest.origin + direction * step * ahead)


func apply(rig: Rig, phase: float, clip: String = "Run_Forward", held: bool = true, free_left: bool = true) -> void:
	if step <= 0.0:
		return
	if _extra_height != rig.extra_leg_height():
		_fit_legs(rig.extra_leg_height())
	_solve_feet(rig, phase + phase_offset)
	_walk_swing(rig, phase, clip, held, free_left)


func deactivate() -> void:
	active = false
	_forget_feet()
	_swung = {}
	_swung_prior = {}
	_leave_treads()


## Translates all world-space anchors by `shift` across a seamless floor transition without
## resetting stride phase, velocity or foot contact.
func shift_world(shift: Vector3) -> void:
	last_root.origin += shift
	_pelvis_ground_y += shift.y
	for leg: Leg in legs:
		leg.anchor.origin += shift
		leg.held.origin += shift
		leg.last.origin += shift
		leg.plant_y += shift.y
		leg.lift_y += shift.y
		leg.swing_end_y += shift.y
		leg.ground_y += shift.y


## Whether the ground reports a tread at any of `points`. The one condition of all that is made for treads.
func has_tread(points: Array[Vector3]) -> bool:
	return foot_ground.is_valid() and points.any(func(at: Vector3) -> bool: return is_finite(float(foot_ground.call(at).tread_z)))


## Begins to go by treads as soon as one lies under the body, under a foot or a leg's length ahead, and
## ends once none does and the body has given back what they did to it.
func _mind_treads(world: Transform3D, delta: float, entering: bool) -> void:
	var points: Array[Vector3] = [world.origin, world.origin + _drift.normalized() * reach]
	for leg: Leg in legs:
		points.append(leg.held.origin)
	_near_treads = has_tread(points)
	if entering:
		# One that goes on right after it stopped beside treads still has to give back what they did to it.
		var leaves := _treads
		_leave_treads()
		if _near_treads or leaves:
			_treads = true
			var start_y := stood.origin.y if absf(world.origin.y - stood.origin.y) <= 0.20 else world.origin.y
			_pelvis_ground_y = start_y
			for leg: Leg in legs:
				leg.lifted = false
				var sole := leg.floor_height(stood.affine_inverse() * leg.held) + stood.origin.y
				leg.plant_y = clampf(sole, start_y - 0.14, start_y + 0.14)
				leg.ground_y = leg.plant_y
	elif _near_treads:
		if not _treads:
			_treads = true
			_level(world.origin.y, 0.0)
			for leg: Leg in legs:
				leg.lifted = leg.swinging
	elif _treads:
		var left := _level(world.origin.y, exp(-delta * 12.0))
		if left < 0.001 and _stair_blend < 0.02:
			_leave_treads()
			for leg: Leg in legs:
				# One that has only begun to leave the ground is told off it once it is.
				leg.lifted = leg.swinging and leg.swing_t > 0.12


func _leave_treads() -> void:
	_treads = false
	_on_stair = false
	_stair_grade = 0.0
	_stair_blend = 0.0
	_stair_drop = 0.0
	_climb = 0.0
	_step_diff = 0.0


## Keeps `share` of how far all that goes by treads is off the plane the body stands on, now at `plane`,
## and says how much of it is left at most [m].
func _level(plane: float, share: float) -> float:
	var was := last_root.origin.y
	var off := func(y: float) -> float: return (y - was) * share if share > 0.0 and is_finite(y) else 0.0
	var most := absf(off.call(_pelvis_ground_y))
	_pelvis_ground_y = plane + off.call(_pelvis_ground_y)
	for leg: Leg in legs:
		most = maxf(most, absf(off.call(leg.ground_y)))
		leg.plant_y = plane + off.call(leg.plant_y)
		leg.lift_y = plane + off.call(leg.lift_y)
		leg.swing_end_y = plane + off.call(leg.swing_end_y)
		leg.ground_y = plane + off.call(leg.ground_y)
	return maxf(most, _stair_drop)


## Away from treads the ground of one that still goes by them is the plane it stands on.
func _sample_ground(world_point: Vector3) -> Dictionary:
	if _treads and _near_treads:
		return foot_ground.call(world_point)
	return {"y": last_root.origin.y, "stair": false, "tread_z": NAN, "grade": 0.0}


## Something else than a walk or a stand moves the feet from here on.
func _forget_feet() -> void:
	for leg: Leg in legs:
		leg.lifted = false


## 直前の 2 回の更新で腕振りが書いた骨の角速度（ボーン番号 → 角速度）。クリップの速度の代わりに使う。
func swing_spins() -> Dictionary:
	var spins := {}
	for idx: int in _swung:
		if _swung_prior.has(idx):
			var prior: Quaternion = _swung_prior[idx]
			var now: Quaternion = _swung[idx]
			spins[idx] = RigPose.spin(prior, now, _frame_dt)
	return spins


## Has a body that stands take its steps into another stand from where its feet are.
func stand_at(rig: Rig, world: Transform3D) -> void:
	_body = rig.skeleton.get_bone_global_pose(rig.skeleton.get_bone_parent(legs[0].thigh))
	last_root = world
	direction = Vector3.BACK
	_tracked = 0
	_solved = true


func is_stepping() -> bool:
	return _stepping and not _transfer_clip.is_empty()


func cancel_transfer() -> void:
	_transfer_clip = ""


## stepping なら、足を引きずらず一歩ずつ置き直す（待機へ移るとき）。
## `low`, the soles go no higher than in a crouched walk; `start_low` is how low the body begins.
func begin_transfer(
	rig: Rig, clip: String, stepping: bool = false, low: bool = false, start_low: float = -1.0
) -> void:
	active = false
	if not _solved:
		return
	if _extra_height != rig.extra_leg_height():
		_fit_legs(rig.extra_leg_height())
	_transfer_clip = clip
	_transfer_time = 0.0
	_stepping = stepping
	_step_landed = [false, false]
	_low = low
	_start_crouch = start_low if start_low >= 0.0 else (crouch if low else 0.0)
	if not stepping:
		_forget_feet()
	_spin = Vector3.ZERO
	if _tracked >= 2:
		_spin = RigPose.spin(
			_prior_body.basis.get_rotation_quaternion(),
			_body.basis.get_rotation_quaternion(),
			_frame_dt
		)
	for leg: Leg in legs:
		leg.remember(rig.skeleton)
	var preferred := str(rig.meta.entry(clip).get("entry_support", "both"))
	var left := legs[0]
	var right := legs[1]
	var delta := left.floor_height(left.start_ankle) - right.floor_height(right.start_ankle)
	_support = 0 if delta <= 0.0 else 1
	if stepping:
		# 両足がほぼ同じ高さなら、前の足を体の下へ引き戻すのが先。後ろの足はそのあと寄せる。
		if absf(delta) < 0.005:
			var lead := (left.start_ankle.origin - right.start_ankle.origin).dot(direction)
			_support = 1 if lead > 0.0 else 0
	elif absf(delta) < 0.005 and preferred != "both":
		_support = 0 if preferred == "l" else 1


func _same_target(clip: String) -> bool:
	return clip == _transfer_clip or (_transfer_clip in IDLE_CLIPS and clip in IDLE_CLIPS)


## 置き直す先。クロスフェードを重ねる前の、次のクリップそのままの腰と足首を覚える。
func aim_steps(rig: Rig, clip: String) -> void:
	if not _stepping or not _same_target(clip):
		return
	_home_body = rig.skeleton.get_bone_global_pose(rig.skeleton.get_bone_parent(legs[0].thigh))
	for leg: Leg in legs:
		leg.home = rig.skeleton.get_bone_global_pose(leg.foot)


func apply_transfer(
	rig: Rig, clip: String, world: Transform3D, delta: float, sample_only: bool = false
) -> void:
	if _transfer_clip.is_empty():
		return
	var transfer_elapsed := _transfer_time + delta
	var duration := STEP_TIME if _stepping else TRANSFER_TIME
	if not _same_target(clip) or transfer_elapsed >= duration:
		if not sample_only:
			# Of the pose it stands in from now on, both feet are down.
			for i: int in legs.size():
				if _same_target(clip) and legs[i].lifted and not _step_landed[i]:
					landed.append(i)
			_forget_feet()
			cancel_transfer()
		return
	if not sample_only:
		_transfer_time = transfer_elapsed
	if _stepping:
		_step_in(rig, world, transfer_elapsed, clip)
		return
	var progress := transfer_elapsed / TRANSFER_TIME
	_settle(rig, world, progress)
	clear_floor(rig, 1.0 - smoothstep(0.8, 1.0, progress))


func _settle(rig: Rig, world: Transform3D, progress: float) -> void:
	var skeleton := rig.skeleton
	var local := world.affine_inverse()
	var pelvis := skeleton.get_bone_parent(legs[0].thigh)
	var body := skeleton.get_bone_global_pose(pelvis)
	# 腰の移動と回転を脚に合わせる間も、胸から先は元の動作の向きを保つ。
	var carry := smoothstep(0.0, CARRY_END, progress)
	var chest := skeleton.find_bone("chest")
	var chest_basis := skeleton.get_bone_global_pose(chest).basis
	var coasted := RigPose.coast(progress * TRANSFER_TIME, CARRY_END * TRANSFER_TIME)
	body.basis = (Basis(RigPose.turned(_spin, coasted)) * _body.basis).slerp(body.basis, carry)
	body.origin.x = lerpf(_body.origin.x, body.origin.x, carry)
	body.origin.z = lerpf(_body.origin.z, body.origin.z, carry)
	skeleton.set_bone_global_pose(pelvis, body)
	var upper_body := skeleton.get_bone_global_pose(chest)
	upper_body.basis = chest_basis
	skeleton.set_bone_global_pose(chest, upper_body)
	for i: int in legs.size():
		var leg := legs[i]
		var anchor := local * (last_root * leg.start_ankle.origin)
		# 遊脚から次の姿勢に送り、支持脚は少し遅れて離す。
		var t := (
			smoothstep(0.11, 1.0, progress) if i == _support else smoothstep(0.0, 0.87, progress)
		)
		leg.settle(skeleton, t, anchor)


func _step_in(rig: Rig, world: Transform3D, at: float, clip: String) -> void:
	var skeleton := rig.skeleton
	var pelvis := skeleton.get_bone_parent(legs[0].thigh)
	var chest := skeleton.find_bone("chest")
	var chest_basis := skeleton.get_bone_global_pose(chest).basis
	var carry := smoothstep(0.0, STEP_TIME, at)
	var start := _body
	start.basis = Basis(RigPose.turned(_spin, RigPose.coast(at, STEP_TIME))) * start.basis
	var body := start.interpolate_with(_home_body, carry)
	var local := (world.affine_inverse() * last_root).orthonormalized()
	# 振り向いたとき、置いた足に残すひねりは脚がねじれない範囲まで。残りは体と一緒に回す。
	var twist := local.basis.get_euler().y
	local.basis = Basis(Vector3.UP, clampf(twist, -MAX_TWIST, MAX_TWIST) - twist) * local.basis
	var drop := 0.0
	var step_ground := Vector2.ZERO
	var stepped_riser := [false, false]
	for i: int in legs.size():
		var leg := legs[i]
		var start_ankle := (local * leg.start_ankle).orthonormalized()
		var start_g := (leg.ground_y - world.origin.y) if _treads else 0.0
		stepped_riser[i] = absf(start_g) > 0.015
		var span := SECOND_STEP if i == _support else FIRST_STEP
		var settle := smoothstep(lerpf(span.x, span.y, 0.4), span.y, at)
		var ground_t := smoothstep(span.x, span.y, at) if _low else settle
		step_ground[i] = lerpf(start_g, 0.0, ground_t)
		leg.target = _step_target(leg, start_ankle, at, i == _support, start_g)
		var hip := body * skeleton.get_bone_pose(leg.thigh).origin
		var gap := hip - leg.target.origin
		# 置いた足に脚が届かないときは、しゃがみ込ませず、足のほうを寄せる。
		var lowest := maxf(
			0.0, minf(_body.origin.y, _home_body.origin.y) - MAX_DIP - body.origin.y + gap.y
		)
		var span_r := sqrt(maxf(0.0, reach * reach * 0.99 - lowest * lowest))
		var planar := Vector2(gap.x, gap.z).length()
		if planar > span_r:
			leg.target.origin += Vector3(gap.x, 0.0, gap.z) * (1.0 - span_r / planar)
			if carried and not _low:
				# A foot pulled along out of reach lifts clear instead of sliding on the floor.
				var off := dragged(planar - span_r)
				leg.target.origin.y += off
				gap.y -= off
			planar = span_r
		drop = maxf(drop, gap.y - sqrt(maxf(0.0, reach * reach * 0.99 - planar * planar)))
	body.origin.y -= drop * (1.0 - smoothstep(0.8, 1.0, at / STEP_TIME))
	skeleton.set_bone_global_pose(pelvis, body)
	var upper_body := skeleton.get_bone_global_pose(chest)
	upper_body.basis = chest_basis
	skeleton.set_bone_global_pose(chest, upper_body)
	for leg: Leg in legs:
		leg.reach_to(skeleton, leg.target, carry)
	var spares: Array[float] = []
	for i in legs.size():
		var end_spare := Crouch.spare_share(i, crouch) if clip in IDLE_CLIPS else 0.0
		spares.append(lerpf(_start_crouch, end_spare, carry))
	if spares.max() > 0.0:
		Crouch.spare(rig, legs, spares)
	for i: int in legs.size():
		var high := legs[i].floor_height(skeleton.get_bone_global_pose(legs[i].foot)) - step_ground[i]
		if not stepped_riser[i]:
			if high > TOUCHES.y:
				legs[i].lifted = true
			elif legs[i].lifted and high <= TOUCHES.x:
				legs[i].lifted = false
				landed.append(i)
			continue
		if _step_landed[i]:
			continue
		var span := SECOND_STEP if i == _support else FIRST_STEP
		if at < span.y and high > TOUCHES.y:
			legs[i].lifted = true
		elif legs[i].lifted and at >= lerpf(span.x, span.y, 0.5) and high <= TOUCHES.x:
			legs[i].lifted = false
			_step_landed[i] = true
			landed.append(i)


## Records footsteps as drawn soles lift off and meet the ground again.
func touch(skeleton: Skeleton3D) -> void:
	_touch(skeleton)


## Which foot has come down, by where they are drawn.
func _touch(skeleton: Skeleton3D) -> void:
	for i: int in legs.size():
		var high := legs[i].floor_height(skeleton.get_bone_global_pose(legs[i].foot))
		if high > TOUCHES.y:
			legs[i].lifted = true
		elif legs[i].lifted and high <= TOUCHES.x:
			legs[i].lifted = false
			landed.append(i)


func _step_target(leg: Leg, start: Transform3D, at: float, second: bool, start_ground := 0.0) -> Transform3D:
	var span := SECOND_STEP if second else FIRST_STEP
	var t := smoothstep(span.x, span.y, at)
	var travel := Vector2(leg.home.origin.x - start.origin.x, leg.home.origin.z - start.origin.z)
	var raised := maxf(0.0, start.origin.y - leg.home.origin.y)
	var settle := smoothstep(lerpf(span.x, span.y, 0.4), span.y, at)
	var landed := 0.0
	if second:
		# 支える足は、まず床に付けて体重を受ける。つま先で立つ足は、踏み出すまでかかとを上げておく。
		var gap := leg.floor_height(start) - start_ground
		var flatten := smoothstep(0.0, FLATTEN_TIME, at)
		settle = lerpf(flatten, settle, smoothstep(0.004, 0.02, raised - gap)) if start_ground == 0.0 else settle
		landed = gap * flatten
	var clearance := clampf(travel.length() * 0.25, 0.006, 0.03)
	var lift := clearance if second else maxf(0.0, clearance - raised * 0.5)
	var ankle := start
	if carried:
		# The sole comes down flat as it stands, and turns only with the step.
		var flat := Basis(Vector3.UP, Stance._yaw(leg.home.basis, start.basis)) * leg.home.basis
		ankle.basis = start.basis.slerp(flat, maxf(t, settle)).slerp(leg.home.basis, t)
	else:
		ankle.basis = start.basis.slerp(leg.home.basis, maxf(t, settle))
	ankle.origin = start.origin.lerp(leg.home.origin, t)
	ankle.origin.y = (
		lerpf(start.origin.y - landed, leg.home.origin.y, settle)
		+ lift * pow(sin(PI * clampf(inverse_lerp(span.x, span.y, at), 0.0, 1.0)), 2.0)
	)
	if _low:
		var share := clampf(inverse_lerp(span.x, span.y, at), 0.0, 1.0)
		# A heel is down while the foot passes below the hips, where a leg has no room above it.
		var late := 0.0 if start.origin.y > leg.home.origin.y else 0.5
		ankle.basis = start.basis.slerp(leg.home.basis, smoothstep(late, late + 0.5, share))
		var sole := lerpf(maxf(leg.floor_height(start), start_ground), leg.floor_height(leg.home), t)
		sole += minf(travel.length() * 0.25, Crouch.CLEARS) * pow(sin(PI * share), 2.0)
		ankle.origin.y += sole - leg.floor_height(ankle)
	return ankle


## How high a foot goes that the body takes along `far` over the ground, so that it does not slide.
static func dragged(far: float) -> float:
	return minf(far * 2.0, 0.012)


## How far the body has to come down for its legs to reach `feet`. One too far off for that comes
## nearer, and off the ground.
func short(skeleton: Skeleton3D, feet: Array[Transform3D]) -> float:
	var down := 0.0
	for i in legs.size():
		var hip := skeleton.get_bone_global_pose(legs[i].thigh).origin
		var gap := hip - feet[i].origin
		var planar := Vector2(gap.x, gap.z).length()
		var most := reach * 0.84
		if planar > most:
			feet[i].origin += Vector3(gap.x, 0.0, gap.z) * (1.0 - most / planar)
			feet[i].origin.y += dragged(planar - most)
			gap.y = hip.y - feet[i].origin.y
			planar = most
		down = maxf(down, gap.y - sqrt(reach * reach * 0.998 - planar * planar))
	return down


func _solve_feet(rig: Rig, phase: float) -> void:
	var skeleton := rig.skeleton
	var pelvis := skeleton.get_bone_parent(legs[0].thigh)
	# 表情変更などで停止中に再評価しても、接地点や旋回の補正を二度進めない。
	if _solved:
		skeleton.set_bone_global_pose(pelvis, _body)
		for leg: Leg in legs:
			leg.solve(skeleton, _points(leg))
		return
	var blend := smoothstep(0.0, 0.085, elapsed)
	var run := smoothstep(0.8, 1.9, speed)
	var fast := smoothstep(2.4, 3.6, speed)
	# 一歩を時間の単位にする。両脚支持を許す歩行と、滞空を含む走行を同じ脚長から決める。
	var support := lerpf(minf(1.14, reach * 1.42 / step), Crouch.bears(step), crouch)
	if _stair_blend > 0.001:
		# Tall 0.115 m risers on a 0.15 m leg require crisp alternating support rather than wide
		# double-support straddling two treads at once; ease smoothly on/off the flight.
		support = lerpf(support, minf(support, 0.96), _stair_blend)
	var time := phase * 2.0 / period - 0.5 + support * 0.5
	var body := skeleton.get_bone_global_pose(pelvis)
	var rest := skeleton.get_bone_global_rest(pelvis)
	rest.origin.y += _extra_height
	# The pose of a crouched walk has the hips where they go.
	var amplitude := lerpf(lerpf(0.40, 1.0, run), 1.0, crouch)
	var walks := swings()
	body.basis = body.basis.slerp(rest.basis, (1.0 - amplitude) * blend)
	# 歩きでも振り出す脚に合わせて骨盤を回す。両脚支持で膝が伸び切る前から腰を下げる。
	var offset := walks * deg_to_rad(lerpf(8.0, 0.0, crouch)) * cos(phase * TAU / period) * blend
	body.basis = Basis(Vector3.UP, offset) * body.basis
	body.origin.x *= lerpf(1.0, amplitude, blend)
	var rise := 0.5 + 0.5 * cos(TAU * (time - 0.5 * support))
	var height := (
		rest.origin.y
		- reach * lerpf(0.10, lerpf(0.22, 0.26, run), walks)
		+ reach * rise * lerpf(0.02, lerpf(0.10, 0.075, run), walks)
	)
	if _stair_blend > 0.001 and crouch < 1.0:
		# Stand tall out of the flat-ground walk crouch on stairs when upright so the rear leg can
		# extend down to the lower tread while the hip stays cleanly above the upper tread's ankle.
		height = lerpf(height, rest.origin.y - reach * (0.015 - 0.015 * rise), 0.90 * _stair_blend * (1.0 - crouch))
	# Follow the low clip down without letting an un-gaited upright clip pull the hips back up,
	# while keeping the slight climb lift when crouching up stairs.
	height = lerpf(height, minf(body.origin.y, height) + 0.028 * _stair_blend * clampf(_climb, 0.0, 1.0), crouch)
	body.origin.y = lerpf(body.origin.y, height, blend)
	skeleton.set_bone_global_pose(pelvis, body)
	var ground_ys := PackedFloat32Array([last_root.origin.y, last_root.origin.y])
	var pulled: Array[bool] = []
	for i: int in legs.size():
		var leg := legs[i]
		if _tracked == 0:
			leg.last = leg.held if carried and _began_low else (stood if _began_low else last_root) * skeleton.get_bone_global_pose(leg.foot)
			leg.began = leg.last
			leg.strays = Transform3D.IDENTITY
		var t := fposmod(time - i, 2.0)
		if carried:
			t = _down_at(leg, t, support)
		var goal := _trajectory(leg, t, support, run, fast)
		if crouch > 0.0:
			goal = goal.interpolate_with(_crouch_goal(leg, t, support), crouch)
		var weight := 1.0 if (carried or from_rest and t <= support) and not _began_low else blend
		var hip0 := skeleton.get_bone_global_pose(leg.thigh).origin
		goal = _follow(leg, goal, t, support) if carried else _plant(leg, goal, t, support, weight, hip0)
		var from := skeleton.get_bone_global_pose(leg.foot)
		if _began_low:
			from = (last_root.affine_inverse() * leg.began).orthonormalized()
		leg.target = from.interpolate_with(goal, weight)
		pulled.append(carried and (crouch <= 0.0 or legs[1 - i].planted))
		if _treads:
			ground_ys[i] = clampf(leg.ground_y, last_root.origin.y - 0.14, last_root.origin.y + 0.14)
	var stepped_ground := false
	if _treads:
		# Smoothly track the supporting ground level in world space so discrete tread-edge snaps in
		# player.position.y never jerk the pelvis or camera, while staying within reach of the lower foot.
		var low_y := minf(ground_ys[0], ground_ys[1])
		var high_y := maxf(ground_ys[0], ground_ys[1])
		stepped_ground = _on_stair or _stair_blend > 0.05 or absf(high_y - low_y) > 0.015
		var support_y := lerpf(low_y, high_y, lerpf(0.38, 0.62, crouch)) if stepped_ground else low_y
		if legs[0].planted != legs[1].planted:
			var p_y := ground_ys[0] if legs[0].planted else ground_ys[1]
			var cap_y := high_y if _climb > 0.05 else minf(p_y, low_y + 0.048)
			support_y = lerpf(support_y, minf(p_y, cap_y), 0.5 * (1.0 - crouch))
		elif not legs[0].planted and not legs[1].planted:
			support_y = (ground_ys[0] + ground_ys[1]) * 0.5
		if _on_stair:
			# Advect along the stair grade before smoothing so fast ascents and descents do not
			# build steady-state lag behind the treads (which would bury the climbing front foot
			# or drop the descending pelvis abruptly on touchdown).
			_pelvis_ground_y += clampf(_drift.z * _stair_grade * _frame_dt, -0.10, 0.10)
		var pgy_rate := 12.0 if _on_stair else 18.0
		_pelvis_ground_y = lerpf(_pelvis_ground_y, support_y, 1.0 - exp(-_frame_dt * pgy_rate))
		body.origin.y += _pelvis_ground_y - last_root.origin.y
		var raw_diff := clampf(ground_ys[0] - ground_ys[1], -0.14, 0.14)
		_step_diff = lerpf(_step_diff, raw_diff, 1.0 - exp(-_frame_dt * 14.0))
		if _on_stair or absf(_climb) > 0.04 or absf(_step_diff) > 0.015:
			# Transfer weight laterally and tilt pelvis with the higher foot and climb grade.
			var hip_roll := _step_diff * 0.45
			var hip_pitch := 0.07 * maxf(_climb, 0.0) - 0.04 * maxf(-_climb, 0.0)
			body.basis = Basis.from_euler(Vector3(hip_pitch, 0.0, hip_roll)) * body.basis
			body.origin.x -= _step_diff * 0.09
		skeleton.set_bone_global_pose(pelvis, body)
	var drop := 0.0
	for i: int in legs.size():
		var leg := legs[i]
		var hip := skeleton.get_bone_global_pose(leg.thigh).origin
		var gap := hip - leg.target.origin
		var planar := Vector2(gap.x, gap.z).length()
		# Low, the hips have no room to sink further for a foot that is far off: it is drawn along.
		var room := sqrt(maxf(0.0, reach * reach * 0.99 - pow(maxf(0.0, gap.y - MAX_DIP), 2.0)))
		var max_span := lerpf(reach * (0.62 if stepped_ground else 0.84), room, crouch)
		if planar > max_span:
			var correction := 1.0 - max_span / planar
			leg.target.origin += Vector3(gap.x, 0.0, gap.z) * correction
			if pulled[i]:
				# What it cannot reach any more it lets go of, and does not drag along the ground.
				var off := minf((planar - max_span) * 0.5, 0.012)
				leg.target.origin.y += off
				gap.y -= off
			planar = max_span
		var drop_w := (
			1.0
			if (not stepped_ground or leg.planted)
			else maxf(1.0 - smoothstep(0.0, 0.28, leg.swing_t), smoothstep(0.68, 1.0, leg.swing_t))
		)
		drop = maxf(drop, maxf(0.0, gap.y - sqrt(maxf(0.0, reach * reach * 0.99 - planar * planar))) * drop_w)
	if stepped_ground or _stair_drop > 0.0005:
		_stair_drop = lerpf(_stair_drop, drop, 1.0 - exp(-_frame_dt * 14.0))
		drop = _stair_drop
	else:
		_stair_drop = 0.0
	body.origin.y -= drop
	skeleton.set_bone_global_pose(pelvis, body)
	if stepped_ground:
		# Ensure no swing or elevated foot rises above the lowered hip, which would invert the knee.
		# A crouched swinging foot pitches its heel up ~69 deg (ankle ~0.08 m over toes), so its
		# ankle sits closer to the lowered hip while its sole stays well clear of the tread.
		var swing_margin := lerpf(0.032, 0.008, crouch)
		for leg: Leg in legs:
			var hip_y := skeleton.get_bone_global_pose(leg.thigh).origin.y
			var ceiling := hip_y - (swing_margin if not leg.planted else 0.022)
			if leg.target.origin.y > ceiling:
				leg.target.origin.y = ceiling
	for leg: Leg in legs:
		leg.solve(skeleton, _points(leg))
	if crouch > 0.0:
		var shares: Array[float] = []
		for i in legs.size():
			shares.append(lerpf(Crouch.spare_share(i, crouch), crouch, blend) if _began_low and blend < 1.0 else crouch)
		Crouch.spare(rig, legs, shares)
	for leg: Leg in legs:
		leg.last = last_root * leg.target
	var stepped := _on_stair or absf(ground_ys[0] - ground_ys[1]) > 0.015
	if not stepped and (stopped > 0.0 or (blend < 1.0 and (not carried or _began_low))):
		clear_floor(rig)
		for leg: Leg in legs:
			leg.target = skeleton.get_bone_global_pose(leg.foot)
	# On treads a foot is down when it goes from swinging to bearing (_follow): each is on a height of its own.
	if not _treads:
		_touch(skeleton)
	_prior_body = _body
	_body = skeleton.get_bone_global_pose(pelvis)
	_tracked += 1
	_solved = true


func _rest(leg: Leg) -> Transform3D:
	return leg.ankle_rest.interpolate_with(Crouch.tread(leg.ankle_rest), crouch)


## Crouch.foot on the carried frame: identical to Crouch.foot when walking straight, and turns the
## tread with the body while keeping soles flatter when pivoting in place.
func _crouch_goal(leg: Leg, t: float, support: float) -> Transform3D:
	var low := Crouch.foot(leg.ankle_rest, t, step, support, direction)
	if not carried:
		return low
	var tread := Crouch.tread(leg.ankle_rest)
	var ahead := support * 0.5 - t
	if t > support:
		var u := (t - support) / (2.0 - support)
		ahead = lerpf(-support * 0.5, support * 0.5, u * u * (3.0 - 2.0 * u))
	var flat := Transform3D(tread.basis, tread.origin + direction * step * ahead)
	var stance := _carried(tread, ahead)
	var turning := smoothstep(TURNS, 2.0, absf(_spun))
	var rolls := (1.0 - turning * (1.0 - clampf(step / maxf(Crouch.step_length(speed), 0.01), 0.0, 1.0))) * clampf(direction.z, 0.0, 1.0)
	var offset := flat.affine_inverse() * low
	if rolls < 1.0:
		offset = Transform3D.IDENTITY.interpolate_with(offset, rolls)
	var out := stance * offset
	if rolls < 1.0 and t > support:
		var u := (t - support) / (2.0 - support)
		var lift := Crouch.CLEARS * pow(sin(PI * u), 1.1)
		out.origin.y += maxf(0.0, lift - leg.floor_height(out))
	return out


## The knee goes half as far round as the foot below it, and outwards as the body goes low.
func _points(leg: Leg) -> Vector3:
	var way := Vector3.BACK.lerp(Crouch.knee_way(leg.ankle_rest), crouch)
	if not carried:
		return way
	var out := leg.ankle_rest.basis.x.signed_angle_to(leg.target.basis.x, Vector3.UP)
	return way.rotated(Vector3.UP, out * 0.5)


## The length of a step changes under way, which moves `t` back a little: one that has just come down
## stays down.
func _down_at(leg: Leg, t: float, support: float) -> float:
	return 0.0 if leg.planted and leg.bears > support * 0.5 and t > 1.0 + support * 0.5 else t


## A foot that bears stays where it stands in the world. A lifted one leaves from where it stood and
## has made that up when it comes down.
func _follow(leg: Leg, goal: Transform3D, t: float, support: float) -> Transform3D:
	var into := last_root.affine_inverse()
	var rest := _rest(leg)
	# The length of a step changes under way: one that has just left does not come back for that, and
	# one that was about to come down has, however far on it is.
	var lifted := leg.swinging and t > support * 0.5 and leg.bears > support * 0.5 - 1.0
	leg.bears = support - t
	if t <= support and not lifted:
		if not leg.planted:
			var was_swinging := leg.swinging
			var flat_at := _carried(rest, support * 0.5 - t)
			var world_anchor: Transform3D
			if _tracked == 0 and _began_low:
				var got := into * leg.held
				var turned := Basis(Vector3.UP, goal.basis.x.signed_angle_to(got.basis.x, Vector3.UP))
				world_anchor = last_root * Transform3D(turned * flat_at.basis, got.origin + turned * (flat_at.origin - goal.origin))
			else:
				world_anchor = last_root * flat_at
			if _treads:
				var info := _sample_ground(world_anchor.origin)
				if info.stair and is_finite(info.tread_z):
					# Guide touchdown toward the tread centre so the sole sits flat without
					# overhanging an edge or over-extending the stance, then lock in world space.
					world_anchor.origin.z += clampf(float(info.tread_z) - world_anchor.origin.z, -0.036, 0.036)
					info = _sample_ground(world_anchor.origin)
				leg.plant_y = float(info.y)
				if not leg.swinging:
					leg.ground_y = leg.plant_y
				world_anchor.origin.y = leg.plant_y + leg.ankle_rest.origin.y
			leg.anchor = world_anchor
			leg.swinging = false
			leg.swing_t = 1.0
			leg.planted = true
			if _treads and was_swinging and leg.lifted:
				leg.lifted = false
				landed.append(legs.find(leg))
		var stands := into * leg.anchor
		var over := leg.ankle_rest.basis.x.signed_angle_to(stands.basis.x, Vector3.UP)
		if absf(over) > OVER_FOOT:
			# It turns under the middle of its sole.
			var by := Basis(Vector3.UP, clampf(over, -OVER_FOOT, OVER_FOOT) - over)
			var middle := stands.basis * leg.ankle_rest.basis.inverse() * leg.center() * leg.ankle_rest.origin.y
			stands = Transform3D(by * stands.basis, stands.origin + middle - by * middle)
			leg.anchor = last_root * stands
		var ground_local := 0.0
		if _treads:
			if leg.plant_y > leg.ground_y:
				# Never leave a planted sole buried inside an upper tread.
				leg.ground_y = leg.plant_y
			else:
				var fall_rate := lerpf(24.0, 10.0, crouch)
				leg.ground_y = lerpf(leg.ground_y, leg.plant_y, 1.0 - exp(-_frame_dt * fall_rate))
			ground_local = leg.ground_y - last_root.origin.y
		stands.origin.y = ground_local + leg.ankle_rest.origin.y
		var flat := _carried(rest, support * 0.5 - t)
		goal = stands * flat.affine_inverse() * goal
		# One that stood on its toes goes on doing so, never sinking below its tread.
		goal.origin.y -= minf(0.0, leg.floor_height(goal) - ground_local)
		return goal
	if not leg.swinging or t <= support:
		leg.swinging = true
		leg.planted = false
		var from := into * leg.held
		leg.lag = from.origin - goal.origin
		leg.lag_turn = goal.basis.x.signed_angle_to(from.basis.x, Vector3.UP)
		if _treads:
			leg.lifted = true
			leg.lift_y = leg.plant_y
			leg.swing_end_y = NAN
	var through := maxf(t - support, 0.0) / (2.0 - support)
	leg.swing_t = through
	var left := 1.0 - smoothstep(0.12, 0.85, through)
	var stood := into * leg.anchor
	stood = stood * _carried(rest, support * 0.5 - t).affine_inverse() * goal
	var was_z := goal.origin.z
	goal.origin += Vector3(leg.lag.x, 0.0, leg.lag.z) * left
	# A swinging foot shifted ahead under the hip lies flatter so Crouch.spare() need not lift the hips.
	if crouch > 0.0 and goal.origin.z > was_z:
		var axes := goal.basis * leg.ankle_rest.basis.inverse()
		var pitch := axes.get_euler().x
		var ahead := clampf((goal.origin.z - was_z) / FLATTER, 0.0, 1.0) * smoothstep(0.0, 0.5, crouch)
		if pitch > 0.0 and ahead > 0.0:
			var toes := Crouch.TOES_PIVOT * leg.ankle_rest.origin.y
			var flatter := Basis(axes.x.normalized(), -pitch * ahead)
			goal = Transform3D(flatter * goal.basis, goal.origin + axes * toes - flatter * axes * toes)
	# Keep lag clearance without double-lifting a foot Crouch.foot already lifted; upright stays unchanged.
	var lag_clear := minf(lerpf(0.03, Crouch.CLEARS, crouch), leg.lag.length() * 0.4) * smoothstep(0.0, 0.2, through) * (1.0 - smoothstep(0.75, 1.0, through))
	goal.origin.y += lerpf(lag_clear, maxf(0.0, lag_clear - leg.floor_height(goal)), crouch)
	goal.basis = Basis(Vector3.UP, leg.lag_turn * left) * goal.basis
	# Until it is off the ground it stays where it stood.
	var stays := 1.0 - smoothstep(0.0, 0.12, through)
	stood.origin.y = goal.origin.y
	goal = goal.interpolate_with(stood, stays)
	if _treads:
		var land_world := last_root * _carried(rest, support * 0.5)
		var land_info := _sample_ground(land_world.origin)
		if land_info.stair and is_finite(land_info.tread_z):
			land_world.origin.z += clampf(float(land_info.tread_z) - land_world.origin.z, -0.036, 0.036)
			land_info = _sample_ground(land_world.origin)
		var start_g := leg.lift_y
		# Clamp landing elevation to one riser (0.13 m) of the body's current ground so both
		# upright and crouched stair walks keep pace across treads without lagging a full riser
		# behind at touchdown. Rate-limit mid-swing shifts so turning across a riser never snaps
		# the foot or pelvis in one frame.
		var raw_end_g := clampf(float(land_info.y), last_root.origin.y - 0.13, last_root.origin.y + 0.13)
		if is_finite(leg.swing_end_y):
			leg.swing_end_y = move_toward(leg.swing_end_y, raw_end_g, maxf(0.85, speed * 2.0) * _frame_dt)
		else:
			leg.swing_end_y = raw_end_g
		var end_g := leg.swing_end_y
		var dy := end_g - start_g
		var extra_lift := maxf(0.0, goal.origin.y - leg.ankle_rest.origin.y)
		var world_g := lerpf(start_g, end_g, through)
		var base_g := world_g
		if dy > 0.015:
			# Climbing up: lift knee and foot early to clear the upper tread's riser cleanly.
			base_g = lerpf(start_g, end_g, smoothstep(0.06, 0.74, through))
			world_g = base_g + 0.020 * sin(PI * through)
			extra_lift *= 0.22
		elif dy < -0.015:
			# Stepping down: clear the current tread's nose first, then lower smoothly onto the next.
			base_g = lerpf(start_g, end_g, smoothstep(0.28, 0.96, through))
			world_g = base_g + 0.014 * sin(PI * through)
			extra_lift *= 0.28
		leg.ground_y = base_g
		var local_g := world_g - last_root.origin.y
		# Keep an upright swing ankle below the hip so 2-bone IK never flips upward, without
		# pushing a toe-pitched crouched sole below its ground clearance (Crouch.spare lifts hips).
		var max_ankle_y := (_pelvis_ground_y - last_root.origin.y) + leg.hip_rest.origin.y - 0.072
		var clear := smoothstep(0.0, 0.12, through) * lerpf(0.012, 0.004, smoothstep(0.88, 1.0, through))
		var min_clear_y := local_g + clear + (goal.origin.y - leg.floor_height(goal))
		var swing_cap := maxf(max_ankle_y, min_clear_y) if crouch > 0.0 else max_ankle_y
		goal.origin.y = minf(local_g + leg.ankle_rest.origin.y + extra_lift, swing_cap)
		goal.origin.y = minf(goal.origin.y + maxf(0.0, clear - (leg.floor_height(goal) - local_g)), swing_cap)
		return goal
	# Until it comes down it is clear of the ground, also with its toe.
	var clear := smoothstep(0.0, 0.12, through) * lerpf(0.012, 0.004, smoothstep(0.88, 1.0, through))
	goal.origin.y += maxf(0.0, clear - leg.floor_height(goal))
	return goal


## 固定するのは靴底を水平に戻したときの位置と向き。かかとからつま先への回転は残す。
func _plant(leg: Leg, goal: Transform3D, t: float, support: float, blend: float, hip: Vector3) -> Transform3D:
	var world := last_root
	var center := wrapf(t - support * 0.5, -1.0, 1.0)
	if stopped > 0.0:
		var settle := smoothstep(0.0, 0.055 if absf(center) <= 0.5 else 0.10, stopped)
		goal.basis = goal.basis.slerp(leg.ankle_rest.basis, settle)
		goal.origin.y = lerpf(goal.origin.y, leg.ankle_rest.origin.y, settle)
		goal.origin.z *= 1.0 - settle * 0.10
	var contact := (
		stopped <= 0.0
		and absf(center) <= maxf(support * 0.5, 0.5 - 2.0 * landing / period)
		and blend >= 0.99
	)
	if t > support or _tracked == 0 or (leg.planted and crouch > 0.5):
		leg.low = crouch > 0.5
	var low := leg.low
	if low and blend < 0.99 and from_rest and stopped <= 0.0:
		contact = t <= support
	if contact:
		var flat := leg.ankle_rest.interpolate_with(Crouch.tread(leg.ankle_rest), crouch)
		flat.origin -= direction * step * center
		if not leg.planted and (low and (pivot > 0.0 or blend < 0.99 or _tracked == 0) or leg.bore_low):
			# It comes down where it has got to.
			var got := world.affine_inverse() * leg.last
			var turned := Basis(Vector3.UP, goal.basis.x.signed_angle_to(got.basis.x, Vector3.UP))
			leg.anchor = world * Transform3D(turned * flat.basis, got.origin + turned * (flat.origin - goal.origin))
			leg.planted = true
		var previous := world.affine_inverse() * leg.anchor
		if leg.planted and (low or leg.bore_low or previous.origin.distance_to(flat.origin) < reach * 0.8):
			previous.origin.y = flat.origin.y
			if low:
				previous = _turned_along(leg, previous, flat, t > Crouch.ROLLS)
				# Legs do not cross: it is drawn along, but no faster than the body goes.
				var side := signf(leg.ankle_rest.origin.x)
				previous.origin.x += side * clampf(CROSSES - previous.origin.x * side, 0.0, frame_distance)
				leg.anchor = world * previous
			leg.strays = previous * flat.affine_inverse()
			goal = _strayed(leg, leg.strays, goal, hip)
		else:
			leg.anchor = world * flat
			leg.strays = Transform3D.IDENTITY
	elif leg.bore_low and (t > support or stopped > 0.0):
		var back := smoothstep(0.0, 0.8, (t - support) / (2.0 - support))
		goal = _strayed(leg, leg.strays.interpolate_with(Transform3D.IDENTITY, back), goal, hip)
	var behind := false
	if (pivot > 0.0 or leg.behind) and blend >= 0.99 and frame_distance > 0.0 and not (low and contact):
		var start := world.affine_inverse() * leg.last
		var shift := goal.origin - start.origin
		shift.y = 0.0
		# 踏み直しに必要な距離は脚の長さにもよる。低速でも遊脚より速くは送らない。
		var transfer := clampf(30.0 * reach / speed, 1.4, 2.0)
		# Off faster out of a low walk, no foot is ahead of the longer steps.
		var gone := frame_distance if crouch <= 0.0 else minf(frame_distance, speed * _frame_dt)
		var limit := gone * (transfer if contact else lerpf(2.3, SWINGS, crouch))
		var excess := shift.length() - limit
		if excess > 0.0:
			behind = leg.bore_low
			goal.origin += shift.limit_length(limit) - shift
			var lift := minf(0.008, excess)
			if contact:
				goal = _release(leg, goal, excess, lift)
			else:
				goal.origin.y += (
					lift * (1.0 - smoothstep(0.0, 0.02, goal.origin.y - leg.ankle_rest.origin.y))
				)
			contact = false
		if not contact:
			var yaw := start.basis.x.signed_angle_to(goal.basis.x, Vector3.UP)
			var rate := 1.2 * frame_distance / reach
			goal.basis = Basis(Vector3.UP, clampf(yaw, -rate, rate) - yaw) * goal.basis
	if contact:
		leg.bore_low = crouch > 0.0 or (leg.planted and leg.bore_low)
	leg.planted = contact
	leg.behind = behind
	return goal


## `goal` of a foot that stands off its way. Further ahead than it would be there, it lies flatter on
## its toes: with the heel up so near under the hip the leg would have no room. Never flattens a foot
## that doing so would push out of the leg's reach.
func _strayed(leg: Leg, strays: Transform3D, goal: Transform3D, hip: Vector3) -> Transform3D:
	var out := strays * goal
	var axes := out.basis * leg.ankle_rest.basis.inverse()
	var pitch := axes.get_euler().x
	var ahead := clampf((out.origin.z - goal.origin.z) / FLATTER, 0.0, 1.0) * smoothstep(0.0, 0.5, crouch)
	if pitch <= 0.0 or ahead <= 0.0:
		return out
	var toes := Crouch.TOES_PIVOT * leg.ankle_rest.origin.y
	var flatter := Basis(axes.x.normalized(), -pitch * ahead)
	var flat_origin := out.origin + axes * toes - flatter * axes * toes
	var now_far := out.origin.distance_to(hip)
	var flat_far := flat_origin.distance_to(hip)
	var limit := maxf(now_far, reach * 0.92)
	if flat_far > limit and flat_far > now_far + 0.0001:
		ahead *= clampf((limit - now_far) / (flat_far - now_far), 0.0, 1.0)
		flatter = Basis(axes.x.normalized(), -pitch * ahead)
		flat_origin = out.origin + axes * toes - flatter * axes * toes
	return Transform3D(flatter * out.basis, flat_origin)


## A foot that bears turns with the body, once the leg is twisted as far as it goes, over its heel
## until it has `rolled` down and over its toes from then on.
func _turned_along(leg: Leg, stands: Transform3D, flat: Transform3D, rolled: bool) -> Transform3D:
	var twist := flat.basis.x.signed_angle_to(stands.basis.x, Vector3.UP)
	var most := 2.0 * frame_distance / reach
	var over := clampf(twist - clampf(twist, -MAX_TWIST, MAX_TWIST), -most, most)
	var high := leg.ankle_rest.origin.y
	var holds: Vector3 = stands.origin + stands.basis * leg.ankle_rest.basis.inverse() * Vector3(0.5 * signf(leg.ankle_rest.origin.x), 0.0, 2.5 if rolled else -1.5) * high
	var turn := Basis(Vector3.UP, -over)
	return Transform3D(turn * stands.basis, holds + turn * (stands.origin - holds))


## 届かなくなった支持足は、荷重していた側の縁を残して足首を返す。
func _release(leg: Leg, goal: Transform3D, excess: float, lift: float) -> Transform3D:
	var rest := leg.ankle_rest
	var pitch := (goal.basis * rest.basis.inverse()).get_euler().x
	var roll := minf(1.0, excess / reach) * 0.45
	var angle := maxf(absf(pitch), roll) * (1.0 if pitch >= 0.0 else -1.0)
	var edge := rest.origin.y * (2.5 if angle > 0.0 else -1.5)
	goal.basis = Basis(Vector3.RIGHT, angle) * rest.basis
	goal.origin.y = rest.origin.y * cos(angle) + edge * sin(angle) + 0.0005 + lift
	return goal


## 減速中はかかと・つま先を含めて床を判定する。靴底は足首の高さを 1 として幅 3、奥行き 4。
func clear_floor(rig: Rig, ground_weight: float = 0.0) -> void:
	var skeleton := rig.skeleton
	var lowest := INF
	for leg: Leg in legs:
		var ankle := skeleton.get_bone_global_pose(leg.foot)
		lowest = minf(lowest, leg.floor_height(ankle))
	if lowest < 0.0 or ground_weight > 0.0:
		var pelvis := skeleton.get_bone_parent(legs[0].thigh)
		var body := skeleton.get_bone_global_pose(pelvis)
		body.origin.y -= lowest if lowest < 0.0 else minf(lowest, 0.033) * ground_weight
		skeleton.set_bone_global_pose(pelvis, body)


func _trajectory(leg: Leg, t: float, support: float, run: float, fast: float) -> Transform3D:
	var target := leg.ankle_rest
	var span := step * support
	var z := span * 0.5 - step * t
	var ahead := support * 0.5 - t
	var high := 0.0
	var lift := 0.0
	var pitch := 0.0
	# ジョグでは膝が伸び切る前から足首を返す。旋回中と高速走では接地を優先する。
	var lead := 0.04 * run * (1.0 - pivot) * (1.0 - fast) * float(not carried)
	if t < lead:
		t += 2.0
	if t > support - lead:
		var u := (t - support) / (2.0 - support)
		var edge := minf(u, 1.0 - u) * (2.0 - support)
		var roll := clampf(0.5 - 2.0 * landing / period - support * 0.5, 0.065, 0.15)
		var back := u < 0.5
		var dir := 1.0 if back else -1.0
		var rise := smoothstep(-lead, roll * 1.15, edge)
		var ankle := leg.ankle_rest.origin.y
		# つま先と踵は足首から前に 2.5、後ろに 1.5 ボクセル。
		var sole_edge := ankle * (2.5 if back else -1.5)
		pitch = dir * (0.15 + 0.44 * run) * rise * (1.0 - smoothstep(0.12, 0.5, minf(u, 1.0 - u)))
		var arc := smoothstep(0.0, 0.5, minf(u, 1.0 - u))
		var sweep := minf(edge, roll)
		z = (
			-dir
			* (span * 0.5 + step * sweep)
			* (1.0 - smoothstep(roll, (2.0 - support) * 0.5, edge))
		)
		ahead = z / step
		high = minf(u, 1.0 - u)
		z += sole_edge * (1.0 - cos(pitch)) + ankle * sin(pitch)
		lift = sole_edge * sin(pitch) + ankle * (cos(pitch) - 1.0)
		lift += 0.0075 * smoothstep(roll * 0.70, roll * 1.3, edge)
		var clearance := 0.018 + 0.014 * run + 0.005 * fast
		lift += clearance * smoothstep(0.35, 1.0, arc)
	if carried:
		# The heel and the toe are rolled over only as far as the body goes the way it points.
		var rolls := clampf(speed * direction.z / 1.2, 0.0, 1.0)
		var stance := _carried(target, ahead)
		stance.origin += direction * (z - ahead * step) * rolls
		stance.origin.y += 0.0005 + lerpf(0.03 * smoothstep(0.0, 1.0, 7.0 * high), lift, rolls)
		stance.basis = stance.basis * target.basis.inverse() * Basis(Vector3.RIGHT, pitch * rolls) * target.basis
		return stance
	target.origin += direction * z
	target.origin.y += 0.0005 + lift
	target.basis = Basis(Vector3.RIGHT, pitch) * target.basis
	return target


## 歩きでは上体を起こし、腰と逆向きに肩を送る。肘は上腕より少し遅れて戻る。
## 手に持った武器の握りは保ち、空いた手だけを振る。胸と頭は、何を持っていても脚に合わせる。
func _walk_swing(rig: Rig, phase: float, clip: String, held: bool, free_left: bool = true) -> void:
	var weight := (
		smoothstep(0.0, 1.0, _walk_weight) * minf(swing_blend, smoothstep(0.0, 0.12, elapsed))
	)
	var stair_life := clampf(absf(_climb) * 1.4 + (0.6 if _on_stair else 0.0), 0.0, 1.0)
	if weight <= 0.0 and stair_life <= 0.0 or clip != "Run_Forward":
		return
	var angle := TAU * phase / period
	var pace := sqrt(speed * speed + (_climb * speed) * (_climb * speed)) if _on_stair else speed
	var swing := clampf(pace / (0.72 if _on_stair else 0.8), 0.45 if _on_stair else 0.35, 1.25 if _on_stair else 1.2)
	var torso_w := maxf(weight, stair_life * 0.85)
	var basis := rig.skeleton.get_bone_global_rest(rig.skeleton.find_bone("chest")).basis
	var turn := (-0.105 - 0.04 * stair_life) * cos(angle - 0.16) * swing
	# Climbing leans the torso into the steps; descending braces slightly upright while the head
	# looks down at the treads so upper body and head live with the legs.
	var climb_lean := 0.20 * maxf(_climb, 0.0) - 0.07 * maxf(-_climb, 0.0)
	var bob := (-0.012 - 0.014 * stair_life) * cos(angle * 2.0)
	var lean := 0.06 + climb_lean + bob
	var tilt := (0.03 + 0.02 * stair_life) * sin(angle - 0.20) * swing - _step_diff * 0.38
	var chest := Basis.from_euler(Vector3(lean, turn, tilt)) * basis
	var head_pitch := -0.15 * maxf(_climb, 0.0) + 0.22 * maxf(-_climb, 0.0) + 0.025 * sin(angle * 2.0) * stair_life
	var head_yaw := turn * lerpf(0.20, 0.24, stair_life)
	var head_roll := -tilt * 0.35 * stair_life
	var head := Basis.from_euler(Vector3(head_pitch, head_yaw, head_roll)) * basis
	_blend_joint(rig, "chest", _body.basis.inverse() * chest, torso_w)
	_blend_joint(rig, "head", chest.inverse() * head, torso_w)
	if weight > 0.0:
		if free_left:
			_swing_arm(rig, rig.arm_l_bones, -1.0, angle, swing, weight)
			_blend_joint(rig, rig.arm_l_fist_bone, Basis.IDENTITY, weight)
		if not held:
			_swing_arm(rig, rig.arm_r_bones, 1.0, angle, swing, weight)
			_blend_joint(rig, rig.arm_r_fist_bone, Basis.IDENTITY, weight)


func _swing_arm(
	rig: Rig, chain: Array[String], side: float, angle: float, swing: float, weight: float
) -> void:
	var forward := side * cos(angle - 0.25) * swing
	var lift := side * cos(angle - 0.55) * swing
	var upper := Vector3(0.06 - 0.245 * forward, -0.24 * side, 0.09 * side)
	var elbow := Vector3(-0.11 - 0.08 * lift, 0.0, 0.045 * side)
	_blend_joint(rig, chain[1], Basis.from_euler(upper), weight)
	_blend_joint(rig, chain[0], Basis.from_euler(elbow), weight)


func _blend_joint(rig: Rig, bone: String, target: Basis, weight: float) -> void:
	var idx := rig.skeleton.find_bone(bone)
	var base: Quaternion = rig.pose.base_rotation(idx)
	var layered := rig.skeleton.get_bone_pose_rotation(idx)
	var goal := target.orthonormalized().get_rotation_quaternion()
	rig.skeleton.set_bone_pose_rotation(
		idx, (layered * base.inverse() * base.slerp(goal, weight)).normalized()
	)
	_swung[idx] = rig.pose.base_rotation(idx)
