extends RefCounted
## One shared hinged mouth or bill for animals and monsters (#265).
##
## A model states only what its mouth IS (in catalog.json or motion_meta.json):
##   joint, parent, hinge_m, upper_m, lower_m, depth_m, open_deg, shut_deg, inside.
## This class sets the jaw pose on top of any clip pose from what the body is doing:
## biting (from the known tick of contact), holding prey, eating, calling, breathing
## hard, or resting. No per-model timing table and no branch by creature name.

const TICKS := 64.0
## Nominal gripping pocket inside the usable mouth cavity, from back (0) to front teeth (1).
## Matches tools/art/wildlife/measure.py MOUTH_BITE_FRAC.
const BITE_FRAC := 0.72
## Opening time before contact [s] so the open mouth reads clearly at play distance.
const OPEN_LEAD := 0.28
## Brief peak gape hold at contact [s] so contact reads wide open even at 30 Hz before snapping shut.
const PEAK_HOLD := 0.020
## Closing duration from peak gape onto prey (or shut on a miss) [s].
const SNAP_SEC := 0.065
## Total time from contact until the jaw is fully clamped or shut [s].
const CLOSE_SEC := PEAK_HOLD + SNAP_SEC
## Brief clench after a miss before relaxing to rest [s].
const CLENCH_SEC := 0.08
## Smooth relaxation to rest after a miss or release [s].
const RELAX_SEC := 0.14
## Minimum clearance angle past clamp_angle at contact so both tooth rows clear the prey [deg].
const CLEAR_MARGIN_DEG := 14.0
## Default opening share of open_deg on a bite or miss.
const OPEN_SHARE := 0.88
## Mode shares and rhythms for eating, calling and breathing hard (all scaled from open_deg).
const EAT_SHARE := 0.28
const EAT_HZ := 2.2
const CALL_SHARE := 0.75
const PANT_BASE := 0.16
const PANT_AMP := 0.10
const PANT_HZ := 2.6
## Smooth transition time for non-bite mode changes [s].
const BLEND_SEC := 0.12

enum Mode { REST, BITE, HOLD, EAT, CALL, PANT }

var spec: Dictionary
var joint_name := ""
var parent_name := ""
var joint_idx := -1
var parent_idx := -1
var hinge := Vector3.ZERO
var upper := Vector3.ZERO
var lower := Vector3.ZERO
var depth := 0.0
var open_rad := 0.0
var shut_rad := 0.0
var inside := ""

var mode: int = Mode.REST
var angle := 0.0
var bite_elapsed := 0.0
var bite_contact_s := 0.0
var bite_thickness := 0.0
var bite_hit := false
var bite_z := 0.0
var hold_thickness := 0.0
var hold_z := 0.0

var _start_angle := 0.0
var _peak_angle := 0.0
var _clamp_angle := 0.0
var _clock := 0.0
var _intensity := 1.0
var _relax_from := 0.0
var _relax_at := INF


func _init(spec_: Dictionary, bones: Skeleton3D = null) -> void:
	spec = spec_
	if spec.is_empty():
		return
	joint_name = str(spec.get("joint", ""))
	parent_name = str(spec.get("parent", ""))
	hinge = _vec3(spec.get("hinge_m", [0.0, 0.0, 0.0]))
	upper = _vec3(spec.get("upper_m", [0.0, 0.0, 0.0]))
	lower = _vec3(spec.get("lower_m", [0.0, 0.0, 0.0]))
	depth = float(spec.get("depth_m", 0.0))
	open_rad = deg_to_rad(maxf(0.0, float(spec.get("open_deg", 0.0))))
	shut_rad = deg_to_rad(minf(0.0, float(spec.get("shut_deg", 0.0))))
	inside = str(spec.get("inside", ""))
	if bones != null and joint_name != "" and parent_name != "":
		joint_idx = bones.find_bone(joint_name)
		parent_idx = bones.find_bone(parent_name)
	bite_z = bite_depth(0.0)
	hold_z = bite_z


func valid() -> bool:
	return joint_idx >= 0 and parent_idx >= 0 and depth > 0.0 and open_rad > 0.0


## Usable paired tooth length along +Z from the hinge [m].
func front_z() -> float:
	return minf(upper.z, lower.z)


## Back of the usable mouth cavity along +Z from the hinge [m].
func back_z() -> float:
	return maxf(0.005, front_z() - depth)


## Where along +Z from the hinge a body of `thickness_m` sits cleanly between the teeth.
## Optional `along_m` is the prey's horizontal extent along the bite line; when given, keeps its
## rear surface clear of the back of the mouth cavity.
func bite_depth(thickness_m: float, along_m := 0.0) -> float:
	var zf := front_z()
	var zb := back_z()
	var nom := lerpf(zb, zf, BITE_FRAC)
	if thickness_m <= 0.0 and along_m <= 0.0:
		return nom
	var r := thickness_m * 0.5
	# Keep clear of the back of the mouth and leave full clearance margin at peak opening.
	var clear_rad := maxf(open_rad * 0.55, open_rad - deg_to_rad(CLEAR_MARGIN_DEG))
	var need_z := r / maxf(0.05, tan(clear_rad * 0.5))
	var back_clear := zb + 0.016 + maxf(r * 0.65, along_m * 0.5)
	return clampf(maxf(nom, maxf(back_clear, need_z)), zb, zf)


## Updates the active gripping depth along +Z from the hinge (recomputing peak and clamp angles).
func set_bite_depth(at_z: float) -> void:
	if mode != Mode.BITE:
		return
	bite_z = clampf(at_z, back_z(), front_z())
	_peak_angle = open_angle_for(bite_thickness, bite_z)
	_clamp_angle = clamp_angle(bite_thickness, bite_z) if bite_hit else shut_rad


## Plans where and from which direction this mouth takes a prey body of given dimensions and long
## axis so nothing of the prey enters the predator's head, neck or body outside the jaw space.
## - Short prey (length <= usable mouth depth) is taken directly at its center.
## - Long prey is taken ACROSS its long axis (crosswise, slightly from above) whenever reachable
##   within `max_turn_rad` and clear of the predator's body.
## - Otherwise (prey flees straight away or turn is out of range), takes the near end that fits
##   strictly inside the usable depth of the mouth.
func plan_grip(
	prey_center: Vector3,
	prey_axis: Vector3,
	prey_length: float,
	prey_width: float,
	prey_thickness: float,
	approach_dir: Vector3,
	pred_pos: Vector3,
	max_turn_rad := deg_to_rad(62.0),
) -> Dictionary:
	var app := Vector3(approach_dir.x, 0.0, approach_dir.z)
	if app.length_squared() < 1e-6:
		app = Vector3.BACK
	else:
		app = app.normalized()
	var w := prey_width if prey_width > 0.0 else prey_thickness
	var fit_room := maxf(0.015, front_z() - back_z() - 0.024)
	var axis := Vector3(prey_axis.x, 0.0, prey_axis.z)
	if prey_length <= 2.0 * fit_room or axis.length_squared() < 1e-6:
		var z_short := front_z() if maxf(w, prey_length) > fit_room else bite_depth(prey_thickness, maxf(w, prey_length))
		return {"point": prey_center, "bite_dir": app, "crosswise": true, "pitch_down": 0.0, "along": maxf(w, prey_length), "bite_z": z_short}
	axis = axis.normalized()

	# Pick the perpendicular (crosswise) direction closest to the predator's approach.
	var cross_dir := Vector3(axis.z, 0.0, -axis.x).normalized()
	if cross_dir.dot(app) < 0.0:
		cross_dir = -cross_dir
	var turn_needed := acos(clampf(app.dot(cross_dir), -1.0, 1.0))

	# Crosswise is reachable if within joint turn limits AND the predator's body sits clear to the
	# approaching side (or the prey is already nearly perpendicular to the approach line).
	var to_prey := Vector3(prey_center.x - pred_pos.x, 0.0, prey_center.z - pred_pos.z)
	var side_dist := to_prey.dot(cross_dir)
	var along_off := absf(to_prey.dot(axis))
	var body_clear := side_dist >= w * 0.5 + 0.08 or (turn_needed <= deg_to_rad(32.0) and side_dist > 0.04)
	var flank_reach := maxf(0.65, prey_length * 1.5) if side_dist >= w * 0.5 + 0.10 else maxf(0.18, prey_length * 0.65)
	var within_flank := along_off <= flank_reach
	if turn_needed <= max_turn_rad and body_clear and within_flank:
		return {
			"point": prey_center,
			"bite_dir": cross_dir,
			"crosswise": true,
			"pitch_down": deg_to_rad(12.0),
			"along": w,
			"bite_z": front_z(),
		}

	# Fallback: only an end can be reached within turn/body limits -> take the near end at the front
	# teeth (bite_z = front_z) so nothing of the prey extends behind back_z into head or neck.
	var z_end := front_z()
	var c_ax := absf(app.dot(axis))
	var s_ax := sqrt(maxf(0.0, 1.0 - c_ax * c_ax))
	var half_len := prey_length * 0.5
	var half_w := w * 0.5
	var back_proj := half_len * c_ax + half_w * s_ax
	if back_proj <= fit_room:
		return {"point": prey_center, "bite_dir": app, "crosswise": false, "pitch_down": 0.0, "along": 2.0 * back_proj, "bite_z": z_end}
	# Move the grip point toward whichever end of `axis` faces the predator (-app).
	var end_sign := -1.0 if app.dot(axis) >= 0.0 else 1.0
	var need_shift := (back_proj - fit_room) / maxf(0.25, c_ax)
	var shift := clampf(need_shift, 0.0, maxf(0.0, half_len - 0.012))
	var grip_pt := prey_center + axis * (end_sign * shift)
	var rem_back := (half_len - shift) * c_ax + half_w * s_ax
	return {
		"point": grip_pt,
		"bite_dir": app,
		"crosswise": false,
		"pitch_down": deg_to_rad(6.0),
		"along": 2.0 * rem_back,
		"bite_z": z_end,
	}


## Exact jaw angle [rad] at which both upper and lower tooth rows touch a body of `thickness_m`
## centered at depth `at_z`. Returns `shut_rad` for `thickness_m <= 0`.
func clamp_angle(thickness_m: float, at_z := -1.0) -> float:
	if thickness_m <= 0.0:
		return shut_rad
	var z := bite_depth(thickness_m) if at_z < 0.0 else clampf(at_z, back_z(), front_z())
	var r := thickness_m * 0.5
	# Solve: z * sin(theta) + (upper.y - r) * cos(theta) = lower.y + r
	var a := z
	var b := upper.y - r
	var c := lower.y + r
	var m := sqrt(a * a + b * b)
	if m < 1e-6:
		return open_rad
	var theta := asin(clampf(c / m, -1.0, 1.0)) - atan2(b, a)
	return clampf(theta, shut_rad, open_rad)


## Widest opening angle [rad] at contact: always wider than `clamp_angle(thickness_m)` by at least
## CLEAR_MARGIN_DEG (within open_rad) so both tooth rows clear the prey on arrival.
func open_angle_for(thickness_m: float, at_z := -1.0) -> float:
	var base := open_rad * OPEN_SHARE
	if thickness_m <= 0.0:
		return base
	var clamped := clamp_angle(thickness_m, at_z)
	return minf(open_rad, maxf(base, clamped + deg_to_rad(CLEAR_MARGIN_DEG)))


## Diameter [m] of the circle tangent to both upper and lower tooth rows at `angle_rad` and `at_z`.
func inscribed_diameter(angle_rad: float, at_z := -1.0) -> float:
	var z := bite_depth(0.0) if at_z < 0.0 else at_z
	var denom := 1.0 + cos(angle_rad)
	if denom < 1e-5:
		return 0.0
	var r := (z * sin(angle_rad) + upper.y * cos(angle_rad) - lower.y) / denom
	return maxf(0.0, 2.0 * r)


## Tip-to-tip chord between front upper and front lower teeth at `angle_rad` [m].
func tip_opening(angle_rad: float) -> float:
	var u := Vector3(0.0, upper.y, front_z())
	var l := Quaternion(Vector3.RIGHT, angle_rad) * Vector3(0.0, lower.y, front_z())
	return u.distance_to(l)


## Center point between the jaws in `parent` (head) local space at `angle_rad` and `at_z`.
func grip_local(angle_rad := -1.0, at_z := -1.0) -> Vector3:
	var ang := angle if angle_rad < 0.0 else angle_rad
	var z := active_z() if at_z < 0.0 else at_z
	var r := 0.5 * inscribed_diameter(ang, z)
	return hinge + Vector3(0.0, upper.y - r, z)


## Active gripping depth along +Z from the hinge [m].
func active_z() -> float:
	if mode == Mode.HOLD:
		return hold_z
	if mode == Mode.BITE:
		return bite_z
	return bite_depth(0.0)


## Begins a bite that reaches peak opening right at `ticks` (at 64 ticks/s) and closes afterwards.
func start_bite(ticks: int, thickness_m := 0.0, hit := false) -> void:
	mode = Mode.BITE
	bite_elapsed = 0.0
	bite_contact_s = maxf(1.0 / TICKS, float(ticks) / TICKS)
	bite_thickness = maxf(0.0, thickness_m)
	bite_hit = hit and bite_thickness > 0.0
	bite_z = bite_depth(bite_thickness)
	_start_angle = angle
	_peak_angle = open_angle_for(bite_thickness, bite_z)
	_clamp_angle = clamp_angle(bite_thickness, bite_z) if bite_hit else shut_rad
	_relax_at = INF


## Updates whether the active bite hits and the thickness of what it catches (callable up to contact).
func set_bite_outcome(hit: bool, thickness_m := -1.0) -> void:
	if mode != Mode.BITE:
		return
	if thickness_m >= 0.0:
		bite_thickness = thickness_m
		bite_z = bite_depth(bite_thickness)
		_peak_angle = open_angle_for(bite_thickness, bite_z)
	bite_hit = hit and bite_thickness > 0.0
	_clamp_angle = clamp_angle(bite_thickness, bite_z) if bite_hit else shut_rad


## Holds an object of `thickness_m` directly (or continues holding after a bite lands).
func hold(thickness_m: float) -> void:
	mode = Mode.HOLD
	hold_thickness = maxf(0.0, thickness_m)
	hold_z = bite_depth(hold_thickness)
	_clamp_angle = clamp_angle(hold_thickness, hold_z)
	_relax_at = INF


## Releases a held object or cancels a non-resting mode, easing smoothly back to rest.
func release() -> void:
	if mode == Mode.REST and absf(angle) < 1e-5:
		return
	mode = Mode.REST
	_relax_from = angle
	_relax_at = 0.0
	hold_thickness = 0.0


func set_eating(active: bool) -> void:
	if mode == Mode.BITE or mode == Mode.HOLD:
		return
	if active:
		mode = Mode.EAT
		_relax_at = INF
	elif mode == Mode.EAT:
		release()


func set_calling(active: bool, intensity := 1.0) -> void:
	if mode == Mode.BITE or mode == Mode.HOLD:
		return
	if active:
		mode = Mode.CALL
		_intensity = clampf(intensity, 0.0, 1.0)
		_relax_at = INF
	elif mode == Mode.CALL:
		release()


func set_panting(exertion: float) -> void:
	if mode == Mode.BITE or mode == Mode.HOLD:
		return
	var level := clampf(exertion, 0.0, 1.0)
	if level > 0.05:
		mode = Mode.PANT
		_intensity = level
		_relax_at = INF
	elif mode == Mode.PANT:
		release()


func is_biting() -> bool:
	return mode == Mode.BITE


func is_holding() -> bool:
	return mode == Mode.HOLD


## True once a hit bite has closed onto its prey (clamped or holding).
func is_clamped() -> bool:
	if mode == Mode.HOLD:
		return true
	return mode == Mode.BITE and bite_hit and bite_elapsed >= bite_contact_s + CLOSE_SEC - 1e-5


## Advances the jaw state by `delta` [s]. Continuous across any framerate (30..240 Hz).
func step(delta: float) -> void:
	if delta <= 0.0:
		return
	_clock += delta
	match mode:
		Mode.BITE:
			bite_elapsed += delta
			angle = _bite_angle(bite_elapsed)
			if bite_hit and bite_elapsed >= bite_contact_s + CLOSE_SEC:
				mode = Mode.HOLD
				hold_thickness = bite_thickness
				hold_z = bite_z
				angle = _clamp_angle
			elif not bite_hit and bite_elapsed >= bite_contact_s + CLOSE_SEC + CLENCH_SEC + RELAX_SEC:
				mode = Mode.REST
				angle = 0.0
		Mode.HOLD:
			var rate := 1.0 - exp(-delta / 0.03)
			angle = lerpf(angle, _clamp_angle, rate)
		Mode.EAT:
			var wave := 0.5 - 0.5 * cos(TAU * EAT_HZ * _clock)
			var want := open_rad * EAT_SHARE * (0.25 + 0.75 * wave)
			angle = lerpf(angle, want, 1.0 - exp(-delta / (BLEND_SEC * 0.5)))
		Mode.CALL:
			var want := open_rad * CALL_SHARE * _intensity
			angle = lerpf(angle, want, 1.0 - exp(-delta / BLEND_SEC))
		Mode.PANT:
			var breath := 0.5 + 0.5 * sin(TAU * PANT_HZ * _clock)
			var want := open_rad * (PANT_BASE + PANT_AMP * breath) * _intensity
			angle = lerpf(angle, want, 1.0 - exp(-delta / BLEND_SEC))
		Mode.REST:
			if is_finite(_relax_at):
				_relax_at += delta
				var u := clampf(_relax_at / RELAX_SEC, 0.0, 1.0)
				angle = lerpf(_relax_from, 0.0, smoothstep(0.0, 1.0, u))
				if u >= 1.0:
					angle = 0.0
					_relax_at = INF
			else:
				angle = lerpf(angle, 0.0, 1.0 - exp(-delta / RELAX_SEC))
				if absf(angle) < 1e-5:
					angle = 0.0


func _bite_angle(t: float) -> float:
	if t <= bite_contact_s:
		# Open smoothly in good time (~OPEN_LEAD before contact) and reach peak right at contact.
		if bite_contact_s <= OPEN_LEAD:
			var u := clampf(t / bite_contact_s, 0.0, 1.0)
			var w := pow(sin(0.5 * PI * u), 1.25)
			return lerpf(_start_angle, _peak_angle, w)
		var lead_start := bite_contact_s - OPEN_LEAD
		var early_share := 0.35 * minf(1.0, lead_start / OPEN_LEAD)
		var early_peak := lerpf(_start_angle, _peak_angle, early_share)
		if t < lead_start:
			var u0 := clampf(t / lead_start, 0.0, 1.0)
			return lerpf(_start_angle, early_peak, smoothstep(0.0, 1.0, u0))
		var u1 := clampf((t - lead_start) / OPEN_LEAD, 0.0, 1.0)
		var w1 := pow(sin(0.5 * PI * u1), 1.25)
		return lerpf(early_peak, _peak_angle, w1)
	var after := t - bite_contact_s
	if after <= PEAK_HOLD:
		return _peak_angle
	var close := after - PEAK_HOLD
	if close <= SNAP_SEC:
		var v := clampf(close / SNAP_SEC, 0.0, 1.0)
		return lerpf(_peak_angle, _clamp_angle, smoothstep(0.0, 1.0, v))
	if bite_hit:
		return _clamp_angle
	var relax := close - SNAP_SEC - CLENCH_SEC
	if relax <= 0.0:
		return _clamp_angle
	var r := clampf(relax / RELAX_SEC, 0.0, 1.0)
	return lerpf(_clamp_angle, 0.0, smoothstep(0.0, 1.0, r))


## Applies the current jaw opening on top of the skeleton's posed head.
func apply(bones: Skeleton3D) -> void:
	if not valid():
		return
	var rest_rot := bones.get_bone_rest(joint_idx).basis.get_rotation_quaternion()
	bones.set_bone_pose_rotation(joint_idx, rest_rot * Quaternion(Vector3.RIGHT, angle))


## World transform of the mouth grip pocket (bisector orientation, origin centered between teeth).
func hold_transform(bones: Skeleton3D) -> Transform3D:
	var head_world := bones.global_transform * bones.get_bone_global_pose(parent_idx)
	var origin_local := grip_local(angle, active_z())
	var bisector := Basis(Vector3.RIGHT, angle * 0.5)
	return head_world * Transform3D(bisector, origin_local)


## World endpoints [back, front] of the upper and lower tooth rows as posed on `bones`.
func tooth_segments_world(bones: Skeleton3D) -> Dictionary:
	var head_world := bones.global_transform * bones.get_bone_global_pose(parent_idx)
	var jaw_world := bones.global_transform * bones.get_bone_global_pose(joint_idx)
	var zb := back_z()
	return {
		"upper": [head_world * (hinge + Vector3(0.0, upper.y, zb)), head_world * (hinge + Vector3(0.0, upper.y, upper.z))],
		"lower": [jaw_world * Vector3(0.0, lower.y, zb), jaw_world * Vector3(0.0, lower.y, lower.z)],
	}


## Signed distances (upper_surface_gap, lower_surface_gap) [m] from the posed upper and lower tooth
## planes to a prey sphere of `radius_m` centered at `prey_center_world`. Positive means clearance
## outside the prey; 0 means flush contact; negative means penetration.
func tooth_surface_gaps(bones: Skeleton3D, prey_center_world: Vector3, radius_m: float) -> Vector2:
	var head_world := bones.global_transform * bones.get_bone_global_pose(parent_idx)
	var jaw_world := bones.global_transform * bones.get_bone_global_pose(joint_idx)
	var p_head := head_world.affine_inverse() * prey_center_world
	var p_jaw := jaw_world.affine_inverse() * prey_center_world
	# Upper tooth surface is y = hinge.y + upper.y facing -Y into the mouth.
	var upper_gap := (hinge.y + upper.y) - p_head.y - radius_m
	# Lower tooth surface is y = lower.y in jaw local space facing +Y into the mouth.
	var lower_gap := p_jaw.y - lower.y - radius_m
	return Vector2(upper_gap, lower_gap)


## True if `prey_center_world` (radius `radius_m`) lies longitudinally between back and front teeth
## and vertically between upper and lower tooth surfaces (within `tol_m`).
func encloses_prey(bones: Skeleton3D, prey_center_world: Vector3, radius_m: float, tol_m := 0.005) -> bool:
	var head_world := bones.global_transform * bones.get_bone_global_pose(parent_idx)
	var p_in_hinge := (head_world.affine_inverse() * prey_center_world) - hinge
	if p_in_hinge.z < back_z() - tol_m or p_in_hinge.z > maxf(upper.z, lower.z) + tol_m:
		return false
	var gaps := tooth_surface_gaps(bones, prey_center_world, radius_m)
	return gaps.x >= -tol_m and gaps.y >= -tol_m


static func _vec3(arr: Array) -> Vector3:
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
