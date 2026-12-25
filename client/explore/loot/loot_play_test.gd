extends "loot_journey.gd"
## The body of a beetle that wore an armour, worked by the player alone, beside the records that keep it: opened by a click
## on the body, read by the window's card without anything appraisal would tell, taken and worn by
## the window's menu, taken whole by R. A record kept before and one after the taking each come
## back as they were, with the salve slot still waiting at ×0 and the camera where it stood, and the
## armour is only ever in one place.


func _cases() -> Array:
	return [_through_the_window]


func _through_the_window() -> String:
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure != "":
		return failure
	await _open("play")
	_listen()
	failure = await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	var fell: Array = await _fell()
	if fell[1] != "":
		return fell[1]
	var body: int = fell[0]
	var port: RefCounted = drive.view.port
	var offer: Dictionary = port.query_loot(body)
	if offer.reason != "" or offer.items.size() != 1 or offer.items[0].identified:
		return "not one armour nobody knows on the body: %s" % [offer]
	var armour: int = offer.items[0].observed_id
	# Opened by clicking the body itself.
	failure = await _click_body(body)
	if failure != "":
		return failure
	if not _loot().visible:
		return "the body's window did not open: %s" % [port.issued.slice(-4)]
	var row: Variant = _loot().loot.row(armour)
	if row == null or row.identified or not row.gear.is_empty() or row.refill_key != "":
		return "the window reads more than the body shows: %s" % [offer.items[0]]
	# Its menu offers taking and wearing, not using; its card says nothing appraisal would.
	var view: Dictionary = drive.view.camera.state()
	failure = await _choose(armour, "情報を見る")
	if failure != "":
		return failure
	# A card shows after the same short wait as when the pointer rests.
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	await _settle()
	var card := _card_text()
	print("card of the unknown armour: ", card.replace("\n", " / "))
	if card == "" or ["厚さ", "硬さ", "耐久", "勢い", "比較"].any(func(word: String) -> bool: return card.contains(word)):
		return "the card tells too much or nothing: %s" % card
	_motion(drive.view.status_panel.hp_bar.get_global_rect().get_center())
	await _settle()
	OS.delay_msec(drive.view.inspection.STAT_DELAY_MS + 10)
	await _settle()
	if not _loot().card.visible or drive.view.inspection.visible:
		return "over HP the body's pinned card must stand alone"
	# Stay over HP while Esc puts away the pinned card.
	drive.tap(KEY_ESCAPE)
	await _settle()
	if not _loot().visible or _loot().card.visible:
		return "Esc did not just put the card away"
	OS.delay_msec(drive.view.inspection.STAT_DELAY_MS + 10)
	await _settle()
	if not drive.view.inspection.visible or drive.view.inspection.source() != drive.view.status_panel.hp_bar:
		return "HP did not resume under the pointer after Esc"
	_motion(_loot().find_child("Loot%d" % armour, true, false).get_global_rect().get_center())
	drive.click(MOUSE_BUTTON_RIGHT, _loot().find_child("Loot%d" % armour, true, false).get_global_rect().get_center())
	await process_frame
	var offered := _offered()
	drive.tap(KEY_ESCAPE)
	await _settle()
	if offered != [LootPanel.LABELS[LootRows.TAKE], LootPanel.LABELS[LootRows.TAKE_EQUIP], "情報を見る"]:
		return "the menu offers %s" % [offered]
	if not _sent_loot().is_empty() or drive.view.camera.state() != view:
		return "looking sent %s or turned the camera" % [_sent_loot()]
	# The moment beside the full body, kept with the window open.
	var slot := current_scene.get_node("JourneySave")
	var full: String = slot.path
	failure = _save()
	if failure != "":
		return failure
	var before := _moment()
	if _places(armour) != 1:
		return "the armour is in %d places before taking" % _places(armour)
	# Taken and worn by the window's menu: the last piece closes the window with a word outside.
	failure = await _choose(armour, LootPanel.LABELS[LootRows.TAKE_EQUIP])
	if failure != "":
		return failure
	if _loot().visible or said.is_empty() or not said.back().ends_with("を拾って装備した"):
		return "after wearing, the window %s and said %s" % [_loot().visible, said]
	if _sent_loot() != [[LootRows.TAKE_EQUIP, ""]] or _row(armour).is_empty() or not _row(armour).equipped:
		return "wearing sent %s, carried %s" % [_sent_loot(), _row(armour)]
	if _places(armour) != 1 or _bound()[1] != 0 or _shows(1) != ["×0", true] or drive.view.camera.state() != view:
		return "after wearing: %d places, %s, %s" % [_places(armour), _shows(1), _bound()]
	failure = await _idle(1)
	if failure != "":
		return failure
	var emptied := full + ".taken"
	slot.path = emptied
	failure = _save()
	if failure != "":
		return failure
	var taken := _moment()
	# Each record comes back as it was kept; the body is worked again in each.
	for turn: Array in [[full, before, "all"], [emptied, taken, "empty"], [full, before, "take"]]:
		failure = await _load_from(turn[0])
		if failure != "":
			return failure
		port = drive.view.port
		if _moment() != turn[1] or _places(armour) != 1:
			return "%s came back with %s\ninstead of %s" % [turn[0].get_file(), _moment(), turn[1]]
		if _shows(1) != ["×0", true]:
			return "%s: slot 2 shows %s" % [turn[0].get_file(), _shows(1)]
		failure = await _idle(1)
		if failure != "":
			return failure
		var asked: int = port.issued.size()
		failure = await _click_body(body)
		if failure != "":
			return failure
		match turn[2]:
			"empty":
				if _loot().visible or not said.back().ends_with("空っぽだ。") or not _sent_loot(asked).is_empty():
					return "the emptied body opened %s, said %s, sent %s" % [_loot().visible, said, _sent_loot(asked)]
				continue
			"all":
				if not _loot().visible:
					return "the full body did not open again"
				drive.tap(KEY_R)
				await _settle()
				if _sent_loot(asked) != [[LootRows.TAKE_ALL, ""]] or said.back() != "品をすべて拾った":
					return "R sent %s and said %s" % [_sent_loot(asked), said]
			"take":
				if not _loot().visible:
					return "the full body did not open the second time"
				failure = await _choose(armour, LootPanel.LABELS[LootRows.TAKE])
				if failure != "":
					return failure
				if _sent_loot(asked) != [[LootRows.TAKE, ""]] or not said.back().ends_with("を拾った"):
					return "taking sent %s and said %s" % [_sent_loot(asked), said]
		if _loot().visible or _row(armour).is_empty() or _row(armour).equipped or _places(armour) != 1:
			return "%s: the window %s, carried %s, %d places" % [turn[2], _loot().visible, _row(armour), _places(armour)]
		if _shows(1) != ["×0", true] or _bound()[1] != 0:
			return "%s: slot 2 shows %s" % [turn[2], _shows(1)]
		if port.query_loot(body).items.size() != 0:
			return "%s left %s on the body" % [turn[2], port.query_loot(body)]
	print("GOCCHA_LOOT_PLAY_TEST_OK")
	return await _idle(1)
