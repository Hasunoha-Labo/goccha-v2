extends "res://wildlife/tests/wildlife_film.gd"
## Films how birds use their wings (#265): each stands, takes off, is in the air, comes down and shuts them; one that does not fly beats them where
## it stands. As it is now goes beside as it was, on the same way at the same time.
##
##   bash tools/offscreen/run.sh build/wildlife/<name> res://wildlife/tests/wings_film.gd -- [<kind>]... --view=play|near
##
## What was is read from res://wildlife/tests/_today/ (catalog.json and bodies/*.glb of another version, with an empty .gdignore beside them), which
## is never committed. Without it only what is now is filmed. Writes /out/<kind>_<view>.mp4.

const Film := preload("res://explore/tests/film.gd")
const Rhythm := preload("res://wildlife/rhythm.gd")
const TODAY := "res://wildlife/tests/_today/"
const NAMES := ["今", "新"]
## Of what flies: [what, until, climbs m/s, turns degrees a second]. Then it comes down, brakes, and stands for as long as ``STANDS`` [s].
const FLIGHT := [["rest", 0.6, 0.0, 0.0], ["fly", 2.3, 0.55, 0.0], ["fly", 4.1, 0.0, -24.0]]
const STANDS := 0.9
## A hen flaps in the third thing it does: from a little before that on, for so long.
const FLAPS := [2, 3.4]
const SETS_OFF := 0.45


## One bird of one version on its way.
class Bird:
	extends RefCounted
	var row: Dictionary
	var node: Node3D
	var bones: Skeleton3D
	var motions := {}
	var wings := Rhythm.Wings.new()
	var clip := "rest"
	var at := Vector3.ZERO
	var heading := 0.0
	var roll := 0.0
	var lift := 0.0
	var _in := 0.0
	var _left := ["rest", 0.0]
	var _faded := FADE
	var _since := 0.0
	var _speed := 0.0
	var _climb := 0.0
	var _turn := 0.0
	var _high := 0.0
	var _braked := 0.0

	func _init(one: Dictionary, body: Node3D) -> void:
		row = one
		node = body
		var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
		for name: String in row.motions:
			motions[name] = player.get_animation(name)
		player.active = false
		bones = node.find_children("*", "Skeleton3D", true, false)[0]

	func play(name: String, from := 0.0, fade := FADE) -> void:
		if name == clip:
			return
		_left = [clip, _in]
		if clip == "settle":
			fade = 0.0
		if name != "settle":
			_high = lift
			_braked = 0.0
		clip = name
		_in = from
		_faded = 0.0 if fade > 0.0 else FADE

	func _show(name: String, now: float, delta: float, share := 1.0) -> void:
		var motion: Dictionary = row.motions[name]
		var long := float(motion.seconds)
		now = minf(now, long) if motion.get("once", false) else fmod(now, long)
		if name == "fly" and motion.has("wings"):
			var needs := Rhythm.needed(motion.wings, float(motion.speed_mps), 0.0, _climb, _turn)
			var beat := wings.shown(Rhythm.beating(3, _since, needs, long), delta)
			Rhythm.show(bones, motions.glide, fmod(now, float(row.motions.glide.seconds)), share)
			Rhythm.show(bones, motions.fly, fposmod(beat[1], 1.0) * long, share * beat[0])
		else:
			Rhythm.show(bones, motions[name], now, share)

	func go(delta: float, climbs: float, turns: float) -> void:
		var flies := clip == "fly"
		_since += delta if flies else 0.0
		_in += delta
		_faded += delta
		_braked += delta
		var own := float(row.motions.fly.speed_mps) if row.motions.has("fly") else 0.0
		if flies:
			_speed = move_toward(_speed, own, own * delta / SETS_OFF)
			_climb = move_toward(_climb, climbs, delta * 2.0)
			_turn = move_toward(_turn, deg_to_rad(turns), delta * 1.2)
			lift = maxf(0.0, lift + _climb * delta)
		else:
			_climb = 0.0
			_turn = move_toward(_turn, 0.0, delta * 1.2)
			_speed = own * maxf(0.0, 1.0 - _braked / BRAKE) if clip in ["alight", "settle"] else 0.0
			lift = _high * pow(1.0 - minf(_braked / BRAKE, 1.0), 2.0) if clip in ["alight", "settle"] else 0.0
		heading += _turn * delta
		roll = lerpf(roll, clampf(-1.1 * _turn, -0.6, 0.6), 0.12)
		at += Vector3(sin(heading), 0.0, cos(heading)) * _speed * delta
		if _faded < FADE:
			_show(_left[0], _left[1] + _faded, 0.0)
		_show(clip, _in, delta, minf(1.0, _faded / FADE))


var _labels: Array[Label] = []


func _run() -> void:
	for word in OS.get_cmdline_user_args():
		if word.begins_with("--view="):
			_views = [word.get_slice("=", 1)]
		elif not word.begins_with("--"):
			_wanted.append(word)
	RenderingServer.render_loop_enabled = false
	_open()
	RenderingServer.render_loop_enabled = true
	for text: String in NAMES:
		var label: Label = _title.duplicate()
		label.text = text
		_title.get_parent().add_child(label)
		_labels.append(label)
	for id in _wanted:
		for shot: String in _views:
			if _failure == "":
				await _wings(id, shot == "near")
	await drive.dispose()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	print("GOCCHA_WINGS_FILM_OK")
	quit()


static func _was(id: String) -> Bird:
	if not FileAccess.file_exists(TODAY + "catalog.json"):
		return null
	var list: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TODAY + "catalog.json"))
	var row: Dictionary = list.kinds.filter(func(kind: Dictionary) -> bool: return kind.id == id)[0].bodies[0]
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(TODAY + str(row.file), state) != OK:
		return null
	return Bird.new(row, document.generate_scene(state, FPS))


## What it does, frame by frame: [motion, climbs, turns]. Both versions go by the plan of what is now, so that they stay beside each other.
static func _plan(row: Dictionary) -> Array:
	var out := []
	if not row.motions.has("fly"):
		for i in roundi(FLAPS[1] * FPS):
			out.append(["rest", 0.0, 0.0])
		return out
	var lift := 0.0
	for part: Array in FLIGHT:
		while out.size() < roundi(part[1] * FPS):
			out.append([part[0], part[2], part[3]])
			lift += part[2] / FPS if part[0] == "fly" else 0.0
	var down := SLOPE * float(row.motions.fly.speed_mps)
	var brakes := down * BRAKE / 2.0
	for i in maxi(0, roundi((lift - brakes) / down * FPS)):
		out.append(["fly", -down, 0.0])
	var before := 0.0
	if row.motions.has("settle"):
		before = float(row.motions.settle.contacts[0].start) * float(row.motions.settle.seconds)
	for i in roundi((BRAKE - before) * FPS):
		out.append(["alight", 0.0, 0.0])
	if row.motions.has("settle"):
		for i in roundi(float(row.motions.settle.seconds) * FPS):
			out.append(["settle", 0.0, 0.0])
	for i in roundi(STANDS * FPS):
		out.append(["rest", 0.0, 0.0])
	return out


func _wings(id: String, near: bool) -> void:
	var row: Dictionary = Wildlife.row(id)
	var birds: Array[Bird] = [Bird.new(row, Wildlife.body(id))]
	var was := _was(id)
	if was:
		birds.push_front(was)
	var size: Array = row.size_m
	var length := maxf(size[0], maxf(size[1], size[2]))
	var flies: bool = row.motions.has("fly")
	var right := _across()
	var back := Vector3(right.z, 0, -right.x)
	# Across the picture and towards the camera, so that both the wings and the side of the body are seen.
	# One that beats its wings where it stands is seen from before.
	var heading := atan2(right.x, right.z) - deg_to_rad(38.0 if flies else 66.0)
	var way := Vector3(sin(heading), 0.0, cos(heading))
	var apart := (2.1 if flies else 1.7) * length
	var plan := _plan(row)
	var from := _spot - way * (float(row.motions.fly.speed_mps) * 2.2 if flies else 0.0)
	var level := []
	for k in birds.size():
		view.add_child(birds[k].node)
		birds[k].heading = heading
		birds[k].at = from + (right * (k - 0.5) * apart if birds.size() > 1 else Vector3.ZERO)
		if not flies:
			birds[k]._in = float(birds[k].row.motions.rest.cuts[FLAPS[0]])
		level.append(_on(birds[k].at).y)
	view.player.position = _on(from - right * (1.2 * apart + 0.5) + back * 0.3)
	_title.text = Wildlife.kind(id).name_ja
	_labels[0].visible = birds.size() > 1
	var film := Film.new(FPS, false, "%s/%s_%s.mp4" % [OUT, id, "near" if near else "play"])
	var eye := (birds[0].at + birds[-1].at) / 2.0
	var high := level[0] as float
	for frame: Array in plan:
		var middle := Vector3.ZERO
		for k in birds.size():
			var bird := birds[k]
			var part: String = frame[0]
			# A version without a motion of its own to set its feet down goes on hovering until it stands, and then crossfades.
			if part == "settle" and not bird.row.motions.has("settle"):
				part = "alight" if bird.clip == "alight" and bird._braked < BRAKE else "rest"
			bird.play(part)
			bird.go(1.0 / FPS, frame[1], frame[2])
			var ground := _on(bird.at).y
			level[k] = lerpf(level[k], ground, 0.08)
			bird.node.position = Vector3(bird.at.x, lerpf(ground, level[k], minf(1.0, 3.0 * bird.lift)) + bird.lift, bird.at.z)
			bird.node.rotation = Vector3(0.0, bird.heading, bird.roll)
			middle += bird.node.position / birds.size()
		eye = eye.lerp(Vector3(middle.x, 0.0, middle.z), 0.6) if frame != plan[0] else middle
		high = lerpf(high, middle.y, 0.2)
		var tall := (float(row.low_m[1]) + float(row.high_m[1])) / 2.0
		_look(_on(eye), maxf(1.4, 5.4 * length) if near else PLAY, -45.0, 22.0 if near else 39.0, high - _on(eye).y + tall)
		for k in birds.size():
			_labels[k + 2 - birds.size()].position = view.camera.unproject_position(birds[k].node.position + Vector3.UP * (float(row.high_m[1]) + 0.55 * length)) - Vector2(14, 20)
		view.terrain.run_wind(1.0 / FPS)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
	for bird in birds:
		bird.node.free()
	var wrong := film.finish(_failure)
	if wrong != "":
		_failure = wrong
	print("video frames: %s %d at %d fps" % [id, plan.size(), FPS])
