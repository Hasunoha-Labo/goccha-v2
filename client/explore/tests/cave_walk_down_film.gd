extends SceneTree
## Offscreen film of walking down into a layered-rock cave mouth and back out onto grass at normal
## key speed (2.4 m/s), using a seeded daylight fixture (leaves content/journey/start.json untouched).
## Through tools/offscreen/run.sh:
##   Play view:    bash tools/offscreen/run.sh <out> res://explore/tests/cave_walk_down_film.gd
##   Near view:    bash tools/offscreen/run.sh <out> res://explore/tests/cave_walk_down_film.gd -- --near
##   Options:      --near, --yaw <deg>, --hour <0..23>, --warm, --stills, --inspect

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Port := preload("res://explore/world_port.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const LandView := preload("res://explore/land_view.gd")
const PrepareCave := preload("res://explore/cave/prepare.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const FPS := 30
const DT := 1.0 / float(FPS)
const RADIUS := 180
const APART := 40
const SEED := 7

var drive: Driver
var view: Node3D
var port: RefCounted
var film: Film
var _mouth := Vector2i(-1, -1)
var _log: FileAccess
var _near := false
var _stills := false
var _inspect := false
var _warm := false
var _crouch := false
var _hour := 12
var _yaw := NAN
var _captured := {}
var _inspect_idx := 0
var _last_tick_ms := 0.0
var _last_draw_ms := 0.0
var _saves := DirAccess.create_temp("cave_walk_down_film")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_near = args.has("--near")
	_stills = args.has("--stills")
	_inspect = args.has("--inspect")
	_warm = args.has("--warm")
	_crouch = args.has("--crouch")
	if args.has("--hour"):
		_hour = args[args.find("--hour") + 1].to_int()
	if args.has("--yaw"):
		_yaw = args[args.find("--yaw") + 1].to_float()
	var out_name := "/out/cave_walk_near.mp4" if _near else "/out/cave_walk_play.mp4"
	if args.has("--out"):
		out_name = "/out/" + args[args.find("--out") + 1]
	film = Film.new(FPS, false, out_name)
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tbeat\tbelow\ttick\tvis_x\tvis_y\tvis_z\tscr_x\tscr_y\tblend\told_alpha\ttick_ms\tdraw_ms")

	RenderingServer.render_loop_enabled = false
	var failure := await _setup_at_mouth()
	if failure == "":
		failure = await _film_round_trip()
	RenderingServer.render_loop_enabled = false
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	failure = film.finish(failure)
	RenderingServer.render_loop_enabled = true
	if _log != null:
		_log.close()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps (%s)" % [film.frames, FPS, out_name])
	print("GOCCHA_CAVE_WALK_DOWN_FILM_OK")
	quit()


func _setup_at_mouth() -> String:
	var given := Port.definitions()
	var begun := GocchaExplore.set_out(SEED, RADIUS, false, given[0],
			PackedStringArray(given.slice(1)), JourneyStart.text(_hour, 0, 0, APART))
	if begun.has("error"):
		return "set_out failed: %s" % begun.error
	var arrived: Dictionary = begun.under_way.arrive()
	if arrived.has("error"):
		return "arrive failed: %s" % arrived.error
	var w: GocchaExplore = arrived.world

	_mouth = _find_good_mouth(w)
	if _mouth.x < 0:
		return "no flat cave_mouth found on seed %d" % SEED

	drive = Driver.new(self, w)
	view = drive.view
	port = view.port
	view.get_node("JourneySave").path = _saves.get_current_dir().path_join("journey")
	drive.frame(0.0)

	var start_off := 1.55 if _crouch else 4.00
	var approach_goal := Vector2(_mouth.x + 0.50, _mouth.y + start_off)
	var approach_dist := drive.here().distance_to(approach_goal)
	var err := _walk_unrendered(approach_goal, maxf(25.0, approach_dist / 1.2 + 25.0))
	if err != "":
		return "approach failed: %s" % err
	if _crouch:
		port.set_crouched(true)
	for _i in 35:
		drive.frame(DT)
	if _near:
		view.camera.distance = 4.6
		view.camera.pitch = 32.0
		view.camera.yaw = -40.0 if is_nan(_yaw) else _yaw
	else:
		view.camera.reset()
		if not is_nan(_yaw):
			view.camera.yaw = _yaw
	view.camera.attached = true
	drive.frame(0.0)
	if _warm:
		RenderingServer.render_loop_enabled = true
		await RenderingServer.frame_post_draw
		var t0 := Time.get_ticks_usec()
		await PrepareCave.once(view, true)
		print("prepare_ms=%.2f" % ((Time.get_ticks_usec() - t0) / 1000.0))
	return ""


static func _find_good_mouth(w: GocchaExplore) -> Vector2i:
	var sz := w.area_size()
	var start := Vector2(w.snapshot().player.position) / UNIT
	var fallback := Vector2i(-1, -1)
	var rev := 0
	var r := 142.0
	while r <= float(RADIUS) - 22.0:
		var n := maxi(24, ceili(TAU * r / 14.0))
		for i in n:
			var a := TAU * i / n
			var wp := start + Vector2(cos(a), sin(a)) * r
			var c := Vector2i(wp.floor())
			if c.x < 22 or c.y < 22 or c.x >= sz.x - 22 or c.y >= sz.y - 22:
				continue
			if w.move_to(Vector2i(roundi(wp.x * UNIT), roundi(wp.y * UNIT))) != "":
				continue
			for _k in 60:
				w.advance(250000)
				if w.snapshot().player.destination == null:
					break
			var snap := w.snapshot()
			if snap.land_revision == rev:
				continue
			var delta := w.land(rev)
			rev = snap.land_revision
			for cell: Vector2i in delta:
				if delta[cell].feature != "cave_mouth":
					continue
				var c4: Vector4i = delta[cell].corners
				if c4.x == c4.y and c4.x == c4.z and c4.x == c4.w:
					if fallback.x < 0:
						fallback = cell
					if (LandView.variant(cell) & 1) == 0:
						return cell
		r += 12.0
	return fallback


func _walk_unrendered(goal: Vector2, limit_s: float) -> String:
	var target := Vector3(goal.x, 0.0, goal.y)
	if not port.move_to(view.land.on_ground(target, target)):
		return "move_to refused for %s" % goal
	var elapsed := 0.0
	drive.frame(0.1)
	while port.snapshot.player.destination != null and elapsed < limit_s:
		drive.frame(0.1)
		elapsed += 0.1
	return "" if drive.here().distance_to(goal) < 0.8 else "stopped at %s" % drive.here()


func _film_round_trip() -> String:
	var mx := float(_mouth.x) + 0.5
	var mz := float(_mouth.y)
	RenderingServer.render_loop_enabled = true
	await RenderingServer.frame_post_draw

	await _shoot_hold("meadow", 10 if _crouch else 18)
	var limit := 260 if _crouch else 120
	var err := await _walk_key_until("down_outside", Vector2(mx, mz - 0.5), limit,
			func() -> bool: return port.is_below(),
			func() -> void:
		var z: float = view.player.position.z - mz
		if _stills and not _captured.has("01_first_step") and z <= 0.80:
			_save_still("01_first_step")
		if _stills and port.is_below() and not _captured.has("cross_down"):
			_save_still("cross_down")
		if _inspect and (z <= 0.90 or port.is_below()):
			_save_inspect("cross_down" if port.is_below() else "out_step")
	)
	if err != "":
		return err

	var landing := Vector2(port.stairs.return_at) / UNIT
	var cx := floorf(landing.x) + 0.5
	var cz := floorf(landing.y)
	var nw_open: bool = not view.terrain.blocks_feet(Vector2i(floori(cx) - 1, floori(cz) - 1)) \
			and not view.terrain.blocks_feet(Vector2i(floori(cx) - 1, floori(cz) - 2)) \
			and not view.terrain.blocks_feet(Vector2i(floori(cx) - 1, floori(cz) - 3))
	var room_goal := Vector2(cx, cz - 0.90) if _crouch else Vector2(cx - (1.15 if nw_open else 0.0), cz - 2.15)
	if view.terrain.blocks_feet(Vector2i(floori(room_goal.x), floori(room_goal.y))):
		room_goal = Vector2(cx, cz - 1.85)
	err = await _walk_key_until("down_inside", room_goal, limit,
			func() -> bool: return Vector2(view.player.position.x, view.player.position.z).distance_to(room_goal) <= 0.14 and not view._cave_blend.active,
			func() -> void:
		var oa: float = view._cave_blend.alpha
		if _inspect and oa > 0.0:
			_save_inspect("blend_down")
		if _stills and not _captured.has("cross_down") and oa > 0.70:
			_save_still("cross_down")
		if _stills and not _captured.has("mid_down") and oa > 0.0 and oa <= 0.56:
			_save_still("mid_down")
	)
	if err != "":
		return err

	if _stills:
		_save_still("inside")
	await _shoot_hold("pause_inside", 10 if _crouch else 28)

	err = await _walk_key_until("return_to_foot", Vector2(cx, cz - 0.08), limit,
			func() -> bool: return Vector2(view.player.position.x, view.player.position.z).distance_to(Vector2(cx, cz - 0.08)) <= 0.14)
	if err != "":
		return err

	err = await _walk_key_until("up_inside", Vector2(cx, cz + 0.90), limit,
			func() -> bool: return not port.is_below(),
			func() -> void:
		if _inspect:
			_save_inspect("in_up")
	)
	if err != "":
		return err

	var out_goal := Vector2(mx, mz + (1.55 if _crouch else 3.85))
	err = await _walk_key_until("up_outside", out_goal, limit,
			func() -> bool: return Vector2(view.player.position.x, view.player.position.z).distance_to(out_goal) <= 0.16 and not view._cave_blend.active,
			func() -> void:
		var oa: float = view._cave_blend.alpha
		if _inspect and (oa > 0.0 or (view.player.position.z - mz) <= 1.15):
			_save_inspect("blend_up" if oa > 0.0 else "out_up")
		if _stills and not _captured.has("mid_up") and oa > 0.0 and oa <= 0.56:
			_save_still("mid_up")
	)
	if err != "":
		return err
	await _shoot_hold("finish_grass", 24)
	return ""


## Walks at normal full key speed (1.0 = 2.4 m/s); uses real arrow keys on the default -45 deg view.
func _walk_key_until(beat: String, goal: Vector2, max_frames: int, done: Callable, on_frame := Callable()) -> String:
	var use_keys := is_equal_approx(view.camera.yaw, -45.0)
	for _i in max_frames:
		if done.call():
			_release_keys()
			return ""
		var pos := Vector2(view.player.position.x, view.player.position.z)
		var dir := (goal - pos).normalized()
		if use_keys and absf(dir.x) < 0.08:
			_hold_cardinal_z(dir.y)
		else:
			_release_keys()
			port.set_move(dir)
		var t0 := Time.get_ticks_usec()
		drive.frame(DT)
		var t1 := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var t2 := Time.get_ticks_usec()
		_last_tick_ms = (t1 - t0) / 1000.0
		_last_draw_ms = (t2 - t1) / 1000.0
		film.add(root.get_texture().get_image())
		_log_frame(beat)
		if on_frame.is_valid():
			on_frame.call()
	_release_keys()
	return "timed out in %s at %s heading for %s" % [beat, drive.here(), goal]


func _hold_cardinal_z(dir_y: float) -> void:
	drive.hold(KEY_UP, dir_y < 0.0)
	drive.hold(KEY_LEFT, dir_y < 0.0)
	drive.hold(KEY_DOWN, dir_y > 0.0)
	drive.hold(KEY_RIGHT, dir_y > 0.0)


func _release_keys() -> void:
	for k: Key in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
		drive.hold(k, false)


func _shoot_hold(beat: String, frames: int) -> void:
	_release_keys()
	port.set_move(Vector2.ZERO)
	for _i in frames:
		var t0 := Time.get_ticks_usec()
		drive.frame(DT)
		var t1 := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var t2 := Time.get_ticks_usec()
		_last_tick_ms = (t1 - t0) / 1000.0
		_last_draw_ms = (t2 - t1) / 1000.0
		film.add(root.get_texture().get_image())
		_log_frame(beat)


func _save_still(name: String) -> void:
	if root.get_texture().get_image().save_png("/out/%s.png" % name) == OK:
		_captured[name] = film.frames


func _save_inspect(tag: String) -> void:
	DirAccess.make_dir_recursive_absolute("/out/inspect")
	_inspect_idx += 1
	root.get_texture().get_image().save_png("/out/inspect/%03d_%s_f%03d.png" % [_inspect_idx, tag, film.frames])


func _log_frame(beat: String) -> void:
	var sk: Skeleton3D = view.player.skeleton()
	var chest := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("chest")).origin
	var scr: Vector2 = view.camera.unproject_position(chest)
	_log.store_line("\t".join([
		film.frames, beat, int(port.is_below()), port.snapshot.tick,
		"%.3f" % view.player.position.x, "%.3f" % view.player.position.y, "%.3f" % view.player.position.z,
		"%.1f" % scr.x, "%.1f" % scr.y,
		"%.3f" % view.daylight.cave_blend, "%.3f" % view._cave_blend.alpha,
		"%.2f" % _last_tick_ms, "%.2f" % _last_draw_ms,
	]))
