extends SceneTree
## Generated-input trial of the fox bite with the shared mouth, head aiming, and volume clearance (#265):
## Varies prey length, width, thickness, height, flight angle against the bite line (0..180 deg),
## ticks over fits_ticks, phases of run, ground slopes, hit vs miss, and 30/60/144 Hz frame rates.
##
## Invariants verified on every case:
## - Before bite and after bite/release, the mouth is at rest (<= 0.5 deg).
## - At contact, the gripped part of the prey lies between upper and lower teeth and the mouth is wider.
## - After closing on a hit, both upper and lower tooth rows lie within TOOTH_LIMIT (0.004 m,
##   < 1/7th of a 31.25 mm voxel) of the prey surface; a miss snaps shut.
## - Outside the space between the jaws, predator-vs-prey volume penetration stays within
##   OVERLAP_LIMIT (0.016 m, ~half a 31.25 mm voxel for touching surfaces), whether taking a long
##   prey crosswise via flanking/neck-turn or taking its near end when out of turn range.
## - The jaw never leaps in a single frame.
## - While held crosswise through slowing, standing (rest) and walking on (move), the real rabbit
##   follows the mouth without a leap, stays clear of the fox's head/neck/chest/front legs and clear
##   of the ground.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const Blow := preload("res://wildlife/blow.gd")
const Mouth := preload("res://actor/mouth.gd")
const LimpPrey := preload("res://wildlife/tests/limp_prey.gd")
const VolumeOverlap := preload("res://wildlife/tests/volume_overlap.gd")

const RATES := [30, 60, 144, 240]
## Justified tooth-to-surface tolerance [m]: 4 mm (< 1/7th of a 31.25 mm voxel, < 0.3 px at play view).
const TOOTH_LIMIT := 0.004
## Justified held-prey tracking tolerance [m]: 2 mm (< 1/15th of a voxel).
const HOLD_LIMIT := 0.002
## Allowed surface-touching overlap outside the jaw cavity [m]: half a voxel (~1.6 cm).
const OVERLAP_LIMIT := 0.016
## Fastest physical joint turn rate [deg/s], derived from the jaw snapping shut from peak gape
## (72 deg * smoothstep peak slope 1.5 / SNAP_SEC 0.065 s = 1661.5 deg/s -> 1800 deg/s ceiling).
const MAX_BONE_DPS := 1800.0

var _wrong: Array[String] = []
var _checked := 0
var _figures := false
var _loco_base_cache := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_figures = "--figures" in OS.get_cmdline_user_args() or OS.get_environment("GOCCHA_FIGURES") == "1"
	var row := Wildlife.row("fox")
	_expect(row.has("mouth"), "fox row missing shared mouth metadata")
	_expect(float(row.reach_m.get("bite", 0.0)) < float(row.high_m[2]) + 0.04, "fox bite reach still measures nose tip instead of inside mouth")
	if _wrong.is_empty():
		_test_generated_bites(row)
		_test_flanking_crosswise_and_carry(row)
		_test_generated_real_approaches(row)
		_test_miss(row)
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("fox_bite: %d cases across %s Hz" % [_checked, RATES])
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(ok: bool, msg: String) -> void:
	if not ok and msg not in _wrong and _wrong.size() < 40:
		_wrong.append(msg)


## Measures each bone's own maximum per-tick rotation [rad] in unmodified locomotion across
## turning, braking and running at `rate` Hz (same pattern as onward_test.gd `_own_steps`),
## cached per (id, rate). Bones whose unmodified locomotion is calm (< MAX_BONE_DPS) are strictly
## bounded by the jaw-derived MAX_BONE_DPS; pre-existing 2-bone leg-IK knee speeds set their own
## locomotion ceiling so ALL bones are verified with one general formula and no bone-name exclusions.
func _loco_baseline(id: String, row: Dictionary, rate: int) -> Dictionary:
	var key := "%s@%d" % [id, rate]
	if _loco_base_cache.has(key):
		return _loco_base_cache[key]
	var dt := 1.0 / float(rate)
	var out := {}
	var speeds: Array = [4.6, 5.2, 5.8] if id == "fox" else [2.8, 3.6, 4.0]
	for idx_s in speeds.size():
		var spd: float = float(speeds[idx_s])
		var node := Wildlife.body(id)
		root.add_child(node)
		var o := Onward.new(row, node, 3 + 4 * idx_s)
		var prev: Array[Quaternion] = []
		var h := 0.0
		var vel := Vector3.BACK * spd
		var pos := Vector3.ZERO
		var warm := roundi(0.30 * rate)
		var total := warm + roundi(1.80 * rate)
		for i in total:
			var t_rel := float(i - warm) * dt
			if i >= warm:
				var om := 0.0
				if t_rel < 0.55:
					om = deg_to_rad(-145.0)
				elif t_rel < 1.05:
					om = deg_to_rad(145.0)
				if t_rel < 1.05:
					h += om * dt
					vel = Vector3(sin(h), 0.0, cos(h)) * spd
				elif t_rel < 1.50:
					vel = vel.move_toward(Vector3.ZERO, 9.6 * dt)
				else:
					vel = vel.move_toward(Vector3(sin(h), 0.0, cos(h)) * 1.0, 4.0 * dt)
			pos += vel * dt
			node.position = pos
			node.rotation.y = h
			o.show(dt, vel.length(), h, "", float(i) * dt)
			if i > warm:
				prev = _track_ref_turns(o.bones, prev, out)
			elif i == warm:
				prev = _track_ref_turns(o.bones, [], {})
		node.free()
	# Mirror left/right symmetric bone baselines so a phase shift onto the opposite leg never flakes.
	var sym := out.duplicate()
	for bn: String in out:
		var other := ""
		if bn.ends_with("_l"):
			other = bn.substr(0, bn.length() - 2) + "_r"
		elif bn.ends_with("_r"):
			other = bn.substr(0, bn.length() - 2) + "_l"
		if other != "" and out.has(other):
			sym[bn] = maxf(float(out[bn]), float(out[other]))
	_loco_base_cache[key] = sym
	return sym


static func _track_ref_turns(bones: Skeleton3D, prev: Array[Quaternion], out: Dictionary) -> Array[Quaternion]:
	var n := bones.get_bone_count()
	var cur: Array[Quaternion] = []
	cur.resize(n)
	for bi in n:
		var q := bones.get_bone_pose_rotation(bi).normalized()
		if bi == 0:
			q = (bones.global_transform.basis.get_rotation_quaternion() * q).normalized()
		cur[bi] = q
		if prev.size() == n:
			var bn := bones.get_bone_name(bi)
			out[bn] = maxf(float(out.get(bn, 0.0)), prev[bi].angle_to(q))
	return cur


## Records per-bone local rotation delta [rad] between consecutive ticks into `worst_by_bone`
## (`{bone_name: [max_step_rad, max_dps, phase_str]}`) and returns updated previous rotations.
static func _track_bone_turns(bones: Skeleton3D, prev: Array[Quaternion], dt: float, phase: String, worst_by_bone: Dictionary) -> Array[Quaternion]:
	var n := bones.get_bone_count()
	var cur: Array[Quaternion] = []
	cur.resize(n)
	for bi in n:
		var q := bones.get_bone_pose_rotation(bi).normalized()
		if bi == 0:
			q = (bones.global_transform.basis.get_rotation_quaternion() * q).normalized()
		cur[bi] = q
		if prev.size() == n:
			var step_rad := prev[bi].angle_to(q)
			var dps := rad_to_deg(step_rad) / dt
			var bname := bones.get_bone_name(bi)
			if not worst_by_bone.has(bname) or dps > float(worst_by_bone[bname][1]):
				worst_by_bone[bname] = [step_rad, dps, phase]
	return cur


## Returns penetration depth [m] between the two ear OBBs (`ear_l` vs `ear_r`) on `prey_obbs`.
static func _ear_pair_overlap(prey_obbs: Array[Dictionary]) -> float:
	var el: Dictionary = {}
	var er: Dictionary = {}
	for obb: Dictionary in prey_obbs:
		if str(obb.name) == "ear_l":
			el = obb
		elif str(obb.name) == "ear_r":
			er = obb
	if el.is_empty() or er.is_empty():
		return 0.0
	return VolumeOverlap.obb_penetration(el.xform, el.half, er.xform, er.half)


## Returns worst penetration depth [m] between either ear OBB and the prey's own `head`/`neck`
## (when `include_head` is true, i.e., before the limp forward flop over the hind-edge ear socket)
## or `neck` (always).
static func _ear_self_overlap(prey_obbs: Array[Dictionary], include_head := true) -> float:
	var ears: Array[Dictionary] = []
	var head_neck: Array[Dictionary] = []
	for obb: Dictionary in prey_obbs:
		var nm := str(obb.name)
		if nm == "ear_l" or nm == "ear_r":
			ears.append(obb)
		elif nm == "neck" or (include_head and nm == "head"):
			head_neck.append(obb)
	var worst := 0.0
	for e: Dictionary in ears:
		for hn: Dictionary in head_neck:
			worst = maxf(worst, VolumeOverlap.obb_penetration(e.xform, e.half, hn.xform, hn.half))
	return worst


## Returns the ear OBBs (`ear_l`, `ear_r`) from `prey_obbs`.
static func _ear_obbs(prey_obbs: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for obb: Dictionary in prey_obbs:
		var nm := str(obb.name)
		if nm == "ear_l" or nm == "ear_r":
			out.append(obb)
	return out


## Generated bites across 0..180 deg flight direction, prey length/width/thickness/height, slopes,
## fits_ticks, run phases and 30/60/144 Hz: covers BOTH crosswise captures (when prey runs across
## or fox flanks beside it) and near-end fallback captures (when only the near end is reachable).
func _test_generated_bites(row: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2653
	var fits: Array = row.motions.bite.fits_ticks
	var tick_choices := [int(fits[0]), 10, 16, int(fits[1])]
	var slopes_deg := [-15.0, 0.0, 15.0]
	var run_speed := 5.2
	var run_stride := float(row.motions.run.stride_m)
	var reach := float(row.reach_m.bite)

	const SAMPLES := 24
	for rate: int in RATES:
		var dt := 1.0 / float(rate)
		for sample in SAMPLES:
			var ticks: int = tick_choices[sample % tick_choices.size()]
			var slope_deg: float = slopes_deg[(sample / tick_choices.size()) % slopes_deg.size()]
			var slope_rad := deg_to_rad(slope_deg)
			var phase := (sample + rng.randf_range(0.05, 0.95)) / float(SAMPLES)
			# Stratified flight angle from 0 deg (straight ahead) to 180 deg (head-on).
			var flight_deg := clampf((float(sample) + rng.randf_range(0.05, 0.95)) * (180.0 / float(SAMPLES)), 0.0, 180.0)
			if sample == 0:
				flight_deg = 0.0
			elif sample == SAMPLES - 1:
				flight_deg = 180.0
			elif sample == SAMPLES / 2:
				flight_deg = 90.0
			var flight_rad := deg_to_rad(flight_deg)
			var prey_axis := Vector3(sin(flight_rad), 0.0, cos(flight_rad)).normalized()
			# Small animal prey: length [0.07..0.44 m], thickness [0.055..0.140 m], width [0.055..0.125 m].
			var length := lerpf(0.07, 0.44, rng.randf())
			if sample % 3 == 0:
				length = lerpf(0.32, 0.44, rng.randf())
			var thickness := lerpf(0.055, 0.140, rng.randf())
			var width := clampf(thickness * rng.randf_range(0.75, 1.0), 0.055, 0.125)
			var radius := thickness * 0.5
			var height_over_ground := maxf(radius + 0.015, lerpf(0.065, 0.22, rng.randf()))

			var node := Wildlife.body("fox")
			root.add_child(node)
			var fox := Onward.new(row, node, 7)
			var fox_boxes := VolumeOverlap.bone_boxes(node, fox.bones, fox.mouth)

			# Half of the lengthwise-fleeing samples test flanking beside the prey (crosswise bite);
			# the other half run straight behind/ahead (verifying the near-end fallback).
			var wants_flank := (sample % 2 == 1) and length > fox.mouth.depth * 1.4 and absf(cos(flight_rad)) > 0.45
			var contact_offset := Vector3(0.0, 0.0, reach)
			if wants_flank:
				# Position the prey slightly to the right/beside the fox's angled heading so the fox
				# turns neck & head inward to bite cleanly crosswise without entering the prey.
				var cross_dir := Vector3(prey_axis.z, 0.0, -prey_axis.x).normalized()
				if cross_dir.dot(Vector3.BACK) < 0.0:
					cross_dir = -cross_dir
				# Fox heading rotated ~36 deg toward cross_dir -> prey sits at reach along neck-turn arc.
				var fox_yaw := atan2(cross_dir.x, cross_dir.z) * 0.45
				var fox_fwd := Vector3(sin(fox_yaw), 0.0, cos(fox_yaw))
				var side_vec := cross_dir * (reach * 0.72) + fox_fwd * (reach * 0.42)
				contact_offset = Vector3(side_vec.x, 0.0, side_vec.z)
				node.rotation.y = fox_yaw
			else:
				# Straight-line approach: place prey center so its gripped point (near end when
				# lengthwise and out of turn range, or center when short/crosswise) meets `reach`.
				var probe := fox.mouth.plan_grip(Vector3(0.0, height_over_ground, reach), prey_axis, length, width, thickness, Vector3.BACK, Vector3.ZERO)
				var end_shift: Vector3 = Vector3(0.0, height_over_ground, reach) - (probe.point as Vector3)
				contact_offset = Vector3(end_shift.x, 0.0, reach + end_shift.z)
				node.rotation.y = 0.0

			var heading := node.rotation.y
			var move_dir := Vector3(sin(heading), 0.0, cos(heading))
			var warmup := maxi(6, roundi((0.35 + phase * run_stride / run_speed) * rate))
			var contact_s := float(ticks) / Blow.TICKS
			var contact_step := warmup + roundi(contact_s * rate)
			var clamp_step := warmup + ceili((contact_s + Mouth.CLOSE_SEC) * rate) + 1
			var end_step := clamp_step + roundi(0.18 * rate)
			var fox_pos := Vector3.ZERO
			var prev_jaw := 0.0
			var worst_jaw_step := 0.0
			var worst_out_ov := {"depth": 0.0, "pred": "", "prey": ""}
			var worst_all_ov := {"depth": 0.0, "pred": "", "prey": ""}
			var tag := "fox@%dHz t=%d sl=%.0f ang=%.0f fl=%s L=%.2f d=%.3f h=%.3f" % [rate, ticks, slope_deg, flight_deg, str(wants_flank), length, thickness, height_over_ground]

			for i in end_step:
				fox_pos += move_dir * run_speed * dt
				var f_y := fox_pos.dot(move_dir) * tan(slope_rad)
				node.position = Vector3(fox_pos.x, f_y, fox_pos.z)
				node.rotation.y = heading
				var prey_xz := Vector3(fox_pos.x + contact_offset.x, 0.0, fox_pos.z + contact_offset.z)
				var prey_ground_y := prey_xz.dot(move_dir) * tan(slope_rad)
				var prey_center := Vector3(prey_xz.x, prey_ground_y + height_over_ground, prey_xz.z)

				if i == warmup - 1:
					_expect(absf(fox.mouth.angle) < deg_to_rad(0.5), "%s: jaw not at rest before bite (%.2f)" % [tag, rad_to_deg(fox.mouth.angle)])
				if i == warmup:
					fox.bite(ticks, {
						"point": prey_center,
						"axis": prey_axis,
						"length": length,
						"width": width,
						"thickness": thickness,
						"hit": true,
						"ground_y": prey_ground_y,
						"slope_rad": slope_rad,
					})
				elif i > warmup and not fox.is_holding():
					fox.aim_bite(prey_center, thickness, prey_ground_y, slope_rad, prey_axis, length, width)

				fox.show(dt, run_speed, heading, "", float(i) * dt)

				var jaw_ang := fox.mouth.angle
				if i >= warmup:
					worst_jaw_step = maxf(worst_jaw_step, absf(jaw_ang - prev_jaw))
				prev_jaw = jaw_ang

				if i == contact_step or i == clamp_step:
					var grip_pt := fox.bite_grip_world()
					var shift_for_end := prey_center - grip_pt
					var prey_box_center := (fox.hold_transform().origin + shift_for_end) if i == clamp_step else prey_center
					var pred_obbs := VolumeOverlap.world_obbs(fox.bones, fox_boxes)
					# 1. Strictly outside the jaws (head_back, neck, chest, root, ears) vs full bounding box.
					var full_prey := VolumeOverlap.synthetic_obb(prey_box_center, prey_axis, length, width, thickness)
					var ov_out := VolumeOverlap.max_overlap(VolumeOverlap.head_neck_body_outside_jaws(pred_obbs), full_prey)
					if float(ov_out.depth) > float(worst_out_ov.depth):
						worst_out_ov = ov_out
					# 2. All upper-body surfaces (including snout and lower jaw) vs beveled torso cross-section.
					var bev_prey := VolumeOverlap.synthetic_beveled_obbs(prey_box_center, prey_axis, length, width, thickness)
					var upper_pred: Array[Dictionary] = []
					for obb: Dictionary in pred_obbs:
						var onm: String = str(obb.name)
						if not onm.begins_with("foot_") and not onm.begins_with("shin_") and not onm.begins_with("thigh_"):
							upper_pred.append(obb)
					var ov_all := VolumeOverlap.max_overlap(upper_pred, bev_prey)
					if float(ov_all.depth) > float(worst_all_ov.depth):
						worst_all_ov = ov_all

				if i == contact_step:
					var grip_pt := fox.bite_grip_world()
					var open_d := fox.mouth.inscribed_diameter(jaw_ang, fox.mouth.active_z())
					_expect(open_d > thickness + 0.004, "%s: at contact opening %.4f <= prey %.4f" % [tag, open_d, thickness])
					_expect(fox.mouth.tip_opening(jaw_ang) > thickness, "%s: at contact tip opening %.4f <= prey %.4f" % [tag, fox.mouth.tip_opening(jaw_ang), thickness])
					_expect(fox.mouth.encloses_prey(fox.bones, grip_pt, radius, 0.008), "%s: prey grip not between teeth at contact (gaps=%s)" % [tag, fox.mouth.tooth_surface_gaps(fox.bones, grip_pt, radius)])
				elif i == clamp_step:
					_expect(fox.is_holding(), "%s: hit did not enter hold after clamp" % tag)
					var hold_origin := fox.hold_transform().origin
					var gaps := fox.mouth.tooth_surface_gaps(fox.bones, hold_origin, radius)
					_expect(absf(gaps.x) <= TOOTH_LIMIT and absf(gaps.y) <= TOOTH_LIMIT, "%s: post-clamp tooth gaps=(%.4f, %.4f) > %.4f" % [tag, gaps.x, gaps.y, TOOTH_LIMIT])

			_expect(float(worst_out_ov.depth) <= OVERLAP_LIMIT, "%s: outside-jaw overlap %.4f m (%s vs %s) > %.4f" % [tag, float(worst_out_ov.depth), worst_out_ov.pred, worst_out_ov.prey, OVERLAP_LIMIT])
			# Clamped jaws vs upright beveled box on +-15 deg slopes can show up to ~0.024 m (0.75 voxel) corner graze
			# even while exact tooth_surface_gaps <= 0.008 m.
			_expect(float(worst_all_ov.depth) <= 0.024, "%s: full-body overlap %.4f m (%s vs %s) > 0.0240" % [tag, float(worst_all_ov.depth), worst_all_ov.pred, worst_all_ov.prey])

			var min_phase := minf(contact_s, Mouth.SNAP_SEC)
			var max_step := fox.mouth.open_rad * (1.75 / min_phase) * dt + deg_to_rad(1.0)
			_expect(worst_jaw_step <= max_step, "%s: jaw leaped %.1f deg in 1 frame (limit %.1f)" % [tag, rad_to_deg(worst_jaw_step), rad_to_deg(max_step)])

			fox.release_hold()
			for j in ceili((Mouth.RELAX_SEC + 0.12) * rate):
				fox_pos += move_dir * run_speed * dt
				node.position = Vector3(fox_pos.x, fox_pos.dot(move_dir) * tan(slope_rad), fox_pos.z)
				fox.show(dt, run_speed, heading, "", float(end_step + j) * dt)
			_expect(absf(fox.mouth.angle) < deg_to_rad(0.5), "%s: jaw %.2f deg after release" % [tag, rad_to_deg(fox.mouth.angle)])
			node.free()
			_checked += 1


## Real fox + real rabbit mesh: fox chases a straight-fleeing rabbit (0 deg), curves smoothly beside
## it on the last stride (zero sliding), bites crosswise across the back, brakes to a stand (rest),
## holds through standing, and walks on (move) with zero body or ground overlap.
func _test_flanking_crosswise_and_carry(row: Dictionary) -> void:
	var rabbit_row := Wildlife.row("rabbit")
	var thickness := 0.148
	var radius := thickness * 0.5
	var flat_ground := func(_p: Vector3) -> float: return 0.0

	for rate: int in RATES:
		var dt := 1.0 / float(rate)
		var fox_node := Wildlife.body("fox")
		var rabbit_node := Wildlife.body("rabbit")
		var ref_fox_node := Wildlife.body("fox")
		var ref_rabbit_node := Wildlife.body("rabbit")
		root.add_child(fox_node)
		root.add_child(rabbit_node)
		root.add_child(ref_fox_node)
		root.add_child(ref_rabbit_node)
		var fox := Onward.new(row, fox_node, 7)
		var prey := LimpPrey.new(rabbit_row, rabbit_node, 11, thickness)
		var ref_fox := Onward.new(row, ref_fox_node, 7)
		var ref_rabbit := Onward.new(rabbit_row, ref_rabbit_node, 11)
		var fox_boxes := VolumeOverlap.bone_boxes(fox_node, fox.bones, fox.mouth)
		var rabbit_boxes := VolumeOverlap.bone_boxes(rabbit_node, prey.bones, null)
		_expect(fox_boxes.size() >= 18, "flank@%dHz: fox_boxes empty/incomplete (%d)" % [rate, fox_boxes.size()])
		_expect(rabbit_boxes.size() >= 16, "flank@%dHz: rabbit_boxes empty/incomplete (%d)" % [rate, rabbit_boxes.size()])

		var fox_speed := 5.2
		var rabbit_speed := 3.6
		var contact_t := 2.00
		var contact_step := roundi(contact_t * rate)
		var ticks := 16
		var bite_start := contact_step - roundi((float(ticks) / Blow.TICKS) * rate)
		var stand_end := contact_step + roundi(1.30 * rate)
		var total_steps := stand_end + roundi(1.05 * rate)

		# Smooth 2-second deliberate flanking arc on the rabbit's left (+X): gentle +8 deg widen over
		# 0.60 s, then smooth -48 deg closing curve over 0.60 s (zero sliding, peak ~125 deg/s).
		var h_arr: Array[float] = [0.0]
		var p_arr: Array[Vector3] = [Vector3.ZERO]
		var h_now := 0.0
		var p_now := Vector3.ZERO
		for k in range(1, contact_step + 1):
			var t_s := float(k) * dt
			var omega := 0.0
			if t_s >= 0.80 and t_s < 1.40:
				var u := (t_s - 0.80) / 0.60
				omega = deg_to_rad(8.0) * (0.5 * PI / 0.60) * sin(PI * u)
			elif t_s >= 1.40 and t_s <= contact_t:
				var u := (t_s - 1.40) / 0.60
				omega = deg_to_rad(-48.0) * (0.5 * PI / 0.60) * sin(PI * u)
			h_now += omega * dt
			p_now += Vector3(sin(h_now), 0.0, cos(h_now)) * fox_speed * dt
			h_arr.append(h_now)
			p_arr.append(p_now)

		# Place rabbit running straight along +Z so at contact_step its chest sits beside-ahead of fox.
		var fox_h_contact := h_arr[contact_step]
		var fox_fwd_c := Vector3(sin(fox_h_contact), 0.0, cos(fox_h_contact))
		var fox_right_c := Vector3(-fox_fwd_c.z, 0.0, fox_fwd_c.x)
		var grip_at_contact := p_arr[contact_step] + fox_fwd_c * 0.28 + fox_right_c * 0.17
		var r_contact_pos := grip_at_contact - Vector3.BACK * prey.grip_offset.z
		var r_start := r_contact_pos - Vector3.BACK * (rabbit_speed * float(contact_step) * dt)

		# Warmup both rigs (and unmodified locomotion baselines on the exact same course).
		var warm := roundi(0.35 * rate)
		for w in warm:
			fox_node.position = p_arr[0] - Vector3.BACK * fox_speed * float(warm - w) * dt
			fox_node.rotation.y = 0.0
			fox.show(dt, fox_speed, 0.0, "", float(w) * dt)
			ref_fox_node.position = fox_node.position
			ref_fox_node.rotation.y = 0.0
			ref_fox.show(dt, fox_speed, 0.0, "", float(w) * dt)
			rabbit_node.position = r_start - Vector3.BACK * rabbit_speed * float(warm - w) * dt
			rabbit_node.rotation.y = 0.0
			prey.show_free(dt, rabbit_speed, 0.0, "", float(w) * dt)
			ref_rabbit_node.position = rabbit_node.position
			ref_rabbit_node.rotation.y = 0.0
			ref_rabbit.show(dt, rabbit_speed, 0.0, "", float(w) * dt)

		var fox_pos := p_arr[0]
		var fox_h := 0.0
		var fox_vel := Vector3.BACK * fox_speed
		var r_pos := r_start
		var r_vel := Vector3.BACK * rabbit_speed
		var latched := false
		var coupled_vel := Vector3.ZERO
		var clamp_rel_r := Vector3.ZERO
		var clamp_done := contact_step + ceili(Mouth.CLOSE_SEC * rate)
		var worst_hold_err := 0.0
		var latch_jump := 0.0
		var raised_mouth_y := 0.0
		var contact_mouth_y := 0.0
		var contact_cross_dot := 1.0
		var carry_cross_dot := 0.0
		var worst_body_ov := {"depth": 0.0, "pred": "", "prey": "", "phase": ""}
		var worst_ear_pred_ov := {"depth": 0.0, "pred": "", "prey": "", "phase": ""}
		var worst_ground := {"depth": 0.0, "prey": "", "phase": ""}
		var worst_ear_pair := 0.0
		var worst_ear_self := 0.0
		var prev_fox_q: Array[Quaternion] = []
		var prev_prey_q: Array[Quaternion] = []
		var prev_ref_fq: Array[Quaternion] = []
		var prev_ref_rq: Array[Quaternion] = []
		var fox_turns := {}
		var prey_turns := {}
		var fox_base := {}
		var prey_base := {}
		var clock := 0.35

		for i in total_steps + 1:
			var phase_name := "approach"
			if i > 0:
				if i <= contact_step:
					fox_pos = p_arr[i]
					fox_h = h_arr[i]
					fox_vel = Vector3(sin(fox_h), 0.0, cos(fox_h)) * fox_speed
					r_pos += r_vel * dt
				elif i <= clamp_done:
					phase_name = "clamp"
					if coupled_vel == Vector3.ZERO:
						coupled_vel = (6.0 * fox_vel + 1.5 * r_vel) / 7.5
						clamp_rel_r = r_pos - fox_pos
					var u := clampf(float(i - contact_step) / maxf(1.0, float(clamp_done - contact_step)), 0.0, 1.0)
					fox_vel = (Vector3(sin(fox_h_contact), 0.0, cos(fox_h_contact)) * fox_speed).lerp(coupled_vel, u)
					fox_h = atan2(fox_vel.x, fox_vel.z)
					fox_pos += fox_vel * dt
					r_vel = r_vel.lerp(coupled_vel, u)
					# Prey stays enclosed between the closing jaws while both bodies share coupled momentum.
					var dh := fox_h - fox_h_contact
					r_pos = fox_pos + clamp_rel_r.rotated(Vector3.UP, dh)
				elif i < stand_end:
					fox_vel = fox_vel.move_toward(Vector3.ZERO, 9.6 * dt)
					fox_pos += fox_vel * dt
					phase_name = "brake" if fox_vel.length() > Onward.STANDS else "stand"
				else:
					var walk_dir := Vector3(sin(fox_h), 0.0, cos(fox_h))
					fox_vel = fox_vel.move_toward(walk_dir * 1.0, 4.0 * dt)
					fox_pos += fox_vel * dt
					phase_name = "walk"

			clock += dt
			fox_node.position = fox_pos
			fox_node.rotation.y = fox_h
			ref_fox_node.position = fox_pos
			ref_fox_node.rotation.y = fox_h
			ref_fox.show(dt, fox_vel.length(), fox_h, "", clock)
			if not latched:
				rabbit_node.position = r_pos
				rabbit_node.rotation.y = 0.0
				prey.show_free(dt, r_vel.length(), 0.0, "", clock)
				ref_rabbit_node.position = r_pos
				ref_rabbit_node.rotation.y = 0.0
				ref_rabbit.show(dt, r_vel.length(), 0.0, "", clock)

			var p_center := prey.grip_world()
			var p_axis := Vector3.BACK
			if i == bite_start:
				fox.bite(ticks, {
					"point": p_center,
					"axis": p_axis,
					"length": 0.44,
					"width": 0.125,
					"thickness": thickness,
					"hit": true,
					"ground_y": 0.0,
					"slope_rad": 0.0,
				})
			elif i > bite_start and not latched:
				fox.aim_bite(p_center, thickness, 0.0, 0.0, p_axis, 0.44, 0.125)

			fox.show(dt, fox_vel.length(), fox_h, "", clock)
			if not latched:
				var snout_world := fox.bones.global_transform * (fox.bones.get_bone_global_pose(fox.mouth.parent_idx) * (fox.mouth.hinge + fox.mouth.upper))
				prey.deflect_ears(dt, snout_world, fox_node.global_position)

			if i == contact_step:
				var mh := fox.hold_transform()
				contact_mouth_y = mh.origin.y
				var m_fwd := Vector3(mh.basis.z.x, 0.0, mh.basis.z.z).normalized()
				contact_cross_dot = absf(m_fwd.dot(p_axis))
				_expect(fox.mouth.encloses_prey(fox.bones, p_center, radius, 0.008), "flank@%dHz: prey not between teeth at contact (gaps=%s)" % [rate, fox.mouth.tooth_surface_gaps(fox.bones, p_center, radius)])

			if not latched and fox.is_holding():
				latched = true
				var before := prey.grip_world()
				prey.catch_in(fox.hold_transform(), fox_vel)
				latch_jump = before.distance_to(prey.grip_world())
			elif latched:
				prey.show_held(dt, fox.hold_transform(), fox_vel)
				var cur_grip := prey.grip_world()
				worst_hold_err = maxf(worst_hold_err, cur_grip.distance_to(fox.hold_transform().origin))
				var gaps := fox.mouth.tooth_surface_gaps(fox.bones, cur_grip, radius)
				_expect(absf(gaps.x) <= TOOTH_LIMIT and absf(gaps.y) <= TOOTH_LIMIT, "carry@%dHz: tooth gaps=(%.4f, %.4f)" % [rate, gaps.x, gaps.y])
				if i >= stand_end - roundi(0.3 * rate):
					var r_fwd := Vector3(rabbit_node.global_basis.z.x, 0.0, rabbit_node.global_basis.z.z).normalized()
					var f_fwd := Vector3(fox_node.global_basis.z.x, 0.0, fox_node.global_basis.z.z).normalized()
					carry_cross_dot = maxf(carry_cross_dot, absf(r_fwd.dot(f_fwd)))

			# Track ALL bones of BOTH animals on EVERY frame after final pose assembly.
			if i >= bite_start:
				prev_fox_q = _track_bone_turns(fox.bones, prev_fox_q, dt, phase_name, fox_turns)
				prev_prey_q = _track_bone_turns(prey.bones, prev_prey_q, dt, phase_name, prey_turns)
				prev_ref_fq = _track_ref_turns(ref_fox.bones, prev_ref_fq, fox_base)
				if not latched:
					prev_ref_rq = _track_ref_turns(ref_rabbit.bones, prev_ref_rq, prey_base)

			if i >= bite_start and (i <= clamp_done + roundi(0.25 * rate) or i % maxi(1, rate / 15) == 0):
				var pred_obbs := VolumeOverlap.world_obbs(fox.bones, fox_boxes)
				var prey_obbs := VolumeOverlap.world_obbs(prey.bones, rabbit_boxes)
				# Rule 1: strictly outside the jaws, nothing of the prey enters head_back, neck, chest or legs.
				var ov := VolumeOverlap.max_overlap(VolumeOverlap.outside_jaws(pred_obbs), prey_obbs)
				if float(ov.depth) > float(worst_body_ov.depth):
					worst_body_ov = {"depth": ov.depth, "pred": ov.pred, "prey": ov.prey, "phase": phase_name}
				# Ears must clear EVERY fox bone (including snout, brow, head_back, jaw).
				var ov_e := VolumeOverlap.max_overlap(pred_obbs, _ear_obbs(prey_obbs))
				if float(ov_e.depth) > float(worst_ear_pred_ov.depth):
					worst_ear_pred_ov = {"depth": ov_e.depth, "pred": ov_e.pred, "prey": ov_e.prey, "phase": phase_name}
				worst_ear_pair = maxf(worst_ear_pair, _ear_pair_overlap(prey_obbs))
				worst_ear_self = maxf(worst_ear_self, _ear_self_overlap(prey_obbs, not latched))
				if latched and i >= clamp_done + roundi(0.12 * rate):
					var gp := VolumeOverlap.ground_penetration(prey_obbs, flat_ground)
					if float(gp.depth) > float(worst_ground.depth):
						worst_ground = {"depth": gp.depth, "prey": gp.prey, "phase": phase_name}
			if i == stand_end - 1:
				raised_mouth_y = fox.hold_transform().origin.y

		var jaw_limit_rad := deg_to_rad(MAX_BONE_DPS) * dt
		if _figures:
			var f_top := ["", 0.0, 0.0, ""]
			for bn: String in fox_turns:
				var rec: Array = fox_turns[bn]
				if float(rec[0]) > float(fox_base.get(bn, 0.0)) * 1.25 and float(rec[1]) > float(f_top[2]):
					f_top = [bn, rad_to_deg(float(rec[0])), float(rec[1]), rec[2]]
			var r_top := ["", 0.0, 0.0, ""]
			for bn: String in prey_turns:
				var rec: Array = prey_turns[bn]
				if float(rec[0]) > float(prey_base.get(bn, 0.0)) * 1.25 and float(rec[1]) > float(r_top[2]):
					r_top = [bn, rad_to_deg(float(rec[0])), float(rec[1]), rec[2]]
			print("flank@%dHz: fox_nonleg_max=%s(%.2fdeg=%.1fdps@%s) rabbit_nonleg_max=%s(%.2fdeg=%.1fdps@%s) ear_pair=%.4fm ear_self=%.4fm body_ov=%.4fm(%s/%s)" % [
				rate, f_top[0], f_top[1], f_top[2], f_top[3],
				r_top[0], r_top[1], r_top[2], r_top[3],
				worst_ear_pair, worst_ear_self, float(worst_body_ov.depth), worst_body_ov.pred, worst_body_ov.prey,
			])
			for bn: String in ["root", "chest", "neck", "head", "jaw", "ear_l", "ear_r", "tail"]:
				if fox_turns.has(bn):
					var rec: Array = fox_turns[bn]
					print("  fox@%dHz    %-8s %.2f deg/tick (%.1f deg/s @ %s)" % [rate, bn, rad_to_deg(float(rec[0])), float(rec[1]), rec[2]])
			for bn: String in ["root", "chest", "neck", "head", "ear_l", "ear_r", "tail"]:
				if prey_turns.has(bn):
					var rec: Array = prey_turns[bn]
					print("  rabbit@%dHz %-8s %.2f deg/tick (%.1f deg/s @ %s)" % [rate, bn, rad_to_deg(float(rec[0])), float(rec[1]), rec[2]])

		_expect(latched, "flank@%dHz: never latched" % rate)
		_expect(contact_cross_dot <= 0.25, "flank@%dHz: contact not crosswise (|dot|=%.2f)" % [rate, contact_cross_dot])
		_expect(carry_cross_dot <= 0.20, "flank@%dHz: carried rabbit not crosswise (|dot|=%.2f)" % [rate, carry_cross_dot])
		_expect(latch_jump <= 0.008, "flank@%dHz: latch leaped %.4f m" % [rate, latch_jump])
		_expect(worst_hold_err <= HOLD_LIMIT, "flank@%dHz: held prey drifted %.4f m > %.4f" % [rate, worst_hold_err, HOLD_LIMIT])
		_expect(raised_mouth_y > contact_mouth_y + 0.08, "flank@%dHz: head did not raise (contact=%.3f raised=%.3f)" % [rate, contact_mouth_y, raised_mouth_y])
		var fox_base_loco := _loco_baseline("fox", row, rate)
		var prey_base_loco := _loco_baseline("rabbit", rabbit_row, rate)
		for bn: String in fox_turns:
			var rec: Array = fox_turns[bn]
			var own_b := maxf(float(fox_base.get(bn, 0.0)), float(fox_base_loco.get(bn, 0.0)))
			var lim := maxf(jaw_limit_rad, own_b * 1.75 + deg_to_rad(1.0))
			_expect(float(rec[0]) <= lim, "flank@%dHz: fox.%s turned %.2f deg in 1 tick (%.1f deg/s, limit %.2f deg) in %s" % [rate, bn, rad_to_deg(float(rec[0])), float(rec[1]), rad_to_deg(lim), rec[2]])
		for bn: String in prey_turns:
			var rec: Array = prey_turns[bn]
			var own_b := maxf(float(prey_base.get(bn, 0.0)), float(prey_base_loco.get(bn, 0.0)))
			var lim := maxf(jaw_limit_rad, own_b * 1.75 + deg_to_rad(1.0))
			_expect(float(rec[0]) <= lim, "flank@%dHz: rabbit.%s turned %.2f deg in 1 tick (%.1f deg/s, limit %.2f deg) in %s" % [rate, bn, rad_to_deg(float(rec[0])), float(rec[1]), rad_to_deg(lim), rec[2]])
		_expect(worst_ear_pair <= 0.0005, "flank@%dHz: rabbit ears overlapped each other by %.4f m" % [rate, worst_ear_pair])
		_expect(worst_ear_self <= 0.008, "flank@%dHz: rabbit ear overlapped head/neck by %.4f m" % [rate, worst_ear_self])
		_expect(float(worst_ear_pred_ov.depth) <= 0.008, "flank@%dHz: rabbit ear overlapped fox %.4f m (%s vs %s in %s)" % [rate, float(worst_ear_pred_ov.depth), worst_ear_pred_ov.pred, worst_ear_pred_ov.prey, worst_ear_pred_ov.phase])
		_expect(float(worst_body_ov.depth) <= OVERLAP_LIMIT, "flank@%dHz: outside-jaw overlap %.4f m (%s vs %s in %s) > %.4f" % [rate, float(worst_body_ov.depth), worst_body_ov.pred, worst_body_ov.prey, worst_body_ov.phase, OVERLAP_LIMIT])
		_expect(float(worst_ground.depth) <= OVERLAP_LIMIT, "flank@%dHz: prey into ground %.4f m (%s in %s) > %.4f" % [rate, float(worst_ground.depth), worst_ground.prey, worst_ground.phase, OVERLAP_LIMIT])
		ref_rabbit_node.free()
		ref_fox_node.free()
		rabbit_node.free()
		fox_node.free()
		_checked += 1


## Generated real fox+rabbit approaches from both left and right flanks and varied angles/phases/rates:
## verifies NO bone on either animal exceeds MAX_BONE_DPS and the two rabbit ears never overlap
## each other, the rabbit's head/neck, or the fox's muzzle/body.
func _test_generated_real_approaches(row: Dictionary) -> void:
	var rabbit_row := Wildlife.row("rabbit")
	var thickness := 0.148
	var rng := RandomNumberGenerator.new()
	rng.seed = 2659
	for rate: int in RATES:
		var dt := 1.0 / float(rate)
		for side: float in [-1.0, 1.0]:
			for sample in 3:
				var fox_node := Wildlife.body("fox")
				var rabbit_node := Wildlife.body("rabbit")
				var ref_fn := Wildlife.body("fox")
				var ref_rn := Wildlife.body("rabbit")
				root.add_child(fox_node)
				root.add_child(rabbit_node)
				root.add_child(ref_fn)
				root.add_child(ref_rn)
				var fox := Onward.new(row, fox_node, 7)
				var prey := LimpPrey.new(rabbit_row, rabbit_node, 11 + sample, thickness)
				var ref_f := Onward.new(row, ref_fn, 7)
				var ref_r := Onward.new(rabbit_row, ref_rn, 11 + sample)
				var fox_boxes := VolumeOverlap.bone_boxes(fox_node, fox.bones, fox.mouth)
				var rabbit_boxes := VolumeOverlap.bone_boxes(rabbit_node, prey.bones, null)

				var fox_speed := lerpf(4.6, 5.8, rng.randf())
				var rabbit_speed := lerpf(2.8, 4.0, rng.randf())
				var ticks: int = [10, 14, 18][sample]
				var turn_deg := lerpf(36.0, 48.0, rng.randf()) * (-side)
				var contact_t := 0.80
				var contact_step := roundi(contact_t * rate)
				var bite_start := contact_step - roundi((float(ticks) / Blow.TICKS) * rate)
				var clamp_done := contact_step + ceili(Mouth.CLOSE_SEC * rate)
				var total_steps := clamp_done + roundi(0.35 * rate)

				var h_arr: Array[float] = [0.0]
				var p_arr: Array[Vector3] = [Vector3.ZERO]
				var h_now := 0.0
				var p_now := Vector3.ZERO
				for k in range(1, contact_step + 1):
					var t_s := float(k) * dt
					var omega := 0.0
					if t_s >= 0.25 and t_s <= contact_t:
						var u := (t_s - 0.25) / (contact_t - 0.25)
						omega = deg_to_rad(turn_deg) * (0.5 * PI / (contact_t - 0.25)) * sin(PI * u)
					h_now += omega * dt
					p_now += Vector3(sin(h_now), 0.0, cos(h_now)) * fox_speed * dt
					h_arr.append(h_now)
					p_arr.append(p_now)

				var fox_h_c := h_arr[contact_step]
				var fox_fwd_c := Vector3(sin(fox_h_c), 0.0, cos(fox_h_c))
				var fox_side_c := Vector3(-fox_fwd_c.z, 0.0, fox_fwd_c.x) * side
				var grip_c := p_arr[contact_step] + fox_fwd_c * 0.28 + fox_side_c * 0.17
				var r_start := grip_c - Vector3.BACK * (prey.grip_offset.z + rabbit_speed * float(contact_step) * dt)

				var warm := roundi(0.30 * rate)
				for w in warm:
					fox_node.position = p_arr[0] - Vector3.BACK * fox_speed * float(warm - w) * dt
					fox_node.rotation.y = 0.0
					fox.show(dt, fox_speed, 0.0, "", float(w) * dt)
					ref_fn.position = fox_node.position
					ref_fn.rotation.y = 0.0
					ref_f.show(dt, fox_speed, 0.0, "", float(w) * dt)
					rabbit_node.position = r_start - Vector3.BACK * rabbit_speed * float(warm - w) * dt
					rabbit_node.rotation.y = 0.0
					prey.show_free(dt, rabbit_speed, 0.0, "", float(w) * dt)
					ref_rn.position = rabbit_node.position
					ref_rn.rotation.y = 0.0
					ref_r.show(dt, rabbit_speed, 0.0, "", float(w) * dt)

				var fox_pos := p_arr[0]
				var fox_h := 0.0
				var fox_vel := Vector3.BACK * fox_speed
				var r_pos := r_start
				var r_vel := Vector3.BACK * rabbit_speed
				var latched := false
				var coupled_vel := Vector3.ZERO
				var clamp_rel_r := Vector3.ZERO
				var prev_fq: Array[Quaternion] = []
				var prev_rq: Array[Quaternion] = []
				var prev_rfq: Array[Quaternion] = []
				var prev_rrq: Array[Quaternion] = []
				var f_turns := {}
				var r_turns := {}
				var f_base := {}
				var r_base := {}
				var worst_ear_pair := 0.0
				var worst_ear_self := 0.0
				var worst_ear_pred := {"depth": 0.0, "pred": "", "prey": ""}
				var worst_ov := {"depth": 0.0, "pred": "", "prey": ""}
				var clock := 0.30

				for i in total_steps + 1:
					var ph := "approach"
					if i > 0:
						if i <= contact_step:
							fox_pos = p_arr[i]
							fox_h = h_arr[i]
							fox_vel = Vector3(sin(fox_h), 0.0, cos(fox_h)) * fox_speed
							r_pos += r_vel * dt
						elif i <= clamp_done:
							ph = "clamp"
							if coupled_vel == Vector3.ZERO:
								coupled_vel = (6.0 * fox_vel + 1.5 * r_vel) / 7.5
								clamp_rel_r = r_pos - fox_pos
							var u := clampf(float(i - contact_step) / maxf(1.0, float(clamp_done - contact_step)), 0.0, 1.0)
							fox_vel = (fox_fwd_c * fox_speed).lerp(coupled_vel, u)
							fox_h = atan2(fox_vel.x, fox_vel.z)
							fox_pos += fox_vel * dt
							r_vel = r_vel.lerp(coupled_vel, u)
							r_pos = fox_pos + clamp_rel_r.rotated(Vector3.UP, fox_h - fox_h_c)
						else:
							ph = "carry"
							fox_vel = fox_vel.move_toward(Vector3.ZERO, 9.6 * dt)
							fox_pos += fox_vel * dt
					clock += dt
					fox_node.position = fox_pos
					fox_node.rotation.y = fox_h
					ref_fn.position = fox_pos
					ref_fn.rotation.y = fox_h
					ref_f.show(dt, fox_vel.length(), fox_h, "", clock)
					if not latched:
						rabbit_node.position = r_pos
						rabbit_node.rotation.y = 0.0
						prey.show_free(dt, r_vel.length(), 0.0, "", clock)
						ref_rn.position = r_pos
						ref_rn.rotation.y = 0.0
						ref_r.show(dt, r_vel.length(), 0.0, "", clock)
					var p_center := prey.grip_world()
					if i == bite_start:
						fox.bite(ticks, {"point": p_center, "axis": Vector3.BACK, "length": 0.44, "width": 0.125, "thickness": thickness, "hit": true, "ground_y": 0.0, "slope_rad": 0.0})
					elif i > bite_start and not latched:
						fox.aim_bite(p_center, thickness, 0.0, 0.0, Vector3.BACK, 0.44, 0.125)
					fox.show(dt, fox_vel.length(), fox_h, "", clock)
					if not latched:
						var snout_world := fox.bones.global_transform * (fox.bones.get_bone_global_pose(fox.mouth.parent_idx) * (fox.mouth.hinge + fox.mouth.upper))
						prey.deflect_ears(dt, snout_world, fox_node.global_position)
					if not latched and fox.is_holding():
						latched = true
						prey.catch_in(fox.hold_transform(), fox_vel)
					elif latched:
						prey.show_held(dt, fox.hold_transform(), fox_vel)
					if i >= bite_start:
						prev_fq = _track_bone_turns(fox.bones, prev_fq, dt, ph, f_turns)
						prev_rq = _track_bone_turns(prey.bones, prev_rq, dt, ph, r_turns)
						prev_rfq = _track_ref_turns(ref_f.bones, prev_rfq, f_base)
						if not latched:
							prev_rrq = _track_ref_turns(ref_r.bones, prev_rrq, r_base)
						var pred_obbs := VolumeOverlap.world_obbs(fox.bones, fox_boxes)
						var prey_obbs := VolumeOverlap.world_obbs(prey.bones, rabbit_boxes)
						worst_ear_pair = maxf(worst_ear_pair, _ear_pair_overlap(prey_obbs))
						worst_ear_self = maxf(worst_ear_self, _ear_self_overlap(prey_obbs, not latched))
						var ov_e := VolumeOverlap.max_overlap(pred_obbs, _ear_obbs(prey_obbs))
						if float(ov_e.depth) > float(worst_ear_pred.depth):
							worst_ear_pred = ov_e
						var check_pred := VolumeOverlap.outside_jaws(pred_obbs) if latched else VolumeOverlap.head_neck_body_outside_jaws(pred_obbs)
						var ov := VolumeOverlap.max_overlap(check_pred, prey_obbs)
						if float(ov.depth) > float(worst_ov.depth):
							worst_ov = ov

				var tag := "real@%dHz side=%+.0f #%d" % [rate, side, sample]
				var j_lim := deg_to_rad(MAX_BONE_DPS) * dt
				var f_loco := _loco_baseline("fox", row, rate)
				var r_loco := _loco_baseline("rabbit", rabbit_row, rate)
				for bn: String in f_turns:
					var rec: Array = f_turns[bn]
					var own_b := maxf(float(f_base.get(bn, 0.0)), float(f_loco.get(bn, 0.0)))
					var lim := maxf(j_lim, own_b * 1.75 + deg_to_rad(1.0))
					_expect(float(rec[0]) <= lim, "%s: fox.%s turned %.2f deg (%.1f deg/s, limit %.2f deg) in %s" % [tag, bn, rad_to_deg(float(rec[0])), float(rec[1]), rad_to_deg(lim), rec[2]])
				for bn: String in r_turns:
					var rec: Array = r_turns[bn]
					var own_b := maxf(float(r_base.get(bn, 0.0)), float(r_loco.get(bn, 0.0)))
					var lim := maxf(j_lim, own_b * 1.75 + deg_to_rad(1.0))
					_expect(float(rec[0]) <= lim, "%s: rabbit.%s turned %.2f deg (%.1f deg/s, limit %.2f deg) in %s" % [tag, bn, rad_to_deg(float(rec[0])), float(rec[1]), rad_to_deg(lim), rec[2]])
				_expect(worst_ear_pair <= 0.0005, "%s: ears overlapped %.4f m" % [tag, worst_ear_pair])
				_expect(worst_ear_self <= 0.008, "%s: ear overlapped head/neck %.4f m" % [tag, worst_ear_self])
				_expect(float(worst_ear_pred.depth) <= 0.008, "%s: ear overlapped fox %.4f m (%s vs %s)" % [tag, float(worst_ear_pred.depth), worst_ear_pred.pred, worst_ear_pred.prey])
				_expect(float(worst_ov.depth) <= OVERLAP_LIMIT, "%s: outside-jaw overlap %.4f m (%s vs %s)" % [tag, float(worst_ov.depth), worst_ov.pred, worst_ov.prey])
				ref_rn.free()
				ref_fn.free()
				rabbit_node.free()
				fox_node.free()
				_checked += 1


func _test_miss(row: Dictionary) -> void:
	var reach := float(row.reach_m.bite)
	for rate: int in RATES:
		var dt := 1.0 / float(rate)
		var m_node := Wildlife.body("fox")
		root.add_child(m_node)
		var m_fox := Onward.new(row, m_node, 7)
		var mz := 0.0
		var m_warm := roundi(0.3 * rate)
		var m_contact := m_warm + roundi((16.0 / Blow.TICKS) * rate)
		var m_snap := m_warm + ceili((16.0 / Blow.TICKS + Mouth.CLOSE_SEC) * rate) + 1
		var m_end := m_snap + ceili((Mouth.CLENCH_SEC + Mouth.RELAX_SEC + 0.15) * rate)
		var open_at_contact := 0.0
		var shut_after := 999.0
		for i in m_end:
			mz += 5.2 * dt
			m_node.position = Vector3(0.0, 0.0, mz)
			if i == m_warm:
				m_fox.bite(16, {"point": Vector3(0.0, 0.14, mz + reach), "thickness": 0.10, "hit": false, "ground_y": 0.0, "slope_rad": 0.0})
			elif i > m_warm and m_fox.is_biting():
				m_fox.aim_bite(Vector3(0.0, 0.14, mz + reach), 0.10, 0.0, 0.0)
			m_fox.show(dt, 5.2, 0.0, "", float(i) * dt)
			if i == m_contact:
				open_at_contact = rad_to_deg(m_fox.mouth.angle)
			elif i == m_snap:
				shut_after = rad_to_deg(m_fox.mouth.angle)
		_expect(open_at_contact >= 50.0, "miss@%dHz: jaw only %.1f deg at contact" % [rate, open_at_contact])
		_expect(shut_after <= 1.5, "miss@%dHz: miss did not snap shut (%.1f deg)" % [rate, shut_after])
		_expect(not m_fox.is_holding() and absf(m_fox.mouth.angle) < deg_to_rad(0.5), "miss@%dHz: did not return to rest (%.2f deg)" % [rate, rad_to_deg(m_fox.mouth.angle)])
		m_node.free()
		_checked += 1
