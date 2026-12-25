extends RefCounted
## A stand-in for the WorldPort calls the loot window makes, for tests while the bridge has none:
## bodies with their own pieces, and a bag whose published room and load decide what fits. It answers
## as #120 agreed. A piece taken adds to the bag's numbers only; the bag shows no row for it.
const RowsTest := preload("loot_rows_test.gd")
const BagTest := preload("res://explore/inventory/bag_rows_test.gd")

var objects := {"bag": BagTest.good_bag([])}
## source id -> {name, items, reason}
var bodies := {}
## What lies within reach on the ground, and why it cannot be looked at.
var ground := {"name": "", "items": [], "reason": ""}
## The largest gap the bag has left, so that free cells may lie apart as in the real one.
var gap := Vector2i(8, 4)
## Why equipping or using would be refused; the piece then stays on the body.
var follow_up := ""
## Every command, as [source, item, action], with the bag cell behind it when one was chosen; the
## ground's source is -1.
var sent: Array = []


func add(source: int, name: String, items: Array) -> void:
	bodies[source] = {"name": name, "items": items, "reason": ""}


## Leaves the bag this many cells and grams.
func limit(cells: int, grams: int) -> void:
	objects.bag.used_slots = objects.bag.max_slots - cells
	objects.bag.weight_g = objects.bag.max_weight_g - grams


func ids(source: int) -> Array:
	return bodies[source].items.map(func(item: Dictionary) -> int: return item.observed_id)


func kept_loot(source: Variant) -> Dictionary:
	return query_loot(source)


func kept_ground() -> Dictionary:
	return query_ground()


func query_loot(source: Variant) -> Dictionary:
	if not bodies.has(source):
		return {"reason": "unavailable", "items": []}
	return _answer(bodies[source])


func query_ground() -> Dictionary:
	return _answer(ground)


func _answer(body: Dictionary) -> Dictionary:
	if body.reason != "":
		return {"reason": body.reason, "items": []}
	var loot := RowsTest.good_loot(body.items.duplicate(true), body.name)
	var whys: Array = body.items.map(_why)
	if not whys.is_empty() and not whys.has(""):
		loot.take_all_blocked = whys[0]
	return loot


func pick_up(item: Variant, cell := BagContract.ANY_CELL) -> String:
	return _act(ground, -1, item, "take", cell)


func loot_action(source: Variant, item: Variant, action: Variant, cell := BagContract.ANY_CELL) -> String:
	return _act(bodies.get(source, {"reason": "unavailable"}), source, item, action, cell)


func _act(body: Dictionary, source: int, item: Variant, action: Variant, cell: Vector2i) -> String:
	sent.append([source, item, action] + ([] if cell == BagContract.ANY_CELL else [cell]))
	if body.reason != "":
		return body.reason
	if action == "take_all":
		# Success once anything fits; otherwise why the first piece does not.
		var whys: Array = body.items.duplicate().map(func(row: Dictionary) -> String: return _take(body, row))
		return "unavailable" if whys.is_empty() else "" if whys.has("") else whys[0]
	for row: Dictionary in body.items:
		if row.observed_id == item and row.actions.has(action):
			return follow_up if action != "take" and follow_up != "" else _take(body, row)
	return "unavailable"


## Why the piece does not fit, or "". A test may break a row on purpose; it then fits nowhere.
func _why(row: Dictionary) -> String:
	if not row.has_all(["width", "height", "weight_g"]):
		return "no_space"
	var bag: Dictionary = objects.bag
	var lies: bool = row.width <= gap.x and row.height <= gap.y or row.height <= gap.x and row.width <= gap.y
	if not lies or bag.used_slots + row.width * row.height > bag.max_slots:
		return "no_space"
	return "too_heavy" if bag.weight_g + row.weight_g > bag.max_weight_g else ""


func _take(body: Dictionary, row: Dictionary) -> String:
	var why := _why(row)
	if why == "":
		# The panel compares observations, so each one is a new dictionary as from the bridge.
		var bag: Dictionary = objects.bag.duplicate(true)
		bag.used_slots += row.width * row.height
		bag.weight_g += row.weight_g
		objects = objects.merged({"bag": bag}, true)
		body.items.erase(row)
	return why
