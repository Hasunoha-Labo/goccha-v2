extends "save_stage.gd"
## A piece in a quick slot is sold: its slot lets it go, the journey is still saved and loaded, and
## bought back it is the same piece. The orders go through the port, as the shop's window sends them.
## The shopkeeper is known by their calling and drawn in the same look after loading.


func _cases() -> Array:
	return [_sold_from_a_slot]


## What the shop would take now, the cheapest first, whatever is carried and whatever it is worth.
func _sellable(keeper: int) -> Array:
	var bag: Array = drive.view.port._world.query_trade(keeper).bag
	var rows := bag.filter(func(row: Dictionary) -> bool: return row.refusal == "")
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.price_money < b.price_money)
	return rows


func _money() -> int:
	return drive.view.port._world.money()


## What the world tells of the looks of the person and what they are drawn in, [] if either is missing.
func _look_of(id: int) -> Array:
	for person: Dictionary in drive.view.port.objects.residents:
		var body: Node3D = drive.view.objects.shown(id)
		if person.observed_id == id and person.has_all(["look", "calling"]) and body != null:
			return [person.look, person.calling, body.figure.body().drawn]
	return []


func _sold_from_a_slot() -> String:
	await _open("sold")
	await _take_all()
	var keeper := _to_the_store()
	if keeper == 0:
		return "no trade at the store"
	await _settle()
	var look := _look_of(keeper)
	if look.is_empty() or look[1] != "shopkeeper" or not str(look[2]).begins_with("character:"):
		return "the shopkeeper is drawn as %s" % [look]
	var bound := _bound()
	var slotted := _sellable(keeper).filter(func(row: Dictionary) -> bool: return bound.has(row.observed_id))
	var pieces := slotted.filter(func(row: Dictionary) -> bool: return not row.has("refill_key"))
	var supplies := slotted.filter(func(row: Dictionary) -> bool: return row.has("refill_key") and row.count > 1)
	if pieces.is_empty() or supplies.is_empty():
		return "no piece or no pile to sell in the slots: %s" % [slotted]
	var piece: int = pieces[0].observed_id
	var supply: int = supplies[0].observed_id
	var at := bound.find(piece)
	# Saved at once, before the slots have looked at the bag again, and then after they have.
	for settled in [false, true]:
		if not settled:
			if drive.view.port.trade_action(keeper, piece, "sell") != "" or drive.view.port.trade_action(keeper, supply, "sell") != "":
				return "not sold"
		else:
			await _settle()
			if _bound().has(piece) or _shows(at)[1] or not _bound().has(supply):
				return "the slots kept %s of %s" % [_bound(), bound]
		var money := _money()
		var failure := _save()
		if failure == "":
			failure = await _load()
		if failure != "":
			return "settled %s: %s" % [settled, failure]
		await _settle()
		if _look_of(keeper) != look:
			return "the shopkeeper was %s and is %s after loading" % [look, _look_of(keeper)]
		if _money() != money or _bound().has(piece):
			return "loaded with %s in %s" % [_money(), _bound()]
	while drive.view.port.trade_action(keeper, piece, "buy") != "":
		var more := _sellable(keeper)
		if more.is_empty() or drive.view.port.trade_action(keeper, more[-1].observed_id, "sell") != "":
			return "not bought back with %s" % [_money()]
	await _settle()
	if _row(piece).get("name") != pieces[0].name:
		return "another piece came back"
	var failed := _save()
	return failed if failed != "" else await _load()
