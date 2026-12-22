extends SceneTree
## Drives the protagonist figure the way the exploration view does, from
## observed positions and headings only, and reads what it shows: clip names,
## phases, bone poses, socket transforms and the events it emits. Expected
## timings come from the motion metadata file, read here independently.

const Figure := preload("res://actor/protagonist_figure.gd")
const META_PATH := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const DT := 1.0 / 60.0
## v1 ran the player at 240 mm per 100 ms tick.
const V1_RUN_MPS := 2.4
## v1's gait (src/view/voxel_gait.gd, step_length) puts one step at 0.48 m
## at 2.4 m/s for the standard body. Its cadence follows from this, not from
## the clip's own 0.5566 m stride.
const V1_STEP_AT_RUN_M := 0.48
const HEADINGS: Array[float] = [0.0, 0.37, 2.05, -2.61, -1.0]

var meta: Dictionary
var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	meta = JSON.parse_string(FileAccess.get_file_as_string(META_PATH))
	var checks: Array[Callable] = [
		_roles_resolve_from_metadata,
		_face_shows_neutral_eyes,
		_stands_at_height_and_faces_heading,
		_footsteps_fire_on_metadata_frames_while_running,
		_nothing_advances_while_paused,
		_planted_feet_do_not_slide_at_any_heading_or_speed,
		_steps_per_metre_match_v1_at_run_speed,
		_sword_hangs_from_weapon_socket,
		_throw_timeline_matches_metadata,
		_throw_markers_fire_at_their_times,
		_throw_cancels_only_after_cancel_open,
		_eyes_stay_open_while_throwing_and_blink_otherwise,
		_slowed_time_replays_the_same_motion,
		_run_to_stop_returns_to_idle,
	]
	for check in checks:
		var failure: String = check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("figure checks ran: %d" % cases)
	if cases != checks.size():
		push_error("only %d of %d figure checks ran" % [cases, checks.size()])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _figure() -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	figure.teleport(Vector3.ZERO, 0.0)
	figure.advance(DT)
	return figure


func _done(figure: Node3D, failure: String) -> String:
	figure.free()
	return failure


func _action(clip: String) -> Dictionary:
	return meta.actions.get(clip, {})


func _event_frame(clip: String, event_name: String) -> float:
	var raw: Variant = _action(clip).events.get(event_name)
	return float(raw.frame) if raw is Dictionary else float(raw)


## Seconds of one stride cycle of the move clip: the looping play window
## (play_range plus the closing frame) split into its stride cycles.
func _cycle_seconds(clip: String) -> float:
	var action := _action(clip)
	var frames: float = action.play_range[1] - action.play_range[0] + 1.0
	return frames / meta.fps / action.stride_cycles


## Runs the figure in a straight line and returns per-frame records.
func _run_line(figure: Node3D, heading: float, speed: float, seconds: float) -> Array[Dictionary]:
	var direction := Vector3(sin(heading), 0.0, cos(heading))
	var records: Array[Dictionary] = []
	var steps: Array[StringName] = []
	var on_step := func(foot: StringName) -> void: steps.append(foot)
	figure.footstep.connect(on_step)
	var position: Vector3 = figure.position
	for i in roundi(seconds / DT):
		var before: Dictionary = figure.observe()
		position += direction * speed * DT
		figure.place(position, heading)
		steps.clear()
		figure.advance(DT)
		records.append({
			"before": before,
			"after": figure.observe(),
			"steps": steps.duplicate(),
			"feet": _feet(figure),
			"ankles": _ankles(figure),
			"position": position,
		})
	figure.footstep.disconnect(on_step)
	return records


func _feet(figure: Node3D) -> Dictionary:
	var skeleton: Skeleton3D = figure.skeleton()
	var out := {}
	for foot: String in ["foot_l", "foot_r"]:
		var socket: Dictionary = meta.vfx_sockets[foot]
		var local := _socket_transform(socket)
		var bone := skeleton.find_bone(socket.bone)
		out[foot] = (skeleton.global_transform * skeleton.get_bone_global_pose(bone) * local).origin
	return out


## World positions of the ankle joints, the point the gait pins to the floor.
func _ankles(figure: Node3D) -> Dictionary:
	var skeleton: Skeleton3D = figure.skeleton()
	var out := {}
	for foot: String in ["foot_l", "foot_r"]:
		out[foot] = (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(foot))).origin
	return out


static func _socket_transform(socket: Dictionary) -> Transform3D:
	var q: Array = socket.godot_quat_xyzw
	var p: Array = socket.godot_position
	return Transform3D(Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()), Vector3(p[0], p[1], p[2]))


func _roles_resolve_from_metadata() -> String:
	var figure := _figure()
	var roles := {&"idle": "", &"move": "", &"throw": ""}
	for role: StringName in roles:
		roles[role] = figure.clip_for(role)
		if _action(roles[role]).is_empty():
			return _done(figure, "role %s names %s, which the metadata lacks" % [role, roles[role]])
	if not _action(roles[&"idle"]).loop or not _action(roles[&"move"]).loop:
		return _done(figure, "idle and move must be loops in the metadata")
	var move := _action(roles[&"move"])
	if not move.events.has("footstep_l") or not move.events.has("footstep_r") or move.stride_cycles < 1:
		return _done(figure, "move clip lacks footstep events or stride cycles")
	var throw := _action(roles[&"throw"])
	if throw.loop or not throw.events.has("contact") or not throw.events.has("cancel_open"):
		return _done(figure, "throw clip should be a one-shot with contact and cancel_open")
	if figure.observe().clip != roles[&"idle"]:
		return _done(figure, "a placed figure should stand in %s, shows %s" % [roles[&"idle"], figure.observe().clip])
	return _done(figure, "")


func _face_shows_neutral_eyes() -> String:
	var figure := _figure()
	var skeleton: Skeleton3D = figure.skeleton()
	for bone: String in ["ko_eyes", "brow_angry", "brow_fear", "eyes_happy"]:
		var scale := skeleton.get_bone_pose_scale(skeleton.find_bone(bone))
		if scale.length() > 0.01:
			return _done(figure, "%s should be hidden in the neutral face, scale %s" % [bone, scale])
	figure.advance(0.0)
	var lids := skeleton.get_bone_pose_scale(skeleton.find_bone("eyelids"))
	if figure.observe().blink == 0.0 and not lids.is_equal_approx(Vector3(1.0, 1.0, 0.005)):
		return _done(figure, "open eyelids should have scale (1, 1, 0.005), got %s" % lids)
	var details: Node = figure.find_child("FaceDetails", true, false)
	if details == null or not details.get_parent() is BoneAttachment3D or details.get_parent().bone_name != "head":
		return _done(figure, "face details should hang from the head bone")
	return _done(figure, "")


func _stands_at_height_and_faces_heading() -> String:
	var figure := _figure()
	for heading: float in HEADINGS:
		var spot := Vector3(3.0, 1.25 + heading * 0.1, -2.0)
		figure.teleport(spot, heading)
		figure.advance(DT)
		if not figure.global_position.is_equal_approx(spot):
			return _done(figure, "figure stands at %s, not %s" % [figure.global_position, spot])
		var forward: Vector3 = figure.body().global_basis.z.normalized()
		var expected := Vector3(sin(heading), 0.0, cos(heading))
		if forward.distance_to(expected) > 0.001:
			return _done(figure, "heading %.2f shows forward %s" % [heading, forward])
		var feet := _feet(figure)
		for foot: String in feet:
			if absf(feet[foot].y - spot.y) > 0.03:
				return _done(figure, "%s is %.3f m off the ground at height %.2f" % [foot, feet[foot].y - spot.y, spot.y])
	return _done(figure, "")


func _footsteps_fire_on_metadata_frames_while_running() -> String:
	var move := "Run_Forward"
	var period := _cycle_seconds(move)
	var contacts := {
		&"foot_l": _event_frame(move, "footstep_l") / meta.fps,
		&"foot_r": _event_frame(move, "footstep_r") / meta.fps,
	}
	var figure := _figure()
	var records := _run_line(figure, 0.83, V1_RUN_MPS, 3.0)
	var heard: Array[StringName] = []
	for record in records:
		for foot: StringName in record.steps:
			heard.append(foot)
			var from: float = record.before.phase
			var to: float = record.after.phase
			if record.before.clip != move:
				continue
			if to < from:
				to += period * _action(move).stride_cycles
			var at: float = contacts[foot]
			var crossed := at + floorf((to - at) / period) * period
			if not (crossed > from - 0.0001 and crossed <= to + 0.0001):
				return _done(figure, "%s fired between phases %.4f and %.4f, its frame is at %.4f" % [foot, from, to, at])
	if heard.size() < 6:
		return _done(figure, "running 3 s at 2.4 m/s gave only %d footsteps" % heard.size())
	for i in range(1, heard.size()):
		if heard[i] == heard[i - 1]:
			return _done(figure, "footsteps should alternate, heard %s" % [heard])
	return _done(figure, "")


func _nothing_advances_while_paused() -> String:
	var figure := _figure()
	_run_line(figure, -1.3, V1_RUN_MPS, 1.0)
	figure.paused = true
	var frozen: Dictionary = figure.observe()
	var pose := _feet(figure)
	var records := _run_line(figure, -1.3, V1_RUN_MPS, 2.0)
	for record in records:
		if not record.steps.is_empty():
			return _done(figure, "a footstep fired while paused")
		if record.after.phase != frozen.phase or record.after.clip != frozen.clip or record.after.blink != frozen.blink:
			return _done(figure, "the figure moved on while paused: %s then %s" % [frozen, record.after])
	var still := _feet(figure)
	for foot: String in pose:
		var drift: Vector3 = (still[foot] - figure.global_position) - (pose[foot] - frozen.position)
		if drift.length() > 0.0001:
			return _done(figure, "%s moved %s relative to the body while paused" % [foot, drift])
	figure.paused = false
	var resumed := _run_line(figure, -1.3, V1_RUN_MPS, 1.0)
	if resumed.all(func(r: Dictionary) -> bool: return r.steps.is_empty()):
		return _done(figure, "footsteps did not resume after the pause")
	return _done(figure, "")


## While a foot is down (its ankle no higher than standing height), the ankle
## does not move over the ground, whatever the heading and speed. (The sole
## socket may still roll about it as the heel lifts.)
func _planted_feet_do_not_slide_at_any_heading_or_speed() -> String:
	var skeleton_probe := _figure()
	var sk: Skeleton3D = skeleton_probe.skeleton()
	var down := sk.get_bone_global_rest(sk.find_bone("foot_l")).origin.y + 0.0015
	skeleton_probe.free()
	var stances := 0
	for speed: float in [1.2, V1_RUN_MPS, 3.0]:
		for heading: float in HEADINGS:
			var figure := _figure()
			var records := _run_line(figure, heading, speed, 3.0)
			for foot: String in ["foot_l", "foot_r"]:
				var start := Vector3.INF
				var frames := 0
				for record in records.slice(60):
					var at: Vector3 = record.ankles[foot]
					if at.y > down:
						stances += 1 if frames >= 3 else 0
						start = Vector3.INF
						frames = 0
						continue
					if start == Vector3.INF:
						start = at
					frames += 1
					var slide := Vector2(at.x - start.x, at.z - start.z).length()
					if slide > 0.002:
						return _done(figure, "%s slid %.4f m while down at %.1f m/s heading %.2f" % [foot, slide, speed, heading])
			figure.free()
	print("planted stances checked: %d" % stances)
	return "" if stances > 60 else "only %d planted stances were checked" % stances


func _steps_per_metre_match_v1_at_run_speed() -> String:
	for heading: float in HEADINGS:
		var figure := _figure()
		var seconds := 5.0
		var records := _run_line(figure, heading, V1_RUN_MPS, seconds)
		var counted := 0
		for record in records.slice(60):
			counted += record.steps.size()
		var metres := V1_RUN_MPS * (seconds - 1.0)
		var expected := metres / V1_STEP_AT_RUN_M
		if absf(counted - expected) > 1.5:
			return _done(figure, "heading %.2f: %d steps over %.1f m, v1 takes %.1f" % [heading, counted, metres, expected])
		figure.free()
	return ""


func _sword_hangs_from_weapon_socket() -> String:
	var socket: Dictionary = meta.runtime_sockets.weapon
	var figure := _figure()
	figure.wear({"hand": "sword", "body": ""})
	figure.advance(DT)
	var sword: Node3D = figure.weapon()
	var mount := sword.get_parent()
	if not mount is BoneAttachment3D or mount.bone_name != socket.bone:
		return _done(figure, "the sword should hang from bone %s" % socket.bone)
	var local := _socket_transform(socket)
	if not sword.transform.is_equal_approx(local):
		return _done(figure, "sword offset %s differs from the socket %s" % [sword.transform, local])
	_run_line(figure, 2.2, V1_RUN_MPS, 0.7)
	var skeleton: Skeleton3D = figure.skeleton()
	var hand := skeleton.get_bone_global_pose(skeleton.find_bone(socket.bone))
	var expected := skeleton.global_transform * hand * local
	if sword.global_transform.origin.distance_to(expected.origin) > 0.001:
		return _done(figure, "while running the sword is at %s, the hand socket at %s" % [sword.global_transform.origin, expected.origin])
	return _done(figure, "")


func _throw_timeline_matches_metadata() -> String:
	var clip := "Attack_Throw"
	var action := _action(clip)
	var rate: float = meta.fps * action.get("playback_speed", 1.0)
	var first: float = action.play_range[0]
	var figure := _figure()
	var timeline: Dictionary = figure.throw_timeline()
	if timeline.clip != clip:
		return _done(figure, "throw plays %s" % timeline.clip)
	var duration: float = (action.play_range[1] - first) / rate
	if absf(timeline.duration - duration) > 0.000001:
		return _done(figure, "throw lasts %.4f s, metadata says %.4f s" % [timeline.duration, duration])
	if timeline.markers.size() != action.events.size():
		return _done(figure, "markers %s against events %s" % [timeline.markers.keys(), action.events.keys()])
	for name: String in action.events:
		var at := (_event_frame(clip, name) - first) / rate
		if absf(float(timeline.markers.get(name, -1.0)) - at) > 0.000001:
			return _done(figure, "%s at %.4f s, metadata says %.4f s" % [name, timeline.markers.get(name), at])
	return _done(figure, "")


## Each marker fires on the first frame that shows the throw at or past its
## time, never earlier and never more than one frame later.
func _throw_markers_fire_at_their_times() -> String:
	var figure := _figure()
	var timeline: Dictionary = figure.throw_timeline()
	var speed: float = _action(timeline.clip).get("playback_speed", 1.0)
	var fired := {}
	var ended: Array[bool] = []
	figure.throw_marker.connect(
		func(name: StringName) -> void: fired[String(name)] = figure.observe().phase / speed
	)
	figure.throw_ended.connect(func(completed: bool) -> void: ended.append(completed))
	if not figure.throw():
		return _done(figure, "an idle figure refused to throw")
	if figure.throw():
		return _done(figure, "a second throw was accepted while the first was pending")
	var step := 1.0 / 120.0
	var clips := {}
	for i in roundi((timeline.duration + 1.0) / step):
		figure.advance(step)
		clips[figure.observe().clip] = true
	if not clips.has(timeline.clip):
		return _done(figure, "the throw clip never showed")
	for name: String in timeline.markers:
		if not fired.has(name):
			return _done(figure, "marker %s never fired" % name)
		var late: float = fired[name] - float(timeline.markers[name])
		if late < -0.000001 or late > step + 0.000001:
			return _done(figure, "%s fired showing %.4f s, %.4f s after its time" % [name, fired[name], late])
	if ended != [true]:
		return _done(figure, "the throw should end once, completed, got %s" % [ended])
	if figure.observe().clip != figure.clip_for(&"idle"):
		return _done(figure, "after the throw the figure shows %s" % figure.observe().clip)
	return _done(figure, "")


## Moving from halfway to cancel_open does not cut the throw; the first frame
## after the throw has shown cancel_open does.
func _throw_cancels_only_after_cancel_open() -> String:
	var figure := _figure()
	var timeline: Dictionary = figure.throw_timeline()
	var speed: float = _action(timeline.clip).get("playback_speed", 1.0)
	var cancel_at: float = timeline.markers.cancel_open
	var ended: Array[bool] = []
	figure.throw_ended.connect(func(completed: bool) -> void: ended.append(completed))
	figure.throw()
	var shown := 0.0
	var position: Vector3 = figure.position
	for i in roundi(timeline.duration / DT) + 2:
		if shown > cancel_at * 0.5:
			position += Vector3.FORWARD * V1_RUN_MPS * DT
			figure.place(position, PI)
		figure.advance(DT)
		if not ended.is_empty():
			break
		if figure.observe().clip == timeline.clip:
			shown = figure.observe().phase / speed
	if ended != [false]:
		return _done(figure, "moving should cancel the throw, got %s" % [ended])
	if shown < cancel_at - 0.000001 or shown > cancel_at + DT * speed + 0.000001:
		return _done(figure, "the throw was cut after showing %.3f s; cancel_open is at %.3f s" % [shown, cancel_at])
	if figure.observe().clip != figure.clip_for(&"move"):
		return _done(figure, "a cancelled throw should give way to running, shows %s" % figure.observe().clip)
	return _done(figure, "")


func _eyes_stay_open_while_throwing_and_blink_otherwise() -> String:
	var figure := _figure()
	var blinked := false
	for i in roundi(10.0 / DT):
		figure.advance(DT)
		blinked = blinked or figure.observe().blink > 0.5
	if not blinked:
		return _done(figure, "no blink in 10 s of standing")
	for attempt in 6:
		figure.throw()
		while figure.observe().throwing:
			figure.advance(DT)
			if figure.observe().blink != 0.0:
				return _done(figure, "the eyes blinked during the throw")
	return _done(figure, "")


## At time scale 0.5, each wall-clock frame of DT shows what normal speed shows
## after DT / 2: the run, the throw, its markers, footsteps and blinks.
func _slowed_time_replays_the_same_motion() -> String:
	var normal := _figure()
	var slowed := _figure()
	slowed.time_scale = 0.5
	var heading := 1.9
	var direction := Vector3(sin(heading), 0.0, cos(heading))
	var heard := [[], []]
	normal.footstep.connect(func(foot: StringName) -> void: heard[0].append(foot))
	slowed.footstep.connect(func(foot: StringName) -> void: heard[1].append(foot))
	normal.throw_marker.connect(func(name: StringName) -> void: heard[0].append(name))
	slowed.throw_marker.connect(func(name: StringName) -> void: heard[1].append(name))
	var compared := 0
	var world := Vector3.ZERO
	for i in 900:
		var standing := i >= 300 and i < 600
		if i == 330:
			normal.throw()
			slowed.throw()
		if not standing:
			world += direction * V1_RUN_MPS * DT * 0.5
		normal.place(world, heading)
		slowed.place(world, heading)
		normal.advance(DT * 0.5)
		slowed.advance(DT)
		var a: Dictionary = normal.observe()
		var b: Dictionary = slowed.observe()
		if a.clip != b.clip or absf(a.phase - b.phase) > 0.000001 or absf(a.blink - b.blink) > 0.000001:
			return _done(normal, _done(slowed, "frame %d: normal %s, half speed %s" % [i, a, b]))
		var fa := _feet(normal)
		var fb := _feet(slowed)
		for foot: String in fa:
			if fa[foot].distance_to(fb[foot]) > 0.00001:
				return _done(normal, _done(slowed, "frame %d: %s differs by %f m" % [i, foot, fa[foot].distance_to(fb[foot])]))
		compared += 1
	if heard[0] != heard[1] or heard[0].count(&"contact") != 1 or not heard[0].has(&"foot_l"):
		return _done(normal, _done(slowed, "events differ or are missing: %s / %s" % heard))
	print("time scale frames compared: %d" % compared)
	return _done(normal, _done(slowed, ""))


func _run_to_stop_returns_to_idle() -> String:
	var figure := _figure()
	_run_line(figure, 0.4, V1_RUN_MPS, 1.5)
	if figure.observe().clip != figure.clip_for(&"move"):
		return _done(figure, "running shows %s" % figure.observe().clip)
	var seen := {}
	for i in 60:
		figure.advance(DT)
		seen[figure.observe().clip] = true
	if figure.observe().clip != figure.clip_for(&"idle") or figure.observe().moving:
		return _done(figure, "after stopping the figure shows %s" % [figure.observe()])
	var feet := _feet(figure)
	for foot: String in feet:
		if absf(feet[foot].y - figure.global_position.y) > 0.03:
			return _done(figure, "%s did not settle on the ground after stopping" % foot)
	return _done(figure, "")
