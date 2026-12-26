extends SceneTree
## Offscreen film of posture changes (#120): standing down, standing up, walking down, walking up,
## with one-handed sword and two-handed great sword, at full speed and 1/4 speed.
## Through tools/offscreen/run.sh:
##   bash tools/offscreen/run.sh <out> res://explore/tests/posture_film.gd -- --mode=near
##   bash tools/offscreen/run.sh <out> res://explore/tests/posture_film.gd -- --mode=play
## Passes the setup and run-up without drawing (RenderingServer.render_loop_enabled = false).
## Writes /out/film.mp4, /out/log.tsv, and in near mode /out/steps/{down,up}_{0..5}.png.

const Blow := preload("res://actor/fall_blow.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Film := preload("res://explore/tests/film.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const StruckSway := preload("res://actor/struck_sway.gd")

const FPS := 30
const SLOWER := 4
## Profile-oblique near view from the weapon/back-foot side.
const NEAR_DISTANCE := 3.25
const NEAR_PITCH := 10.0
const NEAR_YAW := -14.0
## Flat meadow east of start for walking west (-X).
const SPOT := Vector2(6.5, -3.6)
## Frame offsets at 120 Hz (1/4 speed of 30 fps) for the 6 step stills: 0.00..0.42 s.
const STEP_FRAMES: Array[int] = [0, 8, 17, 26, 37, 50]


class ArmedFigure:
	extends Figure
	var forced_hand := ""
	var forced_body := ""
	var forced_hurt := -1.0
	var forced_struck: StruckSway = null

	func wear(look: Dictionary) -> void:
		var next := look.duplicate()
		if forced_hand != "":
			next["hand"] = forced_hand
			next.erase("hand_material")
			next.erase("hand_broken")
		if forced_body != "":
			next["body"] = forced_body
		super.wear(next)

	func present_combat(state: Dictionary, progress: float, reset: bool, fall := {}, real_delta := 0.0) -> bool:
		if forced_struck != null:
			struck = forced_struck
		if forced_hurt >= 0.0:
			var next := state.duplicate()
			next["phase"] = "hurt"
			return super.present_combat(next, forced_hurt, false, {}, real_delta)
		return super.present_combat(state, progress, reset, fall, real_delta)


var drive: Driver
var view: Node3D
var fight: RealFight
var figure: ArmedFigure
var film := Film.new(FPS)
var _log: FileAccess
var _mode := "near"
var _origin := Vector2.ZERO
var _slow := 1
var _weapon := "sword"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mode="):
			_mode = arg.trim_prefix("--mode=")
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tcut\tweapon\tslow\tcrouched\tspeed\thips_cm\thead_cm\tchest_deg\thead_deg\tsole_l_mm\tsole_r_mm")
	RenderingServer.render_loop_enabled = false
	var failure := await _setup_scene()
	if failure == "":
		if _mode == "play":
			failure = await _film_play()
		elif _mode == "then_now":
			failure = await _film_then_now()
		else:
			failure = await _film_near()
	RenderingServer.render_loop_enabled = false
	if drive != null:
		await drive.dispose()
	failure = film.finish(failure)
	RenderingServer.render_loop_enabled = true
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("posture film (%s): %d frames, %.2f s" % [_mode, film.frames, float(film.frames) / FPS])
	print("GOCCHA_POSTURE_FILM_OK")
	quit()


func _setup_scene() -> String:
	figure = ArmedFigure.new()
	figure.auto_advance = false
	view = load(Driver.SCENE).instantiate()
	view.player = figure
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		failure = await fight.kill()
	if failure != "":
		return failure
	_mute_all()
	_origin = drive.here() + SPOT
	return ""


func _mute_all() -> void:
	if AudioServer.get_bus_index("Muted") < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "Muted")
		AudioServer.set_bus_mute(AudioServer.bus_count - 1, true)
	for loop: RefCounted in view.sounds._tunes + view.sounds._beds:
		loop.player.bus = &"Muted"
	for voice: Node in view.sounds._distant.find_children("*", "AudioStreamPlayer", true, false):
		voice.bus = &"Muted"


func _film_near() -> String:
	var failure := ""
	# 1. Sword: real speed (stand down/up, walk down/up)
	failure = await _set_weapon("sword")
	if failure == "":
		failure = await _cut_stand("stand_down_1x", 1, false, false)
	if failure == "":
		failure = await _cut_stand("stand_up_1x", 1, true, false)
	if failure == "":
		failure = await _cut_walk("walk_down_1x", 1, false)
	if failure == "":
		failure = await _cut_walk("walk_up_1x", 1, true)
	# 2. Sword: 1/4 speed (stand down/up with step stills, walk down/up)
	if failure == "":
		failure = await _cut_stand("stand_down_4x", SLOWER, false, true)
	if failure == "":
		failure = await _cut_stand("stand_up_4x", SLOWER, true, true)
	if failure == "":
		failure = await _cut_walk("walk_down_4x", SLOWER, false)
	if failure == "":
		failure = await _cut_walk("walk_up_4x", SLOWER, true)
	# 3. Great sword: real speed (stand down/up, walk down/up)
	if failure == "":
		failure = await _set_weapon("great_sword")
	if failure == "":
		failure = await _cut_stand("gs_stand_down_1x", 1, false, false)
	if failure == "":
		failure = await _cut_stand("gs_stand_up_1x", 1, true, false)
	if failure == "":
		failure = await _cut_walk("gs_walk_down_1x", 1, false)
	if failure == "":
		failure = await _cut_walk("gs_walk_up_1x", 1, true)
	# 4. Great sword: 1/4 speed (stand down/up, walk down)
	if failure == "":
		failure = await _cut_stand("gs_stand_down_4x", SLOWER, false, false)
	if failure == "":
		failure = await _cut_stand("gs_stand_up_4x", SLOWER, true, false)
	if failure == "":
		failure = await _cut_walk("gs_walk_down_4x", SLOWER, false)
	return failure


func _film_then_now() -> String:
	var failure := ""
	# 1. Great sword: standing V down & up (1x + 1/4x)
	failure = await _set_weapon("great_sword")
	if failure == "":
		failure = await _cut_stand("gs_stand_down_1x", 1, false, false)
	if failure == "":
		failure = await _cut_stand("gs_stand_up_1x", 1, true, false)
	if failure == "":
		failure = await _cut_stand("gs_stand_down_4x", SLOWER, false, false)
	if failure == "":
		failure = await _cut_stand("gs_stand_up_4x", SLOWER, true, false)
	# 2. Sword: standing V down & up (1x + 1/4x)
	if failure == "":
		failure = await _set_weapon("sword")
	if failure == "":
		failure = await _cut_stand("stand_down_1x", 1, false, false)
	if failure == "":
		failure = await _cut_stand("stand_up_1x", 1, true, false)
	if failure == "":
		failure = await _cut_stand("stand_down_4x", SLOWER, false, false)
	if failure == "":
		failure = await _cut_stand("stand_up_4x", SLOWER, true, false)
	# 3. Sword: V while walking (1x down & up, 1/4x down)
	if failure == "":
		failure = await _cut_walk("walk_down_1x", 1, false)
	if failure == "":
		failure = await _cut_walk("walk_up_1x", 1, true)
	if failure == "":
		failure = await _cut_walk("walk_down_4x", SLOWER, false)
	# 4. V and a hit in the middle (great sword 1x + 1/4x, sword 1x + 1/4x)
	if failure == "":
		failure = await _set_weapon("great_sword")
	if failure == "":
		failure = await _cut_hit("gs_hit_1x", 1)
	if failure == "":
		failure = await _cut_hit("gs_hit_4x", SLOWER)
	if failure == "":
		failure = await _set_weapon("sword")
	if failure == "":
		failure = await _cut_hit("sw_hit_1x", 1)
	if failure == "":
		failure = await _cut_hit("sw_hit_4x", SLOWER)
	return failure


func _film_play() -> String:
	var failure := ""
	for weapon: String in ["sword", "great_sword"]:
		if failure != "":
			break
		failure = await _set_weapon(weapon)
		if failure == "":
			failure = await _cut_stand(weapon + "_play_stand_down", 1, false, false)
		if failure == "":
			failure = await _cut_stand(weapon + "_play_stand_up", 1, true, false)
		if failure == "":
			failure = await _cut_walk(weapon + "_play_walk_down", 1, false)
		if failure == "":
			failure = await _cut_walk(weapon + "_play_walk_up", 1, true)
		if failure == "" and weapon == "sword":
			failure = await _cut_interrupt("sword_play_interrupt")
	return failure


func _set_weapon(key: String) -> String:
	_weapon = key
	figure.forced_hand = key
	figure.forced_body = "scale_armor"
	return ""


func _prepare(start_low: bool, move_west_frames: int) -> String:
	RenderingServer.render_loop_enabled = false
	_slow = 1
	figure.forced_hurt = -1.0
	figure.forced_struck = null
	view.port.set_move(Vector2.ZERO)
	if view.port.snapshot.player.crouched:
		view.port.set_crouched(false)
	var failure := _go(_origin)
	if failure != "":
		return failure
	# Face west (-X) so the hero's weapon side (+X local) faces the +Z camera cleanly.
	for i in 12:
		view.port.set_move(Vector2.LEFT)
		drive.frame(1.0 / FPS)
	view.port.set_move(Vector2.ZERO)
	for i in 24:
		drive.frame(1.0 / FPS)
	if start_low:
		view.port.set_crouched(true)
		for i in 24:
			drive.frame(1.0 / FPS)
	if move_west_frames > 0:
		for i in move_west_frames:
			view.port.set_move(Vector2.LEFT)
			drive.frame(1.0 / FPS)
	if _mode == "play":
		view.camera.yaw = FreeCamera.QUARTER_YAW
		view.camera.pitch = FreeCamera.QUARTER_PITCH
		view.camera.distance = FreeCamera.QUARTER_DISTANCE
	else:
		view.camera.yaw = NEAR_YAW
		view.camera.pitch = NEAR_PITCH
		view.camera.distance = NEAR_DISTANCE
	view.camera.follow(view.player.global_position, 0.0)
	return ""


func _cut_stand(cut: String, slow: int, start_low: bool, save_steps: bool) -> String:
	var failure := await _prepare(start_low, 0)
	if failure != "":
		return failure
	_slow = slow
	var pre := 4
	var post := 17 if slow == 1 else 52
	await _shoot(cut, pre, Vector2.ZERO)
	var prefix := ""
	if save_steps:
		DirAccess.make_dir_recursive_absolute("/out/steps")
		prefix = "/out/steps/up" if start_low else "/out/steps/down"
	view.port.set_crouched(not start_low)
	await _shoot(cut, post, Vector2.ZERO, prefix)
	return ""


func _cut_walk(cut: String, slow: int, start_low: bool) -> String:
	var runup := 30 if start_low else 28
	var failure := await _prepare(start_low, runup)
	if failure != "":
		return failure
	_slow = slow
	var pre := 5
	var post := (19 if start_low else 21) if slow == 1 else (46 if start_low else 52)
	await _shoot(cut, pre, Vector2.LEFT)
	view.port.set_crouched(not start_low)
	await _shoot(cut, post, Vector2.LEFT)
	view.port.set_move(Vector2.ZERO)
	return ""


func _cut_hit(cut: String, slow: int) -> String:
	var failure := await _prepare(false, 0)
	if failure != "":
		return failure
	_slow = slow
	var pre := 3 if slow == 1 else 2
	var mid := 5 if slow == 1 else 18
	var hit_total := 18 if slow == 1 else 40
	await _shoot(cut, pre, Vector2.ZERO)
	view.port.set_crouched(true)
	await _shoot(cut, mid, Vector2.ZERO)
	var sway := StruckSway.new()
	sway.take(0, Blow.unseen(figure._heading, 0.14, 0.34), 1.0)
	figure.forced_struck = sway
	var hurt_dur := 0.28
	var hit_t := 0.0
	var dt := 1.0 / FPS / _slow
	RenderingServer.render_loop_enabled = true
	for i in hit_total:
		hit_t += dt
		var in_hurt := hit_t < hurt_dur
		sway.look({"phase": "hurt" if in_hurt else "idle", "phase_start_tick": 0, "phase_end_tick": 20}, hit_t * 60.0, 60.0)
		figure.forced_hurt = hit_t / hurt_dur if in_hurt else -1.0
		view.port.set_move(Vector2.ZERO)
		drive.frame(dt)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
		_log_frame(cut)
	figure.forced_hurt = -1.0
	figure.forced_struck = null
	return ""


func _cut_interrupt(cut: String) -> String:
	var failure := await _prepare(false, 0)
	if failure != "":
		return failure
	_slow = 1
	await _shoot(cut, 5, Vector2.ZERO)
	view.port.set_crouched(true)
	await _shoot(cut, 5, Vector2.ZERO)
	# Mid-crouch reversal!
	view.port.set_crouched(false)
	await _shoot(cut, 18, Vector2.ZERO)
	return ""


func _shoot(cut: String, frames: int, way: Vector2, step_prefix := "") -> void:
	RenderingServer.render_loop_enabled = true
	for i in frames:
		view.port.set_move(way)
		drive.frame(1.0 / FPS / _slow)
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		film.add(img)
		if step_prefix != "":
			var idx := STEP_FRAMES.find(i)
			if idx >= 0:
				img.save_png("%s_%d.png" % [step_prefix, idx])
		_log_frame(cut)


func _log_frame(cut: String) -> void:
	var sk: Skeleton3D = view.player.skeleton()
	var at := func(name: String) -> Vector3: return sk.get_bone_global_pose(sk.find_bone(name)).origin
	var pitch := func(name: String) -> float:
		var bi := sk.find_bone(name)
		var b := (sk.get_bone_global_pose(bi).basis * sk.get_bone_global_rest(bi).basis.inverse()).orthonormalized()
		return rad_to_deg(asin(clampf((b * Vector3.UP).z, -1.0, 1.0)))
	var ground: float = view.player.global_position.y
	var soles := Footfall.soles(view.player).map(func(h: float) -> float: return (h - ground) * 1000.0)
	var obs: Dictionary = view.player.observe()
	_log.store_line("%d\t%s\t%s\t%d\t%d\t%.2f\t%.2f\t%.2f\t%.1f\t%.1f\t%.1f\t%.1f" % [
		film.frames, cut, _weapon, _slow, int(view.player.crouched), obs.ground_speed,
		at.call("pelvis").y * 100.0, at.call("head").y * 100.0,
		pitch.call("chest"), pitch.call("head"), soles[0], soles[1],
	])


func _go(place: Vector2) -> String:
	if drive.here().distance_to(place) < 0.25:
		return ""
	if not view.port.move_to(Vector3(place.x, 0, place.y)):
		return "the walk to %s was refused" % place
	for i in 3000:
		drive.frame(1.0 / FPS)
		if view.port.snapshot.player.destination == null:
			for j in 20:
				drive.frame(1.0 / FPS)
			return "" if drive.here().distance_to(place) < 0.35 else "stood at %s, not at %s" % [drive.here(), place]
	return "never came to %s" % place
