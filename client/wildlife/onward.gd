extends RefCounted
## Moves one wildlife body (#140, #74) from nothing but what the rules hand out, which is how fast it goes, where
## it is headed and what it is at (`feeding`, `looking`, `low` or nothing). Which motion that is comes from the list: a body that has no run hurries in its walk,
## and one that does not feed rests. Nothing here knows what an animal is.

const Turns := preload("res://wildlife/turns.gd")
const Rhythm := preload("res://wildlife/rhythm.gd")
const Blow := preload("res://wildlife/blow.gd")
const Mouth := preload("res://actor/mouth.gd")
## Slower than this it stands [m/s].
const STANDS := 0.05
## It falls out of the run at so much of the speed at which it falls into it, or it would change to and fro on the edge.
const KEEPS := 0.8
## No walk is played quicker than so much of its own speed: what rises and falls in it would no longer fit the time it has.
const HURRIED := 1.5
## How long it takes from one motion into another [s]: startled it is quick, and it settles in its own time.
const FADE := 0.25
const STARTS := 0.14
const GOES := ["move", "stalk", "run"]
## Upper-body joints overlaid when a running bite plays on top of locomotion.
const BITE_JOINTS := ["chest", "neck", "nape", "head", "jaw", "ear_l", "ear_r"]
## How long it takes to raise the head into a carrying stance after clamping onto prey [s].
const HOLD_RAISE_SEC := 0.28
## How long head aiming eases back out after a missed bite [s].
const MISS_EASE_SEC := 0.22
## How far trunk, head and tail go into a turn for every degree a second, and the most [degrees].
const LEADS := {"chest": 0.02, "neck": 0.06, "head": 0.08, "tail": -0.16}
const MOST := 20.0
## It leans into a turn as whoever runs has to: so many degrees for every m/s² that the turn takes, and the most. The hips go over by as much of it as HIPS says, about the
## ground its feet stand on, and the shoulders by all of it; neck and head take it back, for it keeps its eyes level.
const LEANS := 1.45
const LEANS_MOST := 26.0
const HIPS := 0.55
const TAKES_BACK := {"neck": 0.4, "head": 0.4}
## How long it takes to go over [s].
const GOES_OVER := 0.09
## Its strides get shorter at once as it brakes, and longer only by and by as it sets off [s].
const SHORTENS := 0.04
const LENGTHENS := 0.12
## Slower than nearly the quickest its run fits it takes shorter strides, and with them lower ones, and hardly fewer: by this power of the speed, down to so much of the stride.
const NEARLY := 0.9
const SHORTER := 0.85
const SHORTEST := 0.25
## The longest that a foot may carry, of a stride.
const MOST_OF_IT := 0.6
## So hard it sets off and brakes with all it has [m/s²].
const HARD := 10.0
## A foot that has to be elsewhere takes so long to get there [s], so high [m] where its motion does not lift it by itself.
const STEP := 0.14
const LIFTS := 1.0 / 32.0
## As soon as its motion has it carry, a foot in the air comes down, wherever it is by then: so quickly [s].
const LANDS := 0.04
## From higher than this [m] it takes as much longer as it is higher: straightened within a frame or two, the leg would throw its knee.
const HIGH := 3.0 / 64.0
## Once on the ground it stays there for at least this long [s].
const HOLDS := 1.0 / 60.0
## The length of the legs, thigh and shin, for which these times are [m].
const SMALL := 0.21
## A foot in the air turns back to where its motion has it no quicker than this [degrees a second].
const SPINS := 540.0
## After so long in the air it no longer goes along with the ground [s], even where it hardly left it.
const CLEARS := 0.035
## It is at its highest before the middle of the way: lower than 1 is sooner.
const QUICKLY := 0.75
## No leg swings its foot quicker than this, and than so much of the speed on top [m/s].
const SWINGS := 3.5
const SWINGS_ON := 0.6
## So low over the ground it still is on it, for whoever looks [m].
const CLOSE := 0.005
## So near to where it should be a foot that stands may stay [m].
const NEAR := 0.02
## From so far on a foot goes as high as LIFTS to get to where it should be [m].
const FAR := 0.06
## A leg that no longer reaches its foot has its heel up, over the front of the sole, by at most so much [degrees]; where it lacks more than this even so the foot leaves the
## ground [m]: a leg that does not reach drags its foot along, and the trunk is not pulled down to it.
const TIPS := 10.0
const REACHES := 0.01
## A foot in the air does not come down any more where its leg would lack so much [m].
const LATE := 0.024
## How quickly the trunk goes to where a body that stands has it so that every leg reaches [1/s]: it never comes there at once.
const SETTLES := 18.0

var row: Dictionary
var who: int
var bones: Skeleton3D
var clip := ""
var _motions := {}
## How many strides it has gone, of its walk and of its run alike: from one into the other it keeps its step.
var _strides := 0.0
var _since := 0.0
## Where in its motion it is [s].
var _at := 0.0
var _began := 0
var _faded := INF
var _long := FADE
## What it is leaving: a motion it goes on in, or the pose it was seen in.
var _left := ""
var _pose := []
var _heading := 0.0
var _turning := 0.0
## What a turn takes of it, to its left [m/s²].
var _pull := 0.0
## How much of the pose is of its run, now and as the last change began; how long its strides are, of the longest.
var _runs := 0.0
var _ran := 0.0
var _short := 1.0
## How hard it sets off or brakes, 0 to 1.
var _hard := 0.0
var _speed := 0.0
## How far from the middle its feet stand [m].
var _wide := 0.0
## How much longer its legs are than SMALL, 1 for whoever has shorter ones: the farther it is from the ground to the head, the longer it takes to throw itself into a run or into a turn.
var _slow := 1.0
## Each leg from what the list says of its feet: [thigh, shin, foot].
var _legs := []
## What each leg's foot is at (`Foot`).
var _feet: Array[Foot] = []
## How far the trunk is lowered so that the legs reach [m], and how quickly it goes there [m/s].
var _low := 0.0
var _lowers := 0.0
## The pose as the motions have it, before any lead or lean.
var _plain := []
## Running bite overlay state: seconds elapsed (< 0 when idle) and chosen contact tick.
var _bite_at := -1.0
var _bite_ticks := 0
## Shared hinged mouth controller (null when the body has no mouth metadata).
var mouth: Mouth
var _bite_has_target := false
var _bite_just_started := false
var _bite_target_world := Vector3.ZERO
var _bite_axis_world := Vector3.ZERO
var _bite_length := 0.0
var _bite_width := 0.0
var _bite_grip_world := Vector3.ZERO
var _bite_ground_y := 0.0
var _bite_slope_rad := 0.0
var _bite_hit := false
var _bite_thickness := 0.0
var _aim_weight := 0.0
var _hold_elapsed := -1.0
var _hold_weight := 0.0
var _miss_elapsed := -1.0
var _miss_start_weight := 0.0
## Spine chain from root up to (and excluding) mouth.parent, built once from the skeleton.
var _spine_chain: Array[int] = []
var _last_aim_target_skel := Vector3.ZERO
var _last_aim_dir_skel := Vector3.BACK
var _last_aim_pitch_down := 0.0
var _last_aim_ground_y_skel := 0.0
var _last_aim_slope_rad := 0.0
var _last_aim_active := false
var _aim_filter_init := false
var _smooth_grip_off := Vector3.ZERO
var _smooth_dir_world := Vector3.BACK
var _smooth_pitch_down := 0.0
var _hold_aim_skel := Vector3.ZERO
var _hold_dir_skel := Vector3.BACK
var _hold_pitch_down := 0.0
var _hold_ground_y_skel := 0.0
var _hold_slope_rad := 0.0
var _has_hold_aim := false


func _init(row_: Dictionary, node: Node3D, who_: int) -> void:
	row = row_
	who = who_
	var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
	for name: String in row.motions:
		_motions[name] = player.get_animation(name)
	player.active = false
	bones = node.find_children("*", "Skeleton3D", true, false)[0]
	var under := soles(node, bones)
	var feet := {}
	for name: String in row.motions:
		for said: Dictionary in row.motions[name].get("contacts", []):
			feet[bones.find_bone(said.joint)] = true
	for foot: int in feet:
		var shin := bones.get_bone_parent(foot)
		if shin >= 0 and bones.get_bone_parent(shin) >= 0:
			_legs.append([bones.get_bone_parent(shin), shin, foot])
			_feet.append(Foot.new(under[foot]))
			_wide = maxf(_wide, absf(bones.get_bone_global_rest(foot).origin.x))
	for leg: Array in _legs:
		_slow = maxf(_slow, _long_of(leg) / SMALL)
	# A leg swings as a pendulum does.
	for foot in _feet:
		foot.step = STEP * sqrt(_slow)
		foot.lands = LANDS * sqrt(_slow)
	# No two go in step.
	_strides = Turns.chance([who, "stride"]) * 3.0
	if row.has("mouth"):
		mouth = Mouth.new(row.mouth, bones)
		if mouth.valid():
			var chain: Array[int] = []
			var cur := bones.get_bone_parent(mouth.parent_idx)
			while cur >= 0:
				chain.push_front(cur)
				cur = bones.get_bone_parent(cur)
			_spine_chain = chain
		else:
			mouth = null


## ``now`` is the world's own time [s]: what it does first as it begins to feed is another thing every time, and the same for everyone.
func show(delta: float, speed: float, heading: float, act: String, now: float) -> void:
	var next := _meant(speed, act)
	if clip == "":
		clip = next
		_heading = heading
	elif next != clip:
		_change(next, now)
	_since += delta
	_faded += delta
	var share := clampf(_faded / _long, 0.0, 1.0)
	_runs = lerpf(_ran, 1.0 if clip == "run" else 0.0, smoothstep(0.0, 1.0, share))
	_hard = lerpf(_hard, minf(1.0, absf(speed - _speed) / delta / HARD), 1.0 - exp(-delta / 0.03))
	_speed = speed
	var fits := _shortened(speed)
	# Never so short that it would take more strides a second than at its quickest.
	_short = maxf(lerpf(_short, fits, 1.0 - exp(-delta / (SHORTENS if fits < _short else LENGTHENS))), minf(1.0, speed / _quickest()))
	if speed > STANDS:
		_strides += speed / _stride() * delta
	# Trunk and head pass from one motion into the other; the feet are led by the new one alone.
	_put(clip)
	var asked := _asked()
	var folds: Array[float] = asked[1]
	var feet_asked: Array = asked[0]
	var hangs := _legs.map(func(leg: Array) -> Transform3D: return _bears(leg).affine_inverse() * bones.get_bone_global_pose(leg[2]))
	if share < 1.0 and _left != "":
		_put(_left)
	elif share < 1.0:
		for i in bones.get_bone_count():
			bones.set_bone_pose_position(i, _pose[i][0])
			bones.set_bone_pose_rotation(i, _pose[i][1])
	_put(clip, smoothstep(0.0, 1.0, share))
	_plain = range(bones.get_bone_count()).map(func(i: int) -> Array: return [bones.get_bone_pose_position(i), bones.get_bone_pose_rotation(i)])
	var turned := angle_difference(_heading, heading)
	_heading = heading
	_lead(delta, speed, turned)
	_apply_bite(delta)
	_step_mouth_and_aim(delta, speed, act)
	if clip not in GOES:
		# A hand that it holds up goes up with its breast.
		for i in _legs.size():
			if not _carries(_legs[i][2]):
				feet_asked[i] = _bears(_legs[i]) * hangs[i]
	_tread(delta, speed if speed > STANDS else 0.0, turned, feet_asked, folds)
	_refine_mouth_after_tread()


## The hips or the shoulders of a leg.
func _bears(leg: Array) -> Transform3D:
	return bones.get_bone_global_pose(bones.get_bone_parent(leg[0]))


## How many strides it has gone.
func strides() -> float:
	return _strides


## How high its motions alone have its trunk [m].
func asked_height() -> float:
	return _plain[0][0].y


## Starts a bite that peaks open at `ticks` (at 64 ticks/s) while legs keep going.
## Optional `target` keys: "point" (Vector3 world), "axis" (Vector3 long axis), "length" (float m),
## "width" (float m), "thickness" (float m), "hit" (bool), "ground_y" (float world y),
## "slope_rad" (float rad, + uphill / - downhill).
func bite(ticks: int, target := {}) -> void:
	if "bite" not in row.motions:
		return
	_bite_at = 0.0
	_bite_ticks = ticks
	_hold_elapsed = -1.0
	_has_hold_aim = false
	_miss_elapsed = -1.0
	_aim_filter_init = false
	_bite_has_target = target.has("point")
	if _bite_has_target:
		_bite_target_world = target.point
		_bite_grip_world = _bite_target_world
		_bite_axis_world = target.get("axis", Vector3.ZERO)
		_bite_length = float(target.get("length", 0.0))
		_bite_width = float(target.get("width", 0.0))
		_bite_thickness = float(target.get("thickness", 0.0))
		_bite_hit = bool(target.get("hit", _bite_thickness > 0.0))
		_bite_ground_y = float(target.get("ground_y", bones.global_position.y))
		_bite_slope_rad = float(target.get("slope_rad", 0.0))
	else:
		_bite_axis_world = Vector3.ZERO
		_bite_length = 0.0
		_bite_width = 0.0
		_bite_thickness = float(target.get("thickness", 0.0))
		_bite_hit = bool(target.get("hit", false))
	if mouth != null:
		mouth.start_bite(ticks, _bite_thickness, _bite_hit)
		_bite_just_started = true


## Updates the live target while a bite is approaching (for moving prey or changing slopes).
func aim_bite(point_world: Vector3, thickness_m := -1.0, ground_y := NAN, slope_rad := NAN, axis_world := Vector3.ZERO, length_m := -1.0, width_m := -1.0) -> void:
	_bite_has_target = true
	_bite_target_world = point_world
	if axis_world.length_squared() > 1e-6:
		_bite_axis_world = axis_world
	if length_m >= 0.0:
		_bite_length = length_m
	if width_m >= 0.0:
		_bite_width = width_m
	if thickness_m >= 0.0:
		_bite_thickness = thickness_m
	if not is_nan(ground_y):
		_bite_ground_y = ground_y
	if not is_nan(slope_rad):
		_bite_slope_rad = slope_rad
	if mouth != null and mouth.is_biting() and thickness_m >= 0.0:
		mouth.set_bite_outcome(_bite_hit, _bite_thickness)


## Planned world grip point (center for crosswise/short prey, near end when lengthwise turn is out of range).
func bite_grip_world() -> Vector3:
	return _bite_grip_world


func set_bite_outcome(hit: bool, thickness_m := -1.0) -> void:
	_bite_hit = hit
	if thickness_m >= 0.0:
		_bite_thickness = thickness_m
	if mouth != null:
		mouth.set_bite_outcome(hit, thickness_m)


func release_hold() -> void:
	_hold_elapsed = -1.0
	_has_hold_aim = false
	_bite_has_target = false
	if mouth != null:
		mouth.release()


func is_biting() -> bool:
	return _bite_at >= 0.0 or (mouth != null and mouth.is_biting())


func is_holding() -> bool:
	return mouth != null and mouth.is_holding()


## World transform of the mouth grip pocket for attaching held prey without leaps.
func hold_transform() -> Transform3D:
	if mouth == null:
		return Transform3D.IDENTITY
	return mouth.hold_transform(bones)


func _apply_bite(delta: float) -> void:
	if _bite_at < 0.0 or "bite" not in row.motions:
		return
	var said: Dictionary = row.motions["bite"]
	var total := _bite_ticks / Blow.TICKS + (float(said.seconds) - float(said.strikes))
	var at := Blow.at(said, _bite_at * Blow.TICKS, _bite_ticks)
	var anim: Animation = _motions["bite"]
	var jaw_name := mouth.joint_name if mouth != null else ""
	for i in anim.get_track_count():
		var bone := bones.find_bone(anim.track_get_path(i).get_subname(0))
		if bone < 0:
			continue
		var bname := bones.get_bone_name(bone)
		if bname not in BITE_JOINTS or (jaw_name != "" and bname == jaw_name):
			continue
		match anim.track_get_type(i):
			Animation.TYPE_ROTATION_3D:
				var dq := anim.rotation_track_interpolate(i, at) * anim.rotation_track_interpolate(i, 0.0).inverse()
				bones.set_bone_pose_rotation(bone, dq * bones.get_bone_pose_rotation(bone))
			Animation.TYPE_POSITION_3D:
				var dp := anim.position_track_interpolate(i, at) - anim.position_track_interpolate(i, 0.0)
				bones.set_bone_pose_position(bone, bones.get_bone_pose_position(bone) + dp)
	_bite_at += delta
	if _bite_at >= total:
		_bite_at = -1.0


func _step_mouth_and_aim(delta: float, _speed: float, act: String) -> void:
	_last_aim_active = false
	if mouth == null:
		return
	var was_holding := mouth.is_holding()
	if not mouth.is_biting() and not mouth.is_holding():
		mouth.set_eating(act == "feeding")
	if _bite_just_started:
		_bite_just_started = false
	else:
		mouth.step(delta)
	if mouth.is_holding():
		if not was_holding:
			_hold_elapsed = 0.0
			if _bite_has_target:
				var inv_latch := bones.global_transform.affine_inverse()
				var body_fwd_l := Vector3(bones.global_basis.z.x, 0.0, bones.global_basis.z.z)
				body_fwd_l = body_fwd_l.normalized() if body_fwd_l.length_squared() > 1e-6 else Vector3.BACK
				var plan_l := mouth.plan_grip(
					_bite_target_world,
					_bite_axis_world,
					_bite_length,
					_bite_width,
					_bite_thickness,
					body_fwd_l,
					bones.global_position,
				)
				var want_off_l: Vector3 = (plan_l.point as Vector3) - _bite_target_world
				var want_dir_w_l: Vector3 = (plan_l.bite_dir as Vector3).normalized()
				var want_pitch_l := float(plan_l.pitch_down)
				var use_dir_w_l := want_dir_w_l
				if _aim_filter_init:
					var alpha_l := 1.0 - exp(-delta / 0.045)
					_smooth_grip_off = _smooth_grip_off.lerp(want_off_l, alpha_l)
					_smooth_dir_world = _smooth_dir_world.lerp(want_dir_w_l, alpha_l).normalized()
					_smooth_pitch_down = lerpf(_smooth_pitch_down, want_pitch_l, alpha_l)
					_bite_grip_world = _bite_target_world + _smooth_grip_off
					use_dir_w_l = _smooth_dir_world
					_hold_pitch_down = _smooth_pitch_down
				else:
					_bite_grip_world = plan_l.point
					_hold_pitch_down = want_pitch_l
				var dir_skel_l := (inv_latch.basis * use_dir_w_l).normalized()
				_hold_dir_skel = Vector3(dir_skel_l.x, 0.0, dir_skel_l.z).normalized()
				_hold_aim_skel = inv_latch * _bite_grip_world
				_hold_ground_y_skel = (inv_latch * Vector3(_bite_grip_world.x, _bite_ground_y, _bite_grip_world.z)).y
				_hold_slope_rad = _bite_slope_rad
				_has_hold_aim = true
		else:
			_hold_elapsed += delta
		var raise_u := clampf(_hold_elapsed / HOLD_RAISE_SEC, 0.0, 1.0)
		var raised := smoothstep(0.0, 1.0, raise_u)
		_hold_weight = raised
		_aim_weight = (1.0 - raised) if _has_hold_aim else 0.0
	elif mouth.is_biting():
		_hold_weight = move_toward(_hold_weight, 0.0, delta / 0.15)
		if _bite_has_target:
			if mouth.bite_elapsed <= mouth.bite_contact_s:
				var u := clampf(mouth.bite_elapsed / maxf(1e-4, mouth.bite_contact_s), 0.0, 1.0)
				_aim_weight = smoothstep(0.0, 1.0, u)
			elif _bite_hit:
				_aim_weight = 1.0
			else:
				if _miss_elapsed < 0.0:
					_miss_elapsed = 0.0
					_miss_start_weight = _aim_weight
				_miss_elapsed += delta
				_aim_weight = _miss_start_weight * (1.0 - smoothstep(0.0, 1.0, clampf(_miss_elapsed / MISS_EASE_SEC, 0.0, 1.0)))
		else:
			_aim_weight = 0.0
	else:
		_hold_weight = move_toward(_hold_weight, 0.0, delta / 0.22)
		if _aim_weight > 0.0:
			if _miss_elapsed < 0.0:
				_miss_elapsed = 0.0
				_miss_start_weight = _aim_weight
			_miss_elapsed += delta
			_aim_weight = _miss_start_weight * (1.0 - smoothstep(0.0, 1.0, clampf(_miss_elapsed / MISS_EASE_SEC, 0.0, 1.0)))
			if _aim_weight <= 1e-4:
				_aim_weight = 0.0
				_bite_has_target = false
				_miss_elapsed = -1.0
	if _hold_weight > 1e-4:
		_apply_hold_carry(_hold_weight)
	if _aim_weight > 1e-4 and (_bite_has_target or _has_hold_aim):
		if mouth.is_holding() and _has_hold_aim:
			_last_aim_target_skel = _hold_aim_skel
			_last_aim_dir_skel = _hold_dir_skel
			_last_aim_pitch_down = _hold_pitch_down
			_last_aim_ground_y_skel = _hold_ground_y_skel
			_last_aim_slope_rad = _hold_slope_rad
		else:
			var inv := bones.global_transform.affine_inverse()
			var body_fwd := Vector3(bones.global_basis.z.x, 0.0, bones.global_basis.z.z)
			if body_fwd.length_squared() < 1e-6:
				body_fwd = Vector3.BACK
			else:
				body_fwd = body_fwd.normalized()
			var plan := mouth.plan_grip(
				_bite_target_world,
				_bite_axis_world,
				_bite_length,
				_bite_width,
				_bite_thickness,
				body_fwd,
				bones.global_position,
			)
			if mouth.is_biting() and _bite_length > 0.0:
				mouth.set_bite_depth(float(plan.bite_z))
			var want_off: Vector3 = (plan.point as Vector3) - _bite_target_world
			var want_dir_w: Vector3 = (plan.bite_dir as Vector3).normalized()
			var want_pitch := float(plan.pitch_down)
			if not _aim_filter_init:
				_aim_filter_init = true
				_smooth_grip_off = want_off
				_smooth_dir_world = want_dir_w
				_smooth_pitch_down = want_pitch
			else:
				var alpha := 1.0 - exp(-delta / 0.045)
				_smooth_grip_off = _smooth_grip_off.lerp(want_off, alpha)
				_smooth_dir_world = _smooth_dir_world.lerp(want_dir_w, alpha).normalized()
				_smooth_pitch_down = lerpf(_smooth_pitch_down, want_pitch, alpha)
			_bite_grip_world = _bite_target_world + _smooth_grip_off
			var dir_s := (inv.basis * _smooth_dir_world).normalized()
			_last_aim_target_skel = inv * _bite_grip_world
			_last_aim_dir_skel = Vector3(dir_s.x, 0.0, dir_s.z).normalized()
			_last_aim_pitch_down = _smooth_pitch_down
			_last_aim_ground_y_skel = (inv * Vector3(_bite_grip_world.x, _bite_ground_y, _bite_grip_world.z)).y
			_last_aim_slope_rad = _bite_slope_rad
		_last_aim_active = true
		_apply_mouth_aim(_last_aim_target_skel, _last_aim_dir_skel, _last_aim_pitch_down, _last_aim_ground_y_skel, _last_aim_slope_rad, _aim_weight, true)
	mouth.apply(bones)


func _refine_mouth_after_tread() -> void:
	if mouth == null:
		return
	if _last_aim_active and _low > 1e-4:
		_apply_mouth_aim(_last_aim_target_skel, _last_aim_dir_skel, _last_aim_pitch_down, _last_aim_ground_y_skel, _last_aim_slope_rad, _aim_weight, false)
	mouth.apply(bones)


## Carries held prey high and forward (overriding resting ground-sniffing bows) so crosswise prey
## hangs well ahead of the chest and swinging front legs and clear of the ground during braking,
## standing and walking on.
func _apply_hold_carry(w: float) -> void:
	var head_idx := mouth.parent_idx
	var neck_idx := bones.get_bone_parent(head_idx)
	var chest_idx := bones.get_bone_parent(neck_idx) if neck_idx >= 0 else -1
	# Keep chest and neck upright/forward rather than letting rest doings bow them down.
	if chest_idx > 0:
		var cp := bones.get_bone_parent(chest_idx)
		var cp_rot := bones.get_bone_global_pose(cp).basis.get_rotation_quaternion() if cp >= 0 else Quaternion.IDENTITY
		var cur_chest_g := bones.get_bone_global_pose(chest_idx).basis.get_rotation_quaternion()
		var want_chest_g := Quaternion(Vector3.RIGHT, deg_to_rad(-4.0))
		bones.set_bone_pose_rotation(chest_idx, cp_rot.inverse() * cur_chest_g.slerp(want_chest_g, w))
	if neck_idx > 0:
		var np := bones.get_bone_parent(neck_idx)
		var np_rot := bones.get_bone_global_pose(np).basis.get_rotation_quaternion() if np >= 0 else Quaternion.IDENTITY
		var cur_neck_g := bones.get_bone_global_pose(neck_idx).basis.get_rotation_quaternion()
		var want_neck_g := Quaternion(Vector3.RIGHT, deg_to_rad(-2.0))
		bones.set_bone_pose_rotation(neck_idx, np_rot.inverse() * cur_neck_g.slerp(want_neck_g, w))
		# Stretch neck gently up and forward (within tucked plug) to clear chest and striding forelegs.
		var rest_n := bones.get_bone_rest(neck_idx).origin
		var want_n := rest_n + Vector3(0.0, 0.016, 0.022)
		bones.set_bone_pose_position(neck_idx, bones.get_bone_pose_position(neck_idx).lerp(want_n, w))
	# Hold head high and level-straight ahead so the held prey stays clear of ground and forelegs.
	var parent_rot := bones.get_bone_global_pose(neck_idx).basis.get_rotation_quaternion() if neck_idx >= 0 else Quaternion.IDENTITY
	var cur_head_global := bones.get_bone_global_pose(head_idx).basis.get_rotation_quaternion()
	var want_head_global := Quaternion(Vector3.RIGHT, deg_to_rad(-22.0))
	var blended_global := cur_head_global.slerp(want_head_global, w)
	bones.set_bone_pose_rotation(head_idx, parent_rot.inverse() * blended_global)
	for ear_name: String in ["ear_l", "ear_r"]:
		var ear := bones.find_bone(ear_name)
		if ear >= 0:
			bones.set_bone_pose_rotation(ear, Quaternion(Vector3.RIGHT, deg_to_rad(8.0 * w)) * bones.get_bone_pose_rotation(ear))


## Aims the spine chain and head so the mouth's grip pocket encloses `target_skel` cleanly along
## `dir_skel` (crosswise and slightly from above for long prey, or near-end when out of turn range),
## staying within joint limits and keeping the open lower jaw clear of ground.
func _apply_mouth_aim(target_skel: Vector3, dir_skel: Vector3, pitch_down_rad: float, ground_y_skel: float, slope_rad: float, weight: float, allow_root: bool) -> void:
	var head_idx := mouth.parent_idx
	if head_idx < 0 or _spine_chain.is_empty():
		return
	var saved_pos := {}
	var saved_rot := {}
	for bi: int in _spine_chain:
		saved_pos[bi] = bones.get_bone_pose_position(bi)
		saved_rot[bi] = bones.get_bone_pose_rotation(bi)
	saved_pos[head_idx] = bones.get_bone_pose_position(head_idx)
	saved_rot[head_idx] = bones.get_bone_pose_rotation(head_idx)

	var theta := mouth.angle
	var z_act := mouth.active_z()
	var grip_loc := mouth.grip_local(theta, z_act)
	var head_yaw := clampf(atan2(dir_skel.x, maxf(0.10, dir_skel.z)), deg_to_rad(-62.0), deg_to_rad(62.0))
	# Align the mouth bisector with the ground slope plus slight downward approach from above onto back/nape.
	var head_pitch := clampf(-slope_rad + pitch_down_rad - 0.5 * theta, deg_to_rad(-44.0), deg_to_rad(24.0))
	# Lift chin continuously (exact bisection, zero step quantization) if the open lower jaw would
	# otherwise dip below the ground plane.
	var jaw_tip_loc := mouth.hinge + Quaternion(Vector3.RIGHT, theta) * Vector3(0.0, mouth.lower.y - 0.032, mouth.lower.z)
	var min_pitch := deg_to_rad(-54.0)
	var tip_y_at := func(pitch: float) -> float:
		var cand_rot := Quaternion(Vector3.UP, head_yaw) * Quaternion(Vector3.RIGHT, pitch)
		var cand_head := target_skel - cand_rot * grip_loc
		return (cand_head + cand_rot * jaw_tip_loc).y
	if float(tip_y_at.call(head_pitch)) < ground_y_skel + 0.004 and head_pitch > min_pitch:
		if float(tip_y_at.call(min_pitch)) <= ground_y_skel + 0.004:
			head_pitch = min_pitch
		else:
			var lo := min_pitch
			var hi := head_pitch
			for _k in 10:
				var mid := 0.5 * (lo + hi)
				if float(tip_y_at.call(mid)) >= ground_y_skel + 0.004:
					lo = mid
				else:
					hi = mid
			head_pitch = lo

	var want_head_rot := Quaternion(Vector3.UP, head_yaw) * Quaternion(Vector3.RIGHT, head_pitch)
	var want_head := target_skel - want_head_rot * grip_loc

	var root_idx := _spine_chain[0]
	if allow_root:
		var root_gp := bones.get_bone_global_pose(root_idx)
		var drop := clampf((root_gp.origin.y - want_head.y - 0.03) * 0.65, -0.03, 0.095)
		var aim_pitch := atan2(root_gp.origin.y - drop - want_head.y, maxf(0.12, want_head.z - root_gp.origin.z))
		var root_pitch := clampf(-slope_rad * 0.75 + aim_pitch * 0.35, deg_to_rad(-18.0), deg_to_rad(26.0))
		bones.set_bone_pose_position(root_idx, saved_pos[root_idx] + Vector3(0.0, -drop, 0.0))
		bones.set_bone_pose_rotation(root_idx, Quaternion(Vector3.RIGHT, root_pitch) * saved_rot[root_idx])

	# Share horizontal bite yaw naturally across chest -> neck before CCD (stays within joint limits).
	var links: Array[int] = []
	for k in range(_spine_chain.size() - 1, 0, -1):
		links.append(_spine_chain[k])
	if absf(head_yaw) > 0.01 and not links.is_empty():
		var remain := head_yaw
		# links is [neck, chest, ...] (closest to head first); apply from base (chest) up to neck.
		for k in range(links.size() - 1, -1, -1):
			var bi := links[k]
			var share := 0.36 if k > 0 else 0.62
			var lim := deg_to_rad(22.0 if k > 0 else 28.0)
			var dy := clampf(remain * share, -lim, lim)
			bones.set_bone_pose_rotation(bi, Quaternion(Vector3.UP, dy) * bones.get_bone_pose_rotation(bi))
			remain -= dy

	# Keep each intermediate spine joint's pre-allocated yaw/roll steady while damped CCD adjusts
	# pitch (and gently bounds yaw within the bite hemisphere) so short neck pivots never flip sign.
	var base_eul := {}
	for bi: int in links:
		base_eul[bi] = bones.get_bone_pose_rotation(bi).get_euler(EULER_ORDER_YXZ)
	for _iter in 6:
		var err := want_head - bones.get_bone_global_pose(head_idx).origin
		if err.length() < 0.0005:
			break
		for bi: int in links:
			var gp := bones.get_bone_global_pose(bi)
			var cur_v := bones.get_bone_global_pose(head_idx).origin - gp.origin
			var want_v := want_head - gp.origin
			if cur_v.length_squared() < 1e-6 or want_v.length_squared() < 1e-6:
				continue
			var dq := Quaternion(cur_v.normalized(), want_v.normalized())
			var damp := 0.65
			if bi == links[0]:
				damp *= smoothstep(0.03, 0.10, want_v.length())
			dq = Quaternion.IDENTITY.slerp(dq, damp)
			var parent_idx := bones.get_bone_parent(bi)
			var parent_rot := bones.get_bone_global_pose(parent_idx).basis.get_rotation_quaternion() if parent_idx >= 0 else Quaternion.IDENTITY
			var new_local := parent_rot.inverse() * dq * gp.basis.get_rotation_quaternion()
			var eul := new_local.get_euler(EULER_ORDER_YXZ)
			var b0: Vector3 = base_eul[bi]
			var parent_pitch := parent_rot.get_euler(EULER_ORDER_YXZ).x
			var max_down := minf(deg_to_rad(36.0 if bi == links[0] else 26.0), deg_to_rad(68.0) - parent_pitch)
			var max_up := deg_to_rad(-34.0 if bi == links[0] else -18.0)
			var max_yaw := deg_to_rad(32.0 if bi == links[0] else 24.0)
			eul.x = clampf(eul.x, max_up, maxf(max_up, max_down))
			if bi == links[0]:
				eul.y = clampf(b0.y, -max_yaw, max_yaw)
				eul.z = clampf(b0.z, deg_to_rad(-18.0), deg_to_rad(18.0))
			else:
				eul.y = clampf(eul.y, -max_yaw, max_yaw)
				eul.z = clampf(eul.z, deg_to_rad(-18.0), deg_to_rad(18.0))
			bones.set_bone_pose_rotation(bi, Quaternion.from_euler(eul))

	# Small bounded reach residual taken by neck stretch (within tucked plug) and root shift if still needed.
	var rem := want_head - bones.get_bone_global_pose(head_idx).origin
	if rem.length() > 0.0005 and not links.is_empty():
		var neck_idx := links[0]
		var neck_parent := bones.get_bone_parent(neck_idx)
		var neck_parent_rot := bones.get_bone_global_pose(neck_parent).basis.get_rotation_quaternion() if neck_parent >= 0 else Quaternion.IDENTITY
		var neck_shift := (neck_parent_rot.inverse() * rem).limit_length(0.025)
		bones.set_bone_pose_position(neck_idx, bones.get_bone_pose_position(neck_idx) + neck_shift)
		rem = want_head - bones.get_bone_global_pose(head_idx).origin
	if allow_root and rem.length() > 0.0005:
		var clamped_rem := Vector3(clampf(rem.x, -0.055, 0.055), clampf(rem.y, -0.075, 0.045), clampf(rem.z, -0.055, 0.065))
		bones.set_bone_pose_position(root_idx, bones.get_bone_pose_position(root_idx) + clamped_rem)

	# Align head orientation to want_head_rot (clamped to realistic local head yaw if neck/chest saturated).
	var head_parent := bones.get_bone_parent(head_idx)
	var head_parent_rot := bones.get_bone_global_pose(head_parent).basis.get_rotation_quaternion() if head_parent >= 0 else Quaternion.IDENTITY
	var head_local := head_parent_rot.inverse() * want_head_rot
	bones.set_bone_pose_rotation(head_idx, head_local)

	# Blend smoothly between base pose and solved pose by `weight`.
	if weight < 0.9999:
		for bi: int in _spine_chain:
			bones.set_bone_pose_position(bi, (saved_pos[bi] as Vector3).lerp(bones.get_bone_pose_position(bi), weight))
			bones.set_bone_pose_rotation(bi, (saved_rot[bi] as Quaternion).slerp(bones.get_bone_pose_rotation(bi), weight))
		bones.set_bone_pose_position(head_idx, (saved_pos[head_idx] as Vector3).lerp(bones.get_bone_pose_position(head_idx), weight))
		bones.set_bone_pose_rotation(head_idx, (saved_rot[head_idx] as Quaternion).slerp(bones.get_bone_pose_rotation(head_idx), weight))


func _meant(speed: float, act: String) -> String:
	if speed <= STANDS:
		return act if act in row.motions and act not in GOES else "rest"
	if "run" in row.motions:
		var edge := _runs_from(act)
		if clip == "run":
			var keep := edge * KEEPS
			if _stalks(act):
				var native := float(row.motions.stalk.speed_mps)
				if native < edge:
					keep = maxf(keep, minf(edge - 0.05, native + 0.02))
			edge = keep
		if speed >= edge:
			return "run"
	if _stalks(act):
		return "stalk"
	return "move"


func _stalks(act: String) -> bool:
	return act in ["stalk", "low"] and "stalk" in row.motions


## From how fast on it runs [m/s]: from where its run fits, or as soon as its walk would be hurried, and never faster than its run's stride rate.
func _runs_from(act := "") -> float:
	var walk := "stalk" if _stalks(act) else "move"
	var fastest := float(row.motions[walk].stride_m) * _quickest() / float(row.motions.run.stride_m)
	return minf(float(row.motions.run.fits_mps[0]), minf(HURRIED * float(row.motions[walk].speed_mps), fastest))


func _change(next: String, now: float) -> void:
	var goes := [clip, next].all(func(one: String) -> bool: return one in GOES)
	_left = clip if goes and _faded >= _long else ""
	_pose = _plain
	_ran = _runs
	_long = STARTS * _slow if next == "run" else FADE
	_faded = 0.0
	_since = 0.0
	_began = floori(now * 4.0)
	var stood := clip not in GOES
	clip = next
	if stood and next in GOES:
		_set_off()
	for foot in _feet:
		foot.told = true
		foot.keep_step = goes and next != "run"


## It begins with that part of the stride in which its feet are most nearly where they stand: what carries there pushes off from the place.
func _set_off() -> void:
	const PARTS := 32
	var least := INF
	var best := _strides
	var whole := floorf(_strides)
	for i in PARTS:
		_strides = whole + i / float(PARTS)
		_put(clip)
		var asked: Array = _asked()[0]
		var far := 0.0
		for k in _legs.size():
			if _feet[k].stands:
				far += (asked[k].origin - _feet[k].at.origin).length()
		if far < least:
			least = far
			best = _strides
	_strides = best


func _shortened(speed: float) -> float:
	return clampf(pow(speed / (NEARLY * _quickest()), SHORTER), SHORTEST, 1.0) if "run" in row.motions else 1.0


## The quickest that its run fits, or its walk where it has none [m/s].
func _quickest() -> float:
	return float(row.motions.run.fits_mps[1]) if "run" in row.motions else float(row.motions.move.speed_mps)


## How far it goes in a stride [m].
func _stride() -> float:
	return float(row.motions[clip if clip in GOES else "move"].stride_m) * (_short if clip == "run" else 1.0)




## Where its motion wants each foot, in the frame of the body, and how close the motion itself brings each foot to its own hip.
## At a slower run a foot carries for as much ground as at the quickest, and so for a longer part of the shorter
## stride: then it is less often in the air with all four, and it can push off and brake at any moment. It is lifted as much less as the stride is shorter.
func _asked() -> Array:
	if clip not in GOES or _legs.all(func(leg: Array) -> bool: return _carried(_contact(leg[2])) == float(_contact(leg[2]).share)):
		var out := []
		var folds: Array[float] = []
		for leg: Array in _legs:
			var foot := bones.get_bone_global_pose(leg[2])
			out.append(foot)
			folds.append(bones.get_bone_global_pose(leg[0]).origin.distance_to(foot.origin))
		return [out, folds]
	var out := []
	var folds: Array[float] = []
	var high := _short if clip == "run" else 1.0
	for leg: Array in _legs:
		var stands := bones.get_bone_global_rest(leg[2])
		var one: Dictionary = _contact(leg[2])
		var part := _part(one)
		var share := float(one.share)
		var long := _carried(one)
		# As far into the carrying, or into the swing, as the quickest run is.
		var there := part * share / long if part < long else share + (part - long) * (1.0 - share) / (1.0 - long)
		_put(clip, 1.0, floorf(_strides - _begins(one)) + float(one.start) + there)
		var foot := bones.get_bone_global_pose(leg[2])
		var at := Vector3(foot.origin.x, lerpf(stands.origin.y, foot.origin.y, high), foot.origin.z)
		out.append(Transform3D(Basis(stands.basis.get_rotation_quaternion().slerp(foot.basis.get_rotation_quaternion(), high)), at))
		folds.append(bones.get_bone_global_pose(leg[0]).origin.distance_to(at))
	return [out, folds]


## What the list says of a foot in a motion with strides.
func _contact(foot: int) -> Dictionary:
	for one: Dictionary in row.motions[clip].contacts:
		if one.joint == bones.get_bone_name(foot):
			return one
	return {"start": 0.0, "share": 0.0}


## For how much of the stride a foot carries, and when it begins to: the middle of it stays where it is. Who sets off or brakes has to push against the ground, up to twice as long.
func _carried(one: Dictionary) -> float:
	return maxf(float(one.share), minf(MOST_OF_IT, float(one.share) * (1.0 + _hard) / (_short if clip == "run" else 1.0)))


func _begins(one: Dictionary) -> float:
	return float(one.start) - (_carried(one) - float(one.share)) / 2.0


func _part(one: Dictionary) -> float:
	return fposmod(_strides - _begins(one), 1.0)


## Whether its motion has this foot on the ground now.
func _carries(foot: int) -> bool:
	if clip in GOES:
		var one := _contact(foot)
		return _part(one) < _carried(one)
	var part := _at / float(row.motions[clip].seconds)
	for one: Dictionary in row.motions[clip].get("contacts", []):
		if one.joint == bones.get_bone_name(foot) and (one.share >= 1.0 or fposmod(part - float(one.start), 1.0) <= float(one.share)):
			return true
	return false


## How much of the leaning body's a foot is, as it swings: all of it in the middle, nothing as it leaves the ground and comes to it.
func _aloft(foot: int) -> float:
	if clip not in GOES:
		return 0.0
	var one := _contact(foot)
	var part := (_part(one) - _carried(one)) / (1.0 - _carried(one))
	return smoothstep(0.0, 0.3, part) * (1.0 - smoothstep(0.65, 1.0, part))


func _put(name: String, share := 1.0, strides_ := _strides) -> void:
	var said: Dictionary = row.motions[name]
	var at := 0.0
	if said.stride_m > 0.0:
		at = fposmod(strides_ / float(said.cycles), 1.0) * float(said.seconds)
	elif said.has("cuts"):
		var one := hash([who, _began])
		# It begins at once: what the rules say it does is seen from the first moment.
		at = Turns.at(said, one, _since + Turns.waits(one))
	else:
		at = fmod(_since, float(said.seconds))
	if name == clip:
		_at = at
	Rhythm.show(bones, _motions[name], at, share)


## What no motion of the list can hold: how its trunk takes a turn, and how low it goes at a slower run. The feet are not in it.
func _lead(delta: float, speed: float, turned: float) -> void:
	var turns := turned / delta if clip in GOES else 0.0
	var soon := 1.0 - exp(-delta / (GOES_OVER * _slow))
	_turning = lerpf(_turning, clampf(rad_to_deg(turns), -MOST / LEADS.head, MOST / LEADS.head), soon)
	_pull = lerpf(_pull, clampf(speed * turns, -LEANS_MOST / LEANS, LEANS_MOST / LEANS), soon)
	var long := lerpf(1.0, _short, _runs)
	var lean := deg_to_rad(-LEANS * _pull)
	for bone in bones.get_bone_count():
		var rest := bones.get_bone_rest(bone)
		var stands: Quaternion = rest.basis.get_rotation_quaternion().slerp(_plain[bone][1], long)
		var joint := bones.get_bone_name(bone)
		if joint in LEADS:
			stands = Quaternion(Vector3.UP, deg_to_rad(clampf(_turning * LEADS[joint], -MOST, MOST))) * stands
		var over := lean * (HIPS if joint == "root" else 1.0 - HIPS if joint == "chest" else -float(TAKES_BACK.get(joint, 0.0)))
		var at := rest.origin.lerp(_plain[bone][0], long)
		if joint == "root":
			# The hip on the outer side goes no higher by it.
			at = at.rotated(Vector3.BACK, over) + Vector3.DOWN * _sunk()
		bones.set_bone_pose_position(bone, at)
		bones.set_bone_pose_rotation(bone, Quaternion(Vector3.BACK, over) * stands)


## A foot on the ground stays at its place in the world until it lifts, and one that has to be elsewhere gets there through the air. It lifts as its motion lifts it; and with
## a step of its own where the motion never would, for the body stands, or would too late, for the leg no longer reaches. Of those that stand it goes one after another.
func _tread(delta: float, speed: float, turned: float, asked: Array, folds: Array[float]) -> void:
	# Seen from the body the ground goes back and round.
	var ground := Transform3D(Basis(Vector3.UP, -turned), Vector3(0.0, 0.0, -speed * delta))
	var most := (SWINGS + SWINGS_ON * speed) * delta
	for i in _legs.size():
		var foot := _feet[i]
		foot.runs = clip == "run"
		asked[i] = _over(_legs[i], asked[i])
		# Once it is coming down it comes down.
		var carries := foot.due > 0.0 or _carries(_legs[i][2]) and (foot.stands or not _late(i))
		foot.go(delta, ground, turned, asked[i], carries, most)
		if not foot.stands:
			foot.at.origin.y -= minf(_folds(delta, i, folds[i]), maxf(0.0, foot.over - 2.0 * CLOSE))
	# A body that stands lets itself down to where every leg reaches, or up again, in its own time.
	var needs := 0.0
	if clip not in GOES:
		for i in _legs.size():
			if _feet[i].stands:
				needs = maxf(needs, _lacks(i, _feet[i].at))
	var misses := _low - needs
	var goes := _lowers + SETTLES * misses
	_low = needs + (misses + goes * delta) * exp(-SETTLES * delta)
	_lowers = (_lowers - SETTLES * goes * delta) * exp(-SETTLES * delta)
	bones.set_bone_pose_position(0, bones.get_bone_pose_position(0) + Vector3.DOWN * _low)
	var steps := _feet.any(func(foot: Foot) -> bool: return foot.steps)
	for i in _legs.size():
		var foot := _feet[i]
		var hip := bones.get_bone_global_pose(_legs[i][0]).origin
		var far := Vector2(hip.x - foot.at.origin.x, hip.z - foot.at.origin.z).length()
		foot.tip = _tips(i) if foot.stands else move_toward(foot.tip, 0.0, TIPS / STEP * delta)
		if foot.stands:
			var off := foot.at.origin - (asked[i] as Transform3D).origin
			var held := _feet.any(func(other: Foot) -> bool: return other.stands and other != foot)
			var strays := clip not in GOES and held and not steps and Vector2(off.x, off.z).length() > NEAR
			# One that the hip is still coming towards is soon near enough.
			if strays or far > foot.far and _lacks(i, foot.tipped()) > REACHES:
				foot.lift(asked[i], true)
				steps = true
		foot.far = far
		_reach(_legs[i], foot.tipped())


## How far a foot on the ground has its heel up so that the leg reaches it [degrees].
func _tips(i: int) -> float:
	var foot := _feet[i]
	if _lacks(i, foot.at) <= 0.0:
		return 0.0
	var least := 0.0
	var most := TIPS
	for k in 8:
		foot.tip = (least + most) / 2.0
		if _lacks(i, foot.tipped()) > 0.0:
			least = foot.tip
		else:
			most = foot.tip
	return most


## How much lower the trunk is as it leans [m]: as much as the outer side would go up between hip and shoulder, but round where it goes over from one side to the other.
func _sunk() -> float:
	const ROUND := 0.05
	return _wide * (Vector2(sin(deg_to_rad(LEANS * (1.0 + HIPS) / 2.0 * _pull)), ROUND).length() - ROUND)


## A foot that carries belongs to the ground, one in the air to the body that leans: it goes over, and down, with its hip or its shoulder.
func _over(leg: Array, foot: Transform3D) -> Transform3D:
	var hips := bones.get_bone_name(bones.get_bone_parent(leg[0])) == "root"
	var over := Basis(Vector3.BACK, deg_to_rad(-LEANS * _pull) * (HIPS if hips else 1.0) * _aloft(leg[2]))
	var at := over * foot.origin + Vector3.DOWN * _sunk() * _aloft(leg[2])
	return Transform3D(over * foot.basis, Vector3(at.x, maxf(at.y, minf(foot.origin.y, bones.get_bone_global_rest(leg[2]).origin.y + LIFTS / 2.0)), at.z))


## Whether a foot in the air is so far behind the hip by now that it would have to leave again at once.
func _late(i: int) -> bool:
	var hip := bones.get_bone_global_pose(_legs[i][0]).origin
	var foot := _feet[i].at.translated(Vector3.DOWN * _feet[i].over)
	return clip in GOES and _feet[i].due == 0.0 and foot.origin.z < hip.z and _lacks(i, foot) > LATE


## How much lower a foot in the air has to go by [m]: on its way it folds the leg no further than to half its length, unless its motion does. Closer under the hip than that
## a knee turns over at once.
func _folds(delta: float, i: int, clip_fold: float) -> float:
	var hip := bones.get_bone_global_pose(_legs[i][0]).origin
	var away := hip - _feet[i].at.origin
	_feet[i].least = move_toward(_feet[i].least, minf(0.5 * _long_of(_legs[i]), clip_fold), delta)
	var least := _feet[i].least
	return maxf(0.0, sqrt(maxf(0.0, least * least - away.x * away.x - away.z * away.z)) - away.y)


## How much lower the hip has to be for the foot to be reached [m].
func _lacks(i: int, foot: Transform3D) -> float:
	var away := bones.get_bone_global_pose(_legs[i][0]).origin - foot.origin
	return away.y - sqrt(maxf(0.0, pow(0.999 * _long_of(_legs[i]), 2.0) - away.x * away.x - away.z * away.z))


## One foot: on the ground (`stands`) it is held there, by the corner of its sole on which it is, over which it may roll; in the air it goes from where it left to where its
## motion wants it.
class Foot:
	extends RefCounted
	var stands := true
	## It is on its way by itself, not because its motion lifts it.
	var steps := false
	## Its motion has just become another one, and whether an in-flight corrective step should finish.
	var told := false
	var keep_step := false
	## How far along the ground it was from the hip [m].
	var far := 0.0
	## How high its sole is over the ground [m].
	var over := 0.0
	## How far its heel is up besides, over the front of its sole [degrees].
	var tip := 0.0
	## No nearer to the hip it goes by, in the air [m].
	var least := 0.0
	## How long it takes for a step of its own, and to come down [s].
	var step := STEP
	var lands := LANDS
	## In a run it is off the ground however low it is.
	var runs := false
	## In the frame of the body.
	var at := Transform3D.IDENTITY
	## For how long it has been coming down [s].
	var due := 0.0
	## How long it takes to come down from where it began to, of `lands`.
	var _drop := 1.0
	var _corners: Array
	var _began := false
	## How long ago it left the ground, and came to it [s].
	var _gone := 0.0
	var _held := INF
	## How high it goes by itself, of LIFTS, and whether it has left the ground behind.
	var _high := 0.0
	var _clear := false
	## How far it still is from where its motion wants it, as it left; and how far it was turned from that as the motion changed.
	var _off := Vector3.ZERO
	var _yaw := 0.0
	var _from := 0.0
	var _turn := Quaternion.IDENTITY
	## How long ago its motion changed [s].
	var _turned := INF

	func _init(corners: Array) -> void:
		_corners = corners

	func go(delta: float, ground: Transform3D, turned: float, asked: Transform3D, carries: bool, most: float) -> void:
		var wanted := asked.basis.get_rotation_quaternion()
		if not _began:
			_began = true
			at = asked
			stands = carries
		var was := ground * at
		var before := at.origin
		if stands:
			_yaw = wrapf(_yaw - turned, -PI, PI)
		if told:
			told = false
			_turn = Quaternion(Vector3.UP, -_yaw - (turned if stands else 0.0)) * at.basis.get_rotation_quaternion() * wanted.inverse()
			_turned = 0.0
			if not stands and steps and keep_step:
				# Finish a corrective step already in flight rather than dropping behind the hip and re-stepping.
				_off = at.origin - asked.origin - Vector3.UP * (LIFTS * _high * sin(PI * pow(minf(1.0, _gone / step), QUICKLY)))
			else:
				steps = false
				if not stands:
					_leave(asked)
		_turned += delta
		var stood := stands
		_held += delta
		if stands and not carries and _held >= HOLDS:
			lift(asked, false)
		# Once its motion lifts it too, a step of its own is a stride like any other.
		steps = steps and carries
		var left := 1.0
		if not stands:
			left = 1.0 - smoothstep(0.0, 1.0, _gone / step)
			_gone += delta
			if due == 0.0:
				_drop = maxf(1.0, over / HIGH)
			due = due + delta if carries and not steps else 0.0
		var share := smoothstep(0.0, 1.0, _gone / step)
		if not stands:
			_yaw = move_toward(_yaw, _from * (1.0 - share), deg_to_rad(SPINS) * delta)
		var turn := Quaternion(Vector3.UP, _yaw) * _turn.slerp(Quaternion.IDENTITY, smoothstep(0.0, 1.0, _turned / step)) * wanted
		at.basis = Basis(turn)
		var low := _lowest(turn)
		# Never under the ground, whatever a motion that does not stand on this foot has it do.
		var floor_ := maxf(0.0, asked.origin.y + (wanted * _lowest(wanted)).y)
		if stands:
			at.origin = was * low - turn * low
			at.origin.y = floor_ - (turn * low).y
			return
		_off *= (1.0 - share) / left if left > 0.0 else 0.0
		at.origin = asked.origin + _off
		# However low its motion takes it over the ground, a foot that is far from its place clears it.
		at.origin.y += LIFTS * _high * sin(PI * pow(minf(1.0, _gone / step), QUICKLY))
		at.origin.y = maxf(at.origin.y, -(turn * low).y)
		over = at.origin.y + (turn * low).y
		var comes := smoothstep(0.0, 1.0, due / (lands * _drop))
		at.origin.y -= over * comes
		# The nearer to the ground it is as it leaves it and as it comes down, the more it goes with the ground.
		over *= 1.0 - comes
		_clear = _clear or over >= LIFTS / 2.0 or _gone >= CLEARS
		var goes := 0.0 if _clear and due == 0.0 and (runs or over >= CLOSE) else 1.0 - smoothstep(CLOSE, LIFTS, over)
		var swing := (at.origin - before).limit_length(most) - (at.origin - before) if not stood else Vector3.ZERO
		var drawn := Vector3(was.origin.x - (at.origin.x + swing.x), 0.0, was.origin.z - (at.origin.z + swing.z)) * goes + swing
		at.origin += drawn
		_off += drawn
		if carries and (_gone >= step if steps else due >= lands * _drop or over < 0.002):
			stands = true
			steps = false
			_held = 0.0
			due = 0.0

	func tipped() -> Transform3D:
		if tip == 0.0:
			return at
		var front := Vector3(0.0, 0.0, -INF)
		for corner: Vector3 in _corners:
			var spot := at * corner
			if spot.z > front.z:
				front = spot
		var over_ := Basis(Vector3.RIGHT, deg_to_rad(tip))
		return Transform3D(over_ * at.basis, front + over_ * (at.origin - front))

	func lift(asked: Transform3D, by_itself: bool) -> void:
		stands = false
		_leave(asked)
		steps = by_itself
		if steps:
			_high = 1.0

	func _leave(asked: Transform3D) -> void:
		_off = at.origin - asked.origin
		_from = _yaw
		_gone = 0.0
		due = 0.0
		_clear = false
		_high = minf(1.0, _off.length() / FAR)

	func _lowest(turn: Quaternion) -> Vector3:
		var out: Vector3 = _corners[0]
		for corner: Vector3 in _corners:
			if (turn * corner).y < (turn * out).y - 1e-5:
				out = corner
		return out


func _long_of(leg: Array) -> float:
	return bones.get_bone_rest(leg[1]).origin.length() + bones.get_bone_rest(leg[2]).origin.length()


func _reach(leg: Array, foot: Transform3D) -> void:
	var thigh := bones.get_bone_global_pose(leg[0])
	var shin := bones.get_bone_global_pose(leg[1])
	var ankle := bones.get_bone_global_pose(leg[2]).origin
	var upper := (shin.origin - thigh.origin).length()
	var lower := (ankle - shin.origin).length()
	var way := foot.origin - thigh.origin
	var far := clampf(way.length(), absf(upper - lower) + 1e-4, 0.9999 * (upper + lower))
	way = way.normalized()
	var swung := Quaternion((ankle - thigh.origin).normalized(), way)
	var knee := swung * (shin.origin - thigh.origin)
	# The straighter the leg, the less it says which way it bends; then it bends as it does where it stands, and never the other way.
	var stands := thigh.basis * bones.get_bone_rest(leg[2]).origin.cross(bones.get_bone_rest(leg[1]).origin)
	var hinge := stands - way * stands.dot(way)
	var axis := hinge.normalized() if hinge.length_squared() > 1e-8 else Vector3.RIGHT
	var natural := way.cross(knee / upper)
	if natural.dot(axis) < 0.0:
		natural -= axis * natural.dot(axis)
	var side := natural + 0.1 * axis
	var bent := way.rotated(side.normalized(), acos(clampf((upper * upper + far * far - lower * lower) / (2.0 * upper * far), -1.0, 1.0))) * upper
	var first := Quaternion(knee.normalized(), bent.normalized()) * swung
	var then := Quaternion((first * (ankle - shin.origin)).normalized(), (way * far - bent).normalized()) * first
	var turned: Array[Quaternion] = [_bears(leg).basis.get_rotation_quaternion(), first * thigh.basis.get_rotation_quaternion(), then * shin.basis.get_rotation_quaternion(), foot.basis.get_rotation_quaternion()]
	for i in 3:
		bones.set_bone_pose_rotation(leg[i], turned[i].inverse() * turned[i + 1])


## The lowest corners of the skin of each foot, in the frame of its bone.
static func soles(node: Node3D, bones_: Skeleton3D) -> Dictionary:
	var out := {}
	var mesh: MeshInstance3D = node.find_children("*", "MeshInstance3D", true, false)[0]
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in points.size():
			for k in 4:
				if arrays[Mesh.ARRAY_WEIGHTS][4 * i + k] > 0.4 and points[i].y < 0.002:
					var bind: int = arrays[Mesh.ARRAY_BONES][4 * i + k]
					var bone := mesh.skin.get_bind_bone(bind)
					if bone < 0:
						bone = bones_.find_bone(mesh.skin.get_bind_name(bind))
					var corner := mesh.skin.get_bind_pose(bind) * points[i]
					if corner not in out.get(bone, []):
						out[bone] = out.get(bone, []) + [corner]
	return out
