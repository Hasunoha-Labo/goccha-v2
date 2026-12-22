extends "folio_stage.gd"
## Where the folio stands and what it takes as input: its place in the parent's logical
## rectangle, the key strip, notices beside prompts, drags in window pixels, the item menu and
## the selection.


func _suite() -> String:
	return "folio_input_test"


func _cases() -> Array:
	return [_mount, _layouts, _moved, _key_strip, _slides, _over_the_tag, _messages, _physical_drag, _menu, _selection, _world_beside, _v1_window]


## The folio stands where v1 put it, in the logical rectangle its parent gives it: below the
## status panel, above the hotbar, its key strip outside at its lower right, the world to its
## right, with the gear page away and out. Width alone decides whether both pages stand together.
func _layouts() -> String:
	var status: Control = drive.view.status_panel
	if not status.visible:
		return "no status panel to stand below"
	var failure := ""
	# v1's panel is 128 high; today's shows fewer rows.
	for height: float in [0.0, 128.0]:
		status.custom_minimum_size.y = height
		for area: Vector2 in [Vector2(1360, 820), Vector2(1080, 640), Vector2(693, 733), Vector2(520, 550)]:
			ui.size = area
			await _frame()
			for shown: bool in [false, true]:
				if failure == "" and shown != ui.gear_open:
					failure = await _gear(shown)
				if failure == "":
					failure = _stands(area, status)
			if failure == "":
				failure = await _gear(false)
			if failure != "":
				break
		if failure != "":
			failure = "%s with a status panel of %s: %s" % [ui.size, status.size, failure]
			break
	status.custom_minimum_size.y = 0.0
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	return failure


## A folio carried to the right makes room for the gear page and goes back as that is put away. The
## bag opens alone each time.
func _moved() -> String:
	var grip := _center("StitchGrip")
	_motion(grip)
	_left(grip, true)
	_motion(grip + Vector2(700, 40))
	_left(grip + Vector2(700, 40), false)
	await _frame()
	var parked := ui.book.position
	var tag := _node("GearTag").get_global_rect()
	if parked.x < 500.0 or not Rect2(Vector2.ZERO, ui.size).encloses(Rect2(tag.position, Vector2(tag.size.x - 3.0, tag.size.y))):
		return "carried to %s, the tag at %s" % [parked, tag]
	var failure := await _gear()
	if failure == "" and (ui.book.position.x >= parked.x or _node("GearTag").get_global_rect().end.x > ui.size.x + 3.0):
		failure = "with gear at %s, the tag at %s" % [ui.book.position, _node("GearTag").get_global_rect()]
	if failure == "":
		failure = await _gear(false)
	if failure == "" and ui.book.position != parked:
		failure = "back at %s, not at %s" % [ui.book.position, parked]
	if failure == "":
		failure = await _gear()
	# Taken by the grip where the gear page has moved it to, it follows from there.
	if failure == "":
		var shifted := ui.book.position
		grip = _center("StitchGrip")
		_motion(grip)
		_left(grip, true)
		_motion(grip - Vector2(60, 0))
		_left(grip - Vector2(60, 0), false)
		if ui.book.position != shifted - Vector2(60, 0):
			failure = "the grip took it from %s to %s" % [shifted, ui.book.position]
		parked = ui.book.position
	drive.tap(KEY_TAB)
	await _frame()
	drive.tap(KEY_TAB)
	await _frame()
	if failure == "" and (ui.gear_open or ui.spread or not ui.book.visible or ui.book.position != parked):
		failure = "Tab opened the gear %s at %s" % [ui.gear_open, ui.book.position]
	ui._offset = Vector2.ZERO
	ui._layout()
	return failure


## The gear page comes out from behind the bag page with the tag on its edge, and goes back the same
## way. Pressed on the way, the tag turns it round; the parts already out take clicks, those still
## behind the bag do not.
func _slides() -> String:
	world.commands.clear()
	ui.set_process(false)
	var bag := ui.book.get_global_rect()
	var tray := _node("AttacheStage").get_global_rect()
	var widths := [bag.size.x]
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	for step in 4:
		await _pass(Inventory.SLIDE_SECONDS * 0.25)
		var book := ui.book.get_global_rect()
		var tag := _node("GearTag").get_global_rect()
		var page := _node("EquipmentPage").get_global_rect()
		if book.size.x <= widths[-1] or book.position != bag.position or _node("AttacheStage").get_global_rect() != tray \
				or absf(book.end.x - tag.position.x - 8.0) > 1.0 or absf(book.end.x - page.end.x - 22.0) > 1.0:
			return "step %d: the folio %s after %s, the tag %s, the gear page %s" % [step, book, widths, tag, page]
		widths.append(book.size.x)
		_motion(_center("Socket_hand"))
		var behind := _center("Socket_hand").x < tray.end.x
		if behind != (step < 3) or (ui._slot_under_pointer() == "") != behind:
			return "step %d: the hand part behind the bag %s, under the pointer '%s'" % [step, behind, ui._slot_under_pointer()]
		if step == 1 and not await _shot("half_out"):
			return "no capture"
	if ui._slide != 1.0 or not ui.spread:
		return "four quarters brought it to %s" % ui._slide
	# Back halfway, out again from there, and back to the end. The tag leaves the pointer before the
	# button is let go, and the press counts all the same.
	var at := _center("GearTag")
	_left(at, true)
	await _pass(Inventory.SLIDE_SECONDS * 0.5)
	_left(at, false)
	if ui.book.size.x != widths[2] or not _node("EquipmentPage").is_visible_in_tree() or ui.gear_open:
		return "halfway back the folio is %s wide, going out it was %s" % [ui.book.size.x, widths[2]]
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	await _pass(Inventory.SLIDE_SECONDS * 0.25)
	if not ui.gear_open or ui.book.size.x != widths[3]:
		return "pressed on its way back it went to %s, not %s" % [ui.book.size.x, widths[3]]
	# The chest part is out already, and a click on it counts.
	drive.click(MOUSE_BUTTON_LEFT, _center("Item14"))
	drive.click(MOUSE_BUTTON_LEFT, _center("Socket_body"))
	if world.commands != [[14, "equip", -1, -1]]:
		return "a click on the moving chest part sent %s" % [world.commands]
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	await _pass(Inventory.SLIDE_SECONDS)
	if ui.book.get_global_rect() != bag or _node("EquipmentPage").is_visible_in_tree():
		return "back at %s, not %s" % [ui.book.get_global_rect(), bag]
	ui.set_process(true)
	return "" if not _travelled() else "something walked"


## With the gear page away a wearable thing in the hand lights the tag, brighter over it. Kept there
## it brings the page out and stays in the hand, to be let go on a part of the body. Passing over
## the tag brings nothing, and nothing let go on it is worn, falls or walks.
func _over_the_tag() -> String:
	var failure := ""
	ui.set_process(false)
	for area: Vector2 in [ui.size, Vector2(693, 733)]:
		ui.size = area
		await _frame()
		for id: int in [14, 12, 15]:
			if failure == "":
				failure = await _rests_on_tag(id, id == 14)
		for end: String in ["escape", "the tag", "the bag", "a wrong part", "the chest on its way", "the chest"]:
			if failure == "":
				failure = await _let_go_on(end)
		if failure != "":
			failure = "%s: %s" % [area, failure]
			break
	ui.set_process(true)
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	return failure if failure != "" else "" if not _travelled() else "something walked"


func _rests_on_tag(id: int, wearable: bool) -> String:
	world.commands.clear()
	var tag := _node("GearTag")
	var from := _center("Item%d" % id)
	var at := _center("GearTag")
	_left(from, true)
	_motion(from + Vector2(20, 0))
	var held := tag.modulate
	# Twice across it, each time for less than the dwell.
	for pass_by in 2:
		_motion(at)
		await _pass(Inventory.TAG_DWELL * 0.9)
		if (held != Color.WHITE) != wearable or (tag.modulate != held) != wearable or ui._footer.text.contains("頁が開く") != wearable \
				or ui._footer.text.contains("足もと") or ui.gear_open:
			return "holding %d: held %s, over the tag %s, told %s, open %s" % [id, held, tag.modulate, ui._footer.text, ui.gear_open]
		if wearable and pass_by == 0 and ui.size.x > 1000.0 and not await _shot("tag_receives"):
			return "no capture"
		if pass_by == 0:
			_motion(from + Vector2(20, 0))
			await _pass(0.0)
	_left(at, false)
	await _pass(Inventory.TAG_DWELL)
	if tag.modulate != Color.WHITE or ui.gear_open or ui._cursor.visible or not world.commands.is_empty():
		return "let go %d on the tag: it is %s, the gear %s, sent %s" % [id, tag.modulate, ui.gear_open, world.commands]
	_left(from, true)
	_motion(at)
	await _pass(Inventory.TAG_DWELL)
	var opened := ui.gear_open
	drive.tap(KEY_ESCAPE)
	_left(at, false)
	await _pass(Inventory.SLIDE_SECONDS)
	return "" if opened == wearable else "%d kept on the tag: open %s" % [id, opened]


## Brings the page out with the armour in the hand and ends the drag. The page stays when the piece
## was let go over it, and goes back as the drag found it otherwise.
func _let_go_on(end: String) -> String:
	world.commands.clear()
	var from := _center("Item14")
	_left(from, true)
	_motion(_center("GearTag"))
	await _pass(Inventory.TAG_DWELL)
	if not ui.gear_open or not ui._cursor.visible or ui._drag_id != 14 or not world.commands.is_empty():
		return "kept on the tag: open %s, in the hand %d, sent %s" % [ui.gear_open, ui._drag_id, world.commands]
	await _pass(Inventory.SLIDE_SECONDS * (0.4 if end == "the chest on its way" else 1.0))
	if end == "the chest" and ui.spread and not await _shot("drag_opened"):
		return "no capture"
	if end == "escape":
		drive.tap(KEY_ESCAPE)
	var to := ui._pointer
	match end:
		"the tag":
			to = _center("GearTag")
		"the bag":
			to = _center("WeightFoot") if ui.spread else _center("StitchGrip")
		"a wrong part":
			to = _center("Socket_hand")
		"the chest on its way", "the chest":
			to = _center("Socket_body")
	_motion(to)
	_left(to, false)
	await _pass(Inventory.SLIDE_SECONDS)
	var stays := end in ["a wrong part", "the chest on its way", "the chest"]
	var sent := [[14, "equip", -1, -1]] if end.begins_with("the chest") else []
	if ui.gear_open != stays or _node("EquipmentPage").is_visible_in_tree() != stays or world.commands != sent or ui._cursor.visible:
		return "let go on %s: open %s, sent %s" % [end, ui.gear_open, world.commands]
	return await _gear(false) if stays else ""


## Every key on the strip does what it says, and nothing v2 lacks is listed.
func _key_strip() -> String:
	world.commands.clear()
	var shown := PackedStringArray()
	for label: Label in ui._hints.find_children("*", "Label", true, false):
		shown.append(label.text)
	if shown != PackedStringArray(["Esc", "閉じる", "ダブルクリック", "使う/装備", "右クリック", "操作", "数字", "登録", "T", "回転"]):
		return "the strip shows %s" % [shown]
	_motion(_center("Item11"))
	drive.tap(KEY_T)
	await _frame()
	_left(_center("Item12"), true, true)
	_left(_center("Item12"), false)
	await _frame()
	if world.commands != [[11, "rotate", -1, -1], [12, "use", -1, -1]]:
		return "T or a double click: %s" % [world.commands]
	_motion(_center("Item12"))
	drive.tap(KEY_0)
	if ui.hotbar.bound[9] != 12:
		return "a digit did not register the hovered item"
	drive.tap(KEY_2)
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item12"))
	if not ui.menu.visible:
		return "a right click opened no menu"
	drive.tap(KEY_ESCAPE)
	drive.tap(KEY_ESCAPE)
	await _frame()
	if ui.book.visible or ui._hints.visible:
		return "Esc left the folio or its strip"
	drive.tap(KEY_TAB)
	await _frame()
	return "" if ui.book.visible and ui._hints.visible else "Tab did not bring the folio and strip back"


## The folio tells what came of a pickup and not what lies at the feet, which the ring marks. With
## the bag closed a notice keeps clear of the pickup prompt, the status lines and the hotbar.
func _messages() -> String:
	var view := drive.view
	port.objects["items"] = [{"observed_id": 77, "name": "薬草"}]
	view.pickup.target = 77
	view.pickup.feedback.emit("石を拾った")
	if ui._footer.text != "石を拾った":
		return "the folio tells more than the result, or less: %s" % ui._footer.text
	if ui.notice.visible or view.pickup.self_modulate.a != 0.0:
		return "a second notice or prompt over the open bag"
	drive.tap(KEY_TAB)
	await _frame()
	ui._notify("鞄に空きがない")
	if not ui.notice.visible or ui._notice_text.text != "鞄に空きがない":
		return "no notice with the bag closed"
	var told := ui.notice.get_global_rect()
	view._status.text = "一時停止中　Space で再開\n>  迷宮へ下りる\n薬草を拾った"
	view._status.reset_size()
	for other: Control in [view.pickup, view._status, view.status_panel, ui.hotbar, ui.loadout]:
		if told.intersects(other.get_global_rect()):
			return "the notice %s covers %s %s" % [told, other.name, other.get_global_rect()]
	ui._notice_left = 0.0001
	drive.tap(KEY_TAB)
	await _frame()
	return ""


## Sends a mouse event at a logical point the way the window does, in its own pixels.
func _physical(event: InputEventMouse, at: Vector2) -> void:
	event.position = root.get_final_transform() * at
	root.push_input(event)


## A whole drag in window pixels, in windows whose pixels are not the logical units: the item
## stays under the pointer, its own cells look empty, and it lands where it was let go.
func _physical_drag() -> String:
	var before := root.size
	var failure := ""
	for pixels: Vector2i in [Vector2i(1700, 1000), Vector2i(520, 550)]:
		root.size = pixels
		await _frame()
		if root.get_final_transform().is_equal_approx(Transform2D.IDENTITY):
			failure = "the window is not scaled"
		else:
			failure = await _drag_in_pixels()
		if failure != "":
			failure = "%s: %s" % [pixels, failure]
			break
	root.size = before
	await _frame()
	return failure


func _drag_in_pixels() -> String:
	world.commands.clear()
	# The lantern has no model, so its name is what is carried.
	for id: int in [11, 16]:
		var hit := _node("Item%d" % id)
		if hit.find_children("*", "Label", true, false).is_empty():
			return "item %d shows no number or name to take away" % id
		var from := hit.get_global_rect().get_center()
		var to := from + Vector2(2 if id == 11 else -1, 0) * 52.0 * ui.book.scale.x
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		_physical(press, from)
		var move := InputEventMouseMotion.new()
		move.button_mask = MOUSE_BUTTON_MASK_LEFT
		_physical(move, to)
		if not ui._cursor.visible or ui._pointer.distance_to(to) > 0.5:
			return "item %d: held %s, the pointer is read at %s, not %s" % [id, ui._cursor.visible, ui._pointer, to]
		var carried: Control = ui._held_name if id == 16 else ui._held
		if ui._held_name.visible != (id == 16) or not carried.get_global_rect().has_point(to):
			return "item %d is carried at %s, the pointer is at %s" % [id, carried.get_global_rect(), to]
		if not _node("Item%d" % id).find_children("*", "Label", true, false).is_empty():
			return "item %d left its name or number in its cells" % id
		var release := InputEventMouseButton.new()
		release.button_index = MOUSE_BUTTON_LEFT
		_physical(release, to)
		await _frame()
		if _node("Item%d" % id).find_children("*", "Label", true, false).is_empty():
			return "item %d did not get its name or number back" % id
	if world.commands != [[11, "move", 2, 0], [16, "move", 4, 3]]:
		return "landed elsewhere: %s" % [world.commands]
	return ""


## The menu registers and clears quick slots. A digit it does not take uses nothing, nor does one
## over a thing that no slot takes.
func _menu() -> String:
	world.commands.clear()
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item12"))
	await _frame()
	if ui.menu._sub_panel.visible or not _button("ホットバーに登録") or not ui.menu._sub_panel.visible:
		return "no slot list beside the menu"
	if not Rect2(Vector2.ZERO, ui.size).encloses(ui.menu._sub_panel.get_global_rect()):
		return "the slot list leaves the screen"
	drive.tap(KEY_5)
	if ui.hotbar.bound[4] != 12 or ui.menu.visible:
		return "the slot list did not register slot 5: %s" % [ui.hotbar.bound]
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item12"))
	await _frame()
	if not _button("ホットバーから解除"):
		return "a registered item cannot be cleared"
	world.objects.bag.items[1].count = 2
	port.objects = world.object_snapshot()
	await _frame()
	if ui.hotbar.bound.has(12):
		return "a cleared item came back by itself: %s" % [ui.hotbar.bound]
	# The whetstone here offers no quick action, so the menu takes no digit either.
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item15"))
	await _frame()
	if not ui.menu.visible or _button("ホットバーに登録"):
		return "an item without a quick action can be registered"
	drive.tap(KEY_1)
	drive.tap(KEY_ESCAPE)
	if not world.commands.is_empty() or ui.menu.visible or not ui.book.visible:
		return "a digit reached the hotbar through the menu: %s" % [world.commands]
	# Over the whetstone a digit asks to register it, which is refused; beside it, the slot is used.
	drive.tap(KEY_1)
	if not world.commands.is_empty() or ui.hotbar.bound.has(15) or not ui._footer.text.contains("ホットバーに登録できる"):
		return "a digit over the whetstone: %s, %s, '%s'" % [world.commands, ui.hotbar.bound, ui._footer.text]
	_motion(ui._footer.get_global_rect().get_center())
	drive.tap(KEY_1)
	await _frame()
	if world.commands.size() != 1:
		return "the first slot does nothing without the menu: %s" % [world.commands]
	_motion(_center("Item12"))
	drive.tap(KEY_2)
	world.objects.bag.items[1].count = 3
	port.objects = world.object_snapshot()
	await _frame()
	return "" if ui.hotbar.bound.has(12) else "a digit did not register the cleared item again"


## Opening shows the first item selected, in the tray and on its quick slot, but only an item
## the player picked goes into an empty socket.
func _selection() -> String:
	world.commands.clear()
	var failure := await _gear()
	if failure != "":
		return failure
	var rows := _rows()
	rows.remove_at(2)
	ui.selected_id = 0
	_observe(rows)
	await _frame()
	var slot := ui.hotbar.bound.find(11)
	if ui.selected_id != 11 or slot < 0 or _golden() != [slot]:
		return "selected %d, gold slots %s of %s" % [ui.selected_id, _golden(), ui.hotbar.bound]
	drive.click(MOUSE_BUTTON_LEFT, _center("Socket_hand"))
	await _frame()
	if not world.commands.is_empty():
		return "an item nobody picked was equipped: %s" % [world.commands]
	drive.click(MOUSE_BUTTON_LEFT, _center("Item14"))
	if _golden() != [ui.hotbar.bound.find(14)]:
		return "the gold slot did not follow the selection: %s" % [_golden()]
	drive.click(MOUSE_BUTTON_LEFT, _center("Item11"))
	drive.click(MOUSE_BUTTON_LEFT, _center("Socket_hand"))
	if world.commands != [[11, "equip", -1, -1]]:
		return "a picked item did not go into the empty socket: %s" % [world.commands]
	drive.tap(KEY_TAB)
	await _frame()
	if not _golden().is_empty():
		return "a slot stays gold with the bag closed"
	drive.tap(KEY_TAB)
	_observe(_rows())
	await _frame()
	return ""


func _golden() -> Array:
	return range(ui.hotbar.SIZE).filter(func(index: int) -> bool:
		return ui.hotbar.slots[index].get_theme_stylebox("panel") == ui.hotbar._active_style)


## The world to the right of the open folio still takes a click.
func _world_beside() -> String:
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	var at := Vector2(ui.size.x - 60.0, ui.size.y * 0.6)
	if not ui.book.visible or ui.book.get_global_rect().has_point(at):
		return "no world to the right of the folio"
	drive.view.port.issued.clear()
	drive.click(MOUSE_BUTTON_LEFT, at)
	var sent: Array = drive.view.port.issued
	if not sent.any(func(command: Array) -> bool: return command[0] == "move_to"):
		return "a click beside the folio did not reach the world: %s" % [sent]
	return ""


## The folio in the window v1 was drawn for, 1360×820 logical units: at full size and at home,
## with the card, the menu, a held item and the gold quick slot inside the screen.
func _v1_window() -> String:
	var before := [root.size, root.content_scale_size]
	root.size = Vector2i(1360, 820)
	root.content_scale_size = Vector2i(1360, 820)
	await _frame()
	var failure := await _in_v1_window()
	root.size = before[0]
	root.content_scale_size = before[1]
	await _frame()
	return failure


func _in_v1_window() -> String:
	var screen := Rect2(Vector2.ZERO, ui.size)
	if ui.size != Vector2(1360, 820):
		return "the folio's parent is %s" % ui.size
	var failure := _stands(ui.size, drive.view.status_panel)
	if failure == "" and not await _shot("v1_bag"):
		failure = "no capture"
	if failure == "":
		failure = await _gear()
	if failure == "":
		failure = _stands(ui.size, drive.view.status_panel)
	if failure != "":
		return failure
	drive.click(MOUSE_BUTTON_LEFT, _center("Item12"))
	_motion(Vector2(1350, 400))
	await _frame()
	if _golden() != [ui.hotbar.bound.find(12)] or not await _shot("v1_window"):
		return "no gold slot for the selected item, or no capture"
	await _hover(_center("Item11"))
	var shown := ui.card.size
	await _frame()
	if ui.card.size != shown:
		return "the card appears as %s and settles to %s" % [shown, ui.card.size]
	if not ui.card.visible or not screen.encloses(ui.card.get_global_rect()) or not await _shot("v1_card"):
		return "card %s at %s" % [ui.card.visible, ui.card.get_global_rect()]
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item11"))
	await _frame()
	if not ui.menu.visible or not await _shot("v1_menu"):
		return "no menu"
	drive.tap(KEY_ESCAPE)
	_left(_center("Item11"), true)
	_motion(_center("Socket_hand"))
	await _frame()
	if not ui._cursor.visible or not await _shot("v1_drag"):
		return "nothing held over the hand socket"
	drive.tap(KEY_ESCAPE)
	_left(_center("Socket_hand"), false)
	return ""
