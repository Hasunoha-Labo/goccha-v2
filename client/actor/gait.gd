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

const TRANSFER_TIME := 0.25
## 引き継ぎで腰を脚に合わせ終える時間の割合。腰の回転の惰性もここで止まる。
const CARRY_END := 0.68
## 待機へ移るときは、止まった足を床で引きずらず、一歩ずつ持ち上げて待機の位置へ置き直す [秒]。
## 上体のクロスフェードもこの長さに合わせ、足と一緒に収める。
const STEP_TIME := 0.32
const FIRST_STEP := Vector2(0.0, 0.17)
const SECOND_STEP := Vector2(0.14, STEP_TIME)
const MAX_TWIST := 0.6
const MAX_DIP := 0.012
const FLATTEN_TIME := 0.06
## 減速するときに、歩幅と姿勢を決める速度を実際の速度へ寄せる時定数 [秒]。止まる前の端数の tick で
## 速度が段差で落ちても、姿勢は段差なく変わる。加速はすぐ追う（旋回の踏み替えを遅らせない）。
## 位相も同じ歩幅で進めるので、接地中の足は速度が変わる間も地面と同じ速さで後ろへ送られる。
const PACE_TIME := 0.1
const ACTIVITY_GAITS := ["Walk_Relaxed", "Sneak_Move", "Flee_Run"]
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
	var planted := false
	var target: Transform3D
	var start_hip: Basis
	var start_knee: Quaternion
	var start_ankle: Transform3D
	var home: Transform3D

	func _init(bones: Skeleton3D, chain: Array[String]) -> void:
		thigh = bones.find_bone(chain[2])
		shin = bones.find_bone(chain[1])
		foot = bones.find_bone(chain[0])
		hip_rest = bones.get_bone_global_rest(thigh)
		knee_rest = bones.get_bone_global_rest(shin)
		ankle_rest = bones.get_bone_global_rest(foot)
		upper = knee_rest.origin - hip_rest.origin
		lower = ankle_rest.origin - knee_rest.origin

	func floor_height(ankle: Transform3D) -> float:
		var axes := ankle.basis * ankle_rest.basis.inverse()
		var center := Vector3(signf(ankle_rest.origin.x) * 0.5, -1.0, 0.5)
		var edge := (axes * center).y - 1.5 * absf(axes.x.y) - 2.0 * absf(axes.z.y)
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

	func solve(bones: Skeleton3D) -> void:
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
		var bend := Vector3.BACK.slide(axis).normalized()
		var knee := hip + axis * along + bend * sqrt(maxf(0.0, a * a - along * along))
		target.origin = hip + axis * d
		var thigh_rot := Quaternion(upper.normalized(), (knee - hip).normalized())
		var shin_rot := Quaternion(lower.normalized(), (target.origin - knee).normalized())
		bones.set_bone_global_pose(thigh, Transform3D(Basis(thigh_rot) * hip_rest.basis, hip))
		bones.set_bone_global_pose(shin, Transform3D(Basis(shin_rot) * knee_rest.basis, knee))
		bones.set_bone_global_pose(foot, target)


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
var frame_distance := 0.0
var direction := Vector3.BACK
var pivot := 0.0
var stopped := 0.0
var active := false
var from_rest := false
var swing_blend := 1.0
var _walk_weight := 0.0
var _crouch_target := 0.0
var _crouch := 0.0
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
var _home_body: Transform3D
var _extra_height := 0.0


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
	_crouch_target = 1.0 if clip == "Sneak_Move" else 0.0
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
	stopped = stopped + delta if distance <= 0.0 else 0.0
	_frame_dt = delta
	_swung_prior = _swung
	_swung = {}
	if entering:
		_tracked = 0
		elapsed = 0.0
		pivot = 0.0
		direction = Vector3.BACK
		for leg: Leg in legs:
			leg.planted = false
		if from_rest:
			# 待機中は両足が腰の下。選んだ側の支持中央から踏み出す。
			phase = (
				(floorf((phase + phase_offset) * 2.0 / period) + 0.5) * period * 0.5 - phase_offset
			)
	var moved := world.origin - last_root.origin
	moved.y = 0.0
	if active and not entering and moved.length_squared() > 0.000001:
		direction = world.basis.orthonormalized().inverse() * moved.normalized()
		var turning := 1.0 - smoothstep(0.6, 0.98, direction.z)
		pivot = maxf(turning, pivot - delta * 9.0)
		# 胴が追いつくまでは進行方向と正面の間へ小さく踏み込む。
		direction = direction.lerp(Vector3.BACK, pivot * 0.3)
	active = true
	frame_distance = distance
	last_root = world
	elapsed += delta
	if distance > 0.0:
		var measured := distance / maxf(delta, 0.00001)
		var easing := 1.0 if entering or measured > speed else 1.0 - exp(-delta / PACE_TIME)
		speed = lerpf(speed, measured, easing)
		_crouch = _crouch_target if entering else move_toward(_crouch, _crouch_target, delta * 6.0)
		step = step_length(speed) * stride_mult * lerpf(1.0, 0.86, _crouch)
		var target := 1.0 - smoothstep(0.8, 1.9, speed)
		_walk_weight = target if entering else move_toward(_walk_weight, target, delta * 8.0)
	if entering or distance <= 0.0:
		return phase
	return phase + period * distance / (2.0 * step)


func apply(rig: Rig, phase: float, clip: String = "Run_Forward", held: bool = true) -> void:
	if step <= 0.0:
		return
	if _extra_height != rig.extra_leg_height():
		_fit_legs(rig.extra_leg_height())
	_solve_feet(rig, phase + phase_offset)
	_walk_swing(rig, phase, clip, held)


func deactivate() -> void:
	active = false
	_swung = {}
	_swung_prior = {}


## 直前の 2 回の更新で腕振りが書いた骨の角速度（ボーン番号 → 角速度）。クリップの速度の代わりに使う。
func swing_spins() -> Dictionary:
	var spins := {}
	for idx: int in _swung:
		if _swung_prior.has(idx):
			var prior: Quaternion = _swung_prior[idx]
			var now: Quaternion = _swung[idx]
			spins[idx] = RigPose.spin(prior, now, _frame_dt)
	return spins


func is_stepping() -> bool:
	return _stepping and not _transfer_clip.is_empty()


func cancel_transfer() -> void:
	_transfer_clip = ""


## stepping なら、足を引きずらず一歩ずつ置き直す（待機へ移るとき）。
func begin_transfer(rig: Rig, clip: String, stepping: bool = false) -> void:
	active = false
	if not _solved:
		return
	_transfer_clip = clip
	_transfer_time = 0.0
	_stepping = stepping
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


## 置き直す先。クロスフェードを重ねる前の、次のクリップそのままの腰と足首を覚える。
func aim_steps(rig: Rig, clip: String) -> void:
	if not _stepping or clip != _transfer_clip:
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
	if clip != _transfer_clip or transfer_elapsed >= duration:
		if not sample_only:
			cancel_transfer()
		return
	if not sample_only:
		_transfer_time = transfer_elapsed
	if _stepping:
		_step_in(rig, world, transfer_elapsed)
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


func _step_in(rig: Rig, world: Transform3D, at: float) -> void:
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
	for i: int in legs.size():
		var leg := legs[i]
		var start_ankle := (local * leg.start_ankle).orthonormalized()
		leg.target = _step_target(leg, start_ankle, at, i == _support)
		var hip := body * skeleton.get_bone_pose(leg.thigh).origin
		var gap := hip - leg.target.origin
		# 置いた足に脚が届かないときは、しゃがみ込ませず、足のほうを寄せる。
		var lowest := maxf(
			0.0, minf(_body.origin.y, _home_body.origin.y) - MAX_DIP - body.origin.y + gap.y
		)
		var span := sqrt(maxf(0.0, reach * reach * 0.99 - lowest * lowest))
		var planar := Vector2(gap.x, gap.z).length()
		if planar > span:
			leg.target.origin += Vector3(gap.x, 0.0, gap.z) * (1.0 - span / planar)
			planar = span
		drop = maxf(drop, gap.y - sqrt(maxf(0.0, reach * reach * 0.99 - planar * planar)))
	body.origin.y -= drop * (1.0 - smoothstep(0.8, 1.0, at / STEP_TIME))
	skeleton.set_bone_global_pose(pelvis, body)
	var upper_body := skeleton.get_bone_global_pose(chest)
	upper_body.basis = chest_basis
	skeleton.set_bone_global_pose(chest, upper_body)
	for leg: Leg in legs:
		leg.reach_to(skeleton, leg.target, carry)


func _step_target(leg: Leg, start: Transform3D, at: float, second: bool) -> Transform3D:
	var span := SECOND_STEP if second else FIRST_STEP
	var t := smoothstep(span.x, span.y, at)
	var travel := Vector2(leg.home.origin.x - start.origin.x, leg.home.origin.z - start.origin.z)
	var raised := maxf(0.0, start.origin.y - leg.home.origin.y)
	var settle := smoothstep(lerpf(span.x, span.y, 0.4), span.y, at)
	var landed := 0.0
	if second:
		# 支える足は、まず床に付けて体重を受ける。つま先で立つ足は、踏み出すまでかかとを上げておく。
		var gap := leg.floor_height(start)
		var flatten := smoothstep(0.0, FLATTEN_TIME, at)
		settle = lerpf(flatten, settle, smoothstep(0.004, 0.02, raised - gap))
		landed = gap * flatten
	var clearance := clampf(travel.length() * 0.25, 0.006, 0.03)
	var lift := clearance if second else maxf(0.0, clearance - raised * 0.5)
	var ankle := start
	ankle.basis = start.basis.slerp(leg.home.basis, maxf(t, settle))
	ankle.origin = start.origin.lerp(leg.home.origin, t)
	ankle.origin.y = (
		lerpf(start.origin.y - landed, leg.home.origin.y, settle)
		+ lift * pow(sin(PI * clampf(inverse_lerp(span.x, span.y, at), 0.0, 1.0)), 2.0)
	)
	return ankle


func _solve_feet(rig: Rig, phase: float) -> void:
	var skeleton := rig.skeleton
	var pelvis := skeleton.get_bone_parent(legs[0].thigh)
	# 表情変更などで停止中に再評価しても、接地点や旋回の補正を二度進めない。
	if _solved:
		skeleton.set_bone_global_pose(pelvis, _body)
		for leg: Leg in legs:
			leg.solve(skeleton)
		return
	var blend := smoothstep(0.0, 0.085, elapsed)
	var run := smoothstep(0.8, 1.9, speed)
	var fast := smoothstep(2.4, 3.6, speed)
	# 一歩を時間の単位にする。両脚支持を許す歩行と、滞空を含む走行を同じ脚長から決める。
	var support := minf(1.14, reach * 1.42 / step)
	var time := phase * 2.0 / period - 0.5 + support * 0.5
	var body := skeleton.get_bone_global_pose(pelvis)
	var rest := skeleton.get_bone_global_rest(pelvis)
	rest.origin.y += _extra_height
	var amplitude := lerpf(lerpf(0.40, 1.0, run), 1.0, _crouch)
	body.basis = body.basis.slerp(rest.basis, (1.0 - amplitude) * blend)
	# 歩きでも振り出す脚に合わせて骨盤を回す。両脚支持で膝が伸び切る前から腰を下げる。
	var offset := deg_to_rad(lerpf(8.0, 2.0, _crouch)) * cos(phase * TAU / period) * blend
	body.basis = Basis(Vector3.UP, offset) * body.basis
	body.origin.x *= lerpf(1.0, amplitude, blend)
	var rise := 0.5 + 0.5 * cos(TAU * (time - 0.5 * support))
	var height := (
		rest.origin.y - reach * lerpf(0.22, 0.26, run) + reach * rise * lerpf(0.10, 0.075, run)
	)
	height = lerpf(height, rest.origin.y - reach * (0.31 - 0.025 * rise), _crouch)
	body.origin.y = lerpf(body.origin.y, height, blend)
	skeleton.set_bone_global_pose(pelvis, body)
	var drop := 0.0
	for i: int in legs.size():
		var leg := legs[i]
		var t := fposmod(time - i, 2.0)
		var goal := _trajectory(leg, t, support, run, fast)
		var weight := 1.0 if from_rest and t <= support else blend
		goal = _plant(leg, goal, t, support, weight)
		leg.target = skeleton.get_bone_global_pose(leg.foot).interpolate_with(goal, weight)
		var hip := skeleton.get_bone_global_pose(leg.thigh).origin
		var gap := hip - leg.target.origin
		var planar := Vector2(gap.x, gap.z).length()
		var max_span := reach * 0.84
		if planar > max_span:
			var correction := 1.0 - max_span / planar
			leg.target.origin += Vector3(gap.x, 0.0, gap.z) * correction
			planar = max_span
		drop = maxf(drop, gap.y - sqrt(reach * reach * 0.99 - planar * planar))
	body.origin.y -= drop
	skeleton.set_bone_global_pose(pelvis, body)
	for leg: Leg in legs:
		leg.solve(skeleton)
		leg.last = last_root * leg.target
	if stopped > 0.0 or blend < 1.0:
		clear_floor(rig)
		for leg: Leg in legs:
			leg.target = skeleton.get_bone_global_pose(leg.foot)
	_prior_body = _body
	_body = skeleton.get_bone_global_pose(pelvis)
	_tracked += 1
	_solved = true


## 固定するのは靴底を水平に戻したときの位置と向き。かかとからつま先への回転は残す。
func _plant(leg: Leg, goal: Transform3D, t: float, support: float, blend: float) -> Transform3D:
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
	if contact:
		var flat := leg.ankle_rest
		flat.origin -= direction * step * center
		var previous := world.affine_inverse() * leg.anchor
		if leg.planted and previous.origin.distance_to(flat.origin) < reach * 0.8:
			previous.origin.y = flat.origin.y
			goal = previous * flat.affine_inverse() * goal
		else:
			leg.anchor = world * flat
	if pivot > 0.0 and blend >= 0.99 and frame_distance > 0.0:
		var start := world.affine_inverse() * leg.last
		var shift := goal.origin - start.origin
		shift.y = 0.0
		# 踏み直しに必要な距離は脚の長さにもよる。低速でも遊脚より速くは送らない。
		var transfer := clampf(30.0 * reach / speed, 1.4, 2.0)
		var limit := frame_distance * (transfer if contact else 2.3)
		var excess := shift.length() - limit
		if excess > 0.0:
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
	leg.planted = contact
	return goal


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
	var lift := 0.0
	var pitch := 0.0
	# ジョグでは膝が伸び切る前から足首を返す。旋回中と高速走では接地を優先する。
	var lead := 0.04 * run * (1.0 - pivot) * (1.0 - fast)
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
		z += sole_edge * (1.0 - cos(pitch)) + ankle * sin(pitch)
		lift = sole_edge * sin(pitch) + ankle * (cos(pitch) - 1.0)
		lift += 0.0075 * smoothstep(roll * 0.70, roll * 1.3, edge)
		var clearance := lerpf(0.018 + 0.014 * run + 0.005 * fast, 0.011, _crouch)
		lift += clearance * smoothstep(0.35, 1.0, arc)
	target.origin += direction * z
	target.origin.y += 0.0005 + lift
	target.basis = Basis(Vector3.RIGHT, pitch) * target.basis
	return target


## 歩きでは上体を起こし、腰と逆向きに肩を送る。肘は上腕より少し遅れて戻る。
## 手に持った武器の握りは保ち、空いた手だけを振る。
func _walk_swing(rig: Rig, phase: float, clip: String, held: bool) -> void:
	var weight := (
		smoothstep(0.0, 1.0, _walk_weight) * minf(swing_blend, smoothstep(0.0, 0.12, elapsed))
	)
	if weight <= 0.0 or clip != "Run_Forward":
		return
	var angle := TAU * phase / period
	var swing := clampf(speed / 0.8, 0.35, 1.2)
	if not held:
		var basis := rig.skeleton.get_bone_global_rest(rig.skeleton.find_bone("chest")).basis
		var turn := -0.105 * cos(angle - 0.16) * swing
		var lean := 0.06 - 0.012 * cos(angle * 2.0)
		var tilt := 0.03 * sin(angle - 0.20) * swing
		var chest := Basis.from_euler(Vector3(lean, turn, tilt)) * basis
		var head := Basis(Vector3.UP, turn * 0.20) * basis
		_blend_joint(rig, "chest", _body.basis.inverse() * chest, weight)
		_blend_joint(rig, "head", chest.inverse() * head, weight)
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
