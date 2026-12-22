extends "res://explore/tests/world_target_test.gd"
## When a trade begins and what ends it, on the scripted world: whatever the player turns to
## instead, and whatever the world no longer lets happen. How it is ordered and walked up to is in
## order_table_test.gd and order_after_test.gd, with every other order.

const Rows := preload("res://explore/loot/loot_rows_test.gd")
const AT := Vector2(17.4, 20.0)
## In sight below the folio, which opens with the trade.
const BODY_AT := Vector2(15.7, 21.0)
const FOE_AT := Vector2(16.1, 22.2)
const GROUND_AT := Vector2(15.0, 21.3)


func _cases() -> Array:
	return [_what_ends_a_trade, _who_does_not_trade, _one_on_their_way_is_gone_along_with, _the_bag_comes_and_goes]


func _what_ends_a_trade() -> String:
	await _open(func() -> void:
		field.people = {KEEPER: AT}
		field.traders = [KEEPER]
		field.foes = {FOE: _foe(FOE_AT), BODY: _foe(BODY_AT, "fallen")}
		field.loot = {BODY: [Rows.good_row(31, {"name": "牙", "weight_g": 200, "slot": "", "identified": true,
			"description": "素材", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]})
	var ends := {
		"nothing": func() -> void: pass,
		"the wheel": func() -> void: drive.wheel(MOUSE_BUTTON_WHEEL_UP),
		"a pause": func() -> void: drive.tap(KEY_SPACE),
		"a step": func() -> void: drive.hold(KEY_UP, true),
		"the ground": func() -> void: _click_on(MOUSE_BUTTON_LEFT, _open_pixel(GROUND_AT, Pointer.GROUND)),
		"a body": func() -> void: _click_on(MOUSE_BUTTON_LEFT, _open_pixel(BODY_AT, Pointer.BODY, BODY)),
		"a blow": func() -> void: _click_on(MOUSE_BUTTON_LEFT, _open_pixel(FOE_AT, Pointer.FOE, FOE)),
		"a menu": func() -> void: drive.click(MOUSE_BUTTON_RIGHT, _open_pixel(GROUND_AT, Pointer.GROUND)),
		"they walk off": func() -> void: field.people[KEEPER] = AT + Vector2(2, 0),
		"out of sight": func() -> void: field.unseen_people[KEEPER] = true,
		"the fall": func() -> void: field.hp = 0,
	}
	for i in 4:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	drive.frame()
	var rest: Dictionary = drive.view.camera.state()
	for by: String in ends:
		for paused: bool in [false, true]:
			if paused and by in ["a pause", "a step"]:
				continue
			if paused:
				drive.tap(KEY_SPACE)
				drive.frame()
			field.log.clear()
			_click_on(MOUSE_BUTTON_LEFT, _pixel(field.people[KEEPER], Pointer.PERSON, KEEPER))
			if drive.view.visit.partner != KEEPER or not _sent("move_to").is_empty():
				return "%s, paused %s: no trade within reach: %s" % [by, paused, field.log]
			await _laid_out()
			if not drive.view.shop.visible or not drive.view.inventory.book.visible:
				return "%s, paused %s: the shop opens without its window or the bag" % [by, paused]
			ends[by].call()
			drive.frame()
			await process_frame
			var stays := by in ["nothing", "the wheel", "a pause"]
			if drive.view.visit.active() != stays or drive.view.visit.view.is_empty() == stays:
				return "%s, paused %s: the trade is %s" % [by, paused, "still open" if not stays else "gone"]
			if drive.view.shop.visible != stays or drive.view.pickup.is_bag_open() != stays:
				return "%s, paused %s: window %s, bag %s" % [by, paused, drive.view.shop.visible, drive.view.pickup.is_bag_open()]
			if by == "a blow" and _sent("attack").is_empty() and drive.view.orders._target.get("id", 0) != FOE:
				return "paused %s: no blow was asked for: %s" % [paused, field.log]
			if by == "a body" and not drive.view.loot.visible:
				return "paused %s: the body did not open instead" % paused
			# The start again.
			drive.hold(KEY_UP, false)
			if drive.view.port.paused:
				drive.tap(KEY_SPACE)
			drive.view.menu.close()
			drive.view._put_away()
			drive.view.end_intent()
			field.stop()
			field._position = START
			field.people[KEEPER] = AT
			field.unseen_people.clear()
			field.hp = 36
			drive.view.camera.restore(rest)
			for i in 3:
				drive.frame()
			await _laid_out()
	return ""


## A click on anyone else stays what it was: a walk to where they stand.
func _who_does_not_trade() -> String:
	await _open(func() -> void: field.people = {PERSON: AT})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(AT, Pointer.PERSON, PERSON))
	drive.frame()
	return "" if not drive.view.visit.active() and not drive.view.orders.active() and _sent("move_to").size() == 1 \
			else "a click on someone who does not trade sent %s" % [field.log]


## A shopkeeper walking by is within reach only for a moment: the character goes along, without
## running into them, and the trade begins where they stop. Asked for from within reach and from
## out of it.
func _one_on_their_way_is_gone_along_with() -> String:
	for from: Vector2 in [START + Vector2(0.9, 0), START + Vector2(3, -1)]:
		await _open(func() -> void:
			field.people = {KEEPER: from}
			field.traders = [KEEPER])
		# Slower than the character, as the shopkeeper of the game is.
		field.strides = {KEEPER: Vector2(0, -1.5 / 60)}
		drive.frame()
		_click_on(MOUSE_BUTTON_LEFT, _pixel(field.people[KEEPER], Pointer.PERSON, KEEPER))
		if not drive.view.orders.active():
			return "from %s: no order: pointed at %s, sent %s" % [from, drive.view.visit.partner, field.log]
		for i in 120:
			drive.frame()
			var apart := field._distance(field.people[KEEPER])
			if drive.view.visit.active() or not drive.view.orders.active() or apart < 0.5:
				return "from %s, %d frames on, %.2f apart: trade %s, order %s" % [from, i, apart,
						drive.view.visit.active(), drive.view.orders.active()]
		field.strides = {}
		if not _until(func() -> bool: return drive.view.visit.partner == KEEPER):
			return "from %s: they stopped and nothing began: %s" % [from, field.log.slice(-5)]
		drive.frame()
		if drive.view.orders.active() or drive.view.port.snapshot.player.destination != null:
			return "from %s: the character walks on" % from
	return ""


## The folio's own frame shows it, and the next one places the shop's window beside it.
func _laid_out() -> void:
	for i in 3:
		await process_frame


## The bag opens with the trade and closes with it, unless the player had it open or opened it anew.
func _the_bag_comes_and_goes() -> String:
	await _open(func() -> void:
		field.people = {KEEPER: AT}
		field.traders = [KEEPER])
	var pickup: Node = drive.view.pickup
	for own: String in ["", "before", "anew"]:
		if own == "before":
			drive.tap(KEY_TAB)
			drive.frame()
		# The bag's own pages may lie over the shopkeeper; a test points where they are.
		drive.view._click(_pixel(AT, Pointer.PERSON, KEEPER))
		drive.frame()
		await _laid_out()
		if not drive.view.shop.visible or not pickup.is_bag_open():
			return "'%s': shop %s, bag %s" % [own, drive.view.shop.visible, pickup.is_bag_open()]
		if own == "anew":
			drive.tap(KEY_TAB)
			drive.frame()
			await _laid_out()
			if not drive.view.shop.visible or pickup.is_bag_open():
				return "the bag closed alone: shop %s, bag %s" % [drive.view.shop.visible, pickup.is_bag_open()]
			drive.tap(KEY_TAB)
			drive.frame()
			await _laid_out()
		drive.tap(KEY_ESCAPE)
		drive.frame()
		if drive.view.shop.visible or drive.view.visit.active() or pickup.is_bag_open() != (own != ""):
			return "'%s', after Esc: shop %s, bag %s" % [own, drive.view.shop.visible, pickup.is_bag_open()]
		if pickup.is_bag_open():
			drive.tap(KEY_TAB)
			drive.frame()
	return ""


## A pixel that shows the target and that no window lies over.
func _open_pixel(around: Vector2, kind: String, id := 0) -> Vector2:
	var windows: Array = (drive.view.inventory.get_children() + [drive.view.shop.window]).filter(func(part: Node) -> bool:
		return part is Control and part.is_visible_in_tree()).map(func(part: Control) -> Rect2: return part.get_global_rect())
	var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(Vector3(around.x, 0, around.y)))
	for ring in range(0, 120, 3):
		for step in 12:
			var at := centre + Vector2.from_angle(step * TAU / 12) * ring
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") == kind and found.get("id", 0) == id and not windows.any(func(area: Rect2) -> bool: return area.has_point(at)):
				return at
	return Vector2.INF
