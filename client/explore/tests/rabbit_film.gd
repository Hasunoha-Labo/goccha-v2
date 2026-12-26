extends SceneTree
## Offscreen films of wild rabbits in the shipped journey (#74 step 2a):
##   /out/rabbit_play.mp4: ~15 s at play distance by ordinary controls (approaching crouched,
##     grazing head down and looking up, standing up so it notices and bolts, waiting for head down,
##     closing in, striking it down, opening the body and picking up raw_meat).
##   /out/rabbit_near.mp4: the exact same sequence tracked close-up on the rabbit (zero camera lag).
##   --flight-only: only /out/rabbit_flight.mp4 (~5 s close-up around the start of the flight).
## The approach from the start to the rabbit is run with RenderingServer.render_loop_enabled = false
## so only the filmed stretch is drawn (see film.gd).
## Run through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const FPS := 30
const DT := 1.0 / FPS
const MEAT_NAME := "生肉"

var drive: Driver
var _rabbit_id := 0
var _log: FileAccess
var _film: Film
var _near := false
var _flight_only := false
var _recording := false
var _frames := 0
var _beat := "setup"
var _saw_feeding := false
var _saw_looking := false
var _saw_flight := false
var _saw_fallen := false
var _saw_meat := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	_flight_only = "--flight-only" in OS.get_cmdline_user_args()
	_log = FileAccess.open("/out/rabbit_log.tsv", FileAccess.WRITE)
	_log.store_line("pass\tframe\tbeat\ttick\tdist_m\tact\tphase\tspeed_m_s\tcrouched\tmeat\trx\try\tbody_deg\thead_deg")

	var failure := ""
	if _flight_only:
		var flight_film := Film.new(FPS, false, "/out/rabbit_flight.mp4")
		failure = await _shoot_pass(flight_film, true)
		failure = flight_film.finish(failure)
		print("rabbit_flight frames: %d at %d fps" % [flight_film.frames, FPS])
	else:
		# Pass 1: play-distance film (~15 s) with normal game camera and ordinary controls.
		var play_film := Film.new(FPS, false, "/out/rabbit_play.mp4")
		failure = await _shoot_pass(play_film, false)
		failure = play_film.finish(failure)
		print("rabbit_play frames: %d at %d fps" % [play_film.frames, FPS])

		# Pass 2: exact same journey and inputs, tracked close-up on the rabbit (finish pass 1 first).
		if failure == "":
			var near_film := Film.new(FPS, false, "/out/rabbit_near.mp4")
			failure = await _shoot_pass(near_film, true)
			failure = near_film.finish(failure)
			print("rabbit_near frames: %d at %d fps" % [near_film.frames, FPS])

	RenderingServer.render_loop_enabled = true
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_%s_OK" % (get_script() as Script).resource_path.get_file().get_basename().to_upper())
	quit()


func _shoot_pass(film: Film, near: bool) -> String:
	_film = film
	_near = near
	_recording = false
	_frames = 0
	_rabbit_id = 0
	_beat = "setup"
	_saw_feeding = false
	_saw_looking = false
	_saw_flight = false
	_saw_fallen = false
	_saw_meat = false

	var view: Node3D = load(Driver.SCENE).instantiate()
	var tmp := DirAccess.create_temp("rabbit_film_%s" % ("near" if near else "play"))
	view.get_node("JourneySave").path = tmp.get_current_dir().path_join("journey")
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)

	var failure := await _story()
	RenderingServer.render_loop_enabled = true
	drive.view.port.set_move(Vector2.ZERO)
	await drive.dispose()
	return failure


func _story() -> String:
	RenderingServer.render_loop_enabled = false
	var port: RefCounted = drive.view.port

	# Advance initial ticks so all far-sight buckets see nearby rabbits on the shipped start.
	for _i in 20:
		drive.frame(DT)

	var err := _find_and_stage_rabbit()
	if err != "":
		return err

	# Frame the camera cleanly at standard play distance before enabling rendering.
	_orient_play_camera()
	if not _flight_only:
		RenderingServer.render_loop_enabled = true
		_recording = true
		# Settle 1 frame on the newly enabled render loop before capturing.
		await _step()

	# Beat 1 (~3.2 s): hero is crouched around 6.4 m -> 5.7 m while rabbit feeds head down then looks up.
	_beat = "graze_and_look"
	err = await _beat_graze_and_look()
	if err != "":
		return err

	# Beat 2 (~3.5 s): stand up (KEY_V) inside upright notice range -> rabbit notices & bolts across grass.
	_beat = "stand_and_flee"
	err = await _beat_stand_and_flee()
	if err != "":
		return err

	if _flight_only:
		if not _saw_looking:
			return "never filmed looking posture before flight"
		if not _saw_flight:
			return "never filmed rabbit flight"
		return ""

	# Beat 3 (~5.0 s): wait for head down, approach smoothly, strike the rabbit down (KEY_J).
	_beat = "stalk_and_strike"
	err = await _beat_stalk_and_strike()
	if err != "":
		return err

	# Beat 4 (~3.3 s, play film only — near film holds briefly on the fallen rabbit):
	# open fallen body by left-clicking it, show raw_meat in loot window, press R to take all.
	if not _near:
		_beat = "loot_raw_meat"
		err = await _beat_loot_raw_meat()
		if err != "":
			return err
	else:
		_beat = "fallen_hold"
		for _i in roundi(1.2 * FPS):
			await _step()

	if not _saw_feeding:
		return "never filmed feeding posture"
	if not _saw_looking:
		return "never filmed looking posture"
	if not _saw_flight:
		return "never filmed rabbit flight"
	if not _saw_fallen:
		return "never filmed fallen rabbit"
	if not _near and not _saw_meat:
		return "never picked up %s" % MEAT_NAME
	return ""


## Locate a visible rabbit near the shipped start and walk crouched to ~6.5 m off-camera.
func _find_and_stage_rabbit() -> String:
	var port: RefCounted = drive.view.port
	var row := _pick_rabbit()
	if row.is_empty():
		# Step slightly into the open grass if buildings block initial sightlines.
		for dir: Vector2 in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
			port.set_move(dir)
			for _i in 45:
				drive.frame(DT)
				row = _pick_rabbit()
				if not row.is_empty():
					break
			port.set_move(Vector2.ZERO)
			if not row.is_empty():
				break
	if row.is_empty():
		return "no rabbit visible near the shipped journey start"
	_rabbit_id = row.observed_id

	# Walk upright around any town obstacles until ~11.4 m, then crouch (KEY_V) to creep up to ~6.5 m unseen.
	for i in 1200:
		row = _rabbit()
		if row.is_empty():
			return "lost sight of rabbit %d during approach" % _rabbit_id
		var d := _dist_m(row)
		if d <= 11.4 and not port.snapshot.player.crouched:
			port.stop()
			drive.tap(KEY_V)
			drive.frame(DT)
		if d <= 6.5:
			port.stop()
			break
		if i % 15 == 0:
			port.move_to(port.point(row.position, 0))
		drive.frame(DT)
	port.stop()
	if not port.snapshot.player.crouched:
		drive.tap(KEY_V)
		drive.frame(DT)

	# Wait off-camera until rabbit enters a fresh Feeding posture, then position hero crouched at
	# ~6.05 m and skip part of feeding so filming opens with ~1.7 s of grazing then looking up.
	var saw_non_feed: bool = str(_rabbit().get("act", "")) != "feeding"
	for _i in 420:
		var act: String = _rabbit().get("act", "")
		if act != "feeding":
			saw_non_feed = true
		elif saw_non_feed:
			break
		drive.frame(DT)
	if _rabbit().get("act", "") != "feeding":
		return "rabbit did not enter feeding posture before filming"
	# Advance ~2.0 s into feeding while edging crouched to ~6.05 m so filming opens with a clear
	# ~1.5-2.5 s of grazing before looking up, with zero dead waiting.
	for _i in roundi(2.0 * FPS):
		row = _rabbit()
		if row.get("act", "") != "feeding":
			break
		var d := _dist_m(row)
		port.set_move(_toward(row) if d > 6.10 else Vector2.ZERO)
		drive.frame(DT)
	port.set_move(Vector2.ZERO)
	return ""


func _orient_play_camera() -> void:
	drive.view.camera.reset()
	var row := _rabbit()
	if row.is_empty():
		return
	var dir := _toward(row)
	# free_camera.gd forward is (-sin(yaw), -cos(yaw)); +72 deg places the hero on the left and
	# the rabbit's grazing/flight corridor cleanly across the open centre-right below the compass.
	drive.view.camera.yaw = rad_to_deg(atan2(-dir.x, -dir.y)) + 72.0
	drive.view.camera.pitch = 38.0
	drive.view.camera.distance = 22.0
	drive.view.camera.attached = false
	var fig: Node3D = drive.view.combat.creatures.get(_rabbit_id)
	drive.view.camera.look = drive.view.player.position.lerp(fig.position, 0.50) if fig != null else drive.view.player.position


func _beat_graze_and_look() -> String:
	var port: RefCounted = drive.view.port
	var look_frames := 0
	for _i in roundi(6.5 * FPS):
		var row := _rabbit()
		if row.is_empty():
			return "rabbit vanished during graze_and_look"
		var d := _dist_m(row)
		# Gently creep crouched toward 5.65 m while head is down (safely > 5.25 m crouched notice).
		if row.act == "feeding" and d > 5.68:
			port.set_move(_toward(row))
		else:
			port.set_move(Vector2.ZERO)
		if _flight_only and not _recording and row.act == "looking":
			RenderingServer.render_loop_enabled = true
			_recording = true
			await _step()
		await _step()
		# Stand up at ~0.55 s of looking (well inside looking's 1..3 s window) so the rabbit
		# notices the upright hero immediately on its next think tick.
		if row.act == "looking":
			look_frames += 1
			if look_frames >= roundi((1.0 if _flight_only else 0.55) * FPS):
				break
	port.set_move(Vector2.ZERO)
	return ""


func _beat_stand_and_flee() -> String:
	var port: RefCounted = drive.view.port
	# Stand up using ordinary crouch toggle (KEY_V): hero is ~5.7 m away (< 9.72 m upright notice).
	if port.snapshot.player.crouched:
		drive.tap(KEY_V)
	var fled := false
	var stopped_frames := 0
	for _i in roundi(4.0 * FPS):
		var row := _rabbit()
		if row.is_empty():
			return "rabbit left sight during flight"
		var speed: float = row.get("velocity", Vector2.ZERO).length()
		if speed > 3.0:
			fled = true
		# Follow upright once the rabbit bolts so hero and rabbit stay comfortably framed.
		var d := _dist_m(row)
		if fled and d > 6.5:
			port.set_move(_toward(row))
		elif not fled and d > 5.0:
			port.set_move(_toward(row))
		else:
			port.set_move(Vector2.ZERO)
		await _step()
		if fled and speed < 0.25:
			stopped_frames += 1
			if stopped_frames >= roundi(0.45 * FPS):
				break
	port.set_move(Vector2.ZERO)
	return "" if fled else "rabbit did not bolt after hero stood up"


func _beat_stalk_and_strike() -> String:
	var port: RefCounted = drive.view.port
	# Approach crouched to ~6.2 m if farther than 7.5 m, wait until head drops (feeding),
	# then stand up and walk straight in to strike with KEY_J!
	var struck := false
	for _i in roundi(12.0 * FPS):
		var row := _rabbit()
		if row.is_empty():
			return "rabbit left sight during stalk_and_strike"
		if row.phase == "fallen":
			port.set_move(Vector2.ZERO)
			# Hold on the collapse animation (~0.6 s).
			for _j in roundi(0.6 * FPS):
				await _step()
			return ""
		var d := _dist_m(row)
		var act: String = row.get("act", "")
		var speed: float = row.get("velocity", Vector2.ZERO).length()
		if act == "feeding":
			# Head is down! Stand up and close straight in to strike!
			if port.snapshot.player.crouched:
				drive.tap(KEY_V)
			if d <= 1.15:
				port.set_move(Vector2.ZERO)
				if not struck and port.query_attack(_rabbit_id) == "":
					drive.tap(KEY_J)
					struck = true
			else:
				port.set_move(_toward(row))
		elif speed > 0.25:
			# Still running / decelerating — follow upright at a comfortable distance.
			if port.snapshot.player.crouched:
				drive.tap(KEY_V)
			port.set_move(_toward(row) if d > 6.5 else Vector2.ZERO)
		else:
			# Looking up: crouch if inside upright notice range, wait outside 5.6 m for head down.
			if d < 10.2 and not port.snapshot.player.crouched:
				drive.tap(KEY_V)
			if d > 6.2:
				port.set_move(_toward(row))
			else:
				port.set_move(Vector2.ZERO)
		await _step()
		if port.objects.combatants[0].phase == "idle":
			struck = false
	return "did not strike down rabbit within stalk_and_strike"


func _beat_loot_raw_meat() -> String:
	var port: RefCounted = drive.view.port
	var loot: Control = drive.view.loot
	# Click on the fallen rabbit body (ordinary mouse control) to open its loot panel.
	var fig: Node3D = drive.view.combat.creatures.get(_rabbit_id)
	if fig == null:
		return "fallen rabbit figure missing before loot"
	var screen_pt := _find_body_pixel(fig)
	if not screen_pt.is_finite():
		return "fallen rabbit %d not hit by pointer on screen" % _rabbit_id
	drive.click(MOUSE_BUTTON_LEFT, screen_pt)
	for _i in roundi(2.5 * FPS):
		await _step()
		if loot.visible:
			break
	if not loot.visible:
		return "loot panel did not open on fallen rabbit %d" % _rabbit_id

	# Let the viewer clearly inspect the loot panel showing 生肉.
	for _i in roundi(1.1 * FPS):
		await _step()

	# Press R (loot_take_all) to pick up 生肉 into the bag.
	drive.tap(KEY_R)
	for _i in roundi(1.0 * FPS):
		await _step()
		if _has_meat():
			_saw_meat = true
	if not _saw_meat:
		return "%s was not picked up after KEY_R" % MEAT_NAME
	return ""


func _step() -> void:
	drive.frame(DT)
	var row := _rabbit()
	if not row.is_empty():
		var act: String = row.get("act", "")
		var spd: float = row.get("velocity", Vector2.ZERO).length()
		if _recording:
			if act == "feeding":
				_saw_feeding = true
			if act == "looking":
				_saw_looking = true
			if spd > 3.0:
				_saw_flight = true
			if row.phase == "fallen":
				_saw_fallen = true

	if _recording:
		if _near:
			_place_near_camera()
		else:
			_pan_play_camera()

	if _recording:
		await RenderingServer.frame_post_draw
		_frames += 1
		_film.add(root.get_texture().get_image(), _frames)
		var d := -1.0 if row.is_empty() else _dist_m(row)
		var act_s: String = row.get("act", "-") if not row.is_empty() else "-"
		var ph_s: String = row.get("phase", "-") if not row.is_empty() else "-"
		var sp: float = row.get("velocity", Vector2.ZERO).length() if not row.is_empty() else 0.0
		var fig: Node3D = drive.view.combat.creatures.get(_rabbit_id)
		var rx := -1.0
		var ry := -1.0
		var body_deg := NAN
		var head_deg := NAN
		if fig != null:
			var pt: Vector2 = drive.view.camera.unproject_position(fig.position + Vector3.UP * 0.15)
			var sz := Vector2(root.size)
			rx = pt.x / sz.x
			ry = pt.y / sz.y
			body_deg = rad_to_deg(fig.rotation.y)
			if fig.skeleton != null:
				var hi: int = fig.skeleton.find_bone("head")
				if hi >= 0:
					var fwd: Vector3 = (fig.global_transform * fig.skeleton.get_bone_global_pose(hi)).basis * Vector3.BACK
					head_deg = rad_to_deg(atan2(fwd.x, fwd.z))
		_log.store_line("%s\t%d\t%s\t%d\t%.2f\t%s\t%s\t%.2f\t%s\t%s\t%.3f\t%.3f\t%.1f\t%.1f" % [
			"flight" if _flight_only else ("near" if _near else "play"), _frames, _beat,
			drive.view.port.snapshot.tick, d, act_s, ph_s, sp,
			str(drive.view.port.snapshot.player.crouched), str(_has_meat()),
			rx, ry, body_deg, head_deg,
		])


## Pan the play camera gently ahead within normal WASD pan speed so hero and fleeing rabbit
## stay cleanly inside the play-distance frame from grazing through flight to looting.
func _pan_play_camera() -> void:
	var fig: Node3D = drive.view.combat.creatures.get(_rabbit_id)
	var cam: Camera3D = drive.view.camera
	var target: Vector3 = drive.view.player.position
	if fig != null and _beat != "loot_raw_meat":
		target = drive.view.player.position.lerp(fig.position, 0.50)
	var dist: float = cam.distance
	var step: float = dist * float(cam.KEY_PAN_SPEED) * DT
	var cur: Vector3 = cam.look
	var delta := target - cur
	delta.y = 0.0
	if delta.length() > step:
		delta = delta.normalized() * step
	cur += delta
	cur.y = target.y
	cam.look = cur
	var focus: Vector3 = cur + Vector3.UP * float(cam.TARGET_HEIGHT)
	var r := deg_to_rad(float(cam.yaw))
	var p := deg_to_rad(float(cam.pitch))
	var offset := Vector3(sin(r) * cos(p), sin(p), cos(r) * cos(p)) * dist
	cam.look_at_from_position(focus + offset, focus)


## Lock the close-up camera onto the rabbit with zero lag so feet never appear to slide.
func _place_near_camera() -> void:
	var fig: Node3D = drive.view.combat.creatures.get(_rabbit_id)
	if fig == null:
		return
	var cam: Camera3D = drive.view.camera
	cam.attached = false
	var focus := fig.position + Vector3.UP * 0.18
	# Front-side 3/4 view (+48 deg ahead of the flight line) so face, ears, paws, shadow
	# and the hero approaching from behind-left all read cleanly with zero occlusion.
	var yaw := deg_to_rad(float(cam.yaw) + 48.0)
	var pitch := deg_to_rad(20.0)
	var dist := 2.35
	var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * dist
	cam.look_at_from_position(focus + offset, focus)


func _pick_rabbit() -> Dictionary:
	var best := {}
	var best_d := INF
	for row: Dictionary in drive.view.port.objects.get("combatants", []):
		if row.get("kind", "") == "rabbit" and row.get("phase", "") != "fallen":
			var d := _dist_m(row)
			if d < best_d:
				best_d = d
				best = row
	return best


func _rabbit() -> Dictionary:
	for row: Dictionary in drive.view.port.objects.get("combatants", []):
		if row.observed_id == _rabbit_id:
			return row
	return {}


func _dist_m(row: Dictionary) -> float:
	var me: Vector2i = drive.view.port.objects.combatants[0].position
	return Vector2(row.position - me).length() / float(UNIT)


func _toward(row: Dictionary) -> Vector2:
	var me: Vector2i = drive.view.port.objects.combatants[0].position
	var delta := Vector2(row.position - me)
	return delta.normalized() if delta.length() > 1e-4 else Vector2.ZERO


func _has_meat() -> bool:
	for item: Dictionary in drive.view.port.objects.bag.items:
		if item.get("name", "") == MEAT_NAME:
			return true
	return false


func _find_body_pixel(fig: Node3D) -> Vector2:
	var base: Vector2 = drive.view.camera.unproject_position(fig.position + Vector3.UP * 0.12)
	for r: int in [0, 8, 16, 24, 36]:
		for dy: int in [-r, 0, r]:
			for dx: int in [-r, 0, r]:
				var pt := base + Vector2(dx, dy)
				var hit: Dictionary = drive.view.pointer.at(pt)
				if hit.get("kind") == Pointer.BODY and hit.get("id") == _rabbit_id:
					return pt
	return Vector2(INF, INF)
