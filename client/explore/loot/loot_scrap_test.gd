extends "loot_journey.gd"
## The beetle as it is in the game, searched by the player alone. Nothing lies beside it; its body,
## opened by a click, holds one or two scraps of its shell in one cell, which can only be taken.
## A record kept beside the full body gives the same ones back, and they are carried as one stack
## that no slot takes, not even when the player puts it there.

const SCRAP := "chitin_scrap"
const TITLE := "キチンの素材片"


func _cases() -> Array:
	return [_searched]


func _searched() -> String:
	await _open("scrap")
	_listen()
	var failure := await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	var lying: Array = drive.view.port.objects.items.map(func(item: Dictionary) -> int: return item.observed_id)
	var fell: Array = await _fell()
	if fell[1] != "":
		return fell[1]
	var body: int = fell[0]
	var port: RefCounted = drive.view.port
	var left: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.observed_id not in lying)
	if not left.is_empty():
		return "something lies beside the body: %s" % [left]
	failure = await _open_body(body)
	if failure != "":
		return failure
	var rows: Array = _loot().loot.rows
	if rows.size() != 1 or rows[0].look != SCRAP or rows[0].name != TITLE or rows[0].count not in [1, 2]:
		return "not one or two scraps in the body: %s" % [port.query_loot(body)]
	var scrap: int = rows[0].id
	var count: int = rows[0].count
	failure = await _menu_on(scrap)
	if failure != "":
		return failure
	var offered := _offered()
	drive.tap(KEY_ESCAPE)
	await _settle()
	if offered != [LootPanel.LABELS[LootRows.TAKE], "情報を見る"]:
		return "the menu offers %s" % [offered]
	failure = _save()
	if failure != "":
		return failure
	var kept := _moment()
	for whole: bool in [false, true]:
		failure = await _load_from(current_scene.get_node("JourneySave").path)
		if failure == "":
			failure = await _open_body(body)
		if failure != "":
			return failure
		port = drive.view.port
		if _moment() != kept or _places(scrap) != 1:
			return "the record came back as %s\ninstead of %s" % [_moment(), kept]
		var asked: int = port.issued.size()
		if whole:
			drive.tap(KEY_R)
			await _settle()
		else:
			failure = await _choose(scrap, LootPanel.LABELS[LootRows.TAKE])
			if failure != "":
				return failure
		var sent := _sent_loot(asked)
		if sent != [[LootRows.TAKE_ALL if whole else LootRows.TAKE, ""]] or _loot().visible:
			return "taking sent %s, the window %s" % [sent, _loot().visible]
		var carried := _row(scrap)
		if carried.is_empty() or carried.count != count or carried.name != TITLE or _places(scrap) != 1 \
				or not port.query_loot(body).items.is_empty():
			return "carried %s of %d, the body holds %s" % [carried, count, port.query_loot(body)]
		if _bound().has(scrap):
			return "a slot took the scraps: %s" % [_bound()]
	print("the body held %d scraps" % count)
	return await _put_on_the_bar(scrap)


## Drops the scraps from the open bag on a slot in use, on the one that waits for a salve and on one
## never used, and presses each one's digit over them. Each keeps what it had and nothing is used or
## taken off; so does the journey saved after it.
func _put_on_the_bar(scrap: int) -> String:
	var hotbar := _ui().hotbar
	var before := [_bound(), _off(), range(10).map(_shows)]
	if _bound()[0] == 0 or hotbar.waiting(1) == "" or _bound()[9] != 0:
		return "not a slot in use, one waiting and one empty: %s" % [before]
	var asked: int = drive.view.port.issued.size()
	drive.tap(KEY_TAB)
	await _settle()
	for index: int in [0, 1, 9]:
		for dropped: bool in [true, false]:
			var way := "%s slot %d" % ["dropped on" if dropped else "over them, the digit of", index + 1]
			var from: Vector2 = _ui().find_child("Item%d" % scrap, true, false).get_global_rect().get_center()
			_ui()._notify("")
			_motion(from)
			if dropped:
				var to := hotbar.slots[index].get_global_rect().get_center()
				_left(from, true)
				_motion(to)
				if not _ui()._cursor.visible:
					return "the scraps were not picked up from the bag"
				_left(to, false)
			else:
				drive.tap(KEY_0 + (index + 1) % 10)
			await _settle()
			if [_bound(), _off(), range(10).map(_shows)] != before:
				return "%s: %s instead of %s" % [way, _bound(), before]
			if drive.view.port.issued.size() != asked or not _ui()._footer.text.contains("ホットバーに登録できる"):
				return "%s: sent %s, told '%s'" % [way, drive.view.port.issued.slice(asked), _ui()._footer.text]
	drive.tap(KEY_TAB)
	var failure := _save()
	if failure == "":
		failure = await _load_from(current_scene.get_node("JourneySave").path)
	if failure == "" and ([_bound(), _off(), range(10).map(_shows)] != before or _places(scrap) != 1):
		failure = "loaded with %s instead of %s" % [_bound(), before]
	return failure


func _left(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = at
	root.push_input(event, true)
