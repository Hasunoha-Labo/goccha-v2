extends Node
## What becomes of a key. It is read as the actions it is on (actions.gd), and they go down through
## the open windows, the upper one first, to the world. Each window uses an action, lets it through
## by name (`passing`), or it ends there: a window lets nothing through until it says so.
##
## The steps, the camera, the aim and the rims last while a key is held and are read every frame.
## They ask here (`pressed`, `axis`, `vector`) and not Input, for what ended at a window is not held
## for the world, however long it lasts and also once the window has closed.
##
## The mouse is not read here. It means what lies under the pointer.

const Actions := preload("res://explore/ui/actions.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")

## Goes on while its key is held.
const REPEATS: Array[StringName] = [&"ui_up", &"ui_down", &"explore_zoom_in", &"explore_zoom_out"]
## Works in the world with Alt as well, which shows there what can be taken: so does what lasts while it is held.
const WITH_ALT: Array[StringName] = [&"take", &"take_next", &"explore_pause", &"explore_metrics",
	&"explore_zoom_in", &"explore_zoom_out", &"explore_camera_reset", &"chart"]

## Every press of a key or a mouse button, before any window has it and whatever it goes on to do there.
signal pressed_first(event: InputEvent)

## Gives the windows there are now, the upper first. Each has `passing`, `keeps_keys()`, whether it is
## open, and `use(given)`, whether it had a use for one of the actions given.
var windows: Callable
## `use(given)` of everyone a key goes on to, in this order, once every window has let it through.
var world: Array[Callable] = []

static var _ended := {}
## `use` of whoever used the press of each repeating action, by action name. Its repeats go there
## and nowhere else until the key is let go, whatever else is pressed or opens since.
var _repeaters := {}


static func pressed(action: StringName) -> bool:
	return Input.is_action_pressed(action) and action not in _ended


static func axis(negative: StringName, positive: StringName) -> float:
	return float(pressed(positive)) - float(pressed(negative))


static func vector(left: StringName, right: StringName, up: StringName, down: StringName) -> Vector2:
	return Vector2(axis(left, right), axis(up, down)).limit_length(1.0)


func _init(open_windows: Callable, goes_to: Array[Callable]) -> void:
	name = "PressOrder"
	windows = open_windows
	world = goes_to
	# The pause menu is a window as well.
	process_mode = PROCESS_MODE_ALWAYS


# A key that was down before the scene began ended nowhere.
func _enter_tree() -> void:
	_ended.clear()
	_repeaters.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_repeaters.clear()


func _input(event: InputEvent) -> void:
	if (event is InputEventKey or event is InputEventMouseButton) and event.is_pressed() and not event.is_echo() and not get_tree().paused:
		pressed_first.emit(event)
	var key := event as InputEventKey
	if key == null:
		return
	if key.pressed:
		if _give(key):
			get_viewport().set_input_as_handled()
		return
	for action: StringName in Actions.TABLE:
		if key.is_action(action):
			_ended.erase(action)
			_repeaters.erase(action)


## Whether somebody used it.
func _give(key: InputEventKey) -> bool:
	var left := meant(key)
	if key.echo:
		return _repeat(left)
	if left.is_empty() and KeyNames.is_modifier(key):
		return false
	var lasting := left.filter(func(action: StringName) -> bool: return Actions.held(action))
	var owner := Callable()
	var reached := left
	for window: Object in windows.call():
		if window.use(left):
			owner = Callable(window, &"use")
			reached = left
			left = []
			break
		# Asked after its turn: a menu that any key closes lets that key go on.
		if window.keeps_keys():
			left = left.filter(func(action: StringName) -> bool: return action in window.passing)
			if left.is_empty():
				break
	for action: StringName in lasting:
		if action in left:
			_ended.erase(action)
		else:
			_ended[action] = true
	for use: Callable in world if not left.is_empty() else []:
		if use.call(left):
			owner = use
			reached = left
			break
	for action: StringName in REPEATS:
		if key.is_action(action):
			if owner.is_valid() and action in reached:
				_repeaters[action] = owner
			else:
				_repeaters.erase(action)
	return owner.is_valid()


## Sends a repeat only to whoever received its press, and only while that receiver is still running.
func _repeat(left: Array) -> bool:
	var used := false
	var called := {}
	for action: StringName in left:
		var owner: Callable = _repeaters.get(action, Callable())
		if not owner.is_valid() or called.has(owner):
			continue
		var target := owner.get_object()
		if target is Node and not target.can_process():
			continue
		called[owner] = true
		var mine := left.filter(func(each: StringName) -> bool: return _repeaters.get(each) == owner)
		used = owner.call(mine) or used
	return used


## Whether `action` does without regard to Alt what it does. Alt says something of its own only where it
## shows what can be taken: what never works there does not ask for it, nor does the key that always leads out.
static func with_alt(action: StringName) -> bool:
	return Actions.held(action) or action in WITH_ALT or not Actions.meet(action, &"show_takeable")


## The actions that `key` is on, as far as it can mean them with what else is held.
static func meant(key: InputEventKey) -> Array:
	return Actions.TABLE.keys().filter(func(action: StringName) -> bool:
		if key.echo:
			return action in REPEATS and key.is_action(action) and not key.is_command_or_control_pressed()
		if not key.is_action(action) and not KeyNames.answers(key, action):
			return false
		return Actions.held(action) or not key.is_command_or_control_pressed() and (not key.alt_pressed or with_alt(action)))
