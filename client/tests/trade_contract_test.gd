extends SceneTree
## Buying and selling through the real bridge, in the game as it starts: walk to the shopkeeper,
## read what is for sale, sell, buy back, exchange for goods, save and resume. The bridge is asked
## itself; its window is explore/shop/shop_panel.gd. Handles and actions are exact types, as in corpse_loot_contract_test.

const WorldPort := preload("res://explore/world_port.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const ROW := ["actions", "appearance", "count", "description", "equipped", "height", "identified", "name",
	"observed_id", "refusal", "rotated", "slot", "weight_g", "width", "x", "y"]
## What an exchange without a price to tell answers.
const UNPRICED := {"reason": "unavailable", "price_money": 0, "goods_money": 0, "short_money": 0}
const REFUSED := {"reason": "unavailable", "money": 0, "shop_money": 0, "shop": [], "bag": []}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failed := 0
	for check: Callable in [_vocabulary, _purses, _exact, _trades, _exchanges, _exchanges_with_a_poor_shop,
			_unknown_materials_change_no_byte]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			failed += 1
	await process_frame
	if failed > 0:
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _vocabulary() -> String:
	var expected := {
		"actions": ["buy", "sell"],
		"refusals": ["fallen", "unavailable", "out_of_reach", "equipped", "not_traded",
			"insufficient_money", "shop_cannot_pay", "goods_needed", "no_space", "too_heavy"],
	}
	var actual: Dictionary = GocchaExplore.trade_vocabulary()
	if actual.size() != expected.size():
		return "unexpected vocabulary %s" % [actual]
	for key: String in expected:
		if Array(actual[key]) != expected[key]:
			return "%s: %s" % [key, actual[key]]
	return ""


func _purses() -> String:
	var begun: Variant = WorldPort.new()._world.money()
	if typeof(begun) != TYPE_INT or begun != 0:
		return "a new journey begins with %s" % [begun]
	var other: Variant = GocchaExplore.frontier(1).money()
	return "" if other == null else "money without a purse: %s" % [other]


## Everything at the departure that fits, carried to the shopkeeper at the store.
func _customer() -> WorldPort:
	var port := WorldPort.new()
	port.observe()
	for item: Dictionary in port.objects.items:
		port.pick_up(item.observed_id)
	var there := Vector2i.ZERO
	for i in 2000:
		port.advance(GocchaExplore.TICK_USEC / 1000000.0)
		port.observe()
		for person: Dictionary in port.objects.residents:
			if port._world.query_trade(person.observed_id).reason == "" and person.velocity == Vector2.ZERO:
				port.stop()
				port.observe()
				return port
			if person.visible and person.get("calling", "") == "shopkeeper" and person.position != there:
				there = person.position
				port.move_to(port.point(there, 0))
	return null


func _keeper_id(port: WorldPort) -> int:
	for person: Dictionary in port.objects.residents:
		if person.get("calling", "") == "shopkeeper":
			return person.observed_id
	return 0


func _held(rows: Array, id: int) -> Dictionary:
	for row: Dictionary in rows:
		if row.observed_id == id:
			return row
	return {}


func _exact() -> String:
	var port := _customer()
	if port == null:
		return "no trade at the store"
	var world: Object = port._world
	var keeper: int = _keeper_id(port)
	var view: Dictionary = world.query_trade(keeper)
	var rows := _sellable(view)
	if rows.is_empty():
		return "nothing to sell: %s" % [view.bag]
	var item: int = rows[0].observed_id
	var before := [world.object_snapshot(), world.money(), view]
	for bad: Variant in _not_handles(keeper) + [0, -1, item, 1 << 40]:
		if world.query_trade(bad) != REFUSED or world.trade_action(bad, item, "sell", -1, -1) != "unavailable":
			return "%s stood for the shopkeeper" % [bad]
	for bad: Variant in _not_handles(item) + [0, -1, keeper, 1 << 40]:
		if world.trade_action(keeper, bad, "sell", -1, -1) != "unavailable":
			return "%s stood for the piece" % [bad]
	for bad: Variant in [&"sell", "Sell", "", null, 1, "give"]:
		if world.trade_action(keeper, item, bad, -1, -1) != "unavailable":
			return "%s stood for an action" % [bad]
	for bad: Array in [["sell", 0, 0], ["buy", 0, -1], ["buy", 256, 0], ["buy", 0.0, 0], ["buy", null, null]]:
		if world.trade_action(keeper, view.shop[0].observed_id if bad[0] == "buy" else item, bad[0], bad[1], bad[2]) != "unavailable":
			return "%s stood for a cell" % [bad]
	var shelf: int = view.shop[0].observed_id
	var goods := PackedInt64Array([shelf])
	for bad: Variant in [[shelf], [float(shelf)], PackedInt32Array([shelf]), PackedFloat64Array([shelf]), [], null, shelf,
			PackedInt64Array([shelf, shelf]), PackedInt64Array([item]), PackedInt64Array([0]), PackedInt64Array([-1]),
			PackedInt64Array([1 << 40])]:
		if world.query_exchange(keeper, item, bad) != UNPRICED or world.exchange_action(keeper, item, bad) != "unavailable":
			return "%s stood for goods" % [bad]
	for bad: Variant in _not_handles(keeper) + [0, -1, item]:
		if world.query_exchange(bad, item, goods) != UNPRICED or world.exchange_action(bad, item, goods) != "unavailable":
			return "%s stood for the shopkeeper of an exchange" % [bad]
	for bad: Variant in _not_handles(item) + [0, -1, keeper, shelf]:
		if world.query_exchange(keeper, bad, goods) != UNPRICED or world.exchange_action(keeper, bad, goods) != "unavailable":
			return "%s stood for the piece of an exchange" % [bad]
	if [world.object_snapshot(), world.money(), world.query_trade(keeper)] != before:
		return "a refused order changed something"
	return ""


func _not_handles(id: int) -> Array:
	return [float(id), float(id) + 0.4, true, null, str(id), StringName(str(id)), Vector2i(id, 0), [id]]


## What the shop would take now, the cheapest first, whatever is carried and whatever it is worth.
func _sellable(view: Dictionary) -> Array:
	var rows: Array = view.bag.filter(func(row: Dictionary) -> bool: return row.refusal == "")
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.price_money < b.price_money)
	return rows


func _trades() -> String:
	var port := _customer()
	if port == null:
		return "no trade at the store"
	var world: Object = port._world
	var keeper: int = _keeper_id(port)
	var view: Dictionary = world.query_trade(keeper)
	if view.size() != 5 or view.reason != "" or view.money != 0 or view.shop.is_empty():
		return "the shop shows %s" % [view]
	for row: Dictionary in view.shop + view.bag:
		var keys := row.keys().filter(func(key: String) -> bool:
			return key not in ["gear_stats", "durability", "material", "refill_key", "price_money"])
		keys.sort()
		if keys != ROW or typeof(row.get("price_money", 0)) != TYPE_INT or not row.actions.is_empty():
			return "a row reads %s" % [row]
		if row.has("material") != (row.identified and row.slot != ""):
			return "a row names its material amiss: %s" % [row]
	# A piece of its own row: a supply would join the shop's.
	var pieces := _sellable(view).filter(func(row: Dictionary) -> bool: return not row.has("refill_key"))
	if pieces.size() < 2:
		return "too little to sell: %s" % [view.bag]
	var piece: Dictionary = pieces[0]
	var id: int = piece.observed_id
	var paid: int = piece.price_money
	var both: int = view.shop_money
	if paid <= 0 or world.trade_action(keeper, id, "sell", -1, -1) != "" or world.money() != paid:
		return "sold for %s: %s" % [world.money(), piece]
	port.observe()
	if not _held(port.objects.bag.items, id).is_empty():
		return "it is still in the bag"
	view = world.query_trade(keeper)
	if [view.money, view.shop_money] != [paid, both - paid] or both <= paid:
		return "of %s the shop and the traveller have %s and %s" % [both, view.shop_money, view.money]
	var shelf := _held(view.shop, id)
	if shelf.is_empty() or shelf.name != piece.name or shelf.price_money <= paid \
			or shelf.refusal != "insufficient_money" \
			or world.trade_action(keeper, id, "buy", -1, -1) != "insufficient_money" or world.money() != paid:
		return "in the shop: %s" % [shelf]
	var dir := DirAccess.create_temp("trade")
	var path := dir.get_current_dir().path_join("journey")
	if port.save_journey(path) != "":
		return "not saved"
	var resumed := WorldPort.resume_journey(path)
	if resumed.has("error") or resumed.world.money() != paid or resumed.world.query_trade(keeper) != view:
		return "resumed: %s" % [resumed]
	world = resumed.world
	while world.money() < shelf.price_money:
		var more := _sellable(world.query_trade(keeper))
		if more.is_empty() or world.trade_action(keeper, more[-1].observed_id, "sell", -1, -1) != "":
			return "nothing more to sell at %s" % [world.money()]
	var had: int = world.money()
	# Not where another piece lies, nor over the bag's edge.
	var carried: Array = world.object_snapshot().bag.items
	for cell: Vector2i in [Vector2i(carried[0].x, carried[0].y), Vector2i(8, 0)]:
		if world.trade_action(keeper, id, "buy", cell.x, cell.y) != "no_space" or world.money() != had \
				or world.object_snapshot().bag.items != carried:
			return "bought into %s" % cell
	if world.trade_action(keeper, id, "buy", -1, -1) != "" or world.money() != had - shelf.price_money:
		return "not bought back: %s of %s" % [world.money(), had]
	var mine := _held(world.object_snapshot().bag.items, id)
	return "" if mine.get("name") == piece.name else "another piece came back: %s" % [mine]


## A piece for goods of the shop and the rest in money.
func _exchanges() -> String:
	var port := _customer()
	if port == null:
		return "no trade at the store"
	var world: Object = port._world
	var keeper: int = _keeper_id(port)
	var view: Dictionary = world.query_trade(keeper)
	var piece: Dictionary = _sellable(view)[-1]
	var none := PackedInt64Array()
	var plain := {"reason": "", "price_money": piece.price_money, "goods_money": 0, "short_money": 0}
	if world.query_exchange(keeper, piece.observed_id, none) != plain:
		return "for nothing %s comes to %s" % [piece, world.query_exchange(keeper, piece.observed_id, none)]
	# The cheapest on the shelf, which any piece of gear is worth more than.
	var cheap: Dictionary = view.shop.reduce(func(a: Dictionary, b: Dictionary) -> Dictionary:
		return a if a.price_money <= b.price_money else b)
	var goods := PackedInt64Array([cheap.observed_id])
	var terms: Dictionary = world.query_exchange(keeper, piece.observed_id, goods)
	if terms != plain.merged({"goods_money": cheap.price_money}, true):
		return "for %s it comes to %s" % [cheap, terms]
	# What is taken may join a stack, whose handle it then goes by, so it is counted by name.
	var carried := func(name: String) -> int:
		return world.object_snapshot().bag.items.reduce(func(sum: int, row: Dictionary) -> int:
			return sum + (row.count if row.name == name else 0), 0)
	var before: int = carried.call(cheap.name)
	if world.exchange_action(keeper, piece.observed_id, goods) != "" or world.money() != piece.price_money - cheap.price_money:
		return "exchanged, and the traveller has %s" % world.money()
	var bag: Array = world.object_snapshot().bag.items
	view = world.query_trade(keeper)
	if carried.call(cheap.name) != before + 1 or not _held(view.shop, cheap.observed_id).is_empty() \
			or not _held(bag, piece.observed_id).is_empty() or _held(view.shop, piece.observed_id).is_empty():
		return "the pieces did not change hands: %s" % [bag]
	return "" if world.exchange_action(keeper, piece.observed_id, goods) == "unavailable" else "exchanged twice"


## A refusal that has a price tells every sum of it, not zeros, so that a screen can say what is
## amiss and by how much.
func _exchanges_with_a_poor_shop() -> String:
	var dir := DirAccess.create_temp("poor_shop")
	var shipped := WorldPort.content_root
	var money: int = JSON.parse_string(FileAccess.get_file_as_string(shipped.path_join("content/trade/shop.json"))).money
	var failure := EditedContent.put(dir.get_current_dir(), {"trade/shop": ['"money": %d' % money, '"money": 1']})
	var port := _customer() if failure == "" else null
	WorldPort.content_root = shipped
	if port == null:
		return "no trade at the store " + failure
	var world: Object = port._world
	var keeper: int = _keeper_id(port)
	var view: Dictionary = world.query_trade(keeper)
	var by_price := func(a: Dictionary, b: Dictionary) -> bool: return a.price_money < b.price_money
	var short: Array = view.bag.filter(func(row: Dictionary) -> bool: return row.refusal == "goods_needed")
	if short.is_empty():
		return "a shop with 1 would buy %s" % [view.bag]
	short.sort_custom(by_price)
	view.shop.sort_custom(by_price)
	var piece: Dictionary = short[-1]
	var goods := PackedInt64Array()
	var worth := 0
	for row: Dictionary in view.shop:
		var expected := {"reason": "goods_needed", "price_money": piece.price_money, "goods_money": worth,
			"short_money": piece.price_money - worth - 1}
		if expected.short_money <= 0:
			break
		if world.query_exchange(keeper, piece.observed_id, goods) != expected \
				or world.exchange_action(keeper, piece.observed_id, goods) != "goods_needed":
			return "with %s chosen: %s" % [goods, world.query_exchange(keeper, piece.observed_id, goods)]
		goods.append(row.observed_id)
		worth += row.price_money
	# Everything on the shelf is worth more than the piece, and the traveller has no money yet.
	var all := PackedInt64Array(view.shop.map(func(row: Dictionary) -> int: return row.observed_id))
	var whole: int = view.shop.reduce(func(sum: int, row: Dictionary) -> int: return sum + row.price_money, 0)
	var dear: Dictionary = world.query_exchange(keeper, piece.observed_id, all)
	if dear.price_money != piece.price_money or dear.goods_money != whole or dear.short_money != 0 \
			or dear.reason not in ["insufficient_money", "no_space", "too_heavy"]:
		return "for the whole shelf: %s" % [dear]
	return ""


## Nobody has identified two more swords of the departure. Silver and bronze weigh the same, so
## whichever each is made of, all the bridge tells is the same to the byte and in the same order:
## on the ground, in the bag and in the shop, while a labelled piece names its material.
func _unknown_materials_change_no_byte() -> String:
	var shipped := WorldPort.content_root
	var alike := []
	for pair: Array in [["silver", "silver"], ["bronze", "silver"]]:
		var dir := DirAccess.create_temp("unknown")
		var swords := "".join(pair.map(func(material: String) -> String:
			return '{"gear": {"item": "sword", "material": "%s", "worn_points": 0, "labelled": false}},' % material))
		var failure := EditedContent.put(dir.get_current_dir(), {"departure/departure": ['"goods": [', '"goods": [' + swords]})
		var told := _told() if failure == "" else []
		WorldPort.content_root = shipped
		if told.is_empty():
			return "no trade at the store " + failure
		for i in told.size():
			var rows: Array = told[i]
			var unknown := rows.filter(func(row: Dictionary) -> bool: return row.name == "未鑑定の剣")
			var known := rows.filter(func(row: Dictionary) -> bool: return row.name == "鉄製の剣")
			if unknown.size() < 2 or unknown.any(func(row: Dictionary) -> bool: return row.has("material")):
				return "in place %d the unknown swords read %s" % [i, unknown]
			if known.is_empty() or known.any(func(row: Dictionary) -> bool: return row.get("material") != "iron"):
				return "in place %d the known swords read %s" % [i, known]
		if alike.is_empty():
			alike = told
		for i in told.size():
			if var_to_bytes(told[i]) != var_to_bytes(alike[i]):
				return "%s in place %d:\n%s\n%s" % [pair, i, told[i], alike[i]]
	return ""


## Every row of a journey as the bridge gives it: the floor list and the feet at the departure,
## then the bag, the bag as the shop sees it and the shop once it has bought every unknown sword.
func _told() -> Array:
	var begun := WorldPort.new()
	begun.observe()
	var told := [begun.objects.items, begun.query_ground().items]
	var port := _customer()
	if port == null:
		return []
	var keeper: int = _keeper_id(port)
	told.append_array([port.objects.bag.items, port._world.query_trade(keeper).bag])
	for row: Dictionary in port.objects.bag.items:
		if not row.identified and port._world.trade_action(keeper, row.observed_id, "sell", -1, -1) != "":
			return []
	told.append(port._world.query_trade(keeper).shop)
	return told
