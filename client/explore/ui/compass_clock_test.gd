extends SceneTree
## The clock and the compass in their corner: they say the world's own time, show the sky its light
## belongs to and where the world's north lies in the picture, meet nothing else on the screen in any
## window, give way whole to whatever window reaches them, and keep the clicks on their stone from the
## land, but none beside it.

const World := preload("res://explore/tests/scripted_world.gd")
const Driver := preload("res://explore/tests/driver.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Status := preload("res://explore/ui/status_hud_test.gd")
const Compass := preload("res://explore/ui/compass_clock.gd")
const Daylight := preload("res://explore/daylight.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const SIZE := Vector2i(40, 40)
const METER := "120 FPS   p95 123.4 ms   描画 1234 回   メモリ 1234 MiB\n描画 CPU 123.4 ms    GPU 123.4 ms"
## Of a step in the picture, how far the pointer may be from the drawn north [radians].
const NEAR := 0.02

var drive: Driver
var world: Status.Wounded
var _random := RandomNumberGenerator.new()
var _seen := {}


func _initialize() -> void:
	_random.seed = 32
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	world = Status.Wounded.new(World.meadow(SIZE), Vector2(20.5, 20.5))
	drive = Driver.new(self, world)
	drive.frame()
	await Cases.run(self, [_says_the_worlds_time, _shows_the_sky_of_the_light, _points_to_the_drawn_north, _turns_while_time_stands,
			_meets_nothing, _gives_way_whole, _gives_way_to_the_games_windows, _keeps_only_its_own_clicks, _lets_a_drag_go_over_it], _close,
			func(count: int) -> String: return "compass: %d cases, %s" % [count, _seen])


func _close() -> void:
	await drive.dispose()


func _compass() -> Compass:
	return drive.view.compass


## Any time of any day, and the minute before and after a day, a month and a year end.
func _says_the_worlds_time() -> String:
	var times := [[1, 1, 1, 0, 0], [1, 1, 1, 23, 59], [1, 1, 2, 0, 0], [1, 1, 30, 23, 59], [1, 2, 1, 0, 0],
			[1, 12, 30, 23, 59], [2, 1, 1, 0, 0]]
	for i in 200:
		times.append([_random.randi_range(1, 400), _random.randi_range(1, 12), _random.randi_range(1, 30), i % 24, _random.randi_range(0, 59)])
	for at: Array in times:
		world.clock = {"year": at[0], "month": at[1], "day": at[2], "hour": at[3], "minute": at[4]}
		drive.frame()
		var said := "%s %s" % [_compass().time.text, _compass().date.text]
		var wanted := "%02d:%02d %d年%d月%d日" % [at[3], at[4], at[0], at[1], at[2]]
		if said != wanted:
			return "at %s it says %s" % [wanted, said]
		if not Compass.LINE.encloses(_in(_compass().time)) or not Compass.LINE.encloses(_in(_compass().date)):
			return "%s does not fit below the compass: %s %s" % [said, _in(_compass().time), _in(_compass().date)]
	_seen.times = times.size()
	return ""


## Every minute of a day: in full light the sun alone is up, in the full night the moon alone, and in
## between, when the light says dawn or dusk, both stand on the horizon. Each comes up on the left, climbs once, and goes down on the right, clear of
## the stone and the compass. The sky is bright by day and dark by night.
func _shows_the_sky_of_the_light() -> String:
	var compass := _compass()
	var day := [INF, 0]
	var night := [0.0, 0]
	var together := 0
	var turns := 0
	var last := {}
	var going_down := {}
	# From noon, when the sun has yet to reach its top, to the next.
	for minute in range(12 * 60, 36 * 60):
		var at := minute % (24 * 60)
		compass.refresh({"clock": {"year": 1, "month": 1, "day": 1, "hour": at / 60, "minute": at % 60}}, drive.view.camera.ground_direction)
		var up := {}
		for title: String in ["sun", "moon"]:
			var body: TextureRect = compass.get(title)
			var middle := body.position + body.size / 2.0
			var half := body.size.x / 2.0
			var says := "%02d:%02d: the %s at %s" % [at / 60, at % 60, title, middle]
			up[title] = body.visible and middle.y < Compass.CLOCK_MIDDLE.y + Compass.HORIZON * Compass.VOXEL
			if not up[title]:
				if last.has(title) and last[title].x < Compass.CLOCK_MIDDLE.x + 20.0:
					return "%s went down on the left" % says
				last.erase(title)
				going_down.erase(title)
				continue
			if middle.distance_to(Compass.CLOCK_MIDDLE) + half > Compass.CLOCK_ROUND - 12.0:
				return "%s lies under the stone" % says
			if middle.distance_to(Compass.COMPASS_MIDDLE) < Compass.COMPASS_ROUND + half:
				return "%s lies under the compass" % says
			if last.has(title):
				var gone: Vector2 = middle - last[title]
				if gone.x < 0.0 or gone.y < 0.0 and going_down.has(title):
					return "%s goes back by %s" % [says, gone]
				if gone.y > 0.0:
					going_down[title] = true
			elif minute > 12 * 60 and middle.x > Compass.CLOCK_MIDDLE.x - 20.0:
				return "%s comes up on the right" % says
			last[title] = middle
		for hour: Array in Daylight.HOURS:
			if hour[0] != at or hour[1] not in ["dawn", "dusk"]:
				continue
			for body: TextureRect in [compass.sun, compass.moon]:
				var off := body.position + body.size / 2.0 - Compass.CLOCK_MIDDLE
				if absf(off.y / Compass.VOXEL - Compass.HORIZON) > 1.0 or (off.x < 0.0) != ((body == compass.sun) == (hour[1] == "dawn")):
					return "%02d:%02d, the light's %s: the sun or the moon stands at %s" % [at / 60, at % 60, hour[1], off]
				turns += 1
		var look := Daylight.look(at, false)
		var bright: float = compass.get_node("Sky").texture.get_image().get_pixel(14, 8).get_luminance()
		if not up.sun and not up.moon or up.sun and up.moon:
			together += 1
		if look.lamp_energy == 0.0:
			day = [minf(day[0], bright), day[1] + 1]
			if not up.sun or up.moon:
				return "%02d:%02d in full light: %s" % [at / 60, at % 60, up]
		elif look.sky == Daylight.LOOKS.night.sky:
			night = [maxf(night[0], bright), night[1] + 1]
			if up.sun or not up.moon:
				return "%02d:%02d in the full night: %s" % [at / 60, at % 60, up]
	_seen.sky = {"day": day, "night": night, "both_or_neither": together}
	return "" if turns == 4 and day[1] > 300 and night[1] > 300 and day[0] > 3.0 * night[0] else str(_seen.sky)


func _in(part: Control) -> Rect2:
	return Rect2(part.global_position - _compass().global_position, part.size)


## Against the picture itself: a step north from the middle of the view, as the camera draws it.
func _points_to_the_drawn_north() -> String:
	var camera: Camera3D = drive.view.camera
	var turned := 0
	for i in 48:
		camera.yaw = i * 7.5 - 180.0
		camera.pitch = [39.0, 60.0, 20.0][i % 3]
		drive.frame()
		var from: Vector3 = camera.global_position - camera.global_basis.z * camera.distance
		var step := camera.unproject_position(from + Vector3(0, 0, -0.05)) - camera.unproject_position(from + Vector3(0, 0, 0.05))
		# Level ground is drawn this much shorter along the picture's height than across it.
		step.y /= camera.global_basis.z.y
		var off := absf(angle_difference(Vector2.UP.angle_to(step), _compass().north))
		if off > NEAR:
			return "turned %s it points %.3f off the drawn north" % [camera.yaw, off]
		turned += 1
	_seen.views = turned
	return ""


func _turns_while_time_stands() -> String:
	drive.tap(KEY_SPACE)
	drive.frame()
	if not drive.view.port.paused:
		return "the world is not paused"
	var said := _compass().time.text
	var north := _compass().north
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(120, 0))
	drive.frame()
	var turned := absf(angle_difference(north, _compass().north))
	drive.tap(KEY_SPACE)
	drive.frame()
	return "" if turned > 0.1 and _compass().time.text == said else "paused: turned %.2f, %s then %s" % [turned, said, _compass().time.text]


## In windows of every shape, with and without the hint for the bag and the pause's line.
func _meets_nothing() -> String:
	var sizes: Array[Vector2i] = [Vector2i(1360, 820), Vector2i(1080, 640), Vector2i(520, 550), Vector2i(420, 800), Vector2i(2560, 1080)]
	for i in 25:
		sizes.append(Vector2i(_random.randi_range(400, [2000, 700][i % 2]), _random.randi_range(400, 1300)))
	# From where the prompt stands below the clock to where the meter stands in the middle.
	for wide in range(500, 1360, 20):
		sizes.append(Vector2i(wide, 820))
	var below := 0
	var view := drive.view
	world.combatants = [Status._own({})]
	world.vitals = Status._vitals({"burden_tier": "overburdened"})
	world.bag = Status.BAG
	view.meter.enable(true)
	for size in sizes:
		root.size = size
		drive.frame(0.0)
		for i in 2:
			await process_frame
		drive.frame(0.0)
		# As with a thing at the feet.
		view.pickup.visible = true
		view.pickup._place()
		view.meter.text = METER
		view.meter.reset_size()
		var area := _compass().get_global_rect()
		var screen := root.get_visible_rect()
		if not _compass().visible or not screen.encloses(area) or not is_equal_approx(area.end.x, screen.end.x - Compass.MARGIN):
			return "%s: not in its corner: %s of %s" % [size, area, screen]
		var others := {"status": view.status_panel, "prompt": view.pickup, "meter": view.meter}
		var rooms := {"compass": area}
		for title: String in others:
			var other: Control = others[title]
			if not other.is_visible_in_tree():
				return "%s: %s is not on the screen" % [size, title]
			var room := other.get_global_rect()
			if title == "prompt":
				room = room.grow(view.pickup.PAD)
				below += int(room.position.y > area.end.y)
			for met: String in rooms:
				if room.intersects(rooms[met]) or not screen.encloses(room):
					return "%s: %s at %s, %s at %s of %s" % [size, title, room, met, rooms[met], screen]
			rooms[title] = room
	view.meter.enable(false)
	_seen.prompt_below = below
	return "" if below > 0 and below < sizes.size() else "the prompt lay below the compass in %d of %d windows" % [below, sizes.size()]


## Whatever window comes, in whichever layer: seen whole or not at all.
func _gives_way_whole() -> String:
	root.size = Driver.game_window()
	var hidden := 0
	for parent: Node in [_compass().get_parent(), drive.view.get_node("PauseDesk")]:
		var holder := Control.new()
		var window := PanelContainer.new()
		holder.add_child(window)
		parent.add_child(holder)
		for i in 60:
			window.size = Vector2(_random.randf_range(20, 900), _random.randf_range(20, 700))
			window.position = Vector2(_random.randf_range(0, 1350), _random.randf_range(0, 400))
			await process_frame
			var meets := _compass().rooms().any(window.get_global_rect().intersects)
			hidden += int(meets)
			if _compass().visible == meets:
				return "a window at %s, the compass at %s is %s" % [window.get_global_rect(), _compass().get_global_rect(), "seen" if _compass().visible else "gone"]
		window.position = Vector2.ZERO
		window.size = Vector2(1360, 820)
		holder.hide()
		await process_frame
		if not _compass().visible:
			return "a hidden window keeps it away"
		holder.free()
	_seen.gave_way = hidden
	return "" if hidden in range(20, 100) else "%d of 120 windows met it" % hidden


func _gives_way_to_the_games_windows() -> String:
	var gone := 0
	for size: Vector2i in [Vector2i(1360, 820), Vector2i(520, 550), Vector2i(420, 800)]:
		root.size = size
		for key: Key in [KEY_TAB, KEY_ESCAPE, KEY_M]:
			drive.tap(key)
			drive.frame()
			for i in 3:
				await process_frame
			var area := _compass().rooms()
			var open: Array[Rect2] = []
			var frames := drive.view.find_children("*", "PanelContainer", true, false) + drive.view.find_children("*", "Panel", true, false)
			for frame: Control in frames:
				if frame.is_visible_in_tree() and frame != drive.view.status_panel and not drive.view.status_panel.is_ancestor_of(frame):
					open.append(frame.get_global_rect())
			if key == KEY_ESCAPE and open.size() < 2 or key == KEY_M and not drive.view.chart.visible:
				return "%s: %s opened nothing: %s" % [size, OS.get_keycode_string(key), open]
			var meets := open.any(func(room: Rect2) -> bool: return area.any(room.intersects))
			gone += int(meets)
			if _compass().visible == meets:
				return "%s, %s: windows at %s, the compass at %s is %s" % [size, OS.get_keycode_string(key), open, area, "seen" if _compass().visible else "gone"]
			drive.tap(key)
			drive.frame()
			await process_frame
			await process_frame
			if not _compass().visible:
				return "%s: %s closed and it did not come back" % [size, OS.get_keycode_string(key)]
	_seen.game_windows = gone
	return ""


## Round both rings, just inside and just outside, and through the line below them.
func _keeps_only_its_own_clicks() -> String:
	root.size = Driver.game_window()
	drive.view.camera.pitch = 60.0
	drive.frame()
	await process_frame
	drive.frame(0.0)
	var port: RefCounted = drive.view.port
	var corner := _compass().get_global_rect().position
	var points := {}
	var rings := [[Compass.CLOCK_MIDDLE, Compass.CLOCK_ROUND], [Compass.COMPASS_MIDDLE, Compass.COMPASS_ROUND]]
	for ring: Array in rings:
		for i in 32:
			for out: float in [ring[1] - 1.0, _random.randf_range(0.0, ring[1] - 1.0), ring[1] + 1.5]:
				var at: Vector2 = ring[0] + Vector2.UP.rotated(i * TAU / 32.0) * out
				# Beside the one it may lie on the other.
				if out < ring[1] or rings.all(func(other: Array) -> bool: return at.distance_to(other[0]) > other[1] + 1.0):
					points[corner + at] = out > ring[1]
	points[corner + Compass.LINE.get_center()] = true
	var walked := 0
	for at: Vector2 in points:
		if not root.get_visible_rect().has_point(at):
			continue
		var ground := DrawnHit.under(drive.view.terrain, drive.view.camera, at)
		port.issued.clear()
		drive.click(MOUSE_BUTTON_LEFT, at)
		drive.frame(0.0)
		var orders: Array = port.issued.filter(func(sent: Array) -> bool: return sent[0] == "move_to")
		if not points[at]:
			if not orders.is_empty():
				return "a click on the stone at %s walks" % at
			continue
		if ground.is_empty():
			continue
		walked += 1
		if orders.size() != 1 or (Vector2(orders[0][1]) / UNIT).distance_to(Vector2(ground.point.x, ground.point.z)) > 0.01:
			return "a click beside the stone at %s: %s, the ground drawn there is %s" % [at, orders, ground.point]
	_seen.clicks_beside = walked
	return "" if walked > 20 else "only %d clicks beside it met the ground" % walked


## A drag that began on the land turns or moves the view by as much across the clock, and across the
## status panel, as where nothing is; one that began on the stone does nothing.
func _lets_a_drag_go_over_it() -> String:
	root.size = Driver.game_window()
	drive.frame(0.0)
	await process_frame
	var clock := _compass().global_position + Compass.CLOCK_MIDDLE
	var panel: Vector2 = drive.view.status_panel.get_global_rect().get_center()
	for button: MouseButton in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		var free := _dragged(button, Vector2(680, 300), Vector2(680, 400))
		for over: Vector2 in [clock, panel]:
			var there := _dragged(button, over + Vector2(0, 240), over)
			if free.length() < 0.01 or there.distance_to(free) > 0.001 * free.length():
				return "button %d: dragged over %s the view moves by %s, elsewhere by %s" % [button, over, there, free]
		if _dragged(button, clock, clock + Vector2(0, 240)) != Vector2.ZERO:
			return "button %d: a drag that began on the clock moves the view" % button
	return ""


## Pressed at `from` and led in small steps through `by`: how far the view turned and moved.
func _dragged(button: MouseButton, from: Vector2, by: Vector2) -> Vector2:
	var camera: Camera3D = drive.view.camera
	camera.reset()
	camera.follow(camera.look, 0.0)
	var before := Vector2(camera.yaw, 0.0) + Vector2(camera.look.x, camera.look.z)
	var press := InputEventMouseButton.new()
	press.button_index = button
	press.pressed = true
	press.position = from
	root.push_input(press, true)
	# Along the picture, so that the height of the view does not come to its end.
	for i in 20:
		var motion := InputEventMouseMotion.new()
		motion.position = from.lerp(by, minf(i / 10.0, 1.0))
		motion.relative = Vector2(10, 0)
		motion.button_mask = 1 << (button - 1)
		root.push_input(motion, true)
	var release: InputEventMouseButton = press.duplicate()
	release.pressed = false
	root.push_input(release, true)
	return Vector2(camera.yaw, 0.0) + Vector2(camera.look.x, camera.look.z) - before
