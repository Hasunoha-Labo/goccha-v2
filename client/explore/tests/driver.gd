extends RefCounted
## Plays the exploration scene the way a person does: raw key and mouse events only.
## Held keys go through Input (polled by the view); clicks, wheel and drags go to the viewport.

const PersonView := preload("res://explore/person_view.gd")
const SoundClock := preload("res://explore/tests/sound_clock.gd")
const SCENE := "res://explore/explore.tscn"
const FIXTURE_SEED := 7
const DT := 1.0 / 30.0
## A waypoint counts as reached within this many tiles; one frame walks about 0.08.
const ARRIVE := 0.1
## Degrees of camera yaw per pixel of right-drag, as free_camera.gd turns it.
const DEGREES_PER_PIXEL := 0.3
const STUCK_FRAMES := 90
## From how far a driven scene takes a thing [tiles]: anywhere in the world's reach, so one G
## is one thing within the frame, which most scripts are written for. The game does not: it
## walks up to `take_within_percent` of content/ui/taking.json first. kneel_pickup_test.gd and
## kneel_save_test.gd set the game's value again and play the walk, the latter from a
## journey's start; kneel_pickup_test.gd also holds a scene built without this to the table.
const TAKE_WITHIN := INF

var tree: SceneTree
var view: Node3D
var _sounds: SoundClock


## The window the game opens in. A headless run starts with 64x64 pixels, which the game fits
## as a narrow window.
static func game_window() -> Vector2i:
	return Vector2i(ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height"))


## `world` answers like GocchaExplore; null plays the frontier fixture, which the tests'
## routes and places are written for. `figure` stands in for the protagonist; null uses the
## real one. `running` is a game already started, on whatever world it chose itself.
func _init(scene_tree: SceneTree, world: Object = null, figure: Node3D = null, running: Node3D = null) -> void:
	tree = scene_tree
	# Scripts run many frames of the game in one of the engine's and count on whom they see.
	PersonView.at_once = true
	# Attach to an already running game without changing its processing or dependencies.
	if running != null:
		view = running
		_sounds = SoundClock.of(view)
		_take_from_afar()
		return
	view = load(SCENE).instantiate()
	view.world = world if world != null else GocchaExplore.frontier(FIXTURE_SEED)
	view.player = figure
	tree.root.add_child(view)
	view.set_process(false)
	_sounds = SoundClock.of(view)
	_take_from_afar()


## Gives the scene TAKE_WITHIN. One that failed to start has neither node.
func _take_from_afar() -> void:
	if view.get("pickup") != null and view.get("orders") != null:
		view.pickup.take_within = TAKE_WITHIN
		view.orders.take_within = TAKE_WITHIN


## One frame of the game, and then the sounds it leaves under way go on for as long as it lasts.
func frame(dt := DT) -> void:
	view.tick(dt)
	_sounds.run(dt)


## Takes what is offered, one G a step, until `left` things lie in sight. Each G has to take the
## very thing on offer: "" or which one stayed and what the world answered.
func gather(left := 0, step := 0.0) -> String:
	var port: RefCounted = view.port
	for i in port.objects.items.size() - left:
		var target: int = view.pickup.target
		if target == 0:
			return "nothing is offered with %d things still lying" % port.objects.items.size()
		var asked: int = port.issued.size()
		tap(KEY_G)
		frame(step)
		for item: Dictionary in port.objects.items:
			if item.observed_id == target:
				return "G %d left %s (%d) lying: sent %s" % [i + 1, item.name, target, port.issued.slice(asked)]
	return ""


## Moves what G takes on to the thing at hand called `name`, by X; false when there is none.
func choose_at_hand(name: String) -> bool:
	var pickup: Node = view.pickup
	for i in pickup._choices.size():
		if pickup._choices[pickup.target] == name:
			return true
		tap(KEY_X)
		frame(0.0)
	return false


## Closes the scene the way a window close does (the sounds let go first) and frees it.
func dispose() -> void:
	await view.close()
	view.free()


func hold(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func tap(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.pressed = pressed
		tree.root.push_input(event)


## Mouse events are given in viewport pixels, so the window size cannot rescale them.
func _mouse(event: InputEvent) -> void:
	tree.root.push_input(event, true)


func wheel(button: MouseButton) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = pressed
		_mouse(event)


func click(button: MouseButton, at: Vector2) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.position = at
		event.pressed = pressed
		_mouse(event)


## A press that stays within the camera's slop is a click, so a shorter drag swings sideways
## past it and back: the view turns by `relative` all the same.
func drag(button: MouseButton, relative: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = button
	press.pressed = true
	_mouse(press)
	var swing := Vector2(40, 0) if relative.length() <= view.camera.CLICK_SLOP else Vector2.ZERO
	for by: Vector2 in [relative + swing, -swing]:
		if by == Vector2.ZERO:
			continue
		var motion := InputEventMouseMotion.new()
		motion.relative = by
		motion.button_mask = 1 << (button - 1)
		_mouse(motion)
	var release := press.duplicate()
	release.pressed = false
	_mouse(release)


## The way below ground in sight that is nearest to the player, or {}: from afar more than one is seen.
static func nearest_gate(port: RefCounted) -> Dictionary:
	var gates: Array = port.snapshot.entities.filter(func(e: Dictionary) -> bool: return e.visible and e.kind == "dungeon_entrance")
	var away := func(e: Dictionary) -> float: return Vector2(e.position - port.snapshot.player.position).length()
	gates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return away.call(a) < away.call(b))
	return gates[0] if not gates.is_empty() else {}


## Where the view drew the player, on the ground plane.
func here() -> Vector2:
	return Vector2(view.player.position.x, view.player.position.z)


## Lets the player come to a stand.
func rest() -> void:
	while view.port.coast() > 0.0:
		frame()


## Right-drags the camera until its forward points along `direction` on the ground.
func face(direction: Vector2) -> void:
	var target := rad_to_deg(atan2(-direction.x, -direction.y))
	var error := wrapf(target - view.camera.yaw, -180.0, 180.0)
	if absf(error) > 0.2:
		drag(MOUSE_BUTTON_RIGHT, Vector2(-error / DEGREES_PER_PIXEL, 0.0))


## Holds Up, steering with the camera, until the player stands at `target`. The key is let go as
## far before it as the player then still goes.
## Calls `each_frame` after every frame; it returns "" or a failure.
func walk_to(target: Vector2, each_frame: Callable) -> String:
	var best := INF
	var since_best := 0
	var failure := ""
	while failure == "":
		var offset := target - here()
		var runs_on: float = view.port.coast()
		if offset.length() <= ARRIVE + runs_on:
			hold(KEY_UP, false)
			if runs_on == 0.0:
				break
			frame()
			failure = each_frame.call()
			continue
		if offset.length() < best - 0.01:
			best = offset.length()
			since_best = 0
		else:
			since_best += 1
			if since_best > STUCK_FRAMES:
				failure = "stuck at %s on the way to %s" % [here(), target]
				break
		face(offset)
		hold(KEY_UP, true)
		frame()
		failure = each_frame.call()
	hold(KEY_UP, false)
	frame()
	return failure
