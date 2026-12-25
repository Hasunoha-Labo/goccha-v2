extends "res://explore/tests/map_stage.gd"
## The real title, then the same choices over a seeded journey. In the offscreen
## recipe, also collect stills and the number of primitives submitted at a low angle.
const Graphics := preload("res://explore/graphics/graphics.gd")
## Longer than the slide of any Display.
const SLIDE := 1.5
const Runner := preload("res://explore/tests/case_runner.gd")
## Rounds of _placed, each with another screen, title bar and saved size.
const SCREENS := 150
## Rounds of _waited, each with EVENTS in another order.
const ORDERS := 120
const EVENTS := 24
var _capture := "--capture" in OS.get_cmdline_user_args()
## By the mesh of a tree or rock, where each of its shapes ends, as first seen.
var _changes := {}


## The window on a made-up screen, which a headless run lacks. Every page of a run gets the same display.
class OnScreen extends "res://explore/graphics/graphics.gd":
	var usable := Rect2i()
	var border := Rect2i()
	var display := Display.new()

	func _usable() -> Rect2i:
		return usable

	func _border() -> Rect2i:
		return border

	func _mode() -> Window.Mode:
		return display.mode()

	func _turn(to_full: bool) -> void:
		display.turn(to_full)

	func _slide() -> float:
		return SLIDE if display.window != null else 0.0

	func _delta() -> float:
		return display.step


## A desktop, once it has a window. It does full screen as macOS does it: the window is at once said to be
## out, but keeps the size of the screen until the slide is over, and then gets its former place and size,
## whatever it was given in between. It says every mode there is, and of a window that is minimised in full
## screen one of the two, as the systems do.
class Display:
	const SCREEN := Rect2i(0, 0, 5120, 2880)
	var window: Window
	var full := false
	var minimised := false
	var maximised := false
	var sliding := 0.0
	var step := 0.0
	var random: RandomNumberGenerator
	## What it calls full screen, and whether it says so of a minimised window.
	var full_mode := Window.MODE_FULLSCREEN
	var full_first := false
	## Where the window was before full screen, and before it was maximised.
	var _former := Rect2i()
	var _normal := Rect2i()

	func mode() -> Window.Mode:
		if full and (full_first or not minimised):
			return full_mode
		if minimised:
			return Window.MODE_MINIMIZED
		return Window.MODE_MAXIMIZED if maximised else Window.MODE_WINDOWED

	func turn(to_full: bool) -> void:
		if window != null and to_full:
			if sliding == 0.0:
				_former = rect()
			sliding = 0.0
			put(SCREEN)
		elif window != null and full:
			sliding = random.randf_range(0.2, 1.3)
		elif maximised:
			maximised = false
			put(_normal)
		full = to_full

	## The system's own button. Its full screen ends with the slide.
	func press() -> void:
		turn(not full)
		if not full:
			sliding = 0.0
			put(_former)

	func maximise(room: Rect2i) -> void:
		if not maximised:
			_normal = rect()
		maximised = true
		put(room)

	func rect() -> Rect2i:
		return Rect2i(window.position, window.size)

	func put(at: Rect2i) -> void:
		window.size = at.size
		window.position = at.position

	func frame(seconds: float) -> void:
		step = seconds
		if sliding > 0.0:
			sliding = maxf(sliding - seconds, 0.0)
			if sliding == 0.0:
				put(_former)
		window.get_tree().process_frame.emit()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# A headless run sleeps this long after every frame, and most cases wait for frames only.
	OS.low_processor_usage_mode_sleep_usec = 1
	Graphics.path = _dir.get_current_dir().path_join("graphics.cfg")
	root.size = Driver.game_window()
	await Runner.run(self, [_read, _placed, _waited, _play], _leave, func(n: int) -> String:
		return "graphics: %d cases" % n)


func _read() -> String:
	if _capture:
		return ""
	var config := ConfigFile.new()
	config.set_value("graphics", "distance", 0)
	config.set_value("graphics", "extra", 99)
	for wrong in [-1, 3, 200, "1", true, 0.5]:
		config.set_value("graphics", "grass", wrong)
		config.set_value("graphics", "metrics", 2)
		config.set_value("graphics", "volume", 101 if wrong is int and wrong == 3 else wrong)
		config.set_value("graphics", "fullscreen", 2 if wrong is int and wrong == 3 else wrong)
		config.set_value("graphics", "display_size", wrong)
		if config.save(Graphics.path) != OK:
			return "could not prepare settings"
		var loaded := Graphics.new()
		var expected := Graphics.DEFAULTS.duplicate()
		expected.distance = 0
		if loaded.choices != expected:
			return "bad option %s spoiled other settings: %s" % [wrong, loaded.choices]
	for level in [0, 1, 25, 50, 75, 99, 100]:
		_started().choose("volume", level)
		var master := AudioServer.get_bus_index("Master")
		if AudioServer.is_bus_mute(master) != (level == 0):
			return "Master mute did not follow %s" % level
		if level > 0 and not is_equal_approx(db_to_linear(AudioServer.get_bus_volume_db(master)), level / 100.0):
			return "Master volume did not follow %s" % level
		if Graphics.new().choices.volume != level:
			return "volume was not restored"
	var preserved := ConfigFile.new()
	if preserved.load(Graphics.path) != OK or preserved.get_value("graphics", "extra") != 99:
		return "unknown saved settings were removed"
	var config_size := ConfigFile.new()
	config_size.set_value("graphics", "display_size", Vector2i(-1, 900))
	config_size.set_value("graphics", "volume", 27)
	config_size.save(Graphics.path)
	var invalid_size := Graphics.new()
	if invalid_size.choices.display_size != Vector2i.ZERO or invalid_size.choices.volume != 27:
		return "a broken display size spoiled volume"
	_started().reset()
	var held := _started()
	held.preview_volume(37)
	if not is_equal_approx(db_to_linear(AudioServer.get_bus_volume_db(0)), 0.37) or Graphics.new().choices.volume != 100:
		return "a held knob was not heard, or was written"
	held.reset()
	return ""


func _started() -> Graphics:
	var settings := Graphics.new()
	settings.start(root)
	return settings


## On any screen: a chosen size that fits is the window's, one that does not gives way to the largest
## that does and stays saved, and the whole window with its title bar lies in the middle of what the
## system leaves free. After that nothing but another size moves the window, not even the next page.
func _placed() -> String:
	if _capture:
		return ""
	var random := RandomNumberGenerator.new()
	random.seed = 416
	for round in SCREENS:
		var usable := Rect2i(random.randi_range(-4000, 4000), random.randi_range(-2000, 2000),
				random.randi_range(700, 6100), random.randi_range(420, 3400))
		var edge := random.randi_range(0, 12)
		var title := random.randi_range(0, 64)
		var border := Rect2i(-edge, -title, edge * 2, title + edge)
		var room := usable.size - border.size
		var saved: Vector2i = [Vector2i.ZERO, Graphics.SIZES.pick_random(), Vector2i(12000, 8000),
				Vector2i(random.randi_range(320, 4000), random.randi_range(200, 2500))][round % 4]
		var config := ConfigFile.new()
		config.set_value("graphics", "display_size", saved)
		config.save(Graphics.path)
		var hand := Rect2i(Vector2i(random.randi_range(-500, 500), 77), Vector2i(701, 433))
		root.size = hand.size
		root.position = hand.position
		Graphics.started = false
		var settings := _on_screen(usable, border)
		var called := "%s saved on %s with %s: window %s" % [saved, usable, border, Rect2i(root.position, root.size)]
		if saved == Vector2i.ZERO:
			if Rect2i(root.position, root.size) != hand:
				return "the default moved the window: " + called
		else:
			var fits: bool = saved.x <= room.x and saved.y <= room.y
			if fits and root.size != saved:
				return "a size that fits was not taken: " + called
			if not fits and (root.size.x > room.x or root.size.y > room.y or Graphics.SIZES.any(func(size: Vector2i) -> bool:
					return size.x <= room.x and size.y <= room.y and size.x * size.y > root.size.x * root.size.y)):
				return "not the largest size that fits: " + called
			var frame := Rect2i(root.position + border.position, root.size + border.size)
			var off := (frame.position - usable.position) * 2 + frame.size - usable.size
			if not usable.encloses(frame) or maxi(absi(off.x), absi(off.y)) > 2:
				return "the window with its title bar is not in the middle: " + called
		for size: Vector2i in settings.sizes():
			if size != root.size and (size.x > room.x or size.y > room.y):
				return "offered %s: %s" % [size, called]
		root.size = hand.size
		root.position = hand.position
		for other: Graphics in [settings, _on_screen(usable, border)]:
			for key: String in Graphics.DEFAULTS:
				if key != "display_size":
					other.choose(key, Graphics.DEFAULTS[key])
			other.preview_volume(50)
			if Rect2i(root.position, root.size) != hand or other.shown_size() != hand.size:
				return "another choice, or the next page, moved the window: " + called
		# The default is the size the game opened with, whatever is saved.
		for wider: int in [0, 5]:
			root.size = hand.size + Vector2i(wider, 0)
			if settings.differs("display_size") != (wider > 0):
				return "%d wider than at the start is not told from the default: %s" % [wider, called]
		root.size = hand.size
		if Graphics.new().choices.display_size != saved:
			return "the saved size was lost: " + called
		settings.choose("resolution", round % 3)
		settings.choose("fullscreen", 1)
		await process_frame
		var share := root.scaling_3d_scale / float(Graphics.SCALE[round % 3])
		var least := Vector2(settings.shown_size()) / Vector2(root.size)
		if share > 1.0 or not is_equal_approx(share, minf(1.0, minf(least.x, least.y))) or Rect2i(root.position, root.size) != hand:
			return "full screen draws the world at %s of the screen: %s" % [share, called]
	_opened_anew()
	return ""


func _opened_anew() -> void:
	root.position = Vector2i.ZERO
	root.size = Driver.game_window()
	Graphics.started = false


## Whatever the player, the system's buttons and the change from page to page do, and in any order: a window
## that can take a size, which a minimised one cannot, has the one the player chose or gave it by hand last, one frame later at the most.
## In full screen it keeps the size of the screen. Left out: a hand on the window within SLIDE of a full screen
## that the game ended, which the game cannot tell from the system and overrules.
func _waited() -> String:
	if _capture:
		return ""
	var random := RandomNumberGenerator.new()
	random.seed = 285
	var seen := {}
	var modes := {}
	for round in ORDERS:
		var usable := Rect2i(0, 40, random.randi_range(1000, 5120), random.randi_range(700, 2840))
		var border := Rect2i(0, -56, 0, 56)
		var room := usable.size - border.size
		var display := Display.new()
		display.window = root
		display.random = random
		display.full_mode = [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN][random.randi() % 2]
		display.full_first = random.randi() % 2 == 0
		var place := _by_hand(random)
		display.put(place)
		var config := ConfigFile.new()
		var chosen: Vector2i = [Vector2i.ZERO, Graphics.SIZES[random.randi() % Graphics.SIZES.size()]][random.randi() % 2]
		config.set_value("graphics", "display_size", chosen)
		config.set_value("graphics", "fullscreen", random.randi() % 2)
		config.save(Graphics.path)
		Graphics.started = false
		var page := _on_screen(usable, border, display)
		var opened := place.size
		var owed := chosen != Vector2i.ZERO
		# How long the window has been out of the full screen that the game ended [s].
		var out := INF
		var story: Array[String] = ["%s saved, full screen %s" % [chosen, display.full]]
		for i in EVENTS:
			var event: String = ["choose", "choose", "turn", "turn", "press", "hand", "maximise", "minimise", "page",
					"wait", "reset"][random.randi() % 11]
			if i == 0:
				event = "wait"
			# Nobody reaches the page or the edges of a minimised window. The desktop still ends its full screen.
			if display.minimised and event not in ["press", "page", "wait"]:
				event = "restore"
			var free := not display.full and out >= SLIDE
			match event:
				"choose":
					var sizes := page.sizes() + [Vector2i.ZERO]
					chosen = sizes[random.randi() % sizes.size()]
					if chosen == page.default_size():
						chosen = Vector2i.ZERO
					event += " %s" % chosen
					page.choose_size(chosen)
					owed = true
				"turn":
					out = 0.0 if display.full else INF
					page.choose("fullscreen", int(not display.full))
				"press":
					if display.sliding > 0.0 or display.minimised and not display.full:
						continue
					display.press()
					out = INF
				"hand":
					if not free:
						continue
					place = _by_hand(random)
					display.maximised = false
					display.put(place)
				"maximise":
					if not free:
						continue
					place = Rect2i(usable.position - border.position, room)
					display.maximise(place)
				"minimise", "restore":
					if display.sliding > 0.0:
						continue
					display.minimised = not display.minimised
				"page":
					page = _on_screen(usable, border, display)
				"wait":
					for frame in random.randi_range(1, 20):
						display.frame(0.1)
						out += 0.1
				"reset":
					out = 0.0 if display.full else out
					page.reset()
					chosen = Vector2i.ZERO
					owed = true
			display.frame(0.01)
			out += 0.01
			story.append(event)
			var state := "full" if display.full else ("sliding" if out < SLIDE else ("minimised" if display.minimised else "free"))
			seen[[event.get_slice(" ", 0), state, owed]] = true
			modes[display.mode()] = true
			if Graphics.new().choices.display_size != chosen:
				return "%s is saved after %s" % [Graphics.new().choices.display_size, story]
			if display.full and display.rect() != Display.SCREEN:
				return "full screen has the size %s after %s" % [root.size, story]
			if state != "free":
				continue
			if owed:
				var size := opened if chosen == Vector2i.ZERO else Graphics.fitting(chosen, room)
				if root.size != size:
					return "the window has %s and not %s after %s" % [root.size, size, story]
				owed = false
				place = display.rect()
			elif display.rect() != place:
				return "the window went from %s to %s after %s" % [place, display.rect(), story]
		# The next round is another run of the game.
		display.frame(SLIDE)
	for state: String in ["full", "sliding"]:
		for event: String in ["choose", "page", "turn", "wait", "minimise", "restore"]:
			if not seen.has([event, state, true]):
				return "no round has %s with a size waiting, %s" % [event, state]
	for last: Array in [["press", "free", true], ["press", "minimised", true], ["restore", "free", true],
			["hand", "free", false], ["maximise", "free", false]]:
		if not seen.has(last):
			return "no round has %s, %s, with a size waiting: %s" % last
	if modes.size() < 5:
		return "the display said only the modes %s" % [modes.keys()]
	_opened_anew()
	return ""


static func _by_hand(random: RandomNumberGenerator) -> Rect2i:
	return Rect2i(random.randi_range(0, 900), random.randi_range(40, 500),
			random.randi_range(330, 1900), random.randi_range(210, 1200))


func _on_screen(usable: Rect2i, border: Rect2i, display := Display.new()) -> OnScreen:
	var settings := OnScreen.new()
	settings.display = display
	settings.usable = usable
	settings.border = border
	settings.start(root)
	return settings


func _play() -> String:
	await _open()
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	var page: Control = current_scene.settings
	if not page.visible or root.gui_get_focus_owner() != page.find_child("resolution2", true, false):
		return "settings not reached from the title"
	if _capture:
		await _still("settings")
	else:
		for width in range(420, 1800, 157):
			for height in range(360, 801, 88):
				root.size = Vector2i(width, height)
				await process_frame
				await process_frame
				var wrong := _laid_out(page)
				if wrong != "":
					return "%s in a window of %s" % [wrong, root.size]
		root.size = Driver.game_window()
		await process_frame
		var stray := await _resets(page)
		if stray != "":
			return stray
	await _tap(KEY_LEFT)
	await _tap(KEY_ENTER)
	if page.graphics.choices.resolution != 1:
		return "could not select 75 percent with keys"
	var volume: HSlider = page.find_child("Volume", true, false)
	volume.grab_focus()
	await _tap(KEY_LEFT)
	if page.graphics.choices.volume != 95:
		return "volume key did not step by five: %s" % page.graphics.choices.volume
	for i in 3:
		var echo := InputEventKey.new()
		echo.keycode = KEY_LEFT
		echo.pressed = true
		echo.echo = true
		root.push_input(echo)
	if volume.value != 80 or Graphics.new().choices.volume != 80:
		return "a held key did not go on by five: %s" % volume.value
	if not _capture:
		var failure := _pad(page, volume)
		if failure == "":
			failure = await _held_knob(page, volume)
		if failure != "":
			return failure
	volume.value = 0
	if page.graphics.choices.volume != 0 or not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")):
		return "volume off did not mute Master"
	var size_options: OptionButton = page.find_child("DisplaySize", true, false)
	size_options.grab_focus()
	if root.gui_get_focus_owner() != size_options:
		return "keyboard cannot reach resolution options"
	if not _capture:
		await _tap(KEY_ENTER)
		await _tap(KEY_ESCAPE)
		if size_options.get_popup().visible or not page.visible:
			return "Esc did not close the list of sizes alone"
		await _tap(KEY_ENTER)
		await _tap(KEY_UP)
		await _tap(KEY_ENTER)
		if page.graphics.choices.display_size == Vector2i.ZERO or root.size != page.graphics.choices.display_size:
			return "keyboard did not select resolution"
		root.size = Driver.game_window()
		await process_frame
	var fullscreen: Button = page.find_child("fullscreen1", true, false)
	if not _capture:
		fullscreen.grab_focus()
		await _tap(KEY_ENTER)
		if page.graphics.choices.fullscreen != 1:
			return "fullscreen not selectable from keyboard"
	await _hit(page.find_child("display_sizeReset", true, false))
	await _hit(page.find_child("shadows0", true, false))
	await _tap(KEY_ESCAPE)
	if page.visible or root.gui_get_focus_owner().name != "Settings":
		return "Esc lost the title selection"
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey"
	var view := current_scene
	if not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")) or (not _capture and view.graphics.choices.fullscreen != 1):
		return "title output settings did not reach the journey"
	if root.scaling_3d_scale != 0.75 or view.daylight.sun.shadow_caster_mask != 0 or view.meter.visible:
		return "the title settings did not reach the journey"
	if not _capture:
		var smaller := Vector2i(640, 360)
		view.graphics.choose_size(smaller)
		await process_frame
		await process_frame
		var expected_scale := 0.75 * minf(float(smaller.x) / root.size.x, float(smaller.y) / root.size.y)
		if not is_equal_approx(root.scaling_3d_scale, expected_scale):
			return "fullscreen 3D drawing did not scale to chosen size: %s vs %s" % [root.scaling_3d_scale, expected_scale]
		view.graphics.choose_size(Vector2i.ZERO)
		await process_frame
		await process_frame
		if not is_equal_approx(root.scaling_3d_scale, 0.75):
			return "fullscreen 3D drawing did not reset"
	await _tap(KEY_F3)
	if not view.meter.visible or not view.meter.is_processing():
		return "F3 did not start measuring"
	await create_timer(0.6).timeout
	if not view.meter.text.contains("FPS"):
		return "no frame sample: " + view.meter.text
	print(view.meter.text)
	if _capture:
		await _still("meter")
		RenderingServer.render_loop_enabled = false
	else:
		for width in range(420, 1800, 157):
			root.size = Vector2i(width, 510 + width % 500)
			await process_frame
			var rect: Rect2 = view.meter.get_global_rect()
			if not root.get_visible_rect().encloses(rect) or rect.intersects(view.status_panel.get_global_rect()):
				return "meter at %s obscures status or escapes %s" % [rect, root.size]
		root.size = Driver.game_window()
		await process_frame
	# Allow one frame per missing chunk, including in slow software rendering.
	for i in 121:
		var count: int = view.terrain.get_child_count()
		await process_frame
		if view.terrain.get_child_count() == count:
			break
	await _tap(KEY_F3)
	if view.meter.visible or view.meter.is_processing():
		return "meter kept sampling while hidden"
	await _tap(KEY_ESCAPE)
	var tick: int = view.port.snapshot.tick
	await _tap(KEY_DOWN)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	page = _desk().settings
	if not paused or not page.visible:
		return "the pause menu did not open settings"
	if _capture:
		RenderingServer.render_loop_enabled = true
		await _still("pause_settings")
		print("GOCCHA_GRAPHICS_TEST_OK")
		return ""
	await _hit(page.find_child("volumeReset", true, false))
	await _hit(page.find_child("fullscreenReset", true, false))
	if page.graphics.choices.volume != 100 or page.graphics.choices.fullscreen != 0 or AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")):
		return "individual output reset did not apply"
	var initial: int = view.terrain.get_child_count()
	for i in 3:
		for key: String in ["distance", "shadows", "grass", "resolution"]:
			await _hit(page.find_child(key + str(i), true, false))
		if view.terrain.reach != Graphics.CHUNKS[i] or not is_equal_approx(root.scaling_3d_scale, Graphics.SCALE[i]):
			return "distance or resolution did not apply"
		var sun: DirectionalLight3D = view.daylight.sun
		if (sun.shadow_caster_mask != 0) != (i > 0) or (i > 0 and sun.directional_shadow_max_distance != Graphics.SHADOW[i]):
			return "shadow range did not apply"
		var error := _ranges(view.terrain, i)
		if error != "":
			return error
	await _hit(page.find_child("grassReset", true, false))
	if page.graphics.choices.grass != 1 or page.graphics.choices.resolution != 2:
		return "individual reset"
	await _hit(page.find_child("distance0", true, false))
	await _hit(page.find_child("Close", true, false))
	if not paused or not _desk().menu.visible or view.port.snapshot.tick != tick:
		return "closing settings advanced the world or skipped the menu"
	await _tap(KEY_ESCAPE)
	await process_frame
	if paused or view.terrain.get_child_count() >= initial:
		return "a shorter reach did not retire any ground"
	await _tap(KEY_ESCAPE)
	await _tap(KEY_DOWN)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _hit(page.find_child("ResetAll", true, false))
	if Graphics.new().choices != Graphics.DEFAULTS or root.scaling_3d_scale != 1.0:
		return "reset was not persisted"
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ESCAPE)
	for i in initial:
		if view.terrain.get_child_count() >= initial:
			break
		await process_frame
	if view.terrain.get_child_count() < initial:
		return "reset did not restore distant ground"
	var failure := _ranges(view.terrain, 1)
	if failure != "":
		return failure
	if _capture:
		RenderingServer.render_loop_enabled = true
		failure = await _compare()
		if failure != "":
			return failure
	print("GOCCHA_GRAPHICS_TEST_OK")
	return ""


## Every part lies inside the frame and over no other, the block of rows and the window are in the
## middle, and the controls and the 戻す each stand in one column.
func _laid_out(page: Control) -> String:
	var rows: GridContainer = page.find_child("Rows", true, false)
	var panel: PanelContainer = rows.get_parent().get_parent()
	var frame := panel.get_global_rect()
	if not page.get_viewport_rect().encloses(frame) or (frame.get_center() - page.get_viewport_rect().get_center()).length() > 1.5:
		return "the window lies at %s of %s" % [frame, page.get_viewport_rect()]
	var style := panel.get_theme_stylebox("panel")
	var inside := Rect2(frame.position + style.get_offset(), frame.size - style.get_minimum_size()).grow(0.5)
	var parts: Array[Control] = []
	for part: Control in page.find_children("*", "Control", true, false):
		if (part is Label or part is BaseButton or part is Slider) and part.is_visible_in_tree():
			parts.append(part)
	var columns := {}
	for i in parts.size():
		var rect := parts[i].get_global_rect()
		if not inside.encloses(rect):
			return "%s at %s leaves %s" % [parts[i].name, rect, inside]
		for j in i:
			if rect.intersects(parts[j].get_global_rect()):
				return "%s lies over %s" % [parts[i].name, parts[j].name]
	for i in rows.get_child_count():
		var rect: Rect2 = rows.get_child(i).get_global_rect()
		var edges := Vector2(rect.position.x, rect.end.x if i % rows.columns > 0 else 0.0)
		if not columns.get_or_add(i % rows.columns, edges).is_equal_approx(edges):
			return "%s stands beside its column" % rows.get_child(i).name
	var block := Vector2(columns[0].x, columns[rows.columns - 1].y)
	if parts.size() < Graphics.DEFAULTS.size() * 2 or absf((block.x + block.y) / 2.0 - frame.get_center().x) > 1.0:
		return "the rows from %s to %s are not in the middle of %s" % [block.x, block.y, frame]
	return ""


## In windows of every size, with any rows changed to any values: a row shows its 戻す exactly while its
## value is not the default, nothing else moves by a pixel for it, the keys reach every button there is
## and no other, and after a press the focus is on the control of the same row.
func _resets(page: Control) -> String:
	var random := RandomNumberGenerator.new()
	random.seed = 285
	var graphics: Graphics = page.graphics
	var keys := Graphics.DEFAULTS.keys()
	var places := {}
	for round in 72:
		var window := Vector2i(random.randi_range(420, 1793), random.randi_range(360, 800))
		if round < 24:
			window = [Vector2i(420, 360), Driver.game_window()][round / 12]
		# None, each row alone, all, and any.
		var changed := keys.filter(func(_key: String) -> bool: return random.randi() % 2 == 0)
		if round % 12 < 10:
			changed = [] if round % 12 == 0 else (keys.duplicate() if round % 12 == 9 else [keys[round % 12 - 1]])
		root.size = window
		Graphics.opened = window
		# The page is drawn anew once for all the changes, and not for each.
		graphics.set_block_signals(true)
		graphics.reset()
		for key: String in changed:
			if key == "fullscreen":
				graphics.choose(key, 1)
			elif key == "volume":
				graphics.choose(key, random.randi_range(0, 99))
			elif key != "display_size":
				var count: int = page.ROWS[key].size() - 1
				graphics.choose(key, (Graphics.DEFAULTS[key] + random.randi_range(1, count - 1)) % count)
		if "display_size" in changed:
			var others := graphics.sizes().filter(func(size: Vector2i) -> bool: return size != window)
			if others.is_empty():
				# In full screen on a screen smaller than every size.
				changed = changed.filter(func(key: String) -> bool: return key != "display_size")
			else:
				graphics.choose_size(others[random.randi() % others.size()])
		graphics.set_block_signals(false)
		graphics.changed.emit()
		await process_frame
		await process_frame
		var called := "%s changed, %s" % [changed, root.size]
		var wrong := _shown(page, changed, places)
		if wrong != "":
			return "%s (%s)" % [wrong, called]
		while not changed.is_empty():
			var key: String = changed.pop_at(random.randi() % changed.size())
			var everything := changed.size() > 1 and random.randi() % 4 == 0
			var button: Button = page.find_child("ResetAll" if everything else key + "Reset", true, false)
			button.grab_focus()
			await _tap(KEY_ENTER)
			await process_frame
			if everything:
				changed = []
				key = "resolution"
			wrong = _shown(page, changed, places)
			if wrong != "":
				return "%s (%s, then %s pressed)" % [wrong, called, button.name]
			var rows: GridContainer = page.find_child("Rows", true, false)
			var control := rows.get_child(page.ROWS.keys().find(key) * rows.columns + 1)
			if not control.is_ancestor_of(root.gui_get_focus_owner()):
				return "%s passed the focus to %s (%s)" % [button.name, root.gui_get_focus_owner().name, called]
	graphics.reset()
	page.open()
	return ""



## `places` holds where every part lies in a window of each size, as it was first seen.
func _shown(page: Control, changed: Array, places: Dictionary) -> String:
	for key: String in Graphics.DEFAULTS:
		if page.find_child(key + "Reset", true, false).visible != (key in changed):
			return "%s is %sthe default and its 戻す is not right" % [key, "not " if key in changed else ""]
	if page.find_child("ResetAll", true, false).disabled != changed.is_empty():
		return "the button for all rows is not right"
	var wrong := _laid_out(page)
	if wrong != "":
		return wrong
	var rects := {}
	for part: Control in page.find_children("*", "Control", true, false):
		if not part.name.ends_with("Reset"):
			rects[page.get_path_to(part)] = part.get_global_rect()
		elif part.visible and part.get_global_rect() != part.get_parent().get_global_rect():
			return "%s does not fill its place" % part.name
	for part: NodePath in rects:
		if places.get_or_add(root.size, rects)[part] != rects[part]:
			return "%s moved from %s to %s" % [part, places[root.size][part], rects[part]]
	# From the focus, by arrows and by Tab. The arrows across are the volume's own.
	var focus := root.gui_get_focus_owner()
	if focus == null:
		return "nothing has the focus"
	var reached: Array[Control] = [focus]
	for part in reached:
		if not part.is_visible_in_tree() or not page.is_ancestor_of(part) or (part is BaseButton and part.disabled):
			return "the focus can come to %s" % part.name
		var next: Array = [part.find_valid_focus_neighbor(SIDE_TOP), part.find_valid_focus_neighbor(SIDE_BOTTOM)]
		if not part is Slider:
			next += [part.find_valid_focus_neighbor(SIDE_LEFT), part.find_valid_focus_neighbor(SIDE_RIGHT)]
		for other: Control in next:
			if other != null and not other in reached:
				reached.append(other)
		var tab := part.find_next_valid_focus()
		if not tab.is_visible_in_tree() or (tab is BaseButton and tab.disabled):
			return "Tab comes to %s" % tab.name
	for part: Control in page.find_children("*", "BaseButton", true, false):
		if part.is_visible_in_tree() and not part.disabled and not part in reached:
			return "the arrows do not reach %s" % part.name
	return ""


## Cross and stick move the volume as the arrow keys do: by five at once, and by five again and again while
## held, after the pause a held key has. A stick on its way to the edge is one push.
## It stops for good when the focus goes elsewhere or the page closes, also if it is still held on the way back.
func _pad(page: Control, volume: HSlider) -> String:
	for stick: bool in [false, true]:
		for right: bool in [false, true]:
			var heard: int = page.graphics.choices.volume
			var way := 5 if right else -5
			_push(stick, right, true)
			for held: Array in [[0.0, 1], [0.45, 1], [0.05, 2], [0.05, 3], [0.05, 4], [0.05, 5]]:
				if held[0] > 0.0:
					page._process(held[0])
				if page.graphics.choices.volume != heard + way * held[1] or volume.value != page.graphics.choices.volume:
					return "%s, stick %s, went from %s to %s and not by %s steps" % [
							"right" if right else "left", stick, heard, page.graphics.choices.volume, held[1]]
			_push(stick, right, false)
			page._process(1.0)
			if page.graphics.choices.volume != heard + way * 5 or Graphics.new().choices.volume != heard + way * 5:
				return "a pad that was let go still moves the volume, or it was not saved"
			for leaving: String in ["focus", "page"]:
				_push(stick, right, true)
				var left: int = page.graphics.choices.volume
				if leaving == "focus":
					page.find_child("resolution2", true, false).grab_focus()
				else:
					page.close()
				_hold(page)
				var after: int = page.graphics.choices.volume
				if leaving == "page":
					page.open()
				volume.grab_focus()
				_hold(page)
				if after != left or page.graphics.choices.volume != left:
					return "a held pad moved the volume from %s to %s and %s after the %s left it" % [
							left, after, page.graphics.choices.volume, leaving]
				_push(stick, right, false)
	return ""


## Two frames as the engine would give them, long enough for a step each.
func _hold(page: Control) -> void:
	for frame in 2:
		if page.is_processing():
			page._process(1.0)


func _push(stick: bool, right: bool, pressed: bool) -> void:
	for part: float in ([0.6, 0.8, 1.0] if stick and pressed else [0.0]):
		var event: InputEvent
		if stick:
			event = InputEventJoypadMotion.new()
			event.axis = JOY_AXIS_LEFT_X
			event.axis_value = part if right else -part
		else:
			event = InputEventJoypadButton.new()
			event.button_index = JOY_BUTTON_DPAD_RIGHT if right else JOY_BUTTON_DPAD_LEFT
			event.pressed = pressed
		Input.parse_input_event(event)
		Input.flush_buffered_events()


## Esc while the mouse still holds the knob: what was heard last is kept, and keys write again.
func _held_knob(page: Control, volume: HSlider) -> String:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = volume.get_global_rect().get_center()
	press.global_position = press.position
	root.push_input(press, true)
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = press.position - Vector2(40, 0)
	motion.global_position = motion.position
	motion.relative = Vector2(-40, 0)
	root.push_input(motion, true)
	await process_frame
	var moved: int = page.graphics.choices.volume
	if moved >= 50 or Graphics.new().choices.volume != 80 or page.find_child("Volume", true, false).get_parent().get_child(1).text != "%d%%" % moved:
		return "the held knob at %s was written, or its number did not follow" % moved
	await _tap(KEY_ESCAPE)
	if page.visible or Graphics.new().choices.volume != moved:
		return "Esc lost the volume of a held knob"
	press.pressed = false
	root.push_input(press, true)
	await _tap(KEY_ENTER)
	volume.grab_focus()
	await _tap(KEY_RIGHT)
	return "" if page.visible and Graphics.new().choices.volume == moved + 5 else "keys no longer write after a held knob"


## Every level draws the grass as far as it says, and all else at every distance.
func _ranges(terrain: Node3D, level: int) -> String:
	var seen := {}
	for chunk in terrain.get_children():
		var bodies := {}
		for records: Array in chunk.get_meta("targets", {}).values():
			for record: Array in records:
				var shapes: Array = [record[3], record[6]].filter(func(shape: Variant) -> bool: return shape != null)
				var error := "" if bodies.has(shapes[0]) else _always_drawn(record[2], shapes, chunk)
				if error != "":
					return error
				for shape: MultiMeshInstance3D in shapes:
					bodies[shape] = true
		for batch in chunk.get_children():
			if not batch is MultiMeshInstance3D:
				continue
			if not batch.has_meta("meadow"):
				if not bodies.has(batch) and (batch.visibility_range_begin != 0 or batch.visibility_range_end != 0):
					return "something other than grass, a tree or a rock comes or goes with the distance"
				continue
			var tier: int = batch.get_meta("meadow")
			seen[tier] = true
			if batch.visibility_range_end != Graphics.MEADOW[level] + (tier - 1) * 12.0:
				return "wrong meadow range"
	if not _changes.values().any(func(ends: Array) -> bool: return ends.size() > 1):
		return "no tree of several shapes was looked at"
	return "" if seen.size() == 3 else "missing meadow tiers"


## At every distance one shape of a tree or rock is drawn: each begins where the one before it ends, measured from
## the same place, the first at the eye, and the last has no end. No level moves where that is.
func _always_drawn(body: Mesh, shapes: Array, chunk: Node) -> String:
	var ends := []
	var until := 0.0
	for shape: MultiMeshInstance3D in shapes:
		if shape.get_parent() != chunk or shape.multimesh.instance_count != shapes[0].multimesh.instance_count:
			return "a shape of a tree or rock is missing"
		if shape.visibility_range_begin != until or shape.visibility_range_begin_margin != 0 or shape.visibility_range_end_margin != 0:
			return "about %.1f m a tree or rock is drawn by none of its shapes, or by two" % until
		if shapes.size() > 1 and (not shape.custom_aabb.has_volume() or shape.custom_aabb != shapes[0].custom_aabb):
			return "the shapes of a tree or rock do not measure the distance from the same place"
		until = shape.visibility_range_end
		if shape != shapes[-1] and until <= shape.visibility_range_begin:
			return "a shape of a tree or rock hides the ones after it"
		ends.append(until)
	if until != 0.0:
		return "a tree or rock was shortened"
	return "" if _changes.get_or_add(body, ends) == ends else "a level moved where a tree or rock changes its shape"


func _still(id: String) -> void:
	for i in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("/out/%s.png" % id) != OK:
		push_error("could not capture " + id)


func _compare() -> String:
	var drive := Driver.new(self, null, null, current_scene)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(0, -110))
	for i in 8:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.frame()
	current_scene.set_process(false)
	var previous := INF
	for level in [2, 1, 0]:
		current_scene.graphics.choose("grass", level)
		await _still("meadow%d" % level)
		var primitives := Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		print("meadow ", level, " primitives ", primitives)
		if primitives <= 0 or primitives >= previous:
			return "narrowing meadow range did not reduce submitted primitives"
		previous = primitives
	return ""
