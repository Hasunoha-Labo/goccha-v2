extends "res://explore/tests/world_target_test.gd"
## The sack a fallen traveller left behind on the scripted world: what is drawn of one, the way to
## it by click and by menu, and the window on it, up to the piece that ends it.

const Foreground := preload("res://explore/foreground.gd")
const SACK := 31
const HERBS := 41
const ANVIL := 42


## A world with a sack at `at`, unless nothing is in it any more. What it holds is in `loot`.
class Left extends Field:
	var at := Vector2.ZERO
	var seen := true
	## Pieces that are too heavy to take.
	var heavy := []

	func object_snapshot() -> Dictionary:
		var rows: Array = [] if loot.get(SACK, []).is_empty() else [{"observed_id": SACK,
				"position": Vector2i(at * UNIT), "visible": seen, "last_seen_tick": 0}]
		return super().merged({"sacks": rows})

	func query_loot(id: Variant) -> Dictionary:
		if id != SACK:
			return super(id)
		if not seen or loot[SACK].is_empty():
			return {"reason": "unavailable", "items": []}
		if _distance(at) > 1.0:
			return {"reason": "out_of_reach", "items": []}
		var blocked: bool = loot[SACK].all(func(row: Dictionary) -> bool: return row.observed_id in heavy)
		return {"reason": "", "items": loot[SACK].duplicate(true), "take_all_blocked": "too_heavy" if blocked else ""}

	func loot_action(id: Variant, item: Variant, action: Variant, _x := -1, _y := -1) -> String:
		log.append(["loot_action", id, item, action])
		var left: Array = loot[id].filter(func(row: Dictionary) -> bool:
			return row.observed_id in heavy or (action != "take_all" and row.observed_id != item))
		if left.size() == loot[id].size():
			return "too_heavy"
		loot[id] = left
		return ""


func _cases() -> Array:
	return [_drawn_as_it_was_last_seen, _the_menu_tells_what_it_knows, _a_click_opens_it_and_the_last_piece_ends_it,
			_all_at_once, _what_does_not_fit_stays, _a_remembered_one_is_walked_to,
			_the_bag_moves_nothing_in_it, _never_open_beside_a_shop]


func _lay(at: Vector2, seen := true) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	field = Left.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	field.at = at
	field.seen = seen
	field.loot = {SACK: [_piece(HERBS, "薬草"), _piece(ANVIL, "金床")]}
	drive = Driver.new(self, field)
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()


static func _piece(id: int, name: String) -> Dictionary:
	return LootRows.good_row(id, {"name": name, "weight_g": 100, "slot": "", "identified": true,
			"description": "", "appearance": "", "actions": ["take"], "width": 1, "height": 1})


func _dimmed() -> bool:
	return drive.view.sacks.shown(SACK).find_children("*", "MeshInstance3D", true, false).all(
			func(part: MeshInstance3D) -> bool: return part.material_overlay != null)


func _drawn_as_it_was_last_seen() -> String:
	await _lay(START + Vector2(0.0, -3.0))
	var drawn: Node3D = drive.view.sacks.shown(SACK)
	var port: RefCounted = drive.view.port
	if drawn == null or Vector2(drawn.position.x, drawn.position.z).distance_to(field.at) > 0.01 or _dimmed():
		return "in sight it is drawn as %s" % drawn
	var stands := func() -> bool: return Foreground.bodies(port.player_point(), port).any(
			func(body: Vector2) -> bool: return body.distance_to(field.at) < 0.001)
	if not stands.call():
		return "rock before a sack in sight stays up"
	field.seen = false
	for i in 30:
		drive.frame()
	if not _dimmed() or stands.call():
		return "out of sight it is not drawn as remembered"
	field.loot[SACK] = []
	drive.frame()
	return "" if drive.view.sacks.shown(SACK) == null and field.log.is_empty() else "the emptied one is still there"


func _the_menu_tells_what_it_knows() -> String:
	var near := START + Vector2(0.0, -0.9)
	var far := START + Vector2(1.5, -3.0)
	for row: Array in [[near, true, ["開ける"]], [far, true, ["近づいて開ける", "近づく"]], [far, false, ["近づいて開ける", "近づく"]]]:
		await _lay(row[0], row[1])
		drive.click(MOUSE_BUTTON_RIGHT, _pixel(row[0], Pointer.SACK, SACK))
		if _labels() != row[2] or _menu()._title(_menu().target) != "荷物袋":
			return "%s offers %s under '%s'" % [row, _labels(), _menu()._title(_menu().target)]
	if not field.log.is_empty():
		return "the menus sent %s" % [field.log]
	await _lay(near)
	var failure := await _choose(near, Pointer.SACK, SACK, "開ける")
	return failure if failure != "" else _opened()


func _opened() -> String:
	if not _until(func() -> bool: return drive.view.loot.visible):
		return "it never opened: %s" % [field.log]
	if drive.view.loot.source_id != SACK or drive.view.loot._title.text != "荷物袋":
		return "the window is on %s, called %s" % [drive.view.loot.source_id, drive.view.loot._title.text]
	return "" if drive.view.loot.find_child("Loot%d" % HERBS, true, false) != null else "the window shows no herbs"


func _a_click_opens_it_and_the_last_piece_ends_it() -> String:
	await _lay(START + Vector2(1.5, -3.0))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.SACK, SACK))
	var failure := _opened()
	if failure != "":
		return failure
	drive.view.loot._take(HERBS, "take")
	if not drive.view.loot.visible or drive.view.sacks.shown(SACK) == null:
		return "the first piece closed the window"
	drive.view.loot._take(ANVIL, "take")
	drive.frame()
	if drive.view.loot.visible or drive.view.sacks.shown(SACK) != null or not drive.view._status.text.contains("金床を拾った"):
		return "after the last piece: the window %s, told '%s'" % [drive.view.loot.visible, drive.view._status.text]
	return ""


func _all_at_once() -> String:
	await _lay(START + Vector2(0.0, -0.9))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.SACK, SACK))
	var failure := _opened()
	if failure != "":
		return failure
	drive.tap(KEY_R)
	drive.frame()
	return "" if not drive.view.loot.visible and drive.view._status.text.contains("品をすべて拾った") \
			else "the window %s, told '%s'" % [drive.view.loot.visible, drive.view._status.text]


func _what_does_not_fit_stays() -> String:
	await _lay(START + Vector2(0.0, -0.9))
	field.heavy = [ANVIL]
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.SACK, SACK))
	var failure := _opened()
	if failure != "":
		return failure
	drive.tap(KEY_R)
	drive.frame()
	return "" if drive.view.loot.visible and drive.view.loot._foot.text == "重さの上限を超える品を荷物袋に残した" \
			else "the window %s, told '%s'" % [drive.view.loot.visible, drive.view.loot._foot.text]


func _a_remembered_one_is_walked_to() -> String:
	await _lay(START + Vector2(1.0, -3.4), false)
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.SACK, SACK))
	for i in 12:
		drive.frame()
	if not drive.view.orders.active() or field._position == START or drive.view.loot.visible:
		return "the order on a remembered sack: active %s" % drive.view.orders.active()
	field.seen = true
	return _opened()


## The bag opened and closed beside it with Tab moves neither the window nor what is in it.
func _the_bag_moves_nothing_in_it() -> String:
	await _lay(START + Vector2(0.0, -0.9))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.at, Pointer.SACK, SACK))
	var failure := _opened()
	for screen: Vector2i in [Vector2i(960, 615), Driver.game_window()]:
		root.size = screen
		var alone := []
		for open: bool in [false, true, false]:
			if open or not alone.is_empty():
				drive.tap(KEY_TAB)
			for i in 2:
				drive.frame()
				await process_frame
			var loot: Control = drive.view.loot
			var lies := [loot.window.get_global_rect()] + [HERBS, ANVIL].map(func(id: int) -> Rect2:
				return loot.find_child("Loot%d" % id, true, false).get_global_rect())
			if alone.is_empty():
				alone = lies
			if failure == "" and (drive.view.pickup.is_bag_open() != open or not loot.visible or lies != alone):
				failure = "%s, bag %s: %s, alone %s" % [screen, open, lies, alone]
	return failure


## Whichever is asked for last is the one window open, also in the paused world, and the bag that came
## with the trade goes with it. Asked for where they stand, since a window may lie over them.
func _never_open_beside_a_shop() -> String:
	for paused: bool in [false, true]:
		await _lay(START + Vector2(0.0, -0.9))
		field.people = {KEEPER: START + Vector2(0.9, 0.0)}
		field.traders = [KEEPER]
		drive.frame()
		drive.frame(0.6)
		if paused:
			drive.tap(KEY_SPACE)
			drive.frame()
		var sack := _pixel(field.at, Pointer.SACK, SACK)
		var keeper := _pixel(field.people[KEEPER], Pointer.PERSON, KEEPER)
		for turn: Array in [[sack, SACK], [keeper, KEEPER], [sack, SACK], [keeper, KEEPER], [Vector2.INF, 0]]:
			if turn[1] == 0:
				field.hp = 0
				if paused:
					drive.tap(KEY_SPACE)
			else:
				drive.view._click(turn[0])
			for i in 3:
				drive.frame()
				await process_frame
			var open := [drive.view.loot.visible, drive.view.shop.visible, drive.view.visit.active(), drive.view.pickup.is_bag_open()]
			var trades: bool = turn[1] == KEEPER
			if open != [turn[1] == SACK, trades, trades, trades]:
				return "paused %s, on %d: loot, shop, trade, bag are %s" % [paused, turn[1], open]
	return ""
