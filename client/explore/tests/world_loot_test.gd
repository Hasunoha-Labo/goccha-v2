extends "res://explore/tests/world_target_test.gd"
## Searching a fallen enemy from the world: its body is clicked or chosen from the menu, walked up
## to and opened, never struck; the window closes when the player turns to something else, and
## shares the pointer and the keys with the open folio. The bodies are the scripted world's, with
## several things on them; the journey test plays the real one. Here the way to the body; what
## closes the window and what shares the screen with it are scripts of their own, since a run
## ends after 120 frames and each new world waits for the sounds of the one before.

const Rows := preload("res://explore/loot/loot_rows_test.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const FAR := Vector2(18.5, 17.5)
const NEAR := Vector2(17.0, 19.9)
const TEETH := 201
const PLATE := 202
const SCRAP := 203


func _cases() -> Array:
	return [_a_body_is_searched_not_struck, _given_up_on_the_way]


func _body(at: Vector2) -> void:
	field.foes = {BODY: _foe(at, "fallen"), FOE: _foe(Vector2(14.0, 18.0))}
	field.loot = {BODY: [_piece(TEETH, "牙"), _piece(PLATE, "鱗"), _piece(SCRAP, "殻")]}


static func _piece(id: int, title: String) -> Dictionary:
	return Rows.good_row(id, {"name": title, "weight_g": 200, "slot": "", "identified": true, "description": "素材",
			"appearance": "", "actions": ["take"], "width": 1, "height": 1})


func _panel() -> Control:
	return drive.view.loot


func _folio() -> Control:
	return drive.view.inventory


func _names() -> Array:
	return _panel().loot.rows.map(func(row: Variant) -> String: return row.name) if _panel().visible else []


func _settle() -> void:
	drive.frame(0.0)
	await process_frame
	await process_frame


func _cell(id: int) -> Vector2:
	return _panel().find_child("Loot%d" % id, true, false).get_global_rect().get_center()


func _a_body_is_searched_not_struck() -> String:
	for by_menu: bool in [false, true]:
		await _open(func() -> void: _body(FAR))
		if by_menu:
			var failure := await _choose(FAR, Pointer.BODY, BODY, "近づいて漁る")
			if failure != "":
				return failure
		else:
			_click_on(MOUSE_BUTTON_LEFT, _pixel(FAR, Pointer.BODY, BODY))
		if _panel().visible:
			return "opened from afar"
		if not _until(func() -> bool: return _panel().visible):
			return "never opened: %s" % [field.log]
		drive.frame()
		# The walk was ordered and ended at the body; nothing struck it.
		var commands := field.log.map(func(entry: Array) -> String: return entry[0])
		if field._distance(FAR) > 1.0 or commands.any(func(command: String) -> bool: return command not in ["move_to", "stop"]) \
				or drive.view.port.snapshot.player.destination != null or _names() != ["牙", "鱗", "殻"]:
			return "%.2f away with %s, sent %s" % [field._distance(FAR), _names(), field.log]
		await _settle()
		await _still("loot_%s" % ("menu" if by_menu else "click"))
	# Within reach the menu says so.
	drive.tap(KEY_ESCAPE)
	if _panel().visible:
		return "Esc left the window"
	drive.tap(KEY_C)
	drive.frame()
	var failure := await _choose(FAR, Pointer.BODY, BODY, "漁る")
	if failure != "":
		return failure
	return "" if _panel().visible else "the menu in reach did not open the body: %s" % [field.log.slice(-3)]


func _given_up_on_the_way() -> String:
	for by in ["arrow", "gone", "hidden", "ground"]:
		await _open(func() -> void: _body(FAR))
		_click_on(MOUSE_BUTTON_LEFT, _pixel(FAR, Pointer.BODY, BODY))
		drive.frame()
		match by:
			"arrow":
				drive.hold(KEY_UP, true)
				drive.frame()
				drive.hold(KEY_UP, false)
			"gone":
				field.foes.erase(BODY)
			"hidden":
				field.foes[BODY].seen = false
			"ground":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(19.0, 22.0), Pointer.GROUND))
		for i in 120:
			drive.frame()
			if _panel().visible:
				return "%s: opened all the same" % by
		if drive.view.orders.active() or not _sent("attack").is_empty():
			return "%s: the order went on: %s" % [by, field.log]
	return ""


func _closed_by_turning_away() -> String:
	for by in ["arrow", "ground", "foe", "menu", "J", "away", "fall"]:
		await _open(func() -> void: _body(NEAR))
		_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
		drive.frame()
		if not _panel().visible:
			return "%s: did not open in reach" % by
		# The view still turns by a right drag beside the window, which stays.
		var yaw: float = drive.view.camera.yaw
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(30, 0))
		if not _panel().visible or drive.view.camera.yaw == yaw or _menu().is_open():
			return "a right drag beside the window: open %s, menu %s" % [_panel().visible, _menu().is_open()]
		field.log.clear()
		match by:
			"arrow":
				drive.hold(KEY_UP, true)
				drive.frame()
				drive.hold(KEY_UP, false)
			"ground":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(15.5, 22.0), Pointer.GROUND))
			"foe":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(14.0, 18.0), Pointer.FOE, FOE))
			"menu":
				_click_on(MOUSE_BUTTON_RIGHT, _pixel(Vector2(15.5, 22.0), Pointer.GROUND))
				if not _menu().is_open() or not field.log.is_empty():
					return "the world's menu: open %s, sent %s" % [_menu().is_open(), field.log]
			"J":
				drive.tap(KEY_J)
			"away":
				field._position += Vector2(0, 2)
			"fall":
				field.hp = 0
		drive.frame()
		if _panel().visible:
			return "%s left the window open" % by
	return ""


## One thing taken, the rest left; opened again the body holds exactly the rest.
func _left_and_opened_again() -> String:
	await _open(func() -> void: _body(NEAR))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
	await _settle()
	var view := [drive.view.camera.yaw, drive.view.camera.distance]
	drive.click(MOUSE_BUTTON_LEFT, _cell(PLATE))
	drive.click(MOUSE_BUTTON_WHEEL_UP, _panel().window.get_global_rect().get_center())
	await _settle()
	# Opening a body in reach stops whatever walk there was, so a stop comes before the take.
	if field.log != [["stop"], ["loot_action", BODY, PLATE, "take"]] or _names() != ["牙", "殻"] \
			or view != [drive.view.camera.yaw, drive.view.camera.distance]:
		return "took the plate: sent %s, left %s" % [field.log, _names()]
	drive.tap(KEY_ESCAPE)
	drive.frame()
	if _panel().visible:
		return "Esc left the window"
	_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
	drive.frame()
	return "" if _names() == ["牙", "殻"] and field.log.slice(2) == [["stop"]] else "opened again on %s, sent %s" % [_names(), field.log]


func _open_both(window: Vector2i) -> String:
	root.size = window
	await _open(func() -> void:
		_body(NEAR)
		field.carried = [_thing("石", Vector2.ZERO, "salve"), _thing("布", Vector2.ZERO)])
	_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
	drive.tap(KEY_TAB)
	await _settle()
	# Opening a body in reach tells the world to stop; whatever the windows send comes after.
	if field.log != [["stop"]]:
		return "opening both sent %s" % [field.log]
	field.log.clear()
	return "" if _panel().visible and _folio().book.visible else "not both open in %s" % window


## Which of the windows shows a card after resting the pointer at `at`.
func _cards(at: Vector2) -> Array:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	await process_frame
	await process_frame
	var shown := []
	if _panel().card.visible:
		shown.append("loot")
	if _folio().card.visible:
		shown.append("folio")
	return shown


func _held(id: int) -> Vector2:
	return _folio().find_child("Item%d" % id, true, false).get_global_rect().get_center()


## Side by side both answer, one at a time.
func _one_owner_beside_the_folio() -> String:
	var failure := await _open_both(Driver.game_window())
	if failure != "":
		return failure
	if drive.view.windows.folio_rests() or await _cards(_cell(TEETH)) != ["loot"] or await _cards(_held(100)) != ["folio"]:
		return "side by side the cards are %s and %s" % [await _cards(_cell(TEETH)), await _cards(_held(100))]
	await _still("loot_beside_folio")
	# While the folio's menu is open the loot window rests, and goes on after it.
	drive.click(MOUSE_BUTTON_RIGHT, _held(100))
	await _settle()
	if not _folio().menu.visible or not _panel().resting or await _cards(_cell(TEETH)) != []:
		return "the folio's menu: open %s, loot resting %s" % [_folio().menu.visible, _panel().resting]
	drive.tap(KEY_ESCAPE)
	await _settle()
	if not _panel().visible or _panel().resting or await _cards(_cell(TEETH)) != ["loot"]:
		return "after the folio's menu: open %s, resting %s" % [_panel().visible, _panel().resting]
	# And the other way round.
	drive.click(MOUSE_BUTTON_RIGHT, _cell(TEETH))
	await _settle()
	if not _panel().menu.visible or not drive.view.windows.folio_rests() or await _cards(_held(100)) != []:
		return "the loot's menu: open %s, folio resting %s" % [_panel().menu.visible, drive.view.windows.folio_rests()]
	drive.tap(KEY_ESCAPE)
	await _settle()
	if not _panel().visible or drive.view.windows.folio_rests() or await _cards(_held(100)) != ["folio"]:
		return "after the loot's menu the folio still rests"
	# The folio dragged over the loot keeps the hand until it is let go, then rests under it.
	var grip: Vector2 = _folio()._tabs.grip.get_global_rect().get_center()
	var onto: Vector2 = grip + Vector2(_panel().window.get_global_rect().position.x - _folio().book.get_global_rect().end.x + 60, 0)
	_button(MOUSE_BUTTON_LEFT, grip, true)
	for at: Vector2 in [grip.lerp(onto, 0.5), onto]:
		var motion := InputEventMouseMotion.new()
		motion.position = at
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion, true)
		await process_frame
		if not _panel().resting or drive.view.windows.folio_rests():
			return "dragging the folio: loot resting %s, folio resting %s" % [_panel().resting, drive.view.windows.folio_rests()]
	_button(MOUSE_BUTTON_LEFT, onto, false)
	await _settle()
	if _panel().resting or not drive.view.windows.folio_rests():
		return "the folio let go over the loot: loot resting %s, folio resting %s" % [_panel().resting, drive.view.windows.folio_rests()]
	return "" if field.log.is_empty() else "the windows sent %s" % [field.log]


## In a narrow window the body lies over the folio, which rests as it stands and then goes on.
func _one_owner_over_the_folio() -> String:
	var failure := await _open_both(Vector2i(520, 550))
	if failure == "" and not drive.view.windows.folio_rests():
		failure = "the covered folio does not rest: %s, %s" % [_folio().book.get_global_rect(), _panel().window.get_global_rect()]
	if failure != "":
		root.size = Driver.game_window()
		return failure
	await _still("loot_over_folio")
	var book: Rect2 = _folio().book.get_global_rect()
	var bare := Vector2.INF
	for x in range(int(book.position.x) + 4, int(book.end.x), 12):
		for y in range(int(book.position.y) + 4, int(book.end.y), 12):
			if not _panel().window.get_global_rect().has_point(Vector2(x, y)):
				bare = Vector2(x, y)
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP]:
		var distance: float = drive.view.camera.distance
		drive.click(button, bare)
		if drive.view.camera.distance != distance:
			failure = "the wheel over the resting folio reached the view"
	for key in [KEY_T, KEY_1]:
		drive.tap(key)
	drive.frame()
	if failure == "" and (not field.log.is_empty() or _menu().is_open() or not _panel().visible or not _folio().book.visible):
		failure = "over the resting folio: sent %s, menu %s" % [field.log, _menu().is_open()]
	drive.tap(KEY_ESCAPE)
	await _settle()
	if failure == "" and (_panel().visible or not _folio().book.visible or drive.view.windows.folio_rests()):
		failure = "Esc left the loot %s, the folio %s" % [_panel().visible, _folio().book.visible]
	if failure == "" and await _cards(_held(100)) != ["folio"]:
		failure = "the folio did not go on"
	drive.tap(KEY_ESCAPE)
	await _settle()
	if failure == "" and _folio().book.visible:
		failure = "the folio no longer hears Esc"
	root.size = Driver.game_window()
	return failure


func _paused_and_empty() -> String:
	await _open(func() -> void: _body(NEAR))
	drive.tap(KEY_SPACE)
	_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
	drive.frame()
	if not _panel().visible:
		return "a body in reach did not open while paused"
	drive.tap(KEY_ESCAPE)
	field.loot[BODY] = []
	_click_on(MOUSE_BUTTON_RIGHT, _pixel(NEAR, Pointer.BODY, BODY))
	if _labels() != []:
		return "an emptied body offers %s" % [_labels()]
	drive.tap(KEY_ESCAPE)
	_click_on(MOUSE_BUTTON_LEFT, _pixel(NEAR, Pointer.BODY, BODY))
	drive.frame()
	drive.frame()
	if _panel().visible or not drive.view._status.text.contains("空っぽ"):
		return "an emptied body: open %s, told '%s'" % [_panel().visible, drive.view._status.text]
	return ""
