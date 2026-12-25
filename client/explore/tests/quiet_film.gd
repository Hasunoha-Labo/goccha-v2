extends SceneTree
## Offscreen film, with its sound, of a body that gets down, keeps low and gets up again (#120), in
## scale armor and on open ground: from the game's own place, and the same once more from near.
## Through tools/offscreen/run.sh, with `--write-movie /out/walk.avi --fixed-fps 50` before `--`.
## After it: --label=<what stands in the picture>, --solo for the steps alone, without the place
## they sound in, and --near for that part alone.
## The film begins at a white picture and the click in it, by which the two can be laid together.
## /out/log.tsv has a line for that picture and each after it, with how high both soles are [mm].

const Driver := preload("res://explore/tests/driver.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Footfall := preload("res://actor/tests/footfall_test.gd")
const Style := preload("res://explore/ui/ui_style.gd")
const FPS := 50
## The pitch and distance of the camera of each part.
const PARTS := {"game": [39.0, 15.5], "near": [14.0, 4.0]}
## What is done one after the other: the key held and for how long [s], or V struck first. Right and
## left go along the picture, up and down away from the camera and towards it.
const WAY := [[0, 0.2], [KEY_RIGHT, 0.6], [0, 0.2], [KEY_V, 0.5], [KEY_LEFT, 2.3], [KEY_UP, 0.9], [KEY_DOWN, 1.9],
		[0, 0.8], [KEY_V, 0.6]]
## Where it is done from, against where the journey starts [m].
const FROM := Vector2(5.0, -3.6)

var drive: Driver
var view: Node3D
var fight: RealFight
var _log: FileAccess
var _part := "clap"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("picture\tpart\ttick\tx\ty\tspeed\tclip\tstep_m\tsteps\tstep_db\treach\tleft\tright\tfoes")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	RenderingServer.render_loop_enabled = false
	var failure := await _play()
	RenderingServer.render_loop_enabled = true
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_QUIET_FILM_OK")
	quit()


func _play() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		failure = await fight.kill()
	if failure != "":
		return failure
	_quiet_place(OS.get_cmdline_user_args().has("--solo"))
	_write_label()
	var from := drive.here() + FROM
	for part: String in PARTS:
		if part != "near" and OS.get_cmdline_user_args().has("--near"):
			continue
		RenderingServer.render_loop_enabled = false
		failure = _go(from)
		if failure != "":
			return failure
		view.camera.yaw = 0.0
		view.camera.pitch = PARTS[part][0]
		view.camera.distance = PARTS[part][1]
		for i in FPS:
			drive.frame(1.0 / FPS)
		if _part == "clap":
			await _clap()
		_part = part
		for row: Array in WAY:
			var key: Key = row[0]
			if key == KEY_V:
				drive.tap(key)
			elif key != 0:
				drive.hold(key, true)
			await _film(roundi(float(row[1]) * FPS))
			if key != 0 and key != KEY_V:
				drive.hold(key, false)
	return ""


## No music, which three films laid one after the other would cut in three.
func _quiet_place(solo: bool) -> void:
	var sounds: Node = view.sounds
	for loop: RefCounted in sounds._tunes + (sounds._beds if solo else []):
		loop.player.bus = _muted()
	if solo:
		for voice: Node in sounds._distant.find_children("*", "AudioStreamPlayer", true, false):
			voice.bus = _muted()


static func _muted() -> StringName:
	if AudioServer.get_bus_index("Muted") < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, "Muted")
		AudioServer.set_bus_mute(AudioServer.bus_count - 1, true)
	return &"Muted"


func _write_label() -> void:
	for told in OS.get_cmdline_user_args():
		if told.begins_with("--label="):
			var layer := CanvasLayer.new()
			layer.layer = 100
			var label := Label.new()
			label.text = told.trim_prefix("--label=")
			label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
			label.grow_horizontal = Control.GROW_DIRECTION_BOTH
			label.position.y = 24
			label.add_theme_font_override("font", Style.bold_font())
			label.add_theme_font_size_override("font_size", 30)
			label.add_theme_color_override("font_outline_color", Style.INK)
			label.add_theme_constant_override("outline_size", 8)
			layer.add_child(label)
			root.add_child(layer)


func _clap() -> void:
	# Whatever is done before the first of these is over before the next picture is drawn.
	await process_frame
	var layer := CanvasLayer.new()
	layer.layer = 101
	var white := ColorRect.new()
	white.size = root.get_visible_rect().size
	layer.add_child(white)
	root.add_child(layer)
	var click := AudioStreamWAV.new()
	click.mix_rate = 44100
	var data := PackedByteArray()
	for i in 400:
		data.append(100 if i / 20 % 2 == 0 else 156)
	click.data = data
	var voice := AudioStreamPlayer.new()
	voice.stream = click
	root.add_child(voice)
	voice.play()
	await _film(1)
	layer.free()
	await _film(FPS)


func _film(frames: int) -> void:
	RenderingServer.render_loop_enabled = true
	for i in frames:
		drive.frame(1.0 / FPS)
		_note()
		await process_frame


func _note() -> void:
	var player: Dictionary = view.port.snapshot.player
	var heard: Dictionary = view.sounds.observe()
	var shown: Dictionary = view.player.observe()
	var ground: float = view.player.global_position.y
	var soles := Footfall.soles(view.player).map(func(high: float) -> float: return (high - ground) * 1000.0)
	var foes: Array = view.port.objects.combatants.filter(func(row: Dictionary) -> bool: return row.observed_id != 0).map(
			func(row: Dictionary) -> String: return "%d:%.1f,%.1f:%s" % [row.observed_id, row.position.x / 1024.0,
					row.position.y / 1024.0, row.phase])
	_log.store_line("%d\t%s\t%d\t%.2f\t%.2f\t%.2f\t%s\t%.3f\t%d\t%.1f\t%.2f\t%.1f\t%.1f\t%s" % [Engine.get_process_frames(), _part,
			view.port.snapshot.tick, player.position.x / 1024.0, player.position.y / 1024.0, shown.ground_speed, shown.clip,
			shown.step_length, heard.steps, heard.last_step.get("volume_db", 0.0), view.port.own_reach().get("reach", 0.0),
			soles[0], soles[1], " ".join(foes)])


func _go(place: Vector2) -> String:
	if not view.port.move_to(Vector3(place.x, 0, place.y)):
		return "the walk to %s was refused" % place
	for i in 3000:
		drive.frame(1.0 / FPS)
		if view.port.snapshot.player.destination == null:
			for j in 20:
				drive.frame(1.0 / FPS)
			return "" if drive.here().distance_to(place) < 0.3 else "stood at %s, not at %s" % [drive.here(), place]
	return "never came to %s" % place
