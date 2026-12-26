extends "res://explore/loot/loot_journey.gd"
## v1 足元に置く in ordinary play, by the mouse and the keys alone. With the whole kit carried and a
## golden sword from the cache in it the armour a beetle wore is too heavy to take, so the spear is set
## down from the folio's own menu and the armour goes in. Kept with F5 and brought back with F9 twice
## over, each piece is still there once and under its own handle, and the same spear is taken again
## with G once the armour is down.

const HeavyCache := preload("res://explore/tests/heavy_cache.gd")
const SPEAR := "鉄製の槍"
const PUT_DOWN := "足元に置く"


func _cases() -> Array:
	return [_put_down_and_take]


func _put_down_and_take() -> String:
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure == "":
		failure = HeavyCache.put(dir.get_current_dir())
	if failure != "":
		return failure
	await _open("put_down")
	failure = await _take(["鉄製の剣", "薬草軟膏"])
	if failure == "":
		failure = await _take(["鉄製の槍", "鉄製の胸当て", "鉄製の鱗鎧", "未鑑定の剣",
				"砥石", "砥石", "薬草軟膏", "鑑定の巻物", "携帯食", "携帯食"])
	if failure != "":
		return failure
	# The vest worn leaves the room in the tray that the second armour needs, and weighs the same.
	if drive.view.port.bag_action(_named("鉄製の胸当て"), BagContract.EQUIP) != "":
		return "could not wear the vest"
	await _settle()
	# The kit holds a second salve, so 2 goes on offering it.
	var fell: Array = await _fell(false)
	if fell[1] != "":
		return fell[1]
	var body: int = fell[0]
	var port: RefCounted = drive.view.port
	var armour: int = port.query_loot(body).items[0].observed_id
	var spear := _named(SPEAR)
	if spear == 0:
		return "no spear carried"
	if _row(_named("鉄製の剣")).actions.has(BagContract.DROP):
		return "the sword in hand can be put down"
	# 1. Too heavy, from the body's own window.
	failure = await _take_off(body, armour)
	if failure != "" or _loot()._foot.text != PickupHud.REASONS.too_heavy or not _row(armour).is_empty():
		return failure if failure != "" else "the armour was not refused: %s" % _loot()._foot.text
	drive.tap(KEY_ESCAPE)
	await _settle()
	# 2. The spear goes down where the traveller stands.
	var here: Vector2i = port.snapshot.player.position
	failure = await _put_down(spear)
	if failure == "":
		failure = _lies(spear, here)
	if failure != "":
		return failure
	# 3. Now the armour goes in.
	failure = await _take_off(body, armour)
	if failure == "":
		failure = _armour_for_spear(armour, spear, here)
	if failure != "":
		return failure
	# 4. Kept once and brought back twice.
	failure = _save()
	if failure != "":
		return failure
	var kept := _moment()
	for turn in 2:
		failure = await _load_from(current_scene.get_node("JourneySave").path)
		if failure == "" and _moment() != kept:
			failure = "came back as %s\ninstead of %s" % [_moment(), kept]
		if failure == "":
			failure = _armour_for_spear(armour, spear, here)
		if failure != "":
			return "load %d: %s" % [turn + 1, failure]
	# 5. The armour goes down in its turn and the same spear is taken again.
	here = drive.view.port.snapshot.player.position
	failure = await _put_down(armour)
	if failure == "":
		failure = _lies(armour, here)
	if failure == "" and not drive.view.port.query_loot(body).get("items", []).is_empty():
		failure = "the body offers the armour put down beside it"
	if failure == "":
		failure = await _take([SPEAR])
	if failure != "":
		return failure
	if _named(SPEAR) != spear or _places(spear) != 1:
		return "not the same spear once: %d is carried, %d is in %d places" % [_named(SPEAR), spear, _places(spear)]
	# 6. Gold takes longer to raise than iron: worn and so known, the sword of the cache shows its own
	# number and leaves the issued one its own.
	var gold := _named("未鑑定の剣")
	var worn: String = drive.view.port.bag_action(gold, BagContract.EQUIP)
	await _settle()
	var strikes := [_row(gold), _row(_named("鉄製の剣"))].map(
			func(row: Dictionary) -> Variant: return row.get("gear_stats", {}).get("windup_ticks"))
	if worn != BagContract.ACCEPTED or strikes != [13, 10]:
		return "the golden and the iron sword are raised in %s (%s)" % [strikes, worn]
	print("GOCCHA_PUT_DOWN_RECOVERY_TEST_OK")
	return ""


## Opens the body and presses 取る for `piece` in its window.
func _take_off(body: int, piece: int) -> String:
	var failure := await _open_body(body)
	return failure if failure != "" else await _choose(piece, LootPanel.LABELS[LootRows.TAKE])


## Opens the folio, right-clicks the piece, presses 足元に置く and closes the folio again.
func _put_down(id: int) -> String:
	await _toggle_folio()
	var folio: Control = drive.view.inventory
	var piece: Control = folio.find_child("Item%d" % id, true, false)
	if piece == null or not folio.book.visible:
		return "piece %d is not in the open folio" % id
	drive.click(MOUSE_BUTTON_RIGHT, piece.get_global_rect().get_center())
	await _settle()
	var entries: Array = folio.menu.find_children("*", "Button", true, false).filter(func(button: Button) -> bool:
		return button.is_visible_in_tree() and button.text.begins_with(PUT_DOWN))
	if entries.size() != 1:
		return "%d entries put %d down" % [entries.size(), id]
	var asked: int = drive.view.port.issued.size()
	drive.click(MOUSE_BUTTON_LEFT, entries[0].get_global_rect().get_center())
	await _settle()
	var sent: Array = drive.view.port.issued.slice(asked)
	if sent.size() != 1 or sent[0][1][0] != id or sent[0][1][1] != BagContract.DROP or sent[0][2] != "":
		return "putting %d down sent %s" % [id, sent]
	await _toggle_folio()
	return ""


func _toggle_folio() -> void:
	drive.tap(KEY_TAB)
	await _settle()


## `id` lies at `here`, and nowhere else.
func _lies(id: int, here: Vector2i) -> String:
	var lying: Array = drive.view.port.objects.items.filter(func(item: Dictionary) -> bool: return item.observed_id == id)
	if _row(id).is_empty() and _places(id) == 1 and lying.size() == 1 and Vector2i(lying[0].position) == here:
		return ""
	return "%d is carried as %s and lies as %s, not at %s" % [id, _row(id), lying, here]


## The armour is carried and nowhere else, the spear lies at `here` and nowhere else.
func _armour_for_spear(armour: int, spear: int, here: Vector2i) -> String:
	if _row(armour).is_empty() or _places(armour) != 1:
		return "the armour is carried as %s and is in %d places" % [_row(armour), _places(armour)]
	return _lies(spear, here)
