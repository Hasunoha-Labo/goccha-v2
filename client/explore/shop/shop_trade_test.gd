extends "shop_stage.gd"
## What the traveller does in the shop's window, in the game's own village and on the world's own
## prices, by the mouse alone: out of the folio's pages onto the shelf and back. The shop is given
## less money than the game gives it, so that its money runs out within the goods of the start.
## All the money there is stays the same through every trade.

const SHOP_MONEY := 250


func _cases() -> Array:
	return [_a_morning_at_the_shop]


func _a_morning_at_the_shop() -> String:
	var failure := Edited.put(dir.get_current_dir().path_join("content"), {"trade/shop": ['"money": 3000', '"money": %d' % SHOP_MONEY]})
	if failure != "":
		return failure
	await _open("shop")
	failure = await _begin_trade()
	for part: Callable in [_drags_both_ways, _an_unidentified_piece, _a_stack, _what_is_worn, _paid_in_goods]:
		if failure == "":
			failure = await part.call()
			if failure == "" and _all_money() != SHOP_MONEY:
				failure = "%d of %d is left" % [_all_money(), SHOP_MONEY]
			if failure != "":
				failure = "%s: %s; %s" % [part.get_method(), failure, _counter()]
	return failure


func _all_money() -> int:
	return drive.view.visit.view.money + drive.view.visit.view.shop_money


func _bag_ids() -> Array:
	return drive.view.port.objects.bag.items.map(func(row: Dictionary) -> int: return row.observed_id)


func _shelf_ids() -> Array:
	return drive.view.visit.view.shop.map(func(row: Dictionary) -> int: return row.observed_id)


func _sent() -> Array:
	return drive.view.port.issued.filter(func(entry: Array) -> bool:
		return entry[0] in ["trade_action", "exchange_action", "bag_action"])


## Out of the bag onto the shelf, sold; back onto the bag cell it is let go over, bought back for
## what the shop asks. Let go where it does not fit or outside the bag, nothing changes hands.
func _drags_both_ways() -> String:
	var sword := _in_bag("鉄製の剣")
	var sent := _sent().size()
	var lit := []
	await _drag(_bag_at(sword), drive.view.shop.window.get_global_rect().get_center(),
			func() -> void: lit.append(drive.view.shop.window.self_modulate))
	if lit != [drive.view.shop.RECEIVING] or drive.view.shop.window.self_modulate != Color.WHITE:
		return "held over the shop, its window is %s, and then %s" % [lit, drive.view.shop.window.self_modulate]
	if _sent().size() != sent + 1 or sword in _bag_ids() or not sword in _shelf_ids() or not drive.view.shop._hits.get_node("Loot%d" % sword).has_node("Sold"):
		return "dragged onto the shelf: %s" % [_sent().slice(sent)]
	var got: int = drive.view.port.money
	# The world refuses what the purse cannot pay.
	await _drag(_shelf_at(sword), _cell_at(Vector2i(7, 1)))
	if _sent()[-1] != ["trade_action", [drive.view.visit.partner, sword, "buy"], "insufficient_money"] or sword in _bag_ids() \
			or _counter()[0] != "鉄製の剣" or not _line().begins_with("所持金が足りない"):
		return "bought back with %d: %s" % [got, _sent().slice(sent)]
	await _press_at(_bag_at(_in_bag("未鑑定の剣")))
	await _press_at(_button_at(drive.view.shop._do))
	var salve := _on_shelf("薬草軟膏")
	sent = _sent().size()
	await _drag(_shelf_at(salve), Vector2(700, 640))
	if _sent().size() != sent:
		return "let go over the world, it sent %s" % [_sent().slice(sent)]
	var whetstone := _on_shelf("砥石")
	# On another piece the world refuses it, as over a body, though there is room elsewhere.
	var purse: int = drive.view.port.money
	await _drag(_shelf_at(whetstone), _bag_at(_in_bag("鉄製の鱗鎧")))
	if _sent().size() != sent + 1 or _sent()[-1][2] != "no_space" or drive.view.port.money != purse \
			or not whetstone in _shelf_ids() or _line() != "鞄に空きがない":
		return "let go on another piece: %s, '%s'" % [_sent().slice(sent), _line()]
	var cells := []
	var free := _free(Vector2i.ONE)
	await _drag(_shelf_at(whetstone), _cell_at(free), func() -> void: cells.append(drive.view.inventory.carried_cell()))
	if cells != [free]:
		return "held over the bag, it is shown at %s" % [cells]
	if whetstone in _shelf_ids() or drive.view.port.money >= purse or not drive.view.port.objects.bag.items.any(
			func(row: Dictionary) -> bool: return row.name == "砥石" and Vector2i(row.x, row.y) == free):
		return "dragged into the bag: %s" % [_sent().slice(sent)]
	return ""


## One price on either side, the one the world shows; no word or picture tells what it is.
func _an_unidentified_piece() -> String:
	var id := _on_shelf("未鑑定の剣")
	await _press_at(_shelf_at(id))
	if id == 0 or _counter().slice(0, 2) != ["未鑑定の剣", "120"] or _counter()[3] != "買う":
		return "on the shelf"
	# Into the very cells it is let go over: the middle of the piece is in the hand.
	var free := _free(Vector2i(1, 3))
	await _drag(_shelf_at(id), _cell_at(free + Vector2i(0, 1)))
	if _in_bag("未鑑定の剣") != id or Vector2i(_row(id).x, _row(id).y) != free:
		return "not bought back to %s: %s, %s" % [free, _sent().slice(-2), _row(id)]
	await _press_at(_bag_at(id))
	return "" if _counter() == ["未鑑定の剣", "60", "", "売る"] else "in the bag"


## One piece at a time, and the rest stays chosen until the last is gone; then nothing is.
func _a_stack() -> String:
	var name := "携帯食"
	await _press_at(_bag_at(_in_bag(name)))
	var count: int = _row(_in_bag(name)).count
	if count < 2 or _counter()[0] != "%s ×%d" % [name, count]:
		return "no stack of %d" % count
	for left in range(count - 1, -1, -1):
		await _press_at(_button_at(drive.view.shop._do))
		var rest := _in_bag(name)
		if (0 if rest == 0 else int(_row(rest).count)) != left or drive.view.shop._selling_id != rest:
			return "%d should be left, chosen is %d" % [left, drive.view.shop._selling_id]
	# The button is gone, so a hand that goes on pressing sells nothing else.
	var sent := _sent().size()
	await _press_at(_button_at(drive.view.shop._do))
	return "" if _sent().size() == sent else "one press too many sold %s" % [_sent().slice(sent)]


func _what_is_worn() -> String:
	var sword := _in_bag("未鑑定の剣")
	drive.view.inventory._send(sword, BagContract.EQUIP)
	await _steps(3)
	drive.view.shop._offer_sale(sword)
	await _steps(2)
	var said := [_line(), drive.view.shop._do.disabled]
	drive.view.inventory._send(sword, BagContract.UNEQUIP)
	await _steps(3)
	return "" if said == ["身に着けている品は、外してから売る", true] else "%s" % [said]


## Dearer than all the shop's money: goods for the rest. Every piece chosen is in the bag after
## it, the piece sold is on the shelf, and each side's money moved by the difference.
func _paid_in_goods() -> String:
	var port: RefCounted = drive.view.port
	var armor := _in_bag("鉄製の鱗鎧")
	# Let go over the shelf it goes on to the choice of goods, as the button does. Nothing changes
	# hands on the way in, while a piece is chosen, or on the way out.
	var sent := _sent().size()
	var held := _holdings()
	await _drag(_bag_at(armor), drive.view.shop.window.get_global_rect().get_center())
	if not drive.view.shop._bartering or not drive.view.shop._goods.is_empty() or _counter()[0] != "鉄製の鱗鎧" \
			or _counter()[3] != "交換する" or not drive.view.shop._do.disabled:
		return "dragged where the shop cannot pay, it does not go on to the goods"
	await _press_at(_shelf_at(_on_shelf("鑑定の巻物")))
	if drive.view.shop._goods.size() != 1:
		return "chosen after the drag: %s" % [drive.view.shop._goods]
	await _press_at(_button_at(drive.view.shop._cancel))
	if _sent().size() != sent or _holdings() != held:
		return "dragged and given up: %s" % [_sent().slice(sent)]
	if drive.view.shop._bartering or not drive.view.shop._goods.is_empty() or drive.view.shop._selling_id != armor \
			or _counter()[3] != "品で受け取る":
		return "given up, it still chooses %s" % [drive.view.shop._goods]
	await _press_at(_button_at(drive.view.shop._do))
	# Another piece, one the shop can pay for, is a sale of its own: it ends the choice.
	var stone := _in_bag("石材")
	await _press_at(_shelf_at(_on_shelf("鑑定の巻物")))
	var purse_before: int = port.money
	await _drag(_bag_at(stone), drive.view.shop.window.get_global_rect().get_center())
	if _sent().size() != sent + 1 or _sent()[-1] != ["trade_action", [drive.view.visit.partner, stone, "sell"], ""] \
			or drive.view.shop._bartering or not drive.view.shop._goods.is_empty() or port.money <= purse_before:
		return "another piece amid the choice: %s, still choosing %s" % [_sent().slice(sent), drive.view.shop._goods]
	sent = _sent().size()
	await _press_at(_bag_at(armor))
	await _press_at(_button_at(drive.view.shop._do))
	if not drive.view.shop._bartering or not drive.view.shop._goods.is_empty():
		return "the choice begins anew with %s" % [drive.view.shop._goods]
	var pieces := _pieces()
	var purse: int = port.money
	var chosen: Array[int] = []
	var worth := 0
	for row: Dictionary in drive.view.visit.view.shop.duplicate():
		if drive.view.shop._do.disabled and row.slot == "":
			chosen.append(row.observed_id)
			worth += row.price_money
			await _press_at(_shelf_at(row.observed_id))
			if not _line().begins_with("%d点を選択" % chosen.size()):
				return "after %s" % [chosen]
	# The piece itself, dragged while its goods are chosen, changes nothing.
	await _drag(_bag_at(armor), drive.view.shop.window.get_global_rect().get_center())
	if _sent().size() != sent or drive.view.shop._goods != chosen:
		return "dragged amid the choice: %s, chosen %s" % [_sent().slice(sent), drive.view.shop._goods]
	if chosen.size() < 2 or drive.view.shop._do.disabled:
		return "no choice of %s will do" % [chosen]
	await _press_at(_button_at(drive.view.shop._do))
	var gained := _pieces() - pieces
	if port.issued[-1] != ["exchange_action", [drive.view.visit.partner, armor, PackedInt64Array(chosen)], ""]:
		return "sent %s" % [port.issued[-1]]
	if armor in _bag_ids() or not armor in _shelf_ids() or chosen.any(func(id: int) -> bool: return id in _shelf_ids()):
		return "the shelf holds %s" % [_shelf_ids()]
	if gained != chosen.size() - 1 or port.money != purse + 240 - worth:
		return "%d pieces came for one, and %d became %d" % [gained, purse, port.money]
	return ""


## Every row on either side, with its cell, and both sides' money.
func _holdings() -> Array:
	var view: Dictionary = drive.view.visit.view
	return [drive.view.port.objects.bag.items.duplicate(true), view.shop.duplicate(true), view.money, view.shop_money]


func _pieces() -> int:
	return drive.view.port.objects.bag.items.reduce(func(sum: int, row: Dictionary) -> int: return sum + row.count, 0)
