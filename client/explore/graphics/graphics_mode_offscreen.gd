extends SceneTree
## The saved window, its size and the volume on a real window, that of a virtual display, with a settings
## file of its own. graphics_test.gd covers the rest without one.
## just pixels:
const Graphics := preload("res://explore/graphics/graphics.gd")
var _dir := DirAccess.create_temp("graphics-mode")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Graphics.path = _dir.get_current_dir().path_join("graphics.cfg")
	var config := ConfigFile.new()
	config.set_value("graphics", "volume", 0)
	config.set_value("graphics", "fullscreen", 1)
	config.set_value("graphics", "display_size", Vector2i(800, 450))
	if config.save(Graphics.path) != OK:
		_fail("could not prepare settings")
		return
	var settings := Graphics.new()
	settings.start(root)
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_FULLSCREEN:
		_fail("startup did not apply fullscreen")
		return
	if not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")):
		_fail("startup did not mute Master")
		return
	var player := AudioStreamPlayer.new()
	player.stream = AudioStreamGenerator.new()
	root.add_child(player)
	player.play()
	if not player.playing or not AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")):
		_fail("playing sound escaped Master mute")
		return
	settings.choose("volume", 50)
	if AudioServer.is_bus_mute(AudioServer.get_bus_index("Master")) or not is_equal_approx(db_to_linear(AudioServer.get_bus_volume_db(0)), 0.5):
		_fail("playing sound did not follow new Master volume")
		return
	settings.choose("fullscreen", 0)
	if DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED or DisplayServer.window_get_size() != Vector2i(800, 450):
		_fail("windowed selection did not apply chosen size")
		return
	var screen := DisplayServer.window_get_current_screen()
	var center := DisplayServer.screen_get_position(screen) + (DisplayServer.screen_get_size(screen) - Vector2i(800, 450)) / 2
	if DisplayServer.window_get_position() != center:
		_fail("window size choice did not center window: %s vs %s" % [DisplayServer.window_get_position(), center])
		return
	DisplayServer.window_set_size(Vector2i(960, 540))
	DisplayServer.window_set_position(Vector2i(20, 30))
	await create_timer(0.3).timeout
	settings.choose("resolution", 1)
	var next := Graphics.new()
	next.start(root)
	if next.shown_size() != Vector2i(960, 540) or next.choices.display_size != Vector2i(800, 450) or DisplayServer.window_get_position() != Vector2i(20, 30):
		_fail("a window resized by hand is not shown, was saved, or was moved by another choice or page")
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
	var maximized := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED
	settings.choose("volume", 0)
	if maximized and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_MAXIMIZED:
		_fail("volume change altered maximized window")
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	await create_timer(0.3).timeout
	if not settings.fullscreen() or settings.shown_size() != Vector2i(800, 450):
		_fail("full screen turned on by the system is not shown")
		return
	settings.choose_size(Vector2i(1024, 640))
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	await create_timer(0.3).timeout
	if DisplayServer.window_get_size() != Vector2i(1024, 640):
		_fail("a size chosen in full screen did not reach the window when the system ended it: %s" % DisplayServer.window_get_size())
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	await create_timer(0.3).timeout
	settings.reset()
	await create_timer(0.3).timeout
	if settings.fullscreen() or Graphics.new().choices != Graphics.DEFAULTS:
		_fail("reset did not bring the window back")
		return
	player.queue_free()
	print("GOCCHA_GRAPHICS_MODE_OFFSCREEN_OK")
	quit(0)


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
