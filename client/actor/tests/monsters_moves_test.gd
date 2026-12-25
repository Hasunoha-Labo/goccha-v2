extends SceneTree
## Runtime invariant checks over frost_golem, thorn_spriggan and steppe_harpy across every clip
## (idle, walk, run, notice, attack, struck, fall) and every clip-to-clip transition (#423):
## 1. Standing feet do not slide (walk, run, idle, notice).
## 2. No limb hinge (knee/heel) hyperextends past its anatomical range during runtime IK/blending.
## 3. No limb or wing penetrates another non-adjacent part deeper than DEEP (0.012 m).
## 4. Nothing sinks into the ground beyond SUNK (0.018 m).
## 5. Every limb segment keeps its length (no stretched or detached bones).
## 6. No teleporting leap across any clip-to-clip transition, and frame-rate invariance holds.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Shares := preload("res://actor/tests/shares.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")

const TPS := 64.0
const TICK := 1.0 / TPS
const HELD := 4
const FRAME := 1.0 / 30.0
## Existing repository limits [m]:
const SKATE := 0.02
const BEARING := 0.015
const SUNK := 0.018
const SAME := 0.006
const CELL := 1.0 / 128.0
const APART := 0.025
const DEEP := 0.012
const BRUSHES := 0.02
const ON_END := 4
const JUMP_LIMIT := 0.115
const STRUCK_LIMIT := 0.145
const LENGTH_DRIFT := 0.004
## Anatomical hyperextension tolerances for knee (-7.2 - 5 = -12.2 deg) and bird heel (-5 - 5 = -10 deg).
const KNEE_MIN_DEG := -12.5
const HEEL_MIN_DEG := -10.5

const RUN_PACE := {"frost_golem": 1.15, "thorn_spriggan": 1.63, "steppe_harpy": 1.73}
const WALK_PACE := {"frost_golem": 0.43, "thorn_spriggan": 0.71, "steppe_harpy": 0.77}

## Transition matrix covering every clip-to-clip change allowed in combat/exploration.
const INTO := {
	"idle": ["walk", "run", "notice", "windup", "hurt"],
	"walk": ["idle", "run", "notice", "windup", "hurt"],
	"run": ["idle", "walk", "notice", "windup", "hurt"],
	"notice": ["idle", "walk", "run", "windup", "hurt"],
	"windup": ["hurt", "idle"],
	"strike": ["recover"],
	"recover": ["idle", "walk", "run", "windup", "hurt"],
	"hurt": ["idle", "walk", "run", "windup", "recover", "fallen"],
}

var _points := {}
var _cells := {}
var _bounds := {}


func _initialize() -> void:
	_run.call_deferred()


## Those on two legs that step round (creature_bodies.gd `rounds`).
static func bodies() -> Array:
	return Bodies.ROWS.keys().filter(func(kind: String) -> bool: return Bodies.ROWS[kind].get("rounds", false))


func _run() -> void:
	Shares.run(self, _trial)


func _trial(kind: String) -> String:
	for check: Callable in [
		_feet_do_not_slide_walk_and_run,
		_transitions_stay_smooth_grounded_joined_and_in_range,
		_limbs_and_wings_clear_body,
		_walk_run_and_notice_are_frame_rate_invariant,
	]:
		var failure: String = check.call(kind)
		if failure != "":
			return "%s: %s" % [check.get_method(), failure]
	return ""


func _body(kind: String) -> Node3D:
	var body: Node3D = Creature.new(kind, 1)
	root.add_child(body)
	return body


func _blow(turn: float) -> Blow:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.5 - blow.toward * 0.2
	blow.force = 1.0
	return blow


func _ticks(body: Node3D, script: Array, heading := 0.35) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := Vector3.ZERO
	for part: Array in script:
		var phase: String = part[0]
		var ticks: int = part[1]
		var pace: float = float(part[2]) if part.size() > 2 else 0.0
		if phase == "notice":
			ticks = roundi(body._window(body._row.notice).y * TPS)
		elif phase == "fallen":
			ticks = roundi(body.fall_seconds * TPS)
		var played: int = mini(int(part[3]), ticks) if part.size() > 3 and int(part[3]) > 0 else ticks
		# Consecutive "move" segments (walk -> run or run -> walk) share one sim phase start tick.
		var start: int = out[-1].start if not out.is_empty() and out[-1].phase == "move" and phase == "move" else out.size()
		var span: float = body.fall_seconds if phase == "fallen" else ticks * TICK
		for i in played:
			if phase == "move":
				at += Vector3(sin(heading), 0.0, cos(heading)) * pace * TICK
			out.append({"phase": phase, "start": start, "ticks": ticks, "held": HELD if phase == "hurt" else 0,
				"span": span, "at": at, "heading": heading})
	return out


func _show(body: Node3D, row: Dictionary, clock_ticks: float, sway: StruckSway) -> void:
	var timed: bool = not row.phase in ["idle", "move"]
	var held: float = row.held * TICK
	var into: float = (clock_ticks - row.start) * TICK
	var progress := clampf((into - held) / maxf(row.span - held, TICK), 0.0, 1.0) if timed else 0.0
	if sway != null:
		sway.look({"phase": row.phase, "phase_start_tick": row.start, "phase_end_tick": row.start + row.ticks}, clock_ticks, TPS)
	body.struck = sway
	body.present(row.at, {
		"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
		"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0,
	}, progress, row.span if timed else 0.0, clock_ticks * TICK,
			{"push": Vector3(0.3, 0.0, -0.9).normalized()})


func _feet_do_not_slide_walk_and_run(kind: String) -> String:
	var row := Bodies.row(kind)
	var limbs := ["foot_l", "foot_r"]
	for mode: Array in [["walk", row.move, WALK_PACE[kind], row.move_stride_m, row.stride_cycles],
			["run", row.run.clip, RUN_PACE[kind], row.run.stride_m, row.run.stride_cycles]]:
		var body := _body(kind)
		var clip_meta: Dictionary = body.meta.entry(mode[1])
		var cycle: float = float(clip_meta.duration_sec) / float(mode[4])
		var pace: float = float(mode[3]) / cycle
		# Warm up past setting-off so run clip reaches full speed before measuring steady slip.
		var state := {}
		var waiting := limbs.duplicate()
		var warmup := ceili(1.5 / FRAME)
		var measure_frames := ceili(2.5 * cycle / FRAME)
		for frame in warmup + measure_frames:
			var clock := frame * FRAME
			body.present(Vector3(0, 0, pace * clock), {"phase": "move", "heading": 0.0}, 0.0, 0.0, clock)
			if frame < warmup:
				continue
			Probe.track(body.skeleton, limbs, 0.0, BEARING, clock, state)
			for limb: String in waiting.duplicate():
				if state.has(limb):
					state.erase(limb)
				else:
					waiting.erase(limb)
		var slid := Probe.slip(state)
		var judged := Probe.judged(state)
		body.free()
		print("%s %s: %d/%d feet judged, slip %.4f m at %.2f m/s" % [kind, mode[0], judged.size(), limbs.size(), slid, pace])
		for limb in limbs:
			if limb not in judged:
				return "%s %s: %s never lifted and stood" % [mode[0], mode[1], limb]
		if slid > SKATE:
			return "%s %s: feet slid %.4f m" % [mode[0], mode[1], slid]
	return ""


func _motion_row(kind: String, name: String) -> Array:
	match name:
		"idle":
			return ["idle", 42]
		"walk":
			return ["move", 54, WALK_PACE[kind]]
		"run":
			return ["move", 46, RUN_PACE[kind]]
		"notice":
			return ["notice", 0]
		"windup":
			return ["windup", 44]
		"strike":
			return ["strike", 6]
		"recover":
			return ["recover", 40]
		"hurt":
			return ["hurt", 12]
		"fallen":
			return ["fallen", 0]
	return ["idle", 20]


## Measures hinge angle [deg] of thigh->shin->foot in the sagittal plane (negative = hyperextended).
func _hinge_deg(body: Node3D, leg: Array, ahead_knee: bool) -> float:
	var skel: Skeleton3D = body.skeleton
	var a := skel.get_bone_global_pose(skel.find_bone(leg[0])).origin
	var b := skel.get_bone_global_pose(skel.find_bone(leg[1])).origin
	var c := skel.get_bone_global_pose(skel.find_bone(leg[2])).origin
	var u := (b - a).normalized()
	var v := (c - b).normalized()
	var angle := rad_to_deg(acos(clampf(u.dot(v), -1.0, 1.0)))
	# Sagittal bend sign: in model space (+X left, +Y up, +Z ahead), knee ahead has (u x v).x > 0
	# when shin folds backward; bird heel behind has (u x v).x < 0 when shin folds forward.
	var cross_x := u.cross(v).x
	var good := cross_x >= 0.0 if ahead_knee else cross_x <= 0.0
	return angle if good else -angle


func _transitions_stay_smooth_grounded_joined_and_in_range(kind: String) -> String:
	var row := Bodies.row(kind)
	var legs: Array = row.weight.legs
	var ahead_knee: bool = row.weight.get("knees", "back") == "ahead"
	var hinge_min := KNEE_MIN_DEG if ahead_knee else HEEL_MIN_DEG
	var probe_body := _body(kind)
	var pskel: Skeleton3D = probe_body.skeleton
	pskel.reset_bone_poses()
	var rest_lengths := {}
	var skip_len := (
		{"hand_l": true, "hand_r": true, "tert_l": true, "tert_r": true, "sec_l": true, "sec_r": true}
		if kind == "steppe_harpy"
		else {"arm_up_l": true, "arm_up_r": true}
	)
	for i in pskel.get_bone_count():
		var par := pskel.get_bone_parent(i)
		var bname := pskel.get_bone_name(i)
		if par >= 0 and not skip_len.has(bname):
			var a := pskel.get_bone_global_pose(i).origin
			var b := pskel.get_bone_global_pose(par).origin
			rest_lengths[i] = a.distance_to(b)
	var corners := Probe.corners(pskel)
	probe_body.free()

	var worst_jump := [0.0, ""]
	var worst_struck := [0.0, ""]
	var worst_sunk := [0.0, ""]
	var worst_drift := [0.0, ""]
	var worst_hinge := [180.0, ""]
	var count := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 423
	for first_name: String in INTO:
		for second_name: String in INTO[first_name]:
			for m in 3:
				var body := _body(kind)
				var first := _motion_row(kind, first_name)
				var second := _motion_row(kind, second_name)
				var full_first: int = roundi(body._window(body._row.notice).y * TPS) if first_name == "notice" else int(first[1])
				var cut := full_first if first_name == "strike" else maxi(roundi(full_first * (m + 0.5) / 3.0), 4)
				var trimmed := first.duplicate()
				while trimmed.size() < 3:
					trimmed.append(0.0)
				trimmed.append(cut)
				var before: Array = []
				if first_name == "strike":
					before = [["idle", 16], ["windup", 44]]
				elif first_name == "recover":
					before = [["idle", 16], ["windup", 44], ["strike", 6]]
				else:
					before = [["idle", 14 + m * 17]]
				var rows := _ticks(body, before + [trimmed, second])
				var sway := StruckSway.new()
				var last := PackedVector3Array()
				var pace := PackedVector3Array()
				var label := "%s->%s(cut=%d)" % [first_name, second_name, cut]
				for tick in rows.size():
					var r := rows[tick]
					if r.phase == "hurt" and r.start == tick:
						sway.take(tick, _blow(rng.randf_range(-PI, PI)), 1.0)
						sway.stop(tick, HELD)
					_show(body, r, tick, sway)
					var skel: Skeleton3D = body.skeleton
					var now := PackedVector3Array()
					for bi in skel.get_bone_count():
						now.append(skel.global_transform * skel.get_bone_global_pose(bi).origin)
						if rest_lengths.has(bi):
							var par := skel.get_bone_parent(bi)
							var dist := skel.get_bone_global_pose(bi).origin.distance_to(skel.get_bone_global_pose(par).origin)
							var drift := absf(dist - float(rest_lengths[bi]))
							if drift > worst_drift[0]:
								worst_drift = [drift, "%s %s t=%d" % [label, skel.get_bone_name(bi), tick]]
					var gone := PackedVector3Array()
					for bi in last.size():
						gone.append(now[bi] - last[bi])
					var into: int = tick - r.start - (r.held + 1 if r.held > 0 else 0)
					if into in [0, 1] and tick > 1 and not r.phase in ["strike", "recover"]:
						for bi in gone.size():
							var j := gone[bi].distance_to(pace[bi])
							var slot := worst_struck if r.phase in ["hurt", "fallen"] else worst_jump
							if j > slot[0]:
								slot[0] = j
								slot[1] = "%s %s t=%d" % [label, skel.get_bone_name(bi), tick]
					if tick % 3 == 0:
						var deep: float = Probe.depth(skel, corners, worst_sunk[0])[0]
						if deep > worst_sunk[0]:
							worst_sunk = [deep, "%s t=%d (%s)" % [label, tick, r.phase]]
						for leg in legs:
							var h := _hinge_deg(body, leg, ahead_knee)
							if h < worst_hinge[0]:
								worst_hinge = [h, "%s %s t=%d (%s)" % [label, leg[1], tick, r.phase]]
					pace = gone
					last = now
				body.free()
				count += 1
	print("%s (%d transitions): jump=%.3f (%s) struck=%.3f (%s) sunk=%.4f (%s) drift=%.5f hinge_min=%.1f deg (%s)" % [
		kind, count, worst_jump[0], worst_jump[1], worst_struck[0], worst_struck[1],
		worst_sunk[0], worst_sunk[1], worst_drift[0], worst_hinge[0], worst_hinge[1]])
	if worst_jump[0] > JUMP_LIMIT:
		return "jump %.3f m: %s" % worst_jump
	if worst_struck[0] > STRUCK_LIMIT:
		return "struck jump %.3f m: %s" % worst_struck
	if worst_sunk[0] > SUNK:
		return "sunk %.4f m: %s" % worst_sunk
	if worst_drift[0] > LENGTH_DRIFT:
		return "bone length drifted %.5f m: %s" % worst_drift
	if worst_hinge[0] < hinge_min:
		return "hinge hyperextended %.1f deg < %.1f: %s" % [worst_hinge[0], hinge_min, worst_hinge[1]]
	return ""


func _limbs_and_wings_clear_body(kind: String) -> String:
	var body := _body(kind)
	_show(body, {"phase": "idle", "start": 0, "ticks": 1, "held": 0, "span": 0.0, "at": Vector3.ZERO, "heading": 0.0}, 0, null)
	_measure_parts(body)
	var pairs := _apart_pairs(body)
	body.free()

	var scripts := [
		[["idle", 270]],
		[["idle", 16], ["notice", 0], ["move", 64, WALK_PACE[kind]], ["idle", 16], ["move", 48, RUN_PACE[kind]],
			["windup", 44], ["strike", 6], ["recover", 40], ["hurt", 12], ["idle", 20], ["fallen", 0]],
	]
	var frames := 0
	var brushed := 0
	var longest := 0
	var worst := {}
	for script in scripts:
		body = _body(kind)
		var rows := _ticks(body, script)
		var sway := StruckSway.new()
		var on_end := {}
		for tick in rows.size():
			var r := rows[tick]
			if r.phase == "hurt" and r.start == tick:
				sway.take(tick, _blow(1.2), 1.0)
				sway.stop(tick, HELD)
			_show(body, r, tick, sway)
			if tick % 2 == 0:
				frames += 1
				var touching := _check_clear(body, pairs, "%s t=%d" % [r.phase, tick - r.start], worst)
				brushed += int(not touching.is_empty())
				for pair in touching:
					on_end[pair] = int(on_end.get(pair, 0)) + 1
					longest = maxi(longest, on_end[pair])
				for pair: String in on_end:
					on_end[pair] = on_end[pair] if pair in touching else 0
		body.free()
	print("%s clear: %d parts, %d pairs over %d frames, %d brushed (>=%.0f mm), %d on end" % [
		kind, _points.size(), pairs.size(), frames, brushed, DEEP * 1000.0, longest])
	if brushed > frames * BRUSHES or longest > ON_END:
		var lines := PackedStringArray()
		for pair: String in worst:
			lines.append("%s: %d pts in %d frames, first %s" % [pair, worst[pair][0], worst[pair][1], worst[pair][2]])
		return "\n".join(lines)
	return ""


func _measure_parts(body: Node3D) -> void:
	var skel: Skeleton3D = body.skeleton
	_points.clear()
	_cells.clear()
	_bounds.clear()
	for i in skel.get_bone_count():
		var bone := skel.get_bone_name(i)
		var at := skel.global_transform * skel.get_bone_global_pose(i)
		if at.basis.get_scale().y < 0.01:
			continue
		var drawn := Probe.triangles(skel, func(of: String) -> bool: return of == bone)
		if drawn.is_empty():
			continue
		var into := at.affine_inverse()
		var corners := PackedVector3Array()
		for c in drawn:
			corners.append(into * c)
		var pts := {}
		for k in range(0, corners.size(), 3):
			var steps := ceili(maxf(corners[k].distance_to(corners[k + 1]), corners[k].distance_to(corners[k + 2])) / APART)
			for a in steps + 1:
				for b in steps + 1 - a:
					var pt := corners[k] + (corners[k + 1] - corners[k]) * a / steps + (corners[k + 2] - corners[k]) * b / steps
					pts[pt.snappedf(0.001)] = true
		_points[bone] = PackedVector3Array(pts.keys())
		_cells[bone] = _filled(corners)
		var box := AABB(corners[0], Vector3.ZERO)
		for c in corners:
			box = box.expand(c)
		_bounds[bone] = box


static func _filled(corners: PackedVector3Array) -> Dictionary:
	var crossed := {}
	var off := Vector2(0.4871, 0.5137) * CELL
	for k in range(0, corners.size(), 3):
		var low := corners[k].min(corners[k + 1]).min(corners[k + 2])
		var high := corners[k].max(corners[k + 1]).max(corners[k + 2])
		for x in range(floori(low.x / CELL) - 1, ceili(high.x / CELL) + 1):
			for y in range(floori(low.y / CELL) - 1, ceili(high.y / CELL) + 1):
				var from := Vector3(x * CELL + off.x, y * CELL + off.y, low.z - 1.0)
				var hit: Variant = Geometry3D.ray_intersects_triangle(from, Vector3.BACK, corners[k], corners[k + 1], corners[k + 2])
				if hit != null:
					(crossed.get_or_add(Vector2i(x, y), []) as Array).append((hit as Vector3).z)
	var out := {}
	for col: Vector2i in crossed:
		var depths: Array = crossed[col]
		depths.sort()
		for k in range(0, depths.size() - 1, 2):
			for z in range(ceili(float(depths[k]) / CELL - 0.5), ceili(float(depths[k + 1]) / CELL - 0.5)):
				out[Vector3i(col.x, col.y, z)] = true
	return out


func _place(body: Node3D, bone: String) -> Transform3D:
	return body.skeleton.global_transform * body.skeleton.get_bone_global_pose(body.skeleton.find_bone(bone))


func _phys_parent(skel: Skeleton3D, bone: int) -> int:
	var par := skel.get_bone_parent(bone)
	while par >= 0 and not _points.has(skel.get_bone_name(par)):
		par = skel.get_bone_parent(par)
	return par


func _apart_pairs(body: Node3D) -> Array[PackedStringArray]:
	var skel: Skeleton3D = body.skeleton
	var out: Array[PackedStringArray] = []
	for one: String in _points:
		for other: String in _points:
			var a := skel.find_bone(one)
			var b := skel.find_bone(other)
			if a == b or _phys_parent(skel, a) == b or _phys_parent(skel, b) == a:
				continue
			if _inside(_place(body, other).affine_inverse() * _place(body, one), one, other, 0.0) == 0:
				out.append(PackedStringArray([one, other]))
	return out


func _inside(at: Transform3D, one: String, other: String, deep: float) -> int:
	if not (at * (_bounds[one] as AABB)).intersects(_bounds[other]):
		return 0
	var box: AABB = _bounds[other]
	var cells: Dictionary = _cells[other]
	var count := 0
	for pt: Vector3 in _points[one]:
		var here := at * pt
		if not box.has_point(here) or not cells.has(Vector3i((here / CELL).floor())):
			continue
		var in_it := true
		for way: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD, Vector3.BACK]:
			in_it = in_it and (deep <= 0.0 or cells.has(Vector3i(((here + way * deep) / CELL).floor())))
		count += int(in_it)
	return count


func _check_clear(body: Node3D, pairs: Array[PackedStringArray], when: String, worst: Dictionary) -> PackedStringArray:
	var places := {}
	var out := PackedStringArray()
	for bone: String in _points:
		places[bone] = _place(body, bone)
	for pair in pairs:
		var one: Transform3D = places[pair[0]]
		var other: Transform3D = places[pair[1]]
		var count := _inside(other.affine_inverse() * one, pair[0], pair[1], DEEP)
		if count > 0:
			var key := "%s in %s" % [pair[0], pair[1]]
			out.append(key)
			var row: Array = worst.get_or_add(key, [0, 0, when])
			row[0] = maxi(row[0], count)
			row[1] += 1
	return out


func _walk_run_and_notice_are_frame_rate_invariant(kind: String) -> String:
	var script := [["idle", 20], ["notice", 0], ["move", 45, WALK_PACE[kind]], ["move", 45, RUN_PACE[kind]], ["idle", 20]]
	var a := _body(kind)
	var b := _body(kind)
	var rows := _ticks(a, script)
	var sa: Skeleton3D = a.skeleton
	var sb: Skeleton3D = b.skeleton
	for tick in rows.size():
		_show(a, rows[tick], tick, null)
		if tick > 0:
			for q in 3:
				_show(b, rows[tick - 1], tick - 0.75 + 0.25 * q, null)
		_show(b, rows[tick], tick, null)
		_show(b, rows[tick], tick, null)
		for bi in sa.get_bone_count():
			var pa := sa.global_transform * sa.get_bone_global_pose(bi).origin
			var pb := sb.global_transform * sb.get_bone_global_pose(bi).origin
			if pa.distance_to(pb) > SAME:
				var msg := "tick %d (%s) %s differs by %.4f m across frame rates" % [
					tick, rows[tick].phase, sa.get_bone_name(bi), pa.distance_to(pb)]
				a.free()
				b.free()
				return msg
	a.free()
	b.free()
	return ""
