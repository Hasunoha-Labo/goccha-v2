extends SceneTree
## Focused checks for seamless cave stair walking (#291):
## 1. CaveStair matches CaveMouth across all 8 wall-adjacency masks without blocking boots/shins.
## 2. Feet stay above sloped turf across all 4 variants and 19 walkable slopes.
## 3. Walking down/up CaveMouth at both deliberate and normal key speeds grounds feet and knees
##    cleanly while blending daylight smoothly.
## 4. CaveBlend depth pacing holds steady when standing still, freezes on pause, never finishes
##    faster than ~0.5 s at 2.4 m/s, finishes once past the steps, and reverses cleanly.
## 5. Daylight.blended_look and CaveStair.update_light stay smooth without shadow swing or dark
##    dips across noon, evening, night, dawn and dusk.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const CaveStair := preload("res://explore/cave/cave_stair.gd")
const CaveBlend := preload("res://explore/cave/cave_blend.gd")
const StairView := preload("res://explore/stair_view.gd")
const Daylight := preload("res://explore/daylight.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Gait := preload("res://actor/gait.gd")
const Crouch := preload("res://actor/crouch.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const STEP := 0.3
const DT := 1.0 / 30.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [
		_cave_stair_matches_mouth,
		_sloped_turf_feet_never_sink,
		_stair_walk_grounds_feet_and_blends_light,
		_crouched_stair_walk_grounds_feet_and_keeps_blend,
		_low_feet_go_down_over_the_treads,
		_going_on_beside_the_treads_starts_from_where_the_feet_are,
		_turns_on_slopes_and_stairs_keep_footsteps_pelvis_and_feet,
		_two_legged_round_bodies_turn_on_slopes_and_stairs,
		_footfalls_alternate_and_match_steps_across_surfaces_and_bodies,
		_camera_ground_height_is_continuous_on_slopes_and_stairs,
		_cave_blend_pacing_and_modes,
		_daylight_blend_across_hours,
	], func() -> void: pass, func(n: int) -> String:
		return "cave stair walk: %d cases" % n)


func _cave_stair_matches_mouth() -> String:
	var m := CaveStair.mesh()
	if m == null or m.get_surface_count() == 0:
		return "CaveStair mesh is empty"
	var box := m.get_aabb()
	if box.position.x < -0.501 or box.end.x > 0.501 or box.position.z < -0.501 or box.end.z > 0.501:
		return "CaveStair exceeds 1x1 cell bounds: %s" % box
	var top_h := CaveStair.TREADS * CaveStair.RISER
	if box.position.y < -0.001 or box.end.y < top_h - 0.01 or box.end.y > 0.85:
		return "CaveStair unexpected height range: %s" % box
	for mask in 8:
		var wm := CaveStair.mesh(mask)
		var wb := wm.get_aabb()
		if (mask & CaveStair.WALL_WEST) == 0 and wb.position.x < -0.501:
			return "mask %d leaked west into open cell: %s" % [mask, wb]
		if (mask & CaveStair.WALL_EAST) == 0 and wb.end.x > 0.501:
			return "mask %d leaked east into open cell: %s" % [mask, wb]
		if (mask & CaveStair.WALL_SOUTH) == 0 and wb.end.z > 0.501:
			return "mask %d leaked south into open cell: %s" % [mask, wb]
		if wb.position.z < -0.501:
			return "mask %d leaked north into open cell: %s" % [mask, wb]
		for s in wm.get_surface_count():
			var verts: PackedVector3Array = wm.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				if v.x < -CaveStair.TREAD_HALF_W - 0.002 and v.z <= 0.501:
					var limit := CaveStair._tread_height_at(v.z) + 0.002
					if v.y > limit:
						return "mask %d west flank vertex %s rises above tread %.3f" % [mask, v, limit]
				if (v.x < -0.501 or v.z > 0.501) and v.y > CaveStair.cut_wall_foot() + 0.002:
					return "mask %d cuttable wall bridge %s exceeds cut wall foot %.3f" % [mask, v, CaveStair.cut_wall_foot()]
	var prev_y := INF
	for i in CaveMouth.TREADS:
		var z := CaveStair.TOP_FRONT_Z - (i + 0.5) * CaveStair.TREAD_DEPTH
		var info := CaveStair.foot_info(Vector3.ZERO, Vector3(0.0, 0.0, z))
		if not info.stair:
			return "tread %d at z=%.3f not recognized as stair" % [i, z]
		if info.y >= prev_y - 0.05:
			return "tread %d height %.3f did not descend from %.3f" % [i, info.y, prev_y]
		prev_y = info.y
	return ""


func _sloped_turf_feet_never_sink() -> String:
	var slopes := World.walkable_slopes()
	var cell := Vector2i(10, 10)
	for variant in 4:
		for slope: Vector4i in slopes:
			var c := slope + Vector4i(2, 2, 2, 2)
			var base := mini(mini(c.x, c.y), mini(c.z, c.w)) * STEP
			for u: float in [0.1, 0.3, 0.5, 0.7, 0.9]:
				for v: float in [0.94, 0.98]:
					var p := Vector3(cell.x + u, 0.0, cell.y + v)
					var info := CaveMouth.foot_info(cell, p, variant, c, STEP)
					var ground_y := base + CaveMouth._ground_y(Vector2(u * 32.0, v * 32.0), c, STEP) / 32.0
					if info.y < ground_y - 0.01:
						return "variant %d slope %s at (%.2f,%.2f): foot %.3f sank below turf %.3f" % [
							variant, slope, u, v, info.y, ground_y]
	return ""


func _stair_walk_grounds_feet_and_blends_light() -> String:
	for pace: float in [0.36, 1.0]:
		var cells := World.meadow(Vector2i(18, 18))
		var mouth := Vector2i(9, 9)
		cells[mouth].feature = "cave_mouth"
		var w := World.new(cells, Vector2(mouth.x + 0.5, mouth.y + 1.4))
		w.clock.hour = 12
		var drive := Driver.new(self, w)
		drive.frame(0.0)
		for _i in 35:
			drive.frame(DT)
		var view := drive.view
		var prev_blend: float = view.daylight.cave_blend
		var max_jump := 0.0
		var max_blend := 0.0
		var seen_stair_step := false
		var min_front_knee := INF
		var max_foot_over_hip := -INF
		var worst_info := ""
		var frame_steps := [0]
		var total_steps := [0]
		var max_frame_steps := [0]
		view.player.footstep.connect(func(_foot: StringName) -> void:
			frame_steps[0] += 1
			total_steps[0] += 1)
		var sk: Skeleton3D = view.player.skeleton()
		var fl_i := sk.find_bone("foot_l")
		var fr_i := sk.find_bone("foot_r")
		var kl_i := sk.find_bone("shin_l")
		var kr_i := sk.find_bone("shin_r")
		var hl_i := sk.find_bone("leg_l")
		var hr_i := sk.find_bone("leg_r")
		for dir_y: float in [-pace, pace]:
			for step_i in 70:
				frame_steps[0] = 0
				view.port.set_move(Vector2(0.0, dir_y))
				drive.frame(DT)
				max_frame_steps[0] = maxi(max_frame_steps[0], frame_steps[0])
				var b: float = maxf(view.daylight.cave_blend, 0.0)
				if prev_blend >= 0.0:
					max_jump = maxf(max_jump, absf(b - prev_blend))
				prev_blend = b
				max_blend = maxf(max_blend, b)
				for pair: Array in [[hl_i, kl_i, fl_i], [hr_i, kr_i, fr_i]]:
					var h := sk.get_bone_global_pose(pair[0]).origin
					var k := sk.get_bone_global_pose(pair[1]).origin
					var f := sk.get_bone_global_pose(pair[2]).origin
					max_foot_over_hip = maxf(max_foot_over_hip, f.y - h.y)
					if f.z >= h.z and k.y - f.y < min_front_knee:
						min_front_knee = k.y - f.y
						worst_info = "pace=%.2f dir=%.2f i=%d pos_y=%.3f pos_z=%.3f" % [
							pace, dir_y, step_i, view.player.position.y, view.player.position.z - mouth.y]
				if view.player.position.z < mouth.y + 0.75 and view.player.position.z > mouth.y + 0.25:
					if view.land.foot_info(view.player.position).stair:
						seen_stair_step = true
				if dir_y < 0.0 and view.player.position.z <= mouth.y + 0.18:
					break
				if dir_y > 0.0 and view.player.position.z >= mouth.y + 1.15:
					break
		await drive.dispose()
		if max_frame_steps[0] > 1:
			return "pace %.2f fired %d footsteps in one frame on cave stairs" % [pace, max_frame_steps[0]]
		if total_steps[0] == 0:
			return "pace %.2f fired no footsteps on cave stairs" % pace
		if not seen_stair_step:
			return "pace %.2f never walked onto cave_mouth treads" % pace
		if max_foot_over_hip > -0.01:
			return "pace %.2f foot rose too close to hip: %.3f" % [pace, max_foot_over_hip]
		if min_front_knee < 0.02:
			return "pace %.2f front knee dipped near ankle: %.3f (%s)" % [pace, min_front_knee, worst_info]
		if max_blend < 0.20:
			return "pace %.2f daylight cave_blend barely moved: %.3f" % [pace, max_blend]
		if max_jump > 0.18:
			return "pace %.2f daylight cave_blend jumped %.3f in one frame" % [pace, max_jump]
	return ""


## Walking down and up CaveMouth while crouched keeps feet grounded on treads without pelvis
## jumps or knee inversion, and keeps the daylight blend smooth.
func _crouched_stair_walk_grounds_feet_and_keeps_blend() -> String:
	var cells := World.meadow(Vector2i(18, 18))
	var mouth := Vector2i(9, 9)
	cells[mouth].feature = "cave_mouth"
	var w := World.new(cells, Vector2(mouth.x + 0.5, mouth.y + 1.15))
	w.clock.hour = 12
	var drive := Driver.new(self, w)
	drive.frame(0.0)
	drive.view.port.set_crouched(true)
	for _i in 25:
		drive.frame(DT)
	var view := drive.view
	var sk: Skeleton3D = view.player.skeleton()
	var pelvis_i := sk.find_bone("pelvis")
	var fl_i := sk.find_bone("foot_l")
	var fr_i := sk.find_bone("foot_r")
	var kl_i := sk.find_bone("shin_l")
	var kr_i := sk.find_bone("shin_r")
	var hl_i := sk.find_bone("leg_l")
	var hr_i := sk.find_bone("leg_r")
	var prev_pelvis_y := NAN
	var prev_blend: float = view.daylight.cave_blend
	var max_pelvis_jump := 0.0
	var jump_detail := ""
	var max_blend_jump := 0.0
	var max_blend := 0.0
	var seen_stair := false
	var max_knee_deg := 0.0
	# ScriptedWorld runs at full 2.4 m/s regardless of crouched flag; scale input by 0.20 (real
	# sim CROUCHED_PERMILLE = 200 -> 0.48 m/s) so the test drives realistic crouched stair speed.
	for dir_y: float in [-0.20, 0.20]:
		for step_i in 120:
			view.port.set_move(Vector2(0.0, dir_y))
			drive.frame(DT)
			var py := (sk.global_transform * sk.get_bone_global_pose(pelvis_i)).origin.y
			if is_finite(prev_pelvis_y):
				var jump := absf(py - prev_pelvis_y)
				if jump > max_pelvis_jump:
					max_pelvis_jump = jump
					jump_detail = "dir=%.1f step=%d pos_y=%.3f pos_z=%.3f py=%.3f->%.3f clip=%s gait=%s" % [
						dir_y, step_i, view.player.position.y, view.player.position.z - mouth.y,
						prev_pelvis_y, py, view.player.observe().clip, view.player._gait.active]
			prev_pelvis_y = py
			var b: float = maxf(view.daylight.cave_blend, 0.0)
			if prev_blend >= 0.0:
				max_blend_jump = maxf(max_blend_jump, absf(b - prev_blend))
			prev_blend = b
			max_blend = maxf(max_blend, b)
			for pair: Array in [[hl_i, kl_i, fl_i], [hr_i, kr_i, fr_i]]:
				var h := sk.get_bone_global_pose(pair[0]).origin
				var k := sk.get_bone_global_pose(pair[1]).origin
				var f := sk.get_bone_global_pose(pair[2]).origin
				max_knee_deg = maxf(max_knee_deg, rad_to_deg((k - h).angle_to(f - k)))
			if view.player.position.z < mouth.y + 0.78 and view.player.position.z > mouth.y + 0.30:
				if view.land.foot_info(view.player.position).stair:
					seen_stair = true
			if dir_y < 0.0 and view.player.position.z <= mouth.y + 0.45:
				break
			if dir_y > 0.0 and view.player.position.z >= mouth.y + 1.15:
				break
	await drive.dispose()
	if not seen_stair:
		return "crouched walk never reached cave_mouth treads"
	if max_pelvis_jump > 0.06:
		return "crouched pelvis jumped %.3f m in one frame on stairs (%s)" % [max_pelvis_jump, jump_detail]
	if max_knee_deg > 156.0:
		return "crouched knee over-bent on stairs: %.1f deg" % max_knee_deg
	if max_blend < 0.20:
		return "crouched daylight cave_blend barely moved: %.3f" % max_blend
	if max_blend_jump > 0.18:
		return "crouched daylight cave_blend jumped %.3f in one frame" % max_blend_jump
	return ""


## Going down low, a foot halfway to the next tread is clear of the line between the two, whatever room the
## hips leave it: on both flights, at any speed one goes low, with the crouch key at any moment.
func _low_feet_go_down_over_the_treads() -> String:
	const CASES := 48
	var rng := RandomNumberGenerator.new()
	rng.seed = 291384
	var least := INF
	var least_info := ""
	var ahead := 0
	for c in CASES:
		var surface: String = ["cave_mouth", "cave_up"][c % 2]
		var query := _tiled_surface_query(surface, Vector2.ZERO)
		var hz: float = [30.0, 60.0, 144.0][(c / 2) % 3]
		var pace := rng.randf_range(0.2, 0.48)
		var keys: Array[float] = []
		if c % 4 < 2:
			keys = [rng.randf_range(0.4, 1.4)]
			keys.append(keys[0] + rng.randf_range(0.1, 0.6))
		var fig: Node3D = Figure.new()
		fig.auto_advance = false
		fig.crouched = true
		fig.foot_ground = query
		root.add_child(fig)
		var pos := Vector3(0.5, 0.0, rng.randf_range(0.2, 0.8))
		pos.y = float(query.call(pos).y)
		fig.teleport(pos, 0.0)
		fig.off = 0.0
		for i in 12:
			fig.advance(0.04)
		for f in int(2.2 * hz):
			while not keys.is_empty() and f / hz >= keys[0]:
				keys.pop_front()
				fig.crouched = not fig.crouched
			pos.z += pace / hz
			pos.y = float(query.call(pos).y)
			fig.place(pos, fig.observe().heading, true)
			fig.advance(1.0 / hz)
			var soles := Footfall.soles(fig)
			for i in 2:
				var leg: Gait.Leg = fig._gait.legs[i]
				if not leg.swinging or fig._gait.crouch < 0.5 or absf(leg.swing_t - 0.45) > 0.15:
					continue
				ahead += 1
				if soles[i] - leg.ground_y < least:
					least = soles[i] - leg.ground_y
					least_info = "%s c=%d %dHz f=%d foot=%d v=%.2f swing=%.2f low=%.2f" % [
						surface, c, int(hz), f, i, pace, leg.swing_t, fig._gait.crouch]
		fig.free()
	print("  low feet going down (%d cases, %d pictures): least %.4f m clear (%s)" % [CASES, ahead, least, least_info])
	return "" if ahead > 500 and least >= 0.0 else "a foot halfway down was %.4f m clear (%s)" % [least, least_info]


## One that comes off the treads of a mouth, stops on the turf and goes on at once does so from where its
## feet are: what the treads did to them is given back over the next pictures, not all in the first.
func _going_on_beside_the_treads_starts_from_where_the_feet_are() -> String:
	const CASES := 90
	var rng := RandomNumberGenerator.new()
	rng.seed = 291732
	var corners := Vector4i(2, 2, 2, 2)
	var query := func(p: Vector3) -> Dictionary:
		if floori(p.x) == 0 and floori(p.z) == 0:
			return CaveMouth.foot_info(Vector2i.ZERO, p, 0, corners, STEP)
		return {"y": 2.0 * STEP, "stair": false, "tread_z": NAN, "grade": 0.0}
	var most := 0.0
	var most_info := ""
	var held := 0
	for c in CASES:
		var hz: float = [30.0, 60.0, 144.0][c % 3]
		var fig: Node3D = Figure.new()
		fig.auto_advance = false
		fig.crouched = (c / 3) % 2 == 1
		fig.foot_ground = query
		root.add_child(fig)
		var pos := Vector3(0.5, 0.0, rng.randf_range(0.5, 0.7))
		pos.y = float(query.call(pos).y)
		fig.teleport(pos, PI)
		fig.off = 0.0
		for i in 12:
			fig.advance(0.04)
		var pace := rng.randf_range(0.4, 1.0) if fig.crouched else rng.randf_range(0.8, 2.2)
		var stops := rng.randf_range(0.86, 1.15)
		var goes := pos.z
		var waits := rng.randf_range(0.02, 0.4)
		var soles := Footfall.soles(fig)
		for f in int(3.0 * hz):
			var was_active: bool = fig._gait.active
			var was: bool = fig._gait._treads
			var going := goes < stops or waits <= 0.0
			if going:
				goes += pace / hz
				pos.z += pace / hz
				pos.y = float(query.call(pos).y)
			else:
				waits -= 1.0 / hz
			fig.place(pos, fig.observe().heading, going)
			fig.advance(1.0 / hz)
			var now := Footfall.soles(fig)
			if f > hz * 0.1 and going and was and not was_active and fig._gait.active and not fig._gait._near_treads:
				held += 1
				for i in 2:
					if absf(now[i] - soles[i]) > most:
						most = absf(now[i] - soles[i])
						most_info = "c=%d %dHz f=%d foot=%d z=%.2f v=%.2f low=%.1f %.3f->%.3f" % [c, int(hz), f, i, pos.z, pace, fig._gait.crouch, soles[i], now[i]]
			soles = now
			if waits <= 0.0 and goes > stops + 0.3:
				break
		fig.free()
	print("  going on beside the treads (%d of %d cases): at most %.4f m in the first picture (%s)" % [held, CASES, most, most_info])
	return "" if held > 30 and most <= 0.03 else "a foot went %.4f m in the first picture (%s)" % [most, most_info]


## Generated turns on sloped terrain and on CaveMouth stairs (upright and crouched, moving and
## pivoting in place, then halting): at most one footstep per frame, smooth pelvis without snaps,
## and grounded feet that neither sink into nor float far above the surface under each sole.
func _turns_on_slopes_and_stairs_keep_footsteps_pelvis_and_feet() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 291447
	var rates: Array[float] = [30.0, 60.0, 120.0]
	var max_turn := 14.0
	var worst_pelvis_jump := 0.0
	var worst_pelvis_info := ""
	# On a slope a body stands as on a plane, the one foot in the ground and the other off it. The
	# limit is what main measures there [m]; over treads each foot has its own height.
	const SINKS := {"slope": 0.062, "stair": 0.045}
	var worst_sink := {"slope": 0.0, "stair": 0.0}
	var worst_sink_info := {"slope": "", "stair": ""}
	var worst_float := 0.0
	var worst_float_info := ""
	var total_steps := 0
	var cases := 0
	for surface: String in ["slope", "stair"]:
		for low: bool in [false, true]:
			for c in 6:
				cases += 1
				var hz: float = rates[(c + (1 if low else 0)) % rates.size()]
				var dt := 1.0 / hz
				var slope_vec := Vector2(rng.randf_range(-0.30, 0.30), rng.randf_range(-0.30, 0.30))
				if slope_vec.length() < 0.12:
					slope_vec = Vector2(0.24, -0.18)
				var cell := Vector2i(0, 0)
				var corners := Vector4i(2, 2, 2, 2)
				var variant := c % 4
				var query := func(p: Vector3) -> Dictionary:
					if surface == "slope":
						return {"y": p.x * slope_vec.x + p.z * slope_vec.y, "stair": false, "tread_z": NAN, "grade": 0.0}
					return CaveMouth.foot_info(cell, p, variant, corners, STEP)
				var fig: Node3D = Figure.new()
				fig.auto_advance = false
				fig.crouched = low
				fig.foot_ground = query
				root.add_child(fig)
				var pos := Vector3(0.5, 0.0, 0.95) if surface == "stair" else Vector3.ZERO
				pos.y = float(query.call(pos).y)
				var heading := PI if surface == "stair" else rng.randf_range(-PI, PI)
				fig.teleport(pos, heading)
				for _i in int(0.4 * hz):
					fig.advance(dt)
				var sk: Skeleton3D = fig.skeleton()
				var pelvis_i := sk.find_bone("pelvis")
				var frame_steps := [0]
				var case_steps := [0]
				var max_frame_steps := [0]
				var multi_step_info := [""]
				fig.footstep.connect(func(_foot: StringName) -> void:
					frame_steps[0] += 1
					case_steps[0] += 1)
				var prev_py := (sk.global_transform * sk.get_bone_global_pose(pelvis_i)).origin.y
				var prev_pos := pos
				var turn_sign := 1.0 if c % 2 == 0 else -1.0
				var turn_by := turn_sign * rng.randf_range(PI * 0.45, PI)
				var target_heading := heading
				var pace := (0.48 if low else rng.randf_range(1.1, 2.4))
				var total_frames := int(2.6 * hz)
				var turn_at := int(0.75 * hz)
				var halt_at := int(1.85 * hz)
				var in_place := (c % 2 == 1)
				for f in total_frames:
					frame_steps[0] = 0
					if f == turn_at:
						target_heading = wrapf(heading + turn_by, -PI, PI)
					var rem := angle_difference(heading, target_heading)
					var step_turn := clampf(rem, -max_turn * dt, max_turn * dt)
					heading = wrapf(heading + step_turn, -PI, PI)
					var left := angle_difference(heading, target_heading)
					var moving := f < halt_at and (not in_place or f < turn_at)
					if moving:
						var spd := pace
						if surface == "stair":
							var dir_z := -1.0 if f < turn_at else 1.0
							pos.z = clampf(pos.z + dir_z * spd * dt, 0.28, 1.05)
							pos.x = clampf(pos.x + sin(heading) * spd * dt * 0.2, 0.35, 0.65)
						else:
							pos.x += sin(heading) * spd * dt
							pos.z += cos(heading) * spd * dt
						pos.y = float(query.call(pos).y)
					fig.off = left
					fig.place(pos, heading, moving)
					fig.advance(dt)
					if frame_steps[0] > max_frame_steps[0]:
						max_frame_steps[0] = frame_steps[0]
						if frame_steps[0] > 1:
							var g: RefCounted = fig._gait
							multi_step_info[0] = "f=%d/%d (turn=%d halt=%d) clip=%s active=%s step=%s pos=%s l0=(p=%s gy=%.3f) l1=(p=%s gy=%.3f)" % [
								f, total_frames, turn_at, halt_at, fig.observe().clip, g.active, g.is_stepping(), pos,
								g.legs[0].planted, g.legs[0].ground_y, g.legs[1].planted, g.legs[1].ground_y]
					var py := (sk.global_transform * sk.get_bone_global_pose(pelvis_i)).origin.y
					# Subtract expected continuous elevation change along the surface so steep-stair
					# travel at 30 Hz is not confused with a pelvis snap, while in-place turns and
					# halts allow zero travel slack.
					var expected_dy := (
						absf((pos.x - prev_pos.x) * slope_vec.x + (pos.z - prev_pos.z) * slope_vec.y)
						if surface == "slope"
						else absf(pos.z - prev_pos.z) * (CaveMouth.TREAD_RISER / CaveMouth.TREAD_DEPTH)
					)
					var jump := maxf(0.0, absf(py - prev_py) - expected_dy)
					if jump > worst_pelvis_jump:
						worst_pelvis_jump = jump
						worst_pelvis_info = "%s low=%s c=%d %dHz f=%d/%d in_place=%s py=%.3f->%.3f exp=%.3f clip=%s gait=%s step=%s" % [
							surface, low, c, int(hz), f, total_frames, in_place, prev_py, py, expected_dy,
							fig.observe().clip, fig._gait.active, fig._gait.is_stepping()]
					prev_py = py
					prev_pos = pos
					var soles := Footfall.soles(fig)
					var g_cur: RefCounted = fig._gait
					for leg_i in 2:
						var foot_name: StringName = Footfall.FEET[leg_i]
						var ankle_w := (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(foot_name))).origin
						var gy := float(query.call(ankle_w).y)
						if surface == "stair" and g_cur.active and bool(g_cur.legs[leg_i].planted) and is_finite(g_cur.legs[leg_i].plant_y):
							gy = float(g_cur.legs[leg_i].plant_y)
						var rel := soles[leg_i] - gy
						var check_sink: bool = (surface == "slope") or (not g_cur.active and not g_cur.is_stepping()) or (g_cur.active and bool(g_cur.legs[leg_i].planted))
						if check_sink and -rel > worst_sink[surface]:
							worst_sink[surface] = -rel
							worst_sink_info[surface] = "%s low=%s c=%d f=%d foot=%d sole=%.3f gy=%.3f pos_y=%.3f gait=%s step=%s" % [
								surface, low, c, f, leg_i, soles[leg_i], gy, pos.y, g_cur.active, g_cur.is_stepping()]
						# When halted and settled, both soles must rest near the ground beneath them.
						if f >= halt_at + int(0.45 * hz) and rel > worst_float:
							worst_float = rel
							worst_float_info = "%s low=%s c=%d f=%d foot=%d sole=%.3f gy=%.3f" % [surface, low, c, f, leg_i, soles[leg_i], gy]
				fig.free()
				total_steps += case_steps[0]
				if max_frame_steps[0] > 1:
					return "%s low=%s c=%d (%d Hz) fired %d footsteps in one frame during turn (%s)" % [
						surface, low, c, int(hz), max_frame_steps[0], multi_step_info[0]]
				if case_steps[0] == 0:
					return "%s low=%s c=%d (%d Hz) fired no footsteps" % [surface, low, c, int(hz)]
	print("  traveller slope/stair turns (%d cases, %d steps): max pelvis snap=%.4f m (%s), max sink=%s m (%s), max settled float=%.4f m (%s)" % [
		cases, total_steps, worst_pelvis_jump, worst_pelvis_info, worst_sink, worst_sink_info, worst_float, worst_float_info])
	if worst_pelvis_jump > 0.055:
		return "pelvis snapped %.4f m during turn (%s)" % [worst_pelvis_jump, worst_pelvis_info]
	for surface: String in SINKS:
		if worst_sink[surface] > SINKS[surface]:
			return "foot sank %.4f m into ground during turn (%s)" % [worst_sink[surface], worst_sink_info[surface]]
	if worst_float > 0.035:
		return "settled foot floated %.4f m above ground after turn (%s)" % [worst_float, worst_float_info]
	return ""


## Every two-legged creature body that steps over while turning (`rounds` in creature_bodies.gd)
## keeps smooth carrier height and grounded soles when turning on slopes and CaveMouth stairs as
## CombatView places it (`point.y = ground_y`).
func _two_legged_round_bodies_turn_on_slopes_and_stairs() -> String:
	var kinds: Array[String] = []
	for kind: String in Creature.Bodies.ROWS:
		if Creature.Bodies.ROWS[kind].get("rounds", false):
			kinds.append(kind)
	if kinds.is_empty():
		return "no two-legged rounds bodies found in Creature.Bodies.ROWS"
	var rng := RandomNumberGenerator.new()
	rng.seed = 447291
	var worst_jump := 0.0
	var worst_jump_info := ""
	var worst_sink := 0.0
	var worst_sink_info := ""
	var cases := 0
	for kind: String in kinds:
		for surface: String in ["slope", "stair"]:
			for phase: String in ["idle", "move"]:
				cases += 1
				var body := Creature.new(kind, cases)
				root.add_child(body)
				var sk: Skeleton3D = body.skeleton
				var weight: RefCounted = body._weight
				var carrier: int = weight._carrier
				var soles: Array[Dictionary] = [weight._foot_corners(0), weight._foot_corners(1)]
				var slope_vec := Vector2(rng.randf_range(-0.28, 0.28), rng.randf_range(-0.28, 0.28))
				var cell := Vector2i(0, 0)
				var corners := Vector4i(2, 2, 2, 2)
				var pos := Vector3(0.5, 0.0, 0.85) if surface == "stair" else Vector3.ZERO
				var heading := rng.randf_range(-PI, PI)
				var turn_rate := (1.0 if cases % 2 == 0 else -1.0) * rng.randf_range(2.0, 5.5)
				var prev_rel_y := NAN
				var dt := 1.0 / 60.0
				for step_i in 90:
					var clock := step_i * dt
					if step_i >= 15 and step_i < 65:
						heading = wrapf(heading + turn_rate * dt, -PI, PI)
					if phase == "move":
						if surface == "stair":
							var dir_z := -1.0 if step_i < 45 else 1.0
							pos.z = clampf(pos.z + dir_z * 0.7 * dt, 0.30, 1.00)
						else:
							pos.x += sin(heading) * 0.7 * dt
							pos.z += cos(heading) * 0.7 * dt
					var gy := (pos.x * slope_vec.x + pos.z * slope_vec.y) if surface == "slope" else float(CaveMouth.foot_info(cell, pos, 0, corners, STEP).y)
					pos.y = gy
					var row := {
						"kind": kind,
						"phase": phase,
						"heading": heading,
						"position": Vector2(pos.x, pos.z),
						"velocity": Vector2(sin(heading), cos(heading)) * (0.7 if phase == "move" else 0.0),
						"visible": true,
					}
					body.present(pos, row, fposmod(clock, 1.0), 1.0, clock, {}, null, pos + Vector3(0, 0, 2.0), heading)
					var carrier_rel_y := (sk.global_transform * sk.get_bone_global_pose(carrier)).origin.y - pos.y
					if is_finite(prev_rel_y):
						var jump := absf(carrier_rel_y - prev_rel_y)
						if jump > worst_jump:
							worst_jump = jump
							worst_jump_info = "%s %s %s step=%d rel_y=%.4f->%.4f" % [kind, surface, phase, step_i, prev_rel_y, carrier_rel_y]
					prev_rel_y = carrier_rel_y
					for leg_i in 2:
						var low_y := INF
						for bone: int in soles[leg_i]:
							for corner: Vector3 in soles[leg_i][bone]:
								var at := sk.global_transform * sk.get_bone_global_pose(bone) * corner
								low_y = minf(low_y, at.y - pos.y)
						if -low_y > worst_sink:
							worst_sink = -low_y
							worst_sink_info = "%s %s %s step=%d foot=%d low=%.4f" % [kind, surface, phase, step_i, leg_i, low_y]
				body.free()
	print("  two-legged rounds bodies (%d kinds, %d cases): max carrier jump=%.4f m (%s), max sole sink=%.4f m (%s)" % [
		kinds.size(), cases, worst_jump, worst_jump_info, worst_sink, worst_sink_info])
	if worst_jump > 0.06:
		return "two-legged body carrier jumped %.4f m (%s)" % [worst_jump, worst_jump_info]
	if worst_sink > 0.02:
		return "two-legged body sole sank %.4f m (%s)" % [worst_sink, worst_sink_info]
	return ""


func _surface_query(surface: String, slope_vec: Vector2) -> Callable:
	var cell := Vector2i(0, 0)
	var corners := Vector4i(2, 2, 2, 2)
	var stair_origin := Vector3(0.5, 0.0, 0.5)
	match surface:
		"flat":
			return func(_p: Vector3) -> Dictionary:
				return {"y": 0.0, "stair": false, "tread_z": NAN, "grade": 0.0}
		"slope":
			return func(p: Vector3) -> Dictionary:
				return {"y": p.x * slope_vec.x + p.z * slope_vec.y, "stair": false, "tread_z": NAN, "grade": 0.0}
		"stone_down":
			return func(p: Vector3) -> Dictionary:
				var in_cell := p.x >= 0.0 and p.x < 1.0 and p.z >= 0.0 and p.z < 1.0
				return {
					"y": StairView.stand_height("down", stair_origin, p) if in_cell else 0.0,
					"stair": in_cell, "tread_z": NAN, "grade": 0.0,
				}
		"stone_up":
			return func(p: Vector3) -> Dictionary:
				var in_cell := p.x >= 0.0 and p.x < 1.0 and p.z >= 0.0 and p.z < 1.0
				return {
					"y": StairView.stand_height("up", stair_origin, p) if in_cell else 0.0,
					"stair": in_cell, "tread_z": NAN, "grade": 0.0,
				}
		"cave_mouth":
			return func(p: Vector3) -> Dictionary:
				return CaveMouth.foot_info(cell, p, 0, corners, STEP)
		_:
			return func(p: Vector3) -> Dictionary:
				return CaveStair.foot_info(stair_origin, p)


## Over slopes, one-cell stone stairs and cave steps, up and down, upright and crouched, at
## 30/60/144 Hz, starting, stopping and turning: camera ground height changes continuously at a
## rate bounded by the body's speed and never jumps when stopping on treads, and is that of the body
## wherever there are none.
func _camera_ground_height_is_continuous_on_slopes_and_stairs() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 291601
	var rates: Array[float] = [30.0, 60.0, 144.0]
	var worst_halt_jump := 0.0
	var worst_halt_info := ""
	var worst_apart := 0.0
	var worst_apart_info := ""
	var worst_rate_excess := 0.0
	var worst_rate_info := ""
	var cases := 0
	for surface: String in ["flat", "slope", "stone_down", "stone_up", "cave_mouth"]:
		for low: bool in [false, true]:
			for hz: float in rates:
				cases += 1
				var dt := 1.0 / hz
				var slope_vec := Vector2(rng.randf_range(-0.26, 0.26), rng.randf_range(0.18, 0.30) * (1.0 if cases % 2 == 0 else -1.0))
				var query := _surface_query(surface, slope_vec)
				var is_stair := surface in ["stone_down", "stone_up", "cave_mouth"]
				var fig: Node3D = Figure.new()
				fig.auto_advance = false
				fig.crouched = low
				fig.foot_ground = query
				root.add_child(fig)
				var start_pos := Vector3(0.5, 0.0, 0.84 if surface in ["stone_down", "stone_up"] else 0.96) if is_stair else Vector3.ZERO
				start_pos.y = float(query.call(start_pos).y)
				var heading := PI if is_stair else rng.randf_range(-PI, PI)
				fig.teleport(start_pos, heading)
				for _i in int(0.25 * hz):
					fig.advance(dt)
				var pos := start_pos
				var prev_cam_y: float = fig.smooth_ground_y()
				var speed := 0.48 if low else (1.2 if cases % 2 == 0 else 2.4)
				var walk_frames := int(1.1 * hz)
				var turn_frames := int(0.45 * hz)
				var halt_frames := int(0.65 * hz)
				var total := (walk_frames + turn_frames + halt_frames) * 2
				var was_moving := false
				var z_min := 0.16 if surface in ["stone_down", "stone_up"] else 0.14
				var z_max := 0.84 if surface in ["stone_down", "stone_up"] else 0.96
				for f in total:
					var half := f % (walk_frames + turn_frames + halt_frames)
					var rev := f >= (walk_frames + turn_frames + halt_frames)
					var moving := half < walk_frames + turn_frames
					var turning := half >= walk_frames and half < walk_frames + turn_frames
					if turning:
						heading = wrapf(heading + (2.5 if not rev else -2.5) * dt, -PI, PI)
					if moving:
						if is_stair:
							var dir_z := -1.0 if not rev else 1.0
							var next_z := pos.z + dir_z * speed * dt
							if next_z < z_min or next_z > z_max:
								heading = wrapf(heading + PI, -PI, PI)
								next_z = clampf(next_z, z_min, z_max)
							else:
								heading = PI if dir_z < 0.0 else 0.0
							pos.z = next_z
						else:
							pos.x += sin(heading) * speed * dt
							pos.z += cos(heading) * speed * dt
						pos.y = float(query.call(pos).y)
					fig.off = 0.0 if not turning else 0.4
					fig.place(pos, heading, moving)
					fig.advance(dt)
					var cam_y: float = fig.smooth_ground_y()
					var dy := absf(cam_y - prev_cam_y)
					if surface != "cave_mouth":
						if absf(cam_y - pos.y) > worst_apart:
							worst_apart = absf(cam_y - pos.y)
							worst_apart_info = "%s low=%s %dHz f=%d pos_y=%.3f cam_y=%.3f" % [surface, low, int(hz), f, pos.y, cam_y]
						prev_cam_y = cam_y
						continue
					var max_step: float = maxf(speed * 1.30, 0.35) * dt + 0.0025
					if dy > max_step and dy - max_step > worst_rate_excess:
						worst_rate_excess = dy - max_step
						worst_rate_info = "%s low=%s %dHz f=%d moving=%s dy=%.4f max=%.4f pos_y=%.3f cam_y=%.3f" % [
							surface, low, int(hz), f, moving, dy, max_step, pos.y, cam_y]
					if was_moving and not moving:
						var halt_limit := maxf(speed * 1.30, 0.35) * dt + 0.0025
						if dy > halt_limit and dy > worst_halt_jump:
							worst_halt_jump = dy
							worst_halt_info = "%s low=%s %dHz f=%d v=%.2f dy=%.4f (limit=%.4f) pos_y=%.3f prev=%.3f cam=%.3f" % [
								surface, low, int(hz), f, speed, dy, halt_limit, pos.y, prev_cam_y, cam_y]
					if half == walk_frames + turn_frames + halt_frames - 1:
						var settled := absf(cam_y - pos.y)
						if settled > 0.004:
							fig.free()
							return "%s low=%s %dHz did not return to body height after halt: off by %.4f m" % [
								surface, low, int(hz), settled]
					prev_cam_y = cam_y
					was_moving = moving
				fig.free()
	print("  camera ground continuity (%d cases): halt_jump=%.4f m (%s), off the body where no treads are=%.4f m (%s), rate_excess=%.4f m (%s)" % [
		cases, worst_halt_jump, worst_halt_info, worst_apart, worst_apart_info, worst_rate_excess, worst_rate_info])
	if worst_halt_jump > 0.0:
		return "camera height jumped on halt: %s" % worst_halt_info
	if worst_apart > 0.0:
		return "camera height is %.4f m off the body where no treads are (%s)" % [worst_apart, worst_apart_info]
	if worst_rate_excess > 0.0:
		return "camera height exceeded speed bound (%s)" % worst_rate_info
	return ""


func _tiled_surface_query(surface: String, slope_vec: Vector2) -> Callable:
	var cell := Vector2i(0, 0)
	var corners := Vector4i(2, 2, 2, 2)
	var stair_origin := Vector3(0.5, 0.0, 0.5)
	match surface:
		"flat":
			return func(_p: Vector3) -> Dictionary:
				return {"y": 0.0, "stair": false, "tread_z": NAN, "grade": 0.0}
		"slope":
			return func(p: Vector3) -> Dictionary:
				return {"y": p.x * slope_vec.x + p.z * slope_vec.y, "stair": false, "tread_z": NAN, "grade": 0.0}
		"stone_down", "stone_up":
			var kind := "down" if surface == "stone_down" else "up"
			var z_hi := 0.84
			var z_lo := 0.16
			var span := z_hi - z_lo
			var y_hi := StairView.stand_height(kind, stair_origin, Vector3(0.5, 0.0, z_hi))
			var y_lo := StairView.stand_height(kind, stair_origin, Vector3(0.5, 0.0, z_lo))
			var step_dy := y_lo - y_hi
			return func(p: Vector3) -> Dictionary:
				var rel := z_hi - p.z
				var tile := floori(rel / span)
				var probe_z := z_hi - (rel - tile * span)
				var y := StairView.stand_height(kind, stair_origin, Vector3(0.5, 0.0, probe_z)) + tile * step_dy
				return {"y": y, "stair": true, "tread_z": NAN, "grade": 0.0}
		"cave_mouth":
			var z_hi := CaveMouth.TREAD_START - CaveMouth.TREAD_DEPTH
			var span := 4.0 * CaveMouth.TREAD_DEPTH
			var y1 := float(CaveMouth.foot_info(cell, Vector3(0.5, 0.0, z_hi - 0.01), 0, corners, STEP).y)
			var y4 := float(CaveMouth.foot_info(cell, Vector3(0.5, 0.0, z_hi - span + 0.01), 0, corners, STEP).y)
			var tile_drop := (y1 - y4) * (4.0 / 3.0)
			return func(p: Vector3) -> Dictionary:
				var rel := z_hi - p.z
				var tile := floori(rel / span)
				var probe_z := z_hi - (rel - tile * span)
				var info := CaveMouth.foot_info(cell, Vector3(p.x, 0.0, probe_z), 0, corners, STEP)
				info.y = float(info.y) - tile * tile_drop
				if is_finite(float(info.tread_z)):
					info.tread_z = float(info.tread_z) - tile * span
				return info
		_:
			var z_hi := stair_origin.z + CaveStair.TOP_FRONT_Z
			var span := float(CaveStair.TREADS) * CaveStair.TREAD_DEPTH
			var tile_drop := float(CaveStair.TREADS) * CaveStair.RISER
			return func(p: Vector3) -> Dictionary:
				var rel := z_hi - p.z
				var tile := floori(rel / span)
				var probe_z := clampf(z_hi - (rel - tile * span), z_hi - span + 0.0005, z_hi - 0.0005)
				var info := CaveStair.foot_info(stair_origin, Vector3(p.x, 0.0, probe_z))
				info.y = float(info.y) - tile * tile_drop
				if is_finite(float(info.tread_z)):
					info.tread_z = float(info.tread_z) - tile * span
				return info


## Footfalls alternate L/R and match an independent stride expectation (distance / body step
## length, never counting internal gait transitions) across flat ground, slopes, ordinary one-cell
## stone stairs and tread-guided cave steps, upright and crouched, at 30/60/144 Hz, for people
## and for two- and four-legged creatures.
func _footfalls_alternate_and_match_steps_across_surfaces_and_bodies() -> String:
	# Verify LandView.foot_info separates ordinary one-cell entrances (tread_z = NAN) from
	# tread-guided cave mouths (tread_z finite).
	var check_cells := World.meadow(Vector2i(18, 18))
	var ord_cell := Vector2i(8, 9)
	var cave_cell := Vector2i(10, 9)
	check_cells[ord_cell].feature = "entrance"
	check_cells[cave_cell].feature = "cave_mouth"
	var check_drive := Driver.new(self, World.new(check_cells, Vector2(9.5, 10.5)))
	check_drive.frame(0.0)
	var ord_info: Dictionary = check_drive.view.land.foot_info(Vector3(ord_cell.x + 0.5, 0.0, ord_cell.y + 0.5))
	var cave_info: Dictionary = check_drive.view.land.foot_info(Vector3(cave_cell.x + 0.5, 0.0, cave_cell.y + 0.5))
	await check_drive.dispose()
	if not bool(ord_info.stair) or is_finite(float(ord_info.tread_z)):
		return "ordinary entrance foot_info must report stair=true and tread_z=NAN, got %s" % [ord_info]
	if not bool(cave_info.stair) or not is_finite(float(cave_info.tread_z)):
		return "cave_mouth foot_info must report stair=true and finite tread_z, got %s" % [cave_info]

	var rates: Array[float] = [30.0, 60.0, 144.0]
	var people_cases := 0
	var people_steps := 0
	var flat_counts := {}
	for surface: String in ["flat", "slope_up", "slope_down", "stone_down", "stone_up", "cave_mouth", "cave_up"]:
		var slope_vec := Vector2(0.08, 0.28) if surface == "slope_up" else Vector2(-0.08, -0.28)
		var q_name := "slope" if surface.begins_with("slope") else surface
		var query := _tiled_surface_query(q_name, slope_vec)
		var is_stair := surface in ["stone_down", "stone_up", "cave_mouth", "cave_up"]
		var has_treads := surface in ["cave_mouth", "cave_up"]
		for low: bool in [false, true]:
			var paces: Array = [0.24, 0.48] if low else [0.75, 1.2, 1.5, 2.4]
			var walk_s := 4.0 if low else 3.6
			for pace: float in paces:
				for hz: float in rates:
					people_cases += 1
					var dt := 1.0 / hz
					var fig: Node3D = Figure.new()
					fig.auto_advance = false
					fig.crouched = low
					fig.foot_ground = query
					root.add_child(fig)
					var dir_z := -1.0 if is_stair else 1.0
					var start_z := 0.70 if surface == "cave_mouth" else (0.72 if surface == "cave_up" else 0.80)
					var pos := Vector3(0.5, 0.0, start_z) if is_stair else Vector3.ZERO
					pos.y = float(query.call(pos).y)
					var heading := PI if dir_z < 0.0 else 0.0
					fig.teleport(pos, heading)
					for _i in int(0.25 * hz):
						fig.advance(dt)
					var heard: Array[Dictionary] = []
					var now := [0.0]
					fig.footstep.connect(func(foot: StringName) -> void:
						heard.append({"foot": foot, "at": now[0]}))
					var start_pos := pos
					var walk_frames := int(walk_s * hz)
					var halt_frames := int(0.6 * hz)
					for f in walk_frames + halt_frames:
						now[0] = f * dt
						var moving := f < walk_frames
						if moving:
							pos.z += dir_z * pace * dt
							pos.y = float(query.call(pos).y)
						fig.off = 0.0
						fig.place(pos, heading, moving)
						fig.advance(dt)
						if f == walk_frames - 1:
							var during := heard.duplicate()
							# Low it stands on the toes of one foot. Off treads that one is heard to come down first.
							if low and not has_treads and not during.is_empty() and during[0].at < 0.1:
								during.pop_front()
							var travelled := absf(pos.z - start_pos.z)
							if during.size() < 3:
								fig.free()
								return "person %s low=%s v=%.2f %dHz: too few footsteps (%d over %.2fm)" % [
									surface, low, pace, int(hz), during.size(), travelled]
							for k in range(1, during.size()):
								if during[k].foot == during[k - 1].foot:
									fig.free()
									return "person %s low=%s v=%.2f %dHz: same-foot double %s at %.3fs and %.3fs (gap %.0fms, %d steps)" % [
										surface, low, pace, int(hz), during[k].foot, during[k - 1].at, during[k].at,
										(during[k].at - during[k - 1].at) * 1000.0, during.size()]
								if k >= 2 and during[k].at - during[k - 2].at < 0.09:
									fig.free()
									return "person %s low=%s v=%.2f %dHz: same-foot rapid double %.0fms apart (%s)" % [
										surface, low, pace, int(hz), (during[k].at - during[k - 2].at) * 1000.0,
										during[k].foot]
							var count := during.size()
							var min_rate := 0.0 if low else Gait.SLOWEST
							if has_treads:
								var tread_depth := CaveMouth.TREAD_DEPTH if surface == "cave_mouth" else CaveStair.TREAD_DEPTH
								var lo_steps := maxf(travelled / (tread_depth * 1.45), min_rate * walk_s) - 2.0
								var hi_steps := maxf(travelled / (tread_depth * 0.65), min_rate * walk_s) + 3.0
								if float(count) < lo_steps or float(count) > hi_steps:
									fig.free()
									return "person %s low=%s v=%.2f %dHz: %d footsteps over %.2fm outside tread range [%.1f, %.1f]" % [
										surface, low, pace, int(hz), count, travelled, lo_steps, hi_steps]
							else:
								var body_step := Crouch.step_length(pace) if low else Gait.step_length(pace)
								var expected := maxf(travelled / body_step, min_rate * walk_s)
								var tol := maxf(2.0, expected * 0.20)
								if absf(float(count) - expected) > tol:
									fig.free()
									return "person %s low=%s v=%.2f %dHz: %d footsteps over %.2fm vs independent expected %.1f (tol %.1f)" % [
										surface, low, pace, int(hz), count, travelled, expected, tol]
								var key := "%s:%.2f:%d" % [low, pace, int(hz)]
								if surface == "flat":
									flat_counts[key] = count
								elif surface in ["stone_down", "stone_up"]:
									var base_count: int = flat_counts[key]
									var base_tol := maxi(2, roundi(float(base_count) * 0.20))
									if abs(count - base_count) > base_tol:
										fig.free()
										return "person %s low=%s v=%.2f %dHz: %d footsteps diverges from flat baseline %d (tol %d)" % [
											surface, low, pace, int(hz), count, base_count, base_tol]
							people_steps += count
					var after_settle := heard.filter(func(e: Dictionary) -> bool: return e.at > walk_s + 0.36)
					fig.free()
					if not after_settle.is_empty():
						return "person %s low=%s v=%.2f %dHz: phantom footsteps after settle: %s" % [
							surface, low, pace, int(hz), after_settle]

	# End-to-end Explore + LandView + ProtagonistFigure check: walking straight across real
	# ordinary "entrance" cells must match flat meadow footsteps (never doubling cadence) for both
	# standing and crouched walks at 30/60/144 Hz.
	var e2e_cases := 0
	var e2e_cells := World.meadow(Vector2i(18, 22))
	for y in range(4, 15):
		e2e_cells[Vector2i(10, y)].feature = "entrance"
	var e2e_world := World.new(e2e_cells, Vector2(6.5, 14.5))
	var e2e_drive := Driver.new(self, e2e_world)
	e2e_drive.frame(0.0)
	var e2e_heard: Array[Dictionary] = []
	var e2e_now := [0.0]
	var e2e_recording := [false]
	e2e_drive.view.player.footstep.connect(func(foot: StringName) -> void:
		if e2e_recording[0]:
			e2e_heard.append({"foot": foot, "at": e2e_now[0]}))
	for low: bool in [false, true]:
		var move_scale := 0.20 if low else 1.0
		var walk_s := 5.0 if low else 3.2
		for hz: float in rates:
			var dt := 1.0 / hz
			var counts := {}
			for lane: String in ["flat", "entrance"]:
				e2e_cases += 1
				var lane_x := 6.5 if lane == "flat" else 10.5
				var start_xz := Vector2(lane_x, 14.5)
				e2e_recording[0] = false
				e2e_drive.view.port.set_move(Vector2.ZERO)
				e2e_drive.view.port.set_crouched(low)
				e2e_world.warp(start_xz)
				var start_3d := Vector3(start_xz.x, 0.0, start_xz.y)
				start_3d = e2e_drive.view.land.on_ground(start_3d, start_3d)
				e2e_drive.view.player.teleport(start_3d, PI)
				for _i in int(0.45 * hz):
					e2e_drive.frame(dt)
				e2e_heard.clear()
				e2e_recording[0] = true
				var walk_frames := int(walk_s * hz)
				for f in walk_frames:
					e2e_now[0] = f * dt
					e2e_drive.view.port.set_move(Vector2(0.0, -move_scale))
					e2e_drive.frame(dt)
				e2e_recording[0] = false
				e2e_drive.view.port.set_move(Vector2.ZERO)
				var travelled: float = start_xz.y - float(e2e_drive.view.player.position.z)
				for k in range(1, e2e_heard.size()):
					if e2e_heard[k].foot == e2e_heard[k - 1].foot:
						await e2e_drive.dispose()
						return "e2e %s low=%s %dHz: same-foot double %s" % [lane, low, int(hz), e2e_heard[k].foot]
				var pace := 2.4 * move_scale
				var body_step := Crouch.step_length(pace) if low else Gait.step_length(pace)
				var expected := maxf(travelled / body_step, (0.0 if low else Gait.SLOWEST) * walk_s)
				var exp_tol := maxf(2.0, expected * 0.22)
				if absf(float(e2e_heard.size()) - expected) > exp_tol:
					await e2e_drive.dispose()
					return "e2e %s low=%s %dHz: %d footsteps over %.2fm vs expected %.1f (tol %.1f)" % [
						lane, low, int(hz), e2e_heard.size(), travelled, expected, exp_tol]
				counts[lane] = e2e_heard.size()
			var base: int = counts["flat"]
			var tol := maxi(2, roundi(float(base) * 0.20))
			if abs(int(counts["entrance"]) - base) > tol:
				await e2e_drive.dispose()
				return "e2e entrance low=%s %dHz: %d footsteps vs flat %d (tol %d)" % [
					low, int(hz), counts["entrance"], base, tol]
	await e2e_drive.dispose()
	# Two-legged and four-legged creatures across flat, slopes, one-cell stairs and cave steps.
	var creature_kinds: Array[String] = ["lizard_lancer", "frost_golem", "shadow_hound", "chest_mimic"]
	var creature_cases := 0
	for kind: String in creature_kinds:
		var row_spec: Dictionary = Creature.Bodies.ROWS[kind]
		var is_many := bool(row_spec.get("gait", false))
		var max_cad := float(row_spec.get("max_cadence_hz", 0.0))
		for surface: String in ["flat", "slope", "stone_down", "cave_mouth"]:
			var query := _surface_query(surface, Vector2(0.08, 0.25))
			var is_stair := surface in ["stone_down", "cave_mouth"]
			for pace: float in [0.48, 1.2]:
				var eff_stride := float(row_spec.move_stride_m)
				if row_spec.has("run") and pace >= float(row_spec.run.at.y):
					eff_stride = float(row_spec.run.stride_m)
				for hz: float in rates:
					creature_cases += 1
					var dt := 1.0 / hz
					var body := Creature.new(kind, creature_cases)
					root.add_child(body)
					var sk: Skeleton3D = body.skeleton
					var weight: RefCounted = body._weight
					var leg_count: int = row_spec.planted.size() if is_many else weight._legs.size()
					var pos := Vector3(0.5, 0.0, 0.0)
					var heading := 0.0
					var lifted := []
					lifted.resize(leg_count)
					lifted.fill(false)
					var last_down := []
					last_down.resize(leg_count)
					last_down.fill(-1.0)
					var leg_counts := []
					leg_counts.resize(leg_count)
					leg_counts.fill(0)
					var seq: Array[int] = []
					var travelled := 0.0
					var walk_s := 2.4
					for f in int(walk_s * hz):
						var clock := f * dt
						var step_d := pace * dt
						travelled += step_d
						pos.z += step_d
						if is_stair:
							var probe := Vector3(0.5, 0.0, 0.16 + fposmod(pos.z, 0.68))
							pos.y = float(query.call(probe).y)
						else:
							pos.y = float(query.call(pos).y)
						var row := {
							"kind": kind, "phase": "move", "heading": heading,
							"position": Vector2(pos.x, pos.z),
							"velocity": Vector2(sin(heading), cos(heading)) * pace,
							"visible": true,
						}
						body.present(pos, row, fposmod(clock, 1.0), 1.0, clock, {}, null, pos + Vector3(0, 0, 2.0), heading)
						if is_many:
							if body._gait == null or body._gait._through.size() != leg_count:
								continue
							for i in leg_count:
								var th: float = body._gait._through[i]
								if th < 0.85:
									lifted[i] = true
								elif lifted[i] and th >= 0.99:
									lifted[i] = false
									if last_down[i] >= 0.0 and clock - last_down[i] < 0.08:
										body.free()
										return "%s %s v=%.2f %dHz leg %d doubled at %.3fs" % [kind, surface, pace, int(hz), i, clock]
									last_down[i] = clock
									leg_counts[i] += 1
									seq.append(i)
						else:
							for i in leg_count:
								var corners: Dictionary = weight._foot_corners(i)
								var low_y := INF
								for bone: int in corners:
									for c: Vector3 in corners[bone]:
										low_y = minf(low_y, (sk.global_transform * sk.get_bone_global_pose(bone) * c).y - pos.y)
								if low_y > 0.012:
									lifted[i] = true
								elif lifted[i] and low_y <= 0.006:
									lifted[i] = false
									if last_down[i] >= 0.0 and clock - last_down[i] < 0.08:
										body.free()
										return "%s %s v=%.2f %dHz leg %d doubled at %.3fs" % [kind, surface, pace, int(hz), i, clock]
									last_down[i] = clock
									leg_counts[i] += 1
									seq.append(i)
					body.free()
					if leg_count == 2:
						for k in range(1, seq.size()):
							if seq[k] == seq[k - 1]:
								return "%s %s v=%.2f %dHz did not alternate L/R: %s" % [kind, surface, pace, int(hz), seq]
						var cycles_per_s := pace / eff_stride
						if max_cad > 0.0:
							cycles_per_s = minf(cycles_per_s, max_cad)
						var expected_two := cycles_per_s * walk_s * 2.0
						if absf(float(seq.size()) - expected_two) > maxf(2.0, expected_two * 0.25):
							return "%s %s v=%.2f %dHz: %d footfalls vs expected ~%.1f" % [kind, surface, pace, int(hz), seq.size(), expected_two]
					else:
						for i in leg_count:
							if leg_counts[i] == 0:
								return "%s %s v=%.2f %dHz leg %d never landed" % [kind, surface, pace, int(hz), i]
						if maxi(leg_counts.max() - leg_counts.min(), 0) > 2:
							return "%s %s v=%.2f %dHz uneven four-legged counts: %s" % [kind, surface, pace, int(hz), leg_counts]
	print("  footfall alternation & step match: %d straight + %d e2e people cases (%d steps), %d creature cases" % [
		people_cases, e2e_cases, people_steps, creature_cases])
	return ""


## Over all 4 directions and walking speeds [0.6, 1.2, 2.4] m/s: blend tracks depth, never runs
## through faster than ~0.5 s at full key speed, finishes once past the steps, holds steady when
## standing still mid-step, freezes on pause, and reverses seamlessly mid-blend.
func _cave_blend_pacing_and_modes() -> String:
	var blend := CaveBlend.new()
	var dirs: Array[Vector2] = [Vector2(0, -1), Vector2(0, 1), Vector2(1, 0), Vector2(-1, 0)]
	for dir: Vector2 in dirs:
		for speed: float in [0.6, 1.2, 2.4]:
			var start := Vector3(10.5, 0.2, 10.5)
			blend.begin(null, [], {}, Vector3.ZERO, Vector2i(10, 10), dir, start)
			var pos := start
			var elapsed := 0.0
			var prev_a := blend.alpha
			while blend.active and elapsed < 4.0:
				pos += Vector3(dir.x, 0.0, dir.y) * (speed * DT)
				elapsed += DT
				blend.update(pos, null, DT)
				if blend.alpha > prev_a + 0.001:
					return "dir=%s speed=%.1f alpha rose %.3f -> %.3f" % [dir, speed, prev_a, blend.alpha]
				prev_a = blend.alpha
			if blend.active:
				return "dir=%s speed=%.1f blend never finished after %.2f s" % [dir, speed, elapsed]
			if elapsed < 0.49:
				return "dir=%s speed=%.1f blend finished too fast: %.3f s" % [dir, speed, elapsed]
			if speed >= 2.0 and elapsed > 0.70:
				return "dir=%s speed=%.1f blend dragged after passing steps: %.3f s" % [dir, speed, elapsed]
	# Standing still halfway down holds steady without finishing or drifting.
	var start := Vector3(10.5, 0.2, 10.5)
	blend.begin(null, [], {}, Vector3.ZERO, Vector2i(10, 10), Vector2(0, -1), start)
	var mid := start + Vector3(0.0, 0.0, -CaveBlend.STEP_SPAN * 0.5)
	for _i in 30:
		blend.update(mid, null, DT)
	var held := blend.alpha
	if not blend.active or held < 0.35 or held > 0.65:
		return "mid-step hold landed at unexpected alpha=%.3f active=%s" % [held, blend.active]
	for _i in 30:
		blend.update(mid, null, DT)
	if absf(blend.alpha - held) > 0.001:
		return "standing still mid-step drifted %.3f -> %.3f" % [held, blend.alpha]
	# Pausing (delta = 0) freezes opacity even if probed further along.
	blend.update(start + Vector3(0.0, 0.0, -2.0), null, 0.0)
	if absf(blend.alpha - held) > 0.001:
		return "paused blend moved %.3f -> %.3f" % [held, blend.alpha]
	# Reversing mid-blend continues cleanly from (1 - prev_alpha).
	var rev_start := 1.0 - held
	blend.begin(null, [], {}, Vector3.ZERO, Vector2i(10, 10), Vector2(0, 1), mid, rev_start)
	if absf(blend.alpha - rev_start) > 0.002:
		return "reversed blend jumped: got %.3f expected %.3f" % [blend.alpha, rev_start]
	blend.end()
	return ""


## Across noon, evening, night, dawn and dusk: blended_look keeps each floor's sun direction fixed
## (no shadow swing), avoids black dips or bright flashes, and CaveStair.update_light stays bounded.
func _daylight_blend_across_hours() -> String:
	var stair := CaveStair.create(Vector3.ZERO, CaveStair.WALL_WEST | CaveStair.WALL_EAST | CaveStair.WALL_SOUTH)
	var spot := stair.get_node("DaylightSpot") as SpotLight3D
	for hour: int in [0, 5, 8, 12, 17, 18, 19, 23]:
		var minute := hour * 60
		var out_look := Daylight.look(minute, false)
		var in_look := Daylight.look(minute, true)
		CaveStair.update_light(stair, out_look, 1.0)
		if spot.light_energy > 0.66 or spot.light_energy < 0.0:
			stair.free()
			return "hour %d DaylightSpot energy out of range: %.3f" % [hour, spot.light_energy]
		if hour in [0, 23] and spot.light_energy > 0.22:
			stair.free()
			return "night hour %d DaylightSpot too bright: %.3f" % [hour, spot.light_energy]
		for under: bool in [false, true]:
			var prev_exp := -1.0
			for step in 11:
				var t := step * 0.1
				var mix_look := Daylight.blended_look(minute, under, t)
				var expected_from: Array = in_look.from if under else out_look.from
				if mix_look.from != expected_from:
					stair.free()
					return "hour %d under=%s t=%.1f swung sun angle: %s vs %s" % [hour, under, t, mix_look.from, expected_from]
				var exp_max := maxf(float(out_look.exposure), float(in_look.exposure)) + 0.01
				var exp_min := minf(float(out_look.exposure), float(in_look.exposure)) - 0.01
				if mix_look.exposure < exp_min or mix_look.exposure > exp_max:
					stair.free()
					return "hour %d under=%s t=%.1f exposure %.3f outside [%.3f, %.3f]" % [
						hour, under, t, mix_look.exposure, exp_min, exp_max]
				if prev_exp >= 0.0 and absf(mix_look.exposure - prev_exp) > 0.08:
					stair.free()
					return "hour %d under=%s t=%.1f exposure jumped %.3f -> %.3f" % [hour, under, t, prev_exp, mix_look.exposure]
				prev_exp = mix_look.exposure
				if hour in [0, 23] and mix_look.lamp_energy < 2.0:
					stair.free()
					return "night hour %d under=%s t=%.1f lamp dipped to %.2f" % [hour, under, t, mix_look.lamp_energy]
	stair.free()
	return ""
