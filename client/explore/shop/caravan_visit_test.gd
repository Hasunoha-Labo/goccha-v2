extends "shop_stage.gd"
## The caravan comes at six in the morning while the traveller stands at the counter with the
## shop's window open and goods chosen for an exchange. The shelf and the shop's money change under
## the window, a chosen piece that is gone is chosen no more, and nobody is told anything.

const JourneyStart := preload("res://explore/tests/journey_start.gd")
const SHOP_MONEY := 250


func _cases() -> Array:
	return [_it_comes_while_a_choice_is_open]


func _it_comes_while_a_choice_is_open() -> String:
	var failure := Edited.put(dir.get_current_dir().path_join("content"), {
		"trade/shop": ['"money": 3000', '"money": %d' % SHOP_MONEY],
		# Six seconds of play in place of eighteen minutes.
		"trade/caravan": ['"least_stay_minutes": 180', '"least_stay_minutes": 1'],
	})
	if failure != "":
		return failure
	JourneyStart.at(dir, 5, 50)
	await _open("caravan")
	failure = await _begin_trade()
	if failure != "":
		return failure
	var unknown := _in_bag("未鑑定の剣")
	await _press_at(_bag_at(unknown))
	await _press_at(_button_at(drive.view.shop._do))
	var salve := _on_shelf("薬草軟膏")
	var salve_money := _price(salve)
	await _press_at(_shelf_at(salve))
	await _press_at(_button_at(drive.view.shop._do))
	if _price(unknown) != 120 or salve in _shelf() or _count("薬草軟膏") != 2:
		return "before the visit the shelf holds %s" % [_names()]
	var armor := _in_bag("鉄製の鱗鎧")
	await _press_at(_bag_at(armor))
	await _press_at(_button_at(drive.view.shop._do))
	var scroll := _on_shelf("鑑定の巻物")
	for id: int in [unknown, scroll]:
		await _press_at(_shelf_at(id))
	if drive.view.shop._goods != [unknown, scroll]:
		return "chosen are %s" % [drive.view.shop._goods]

	var port: RefCounted = drive.view.port
	var before := [port.money, _shop_money(), _bag(), port.issued.size()]
	var shown := _names()
	for i in 4000:
		if port.snapshot.clock.hour == 6:
			break
		if _names() != shown or _shop_money() != before[1]:
			return "it came before six, at %s" % [port.snapshot.clock]
		# The window does nothing between two frames of waiting.
		drive.frame(TICK)
		if i % 64 == 0:
			await process_frame
	await _steps(3)
	if port.snapshot.clock.hour != 6 or port.snapshot.clock.minute != 0 or not drive.view.shop.visible:
		return "at %s the window is %s" % [port.snapshot.clock, drive.view.shop.visible]
	if unknown in _shelf() or not scroll in _shelf() or _count("薬草軟膏") != 3:
		return "after the visit the shelf holds %s" % [_names()]
	# 60 % of what the shop asked for the sword, less half of what it asks for a salve.
	var gain := 120 * 6 / 10 - salve_money / 2
	if [port.money, _shop_money() - gain, _bag(), port.issued.size()] != before:
		return "from %s to %s" % [before, [port.money, _shop_money(), _bag(), port.issued.size()]]
	if drive.view.shop._goods != [scroll] or drive.view.shop._selling_id != armor or not drive.view.shop._bartering:
		return "still chosen are %s for %d" % [drive.view.shop._goods, drive.view.shop._selling_id]
	if drive.view.shop._hits.has_node("Loot%d" % unknown):
		return "the sword that is gone can still be pointed at"
	# The shop can pay the rest now, and the exchange is what the counter says.
	var terms: Dictionary = port.query_exchange(drive.view.visit.partner, armor, PackedInt64Array([scroll]))
	if drive.view.shop._do.disabled != (terms.reason != ""):
		return "the button is %s for %s" % [drive.view.shop._do.disabled, terms]
	return ""


func _price(id: int) -> int:
	for row: Dictionary in drive.view.visit.view.shop:
		if row.observed_id == id:
			return row.price_money
	return -1


func _shelf() -> Array:
	return drive.view.visit.view.shop.map(func(row: Dictionary) -> int: return row.observed_id)


func _names() -> Array:
	return drive.view.visit.view.shop.map(func(row: Dictionary) -> String: return row.name)


func _count(name: String) -> int:
	return _names().count(name)


func _shop_money() -> int:
	return drive.view.visit.view.shop_money


func _bag() -> Array:
	return drive.view.port.objects.bag.items.duplicate(true)
