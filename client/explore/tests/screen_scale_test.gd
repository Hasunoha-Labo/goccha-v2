extends SceneTree
## The minimum UI scale as the project starts it: ordinary windows look exactly as the
## project's stretch makes them, small ones keep legible text, and every control that takes the
## mouse stays on screen and under the pointer. Events are sent in window pixels.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const ScreenScale := preload("res://explore/ui/screen_scale.gd")
## Window pixels -> [logical size, window pixels per logical unit].
const ORDINARY := {
	Vector2i(1360, 820): [Vector2(1360, 820), 1.0],
	Vector2i(1080, 640): [Vector2(1383.75, 820), 0.7805],
	Vector2i(1920, 1080): [Vector2(1457.78, 820), 1.3171],
	Vector2i(3440, 1440): [Vector2(1958.89, 820), 1.7561],
}
const SMALL := {
	Vector2i(520, 550): [Vector2(693.33, 733.33), 0.75],
	Vector2i(800, 600): [Vector2(1066.67, 800), 0.75],
	Vector2i(600, 1000): [Vector2(800, 1333.33), 0.75],
	Vector2i(420, 800): [Vector2(560, 1066.67), 0.75],
	# Too low for the folio at the minimum scale: the room wins.
	Vector2i(480, 360): [Vector2(933.33, 700), 0.5143],
}
const START := Vector2(12.5, 8.5)
const AROUND: Array[Vector2] = [Vector2(2, 0), Vector2(-2, 0), Vector2(0, 2), Vector2(0, -2)]

var drive: Driver
var scaler: ScreenScale
var controls := 0


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	drive = Driver.new(self, ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(24, 16)), START))
	drive.frame()
	await CaseRunner.run(self, [_started_by_the_project, _sizes, _degenerate_sizes, _clicks,
			_controls_stay_reachable, _unstretched, _a_second_one_is_idle, _leaves_no_trace],
			func() -> void: await drive.dispose(), func(ran: int) -> String:
				return "screen scale: %d cases, %d controls under the pointer" % [ran, controls])


func _resize(pixels: Vector2i) -> void:
	root.size = pixels
	# The bag lays itself out on the frame after it hears of the new size.
	await process_frame
	await process_frame
	drive.frame(0.0)


func _send(event: InputEventMouse, at: Vector2) -> void:
	event.position = root.get_final_transform() * at
	root.push_input(event)


func _started_by_the_project() -> String:
	scaler = root.get_node_or_null("ScreenScale")
	if scaler == null or not scaler.active:
		return "the project does not start the minimum scale"
	return ""


## A minimized window reports no size. The headless window cannot go below the engine's own
## 64x64, so sizes under that are only put to the calculation.
func _degenerate_sizes() -> String:
	var base := Vector2(root.content_scale_size)
	var most := maxf(base.x / ScreenScale.MIN_ROOM.x, base.y / ScreenScale.MIN_ROOM.y)
	for pixels: Vector2 in [Vector2.ZERO, Vector2(0, 500), Vector2(500, 0), Vector2(-1, -1),
			Vector2.ONE, Vector2(1, 4000), Vector2(8000, 1), Vector2(64, 64)]:
		for design: Vector2 in [base, Vector2.ZERO]:
			var factor := ScreenScale.factor(pixels, design)
			if not is_finite(factor) or factor < 1.0 or factor > most + 0.001:
				return "a window of %s for %s is scaled by %s" % [pixels, design, factor]
	if ScreenScale.factor(Vector2.ZERO, base) != 1.0:
		return "a window without a size is scaled"
	await _resize(Vector2i(520, 550))
	await _resize(Vector2i.ZERO)
	if not root.get_visible_rect().size.is_finite() or not is_finite(root.content_scale_factor):
		return "the smallest window shows %s" % root.get_visible_rect().size
	await _resize(Vector2i(1360, 820))
	if root.content_scale_factor != 1.0 or root.get_visible_rect().size != Vector2(1360, 820):
		return "the base window comes back as %s" % root.get_visible_rect().size
	return ""


func _sizes() -> String:
	# Growing back checks that a small window leaves nothing behind.
	for windows: Dictionary in [ORDINARY, SMALL, ORDINARY]:
		for pixels: Vector2i in windows:
			await _resize(pixels)
			var logical := root.get_visible_rect().size
			var scale := root.get_final_transform().get_scale()
			var wanted: Vector2 = windows[pixels][0]
			print("%s: %s logical, %.4f x %.4f pixels per unit" % [pixels, logical, scale.x, scale.y])
			if (logical - wanted).abs().max(Vector2.ONE) != Vector2.ONE:
				return "%s shows %s logical units, not %s" % [pixels, logical, wanted]
			if absf(scale.x - windows[pixels][1]) > 0.002 or absf(scale.y - windows[pixels][1]) > 0.002:
				return "%s draws at %s, not %s" % [pixels, scale, windows[pixels][1]]
			var hud: Control = drive.view.get_node("Hud").get_child(0)
			if not hud.size.is_equal_approx(logical):
				return "%s gives the HUD %s of %s" % [pixels, hud.size, logical]
	return ""


func _clicks() -> String:
	var view: Node3D = drive.view
	for pixels: Vector2i in SMALL:
		await _resize(pixels)
		for offset in AROUND:
			var goal := drive.here() + offset
			var ground: Vector3 = view.land.on_ground(Vector3(goal.x, 0.0, goal.y), view.player.position)
			var sent: int = view.port.issued.size()
			for pressed in [true, false]:
				var event := InputEventMouseButton.new()
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = pressed
				_send(event, view.camera.unproject_position(ground))
			var orders: Array = view.port.issued.slice(sent)
			if orders.size() != 1 or orders[0][0] != "move_to" or orders[0][2] != "":
				return "%s: a click on %s ordered %s" % [pixels, goal, orders]
			var asked := Vector2(orders[0][1]) / GocchaExplore.UNITS_PER_TILE
			if asked.distance_to(goal) > 0.01:
				return "%s: a click on %s asked for %s" % [pixels, goal, asked]
	return ""


## The game as a player starts it, with supplies to pick up beside the start.
func _controls_stay_reachable() -> String:
	await drive.dispose()
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	drive.tap(KEY_G)
	drive.frame()
	if drive.view.port.objects.bag.items.is_empty():
		return "nothing went into the bag at the start"
	drive.tap(KEY_TAB)
	for windows: Dictionary in [SMALL, ORDINARY]:
		for pixels: Vector2i in windows:
			await _resize(pixels)
			var screen := root.get_visible_rect()
			var found := 0
			for control: Control in drive.view.get_node("Hud").find_children("*", "Control", true, false):
				if not control.is_visible_in_tree() or control.mouse_filter != Control.MOUSE_FILTER_STOP:
					continue
				var rect := control.get_global_rect()
				if not screen.grow(0.5).encloses(rect):
					return "%s cuts off %s at %s of %s" % [pixels, control.get_path(), rect, screen]
				if control is BaseButton:
					_send(InputEventMouseMotion.new(), rect.get_center())
					if root.gui_get_hovered_control() != control:
						return "%s: %s is not under the pointer" % [pixels, control.get_path()]
					found += 1
			if found == 0:
				return "%s shows no button of the open bag" % pixels
			controls += found
	drive.tap(KEY_TAB)
	return ""


## A script that turns stretching off works in window pixels, also from a small window.
func _unstretched() -> String:
	await _resize(Vector2i(520, 550))
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	await process_frame
	var plain := root.get_visible_rect().size
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	await process_frame
	var back := root.get_final_transform().get_scale()
	if plain != Vector2(520, 550) or absf(back.x - 0.75) > 0.002:
		return "without stretching 520x550 shows %s, and stretched again draws at %s" % [plain, back]
	return ""


func _a_second_one_is_idle() -> String:
	await _resize(Vector2i(520, 550))
	var before := root.content_scale_factor
	var second := ScreenScale.new()
	root.add_child(second)
	var idle := not second.active and scaler.active
	second.free()
	if not idle or root.content_scale_factor != before:
		return "a second one took over, or its end reset the scale to %s" % root.content_scale_factor
	return ""


func _leaves_no_trace() -> String:
	await _resize(Vector2i(520, 550))
	scaler.free()
	return "" if root.content_scale_factor == 1.0 else "the scale stays after its node is gone"
