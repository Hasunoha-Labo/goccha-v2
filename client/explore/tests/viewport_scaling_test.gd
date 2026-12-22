extends SceneTree
## v1's screen scaling: the window shows at least the 1360x820 design area, the spare side shows
## more world instead of black bars, and everything on screen shares one scale. Sizes below are
## window pixels; controls and the camera work in the logical size that the stretch gives them.
## Alone, the stretch therefore shrinks small windows and never makes the logical screen narrow;
## screen_scale_test.gd covers the minimum scale the game adds. Input is checked both ways.
## Events are sent in window pixels, so the engine converts them as it does for a real mouse.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const BASE := Vector2(1360, 820)
## The base and the same shape doubled, v2's earlier window, then narrow, tall and wide ones.
const WINDOWS: Array[Vector2i] = [
	Vector2i(1360, 820), Vector2i(2720, 1640), Vector2i(1080, 640), Vector2i(520, 550),
	Vector2i(800, 600), Vector2i(600, 1000), Vector2i(1920, 1080), Vector2i(3440, 1440),
]
const START := Vector2(12.5, 8.5)
## Clear ground around the start, in metres, inside the view of the narrowest window.
const AROUND: Array[Vector2] = [Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]
## How far the requested place may lie from the pointed ground [m].
const PLACE_ERROR := 0.01

var drive: Driver


## Keeps the grabbed point under the pointer, as a dragged item has to.
class Held extends Control:
	var grab := Vector2.INF

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			grab = event.position if event.pressed else Vector2.INF
		elif event is InputEventMouseMotion and grab.is_finite():
			position += event.position - grab
		accept_event()


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	drive = Driver.new(self, ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(24, 16)), START))
	drive.frame()
	await CaseRunner.run(self, [
			_clicks_meet_the_pointed_ground, _drags_follow_the_pointer, _stop_the_minimum_scale,
			_logical_size, _clicks_meet_the_pointed_ground, _drags_follow_the_pointer],
			drive.dispose, func(ran: int) -> String:
				return "viewport scaling: %d cases over %d windows" % [ran, WINDOWS.size()])


func _resize(pixels: Vector2i) -> void:
	root.size = pixels
	await process_frame
	drive.frame(0.0)


## Sends a mouse event whose position and motion are given in logical units as window pixels.
func _send(event: InputEventMouse, at: Vector2) -> void:
	var to_window := root.get_final_transform()
	event.position = to_window * at
	if event is InputEventMouseMotion:
		event.relative = to_window.basis_xform(event.relative)
	root.push_input(event)


func _button(button: MouseButton, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	_send(event, at)


func _move(button: MouseButton, from: Vector2, to: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = to - from
	event.button_mask = 1 << (button - 1)
	_send(event, to)


## The cases before this one run as the game does, the ones after it on the stretch alone.
func _stop_the_minimum_scale() -> String:
	var minimum := root.get_node_or_null("ScreenScale")
	if minimum == null:
		return "the project does not start the minimum scale"
	minimum.free()
	return ""


func _logical_size() -> String:
	var hud: Control = drive.view.get_node("Hud").get_child(0)
	for pixels in WINDOWS:
		await _resize(pixels)
		if root.size != pixels:
			return "the window is %s, not %s" % [root.size, pixels]
		var logical := root.get_visible_rect().size
		# One factor fits the whole design area; the engine rounds sizes down to whole units.
		var wanted := Vector2(pixels) / minf(pixels.x / BASE.x, pixels.y / BASE.y)
		if absf(logical.x - wanted.x) > 1.0 or absf(logical.y - wanted.y) > 1.0:
			return "%s shows %s logical units, not %s" % [pixels, logical, wanted]
		if hud.size != logical:
			return "%s gives the HUD %s of %s" % [pixels, hud.size, logical]
		var shown := root.get_final_transform() * Rect2(Vector2.ZERO, logical)
		if shown.position.length() > 0.01 or shown.end.distance_to(Vector2(pixels)) > 0.01:
			return "%s leaves bars around %s" % [pixels, shown]
		var ahead: Vector3 = drive.view.camera.to_global(Vector3.FORWARD * 10.0)
		if drive.view.camera.unproject_position(ahead).distance_to(logical * 0.5) > 0.5:
			return "%s does not centre the camera's view" % pixels
	return ""


func _clicks_meet_the_pointed_ground() -> String:
	var view: Node3D = drive.view
	for pixels in WINDOWS:
		await _resize(pixels)
		for offset in AROUND:
			var goal := drive.here() + offset
			var ground: Vector3 = view.land.on_ground(Vector3(goal.x, 0.0, goal.y), view.player.position)
			var at: Vector2 = view.camera.unproject_position(ground)
			if not root.get_visible_rect().has_point(at):
				return "%s does not show the ground at %s" % [pixels, goal]
			var sent: int = view.port.issued.size()
			_button(MOUSE_BUTTON_LEFT, at, true)
			_button(MOUSE_BUTTON_LEFT, at, false)
			var orders: Array = view.port.issued.slice(sent)
			if orders.size() != 1 or orders[0][0] != "move_to" or orders[0][2] != "":
				return "%s: a click on %s ordered %s" % [pixels, goal, orders]
			var asked := Vector2(orders[0][1]) / GocchaExplore.UNITS_PER_TILE
			if asked.distance_to(goal) > PLACE_ERROR:
				return "%s: a click on %s asked for %s" % [pixels, goal, asked]
	return ""


## The same drag over the logical screen moves an item and turns the camera equally far in
## every window, and an item never slips from under the pointer.
func _drags_follow_the_pointer() -> String:
	var layer := CanvasLayer.new()
	layer.layer = 100
	root.add_child(layer)
	var held := Held.new()
	held.size = Vector2(52, 52)
	layer.add_child(held)
	var failure := ""
	for pixels in WINDOWS:
		held.position = Vector2(200, 200)
		await _resize(pixels)
		failure = _drag_once(held)
		if failure != "":
			failure = "%s: %s" % [pixels, failure]
			break
	layer.free()
	return failure


func _drag_once(held: Held) -> String:
	var view: Node3D = drive.view
	var sent: int = view.port.issued.size()
	# Every point lies on the smallest logical screen, 560x700.
	var inside := Vector2(9, 31)
	var path: Array[Vector2] = [held.position + inside, Vector2(431, 262), Vector2(377, 505)]
	_button(MOUSE_BUTTON_LEFT, path[0], true)
	for i in range(1, path.size()):
		_move(MOUSE_BUTTON_LEFT, path[i - 1], path[i])
		if (held.position + inside).distance_to(path[i]) > 0.01:
			return "the item grabbed at %s is at %s with the pointer at %s" % [inside, held.position, path[i]]
	_button(MOUSE_BUTTON_LEFT, path[-1], false)
	if held.grab.is_finite() or view.port.issued.size() != sent:
		return "the drag did not end on the item, or reached the world"
	var yaw: float = view.camera.yaw
	var from := Vector2(420, 400)
	_button(MOUSE_BUTTON_RIGHT, from, true)
	_move(MOUSE_BUTTON_RIGHT, from, from + Vector2(100, 0))
	_button(MOUSE_BUTTON_RIGHT, from + Vector2(100, 0), false)
	var turned := absf(wrapf(view.camera.yaw - yaw, -180.0, 180.0))
	if absf(turned - 100.0 * Driver.DEGREES_PER_PIXEL) > 0.01:
		return "a right-drag over 100 logical units turned the camera %.3f degrees" % turned
	return ""
