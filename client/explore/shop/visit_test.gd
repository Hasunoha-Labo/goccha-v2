extends "shop_stage.gd"
## To the shopkeeper in the game as it starts, by the mouse alone: a click on them as they come
## into sight goes with them to the store and begins the trade there, with nothing sold or bought by
## the way. A piece is sold in the window, and what it brought shows in the status panel. The other
## ways to trade are in shop_trade_test.gd, and what else ends a trade in visit_ends_test.gd.


func _cases() -> Array:
	return [_to_the_shop_and_away]


func _to_the_shop_and_away() -> String:
	await _open("visit")
	var port: RefCounted = drive.view.port
	var panel: Control = drive.view.status_panel
	if port.money != 0 or not panel.money_pill.visible or panel.money_line.text() != "0":
		return "the journey begins with %s, shown as '%s'" % [port.money, panel.money_line.text()]
	var failure := await _begin_trade()
	if failure != "":
		return failure
	var visit: RefCounted = drive.view.visit
	if visit.partner != _keeper() or _person(visit.partner).velocity != Vector2.ZERO or port.snapshot.player.destination != null:
		return "the walk ended in no trade: %s" % [port.issued.slice(-5)]
	if port.issued.any(func(entry: Array) -> bool: return entry[0] == "trade_action"):
		return "the walk traded by itself"
	var shop: int = visit.view.shop_money
	var rows: Array = visit.view.bag.filter(func(row: Dictionary) -> bool: return row.refusal == "")
	if rows.is_empty():
		return "nothing to sell: %s" % [visit.view.bag]
	await _press_at(_bag_at(rows[0].observed_id))
	await _press_at(_button_at(drive.view.shop._do))
	var paid: int = rows[0].price_money
	if port.money != paid or panel.money_line.text() != str(paid) or visit.view.shop_money != shop - paid \
			or visit.view.money != paid or drive.view.shop._purse.text() != str(paid):
		return "sold for %d: the purse %s, shown '%s', the trade says %s and %s" % [paid, port.money,
				panel.money_line.text(), visit.view.money, visit.view.shop_money]
	# The world ends it, whatever moved the traveller away, and the window says so and goes.
	port.move_to(port.player_point() + Vector3(4, 0, 0))
	for i in 600:
		drive.frame(TICK)
		if not visit.active():
			break
	var apart: Vector3 = port.point(_person(_keeper()).position, 0) - port.player_point()
	if visit.active() or Vector2(apart.x, apart.z).length() <= 1.5 or not visit.view.is_empty():
		return "%.2f away the trade is %s" % [Vector2(apart.x, apart.z).length(), visit.active()]
	if drive.view.shop.visible or drive.view.pickup.is_bag_open() or not drive.view._status.text.contains("離れた"):
		return "the window %s, the bag %s, told '%s'" % [drive.view.shop.visible, drive.view.pickup.is_bag_open(), drive.view._status.text]
	return ""
