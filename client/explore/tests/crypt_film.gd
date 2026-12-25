extends SceneTree
## Offscreen film of the way through a crypt of several floors in the game a player starts: in at
## the entrance, over both flights of stairs down to the last floor and its hall, and out by the
## back way. Only the stretches with something of that in view are drawn; the rest is walked too.
## Writes the film as film.gd does and a still at each stop, /out/*.png. Through tools/offscreen/run.sh.
## With `-- stills` it draws and writes the stills alone, in a fraction of the time, each from near too.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const FPS := 30
const DOWN := CryptByStart.DOWN
## The middle floor's back way out, from its stairs down.
## It passes stone that gives way.
const TO_THE_LADDER: Array[Vector2] = [Vector2(35.5, 11.5), Vector2(37.5, 14.5), Vector2(40.5, 14.5), Vector2(40.5, 13.5)]

var drive: Driver
var film := Film.new(FPS)
var stills := OS.get_cmdline_user_args().has("stills")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = DirAccess.create_temp("crypt").get_current_dir().path_join("journey")
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	var failure := await _play()
	RenderingServer.render_loop_enabled = true
	if not stills:
		failure = film.finish(failure)
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_%s_OK" % (get_script() as Script).resource_path.get_file().get_basename().to_upper())
	quit()


func _play() -> String:
	var failure := await _enter()
	if failure == "":
		failure = await _through()
	return failure


## From the start of the journey down the entrance.
func _enter() -> String:
	RenderingServer.render_loop_enabled = false
	var port: RefCounted = drive.view.port
	var failure := PastCreature.walk(drive, Vector2(drive.here().x, port.landmark_point().z + 4.0))
	var gate := Driver.nearest_gate(port)
	if failure == "" and not gate.is_empty():
		failure = drive.walk_to(Vector2(gate.position) / GocchaExplore.UNITS_PER_TILE, func() -> String: return "")
	if failure != "" or not port.stairs.available:
		return "no way in: " + failure
	await _stand("1_entrance", 0.6)
	await _take(KEY_PERIOD)
	return ""


func _through() -> String:
	await _stand("2_first_floor", 1.0)
	var failure := await _walk(DOWN[0], 2)
	if failure == "":
		await _stand("3_stairs_down", 0.8)
		await _take(KEY_PERIOD)
		await _stand("4_second_floor", 1.0)
		failure = await _walk(DOWN[1], 3)
	if failure == "":
		await _stand("5_stairs_down", 0.8)
		await _take(KEY_PERIOD)
		await _stand("6_last_floor", 0.8)
		failure = await _walk(DOWN[2].slice(0, 3), INF)
	if failure == "":
		await _stand("7_hall", 0.5)
		failure = await _walk(DOWN[2].slice(3), 1)
	if failure == "":
		await _stand("8_chest", 0.8)
		var back: Array = DOWN[2].slice(0, -1)
		back.reverse()
		failure = await _walk(back + [Vector2(31.5, 9.5)], INF)
	if failure == "":
		await _take(KEY_COMMA)
		failure = await _walk(TO_THE_LADDER.slice(0, 2), INF)
	if failure == "":
		await _stand("9_failing_stone", 0.8)
		failure = await _walk(TO_THE_LADDER.slice(2), 1)
	if failure == "":
		await _stand("9_ladder", 0.8)
		await _take(KEY_COMMA)
		await _stand("10_outside", 1.2)
		if drive.view.port.is_below():
			return "the ladder did not lead out"
		failure = await _beside_the_shaft()
	return failure


## Two cells away from the way out, seen from the turn the camera begins with and from the far side.
func _beside_the_shaft() -> String:
	var from: Vector2 = drive.here()
	var failure := "no ground beside the shaft"
	for side: Vector2 in [Vector2(2, 1), Vector2(-2, 1), Vector2(2, -1), Vector2(-2, -1)]:
		failure = await _walk([from + side], INF)
		if failure == "":
			break
	for turn: Array in [["11_shaft", 45.0], ["12_shaft_behind", 225.0]]:
		if failure == "":
			var off := wrapf(turn[1] - drive.view.camera.yaw, -180.0, 180.0)
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-off / Driver.DEGREES_PER_PIXEL, 0.0))
			await _stand(turn[0], 1.0)
	return failure


## Each leg of `way`, drawn from the leg `from` on.
func _walk(way: Array, from: float) -> String:
	for i in way.size():
		RenderingServer.render_loop_enabled = i >= from and not stills
		var at: Vector2 = way[i]
		if not drive.view.port.move_to(Vector3(at.x, 0, at.y)):
			return "the walk to %s was refused" % at
		await _frame()
		while drive.view.port.snapshot.player.destination != null:
			await _frame()
		if drive.here().distance_to(at) > 0.1:
			return "stuck at %s on the way to %s" % [drive.here(), at]
	return ""


func _stand(name: String, seconds: float) -> void:
	RenderingServer.render_loop_enabled = not stills
	for i in roundi(seconds * FPS):
		await _frame()
	RenderingServer.render_loop_enabled = true
	for i in 2 if stills else 0:
		await RenderingServer.frame_post_draw
	print("%s at %s, picture %d" % [name, drive.here(), film.frames])
	root.get_texture().get_image().save_png("/out/%s.png" % name)
	if stills:
		# From as near as a player may look.
		var camera: Camera3D = drive.view.camera
		var from: float = camera.distance
		camera.distance = camera.DISTANCE_RANGE.x
		for i in 2:
			await _frame()
		root.get_texture().get_image().save_png("/out/%s_close.png" % name)
		camera.distance = from
	RenderingServer.render_loop_enabled = not stills


func _take(code: Key) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = code
		key.shift_pressed = true
		key.unicode = 62 if code == KEY_PERIOD else 60
		key.pressed = pressed
		root.push_input(key)
	await _frame()


func _frame() -> void:
	drive.frame(1.0 / FPS)
	if not RenderingServer.render_loop_enabled:
		return
	await RenderingServer.frame_post_draw
	film.add(root.get_texture().get_image())
