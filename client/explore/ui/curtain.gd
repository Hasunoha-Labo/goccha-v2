extends CanvasLayer
## The dark over the whole screen while something is done that takes longer than a frame. It falls,
## and the thing is done only once a frame has shown nothing but the dark; it lifts from the frame
## after. So no picture shows half of the change, and a long one never looks like a stopped game.
## Until it lifts, whatever is pressed is dropped. That holds for what is pressed while the thing is
## being done as well, which reaches the game at the start of the frame after. A key that is still
## held then counts from there on, as it does at any other time.

const FALL_SECONDS := 0.25
const LIFT_SECONDS := 0.4
## The most that one frame moves it [s]. The frame after the thing carries all the time that took,
## and would lift the dark at once.
const LONGEST_STEP := 0.05
## Over every window and line of the scene.
const LAYER := 10

enum { UP, FALLING, DOWN, LIFTING }

var _state := UP
var _dark := ColorRect.new()
var _thing := Callable()


func _init() -> void:
	name = "Curtain"
	layer = LAYER
	hide()
	_dark.color = Color(0, 0, 0, 0)
	_dark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_dark)


## Does `thing` behind the dark. Nothing while another is on its way.
func fall(thing: Callable) -> void:
	if blocks():
		return
	_thing = thing
	_state = FALLING
	show()
	# A hint under the pointer is a window of its own, over every layer. This takes it away, and one
	# that is about to come.
	get_viewport().gui_disable_input = true
	get_viewport().gui_disable_input = false


## How dark the screen is, 0 to 1.
func darkness() -> float:
	return _dark.color.a


## Whether the player's hands are kept from the game.
func blocks() -> bool:
	return _state in [FALLING, DOWN] or _state == LIFTING and darkness() == 1.0


## Once a frame, after everything else of it.
func advance(real_delta: float) -> void:
	var step := minf(real_delta, LONGEST_STEP)
	match _state:
		FALLING:
			_dark.color.a = move_toward(darkness(), 1.0, step / FALL_SECONDS)
			if darkness() == 1.0:
				_state = DOWN
		DOWN:
			# First, so that the dark lifts whatever becomes of the thing.
			_state = LIFTING
			_thing.call()
			_thing = Callable()
		LIFTING:
			_dark.color.a = move_toward(darkness(), 0.0, step / LIFT_SECONDS)
			if darkness() == 0.0:
				_state = UP
				hide()


## The last node of the scene hears of everything first. What is let go still gets through: whoever
## heard the press before the dark must not wait for its end for ever.
func _input(event: InputEvent) -> void:
	var let_go := (event is InputEventKey or event is InputEventMouseButton) and not event.is_pressed()
	if blocks() and not let_go:
		get_viewport().set_input_as_handled()
