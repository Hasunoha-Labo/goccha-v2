extends SceneTree
## Property-based checks across EVERY body in creature_bodies.gd over generated inputs
## (frame rates, headings, turning rates/angles, interrupt ticks, walk speeds) (#423):
## 1. Opening / still / strike / hurt hand-overs have no single-frame leap or ground sinking.
## 2. Walk hand-overs keep every foot within CONTACT (12 mm, <0.4 voxel) of the ground.
## 3. Strikes after turning until the exact end of windup align contact sockets, striking limbs and trunk.
## 4. Gathering/turning deaths carry the complete outgoing pose (sunk depth, gait lean/carry, two-legged turn IK),
##    and slow walk starts keep planted feet grounded without levitating both feet or popping the trunk.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Body := preload("res://actor/tests/many_legs_body.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")

const TPS := 64.0
const TICK := 1.0 / TPS
## Ground contact tolerance: 12 mm (< 0.4 of a 31.25 mm voxel). Half a voxel (15.6 mm) visibly thins soles
## up close; 12 mm matches CONTACT in creature_figure_test.gd, many_legs_turn_test.gd and two_legs_turn_test.gd.
const CONTACT := 0.012
## Maximum allowed divergence of striking part / contact socket / trunk after turning until windup ends [m].
const STRIKE_ALIGN := 0.006
## Maximum allowed single-frame leap min(|now-last|, |(now-last)-(last-prev)|) at 144 Hz (6.9 ms) [m].
## Measured worst across all 14 bodies: 35.1 mm (mimic bursting out of chest in Alert_Open @ 8.3 m/s).
const LEAP_144 := 0.045
const OPEN_FULL_LEAP_144 := 0.020
## Maximum carrier vertical step on windup -> fallen at 144 Hz [m].
const GATHER_FALL_DY_144 := 0.012
## Maximum carrier lateral step when killed while turning at 6 rad/s @ 144 Hz [m].
const TURN_FALL_LAT_144 := 0.006
## Maximum foot step for two-legged rounds bodies when killed while turning @ 144 Hz [m].
const TURN_FALL_FOOT_144 := 0.025
const SEED := 42309


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [
		_opening_and_still_handovers_stay_smooth_and_above_ground,
		_strike_and_hurt_handovers_have_no_single_frame_leap,
		_walk_handovers_keep_feet_above_ground,
		_turned_blows_align_with_simulation,
		_gathering_and_turning_deaths_carry_pose,
		_slow_walk_start_stays_grounded_and_smooth,
	]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


func _body(kind: String, id := 1) -> Node3D:
	var b: Node3D = Creature.new(kind, id)
	root.add_child(b)
	return b


func _bone_world_positions(b: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	var skel: Skeleton3D = b.skeleton
	var xf := skel.global_transform
	for i in skel.get_bone_count():
		out.append(xf * skel.get_bone_global_pose(i).origin)
	return out


func _feet_world(b: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	if b._legs != null:
		var xf := b.global_transform
		for p: Vector3 in b._feet():
			out.append(xf * p)
	elif b._weight != null and not b._weight._legs.is_empty():
		var skel: Skeleton3D = b.skeleton
		var xf := skel.global_transform
		for leg: PackedInt32Array in b._weight._legs:
			out.append(xf * skel.get_bone_global_pose(leg[2]).origin)
	return out


func _carrier_pos(b: Node3D) -> Vector3:
	var cname: String = Bodies.row(b.kind).weight.get("carrier", "")
	var idx: int = b.bone_index[cname] if cname != "" and b.bone_index.has(cname) else b.skeleton.get_parentless_bones()[0]
	return (b.skeleton.global_transform * b.skeleton.get_bone_global_pose(idx)).origin


func _present_row(b: Node3D, phase: String, start_tick: int, ticks: int, clock_ticks: float, at: Vector3, heading: float, held := 0) -> void:
	var timed := not phase in ["idle", "move", "still"]
	var span: float = b.fall_seconds if phase == "fallen" else (float(b._window(b._row.open).y) if phase == "open" else (float(b._window(b._row.notice).y) if phase == "notice" else ticks * TICK))
	var held_s := held * TICK
	var into := (clock_ticks - start_tick) * TICK
	var prog := clampf((into - held_s) / maxf(span - held_s, TICK), 0.0, 1.0) if timed else 0.0
	var obs := {
		"phase": phase,
		"heading": heading,
		"phase_start_tick": start_tick,
		"phase_end_tick": start_tick + ticks if timed and phase != "fallen" else 0,
	}
	if b._swing != null and phase in ["windup", "strike", "recover"]:
		obs["sweep"] = {"reach": roundi(b._swing._reach * GocchaExplore.UNITS_PER_TILE), "half": 0.9, "side": 1, "strike": 10}
	obs = EnemyRecord.told(obs, b.kind, false)
	b.present(at, obs, prog, span if timed else 0.0, clock_ticks * TICK, {"push": Vector3(0.3, 0.0, -0.9).normalized()})


## Every body with `open`/`still` hands over smoothly (full open, cut open, direct from still)
## across generated headings, interrupt ticks and frame rates, without leaping or sinking underground.
func _opening_and_still_handovers_stay_smooth_and_above_ground() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var checked := 0
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		if not row.has("open"):
			continue
		var probe_b := _body(kind)
		var corners := Probe.corners(probe_b.skeleton)
		var open_ticks := roundi(probe_b._window(row.open).y * TPS)
		probe_b.free()
		var nexts: Array = ["idle", "move", "windup", "hurt", "fallen"]
		for mode: String in ["full_open", "cut_open", "still_direct"]:
			var worst_leap := [0.0, ""]
			var worst_pace := [0.0, ""]
			var worst_sunk := [0.0, ""]
			for trial in 15:
				var h: float = [0.0, deg_to_rad(45.0), deg_to_rad(90.0), PI, rng.randf_range(-PI, PI)][trial % 5]
				var next_ph: String = nexts[trial % nexts.size()]
				var fps: float = [144.0, 60.0, 21.0][trial % 3]
				var cut: int = open_ticks if mode == "full_open" else (0 if mode == "still_direct" else (roundi(open_ticks * 0.5) if trial == 2 else rng.randi_range(roundi(open_ticks * 0.18), roundi(open_ticks * 0.82))))
				var dt := TPS / fps
				var b := _body(kind)
				var still_t := 8
				var trans_t := still_t + cut
				var clock := 0.0
				var at := Vector3.ZERO
				var prev_b := PackedVector3Array()
				var last_b := PackedVector3Array()
				var prev_f := PackedVector3Array()
				var last_f := PackedVector3Array()
				var prev_ph := ""
				while clock < trans_t + 20:
					var ph := "still" if clock < still_t else ("open" if clock < trans_t else next_ph)
					var st := 0 if ph == "still" else (still_t if ph == "open" else trans_t)
					var sp_t := still_t if ph == "still" else (open_ticks if ph == "open" else (48 if ph == "windup" else (10 if ph == "hurt" else 40)))
					if ph == "move":
						at += Vector3(sin(h), 0.0, cos(h)) * 0.9 * dt * TICK
					_present_row(b, ph, st, sp_t, clock, at, h)
					var bones := _bone_world_positions(b)
					var feet := _feet_world(b)
					if ph == next_ph and prev_ph != next_ph and not last_b.is_empty():
						if fps >= 100.0:
							for bi in bones.size():
								var step_d := bones[bi].distance_to(last_b[bi])
								if step_d > worst_leap[0]:
									worst_leap = [step_d, "%s h=%.0f cut=%d/%d -> %s @%.0fHz %s" % [mode, rad_to_deg(h), cut, open_ticks, next_ph, fps, b.skeleton.get_bone_name(bi)]]
								if not prev_b.is_empty():
									var pj := minf(step_d, (bones[bi] - last_b[bi]).distance_to(last_b[bi] - prev_b[bi]))
									if pj > worst_pace[0]:
										worst_pace = [pj, "%s h=%.0f cut=%d/%d -> %s @%.0fHz %s" % [mode, rad_to_deg(h), cut, open_ticks, next_ph, fps, b.skeleton.get_bone_name(bi)]]
							for fi in feet.size():
								var fstep := feet[fi].distance_to(last_f[fi])
								if fstep > worst_leap[0]:
									worst_leap = [fstep, "%s h=%.0f cut=%d/%d -> %s @%.0fHz foot%d" % [mode, rad_to_deg(h), cut, open_ticks, next_ph, fps, fi]]
								if not prev_f.is_empty():
									var fpj := minf(fstep, (feet[fi] - last_f[fi]).distance_to(last_f[fi] - prev_f[fi]))
									if fpj > worst_pace[0]:
										worst_pace = [fpj, "%s h=%.0f cut=%d/%d -> %s @%.0fHz foot%d" % [mode, rad_to_deg(h), cut, open_ticks, next_ph, fps, fi]]
					if ph == next_ph:
						var deep: Array = Probe.depth(b.skeleton, corners, worst_sunk[0])
						if deep[0] > worst_sunk[0]:
							worst_sunk = [deep[0], "%s h=%.0f cut=%d/%d -> %s @%.0fHz %s +%.1ft" % [mode, rad_to_deg(h), cut, open_ticks, next_ph, fps, deep[1], clock - trans_t]]
					prev_b = last_b
					last_b = bones
					prev_f = last_f
					last_f = feet
					prev_ph = ph
					clock += dt
				b.free()
				checked += 1
			print("open handover %s [%s]: 144Hz step=%.1f mm (%s) | leap=%.1f mm (%s) | sunk=%.1f mm (%s)" % [
				kind, mode, worst_leap[0] * 1000.0, worst_leap[1], worst_pace[0] * 1000.0, worst_pace[1], worst_sunk[0] * 1000.0, worst_sunk[1]])
			if mode == "full_open" and worst_leap[0] > OPEN_FULL_LEAP_144:
				return "%s full_open leaped %.3f m at 144 Hz: %s" % [kind, worst_leap[0], worst_leap[1]]
			if worst_pace[0] > LEAP_144:
				return "%s %s leaped %.3f m at 144 Hz: %s" % [kind, mode, worst_pace[0], worst_pace[1]]
			if worst_sunk[0] > CONTACT:
				return "%s %s sank %.4f m > %.3f m: %s" % [kind, mode, worst_sunk[0], CONTACT, worst_sunk[1]]
	return "" if checked > 0 else "no opening body checked"


## Across every body, finished or interrupted strike and hurt hand-overs have no single-frame pace leap at 144 Hz.
func _strike_and_hurt_handovers_have_no_single_frame_leap() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 1
	var worst_strike := [0.0, ""]
	var worst_hurt := [0.0, ""]
	var dt := TPS / 144.0
	for kind: String in Bodies.ROWS:
		var is_limp: bool = Bodies.row(kind).fall == "limp"
		var full_strike := 10 if Bodies.row(kind).attack == "Sweep_From_Right" else 6
		var next_strike: Array = ["recover", "hurt", "idle"] if is_limp else ["recover", "hurt", "fallen", "idle"]
		var next_hurt: Array = ["idle", "move", "windup"] if is_limp else ["idle", "move", "windup", "fallen"]
		for trial in 8:
			var turn_rate: float = [0.0, 3.5, -5.0][trial % 3]
			var next_ph: String = next_strike[trial % next_strike.size()]
			var cut_strike: int = full_strike if next_ph == "recover" else [2, 4, full_strike][trial % 3]
			var b := _body(kind)
			var clock := 0.0
			var h := rng.randf_range(-PI, PI)
			var prev_b := PackedVector3Array()
			var last_b := PackedVector3Array()
			var prev_f := PackedVector3Array()
			var last_f := PackedVector3Array()
			var prev_seg := -1
			var t_w := 12
			var t_s := t_w + 48
			var t_n := t_s + cut_strike
			while clock < t_n + 3:
				var seg := 0 if clock < t_w else (1 if clock < t_s else (2 if clock < t_n else 3))
				var ph: String = ["idle", "windup", "strike", next_ph][seg]
				if seg == 1 and turn_rate != 0.0:
					h += turn_rate * dt * TICK
				var st: int = [0, t_w, t_s, t_n][seg]
				var sp_t: int = [12, 48, full_strike, 44 if next_ph == "recover" else (10 if next_ph == "hurt" else 40)][seg]
				_present_row(b, ph, st, sp_t, clock, Vector3.ZERO, h)
				var bones := _bone_world_positions(b)
				var feet := _feet_world(b)
				if seg == 3 and prev_seg == 2 and not prev_b.is_empty():
					for bi in bones.size():
						var step_d := bones[bi].distance_to(last_b[bi])
						var pj := minf(step_d, (bones[bi] - last_b[bi]).distance_to(last_b[bi] - prev_b[bi]))
						if pj > worst_strike[0]:
							worst_strike = [pj, "%s strike(%d)->%s turn=%.1f %s" % [kind, cut_strike, next_ph, turn_rate, b.skeleton.get_bone_name(bi)]]
					for fi in feet.size():
						var fstep := feet[fi].distance_to(last_f[fi])
						var fpj := minf(fstep, (feet[fi] - last_f[fi]).distance_to(last_f[fi] - prev_f[fi]))
						if fpj > worst_strike[0]:
							worst_strike = [fpj, "%s strike(%d)->%s turn=%.1f foot%d" % [kind, cut_strike, next_ph, turn_rate, fi]]
				prev_b = last_b
				last_b = bones
				prev_f = last_f
				last_f = feet
				prev_seg = seg
				clock += dt
			b.free()
		for trial in 8:
			var turn_rate: float = [0.0, 3.5, -5.0][trial % 3]
			var from_ph: String = ["move", "windup"][trial % 2]
			var next_ph: String = next_hurt[trial % next_hurt.size()]
			var cut_hurt: int = [3, 6, 10][trial % 3]
			var b := _body(kind)
			var clock := 0.0
			var h := rng.randf_range(-PI, PI)
			var at := Vector3.ZERO
			var prev_b := PackedVector3Array()
			var last_b := PackedVector3Array()
			var prev_f := PackedVector3Array()
			var last_f := PackedVector3Array()
			var prev_seg := -1
			var t_f := 12
			var t_h := t_f + 26
			var t_n := t_h + cut_hurt
			while clock < t_n + 3:
				var seg := 0 if clock < t_f else (1 if clock < t_h else (2 if clock < t_n else 3))
				var ph: String = ["idle", from_ph, "hurt", next_ph][seg]
				if seg == 1 and turn_rate != 0.0:
					h += turn_rate * dt * TICK
				if seg == 1 and from_ph == "move":
					at += Vector3(sin(h), 0.0, cos(h)) * 1.1 * dt * TICK
				var st: int = [0, t_f, t_h, t_n][seg]
				var sp_t: int = [12, 48 if from_ph == "windup" else 26, 10, 48 if next_ph == "windup" else 40][seg]
				_present_row(b, ph, st, sp_t, clock, at, h)
				var bones := _bone_world_positions(b)
				var feet := _feet_world(b)
				if seg == 3 and prev_seg == 2 and not prev_b.is_empty():
					for bi in bones.size():
						var step_d := bones[bi].distance_to(last_b[bi])
						var pj := minf(step_d, (bones[bi] - last_b[bi]).distance_to(last_b[bi] - prev_b[bi]))
						if pj > worst_hurt[0]:
							worst_hurt = [pj, "%s %s->hurt(%d)->%s turn=%.1f %s" % [kind, from_ph, cut_hurt, next_ph, turn_rate, b.skeleton.get_bone_name(bi)]]
					for fi in feet.size():
						var fstep := feet[fi].distance_to(last_f[fi])
						var fpj := minf(fstep, (feet[fi] - last_f[fi]).distance_to(last_f[fi] - prev_f[fi]))
						if fpj > worst_hurt[0]:
							worst_hurt = [fpj, "%s %s->hurt(%d)->%s turn=%.1f foot%d" % [kind, from_ph, cut_hurt, next_ph, turn_rate, fi]]
				prev_b = last_b
				last_b = bones
				prev_f = last_f
				last_f = feet
				prev_seg = seg
				clock += dt
			b.free()
	print("strike/hurt hand-overs @144Hz: strike leap=%.1f mm (%s) | hurt leap=%.1f mm (%s)" % [
		worst_strike[0] * 1000.0, worst_strike[1], worst_hurt[0] * 1000.0, worst_hurt[1]])
	if worst_strike[0] > LEAP_144:
		return "strike handover leaped %.3f m at 144 Hz: %s" % worst_strike
	if worst_hurt[0] > LEAP_144:
		return "hurt handover leaped %.3f m at 144 Hz: %s" % worst_hurt
	return ""


## Across every grounded body, walking hand-overs over generated speeds, turns, cut ticks and frame rates
## keep all parts within CONTACT (12 mm) of the ground.
func _walk_handovers_keep_feet_above_ground() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED + 2
	var worst := [0.0, ""]
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		var probe_b := _body(kind)
		if not probe_b.meta.is_grounded(row.move):
			probe_b.free()
			continue
		var corners := Probe.corners(probe_b.skeleton)
		probe_b.free()
		var nexts: Array = ["idle", "windup", "hurt"]
		if row.has("notice"):
			nexts.append("notice")
		if row.fall != "limp":
			nexts.append("fallen")
		for trial in 16:
			var fps: float = [21.0, 30.0, 60.0, 144.0][trial % 4]
			var dt := TPS / fps
			var speed := rng.randf_range(0.3, 1.8)
			var turn_rate: float = [0.0, 0.0, 2.0, -3.5, 5.5][trial % 5]
			var walk_ticks := rng.randi_range(12, 60)
			var next_ph: String = nexts[trial % nexts.size()]
			var b := _body(kind)
			var clock := 0.0
			var at := Vector3.ZERO
			var h := rng.randf_range(-PI, PI)
			var t_walk := 12
			var t_next := t_walk + walk_ticks
			while clock < t_next + 28:
				var ph := "idle" if clock < t_walk else ("move" if clock < t_next else next_ph)
				if ph == "move":
					h += turn_rate * dt * TICK
					at += Vector3(sin(h), 0.0, cos(h)) * speed * dt * TICK
				var st := 0 if ph == "idle" else (t_walk if ph == "move" else t_next)
				var sp_t := 48 if ph == "windup" else (10 if ph == "hurt" else 40)
				_present_row(b, ph, st, sp_t, clock, at, h, 4 if ph == "hurt" else 0)
				if ph == next_ph:
					var deep: Array = Probe.depth(b.skeleton, corners, worst[0])
					if deep[0] > worst[0]:
						worst = [deep[0], "%s move(%.2fm/s,%.1frad/s,%dt)->%s @%.0fHz %s +%.1ft" % [kind, speed, turn_rate, walk_ticks, next_ph, fps, deep[1], clock - t_next]]
				clock += dt
			b.free()
	print("walk hand-over ground clearance (all grounded bodies): worst_sunk=%.1f mm (%s)" % [worst[0] * 1000.0, worst[1]])
	return "foot sank %.4f m > %.3f m: %s" % [worst[0], CONTACT, worst[1]] if worst[0] > CONTACT else ""


## Across every body, turning all the way until the end of windup leaves the contact socket,
## striking part and trunk where the simulation's straight strike puts them.
func _turned_blows_align_with_simulation() -> String:
	var cases: Array = [
		[Vector2(1.6, 5.0), deg_to_rad(45.0), 60.0],
		[Vector2(3.5, 14.0), deg_to_rad(-135.0), 21.0],
		[Vector2(6.0, 36.0), deg_to_rad(180.0), 60.0],
		[Vector2(6.0, 36.0), deg_to_rad(-90.0), 144.0],
	]
	var worst_contact := [0.0, ""]
	var worst_trunk := [0.0, ""]
	var worst_part := [0.0, ""]
	for kind: String in Bodies.ROWS:
		var probe_b := _body(kind)
		var has_strike_sock: bool = probe_b.meta.data.get("vfx_sockets", {}).has("strike")
		var contact_part := str(probe_b.meta.entry(Bodies.row(kind).attack).get("contact_part", ""))
		probe_b.free()
		for c: Array in cases:
			var rate: Vector2 = c[0]
			var angle: float = c[1]
			var fps: float = c[2]
			var rows := Body.turned("windup", angle, rate)
			var ws := -1
			var ss := -1
			for i in rows.size():
				if rows[i].phase == "windup" and ws < 0:
					ws = i
				if rows[i].phase == "strike" and ss < 0:
					ss = i
					break
			var fh: float = rows[ss].heading
			var dt := TPS / fps
			var turned_b := _body(kind)
			var stood_b := _body(kind)
			var clock := 0.0
			while clock < ss + 6:
				var tick := mini(floori(clock + 0.001), rows.size() - 1)
				var r := rows[tick]
				Body.present(turned_b, r, clock)
				if tick >= ws:
					var sr := r.duplicate()
					sr.heading = fh
					Body.present(stood_b, sr, clock)
				if r.phase == "strike":
					var tag := "%s ang=%.0f rate=%.1f @%.0fHz t+%d" % [kind, rad_to_deg(angle), rate.x, fps, tick - ss]
					if has_strike_sock:
						var sd: float = turned_b.socket_point("strike").distance_to(stood_b.socket_point("strike"))
						if sd > worst_contact[0]:
							worst_contact = [sd, "socket:strike " + tag]
					if contact_part != "" and turned_b.bone_index.has(contact_part):
						var bi: int = turned_b.bone_index[contact_part]
						var p1: Vector3 = turned_b.skeleton.global_transform * turned_b.skeleton.get_bone_global_pose(bi).origin
						var p2: Vector3 = stood_b.skeleton.global_transform * stood_b.skeleton.get_bone_global_pose(bi).origin
						var cd := p1.distance_to(p2)
						if cd > worst_contact[0]:
							worst_contact = [cd, "contact:%s %s" % [contact_part, tag]]
					var td := _carrier_pos(turned_b).distance_to(_carrier_pos(stood_b))
					if td > worst_trunk[0]:
						worst_trunk = [td, tag]
					# Every non-planted limb bone (plus any raised limb in strike) must match stood_b.
					var planted := PackedInt32Array()
					if turned_b._gait != null:
						var stood_feet: Array[Vector3] = stood_b._feet()
						for li in stood_feet.size():
							if stood_feet[li].y <= Creature.RAISED.y:
								var fem: int = turned_b._legs._legs[li].femur
								planted.append_array(turned_b._weight._descendants(turned_b.skeleton, fem))
					elif turned_b._row.get("rounds", false):
						var hs: Array[float] = stood_b._weight.heights()
						for li in hs.size():
							if hs[li] <= Creature.Steps.FREE:
								planted.append_array(turned_b._weight._legs[li])
								planted.append_array(turned_b._weight._foot_trees[li])
					for bi in turned_b.skeleton.get_bone_count():
						if bi in planted:
							continue
						var p1: Vector3 = turned_b.skeleton.global_transform * turned_b.skeleton.get_bone_global_pose(bi).origin
						var p2: Vector3 = stood_b.skeleton.global_transform * stood_b.skeleton.get_bone_global_pose(bi).origin
						var pd := p1.distance_to(p2)
						if pd > worst_part[0]:
							worst_part = [pd, "%s %s" % [turned_b.skeleton.get_bone_name(bi), tag]]
				clock += dt
			turned_b.free()
			stood_b.free()
	print("turned blow alignment (all 14 bodies): contact=%.1f mm (%s) | trunk=%.1f mm (%s) | striking_parts=%.1f mm (%s)" % [
		worst_contact[0] * 1000.0, worst_contact[1], worst_trunk[0] * 1000.0, worst_trunk[1], worst_part[0] * 1000.0, worst_part[1]])
	if worst_contact[0] > STRIKE_ALIGN:
		return "contact off by %.4f m: %s" % worst_contact
	if worst_trunk[0] > STRIKE_ALIGN:
		return "trunk off by %.4f m: %s" % worst_trunk
	if worst_part[0] > STRIKE_ALIGN:
		return "striking part off by %.4f m: %s" % worst_part
	return ""


## Killed during gathering or while turning in place, every non-limp body carries its complete pose into fallen.
func _gathering_and_turning_deaths_carry_pose() -> String:
	var dt := TPS / 144.0
	var worst_gather := [0.0, ""]
	var worst_turn_lat := [0.0, ""]
	var worst_rounds_foot := [0.0, ""]
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		if row.fall == "limp":
			continue
		for kt: int in [12, 22, 30, 36, 44]:
			var b := _body(kind)
			var clock := 0.0
			var last_y := NAN
			var t_w := 16
			var t_k := t_w + kt
			while clock < t_k + 2:
				var ph := "idle" if clock < t_w else ("windup" if clock < t_k else "fallen")
				var st := 0 if ph == "idle" else (t_w if ph == "windup" else t_k)
				_present_row(b, ph, st, 48 if ph == "windup" else 40, clock, Vector3.ZERO, 0.4)
				var cy := _carrier_pos(b).y
				if ph == "fallen" and is_finite(last_y):
					var dy := absf(cy - last_y)
					if dy > worst_gather[0]:
						worst_gather = [dy, "%s kill@w+%d @144Hz" % [kind, kt]]
					break
				last_y = cy
				clock += dt
			b.free()
	var turn_rows := Body.turned("idle", PI, Vector2(6.0, 36.0))
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		if row.fall == "limp" or (not row.get("gait", false) and not row.get("rounds", false)):
			continue
		for kt in range(Body.STOOD + 6, Body.STOOD + 42, 6):
			var b := _body(kind)
			var clock := 0.0
			var last_c := Vector3.INF
			var last_f := PackedVector3Array()
			var dead_h := 0.0
			var prev_ph := ""
			while clock < kt + 2:
				var tick := mini(floori(clock + 0.001), turn_rows.size() - 1)
				var ph := "fallen" if clock >= kt else "idle"
				if ph != "fallen":
					dead_h = turn_rows[tick].heading
				_present_row(b, ph, kt if ph == "fallen" else 0, 40 if ph == "fallen" else 0, clock, turn_rows[tick].at, dead_h if ph == "fallen" else turn_rows[tick].heading)
				var c := _carrier_pos(b)
				var fs := _feet_world(b)
				if ph == "fallen" and prev_ph != "fallen" and last_c.is_finite():
					var lat := Vector2(c.x - last_c.x, c.z - last_c.z).length()
					if lat > worst_turn_lat[0]:
						worst_turn_lat = [lat, "%s kill@t=%d @144Hz" % [kind, kt]]
					if row.get("rounds", false):
						for fi in fs.size():
							var fd := fs[fi].distance_to(last_f[fi])
							if fd > worst_rounds_foot[0]:
								worst_rounds_foot = [fd, "%s kill@t=%d @144Hz foot%d" % [kind, kt, fi]]
					break
				last_c = c
				last_f = fs
				prev_ph = ph
				clock += dt
			b.free()
	print("death pose carry @144Hz: gather_dy=%.1f mm (%s) | turn_lat=%.1f mm (%s) | rounds_foot=%.1f mm (%s)" % [
		worst_gather[0] * 1000.0, worst_gather[1], worst_turn_lat[0] * 1000.0, worst_turn_lat[1], worst_rounds_foot[0] * 1000.0, worst_rounds_foot[1]])
	if worst_gather[0] > GATHER_FALL_DY_144:
		return "gathering death jumped %.4f m vertically: %s" % worst_gather
	if worst_turn_lat[0] > TURN_FALL_LAT_144:
		return "turning death shifted %.4f m laterally: %s" % worst_turn_lat
	if worst_rounds_foot[0] > TURN_FALL_FOOT_144:
		return "two-legged turning death leaped foot %.4f m: %s" % worst_rounds_foot
	return ""


## Slow walk starts (0.3 m/s @ 60 Hz) never levitate both planted feet beyond the walk clip's own
## ground clearance during blending, nor drop the trunk when the blend finishes, and every legged body lifts cleanly.
func _slow_walk_start_stays_grounded_and_smooth() -> String:
	var dt := TPS / 60.0
	var worst_float := [0.0, ""]
	var worst_biped_dy := [0.0, ""]
	for kind: String in Bodies.ROWS:
		var row := Bodies.row(kind)
		var b := _body(kind)
		if not b.meta.is_grounded(row.move):
			b.free()
			continue
		var ref := _body(kind)
		var clock := 0.0
		var at := Vector3.ZERO
		var t_walk := 30
		var prev_y := NAN
		var max_foot_h := 0.0
		while clock < t_walk + 80:
			var ph := "idle" if clock < t_walk else "move"
			if ph == "move":
				at.z += 0.3 * dt * TICK
			_present_row(b, ph, 0 if ph == "idle" else t_walk, 0, clock, at, 0.0)
			if ph == "move":
				var cy := _carrier_pos(b).y
				if is_finite(prev_y) and row.get("rounds", false):
					var dy := absf(cy - prev_y)
					if dy > worst_biped_dy[0]:
						worst_biped_dy = [dy, "%s t=+%.1f" % [kind, clock - t_walk]]
				prev_y = cy
				if b._weight != null and not b._weight._legs.is_empty():
					var hs: Array[float] = b._weight.heights()
					if not row.get("steps", []).is_empty():
						var both: float = minf(hs[0], hs[1])
						ref._seek(row.move, b._walk)
						var rhs: Array[float] = ref._weight.heights()
						var excess: float = maxf(both - maxf(minf(rhs[0], rhs[1]), 0.0), 0.0)
						if excess > worst_float[0]:
							worst_float = [excess, "%s t=+%.1f" % [kind, clock - t_walk]]
					max_foot_h = maxf(max_foot_h, maxf(hs[0], hs[1]))
				elif b._legs != null:
					for fp: Vector3 in b._feet():
						max_foot_h = maxf(max_foot_h, fp.y)
			clock += dt
		var legged: bool = b._legs != null or (b._weight != null and not b._weight._legs.is_empty())
		b.free()
		ref.free()
		if legged and max_foot_h < 0.03:
			return "%s slow walk never lifted a foot (peak %.4f m)" % [kind, max_foot_h]
	print("slow walk start (0.3 m/s @60Hz): max_excess_both_feet_float=%.1f mm (%s) | max_rounds_trunk_dy=%.1f mm (%s)" % [
		worst_float[0] * 1000.0, worst_float[1], worst_biped_dy[0] * 1000.0, worst_biped_dy[1]])
	if worst_float[0] > 0.005:
		return "both feet levitated %.4f m beyond clip: %s" % worst_float
	if worst_biped_dy[0] > 0.010:
		return "two-legged trunk stepped %.4f m in one 60 Hz frame: %s" % worst_biped_dy
	return ""
