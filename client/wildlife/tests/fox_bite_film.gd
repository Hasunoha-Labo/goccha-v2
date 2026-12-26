extends SceneTree
## Offscreen film and 3-view step sheet generator for the fox shared-mouth bite (#265).
##
## Scenario (4.35 s real time):
##   -2.00 ..  0.00 s : Fox chases a fleeing rabbit along a deliberate, non-sliding flanking arc
##                      (+8 deg gentle widen over 0.60 s, then -48 deg smooth closing curve over
##                      0.60 s), opening its mouth wide from -0.25 s and turning neck/head smoothly
##                      inward to meet the rabbit's back 90 deg crosswise slightly from above.
##    0.00 .. +0.085s : Peak gape at contact (20 ms hold) -> jaws clamp onto rabbit chest thickness
##                      (0.148 m) while fox (6.0 kg) and rabbit (1.5 kg) couple momentum by mass.
##   +0.085.. +0.60 s : Fox brakes to a stand while lifting its head high and forward; limp rabbit
##                      hangs crosswise (head on one side, hind legs on the other) with braking sway.
##   +0.60 .. +1.30 s : Fox stands tall holding the limp rabbit clear of chest, front legs & ground.
##   +1.30 .. +2.35 s : Fox walks on (~3-4 steps at 0.85 m/s) carrying the limp rabbit crosswise.
##
## Produces into /out (mapped by tools/offscreen/run.sh):
##   --mode=steps  -> fox_bite_steps.png (8 moments x 3 views: side, top-down, front-angled)
##   --mode=near   -> near/frame_*.png (60 fps: 1.0x full sequence, then 0.25x -0.30..+0.60 s)
##   --mode=play   -> play/frame_*.png (60 fps: full sequence at gameplay distance and angle)
##   --mode=films  -> both near/ and play/ in one run
##   --mode=all    -> steps, near, and play

const Driver := preload("res://explore/tests/driver.gd")
const Daylight := preload("res://explore/daylight.gd")
const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const Blow := preload("res://wildlife/blow.gd")
const Mouth := preload("res://actor/mouth.gd")
const LimpPrey := preload("res://wildlife/tests/limp_prey.gd")
const VolumeOverlap := preload("res://wildlife/tests/volume_overlap.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")

const OUT := "/out"
const FPS := 60
const PLAY_DIST := 15.5
## Physical masses [kg] and grip [m/s^2] for coupled momentum loss and braking.
const MASS_FOX := 6.0
const MASS_RABBIT := 1.5
const GRIP_FOX := 12.0
## Adult rabbit chest thickness [m] (5 voxels on centerline, ~0.156 m; 0.148 m with slight fur give).
const RABBIT_THICKNESS := 0.148
## Bite lead in simulation ticks: 16 ticks = 0.25 s (inside fox fits_ticks [6, 20]).
const BITE_TICKS := 16
## Timeline [s]: 2.00 s approach, contact at 2.00 s, stand 2.60..3.30 s, walk on 3.30..4.35 s.
const CONTACT_T := 2.00
const STAND_END_T := 3.30
const TOTAL_T := 4.35
## Eight timestamps around contact [s] for fox_bite_steps.png.
const STEP_TIMES := [-0.30, -0.18, -0.08, 0.00, 0.10, 0.22, 0.40, 0.60]

var _mode := "steps"
var drive: Driver
var view: Node3D
var _spot := Vector3.ZERO
var _label: Label


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mode="):
			_mode = arg.get_slice("=", 1)
	RenderingServer.render_loop_enabled = false
	_open()
	RenderingServer.render_loop_enabled = true

	match _mode:
		"steps":
			await _record_steps()
		"near":
			await _record_near()
		"play":
			await _record_play()
		"films":
			await _record_near()
			await _record_play()
		"all":
			await _record_steps()
			await _record_near()
			await _record_play()
		_:
			push_error("unknown mode: %s" % _mode)
			quit(1)
			return

	await drive.dispose()
	print("GOCCHA_FOX_BITE_FILM_OK")
	quit(0)


func _open() -> void:
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	for part: Node in [view.get_node("Hud"), view.objects, view.combat]:
		part.visible = false
	view.daylight._apply(Daylight.look(Daylight.UNTIMED, false))
	view.camera.attached = false
	view.camera.near = 0.05
	_spot = _level_spot()
	var layer := CanvasLayer.new()
	view.add_child(layer)
	_label = Label.new()
	_label.add_theme_font_override("font", FONT)
	_label.add_theme_font_size_override("font_size", 32)
	_label.add_theme_color_override("font_color", Color.WHITE)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 8)
	_label.position = Vector2(20, 14)
	layer.add_child(_label)


func _level_spot() -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-24, 25, 2):
		for dx in range(-24, 25, 2):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for z in range(-4, 5):
				for x in range(-6, 5):
					var height: float = view.terrain.height(middle + Vector3(x, 0, z) * 0.7)
					low = minf(low, height if is_finite(height) else 1000.0)
					high = maxf(high, height if is_finite(height) else 2000.0)
			var crowd := 0
			for z in range(-5, 9):
				for x in range(-10, 6):
					var cell := Vector2i(floori(middle.x) + x, floori(middle.z) + z)
					crowd += int(not view.terrain.standing_in(cell).is_empty() or not view.land.standing_in(cell).is_empty())
			var off := high - low + 0.3 * crowd + 0.002 * Vector2(dx, dz).length()
			if off < least:
				least = off
				best = middle
	return _on_ground(best)


func _on_ground(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


func _look(target: Vector3, distance: float, yaw_deg: float, pitch_deg: float, up: float) -> void:
	view.camera.look = target + Vector3.UP * (up - 0.35)
	view.camera.distance = distance
	view.camera.yaw = yaw_deg
	view.camera.pitch = pitch_deg
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(target, view.player.position)


## Simulates one complete 4.35 s flanking chase -> open mouth -> crosswise contact -> clamp ->
## brake -> stand -> walk-on scenario at `sim_fps` Hz.
func _simulate_scenario(sim_fps: int, shot: String, folder: String, start_frame: int, step_targets: Dictionary, multi_view := false) -> Dictionary:
	var fox_row := Wildlife.row("fox")
	var rabbit_row := Wildlife.row("rabbit")
	var fox_node := Wildlife.body("fox")
	var rabbit_node := Wildlife.body("rabbit")
	view.add_child(fox_node)
	view.add_child(rabbit_node)

	var fox := Onward.new(fox_row, fox_node, 7)
	var prey := LimpPrey.new(rabbit_row, rabbit_node, 11, RABBIT_THICKNESS)
	var fox_boxes := VolumeOverlap.bone_boxes(fox_node, fox.bones, fox.mouth)
	var rabbit_boxes := VolumeOverlap.bone_boxes(rabbit_node, prey.bones, null)

	# Course: derived directly from the fixed gameplay camera (yaw = -45 deg), never from a previous
	# shot's camera state. Running +42 deg up-right across the meadow fits the entire 4.35 s run ->
	# catch -> brake -> stand -> walk-on inside a static 15.5 m play frame with >1 m margin on every
	# edge, and curving -40 deg right brings the bite and carry into crisp front-side view.
	var play_yaw := deg_to_rad(-45.0)
	var play_right := Vector3(cos(play_yaw), 0.0, -sin(play_yaw))
	var play_up := Vector3(-sin(play_yaw), 0.0, -cos(play_yaw))
	var chase_ang := deg_to_rad(42.0)
	var fwd := (play_right * cos(chase_ang) + play_up * sin(chase_ang)).normalized()
	var base_heading := atan2(fwd.x, fwd.z)
	var dt := 1.0 / float(sim_fps)
	var contact_frame := roundi(CONTACT_T * sim_fps)
	var bite_start_frame := contact_frame - roundi((float(BITE_TICKS) / Blow.TICKS) * sim_fps)
	var clamp_done_frame := contact_frame + ceili(Mouth.CLOSE_SEC * sim_fps)
	var stand_end_frame := roundi(STAND_END_T * sim_fps)
	var total_frames := roundi(TOTAL_T * sim_fps)
	var fox_run_speed := 5.2
	var rabbit_run_speed := 3.6

	# Pre-integrate the fox's 2-second deliberate, non-sliding flanking arc:
	# - 0.00..0.80 s: steady chase line slightly behind-left of the rabbit.
	# - 0.80..1.40 s: gentle +8 deg widen (peak ~21 deg/s) committing to the rabbit's left flank.
	# - 1.40..2.00 s: smooth -48 deg closing arc (peak ~125 deg/s) arriving at -40 deg beside the
	#   rabbit's shoulder so neck & head turn smoothly inward to 90 deg crosswise.
	var h_arr: Array[float] = [base_heading]
	var rel_p: Array[Vector3] = [Vector3.ZERO]
	var h_cur := base_heading
	var p_cur := Vector3.ZERO
	for k in range(1, contact_frame + 1):
		var t_s := float(k) * dt
		var omega := 0.0
		if t_s >= 0.80 and t_s < 1.40:
			var u := (t_s - 0.80) / 0.60
			omega = deg_to_rad(8.0) * (0.5 * PI / 0.60) * sin(PI * u)
		elif t_s >= 1.40 and t_s <= CONTACT_T:
			var u := (t_s - 1.40) / 0.60
			omega = deg_to_rad(-48.0) * (0.5 * PI / 0.60) * sin(PI * u)
		h_cur += omega * dt
		p_cur += Vector3(sin(h_cur), 0.0, cos(h_cur)) * fox_run_speed * dt
		h_arr.append(h_cur)
		rel_p.append(p_cur)

	var fox_h_contact := h_arr[contact_frame]
	var fox_fwd_c := Vector3(sin(fox_h_contact), 0.0, cos(fox_h_contact))
	var fox_right_c := Vector3(-fox_fwd_c.z, 0.0, fox_fwd_c.x)
	var fox_at_contact := _spot - fox_fwd_c * 0.28 - fox_right_c * 0.17
	var fox_shift := fox_at_contact - rel_p[contact_frame]
	var p_arr: Array[Vector3] = []
	for p: Vector3 in rel_p:
		p_arr.append(p + fox_shift)

	# Rabbit runs straight along `fwd` so its chest center lands squarely at `_spot` at contact_frame.
	var r_contact_pos := _spot - fwd * prey.grip_offset.z
	var r_start := r_contact_pos - fwd * (rabbit_run_speed * float(contact_frame) * dt)

	# Compute exact midpoint of the full 4.35 s course for a rock-steady static play camera.
	var post_heading := fox_h_contact + deg_to_rad(6.0)
	var post_dir := Vector3(sin(post_heading), 0.0, cos(post_heading))
	var fox_end_est := fox_at_contact + post_dir * 2.10
	var play_center := _on_ground(0.5 * (p_arr[0] + fox_end_est))
	# Place the hero on the upper-left meadow as a stationary human scale reference in play view,
	# well clear of the close-up chase corridor.
	view.player.position = _on_ground(play_center - play_right * 3.6 + play_up * 2.8)
	view.player.rotation.y = atan2(play_right.x - play_up.x, play_right.z - play_up.z)
	view.player.present_combat({"phase": "idle", "heading": view.player.rotation.y}, 0.0, true)

	var fox_pos := p_arr[0]
	var fox_h := base_heading
	var fox_vel := fwd * fox_run_speed
	var r_pos := r_start
	var r_vel := fwd * rabbit_run_speed
	var bite_started := false
	var latched := false
	var latch_t := -1.0
	var coupled_vel := Vector3.ZERO
	var clamp_rel_r := Vector3.ZERO
	var brake_accel := (MASS_FOX / (MASS_FOX + MASS_RABBIT)) * GRIP_FOX

	var captured := {}
	var out_frame := start_frame

	# Warm up both rigs in running gait for 0.4 s before frame 0 so legs are in clean stride.
	var warm_steps := roundi(0.4 * sim_fps)
	for w in warm_steps:
		fox_node.position = _on_ground(p_arr[0] - fwd * fox_run_speed * float(warm_steps - w) * dt)
		fox_node.rotation.y = base_heading
		fox.show(dt, fox_run_speed, base_heading, "", float(w) * dt)
		rabbit_node.position = _on_ground(r_start - fwd * rabbit_run_speed * float(warm_steps - w) * dt)
		rabbit_node.rotation.y = base_heading
		prey.show_free(dt, rabbit_run_speed, base_heading, "", float(w) * dt)

	var clock := 0.4
	var bite_heading_deg := rad_to_deg(fox_h_contact)
	var side_cam_yaw := bite_heading_deg - 106.0
	var top_cam_yaw := bite_heading_deg - 90.0
	var front_cam_yaw := bite_heading_deg + 18.0

	var worst_ov := {"depth": 0.0, "pred": "", "prey": "", "t": 0.0}
	var worst_gnd := {"depth": 0.0, "prey": "", "t": 0.0}
	var latch_jump := 0.0
	var prev_head_q := Quaternion.IDENTITY
	var has_prev_head := false
	var worst_head_dps := 0.0

	for i in total_frames + 1:
		var rel_t := float(i - contact_frame) * dt

		if i > 0:
			if i <= contact_frame:
				fox_pos = p_arr[i]
				fox_h = h_arr[i]
				fox_vel = Vector3(sin(fox_h), 0.0, cos(fox_h)) * fox_run_speed
				r_pos += r_vel * dt
			elif i <= clamp_done_frame:
				if coupled_vel == Vector3.ZERO:
					coupled_vel = (MASS_FOX * fox_vel + MASS_RABBIT * r_vel) / (MASS_FOX + MASS_RABBIT)
					clamp_rel_r = r_pos - fox_pos
				var u := clampf(float(i - contact_frame) / maxf(1.0, float(clamp_done_frame - contact_frame)), 0.0, 1.0)
				fox_vel = (fox_fwd_c * fox_run_speed).lerp(coupled_vel, u)
				fox_h = atan2(fox_vel.x, fox_vel.z)
				fox_pos += fox_vel * dt
				r_vel = r_vel.lerp(coupled_vel, u)
				var dh := fox_h - fox_h_contact
				r_pos = fox_pos + clamp_rel_r.rotated(Vector3.UP, dh)
			elif i <= stand_end_frame:
				fox_vel = fox_vel.move_toward(Vector3.ZERO, brake_accel * dt)
				fox_pos += fox_vel * dt
			else:
				# Walk on 2-3 steps carrying the limp crosswise rabbit at 0.85 m/s.
				var walk_dir := Vector3(sin(fox_h), 0.0, cos(fox_h))
				fox_vel = fox_vel.move_toward(walk_dir * 0.85, 3.2 * dt)
				fox_pos += fox_vel * dt

		clock += dt
		var f_ground := _on_ground(fox_pos)
		fox_node.position = f_ground
		fox_node.rotation.y = fox_h

		if not latched:
			var r_ground := _on_ground(r_pos)
			rabbit_node.position = r_ground
			rabbit_node.rotation.y = base_heading
			prey.show_free(dt, r_vel.length(), base_heading, "", clock)

		var prey_center := prey.grip_world()
		var prey_ground_y: float = view.terrain.height(prey_center)
		var slope_rad := atan2(prey_ground_y - f_ground.y, maxf(0.15, Vector2(prey_center.x - f_ground.x, prey_center.z - f_ground.z).length()))

		if not bite_started and i >= bite_start_frame:
			bite_started = true
			fox.bite(BITE_TICKS, {
				"point": prey_center,
				"axis": fwd,
				"length": 0.44,
				"width": 0.125,
				"thickness": RABBIT_THICKNESS,
				"hit": true,
				"ground_y": prey_ground_y,
				"slope_rad": slope_rad,
			})
		elif bite_started and not latched:
			fox.aim_bite(prey_center, RABBIT_THICKNESS, prey_ground_y, slope_rad, fwd, 0.44, 0.125)

		fox.show(dt, fox_vel.length(), fox_h, "", clock)
		if not latched:
			var snout_world := fox.bones.global_transform * (fox.bones.get_bone_global_pose(fox.mouth.parent_idx) * (fox.mouth.hinge + fox.mouth.upper))
			prey.deflect_ears(dt, snout_world, fox_node.global_position)

		if not latched and fox.is_holding():
			latched = true
			latch_t = 0.0
			var before_g := prey.grip_world()
			prey.catch_in(fox.hold_transform(), fox_vel)
			latch_jump = before_g.distance_to(prey.grip_world())
		elif latched:
			latch_t += dt
			prey.show_held(dt, fox.hold_transform(), fox_vel)

		# Track physics diagnostics across the bite, stand, and walk-on.
		var head_q := (fox.bones.global_transform.basis.get_rotation_quaternion() * fox.bones.get_bone_global_pose(fox.mouth.parent_idx).basis.get_rotation_quaternion()).normalized()
		if has_prev_head and i >= bite_start_frame and i <= stand_end_frame:
			worst_head_dps = maxf(worst_head_dps, rad_to_deg(head_q.angle_to(prev_head_q)) / dt)
		prev_head_q = head_q
		has_prev_head = true
		if i >= bite_start_frame and (i <= clamp_done_frame + roundi(0.30 * sim_fps) or i % maxi(1, sim_fps / 15) == 0):
			var pred_obbs := VolumeOverlap.world_obbs(fox.bones, fox_boxes)
			var prey_obbs := VolumeOverlap.world_obbs(prey.bones, rabbit_boxes)
			var ov := VolumeOverlap.max_overlap(VolumeOverlap.outside_jaws(pred_obbs), prey_obbs)
			if float(ov.depth) > float(worst_ov.depth):
				worst_ov = {"depth": ov.depth, "pred": ov.pred, "prey": ov.prey, "t": rel_t}
			if latched and i >= clamp_done_frame + roundi(0.12 * sim_fps):
				var gp := VolumeOverlap.ground_penetration(prey_obbs, func(p: Vector3) -> float: return view.terrain.height(p))
				if float(gp.depth) > float(worst_gnd.depth):
					worst_gnd = {"depth": gp.depth, "prey": gp.prey, "t": rel_t}

		# Zero-lag camera tracking that keeps BOTH animals inside the 26-deg FOV from t = -2.00 s
		# onward and stops dead the instant the fox stands (preventing apparent foot slide).
		var fox_dir_now := Vector3(sin(fox_h), 0.0, cos(fox_h))
		var latch_blend := 0.0 if not latched else smoothstep(0.0, 1.0, clampf(latch_t / Onward.HOLD_RAISE_SEC, 0.0, 1.0))
		var r_live := rabbit_node.position if latched else r_pos
		var aim_free := _on_ground(fox_pos.lerp(r_live, 0.45))
		var aim_held := Vector3(fox_pos.x, f_ground.y, fox_pos.z) + fox_dir_now * 0.14
		var cam_aim := aim_free.lerp(aim_held, latch_blend)
		var sep := Vector2(r_live.x - fox_pos.x, r_live.z - fox_pos.z).length()
		var dist_free := maxf(1.80, (sep + 0.95) * 1.50)
		var cam_dist := lerpf(dist_free, 1.88, latch_blend)

		var want_step_key := -1
		for k: int in step_targets:
			if i == int(step_targets[k]):
				want_step_key = k
				break

		var save_video := folder != "" and (shot != "near_slow" or (rel_t >= -0.30 - 1e-4 and rel_t <= 0.60 + 1e-4))
		if want_step_key >= 0 or save_video:
			if want_step_key >= 0 and multi_view:
				var st: float = STEP_TIMES[want_step_key]
				var tag := " (contact)" if absf(st) < 0.005 else (" (clamped)" if absf(st - 0.10) < 0.01 else "")
				var views := [
					["side", side_cam_yaw, 17.0, cam_dist, 0.23],
					["top", top_cam_yaw, 82.0, cam_dist * 1.08, 0.16],
					["front", front_cam_yaw, 20.0, cam_dist * 0.95, 0.22],
				]
				var row_imgs: Array[Image] = []
				for v: Array in views:
					_label.text = "%+.2f s%s | %s" % [st, tag, v[0]]
					_look(cam_aim, float(v[3]), float(v[1]), float(v[2]), float(v[4]))
					await RenderingServer.frame_post_draw
					row_imgs.append(root.get_texture().get_image())
				captured[want_step_key] = row_imgs
				var gaps := fox.mouth.tooth_surface_gaps(fox.bones, prey.grip_world(), RABBIT_THICKNESS * 0.5)
				var pred_obbs := VolumeOverlap.world_obbs(fox.bones, fox_boxes)
				var prey_obbs := VolumeOverlap.world_obbs(prey.bones, rabbit_boxes)
				var ov := VolumeOverlap.max_overlap(pred_obbs, prey_obbs)
				var gp := VolumeOverlap.ground_penetration(prey_obbs, func(p: Vector3) -> float: return view.terrain.height(p))
				print("step[%d] t=%+.2fs jaw=%.1fdeg gaps=(%.4f,%.4f) ov=%.4fm(%s/%s) gnd=%.4fm hold=%s v=%.2f" % [
					want_step_key, st, rad_to_deg(fox.mouth.angle), gaps.x, gaps.y,
					float(ov.depth), ov.pred, ov.prey, float(gp.depth), str(fox.is_holding()), fox_vel.length()
				])
			else:
				if shot == "play":
					_label.text = ""
					# Rock-steady gameplay camera framing the entire 4.35 s run -> catch -> walk course.
					_look(play_center, PLAY_DIST, -45.0, 39.0, 0.35)
				elif shot == "near_slow":
					_look(cam_aim, cam_dist * 0.90, side_cam_yaw, 16.0, 0.22)
					_label.text = "0.25x  %+.2f s" % rel_t
				else:
					_look(cam_aim, cam_dist, side_cam_yaw, 17.0, 0.23)
					_label.text = "1.0x"
				await RenderingServer.frame_post_draw
				var img := root.get_texture().get_image()
				if save_video:
					out_frame += 1
					img.save_png("%s/%s/frame_%04d.png" % [OUT, folder, out_frame])

	print("summary[%s]: worst_ov=%.4fm(%s/%s@%+.2fs) worst_gnd=%.4fm(%s@%+.2fs) latch_jump=%.4fm max_head_dps=%.1f" % [
		shot, float(worst_ov.depth), worst_ov.pred, worst_ov.prey, float(worst_ov.t),
		float(worst_gnd.depth), worst_gnd.prey, float(worst_gnd.t), latch_jump, worst_head_dps
	])
	rabbit_node.free()
	fox_node.free()
	return {"captured": captured, "frames": out_frame}


func _record_steps() -> void:
	var targets := {}
	for k in STEP_TIMES.size():
		targets[k] = roundi((CONTACT_T + STEP_TIMES[k]) * FPS)
	var res := await _simulate_scenario(FPS, "steps", "", 0, targets, true)
	var captured: Dictionary = res.captured
	var cols := 3
	var rows := STEP_TIMES.size()
	var sample: Image = captured[0][0]
	var tw := 600
	var th := roundi(float(tw) * float(sample.get_height()) / float(sample.get_width()))
	var sheet := Image.create(tw * cols, th * rows, false, Image.FORMAT_RGB8)
	for r in rows:
		var row_imgs: Array = captured[r]
		for c in cols:
			var tile: Image = row_imgs[c].duplicate()
			tile.convert(Image.FORMAT_RGB8)
			tile.resize(tw, th, Image.INTERPOLATE_LANCZOS)
			sheet.blit_rect(tile, Rect2i(0, 0, tw, th), Vector2i(c * tw, r * th))
	sheet.save_png("%s/fox_bite_steps.png" % OUT)
	print("saved: %s/fox_bite_steps.png (%dx%d)" % [OUT, sheet.get_width(), sheet.get_height()])


func _record_near() -> void:
	DirAccess.make_dir_recursive_absolute("%s/near" % OUT)
	var r1 := await _simulate_scenario(FPS, "near", "near", 0, {}, false)
	var r2 := await _simulate_scenario(FPS * 4, "near_slow", "near", int(r1.frames), {}, false)
	print("video frames: near %d at %d fps (%.2f s)" % [int(r2.frames), FPS, float(r2.frames) / float(FPS)])


func _record_play() -> void:
	DirAccess.make_dir_recursive_absolute("%s/play" % OUT)
	var r := await _simulate_scenario(FPS, "play", "play", 0, {}, false)
	print("video frames: play %d at %d fps (%.2f s)" % [int(r.frames), FPS, float(r.frames) / float(FPS)])
