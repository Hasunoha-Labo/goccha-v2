extends "res://explore/inventory/folio_stage.gd"
## The folio and the world share the mouse: while a piece is in the hand the right button and the
## wheel turn it and nothing else, what is picked up by pointing is worn from its quick slot
## and stays on, and the card the world's menu leaves on a thing is the only card while it
## shows. Played on the real world and bridge.

const Pointer := preload("res://explore/world_pointer.gd")
const SWORD := "鉄製の剣"


func _suite() -> String:
	return "world_folio_test"


func _cases() -> Array:
	return [_a_held_piece_turns_alone, _a_worn_shortcut_keeps_what_was_taken, _the_card_of_the_world_stays_alone]


## Over the page as well as over the open ground beside it.
func _a_held_piece_turns_alone() -> String:
	# The bag stays nearly empty, so a turn always has room.
	var stuck := drive.gather(drive.view.port.objects.items.size() - 2)
	if stuck != "":
		return stuck
	drive.tap(KEY_TAB)
	await _frame()
	var from := _center("Item%d" % _row(SWORD).observed_id)
	var book := ui.book.get_global_rect()
	var ground := Vector2((book.end.x + ui.size.x) / 2, ui.size.y / 2)
	if book.has_point(ground) or root.gui_get_hovered_control() == ui.book:
		return "no open ground beside the folio %s" % book
	for at: Vector2 in [from + Vector2(90, 0), ground]:
		_left(from, true)
		_motion(at)
		var view := _view()
		for button: MouseButton in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_RIGHT]:
			var sent: int = drive.view.port.issued.size()
			var before := _row(SWORD)
			_press(button, at, true)
			if button == MOUSE_BUTTON_RIGHT:
				# The hand wanders while the button is down, which turns the view when nothing is held.
				_wander(at, Vector2(40, 12))
				_wander(at, Vector2(-40, -12))
			_press(button, at, false)
			await _frame()
			var after := _row(SWORD)
			var orders: Array = drive.view.port.issued.slice(sent)
			if orders.size() != 1 or orders[0][0] != "bag_action" or orders[0][1][1] != BagContract.ROTATE \
					or Vector2i(after.width, after.height) != Vector2i(before.height, before.width):
				return "button %d at %s sent %s" % [button, at, orders]
			if _view() != view or drive.view.menu.is_open() or drive.view.orders.active():
				return "button %d at %s also reached the world: %s to %s, menu %s" % [button, at, view, _view(), drive.view.menu.is_open()]
		drive.tap(KEY_ESCAPE)
		_left(at, false)
		await _frame()
		if not ui.book.visible or _travelled() or _row(SWORD).is_empty():
			return "putting the sword back left the folio %s, sent %s" % [ui.book.visible, drive.view.port.issued.slice(-3)]
	# With nothing in the hand the same buttons work the view again.
	var view := _view()
	drive.click(MOUSE_BUTTON_WHEEL_UP, ground)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(40, 12))
	drive.tap(KEY_TAB)
	await _frame()
	return "" if _view() != view else "the view no longer answers"


## Taken by a click on the ground, put on from its quick slot, and pressed again.
func _a_worn_shortcut_keeps_what_was_taken() -> String:
	var port: RefCounted = drive.view.port
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.name == "鉄製の胸当て")
	if lying.is_empty():
		return "no vest lies there: %s" % [port.objects.items.map(func(item: Dictionary) -> String: return item.name)]
	# The kit lies in one pile, drawn as one body: the vest is chosen from the pile's menu.
	var at := _shown(port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.position == lying[0].position and drive.view.objects.shown(item.observed_id) != null).front())
	if not at.is_finite():
		return "the kit is not on screen"
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _frame()
	for label: String in ["鉄製の胸当て", "拾う"]:
		if not await _entry(label):
			return "no %s in the pile's menu" % label
	for i in 100:
		drive.frame()
		if not drive.view.orders.active():
			break
	await _frame()
	var id: int = lying[0].observed_id
	var slot := ui.hotbar.bound.find(id)
	if slot < 0:
		return "the vest %d has no quick slot: %s" % [id, ui.hotbar.bound]
	for press in 3:
		var sent: int = port.issued.size()
		if press < 2:
			drive.tap(KEY_1 + slot)
		else:
			drive.click(MOUSE_BUTTON_LEFT, ui.hotbar.slots[slot].get_global_rect().get_center())
		await _frame()
		var expected := [["bag_action", [id, BagContract.EQUIP, -1, -1], BagContract.ACCEPTED]] if press == 0 else []
		if port.issued.slice(sent) != expected or not _row("鉄製の胸当て").equipped:
			return "press %d sent %s, worn %s" % [press + 1, port.issued.slice(sent), _row("鉄製の胸当て").equipped]
		if drive.view.menu.is_open() or drive.view.orders.active():
			return "press %d reached the world" % (press + 1)
	return ""


## The vest on its quick slot from the case before, and the rest of the kit still lying.
func _the_card_of_the_world_stays_alone() -> String:
	var port: RefCounted = drive.view.port
	var slot := ui.hotbar.bound.find(_row("鉄製の胸当て").get("observed_id", 0))
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool:
		return drive.view.objects.shown(item.observed_id) != null)
	if slot < 0 or lying.is_empty():
		return "no vest on a quick slot or nothing lying: %s, %s" % [ui.hotbar.bound, port.objects.items]
	var at := _shown(lying[0])
	if not at.is_finite():
		return "what lies there is not on screen"
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _frame()
	# A pile lists its pieces first.
	await _entry(lying[0].name)
	if not await _entry("情報を見る"):
		return "no card offered for %s" % lying[0].name
	var told: Control = drive.view.menu.card
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	await _frame()
	if not told.visible or ui.card.visible:
		return "the world's card %s, the folio's %s before the pointer moved" % [told.visible, ui.card.visible]
	var hp: Control = drive.view.status_panel.hp_bar
	_motion(hp.get_global_rect().get_center())
	await _frame()
	OS.delay_msec(drive.view.inspection.STAT_DELAY_MS + 10)
	await _frame()
	if not told.visible or drive.view.inspection.visible:
		return "over HP the pinned card must stand alone"
	var over := ui.hotbar.slots[slot].get_global_rect().get_center()
	_motion(over)
	await _frame()
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	await _frame()
	if not told.visible or ui.card.visible:
		return "over the quick slot the world's card %s, the folio's %s" % [told.visible, ui.card.visible]
	# Once it is put away the slot under the pointer tells of its own piece again.
	drive.tap(KEY_ESCAPE)
	_motion(over + Vector2(1, 0))
	await _frame()
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	await _frame()
	if told.visible or not ui.card.visible:
		return "after Esc the world's card %s, the folio's %s" % [told.visible, ui.card.visible]
	_motion(hp.get_global_rect().get_center())
	await _frame()
	OS.delay_msec(drive.view.inspection.STAT_DELAY_MS + 10)
	await _frame()
	if not drive.view.inspection.visible or drive.view.inspection.source() != hp:
		return "HP no longer shows its explanation"
	_motion(at)
	await _frame()
	return ""


## Clicks the entry of the world's menu that reads `label`, if it shows.
func _entry(label: String) -> bool:
	var entry: Array = drive.view.menu.menu.find_children("*", "Button", true, false).filter(func(button: Button) -> bool:
		return button.is_visible_in_tree() and button.text == label)
	if entry.is_empty():
		return false
	drive.click(MOUSE_BUTTON_LEFT, entry[0].get_global_rect().get_center())
	await _frame()
	return true


func _row(name: String) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.bag.items:
		if row.name == name:
			return row
	return {}


func _view() -> Array:
	var camera: Camera3D = drive.view.camera
	return [camera.yaw, camera.pitch, camera.distance, drive.view.player.position]


func _press(button: MouseButton, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = button
	event.pressed = pressed
	root.push_input(event, true)


func _wander(at: Vector2, by: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.relative = by
	event.button_mask = MOUSE_BUTTON_MASK_RIGHT | MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


## A pixel that shows this thing on the ground.
func _shown(item: Dictionary) -> Vector2:
	var port: RefCounted = drive.view.port
	var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(port.point(item.position, 0)))
	for ring in range(0, 80, 4):
		for step in 12:
			var at := centre + Vector2.from_angle(step * TAU / 12) * ring
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") == Pointer.ITEM and found.id == item.observed_id:
				return at
	return Vector2.INF
