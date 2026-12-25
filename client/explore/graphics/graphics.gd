extends RefCounted
## Local display preferences. Only the view reads these, never the world or a journey.
signal changed

static var path := "user://graphics.cfg"
const WholeFile := preload("res://explore/whole_file.gd")
const DEFAULTS := {"resolution": 2, "distance": 2, "grass": 1, "shadows": 2, "metrics": 0,
		"volume": 100, "fullscreen": 0, "display_size": Vector2i.ZERO}
const SCALE := [0.5, 0.75, 1.0]
const CHUNKS := [3.0, 4.0, 5.0]
const MEADOW := [44.0, 64.0, 88.0]
const SHADOW := [0.0, 20.0, 32.0]
## The sizes offered, 16:9 and 16:10, from the smallest to the largest. Pixels, also where the system scales.
const SIZES := [Vector2i(640, 360), Vector2i(800, 450), Vector2i(960, 540),
		Vector2i(1024, 640), Vector2i(1280, 720), Vector2i(1280, 800),
		Vector2i(1366, 768), Vector2i(1440, 900), Vector2i(1600, 900),
		Vector2i(1680, 1050), Vector2i(1920, 1080), Vector2i(1920, 1200),
		Vector2i(2560, 1440), Vector2i(2560, 1600), Vector2i(3840, 2160)]
const NOTHING := Vector2i(-1, -1)

## Whether the saved window has been asked for. Only the first page of a run does it: the next one,
## on the way into a journey, finds the window where the player has put it since.
static var started := false
## The size the game opened with, which is the default size on this machine.
static var opened := Vector2i.ZERO
## The size the window still has to take, ZERO for the one it opened with. It waits here, and not in a page,
## until the window can take it. A size the player gives the window by hand after that is nobody's to change.
static var owed := NOTHING
## How long the system still slides the window out of full screen [s]. It then gives it its former size.
static var sliding := 0.0

var choices := DEFAULTS.duplicate()
var saved := true
## The game's own window, from start() on. A capture that comes to resize it is stopped and drawn
## with Mesa instead (tools/offscreen/native_window.gd).
var _window: Window


func _init() -> void:
	var config := ConfigFile.new()
	if FileAccess.file_exists(path) and config.load(path) == OK:
		for key: String in DEFAULTS:
			var value: Variant = config.get_value("graphics", key, DEFAULTS[key])
			if key == "display_size":
				if value is Vector2i and value.x >= 320 and value.y >= 200 and value.x < 16384 and value.y < 16384:
					choices[key] = value
				continue
			var count := 101 if key == "volume" else (2 if key in ["metrics", "fullscreen"] else 3)
			if value is int and value >= 0 and value < count:
				choices[key] = value


## Lets the saved choices take effect on the game's window and its sound.
func start(on: Window) -> void:
	_window = on
	_window.get_tree().process_frame.connect(_look)
	_set_volume()
	if not started:
		started = true
		opened = _window.size
		owed = NOTHING if choices.display_size == Vector2i.ZERO else choices.display_size
		_apply_window()
	scale_3d()


func choose(key: String, index: int) -> void:
	var turned := key == "fullscreen" and fullscreen() != (index == 1)
	choices[key] = index
	if key == "volume":
		_set_volume()
	elif turned:
		_apply_window()
	_store()


## The volume under a held knob: heard at once, written when the knob is let go.
func preview_volume(value: int) -> void:
	choices.volume = value
	_set_volume()


## The default is kept as ZERO, so that it stays the default on another screen.
func choose_size(size: Vector2i) -> void:
	choices.display_size = Vector2i.ZERO if size == default_size() else size
	owed = choices.display_size
	_settle()
	_store()


func reset() -> void:
	choices = DEFAULTS.duplicate()
	_set_volume()
	owed = choices.display_size
	_apply_window()
	_store()


## What the window is now, also after the system's own buttons.
func fullscreen() -> bool:
	return _mode() in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


## What the system says of the window. A headless run always says minimised, so there the choice counts.
func _mode() -> Window.Mode:
	if DisplayServer.get_name() == "headless":
		return Window.MODE_FULLSCREEN if choices.fullscreen == 1 else Window.MODE_WINDOWED
	return _window.mode


## What can be chosen now: whatever fits, and the present size.
func sizes() -> Array[Vector2i]:
	var room := _room()
	var found: Array[Vector2i] = []
	for size: Vector2i in SIZES + [_window.size, shown_size()]:
		if not found.has(size) and (_within(size, room) or size == _window.size):
			found.append(size)
	found.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.x * a.y < b.x * b.y)
	return found


## The size in force: the window's own, and in full screen the one the world is drawn in.
func shown_size() -> Vector2i:
	if not fullscreen() or choices.display_size == Vector2i.ZERO:
		return _window.size
	return fitting(choices.display_size, _window.size)


## The size the game opened with, and in full screen the screen's own.
func default_size() -> Vector2i:
	return _window.size if fullscreen() else opened


## Whether the window or a choice is now another than the default.
func differs(key: String) -> bool:
	match key:
		"fullscreen":
			return int(fullscreen()) != DEFAULTS.fullscreen
		"display_size":
			return shown_size() != default_size()
	return choices[key] != DEFAULTS[key]


## `size`, or the largest of SIZES that fits when this screen is too small for it.
static func fitting(size: Vector2i, room: Vector2i) -> Vector2i:
	if _within(size, room):
		return size
	var best := room
	for smaller: Vector2i in SIZES:
		if _within(smaller, room):
			best = smaller
	return best


static func _within(size: Vector2i, room: Vector2i) -> bool:
	return size.x <= room.x and size.y <= room.y


## In full screen the world is drawn in the chosen size and spread over the screen, the text is not.
## Deferred, because the journey answers `changed` with the scale of a window.
func scale_3d() -> void:
	var share := 1.0
	if fullscreen() and _window.size.x > 0 and _window.size.y > 0:
		var part := Vector2(shown_size()) / Vector2(_window.size)
		share = minf(1.0, minf(part.x, part.y))
	_window.set_deferred("scaling_3d_scale", SCALE[choices.resolution] * share)


func _set_volume() -> void:
	var master := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_mute(master, choices.volume == 0)
	AudioServer.set_bus_volume_db(master, linear_to_db(maxi(choices.volume, 1) / 100.0))


## Turns to the chosen mode if the window is in the other one, and gives it the size it still has to take.
func _apply_window() -> void:
	var full: bool = choices.fullscreen == 1
	if fullscreen() != full:
		_turn(full)
		if not full:
			sliding = _slide()
	_settle()


func _turn(full: bool) -> void:
	_window.mode = Window.MODE_FULLSCREEN if full else Window.MODE_WINDOWED


## Only macOS slides, for less than a second, and tells nobody when it is done. A window that its own
## button takes out of full screen says it is out after the slide.
func _slide() -> float:
	return 1.5 if DisplayServer.get_name() == "macOS" else 0.0


func _delta() -> float:
	return _window.get_process_delta_time()


## Every frame, because no signal tells that the system's button has ended full screen.
func _look() -> void:
	if sliding > 0.0:
		sliding = 0.0 if fullscreen() else maxf(sliding - _delta(), 0.0)
	_settle()


## Gives the window the size it still has to take, in the middle of its screen, as soon as it can take one.
## One that has the size stays put. Only a window that is known to be out of full screen can take a size:
## of a minimised one X11 does not say that it is in full screen.
func _settle() -> void:
	if owed == NOTHING or sliding > 0.0 or not _mode() in [Window.MODE_WINDOWED, Window.MODE_MAXIMIZED]:
		return
	var size := opened if owed == Vector2i.ZERO else fitting(owed, _room())
	owed = NOTHING
	if _mode() == Window.MODE_MAXIMIZED:
		_turn(false)
	if _window.size == size:
		return
	_window.size = size
	var usable := _usable()
	if usable.has_area():
		var border := _border()
		# The game can open larger than the room there is. Its title bar stays in reach.
		var corner := usable.position + (usable.size - size - border.size) / 2
		_window.position = corner.max(usable.position) - border.position


## The largest size that fits: the screen without the system's bars and the window's own title bar.
func _room() -> Vector2i:
	if fullscreen():
		return _window.size
	var usable := _usable()
	return usable.size - _border().size if usable.has_area() else Vector2i(16384, 16384)


## The part of the window's screen that the system leaves free. Empty where there is no screen.
func _usable() -> Rect2i:
	return DisplayServer.screen_get_usable_rect(_window.current_screen)


## Where the title bar and the edges begin, seen from the picture, and how much they add to its size.
func _border() -> Rect2i:
	return Rect2i(_window.get_position_with_decorations() - _window.position,
			_window.get_size_with_decorations() - _window.size)


func _store() -> void:
	var config := ConfigFile.new()
	if FileAccess.file_exists(path):
		config.load(path)
	for key: String in DEFAULTS:
		config.set_value("graphics", key, choices[key])
	saved = WholeFile.replace(path, config.encode_to_text())
	changed.emit()
	scale_3d()
