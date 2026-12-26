extends SceneTree
## Starts the game the way Godot does, from the project's main scene, and plays it with raw
## input: Enter twice on the title begins a journey, the protagonist stands on the seeded region, and
## a left click on the ground walks them there. F5 records it, and from the title it goes on
## where it was. With --capture (just capture) it saves the start and the end of that walk as
## /out/before.png and /out/after.png, and fails if either frame shows mostly empty sky.

const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const Title := preload("res://title/title.gd")
const TITLE := "res://title/title.tscn"
## Where the click sends the protagonist, in metres east and south of the start.
const GOAL := Vector2(0.0, -7.0)
## Real seconds the walk may take.
const WALK_SECONDS := 20.0
## The walk has arrived within this many metres of the clicked ground.
const ARRIVE := 0.5
## A capture must show something other than the empty background on this share of the frame,
## and the background is no brighter than this.
const MIN_DRAWN_SHARE := 0.5
const EMPTY_BRIGHTNESS := 0.06

var drive: Driver
var capture := "--capture" in OS.get_cmdline_user_args()
var _empty: Image
var _chunks_added := 0
var _dir := DirAccess.create_temp("smoke")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure := await _play()
	if drive != null:
		await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_SMOKE_OK")
	quit()


func _play() -> String:
	JourneySlots.folder = _dir.get_current_dir()
	var main: String = ProjectSettings.get_setting("application/run/main_scene")
	if main != TITLE:
		return "the main scene is %s, not the title %s" % [main, TITLE]
	# The same world each time, so that the walk and the pictures can be compared.
	Title.pick = func() -> int: return WorldPort.SEED
	change_scene_to_file(main)
	if not await _shown(TITLE):
		return "the title did not open"
	# A new game, in a generated world.
	_tap(KEY_ENTER)
	_tap(KEY_ENTER)
	if not await _shown(Driver.SCENE):
		return "no journey began from the title"
	var view: Node3D = current_scene
	drive = Driver.new(self, null, null, view)
	var port: RefCounted = view.port
	if port.number() != WorldPort.SEED:
		return "the game started in world %d" % port.number()
	# The owner's choice (#115): a new journey opens in the morning.
	if port.snapshot.tick != 0 or port.snapshot.clock != {"year": 1, "month": 1, "day": 1, "hour": 8, "minute": 0}:
		return "the game opened at %s, tick %d" % [port.snapshot.clock, port.snapshot.tick]
	if capture:
		_empty = await _background(view)
	drive.frame()
	var start := drive.here()
	if capture:
		var shot := await _shoot("before")
		if shot != "":
			return shot
	var goal := start + GOAL
	var ground: Vector3 = view.land.on_ground(Vector3(goal.x, 0.0, goal.y), view.player.position)
	if view.camera.is_position_behind(ground):
		return "the clicked ground is behind the camera"
	drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(ground))
	var order: Array = port.issued.filter(func(c: Array) -> bool: return c[0] == "move_to")
	if order.size() != 1 or order[0][2] != "":
		return "the click on %s did not order one walk: %s" % [goal, order]
	# The order shows in the observation that follows it.
	var walk := PackedInt64Array()
	var steady := PackedInt64Array()
	view.terrain.child_entered_tree.connect(func(_chunk: Node) -> void: _chunks_added += 1)
	_walk_sample(walk, steady)
	if port.snapshot.player.destination == null:
		return "the world dropped the walk to %s" % goal
	var left := WALK_SECONDS
	while port.snapshot.player.destination != null and left > 0.0:
		_walk_sample(walk, steady)
		left -= Driver.DT
	if left <= 0.0:
		return "still walking to %s after %d s" % [goal, WALK_SECONDS]
	# The figure is shown up to one tick behind the world.
	for settle in 6:
		drive.frame()
	if drive.here().distance_to(goal) > ARRIVE:
		return "the walk to %s ended at %s" % [goal, drive.here()]
	print("walked from %s to %s on the seeded region" % [start, drive.here()])
	if capture:
		return await _shoot("after")
	_report("walk", walk)
	if not steady.is_empty():
		_report("walk_without_new_chunks", steady)
	print("terrain chunks added during walk: %d" % _chunks_added)
	var failure := _measure_camera()
	if failure != "":
		return failure
	return await _goes_on()


func _walk_sample(walk: PackedInt64Array, steady: PackedInt64Array) -> void:
	var before := _chunks_added
	var elapsed := _timed_frame()
	walk.append(elapsed)
	if _chunks_added == before:
		steady.append(elapsed)


## Only the synchronous game update, without drawing or waiting for the engine.
## Check that the pan actually builds terrain. Host timings are diagnostic only.
func _measure_camera() -> String:
	var idle := PackedInt64Array()
	for i in 90:
		idle.append(_timed_frame())
	_report("idle", idle)
	var pan := PackedInt64Array()
	var building := PackedInt64Array()
	_chunks_added = 0
	drive.hold(KEY_W, true)
	for i in 180:
		var before := _chunks_added
		var elapsed := _timed_frame()
		pan.append(elapsed)
		if _chunks_added > before:
			building.append(elapsed)
	drive.hold(KEY_W, false)
	if drive.view.camera.attached or building.is_empty():
		return "camera pan did not stream terrain"
	_report("pan", pan)
	_report("pan_with_new_chunks", building)
	print("terrain chunks added during pan: %d" % _chunks_added)
	return ""


func _timed_frame() -> int:
	var start := Time.get_ticks_usec()
	drive.frame()
	return Time.get_ticks_usec() - start


static func _report(phase: String, times: PackedInt64Array) -> void:
	times.sort()
	var n := times.size()
	print("explore-tick %s n=%d p50=%.3fms p95=%.3fms p99=%.3fms max=%.3fms" % [
		phase, n, times[ceili(n * 0.5) - 1] / 1000.0, times[ceili(n * 0.95) - 1] / 1000.0,
		times[ceili(n * 0.99) - 1] / 1000.0, times[-1] / 1000.0])


## Recorded, left for the title by the menu Esc opens, and gone on with from there.
func _goes_on() -> String:
	drive.tap(KEY_F5)
	var left: Dictionary = drive.view.port.snapshot
	drive = null
	# The menu's last button, then leaving as it is: the record is a moment old.
	for code: Key in [KEY_ESCAPE, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_ENTER, KEY_DOWN, KEY_ENTER]:
		_tap(code)
	if not await _shown(TITLE):
		return "the title did not come back"
	# Go on, and with the newest journey on the shelf.
	_tap(KEY_ENTER)
	_tap(KEY_ENTER)
	if not await _shown(Driver.SCENE):
		return "the journey did not go on from the title"
	drive = Driver.new(self, null, null, current_scene)
	var now: Dictionary = drive.view.port.snapshot
	if now.tick != left.tick or now.player.position != left.player.position:
		return "left at %s, tick %d, and went on at %s, tick %d" % [left.player.position, left.tick, now.player.position, now.tick]
	print("went on from the title at tick %d" % now.tick)
	return ""


## Waits for `scene` and stops it as it is: a journey before its first moment.
func _shown(scene: String) -> bool:
	var stop := func(node: Node) -> void:
		if node.scene_file_path == Driver.SCENE:
			node.ready.connect(node.set_process.bind(false))
	node_added.connect(stop)
	var until := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < until:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == scene:
			break
		OS.delay_msec(1)
	node_added.disconnect(stop)
	return current_scene != null and current_scene.scene_file_path == scene


func _tap(code: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)


## The frame with only the sky drawn, to tell drawn pixels from it.
func _background(view: Node3D) -> Image:
	var shown: Array[Node] = [view.land, view.terrain, view.player, view.get_node("Hud")]
	for node in shown:
		node.hide()
	drive.frame()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	for node in shown:
		node.show()
	return image


func _shoot(label: String) -> String:
	drive.frame()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image.save_png("/out/%s.png" % label) != OK:
		return "could not save " + label
	var share := _drawn_share(image)
	print("%s: %.0f%% of the frame drawn" % [label, share * 100.0])
	if share < MIN_DRAWN_SHARE:
		return "%s shows land on only %.0f%% of the frame" % [label, share * 100.0]
	return ""


## Samples a grid of pixels and counts those that are neither the sky nor near black.
func _drawn_share(image: Image) -> float:
	var drawn := 0
	var total := 0
	for y in range(4, image.get_height(), 12):
		for x in range(4, image.get_width(), 12):
			var c := image.get_pixel(x, y)
			total += 1
			if c != _empty.get_pixel(x, y) and maxf(c.r, maxf(c.g, c.b)) > EMPTY_BRIGHTNESS:
				drawn += 1
	return float(drawn) / maxi(total, 1)
