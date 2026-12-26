extends RefCounted
## Simple limp prey helper for fox bite films and tests (#265).
## Runs normally via onward.gd before capture; once caught, transitions cleanly into a limp hanging
## posture pinned to the predator's mouth hold_transform() without any leap, with gentle pendulum
## sway from braking deceleration.

const Onward := preload("res://wildlife/onward.gd")

const LIMP_BLEND_SEC := 0.20
const SWING_OMEGA := 10.5
const SWING_ZETA := 0.55

var node: Node3D
var bones: Skeleton3D
var onward: Onward
## Bone on the prey that is gripped (e.g. "chest") and its local vertical thickness [m].
var grip_bone := -1
var grip_offset := Vector3.ZERO
var thickness_m := 0.125

var caught := false
var _limp_at := 0.0
var _caught_pose: Array = []
var _caught_rel_rot := Quaternion.IDENTITY
var _rel_yaw := 0.0
var _swing := 0.0
var _swing_vel := 0.0
var _prev_vel := Vector3.ZERO
var _ear_give := 0.0
var _ear_flat := 0.0
var _ear_side := 0.0
var _ear_side_init := false
var _caught_ear_side := 0.0


func _init(row: Dictionary, node_: Node3D, who: int, thickness := 0.148) -> void:
	node = node_
	onward = Onward.new(row, node, who)
	bones = onward.bones
	thickness_m = thickness
	grip_bone = bones.find_bone("chest")
	if grip_bone < 0:
		grip_bone = 0
	# Balanced center of the adult rabbit's 5-voxel chest (z=2..6 -> mid 4.5 = +0.5 voxel above chest
	# pivot at 4; z_godot=+0.016 sits cleanly between head and rear hump for crosswise carry).
	grip_offset = Vector3(0.0, 0.0156, 0.016)


## World position of the prey's gripped torso center.
func grip_world() -> Vector3:
	return bones.global_transform * (bones.get_bone_global_pose(grip_bone) * grip_offset)


## Advances free-running motion before capture.
func show_free(delta: float, speed: float, heading: float, act: String, now: float) -> void:
	onward.show(delta, speed, heading, act, now)


## Keeps a fleeing rabbit's ears laid flat on its back, then smoothly sweeps BOTH ears together
## toward the far side of the biter (low and close along the neck) whenever the muzzle closes in.
## Uses a continuous lateral bias from the biter's body in head space so the ears never flip sign,
## rise into antennae, or pass through each other, the head, or the muzzle.
func deflect_ears(delta: float, muzzle_world: Vector3, biter_world := Vector3.INF, clearance := 0.34) -> void:
	var head_idx := bones.find_bone("head")
	if head_idx < 0:
		return
	var head_gp := bones.global_transform * bones.get_bone_global_pose(head_idx)
	var ref_w := biter_world if is_finite(biter_world.x) else muzzle_world
	var biter_in_head := head_gp.affine_inverse() * ref_w
	# +1 when biter is on rabbit's left (+X) -> sweep ears to far side (-X); -1 when on right (-X).
	var want_side := clampf(biter_in_head.x / 0.12, -1.0, 1.0)
	var dt := maxf(delta, 1e-4)
	var side_rate := 1.0 - exp(-dt / 0.05)
	if not _ear_side_init:
		_ear_side_init = true
		_ear_side = want_side
	else:
		_ear_side = lerpf(_ear_side, want_side, side_rate)

	# A chased rabbit lays its ears flat on its back as the predator closes within 2.2 m.
	var biter_dist := head_gp.origin.distance_to(ref_w)
	var want_flat := clampf((2.2 - biter_dist) / 1.0, 0.0, 1.0)
	_ear_flat = lerpf(_ear_flat, want_flat, 1.0 - exp(-dt / 0.12))

	var min_dist := INF
	var ear_indices: Array[int] = []
	for ear_name: String in ["ear_l", "ear_r"]:
		var idx := bones.find_bone(ear_name)
		if idx < 0:
			continue
		ear_indices.append(idx)
		var gp := bones.global_transform * bones.get_bone_global_pose(idx)
		var base_w := gp.origin
		var tip_w := gp * Vector3(0.0, 0.156, 0.0)
		var ab := tip_w - base_w
		var t := clampf((muzzle_world - base_w).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
		var closest := base_w + ab * t
		min_dist = minf(min_dist, closest.distance_to(muzzle_world))
	if ear_indices.is_empty():
		return

	var want_g := clampf((clearance - min_dist) / maxf(0.06, clearance * 0.53), 0.0, 1.0)
	var g_rate := 1.0 - exp(-dt / 0.045)
	_ear_give = lerpf(_ear_give, want_g, g_rate)
	if _ear_flat <= 1e-4 and _ear_give <= 1e-4:
		return

	var flat_q := Quaternion(Vector3.RIGHT, deg_to_rad(-82.0))
	for idx: int in ear_indices:
		var ear_side := 1.0 if bones.get_bone_name(idx) == "ear_l" else -1.0
		# Far ear (ear_side * _ear_side < 0) leads slightly wider so the near ear never overtakes it.
		var far_w := 0.5 - 0.5 * ear_side * _ear_side
		var laid_q := bones.get_bone_pose_rotation(idx).slerp(flat_q, _ear_flat)
		var yaw_deg := lerpf(48.0, 56.0, far_w) * _ear_side * _ear_give
		var roll_deg := lerpf(10.0, 12.0, far_w) * _ear_side * _ear_give
		var q_head := Quaternion(Vector3.UP, deg_to_rad(yaw_deg)) \
			* Quaternion(Vector3.BACK, deg_to_rad(roll_deg))
		bones.set_bone_pose_rotation(idx, (q_head * laid_q).normalized())


## Latches the prey into the predator's mouth at the exact current world transform (zero leap).
func catch_in(mouth_hold: Transform3D, vel_world: Vector3) -> void:
	caught = true
	_limp_at = 0.0
	_prev_vel = vel_world
	_swing = 0.0
	_swing_vel = 0.0
	_caught_ear_side = _ear_side
	_caught_pose.clear()
	for i in bones.get_bone_count():
		_caught_pose.append([bones.get_bone_pose_position(i), bones.get_bone_pose_rotation(i)])
	# Preserve the exact orientation at latch time so there is zero leap, and record crosswise yaw.
	var grip_now := grip_world()
	node.global_position += mouth_hold.origin - grip_now
	_caught_rel_rot = mouth_hold.basis.get_rotation_quaternion().inverse() * node.global_basis.get_rotation_quaternion()
	var m_fwd := Vector3(mouth_hold.basis.z.x, 0.0, mouth_hold.basis.z.z)
	var p_fwd := Vector3(node.global_basis.z.x, 0.0, node.global_basis.z.z)
	var m_yaw := atan2(m_fwd.x, m_fwd.z) if m_fwd.length_squared() > 1e-4 else 0.0
	var p_yaw := atan2(p_fwd.x, p_fwd.z) if p_fwd.length_squared() > 1e-4 else 0.0
	_rel_yaw = angle_difference(m_yaw, p_yaw)


## Updates the limp hanging prey while held by `mouth_hold`, hanging downward under gravity with
## gentle pendulum sway from braking deceleration.
func show_held(delta: float, mouth_hold: Transform3D, vel_world: Vector3) -> void:
	if not caught:
		return
	_limp_at += delta
	var limp := smoothstep(0.0, 1.0, clampf(_limp_at / LIMP_BLEND_SEC, 0.0, 1.0))

	# Simple damped pendulum response to forward/braking acceleration along the fox's horizontal heading.
	var accel := (vel_world - _prev_vel) / maxf(delta, 1e-4)
	_prev_vel = vel_world
	var m_fwd := Vector3(mouth_hold.basis.z.x, 0.0, mouth_hold.basis.z.z)
	var fwd := m_fwd.normalized() if m_fwd.length_squared() > 1e-4 else Vector3.BACK
	var m_yaw := atan2(fwd.x, fwd.z)
	var drive := clampf(-accel.dot(fwd) / 16.0, -0.35, 0.35)
	_swing_vel += (SWING_OMEGA * SWING_OMEGA * (drive - _swing) - 2.0 * SWING_ZETA * SWING_OMEGA * _swing_vel) * delta
	_swing = clampf(_swing + _swing_vel * delta, -0.4, 0.4)

	# Blend from the captured running pose into a relaxed limp hanging posture:
	# chest stays level in the jaws while BOTH rump/hindlegs (-Z) and neck/head/forelegs (+Z) droop
	# downward under gravity and ears flop downward.
	for i in bones.get_bone_count():
		var bname := bones.get_bone_name(i)
		var base_pos: Vector3 = _caught_pose[i][0]
		var base_rot: Quaternion = _caught_pose[i][1]
		var target_pos := bones.get_bone_rest(i).origin
		var target_rot := bones.get_bone_rest(i).basis.get_rotation_quaternion()
		match bname:
			"root":
				# Negative X pitches back (-Z rump) downward under gravity.
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(-28.0))
			"chest":
				# Counter-pitch chest so the gripped torso stays roughly horizontal in the jaws.
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(28.0))
			"neck":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(36.0))
			"head":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(34.0))
			"ear_l", "ear_r":
				# Drape ears downward smoothly around the side of the head via a low lateral
				# waypoint so they slide straight into a limp hang without ever rising upright.
				var es := 1.0 if bname == "ear_l" else -1.0
				var side_sign := _caught_ear_side if absf(_caught_ear_side) > 0.2 else -es
				var far_w := 0.5 - 0.5 * es * side_sign
				var mid_roll := lerpf(74.0, 92.0, far_w) * side_sign
				var mid_rot := target_rot * Quaternion(Vector3.BACK, deg_to_rad(mid_roll)) * Quaternion(Vector3.RIGHT, deg_to_rad(-16.0))
				var end_roll := 18.0 * side_sign if es * side_sign < 0.0 else -14.0 * es
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(64.0)) * Quaternion(Vector3.BACK, deg_to_rad(end_roll))
				bones.set_bone_pose_position(i, base_pos.lerp(target_pos, limp))
				var q1 := base_rot.slerp(mid_rot, limp)
				var q2 := mid_rot.slerp(target_rot, limp)
				bones.set_bone_pose_rotation(i, q1.slerp(q2, limp).normalized())
				continue
			"thigh_f_l", "thigh_f_r":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(14.0))
			"shin_f_l", "shin_f_r":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(10.0))
			"foot_f_l", "foot_f_r":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(18.0))
			"thigh_b_l", "thigh_b_r":
				# Relaxed dangling hind legs with natural hock bend so feet hang clear of the ground.
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(18.0))
			"shin_b_l", "shin_b_r":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(-36.0))
			"foot_b_l", "foot_b_r":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(18.0))
			"tail":
				target_rot = target_rot * Quaternion(Vector3.RIGHT, deg_to_rad(-18.0))
		bones.set_bone_pose_position(i, base_pos.lerp(target_pos, limp))
		bones.set_bone_pose_rotation(i, base_rot.slerp(target_rot, limp))

	# When caught crosswise, settle cleanly perpendicular to the mouth (+-90 deg) so head hangs on
	# one side and hind legs on the other without angling back into the predator's chest or legs.
	var target_rel_yaw := _rel_yaw
	if absf(sin(_rel_yaw)) > 0.45:
		target_rel_yaw = (PI * 0.5) if _rel_yaw >= 0.0 else (-PI * 0.5)
	var cur_rel_yaw := lerpf(_rel_yaw, target_rel_yaw, limp)
	var caught_world_rot := mouth_hold.basis.get_rotation_quaternion() * _caught_rel_rot
	var side_axis := Vector3(fwd.z, 0.0, -fwd.x).normalized()
	var hang_world_rot := Quaternion(side_axis, _swing) * Quaternion(Vector3.UP, m_yaw + cur_rel_yaw)
	node.global_basis = Basis(caught_world_rot.slerp(hang_world_rot, limp))
	var cur_grip := grip_world()
	node.global_position += mouth_hold.origin - cur_grip
