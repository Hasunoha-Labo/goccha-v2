extends "folio_stage.gd"
const Contract := preload("bag_rows.gd")
## What a second press on a quick slot and a turn in the hand do, on the real world and bridge.

const SWORD := "鉄製の剣"
const VEST := "鉄製の胸当て"
const SPEAR := "鉄製の槍"
const ARMOUR := "鉄製の鱗鎧"


func _suite() -> String:
	return "folio_hold_test"


func _cases() -> Array:
	return [_turned, _moved_aside, _pressed_twice]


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


## The bag has the cells for one more piece but not in its shape, so picking it up lays everything
## anew. The chosen piece, the quick slots and the piece in the hand stay the same ones, each is
## drawn where it lies now, and the pointer meets what is under it now.
func _moved_aside() -> String:
	var port: RefCounted = drive.view.port
	for name: String in [SPEAR, VEST]:
		if _lying(name) != 0 and port.pick_up(_lying(name)) != BagContract.ACCEPTED:
			return "could not take %s" % name
		await _frame()
	# Nowhere a gap of three by two cells.
	for turn in 3:
		for lay: Array in [[SPEAR, Vector2i(3, 3), Vector2i(5, 1)], [SWORD, Vector2i(4, 1), Vector2i(3, 1)], [VEST, Vector2i(1, 1), Vector2i(3, 2)]]:
			if _named(lay[0]).size != lay[2]:
				port.bag_action(_named(lay[0]).id, BagContract.ROTATE)
			port.bag_action(_named(lay[0]).id, BagContract.MOVE, lay[1].x, lay[1].y)
			await _frame()
	if [_named(SPEAR).cell, _named(SWORD).cell, _named(VEST).cell] != [Vector2i(3, 3), Vector2i(4, 1), Vector2i(1, 1)]:
		return "could not spread the pieces: %s" % [port.objects.bag.items]
	var spear := _named(SPEAR).id
	var vest := _named(VEST).id
	_left(_center("Item%d" % spear), true)
	_left(_center("Item%d" % spear), false)
	await _frame()
	var at := _center("Item%d" % vest)
	_left(at, true)
	_motion(at + Vector2(3, 0) * ui.CELL * ui.book.scale)
	await _frame()
	var slots: Array = ui.hotbar.bound.duplicate()
	if ui.selected_id != vest and ui.selected_id != spear or ui._drag_id != vest:
		return "chosen %d and held %d instead of %d" % [ui.selected_id, ui._drag_id, vest]
	var chosen: int = ui.selected_id
	if port.pick_up(_lying(ARMOUR)) != BagContract.ACCEPTED:
		return "the armour did not go in"
	await _frame()
	if _named(VEST).cell == Vector2i(1, 1) and _named(SPEAR).cell == Vector2i(3, 3) and _named(SWORD).cell == Vector2i(4, 1):
		return "nothing moved for the armour"
	if ui.selected_id != chosen or ui._drag_id != vest or not ui._cursor.visible:
		return "chosen %d, held %d after it" % [ui.selected_id, ui._drag_id]
	for index in slots.size():
		if slots[index] != 0 and ui.hotbar.bound[index] != slots[index]:
			return "quick slot %d holds %d instead of %d" % [index, ui.hotbar.bound[index], slots[index]]
	drive.tap(KEY_ESCAPE)
	_left(at, false)
	await _frame()
	for row: Contract.Row in ui.bag.rows:
		var node := _node("Item%d" % row.id)
		if not node.position.is_equal_approx(Vector2(row.cell) * ui.CELL) or not node.size.is_equal_approx(Vector2(row.size) * ui.CELL):
			return "%s lies at %s and is drawn at %s" % [row.name, row.cell, node.position / ui.CELL]
		_motion(_center("Item%d" % row.id))
		await _frame()
		if ui._hovered_id != row.id:
			return "over %s the pointer meets %d" % [row.name, ui._hovered_id]
	drive.tap(KEY_TAB)
	await _frame()
	return ""


func _lying(name: String) -> int:
	for item: Dictionary in drive.view.port.objects.items:
		if item.name == name:
			return item.observed_id
	return 0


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
