extends "res://explore/tests/order_table_test.gd"
## G walks up to a thing out of reach: the order table played again for the order G gives, how far
## it looks, when it gives none, and that it does the same while Alt shows the things. Then the
## window over the ground at the feet: the menu that opens it and what closes it. And a press the
## folio takes ends an order as any other press does. The table of the window is this test's own, so the distance and the size are read from it.

const Taking := preload("res://explore/loot/taking.gd")
const TABLE := """{"$schema": "../schemas/taking.schema.json", "version": 2, "columns": 4, "rows": 3,
		"fewest_columns": 4, "walk_up_tiles": 5, "take_within_percent": 25}"""
const WALK_UP := 5.0
## A second body, on the side the open windows leave free.
const EAST := 5
const EAST_AT := Vector2(19.5, 23.0)
const STONE := 15


func _cases() -> Array:
	return [_every_order_against_every_input, _how_far, _when_not, _while_alt_is_held, _around, _the_last_by_g, _a_press_the_folio_takes]


func _every_order_against_every_input() -> String:
	Taking.file = "user://taking.json"
	var file := FileAccess.open(Taking.file, FileAccess.WRITE)
	file.store_string(TABLE)
	file.close()
	_verbs = [Orders.PICK_UP]
	return await super()


func _ask_for_the_herb() -> void:
	drive.tap(KEY_G)


func _lay_out() -> void:
	super()
	field.foes[EAST] = _foe(EAST_AT, "fallen")
	field.loot[EAST] = field.loot[BODY]


## Only things nearer than the table says are fetched, the first the world names among them, and the
## ring marks it. A thing at hand goes before every one farther off.
func _how_far() -> String:
	for expected: Array in [[WALK_UP - 0.05, HERB], [WALK_UP + 0.05, 0]]:
		field.things = {HERB: _thing("薬草", START + Vector2(expected[0], 0)), SWORD: _thing("剣", START + Vector2(0, 8), "iron_sword")}
		drive.frame()
		if drive.view.pickup.marked() != expected[1] or drive.view.pickup.target != 0:
			return "%.2f tiles off, G means %d" % [expected[0], drive.view.pickup.marked()]
		drive.tap(KEY_G)
		if drive.view.orders.active() != (expected[1] != 0):
			return "%.2f tiles off: order %s" % [expected[0], drive.view.orders.active()]
		if expected[1] != 0:
			var fetched := _until(func() -> bool: return not _sent("pick_up").is_empty())
			drive.frame()
			if not fetched or _sent("pick_up") != [["pick_up", HERB, ""]] or not drive.view._status.text.contains("薬草を拾った"):
				return "never fetched: %s" % [field.log]
		_put_back()
	field.things = {HERB: _thing("薬草", START + Vector2(2, 0)), SWORD: _thing("剣", START + Vector2(0.5, 0), "iron_sword")}
	drive.frame()
	drive.tap(KEY_G)
	if _sent("pick_up") != [["pick_up", SWORD, ""]] or drive.view.orders.active():
		return "the sword at hand was passed over: %s" % [field.log]
	# The same frame still shows the old ground: a second G does nothing.
	drive.tap(KEY_G)
	if drive.view.orders.active() or _sent("pick_up").size() != 1:
		return "a second G in the frame of the first: %s" % [field.log]
	_put_back()
	return ""


## Paused, fallen, steering or with the thing out of sight G orders nothing.
func _when_not() -> String:
	for why: String in ["paused", "fallen", "steering", "unseen"]:
		match why:
			"paused":
				drive.tap(KEY_SPACE)
			"fallen":
				field.hp = 0
			"steering":
				drive.hold(KEY_UP, true)
			"unseen":
				for id: int in field.things:
					field.things[id].visible = false
		drive.frame()
		drive.tap(KEY_G)
		for i in 3:
			drive.frame()
		if drive.view.orders.active() or not _sent("move_to").is_empty() or not _sent("pick_up").is_empty():
			return "%s: %s" % [why, field.log]
		field.hp = 36
		_put_back()
	return ""


## Alt rims what can be taken, gold at hand and pale farther off. G and X mean the same as without
## it, a click walks to a pale thing, and Tab stays the system's.
func _while_alt_is_held() -> String:
	for far: bool in [false, true]:
		field.things = {HERB: _thing("薬草", START + Vector2(4.5, 0)), SWORD: _thing("剣", START + Vector2(0, 8), "iron_sword")}
		if not far:
			field.things[STONE] = _thing("石", START + Vector2(0.6, 0.6))
		drive.hold(KEY_ALT, true)
		drive.frame()
		var rims: Array = [drive.view.objects.rimmed(), drive.view.objects.rimmed(true)]
		if str(rims) != str([[SWORD, HERB] if far else [SWORD, HERB, STONE], [SWORD, HERB]]):
			return "Alt rims %s, pale %s" % rims
		_alt_tap(KEY_TAB)
		if drive.view.pickup.is_bag_open():
			return "Alt and Tab opened the bag"
		_alt_tap(KEY_G)
		var wanted := HERB if far else STONE
		if drive.view.orders.active() != far or not _until(func() -> bool: return not _sent("pick_up").is_empty()) \
				or _sent("pick_up") != [["pick_up", wanted, ""]]:
			return "Alt and G: %s" % [field.log]
		_put_back()
		drive.hold(KEY_ALT, false)
	field.things = {HERB: _thing("薬草", START + Vector2(-0.6, 0.6)), STONE: _thing("石", START + Vector2(0.6, 0.6))}
	drive.hold(KEY_ALT, true)
	drive.frame()
	_alt_tap(KEY_X)
	_alt_tap(KEY_G)
	drive.hold(KEY_ALT, false)
	if _sent("pick_up") != [["pick_up", STONE, ""]]:
		return "Alt and X, then G: %s" % [field.log]
	_put_back()
	drive.hold(KEY_ALT, true)
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(HERB_AT, Pointer.ITEM, HERB))
	drive.hold(KEY_ALT, false)
	if not _until(func() -> bool: return not _sent("pick_up").is_empty()) or _sent("pick_up") != [["pick_up", HERB, ""]]:
		return "a click with Alt held: %s" % [field.log]
	_put_back()
	return ""


func _alt_tap(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.alt_pressed = true
		event.pressed = pressed
		root.push_input(event)


## Among several things at hand the menu opens the window over all of them, which closes as the
## character is sent elsewhere.
func _around() -> String:
	for by: String in ["a movement key", "the ground", "Esc"]:
		field.things = {HERB: _thing("薬草", START + Vector2(-0.6, 0.6)), STONE: _thing("石", START + Vector2(0.6, 0.6))}
		drive.frame()
		var failure := await _choose(field.things[HERB].at, Pointer.ITEM, HERB, "周囲の品を見る")
		if failure != "":
			return failure
		drive.frame()
		var panel: Control = drive.view.loot
		if not panel.visible or panel.source_id != panel.GROUND or panel.loot.rows.map(func(row: Variant) -> int: return row.id) != [HERB, STONE]:
			return "opened %s on %s" % [panel.visible, panel.loot.rows]
		match by:
			"a movement key":
				drive.hold(KEY_UP, true)
			"the ground":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(14.5, 22.0), Pointer.GROUND))
			"Esc":
				drive.tap(KEY_ESCAPE)
		drive.frame()
		if panel.visible:
			return "still open after %s" % by
		_put_back()
	return ""


## G takes the last thing while the window shows it: the window closes and what was picked up stays
## told.
func _the_last_by_g() -> String:
	field.things = {HERB: _thing("薬草", START + Vector2(-0.6, 0.6)), STONE: _thing("石", START + Vector2(0.6, 0.6))}
	drive.frame()
	drive.view.loot.open_for(drive.view.loot.GROUND)
	for expected: Array in [["薬草を拾った", true], ["石を拾った", false]]:
		drive.tap(KEY_G)
		drive.frame()
		var told: String = drive.view._status.text
		if drive.view.loot.visible != expected[1] or not told.contains(expected[0]) or told.contains("何もない"):
			return "%s: open %s, told %s" % [expected[0], drive.view.loot.visible, told]
	_put_back()
	return ""


## The rule sees a press before any window does: with the folio open, a key or a click it takes for
## itself ends the order on the body all the same, and so does a thing carried out of it onto the
## world. R turns the view and leaves the order alone. The order closes the window over the ground.
func _a_press_the_folio_takes() -> String:
	for by: String in ["a key the folio takes", "a click on the folio", "a thing carried out", "R"]:
		field.things = {STONE: _thing("石", START + Vector2(0.5, 0))}
		drive.frame()
		drive.view.loot.open_for(drive.view.loot.GROUND)
		drive.tap(KEY_TAB)
		await _look()
		var book: Control = drive.view.inventory.book
		var panel: Control = drive.view.loot
		var at := _uncovered(EAST_AT, Pointer.BODY, EAST)
		if not drive.view.pickup.is_bag_open() or not book.is_visible_in_tree() or not panel.visible or not at.is_finite():
			return "%s: no folio and ground open beside the body (%s, the folio on %s, the ground on %s)" % [by, at,
					book.get_global_rect(), panel.window.get_global_rect()]
		drive.click(MOUSE_BUTTON_LEFT, at)
		for i in 3:
			drive.frame()
		if not drive.view.orders.active() or drive.view.port.snapshot.player.destination == null:
			return "%s: no order on the body with the folio open: %s" % [by, field.log]
		if panel.visible:
			return "%s: the ground stays open as the character sets out" % by
		await _look()
		var sent := field.log.size()
		var piece: Control = drive.view.inventory.find_child("Item100", true, false)
		var wanted := []
		match by:
			"a key the folio takes":
				drive.tap(KEY_ESCAPE)
				if drive.view.pickup.is_bag_open():
					return "the folio did not take Esc"
			"a click on the folio":
				drive.click(MOUSE_BUTTON_LEFT, book.get_global_rect().get_center())
			"a thing carried out":
				await _carry(piece, drive.view.inventory.free_room().get_center())
				wanted = [["bag_action", 100, "drop"]]
			"R":
				drive.tap(KEY_R)
		var did := field.log.slice(sent).filter(func(entry: Array) -> bool: return entry[0] != "stop")
		if did != wanted:
			return "%s sent %s" % [by, field.log.slice(sent)]
		var failure := _both(ALIVE if by == "R" else GONE, Orders.LOOT, true)
		if failure != "":
			return "%s: %s" % [by, failure]
		_put_back()
	return ""


func _look() -> void:
	drive.frame(0.0)
	await process_frame
	await process_frame


## Drags the middle of `from` to `to`, a frame on the way.
func _carry(from: Control, to: Vector2) -> void:
	var start := from.get_global_rect().get_center()
	for step: Array in [[start, 0, false], [start, 1, true], [start.lerp(to, 0.5), 0, false], [to, 0, false], [to, 1, false]]:
		var event: InputEventMouse = InputEventMouseButton.new() if step[1] else InputEventMouseMotion.new()
		event.position = step[0]
		if step[1]:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = step[2]
		root.push_input(event, true)
		if step[0] == start.lerp(to, 0.5):
			await process_frame


## As `_pixel`, and no window lies over it.
func _uncovered(around: Vector2, kind: String, id: int) -> Vector2:
	var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(Vector3(around.x, 0, around.y)))
	for ring in range(0, 120, 3):
		for step in 12:
			var at := centre + Vector2.from_angle(step * TAU / 12) * ring
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") != kind or found.get("id", 0) != id:
				continue
			var motion := InputEventMouseMotion.new()
			motion.position = at
			drive._mouse(motion)
			if root.gui_get_hovered_control() == null:
				return at
	return Vector2.INF
