extends SceneTree
## Generated-input trial of client/actor/mouth.gd (#265):
## Verifies the one shared mouth rule across varied mouth geometries (deep predator muzzle, parted
## fanged jaw with shut_deg < 0, hooked bird bill, skull jaw below hinge, shallow herbivore mouth),
## generated prey thicknesses, ticks until contact, hit/miss outcomes, eat/call/pant/hold modes, and
## 30/60/144 Hz frame rates.

const Mouth := preload("res://actor/mouth.gd")

const RATES := [30, 60, 144]
## Justified tolerance for tooth-to-prey surface distance [m]: 0.5 mm (1/64th of a 31.25 mm voxel).
const TOOTH_TOL := 0.0005

var _wrong: Array[String] = []
var _checked := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_shared_archetypes()
	_test_plan_grip_across_angles()
	_test_bite_geometry_and_smoothness()
	_test_modes_and_rest_return()
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("mouth: %d cases across %s Hz" % [_checked, RATES])
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(ok: bool, msg: String) -> void:
	if not ok and msg not in _wrong and _wrong.size() < 40:
		_wrong.append(msg)


func _make_rig(spec: Dictionary) -> Skeleton3D:
	var skel := Skeleton3D.new()
	skel.add_bone(str(spec.parent))
	skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.3125, 0.15625)))
	skel.add_bone(str(spec.joint))
	skel.set_bone_parent(1, 0)
	var h: Array = spec.hinge_m
	skel.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(float(h[0]), float(h[1]), float(h[2]))))
	skel.reset_bone_poses()
	return skel


## Every mouth archetype from the design table fits cleanly into the shared schema and clamps accurately.
func _test_shared_archetypes() -> void:
	var specs := {
		"fox": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.03125, 0.03125], "upper_m": [0.0, 0.0, 0.125], "lower_m": [0.0, 0.0, 0.125], "depth_m": 0.09375, "open_deg": 72.0, "shut_deg": 0.0, "inside": "mouth"},
		"wolf": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.0, 0.03125], "upper_m": [0.0, 0.0, 0.1875], "lower_m": [0.0, 0.0, 0.1875], "depth_m": 0.15625, "open_deg": 64.0, "shut_deg": 0.0, "inside": "mouth"},
		"hound": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, -0.0625, 0.10938], "upper_m": [0.0, 0.01562, 0.125], "lower_m": [0.0, 0.01562, 0.09375], "depth_m": 0.09375, "open_deg": 76.0, "shut_deg": -12.0, "inside": "red_d"},
		"harpy": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.01562, 0.0625], "upper_m": [0.0, 0.01562, 0.15625], "lower_m": [0.0, 0.01562, 0.125], "depth_m": 0.09375, "open_deg": 20.0, "shut_deg": 0.0, "inside": "bill_d"},
		"guardian": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.01562, -0.03125], "upper_m": [0.0, -0.01562, 0.15625], "lower_m": [0.0, -0.01562, 0.15625], "depth_m": 0.07812, "open_deg": 18.0, "shut_deg": 0.0, "inside": "hollow"},
		"crow": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.01562, 0.07812], "upper_m": [0.0, 0.0, 0.07812], "lower_m": [0.0, 0.0, 0.07812], "depth_m": 0.0625, "open_deg": 30.0, "shut_deg": 0.0, "inside": "mouth"},
		"deer": {"joint": "jaw", "parent": "head", "hinge_m": [0.0, -0.03125, 0.09375], "upper_m": [0.0, -0.03125, 0.15625], "lower_m": [0.0, -0.03125, 0.15625], "depth_m": 0.0625, "open_deg": 18.0, "shut_deg": 0.0, "inside": "mouth"},
	}
	for name: String in specs:
		var spec: Dictionary = specs[name]
		var skel := _make_rig(spec)
		root.add_child(skel)
		var m := Mouth.new(spec, skel)
		_expect(m.valid(), "%s: mouth spec rejected" % name)
		# Miss snaps to shut_deg (0 for most, -12 for hound).
		_expect(absf(rad_to_deg(m.clamp_angle(0.0)) - float(spec.shut_deg)) < 1e-3, "%s: miss clamp != shut_deg" % name)
		# A mid-sized object within this mouth's max inscribed diameter clamps cleanly on both teeth.
		var max_d := m.inscribed_diameter(m.open_rad * 0.75, m.front_z())
		var sample_d := max_d * 0.65
		var z := m.bite_depth(sample_d)
		var ang := m.clamp_angle(sample_d, z)
		var open_ang := m.open_angle_for(sample_d, z)
		_expect(open_ang > ang, "%s: open angle %.2f not > clamp %.2f" % [name, rad_to_deg(open_ang), rad_to_deg(ang)])
		m.hold(sample_d)
		m.angle = ang
		m.apply(skel)
		var grip_w := m.hold_transform(skel).origin
		var gaps := m.tooth_surface_gaps(skel, grip_w, sample_d * 0.5)
		_expect(absf(gaps.x) <= TOOTH_TOL and absf(gaps.y) <= TOOTH_TOL, "%s: clamped tooth gaps=(%.5f, %.5f)" % [name, gaps.x, gaps.y])
		skel.free()
		_checked += 1


## Generated thicknesses, ticks over fits_ticks, hit vs miss, across 30/60/144 Hz.
func _test_bite_geometry_and_smoothness() -> void:
	var fox_spec := {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.03125, 0.03125], "upper_m": [0.0, 0.0, 0.125], "lower_m": [0.0, 0.0, 0.125], "depth_m": 0.09375, "open_deg": 72.0, "shut_deg": 0.0, "inside": "mouth"}
	var rng := RandomNumberGenerator.new()
	rng.seed = 2651
	var thicknesses: Array[float] = []
	for i in 10:
		thicknesses.append(lerpf(0.045, 0.140, (i + rng.randf_range(0.1, 0.9)) / 10.0))
	var tick_cases := [6, 10, 16, 20, 40]
	for rate: int in RATES:
		var dt := 1.0 / float(rate)
		for ticks: int in tick_cases:
			var contact_s := float(ticks) / Mouth.TICKS
			for hit: bool in [true, false]:
				for d: float in thicknesses:
					var skel := _make_rig(fox_spec)
					root.add_child(skel)
					var m := Mouth.new(fox_spec, skel)
					# Before bite: at rest (0 deg).
					_expect(absf(m.angle) < 1e-6, "before bite not at rest")
					m.start_bite(ticks, d, hit)
					var prev_ang := m.angle
					var worst_step := 0.0
					var contact_ang := -1.0
					var clamped_ang := -1.0
					var total_s := contact_s + Mouth.CLOSE_SEC + Mouth.CLENCH_SEC + Mouth.RELAX_SEC + 0.25
					var steps := ceili(total_s * rate)
					var contact_step := roundi(contact_s * rate)
					var clamp_step := ceili((contact_s + Mouth.CLOSE_SEC) * rate) + 1
					for s_idx in range(1, steps + 1):
						m.step(dt)
						m.apply(skel)
						var da := absf(m.angle - prev_ang)
						worst_step = maxf(worst_step, da)
						prev_ang = m.angle
						if s_idx == contact_step:
							contact_ang = m.angle
							var open_d := m.inscribed_diameter(m.angle, m.active_z())
							_expect(open_d > d + 0.005, "r=%d t=%d d=%.3f: opening %.4f not wider than prey" % [rate, ticks, d, open_d])
							_expect(m.tip_opening(m.angle) > d, "r=%d t=%d d=%.3f: tip opening %.4f <= prey" % [rate, ticks, d, m.tip_opening(m.angle)])
						if s_idx == clamp_step:
							clamped_ang = m.angle
							if hit:
								_expect(m.is_holding(), "r=%d t=%d d=%.3f: hit did not enter hold" % [rate, ticks, d])
								var grip_w := m.hold_transform(skel).origin
								var gaps := m.tooth_surface_gaps(skel, grip_w, d * 0.5)
								_expect(absf(gaps.x) <= TOOTH_TOL and absf(gaps.y) <= TOOTH_TOL, "r=%d t=%d d=%.3f: post-clamp gaps=(%.5f, %.5f)" % [rate, ticks, d, gaps.x, gaps.y])
							else:
								_expect(absf(m.angle - m.shut_rad) < deg_to_rad(1.0), "r=%d t=%d: miss did not snap shut (%.2f deg)" % [rate, ticks, rad_to_deg(m.angle)])
					# Check smooth non-leaping single-frame angular step (bounded by physical curve slope * dt).
					var min_phase := minf(contact_s, Mouth.SNAP_SEC)
					var max_allowed_step := m.open_rad * (1.75 / min_phase) * dt + deg_to_rad(1.0)
					_expect(worst_step <= max_allowed_step, "r=%d t=%d hit=%s d=%.3f: jaw leaped %.1f deg in 1 frame (limit %.1f)" % [rate, ticks, str(hit), d, rad_to_deg(worst_step), rad_to_deg(max_allowed_step)])
					# After miss (or after release on hit), mouth returns cleanly to rest.
					if hit:
						m.release()
						for _r in ceili((Mouth.RELAX_SEC + 0.1) * rate):
							m.step(dt)
					_expect(absf(m.angle) < deg_to_rad(0.5), "r=%d t=%d hit=%s: mouth did not return to rest (%.2f deg)" % [rate, ticks, str(hit), rad_to_deg(m.angle)])
					skel.free()
					_checked += 1


## Eating, calling, panting and holding all move smoothly from open_deg and return to rest cleanly.
func _test_modes_and_rest_return() -> void:
	var spec := {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.03125, 0.03125], "upper_m": [0.0, 0.0, 0.125], "lower_m": [0.0, 0.0, 0.125], "depth_m": 0.09375, "open_deg": 72.0, "shut_deg": 0.0, "inside": "mouth"}
	var skel := _make_rig(spec)
	root.add_child(skel)
	var m := Mouth.new(spec, skel)
	var dt := 1.0 / 60.0
	# Eating oscillates visibly and stays within open_deg.
	m.set_eating(true)
	var eat_lo := INF
	var eat_hi := -INF
	for _i in 60:
		m.step(dt)
		if _i > 15:
			eat_lo = minf(eat_lo, m.angle)
			eat_hi = maxf(eat_hi, m.angle)
	_expect(eat_hi - eat_lo > deg_to_rad(5.0) and eat_hi < m.open_rad, "eat did not chew cleanly (%.1f..%.1f deg)" % [rad_to_deg(eat_lo), rad_to_deg(eat_hi)])
	m.set_eating(false)
	for _i in 30:
		m.step(dt)
	_expect(absf(m.angle) < deg_to_rad(0.5), "eat did not relax to rest")
	# Calling opens wide proportionally to open_deg and intensity.
	m.set_calling(true, 1.0)
	for _i in 30:
		m.step(dt)
	_expect(m.angle > m.open_rad * 0.65, "call did not open wide enough (%.1f deg)" % rad_to_deg(m.angle))
	m.set_calling(false)
	for _i in 30:
		m.step(dt)
	_expect(absf(m.angle) < deg_to_rad(0.5), "call did not relax to rest")
	# Panting parts jaw and oscillates with exertion.
	m.set_panting(0.9)
	var pant_lo := INF
	var pant_hi := -INF
	for _i in 60:
		m.step(dt)
		if _i > 20:
			pant_lo = minf(pant_lo, m.angle)
			pant_hi = maxf(pant_hi, m.angle)
	_expect(pant_lo > deg_to_rad(4.0) and pant_hi - pant_lo > deg_to_rad(2.0), "pant did not oscillate (%.1f..%.1f deg)" % [rad_to_deg(pant_lo), rad_to_deg(pant_hi)])
	m.set_panting(0.0)
	for _i in 30:
		m.step(dt)
	_expect(absf(m.angle) < deg_to_rad(0.5), "pant did not relax to rest")
	skel.free()
	_checked += 3


## plan_grip keeps prey strictly inside the usable mouth depth across 0..180 deg flight directions:
## short prey at center, long prey crosswise when reachable, near end when turn is out of range.
func _test_plan_grip_across_angles() -> void:
	var spec := {"joint": "jaw", "parent": "head", "hinge_m": [0.0, 0.03125, 0.03125], "upper_m": [0.0, 0.0, 0.125], "lower_m": [0.0, 0.0, 0.125], "depth_m": 0.09375, "open_deg": 72.0, "shut_deg": 0.0, "inside": "mouth"}
	var skel := _make_rig(spec)
	root.add_child(skel)
	var m := Mouth.new(spec, skel)
	var room := m.front_z() - m.back_z()
	for deg: int in [0, 20, 45, 70, 90, 110, 135, 160, 180]:
		var rad := deg_to_rad(float(deg))
		var axis := Vector3(sin(rad), 0.0, cos(rad))
		# 1. Short prey (<= mouth depth) always taken directly at center.
		var short_p := m.plan_grip(Vector3(0, 0.14, 0.36), axis, 0.08, 0.07, 0.07, Vector3.BACK, Vector3.ZERO)
		_expect((short_p.point as Vector3).distance_to(Vector3(0, 0.14, 0.36)) < 1e-4, "plan short %d deg shifted" % deg)
		# 2. Long prey (0.44 m) with straight-line approach: never leaves > room behind grip point.
		var long_c := Vector3(0, 0.14, 0.45)
		var long_p := m.plan_grip(long_c, axis, 0.44, 0.125, 0.13, Vector3.BACK, Vector3.ZERO)
		var dir: Vector3 = long_p.bite_dir
		var grip: Vector3 = long_p.point
		var half_len := 0.22
		var half_w := 0.0625
		# Worst backward projection of the 4 horizontal corners of the prey box from `grip` along `-dir`.
		var worst_back := -INF
		for sl: float in [-1.0, 1.0]:
			for sw: float in [-1.0, 1.0]:
				var perp := Vector3(axis.z, 0.0, -axis.x)
				var corner: Vector3 = long_c + axis * (sl * half_len) + perp * (sw * half_w)
				worst_back = maxf(worst_back, (grip - corner).dot(dir))
		if bool(long_p.crosswise):
			_expect(absf(dir.dot(axis)) < 0.05, "plan crosswise %d deg not perpendicular" % deg)
		_expect(worst_back <= room + 0.005, "plan %d deg rear corner sticks %.4f m > room %.4f m" % [deg, worst_back, room])
		# 3. Long prey when predator flanks beside it -> always chooses pure crosswise across center.
		var cross := Vector3(axis.z, 0.0, -axis.x).normalized()
		if cross.dot(Vector3.BACK) < 0.0:
			cross = -cross
		var pred_flank := long_c - cross * 0.28
		var flank_app := (cross * 0.8 + axis * 0.6).normalized()
		var flank_p := m.plan_grip(long_c, axis, 0.44, 0.125, 0.13, flank_app, pred_flank)
		_expect(bool(flank_p.crosswise) and absf((flank_p.bite_dir as Vector3).dot(axis)) < 0.05, "flank %d deg did not choose crosswise" % deg)
		_expect((flank_p.point as Vector3).distance_to(long_c) < 1e-4, "flank %d deg shifted off center" % deg)
		_checked += 3
	skel.free()
