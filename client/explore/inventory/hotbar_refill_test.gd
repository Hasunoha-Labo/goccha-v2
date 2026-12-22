extends "folio_stage.gd"
## A quick slot keeps its meaning when the last of a supply is used. refill_fight_test.gd and
## refill_save_test.gd play it on the real world, with F5 and F9.

const SALVE := 12


func _suite() -> String:
	return "hotbar_refill_test"


func _cases() -> Array:
	return [_mount, _used_up, _only_the_same, _two_stacks, _by_hand, _gear_gone, _unread, _empty]


func _salve(id := SALVE, count := 1) -> Dictionary:
	var row: Dictionary = _rows()[1]
	row.merge({"observed_id": id, "count": count, "refill_key": "salve"}, true)
	return row


## Pieces of armour enough for every slot and one more. The first four lie apart, for the pointer.
func _spares(from: int, count: int) -> Array:
	return range(count).map(func(i: int) -> Dictionary:
		var row: Dictionary = _rows()[3]
		row.observed_id = from + i
		if i < 4:
			row.merge({"x": i % 2 * 2, "y": i / 2 * 2}, true)
		return row)


func _bag(rows: Array) -> void:
	_observe(rows)
	await _frame()


func _count(index: int) -> String:
	return ui.hotbar.slots[index].get_child(0).get_node("Count").text


func _icon(index: int) -> TextureRect:
	return ui.hotbar.slots[index].get_child(0).get_node("Icon")


## Presses the digit and clicks the slot: nothing may be sent.
func _idle(index: int) -> String:
	world.commands.clear()
	_motion(Vector2(4, 4))
	drive.tap(KEY_0 + (index + 1) % 10)
	await _frame()
	drive.click(MOUSE_BUTTON_LEFT, _center("Quick%d" % (index + 1)))
	await _frame()
	return "" if world.commands.is_empty() else "slot %d sent %s" % [index + 1, world.commands]


## Starts over with a fresh bar, which takes the rows in order.
func _fresh(rows: Array) -> void:
	ui.hotbar.restore({"slots": range(10).map(func(_i: int) -> Variant: return null), "removed": []})
	await _bag(rows)


## The bar is full and one piece of armour has no slot. Drinking the last salve leaves ×0 on 1:
## the spare does not move in, the other digits keep their things, and a press does nothing, even
## before the next frame.
func _used_up() -> String:
	var spares := _spares(30, 10)
	await _fresh([_salve(SALVE, 2)] + spares)
	var bound := ui.hotbar.bound.duplicate()
	if bound != [SALVE, 30, 31, 32, 33, 34, 35, 36, 37, 38] or _count(0) != "×2":
		return "the bar to start from: %s, %s" % [bound, _count(0)]
	world.commands.clear()
	world.on_accept = func(_id: int, _action: String) -> void:
		var left: int = world.objects.bag.items[0].count - 1
		world.objects.bag = ContractTest.good_bag(([_salve(SALVE, left)] if left > 0 else []) + spares)
	_motion(Vector2(4, 4))
	drive.tap(KEY_1)
	await _frame()
	if ui.hotbar.bound != bound or _count(0) != "":
		return "one left: %s, %s" % [ui.hotbar.bound, _count(0)]
	drive.tap(KEY_1)
	drive.tap(KEY_1)
	world.on_accept = Callable()
	if world.commands != [[SALVE, "use", -1, -1], [SALVE, "use", -1, -1]]:
		return "the last one was not used once: %s" % [world.commands]
	await _frame()
	bound[0] = 0
	if ui.hotbar.bound != bound or _count(0) != "×0" or _icon(0).texture == null or _icon(0).modulate == Color.WHITE:
		return "used up: %s, %s" % [ui.hotbar.bound, _count(0)]
	var card := await _hover(_center("Quick1"))
	if not card.contains("薬草軟膏（補充待ち）") or not await _shot("waiting"):
		return "the waiting slot's card: %s" % card
	return await _idle(0)


## What looks and reads the same but is not known to be the same, and another supply, leave the
## slot waiting in any order of the bag. The same supply fills it under its new handle.
func _only_the_same() -> String:
	var rows := _spares(30, 10)
	var unproven := _salve(50)
	unproven.erase("refill_key")
	var stone: Dictionary = _rows()[4]
	stone.merge({"refill_key": "whetstone", "actions": ["use", "move"]}, true)
	for more: Array in [[unproven], [stone], [stone, unproven]]:
		for order: Array in [rows + more, more + rows]:
			await _bag(order)
			var failure := await _idle(0)
			if failure != "" or _count(0) != "×0" or ui.hotbar.bound.has(50) or ui.hotbar.bound.has(15):
				return "with %s: %s %s, %s" % [more[0].name, failure, _count(0), ui.hotbar.bound]
	await _bag([unproven] + rows + [_salve(51)])
	if ui.hotbar.bound[0] != 51 or _count(0) != "" or _icon(0).modulate != Color.WHITE:
		return "the same supply did not come back: %s" % [ui.hotbar.bound]
	world.commands.clear()
	# A digit over a slot registers what lies there.
	_motion(Vector2(4, 4))
	drive.tap(KEY_1)
	await _frame()
	return "" if world.commands == [[51, "use", -1, -1]] else "1 sent %s" % [world.commands]


## Two stacks share the slot: it shows them all and goes on with the second.
func _two_stacks() -> String:
	await _fresh([_salve(60, 2), _salve(61, 3)] + _spares(30, 1))
	if ui.hotbar.bound.slice(0, 3) != [60, 30, 0] or _count(0) != "×5":
		return "two stacks: %s, %s" % [ui.hotbar.bound, _count(0)]
	await _bag([_salve(61, 3)] + _spares(30, 1))
	if ui.hotbar.bound.slice(0, 3) != [61, 30, 0] or _count(0) != "×3":
		return "the second stack: %s, %s" % [ui.hotbar.bound, _count(0)]
	return ""


## Cleared or overwritten by hand while it waits, the slot does not come back; moved, it goes
## along. Nothing else moves into what was cleared.
func _by_hand() -> String:
	var spares := _spares(30, 2)
	await _fresh([_salve()] + spares)
	await _bag(spares)
	_motion(_center("Item31"))
	drive.tap(KEY_1)
	if ui.hotbar.bound.slice(0, 3) != [31, 30, 0] or _count(2) != "×0":
		return "the waiting slot did not change places: %s, %s" % [ui.hotbar.bound, _count(2)]
	drive.click(MOUSE_BUTTON_RIGHT, _center("Quick3"))
	await _bag([_salve(70)] + _spares(30, 3))
	if ui.hotbar.bound.slice(0, 5) != [31, 30, 0, 32, 0] or _count(2) != "":
		return "cleared while it waited: %s" % [ui.hotbar.bound]
	_motion(_center("Item70"))
	drive.tap(KEY_3)
	await _bag(_spares(30, 3))
	if _count(2) != "×0":
		return "registered again, it does not wait: %s" % [ui.hotbar.bound]
	# A thing without a slot of its own takes the waiting one for good.
	drive.click(MOUSE_BUTTON_RIGHT, _center("Quick1"))
	_motion(_center("Item31"))
	drive.tap(KEY_3)
	await _bag([_salve(71)] + _spares(30, 3))
	if ui.hotbar.bound.slice(0, 5) != [0, 30, 31, 32, 0]:
		return "overwritten while it waited: %s" % [ui.hotbar.bound]
	return ""


## A piece that only stands for itself leaves an empty slot, which no other piece takes.
func _gear_gone() -> String:
	await _fresh(_spares(30, 11))
	var rest := _spares(31, 10)
	await _bag(rest)
	if ui.hotbar.bound != [0, 31, 32, 33, 34, 35, 36, 37, 38, 39] or _count(0) != "":
		return "another piece moved in: %s" % [ui.hotbar.bound]
	return await _idle(0)


## An observation that cannot be read says nothing about what is left.
func _unread() -> String:
	var rows := [_salve()] + _spares(30, 11)
	await _fresh(rows)
	var bound := ui.hotbar.bound.duplicate()
	var broken := rows.duplicate(true)
	broken[0].erase("x")
	broken[1].erase("x")
	await _bag(broken)
	if _count(0) != "" or ui.bag.ok():
		return "a broken bag reads as used up"
	var saved: Array = ui.hotbar.state(ui.bag).slots
	if saved != ["salve"] + range(30, 39):
		return "a broken bag would be saved as %s" % [saved]
	await _bag(rows)
	return "" if ui.hotbar.bound == bound else "the slots changed: %s" % [ui.hotbar.bound]


## With nothing left in the bag the bar still shows what it waits for.
func _empty() -> String:
	await _fresh([_salve()])
	await _bag([])
	drive.tap(KEY_TAB)
	await _frame()
	if ui.book.visible or not ui.hotbar.visible or _count(0) != "×0" or not await _shot("empty"):
		return "the waiting slot is hidden: %s" % _count(0)
	var failure := await _idle(0)
	drive.click(MOUSE_BUTTON_RIGHT, _center("Quick1"))
	await _frame()
	if failure == "" and ui.hotbar.visible:
		failure = "an empty bar with an empty bag"
	return failure
