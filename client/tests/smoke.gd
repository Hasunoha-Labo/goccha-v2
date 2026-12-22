extends SceneTree
## Starts the game the way Godot does, from the project's main scene, and plays it with raw
## input: Enter twice on the title begins a journey, the protagonist stands on the seeded region, and
## a left click on the ground walks them there. F5 records it, and from the title it goes on
## where it was. With --capture (just capture) it saves the start and the end of that walk as
## /out/before.png and /out/after.png, and fails if either frame shows mostly empty sky.

const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const TITLE := "res://title/title.tscn"
## Where the click sends the protagonist, in metres east and south of the start.
const GOAL := Vector2(-7.0, 0.0)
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
	change_scene_to_file(main)
	if not await _shown(TITLE):
		return "the title did not open"
	# A new game, in the usual world.
	_tap(KEY_ENTER)
	_tap(KEY_ENTER)
	if not await _shown(Driver.SCENE):
		return "no journey began from the title"
	var view: Node3D = current_scene
	drive = Driver.new(self, null, null, view)
	var port: RefCounted = view.port
	var region := GocchaExplore.seeded(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M)
	var size: Vector2i = region.area_size()
	if port.area_size() != size or port.terrain(Rect2i(Vector2i.ZERO, size)) != region.terrain(Vector2i.ZERO, size):
		return "the game did not start on the seeded region"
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
	drive.frame()
	if port.snapshot.player.destination == null:
		return "the world dropped the walk to %s" % goal
	var left := WALK_SECONDS
	while port.snapshot.player.destination != null and left > 0.0:
		drive.frame()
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
	return await _goes_on()


## Recorded, left for the title by the menu Esc opens, and gone on with from there.
func _goes_on() -> String:
	drive.tap(KEY_F5)
	var left: Dictionary = drive.view.port.snapshot
	drive = null
	# The menu's last button, then leaving as it is: the record is a moment old.
	for code: Key in [KEY_ESCAPE, KEY_DOWN, KEY_DOWN, KEY_DOWN, KEY_ENTER, KEY_DOWN, KEY_ENTER]:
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
	for i in 900:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == scene:
			break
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
