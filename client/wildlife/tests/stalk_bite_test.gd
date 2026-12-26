extends SceneTree
## Generated-input trial of stalk (`low`) <-> run transitions and running/standing bite overlays (#265, #74).
## Covers every phase of stalk and run as the moment of change, every phase of run (and rest) under bite,
## and usual frame rates from 30 to 240 Hz, for every catalog body that has `stalk` and `bite`.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const OnwardTest := preload("res://wildlife/tests/onward_test.gd")
const Film := preload("res://wildlife/tests/onward_film.gd")
const Blow := preload("res://wildlife/blow.gd")

const RATES := [30, 60, 120, 240]
const PHASES := 16
const SLIP := OnwardTest.SLIP
const POP := OnwardTest.POP
const DEEP := OnwardTest.DEEP
const ADDS := OnwardTest.ADDS

var _wrong: Array[String] = []
var _soles_cache := {}
var _checked := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var bodies: Array[String] = []
	for id: String in Wildlife.ids():
		var row := Wildlife.row(id)
		if "stalk" in row.motions and "bite" in row.motions and "run" in row.motions:
			bodies.append(id)
	_expect(not bodies.is_empty(), "no body with stalk, run and bite in catalog")
	for id in bodies:
		var row := Wildlife.row(id)
		_test_transitions(id, row)
		_test_bite_phases(id, row)
		_test_bite_standing(id, row)
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("stalk_bite: %d cases across %s at %s Hz" % [_checked, bodies, RATES])
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and what not in _wrong and _wrong.size() < 40:
		_wrong.append(what)


func _soles_of(id: String, node: Node3D, bones: Skeleton3D) -> Dictionary:
	if id not in _soles_cache:
		_soles_cache[id] = Onward.soles(node, bones)
	return _soles_cache[id]


## Stratified random phases covering every part of [0, 1).
func _phases(seed_: int, count: int) -> Array[float]:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	var out: Array[float] = []
	for i in count:
		out.append((i + rng.randf_range(0.05, 0.95)) / float(count))
	return out


## Measures the maximum joint/sole displacement over a 1/60 s window and per single frame in steady stalk and quickest run at `rate`.
func _own_steps(id: String, row: Dictionary, rate: int, stalk_speed: float, run_speed: float) -> Dictionary:
	var out := {}
	var win := maxi(1, roundi(rate / 60.0))
	for pair: Array in [["stalk", stalk_speed, "low"], ["run", run_speed, ""]]:
		var node := Wildlife.body(id)
		root.add_child(node)
		var one := Onward.new(row, node, 7)
		var soles := _soles_of(id, node, one.bones)
		var dt := 1.0 / rate
		var ring: Array = []
		var most := []
		var most_1f := []
		var warmup := rate / 2
		var steps := warmup + ceili(1.5 * rate)
		for i in steps:
			one.show(dt, pair[1], 0.0, pair[2], i * dt)
			var spots := _spots(one, soles)
			var before: Array = ring[-1] if not ring.is_empty() else []
			ring.append(spots)
			if ring.size() > win + 1:
				ring.pop_front()
			if i > warmup:
				if most_1f.is_empty():
					most_1f.resize(spots.size())
					most_1f.fill(0.0)
				for k in spots.size():
					most_1f[k] = maxf(most_1f[k], spots[k].distance_to(before[k]))
				if ring.size() == win + 1:
					var prev: Array = ring[0]
					if most.is_empty():
						most.resize(spots.size())
						most.fill(0.0)
					for k in spots.size():
						most[k] = maxf(most[k], spots[k].distance_to(prev[k]))
		node.free()
		out[pair[0]] = most
		out[pair[0] + "_1f"] = most_1f
	return out


func _spots(one: Onward, soles: Dictionary) -> Array:
	var spots := []
	for bone in one.bones.get_bone_count():
		var pose := one.bones.get_bone_global_pose(bone)
		spots.append(pose.origin)
		for corner: Vector3 in soles.get(bone, []):
			spots.append(pose * corner)
	return spots


## Every phase of stalk -> run and run -> stalk across 30..240 Hz, using both `low` and `stalk` poses.
func _test_transitions(id: String, row: Dictionary) -> void:
	var stalk_speed: float = float(row.motions.stalk.speed_mps)
	var rules_speed: float = 1.2 if id == "fox" else stalk_speed
	var run_speed: float = lerpf(float(row.motions.run.fits_mps[0]), float(row.motions.run.fits_mps[1]), 0.75)
	var quickest: float = float(row.motions.run.fits_mps[1]) / float(row.motions.run.stride_m)
	var hock_limit: float = OnwardTest.HOCKS.get(id, 1.3 / 32.0)
	var phases := _phases(2650 + id.hash(), PHASES)
	for rate: int in RATES:
		var dt := 1.0 / rate
		var win := maxi(1, roundi(rate / 60.0))
		var scale := 1.0 if rate >= 60 else rate / 60.0
		var own := _own_steps(id, row, rate, rules_speed, float(row.motions.run.fits_mps[1]))
		for dir: int in [0, 1]:
			var from_stalk := dir == 0
			var start_speed := rules_speed if from_stalk else run_speed
			var end_speed := run_speed if from_stalk else rules_speed
			var pose_name := "low" if dir == 0 else "stalk"
			var start_act := pose_name if from_stalk else ""
			var end_act := "" if from_stalk else "low"
			var stride_m: float = float(row.motions.stalk.stride_m if from_stalk else row.motions.run.stride_m)
			for p_idx in phases.size():
				var phase := phases[p_idx]
				var node := Wildlife.body(id)
				root.add_child(node)
				var one := Onward.new(row, node, 7)
				var soles := _soles_of(id, node, one.bones)
				var b_l := one.bones.find_bone("foot_b_l")
				var b_r := one.bones.find_bone("foot_b_r")
				var f_l := one.bones.find_bone("foot_f_l")
				var f_r := one.bones.find_bone("foot_f_r")
				var warmup_t := 0.45 + phase * stride_m / maxf(0.1, start_speed)
				var warmup := maxi(2, roundi(warmup_t * rate))
				var total := warmup + roundi(0.75 * rate)
				var speed := start_speed
				var at := Vector3.ZERO
				var trod := {}
				var ring: Array = []
				var prev_strides := one.strides()
				var worst_pop := 0.0
				var worst_jump := 0.0
				var worst_slip := 0.0
				var worst_low := 0.0
				var worst_rate := 0.0
				var worst_hock := -INF
				var crossed := false
				var saw_start := false
				var saw_end := false
				for i in total:
					var act := start_act if i < warmup else end_act
					if i >= warmup:
						speed = move_toward(speed, end_speed, Film.GRIP[id] * dt)
					at += Vector3.BACK * speed * dt
					node.transform = Transform3D(Basis.IDENTITY, at)
					one.show(dt, speed, 0.0, act, i * dt)
					if i == warmup - 1:
						saw_start = (one.clip == ("stalk" if from_stalk else "run"))
					if i == total - 1:
						saw_end = (one.clip == ("run" if from_stalk else "stalk"))
					var spots := _spots(one, soles)
					var before: Array = ring[-1] if not ring.is_empty() else []
					ring.append(spots)
					if ring.size() > win + 1:
						ring.pop_front()
					if i >= warmup - 2 and not before.is_empty():
						var stride_rate := (one.strides() - prev_strides) / dt
						_expect(stride_rate >= -1e-5, "%s %s@%dHz ph=%.2f: strides went backward" % [id, "s->r" if from_stalk else "r->s", rate, phase])
						worst_rate = maxf(worst_rate, stride_rate)
						for k in spots.size():
							var ref_1f := maxf(float(own["stalk_1f"][k]), float(own["run_1f"][k]))
							worst_jump = maxf(worst_jump, spots[k].distance_to(before[k]) - ref_1f)
						if ring.size() == win + 1:
							var prev_w: Array = ring[0]
							for k in spots.size():
								var step: float = spots[k].distance_to(prev_w[k])
								var ref := maxf(float(own["stalk"][k]), float(own["run"][k]))
								worst_pop = maxf(worst_pop, (step - ref) * scale)
						for bone: int in soles:
							var pose := one.bones.get_bone_global_pose(bone)
							var low_y := INF
							var mid := Vector3.ZERO
							for corner: Vector3 in soles[bone]:
								var lp := pose * corner
								worst_low = minf(worst_low, lp.y)
								low_y = minf(low_y, lp.y)
								var wp := one.bones.global_transform * lp
								mid += Vector3(wp.x, 0.0, wp.z) / soles[bone].size()
							if low_y < 0.004:
								if bone not in trod:
									trod[bone] = mid
								worst_slip = maxf(worst_slip, mid.distance_to(trod[bone]))
							else:
								trod.erase(bone)
						if b_l >= 0 and b_r >= 0 and one.bones.get_bone_global_pose(b_l).origin.x < one.bones.get_bone_global_pose(b_r).origin.x:
							crossed = true
						if f_l >= 0 and f_r >= 0 and one.bones.get_bone_global_pose(f_l).origin.x < one.bones.get_bone_global_pose(f_r).origin.x:
							crossed = true
						if one.clip == "run":
							var trunk := one.bones.get_bone_global_pose(0)
							for leg_name: String in ["b_l", "b_r"]:
								var hip := one.bones.get_bone_global_pose(one.bones.find_bone("thigh_" + leg_name)).origin
								var hock := one.bones.get_bone_global_pose(one.bones.find_bone("shin_" + leg_name)).origin
								worst_hock = maxf(worst_hock, (hock - hip).dot(trunk.basis.y.normalized()))
					prev_strides = one.strides()
				node.free()
				var tag := "%s %s@%dHz ph=%.2f" % [id, "stalk->run" if from_stalk else "run->stalk", rate, phase]
				_expect(saw_start, "%s: expected %s before change" % [tag, "stalk" if from_stalk else "run"])
				_expect(saw_end, "%s: expected %s after change" % [tag, "run" if from_stalk else "stalk"])
				_expect(worst_pop <= POP, "%s: pop %.4f m > %.4f" % [tag, worst_pop, POP])
				_expect(worst_jump <= POP or rate < 120, "%s: single-frame jump %.4f m > %.4f" % [tag, worst_jump, POP])
				_expect(worst_slip <= SLIP, "%s: foot slip %.4f m > %.4f" % [tag, worst_slip, SLIP])
				_expect(-worst_low <= DEEP, "%s: sole %.4f m under ground > %.4f" % [tag, -worst_low, DEEP])
				_expect(worst_rate <= quickest + 0.02, "%s: stride rate %.2f/s > %.2f/s" % [tag, worst_rate, quickest])
				_expect(worst_hock <= hock_limit, "%s: hock %.4f m over hip > %.4f" % [tag, worst_hock, hock_limit])
				_expect(not crossed, "%s: left and right feet crossed" % tag)
				_checked += 1


## Bite layered over every phase of `run`, across fits_ticks and 30..240 Hz.
func _test_bite_phases(id: String, row: Dictionary) -> void:
	var run_speed: float = lerpf(float(row.motions.run.fits_mps[0]), float(row.motions.run.fits_mps[1]), 0.85)
	var run_stride: float = float(row.motions.run.stride_m)
	var fits: Array = row.motions.bite.fits_ticks
	var tick_set := [int(fits[0]), roundi((int(fits[0]) + int(fits[1])) / 2.0), int(fits[1])]
	var phases := _phases(7400 + id.hash(), PHASES)
	for rate: int in RATES:
		var dt := 1.0 / rate
		for ticks: int in tick_set:
			for p_idx in phases.size():
				var phase := phases[p_idx]
				var node := Wildlife.body(id)
				var ref_node := Wildlife.body(id)
				root.add_child(node)
				root.add_child(ref_node)
				var one := Onward.new(row, node, 7)
				var plain := Onward.new(row, ref_node, 7)
				var soles := _soles_of(id, node, one.bones)
				var jaw := one.bones.find_bone("jaw")
				var head := one.bones.find_bone("head")
				var start := maxi(4, roundi((0.40 + phase * run_stride / run_speed) * rate))
				var hit_step := start + ceili(ticks / Blow.TICKS * rate)
				var bite_sec := ticks / Blow.TICKS + (float(row.motions.bite.seconds) - float(row.motions.bite.strikes))
				var end_step := start + ceili((bite_sec + 0.12) * rate)
				var at := Vector3.ZERO
				var trod := {}
				var worst_slip := 0.0
				var worst_low := 0.0
				var widest := 0.0
				var at_hit := 999.0
				var at_end_jaw := 0.0
				var head_gain := -INF
				var after_diff := 0.0
				for i in end_step:
					if i == start:
						one.bite(ticks)
					at += Vector3.BACK * run_speed * dt
					node.transform = Transform3D(Basis.IDENTITY, at)
					ref_node.transform = Transform3D(Basis.IDENTITY, at)
					one.show(dt, run_speed, 0.0, "", i * dt)
					plain.show(dt, run_speed, 0.0, "", i * dt)
					if i >= start:
						if jaw >= 0:
							var deg := rad_to_deg(one.bones.get_bone_pose_rotation(jaw).get_angle())
							if i < hit_step:
								widest = maxf(widest, deg)
							elif i == hit_step:
								at_hit = deg
							if i == end_step - 1:
								at_end_jaw = deg
						if i == hit_step and head >= 0:
							var hz := one.bones.get_bone_global_pose(head).origin.z
							var rz := plain.bones.get_bone_global_pose(head).origin.z
							head_gain = hz - rz
						if i == end_step - 1 and head >= 0:
							after_diff = one.bones.get_bone_global_pose(head).origin.distance_to(plain.bones.get_bone_global_pose(head).origin)
						for bone: int in soles:
							var pose := one.bones.get_bone_global_pose(bone)
							var low_y := INF
							var mid := Vector3.ZERO
							for corner: Vector3 in soles[bone]:
								var lp := pose * corner
								worst_low = minf(worst_low, lp.y)
								low_y = minf(low_y, lp.y)
								var wp := one.bones.global_transform * lp
								mid += Vector3(wp.x, 0.0, wp.z) / soles[bone].size()
							if low_y < 0.004:
								if bone not in trod:
									trod[bone] = mid
								worst_slip = maxf(worst_slip, mid.distance_to(trod[bone]))
							else:
								trod.erase(bone)
				var finished := not one.is_biting()
				node.free()
				ref_node.free()
				var tag := "%s run+bite(%dt)@%dHz ph=%.2f" % [id, ticks, rate, phase]
				_expect(finished, "%s: bite did not finish" % tag)
				_expect(worst_slip <= SLIP, "%s: foot slip %.4f m > %.4f" % [tag, worst_slip, SLIP])
				_expect(-worst_low <= DEEP, "%s: sole %.4f m under ground > %.4f" % [tag, -worst_low, DEEP])
				if jaw >= 0:
					if row.has("mouth"):
						_expect(at_hit >= 40.0, "%s: shared mouth jaw only %.1f deg at contact" % [tag, at_hit])
						_expect(at_end_jaw <= 1.0, "%s: shared mouth jaw %.1f deg after bite" % [tag, at_end_jaw])
					else:
						_expect(widest >= 40.0, "%s: jaw opens only %.1f deg" % [tag, widest])
						_expect(at_hit <= 8.0, "%s: jaw still %.1f deg open at contact" % [tag, at_hit])
				_expect(head_gain > 0.01, "%s: head does not reach forward at contact (gain=%.4f m)" % [tag, head_gain])
				_expect(after_diff < 0.005, "%s: head did not return cleanly after bite (diff=%.4f m)" % [tag, after_diff])
				_checked += 1


## Bite layered over standing (`rest`) across fits_ticks and 30..240 Hz.
func _test_bite_standing(id: String, row: Dictionary) -> void:
	var fits: Array = row.motions.bite.fits_ticks
	var tick_set := [int(fits[0]), roundi((int(fits[0]) + int(fits[1])) / 2.0), int(fits[1])]
	for rate: int in RATES:
		var dt := 1.0 / rate
		for ticks: int in tick_set:
			var node := Wildlife.body(id)
			var ref_node := Wildlife.body(id)
			root.add_child(node)
			root.add_child(ref_node)
			var one := Onward.new(row, node, 7)
			var plain := Onward.new(row, ref_node, 7)
			var soles := _soles_of(id, node, one.bones)
			var jaw := one.bones.find_bone("jaw")
			var head := one.bones.find_bone("head")
			var start := rate / 4
			var hit_step := start + ceili(ticks / Blow.TICKS * rate)
			var bite_sec := ticks / Blow.TICKS + (float(row.motions.bite.seconds) - float(row.motions.bite.strikes))
			var end_step := start + ceili((bite_sec + 0.12) * rate)
			var trod := {}
			var worst_slip := 0.0
			var worst_low := 0.0
			var widest := 0.0
			var at_hit := 999.0
			var at_end_jaw := 0.0
			var head_gain := -INF
			var after_diff := 0.0
			for i in end_step:
				if i == start:
					one.bite(ticks)
				one.show(dt, 0.0, 0.0, "", i * dt)
				plain.show(dt, 0.0, 0.0, "", i * dt)
				if i >= start:
					if jaw >= 0:
						var deg := rad_to_deg(one.bones.get_bone_pose_rotation(jaw).get_angle())
						if i < hit_step:
							widest = maxf(widest, deg)
						elif i == hit_step:
							at_hit = deg
						if i == end_step - 1:
							at_end_jaw = deg
					if i == hit_step and head >= 0:
						head_gain = one.bones.get_bone_global_pose(head).origin.z - plain.bones.get_bone_global_pose(head).origin.z
					if i == end_step - 1 and head >= 0:
						after_diff = one.bones.get_bone_global_pose(head).origin.distance_to(plain.bones.get_bone_global_pose(head).origin)
					for bone: int in soles:
						var pose := one.bones.get_bone_global_pose(bone)
						var mid := Vector3.ZERO
						for corner: Vector3 in soles[bone]:
							var lp := pose * corner
							worst_low = minf(worst_low, lp.y)
							mid += Vector3(lp.x, 0.0, lp.z) / soles[bone].size()
						if bone not in trod:
							trod[bone] = mid
						worst_slip = maxf(worst_slip, mid.distance_to(trod[bone]))
			var finished := not one.is_biting()
			node.free()
			ref_node.free()
			var tag := "%s rest+bite(%dt)@%dHz" % [id, ticks, rate]
			_expect(finished, "%s: bite did not finish" % tag)
			_expect(worst_slip <= SLIP, "%s: standing foot slid %.4f m > %.4f" % [tag, worst_slip, SLIP])
			_expect(-worst_low <= DEEP, "%s: sole %.4f m under ground > %.4f" % [tag, -worst_low, DEEP])
			if jaw >= 0:
				if row.has("mouth"):
					_expect(at_hit >= 40.0, "%s: shared mouth jaw only %.1f deg at contact" % [tag, at_hit])
					_expect(at_end_jaw <= 1.0, "%s: shared mouth jaw %.1f deg after bite" % [tag, at_end_jaw])
				else:
					_expect(widest >= 40.0, "%s: jaw opens only %.1f deg" % [tag, widest])
					_expect(at_hit <= 8.0, "%s: jaw still %.1f deg open at contact" % [tag, at_hit])
			_expect(head_gain > 0.01, "%s: head does not reach forward at contact (gain=%.4f m)" % [tag, head_gain])
			_expect(after_diff < 0.005, "%s: head did not return cleanly after bite (diff=%.4f m)" % [tag, after_diff])
			_checked += 1
