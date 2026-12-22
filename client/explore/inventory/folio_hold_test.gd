extends "folio_stage.gd"
const Contract := preload("bag_rows.gd")
## What a second press on a quick slot and a turn in the hand do, on the real world and bridge.

const SWORD := "鉄製の剣"
const VEST := "鉄製の胸当て"


func _suite() -> String:
	return "folio_hold_test"


func _cases() -> Array:
	return [_turned, _pressed_twice]


## The slot of a piece just put on leaves it on, by key, click or double click, with the bag
## closed or open. Only the hand or body socket takes it off.
func _pressed_twice() -> String:
	var stuck := drive.gather()
	if stuck != "":
		return stuck
	await _frame()
	for step: Array in [["key", false, SWORD], ["double click", false, VEST], ["click", true, SWORD], ["key", true, VEST],
			["double click", true, SWORD]]:
		var name: String = step[2]
		if ui.book.visible != step[1]:
			drive.tap(KEY_TAB)
			await _frame()
		var id := _named(name).id
		for press in 2:
			var sent: int = drive.view.port.issued.size()
			_press(ui.hotbar.bound.find(id), step[0], press == 1)
			await _frame()
			var expected := [["bag_action", [id, BagContract.EQUIP, -1, -1], BagContract.ACCEPTED]] if press == 0 else []
			if drive.view.port.issued.slice(sent) != expected or not _named(name).equipped:
				return "%s, press %d sent %s, worn %s" % [step, press + 1, drive.view.port.issued.slice(sent), _named(name).equipped]
		if not ui.book.visible:
			drive.tap(KEY_TAB)
			await _frame()
		if not ui.gear_open:
			stuck = await _gear()
			if stuck != "":
				return stuck
		var socket := _center("Socket_" + _named(name).slot)
		_left(socket, true, true)
		_left(socket, false)
		await _frame()
		if _named(name).equipped:
			return "%s: the socket did not take %s off" % [step, name]
	return "" if not _travelled() else "pressing the slots travelled"


## A piece turned while held is drawn the way round it lies, and its landing cells follow
## before the pointer moves again.
func _turned() -> String:
	# First of the cases, so the bag is nearly empty: a turn is refused where the piece has no room.
	var stuck := drive.gather(drive.view.port.objects.items.size() - 2)
	if stuck != "":
		return stuck
	drive.tap(KEY_TAB)
	await _frame()
	var at := _center("Item%d" % _named(SWORD).id)
	_left(at, true)
	_motion(at + Vector2(3, 0) * ui.CELL * ui.book.scale)
	for turn: String in ["T", "right click", "wheel"]:
		var before := _named(SWORD).size
		match turn:
			"T":
				drive.tap(KEY_T)
			"right click":
				_turn(MOUSE_BUTTON_RIGHT)
			"wheel":
				_turn(MOUSE_BUTTON_WHEEL_DOWN)
		await _frame()
		var size := _named(SWORD).size
		if size != Vector2i(before.y, before.x):
			return "%s left the sword %s" % [turn, size]
		var drawn := _drawn()
		if not ui._cursor.visible or (drawn.x > drawn.y) != (size.x > size.y):
			return "after %s the held sword lies %s but is drawn %s" % [turn, size, drawn]
		if ui._drag_preview.get("shape") != ui.Tray.rect_shape(size):
			return "after %s the landing cells are %s" % [turn, ui._drag_preview]
		if turn == "T" and not await _shot("turned"):
			return "no capture"
	drive.tap(KEY_ESCAPE)
	_left(at, false)
	return "" if not ui._cursor.visible else "escape did not put the sword back"


func _named(name: String) -> Contract.Row:
	return ui.bag.rows.filter(func(row: Contract.Row) -> bool: return row.name == name)[0]


func _press(slot: int, way: String, again: bool) -> void:
	if way == "key":
		drive.tap(KEY_1 + slot)
		return
	var at: Vector2 = ui.hotbar.slots[slot].get_global_rect().get_center()
	_left(at, true, again and way == "double click")
	_left(at, false)


func _turn(button: MouseButton) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = ui._pointer
		event.button_index = button
		event.pressed = pressed
		root.push_input(event, true)


## Width and height of the model in the hand.
func _drawn() -> Vector2:
	var node: MeshInstance3D = ui._held._mesh_nodes[0]
	var box: AABB = node.transform * node.mesh.get_aabb()
	return Vector2(box.size.x, box.size.y)
