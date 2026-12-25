extends "loot_journey.gd"
## The whole kit carried into the fight leaves no room for the armour a beetle wore: the window's menu and
## R are both refused for its weight, the window stays open and says so, and the body keeps the
## armour. Kept with F5 and brought back with F9, the body is as full and refuses the same.

const HeavyCache := preload("res://explore/tests/heavy_cache.gd")


func _cases() -> Array:
	return [_too_heavy]


func _too_heavy() -> String:
	# The whole kit with a golden sword in it, not yet known: its weight leaves no room.
	var failure := CladBeetle.put(dir.get_current_dir())
	if failure == "":
		failure = HeavyCache.put(dir.get_current_dir())
	if failure != "":
		return failure
	await _open("heavy")
	_listen()
	failure = await _take(["鉄製の剣", "薬草軟膏"])
	if failure != "":
		return failure
	failure = drive.gather()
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
	var offer: Dictionary = port.query_loot(body)
	if offer.reason != "" or offer.items.size() != 1:
		return "not one armour on the body: %s" % [offer]
	var armour: int = offer.items[0].observed_id
	# The bridge itself says why nothing left on the body fits, and which verbs the piece has.
	if offer.get("take_all_blocked") != "too_heavy" or not offer.items[0].get("actions", []).has(LootRows.TAKE):
		return "the body does not say it is too heavy to take: %s" % [offer]
	failure = await _click_body(body)
	if failure != "":
		return failure
	if not _loot().visible:
		return "the body's window did not open: %s" % [port.issued.slice(-4)]
	var refused: String = PickupHud.REASONS.too_heavy
	var bag: Dictionary = port.objects.bag.duplicate(true)
	var view: Dictionary = drive.view.camera.state()
	var slots := range(10).map(_shows)
	for turn in 2:
		var asked: int = port.issued.size()
		for label: String in [LootPanel.LABELS[LootRows.TAKE], LootPanel.LABELS[LootRows.TAKE_EQUIP]]:
			failure = await _choose(armour, label)
			if failure != "":
				return failure
			if not _loot().visible or _loot()._foot.text != refused:
				return "%s: the window %s says %s" % [label, _loot().visible, _loot()._foot.text]
		drive.tap(KEY_R)
		await _settle()
		if not _loot().visible or _loot()._foot.text != refused:
			return "R: the window %s says %s" % [_loot().visible, _loot()._foot.text]
		var sent := _sent_loot(asked)
		if sent != [[LootRows.TAKE, "too_heavy"], [LootRows.TAKE_EQUIP, "too_heavy"], [LootRows.TAKE_ALL, "too_heavy"]]:
			return "turn %d sent %s" % [turn, sent]
		if port.objects.bag != bag or port.query_loot(body) != offer or _places(armour) != 1 \
				or drive.view.camera.state() != view or range(10).map(_shows) != slots:
			return "turn %d changed the bag, the body or the camera: %s" % [turn, port.query_loot(body)]
		if turn == 1:
			break
		# Kept with the window open, and brought back as full.
		failure = _save()
		if failure != "":
			return failure
		var kept := _moment()
		failure = await _load_from(current_scene.get_node("JourneySave").path)
		if failure != "":
			return failure
		port = drive.view.port
		if _moment() != kept or _loot().visible:
			return "the record came back as %s\ninstead of %s" % [_moment(), kept]
		failure = await _click_body(body)
		if failure != "":
			return failure
		if not _loot().visible:
			return "the kept body did not open"
		bag = port.objects.bag.duplicate(true)
		offer = port.query_loot(body)
		view = drive.view.camera.state()
		slots = range(10).map(_shows)
	print("GOCCHA_LOOT_REFUSED_TEST_OK")
	return ""
