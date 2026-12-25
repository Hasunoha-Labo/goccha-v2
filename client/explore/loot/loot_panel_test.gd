extends SceneTree
## The loot window against a stand-in world, played with raw mouse and key events. What lies under
## the window must never see an event the window is meant for.
const PressOrder := preload("res://explore/ui/press_order.gd")
const Panel_ := preload("loot_panel.gd")
const Bodies := preload("loot_bodies.gd")
const Taking := preload("taking.gd")
const RowsTest := preload("loot_rows_test.gd")
const BagTest := preload("res://explore/inventory/bag_rows_test.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const BEETLE := 5
const GOBLIN := 6

var world: Bodies
var ui: Panel_
var told: Array[String] = []
var below := Below.new()


## The world under the window: what reaches it would walk, attack or zoom.
class Below extends Node:
	var seen: Array[InputEvent] = []

	func _unhandled_input(event: InputEvent) -> void:
		if event.is_pressed():
			seen.append(event)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1360, 800)
	root.add_child(below)
	root.add_child(PressOrder.new(func() -> Array: return [ui.menu, ui], [] as Array[Callable]))
	await Runner.run(self, [_shows, _takes_one, _menu, _follow_ups, _refusals, _all, _partly, _mixed, _none_fit,
			_never_mixed, _empty, _lost, _stale, _broken, _unknown_piece, _compared, _details,
			_real_size, _scrolls, _data, _shrinks, _drags_nowhere, _ground, _ground_alone, _escape, _claims, _drags, _front, _rests],
			func() -> void: ui.free(),
			func(count: int) -> String: return "loot panel: %d cases" % count)


func _armor(id: int, changes := {}) -> Dictionary:
	var row := RowsTest.good_row(id, {"name": "鉄製の鱗鎧", "weight_g": 6200, "slot": "body", "identified": true,
			"description": "厚さ 2.19 mm　硬さ 60", "appearance": "scale_armor", "gear_stats": {"thickness": 219, "hardness": 60},
			"width": 3, "height": 2})
	row.merge(changes, true)
	return row


func _salve(id: int, changes := {}) -> Dictionary:
	var row := RowsTest.good_row(id, {"name": "薬草軟膏", "count": 2, "weight_g": 600, "slot": "", "identified": true,
			"description": "体力を 12 回復", "appearance": "salve", "actions": ["take", "take_use"], "width": 1, "height": 1})
	row.merge(changes, true)
	return row


## A fresh world with an iron beetle (armor 21, salve 22, unidentified spear 23) and a goblin beside it.
func _open(source := BEETLE) -> void:
	if ui != null:
		ui.free()
	world = Bodies.new()
	world.add(BEETLE, "鉄甲虫", [_armor(21), _salve(22), RowsTest.good_row(23, {"appearance": ""})])
	world.add(GOBLIN, "ゴブリン", [_armor(31), RowsTest.good_row(32)])
	ui = Panel_.new(world)
	told.clear()
	below.seen.clear()
	ui.feedback.connect(func(message: String) -> void: told.append(message))
	root.add_child(ui)
	ui.open_for(source)
	await _frame()


func _frame() -> void:
	await process_frame
	await process_frame


func _hit(id: int) -> Control:
	return ui.find_child("Loot%d" % id, true, false)


func _at(id: int) -> Vector2:
	return _hit(id).get_global_rect().get_center()


func _shown() -> Array:
	return ui._hits.get_children().map(func(hit: Control) -> String: return str(hit.name))


func _move(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _press(button: MouseButton, at: Vector2, pressed := true) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)


func _click(button: MouseButton, at: Vector2) -> void:
	_move(at)
	_press(button, at)
	_press(button, at, false)


func _key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)


func _labels(node: Node) -> Array:
	return node.find_children("*", "Button", true, false).filter(func(b: Button) -> bool:
		return b.is_visible_in_tree()).map(func(b: Button) -> String: return b.text)


func _choose(label: String) -> bool:
	# The menu's buttons get their places when the engine lays them out.
	await process_frame
	for button: Button in ui.menu.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text == label:
			_click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return true
	return false


func _card(at: Vector2) -> String:
	_move(at)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui._process(0.0)
	if not ui.card.visible:
		return ""
	return "\n".join(ui.card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))


func _shows() -> String:
	await _open()
	if not ui.visible or ui.source_id != BEETLE or ui._title.text != "鉄甲虫の亡骸":
		return "opened %s as %s" % [ui.visible, ui._title.text]
	if _shown() != ["Loot21", "Loot22", "Loot23"] or ui._tray.mesh_count() != 3:
		return "shows %s with %d models" % [_shown(), ui._tray.mesh_count()]
	if ui._take_all.disabled or not world.sent.is_empty() or not told.is_empty():
		return "sent %s, told %s" % [world.sent, told]
	if not ui._foot.text.contains("28 / 32 マス") or not ui._foot.text.contains("4.2s / 30.0s"):
		return "the bag's room reads %s" % ui._foot.text
	if not Rect2(Vector2.ZERO, ui.size).encloses(ui.window.get_global_rect()):
		return "the window is at %s" % ui.window.get_global_rect()
	return ""


func _takes_one() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(22))
	if world.sent != [[BEETLE, 22, "take"]] or _shown() != ["Loot21", "Loot23"] or not ui.visible:
		return "sent %s, left %s" % [world.sent, _shown()]
	if ui._foot.text != "薬草軟膏 ×2を拾った" or not told.is_empty():
		return "said %s, told %s" % [ui._foot.text, told]
	# The rest waits: closing and coming back finds exactly what was left.
	ui.close()
	ui.open_for(BEETLE)
	if _shown() != ["Loot21", "Loot23"] or ui._foot.text.contains("拾った"):
		return "came back to %s, %s" % [_shown(), ui._foot.text]
	_click(MOUSE_BUTTON_LEFT, _at(21))
	_click(MOUSE_BUTTON_LEFT, _at(23))
	return "" if not ui.visible and told == ["未鑑定の槍を拾った"] else "after the last piece: open %s, told %s" % [ui.visible, told]


## Only what the row offers is on the menu; opening it does nothing.
func _menu() -> String:
	var expected := {21: ["拾う", "拾って装備する", "情報を見る"], 22: ["拾う", "拾って使う", "情報を見る"]}
	for id: int in expected:
		await _open()
		_click(MOUSE_BUTTON_RIGHT, _at(id))
		if not ui.menu.visible or _labels(ui.menu) != expected[id] or not world.sent.is_empty():
			return "menu of %d: %s, sent %s" % [id, _labels(ui.menu), world.sent]
	_key(KEY_R)
	if not world.sent.is_empty():
		return "R took everything behind the menu"
	# It moved the view, which the menu leaves alone.
	below.seen.clear()
	# A click beside the menu only closes it, also over the open ground.
	_click(MOUSE_BUTTON_LEFT, Vector2(40, 700))
	return "" if not ui.menu.visible and ui.visible and world.sent.is_empty() and below.seen.is_empty() \
			else "dismissing: sent %s, below %s" % [world.sent, below.seen]


func _follow_ups() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	if not await _choose("拾って装備する") or world.sent != [[BEETLE, 21, "take_equip"]] or ui._foot.text != "鉄製の鱗鎧を拾って装備した":
		return "equip: sent %s, said %s" % [world.sent, ui._foot.text]
	_click(MOUSE_BUTTON_RIGHT, _at(22))
	if not await _choose("拾って使う") or world.sent[-1] != [BEETLE, 22, "take_use"] or ui._foot.text != "薬草軟膏 ×2を拾って使った":
		return "use: sent %s, said %s" % [world.sent, ui._foot.text]
	await _open()
	world.follow_up = "no_effect"
	_click(MOUSE_BUTTON_RIGHT, _at(22))
	await _choose("拾って使う")
	if ui._foot.text != "今は効果がない" or _shown().size() != 3:
		return "refused use: %s, left %s" % [ui._foot.text, _shown()]
	return ""


func _refusals() -> String:
	for expected: Array in [["no_space", "鞄に空きがない"], ["too_heavy", "重すぎる"]]:
		await _open()
		match expected[0]:
			"no_space": world.limit(3, 25000)
			"too_heavy": world.limit(28, 6199)
		for action: String in ["拾う", "拾って装備する"]:
			_click(MOUSE_BUTTON_RIGHT, _at(21))
			await _choose(action)
			if ui._foot.text != expected[1] or _shown().size() != 3 or not ui.visible:
				return "%s by %s: said %s, left %s" % [expected[0], action, ui._foot.text, _shown()]
	return ""


func _all() -> String:
	for by_key in [true, false]:
		await _open()
		if by_key:
			_key(KEY_R)
		else:
			_click(MOUSE_BUTTON_LEFT, ui._take_all.get_global_rect().get_center())
		if world.sent != [[BEETLE, 0, "take_all"]] or ui.visible or told != ["品をすべて拾った"]:
			return "by key %s: sent %s, open %s, told %s" % [by_key, world.sent, ui.visible, told]
	return ""


## What does not fit stays, and the one press already says which limit kept it, also where enough
## cells are free but none lie together. Nothing more is sent to find out.
func _partly() -> String:
	await _open()
	world.limit(1, 25000)
	_key(KEY_R)
	if _shown() != ["Loot21", "Loot23"] or ui._foot.text != ui.LEFT_BEHIND.no_space % "亡骸":
		return "no space: left %s, said %s" % [_shown(), ui._foot.text]
	await _open()
	world.limit(28, 700)
	_key(KEY_R)
	if _shown() != ["Loot21", "Loot23"] or ui._foot.text != ui.LEFT_BEHIND.too_heavy % "亡骸":
		return "too heavy: left %s, said %s" % [_shown(), ui._foot.text]
	await _open()
	world.limit(20, 25000)
	world.gap = Vector2i(4, 1)
	_key(KEY_R)
	if _shown() != ["Loot21"] or ui._foot.text != ui.LEFT_BEHIND.no_space % "亡骸" or world.sent.size() != 1:
		return "20 cells apart: left %s, said %s, sent %s" % [_shown(), ui._foot.text, world.sent]
	return "" if ui.visible and not ui._take_all.disabled else "the window gave up"


## Two pieces left for different reasons: the first one's reason, as the world orders them.
func _mixed() -> String:
	for order: Array in [[21, 23, "no_space"], [23, 21, "too_heavy"]]:
		await _open()
		world.limit(20, 1000)
		world.gap = Vector2i(4, 1)
		var items: Array = world.bodies[BEETLE].items
		if order[0] == 23:
			items.reverse()
		ui.refresh()
		_key(KEY_R)
		if world.ids(BEETLE) != order.slice(0, 2) or ui._foot.text != ui.LEFT_BEHIND[order[2]] % "亡骸" or world.sent.size() != 1:
			return "%s: left %s, said %s" % [order, world.ids(BEETLE), ui._foot.text]
	return ""


func _none_fit() -> String:
	await _open()
	world.limit(0, 25000)
	_key(KEY_R)
	return "" if ui._foot.text == "鞄に空きがない" and _shown().size() == 3 else "said %s" % ui._foot.text


## Two bodies side by side: each window holds its own pieces, and nothing of the first survives.
func _never_mixed() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(22))
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	ui.open_for(GOBLIN)
	if ui.menu.visible or ui._title.text != "ゴブリンの亡骸" or _shown() != ["Loot31", "Loot32"] or ui._foot.text.contains("拾った"):
		return "the goblin shows %s, %s, menu %s" % [_shown(), ui._foot.text, ui.menu.visible]
	ui._take(21, "take")
	_key(KEY_R)
	if world.sent != [[BEETLE, 22, "take"], [GOBLIN, 0, "take_all"]] or world.ids(BEETLE) != [21, 23]:
		return "sent %s, the beetle keeps %s" % [world.sent, world.ids(BEETLE)]
	return ""


func _empty() -> String:
	await _open()
	ui.close()
	world.bodies[BEETLE].items.clear()
	ui.open_for(BEETLE)
	return "" if not ui.visible and ui.source_id == 0 and told == ["鉄甲虫の亡骸は空っぽだ。"] else "told %s" % [told]


## Out of reach, out of sight or on another floor, the window goes with its menu and card.
func _lost() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	ui.refresh()
	if not ui.visible or not ui.menu.visible:
		return "an unchanged observation closed the window"
	world.bodies[BEETLE].reason = "out_of_reach"
	ui.refresh()
	if ui.visible or ui.menu.visible or ui.card.visible or told != ["手が届かない"]:
		return "left open %s, menu %s, told %s" % [ui.visible, ui.menu.visible, told]
	ui.open_for(BEETLE)
	_key(KEY_R)
	if ui.visible or not world.sent.is_empty() or told.size() != 2:
		return "reopened out of reach: sent %s, told %s" % [world.sent, told]
	# Lost between the look and the click.
	world.bodies[BEETLE].reason = ""
	ui.open_for(BEETLE)
	await _frame()
	world.bodies[BEETLE].reason = "unavailable"
	ui.refresh()
	if ui.visible or told[-1] != "今は亡骸を調べられない":
		return "out of sight: open %s, told %s" % [ui.visible, told]
	world.bodies[BEETLE].reason = ""
	ui.open_for(BEETLE)
	await _frame()
	world.bodies[BEETLE].reason = "fallen"
	_click(MOUSE_BUTTON_LEFT, _at(21))
	return "" if not ui.visible and told[-1] == "倒れていて動けない" else "open %s, told %s" % [ui.visible, told]


## A piece someone else took leaves the list, closes its menu and cannot be sent any more.
func _stale() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	world.bodies[BEETLE].items.remove_at(0)
	ui.refresh()
	if ui.menu.visible or _shown() != ["Loot22", "Loot23"]:
		return "menu %s over %s" % [ui.menu.visible, _shown()]
	ui._take(21, "take")
	ui._take(22, "take_equip")
	return "" if world.sent.is_empty() else "sent %s" % [world.sent]


func _broken() -> String:
	await _open()
	world.bodies[BEETLE].items[1].erase("weight_g")
	ui.refresh()
	_click(MOUSE_BUTTON_LEFT, _at(21))
	_key(KEY_R)
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	if not world.sent.is_empty() or not ui._take_all.disabled or _labels(ui.menu) != ["情報を見る"]:
		return "sent %s, menu %s" % [world.sent, _labels(ui.menu)]
	return "" if ui._foot.text == ui.UNREADABLE else "said %s" % ui._foot.text


## Nothing of an unappraised piece but what its look gives: a wrapped parcel, no numbers.
func _unknown_piece() -> String:
	await _open()
	var card := _card(_at(23))
	if not card.contains("未鑑定の槍") or not card.contains("未鑑定 ·") or card.contains("比較") or card.contains("勢い"):
		return "the card tells %s" % card
	if ui._overlay.entries[2].appearance != "" or ui._overlay.entries[0].appearance != "scale_armor":
		return "drawn as %s" % [ui._overlay.entries]
	return ""


func _compared() -> String:
	await _open()
	var worn := BagTest.good_row(41)
	worn.merge({"name": "革の胴着", "slot": "body", "equipped": true, "identified": true, "appearance": "vest", "weight_g": 2200,
			"actions": ["unequip"], "gear_stats": {"thickness": 60, "hardness": 20}, "x": -1, "y": -1}, true)
	world.objects.bag = BagTest.good_bag([worn])
	ui.refresh()
	var card := _card(_at(21))
	for part: String in ["鉄製の鱗鎧", "3×2 マス", "比較（装備中の革の胴着）", "厚さ +1.59 mm", "硬さ +40", "重さ +4.0s"]:
		if not card.contains(part):
			return "no %s in %s" % [part, card]
	# Over a broken vest all of the armour is gained.
	var broken := {"points": 0, "max": 35, "condition": "broken"}
	world.objects.bag = BagTest.good_bag([worn.merged({"gear_stats": {"thickness": 0, "hardness": 0}, "durability": broken}, true)])
	ui.refresh()
	card = _card(_at(21))
	if not card.contains("比較（装備中の革の胴着・破損）") or not card.contains("厚さ +2.19 mm"):
		return "over a broken vest: %s" % card
	return ""


## The details stay put while the mouse moves on, until the next press or Esc.
func _details() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	if not await _choose("情報を見る"):
		return "no details entry"
	if not _card(Vector2(300, 300)).contains("鉄製の鱗鎧"):
		return "the card did not stay"
	_key(KEY_ESCAPE)
	if ui.card.visible or not ui.visible:
		return "Esc: card %s, window %s" % [ui.card.visible, ui.visible]
	return "" if world.sent.is_empty() else "sent %s" % [world.sent]


## Everything lies in its own cells, as large as in the bag, and what is taken leaves its hole.
func _real_size() -> String:
	await _open()
	var cells := func() -> Dictionary:
		var found := {}
		for hit: Control in ui._hits.get_children():
			found[int(hit.name.trim_prefix("Loot"))] = Rect2(hit.position / ui.CELL, hit.size / ui.CELL)
		return found
	var full := {21: Rect2(0, 0, 3, 2), 23: Rect2(3, 0, 1, 4), 22: Rect2(4, 0, 1, 1)}
	if cells.call() != full or ui._scroll.size != Vector2(8 * ui.CELL + 8, 8 * ui.CELL):
		return "8×8 cells hold %s in %s" % [cells.call(), ui._scroll.size]
	_click(MOUSE_BUTTON_LEFT, _at(21))
	full.erase(21)
	return "" if cells.call() == full else "with the armour gone: %s" % [cells.call()]


## More than 8×8 cells: the rest is scrolled to, and nothing under the edge is pointed at.
func _scrolls() -> String:
	await _open()
	var many: Array = []
	for i in 17:
		many.append(_armor(100 + i, {"width": 2}))
	world.add(BEETLE, "鉄甲虫", many)
	ui.refresh()
	await _frame()
	if _shown().size() != 17 or ui._stage.size.y != 10 * ui.CELL or ui._scroll.size.y != 8 * ui.CELL:
		return "%d things, %s in %s" % [_shown().size(), ui._stage.size, ui._scroll.size]
	_move(_at(116))
	if ui._pointed() != 0:
		return "a thing below the edge is pointed at"
	for i in 10:
		_click(MOUSE_BUTTON_WHEEL_DOWN, ui._scroll.get_global_rect().get_center())
	await _frame()
	_click(MOUSE_BUTTON_LEFT, _at(116))
	if world.sent != [[BEETLE, 116, "take"]] or not below.seen.is_empty():
		return "scrolled down, sent %s, below %s" % [world.sent, below.seen]
	# The wheel alone brings another thing under a still pointer: that one is meant from then on.
	world.add(BEETLE, "鉄甲虫", many + [_armor(200, {"width": 2}), _armor(201, {"width": 2})])
	ui.open_for(BEETLE)
	await _frame()
	_move(_at(100))
	for i in 3:
		_press(MOUSE_BUTTON_WHEEL_DOWN, _at(100) if i == 0 else ui._pointer)
		_press(MOUSE_BUTTON_WHEEL_DOWN, ui._pointer, false)
	await _frame()
	if ui._scroll.scroll_vertical == 0 or ui._pointed() in [0, 100] or ui._overlay.hovered_id != ui._pointed():
		return "scrolled by %d under the pointer: %d is told, %d lies there" % [ui._scroll.scroll_vertical,
				ui._overlay.hovered_id, ui._pointed()]
	ui.open_for(GOBLIN)
	return "" if ui._scroll.scroll_vertical == 0 else "the next body opens scrolled down"


## The table says how large the window opens, and a broken one says so.
func _data() -> String:
	var shipped := Taking.file
	Taking.file = "user://taking.json"
	var failure := ""
	var text := """{"$schema": "../schemas/taking.schema.json", "version": 2, "columns": 6, "rows": 3,
		"fewest_columns": 2, "walk_up_tiles": 5, "take_within_percent": 25}"""
	_write(text)
	await _open()
	if ui._scroll.size != Vector2(6 * ui.CELL + 8, 3 * ui.CELL) or ui.taking.walk_up_tiles != 5:
		failure = "6×3 cells opened as %s, walk up %d" % [ui._scroll.size, ui.taking.walk_up_tiles]
	for change: Array in [['"version": 2', '"version": 1'], ['"columns": 6', '"columns": 0'], ['"rows": 3', '"rows": 2.5'],
			[', "walk_up_tiles": 5', ""], ['"fewest_columns": 2', '"fewest_columns": 7'], ['"rows"', '"lines"'],
			['"walk_up_tiles": 5', '"walk_up_tiles": 5, "walk_up_tiles": 5']]:
		_write(text.replace(change[0], change[1]))
		var table := Taking.read()
		if not table.error.contains("content/ui/taking.json") or table.columns != 0:
			failure = "%s was read: %s" % [change, table.error]
	Taking.file = shipped
	return failure if failure != "" else Taking.read().error


func _write(text: String) -> void:
	FileAccess.open(Taking.file, FileAccess.WRITE).store_string(text)


## Beside the folio the window has as many columns as fit, and packs anew only then.
func _shrinks() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(21))
	var chrome := ui._chrome
	for expected: Array in [[8, 8.0, Vector2i(3, 0)], [8, 8.9, Vector2i(3, 0)], [5, 5.5, Vector2i(0, 0)], [4, 4.0, Vector2i(0, 0)],
			# Narrower than the narrowest, the window lies over the folio in full width.
			[8, 3.9, Vector2i(0, 0)]]:
		var width: float = expected[1] * ui.CELL + chrome
		ui.room = Rect2(ui.size.x - 8 - width, 8, width, 700)
		ui._rebuild()
		await _frame()
		if ui._grid.columns != expected[0] or ui._grid.cells[23] != expected[2] or ui.window.get_global_rect().end.x > ui.size.x - 8:
			return "%s cells beside the folio: %d columns, the spear on %s, %s" % [expected[1], ui._grid.columns,
					ui._grid.cells[23], ui.window.get_global_rect()]
	return ""


## Without the folio a thing dragged off its place goes nowhere, and is not taken either.
func _drags_nowhere() -> String:
	await _open()
	for to: Vector2 in [Vector2(300, 300), ui._foot.get_global_rect().get_center()]:
		var from := _at(21)
		_move(from)
		_press(MOUSE_BUTTON_LEFT, from)
		_move(from.lerp(to, 0.5))
		_move(to)
		if ui._drag_id != 21 or ui._tray.mesh_count() != 2:
			return "not lifted"
		_press(MOUSE_BUTTON_LEFT, to, false)
		if ui.dragging() or ui._tray.mesh_count() != 3:
			return "still in the hand"
	# A thing that is taken by someone else, a focus lost or Esc empties the hand.
	for by: String in ["gone", "focus", "Esc"]:
		await _open()
		_move(_at(21))
		_press(MOUSE_BUTTON_LEFT, _at(21))
		_move(Vector2(300, 300))
		match by:
			"gone":
				world.bodies[BEETLE].items.remove_at(0)
				ui.refresh()
			"focus":
				ui.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			"Esc":
				_key(KEY_ESCAPE)
		if ui.dragging() or not ui.visible:
			return "%s left it in the hand" % by
		_press(MOUSE_BUTTON_LEFT, Vector2(300, 300), false)
	return "" if world.sent.is_empty() and below.seen.is_empty() else "sent %s, below %s" % [world.sent, below.seen]


## The ground answers through the same window: one thing at a time, and all of it one by one.
func _ground() -> String:
	await _open()
	world.ground.items = [_armor(41, {"actions": ["take"]}), _salve(42, {"actions": ["take"]}), _salve(43, {"actions": ["take"], "count": 1})]
	ui.open_for(ui.GROUND)
	await _frame()
	if ui._title.text != "足もと" or _shown() != ["Loot41", "Loot42", "Loot43"]:
		return "%s shows %s" % [ui._title.text, _shown()]
	_click(MOUSE_BUTTON_RIGHT, _at(41))
	if _labels(ui.menu) != ["拾う", "情報を見る"]:
		return "the menu offers %s" % [_labels(ui.menu)]
	_key(KEY_ESCAPE)
	_click(MOUSE_BUTTON_LEFT, _at(43))
	if world.sent != [[-1, 43, "take"]] or ui._foot.text != "薬草軟膏を拾った":
		return "sent %s, said %s" % [world.sent, ui._foot.text]
	world.limit(28, 700)
	_key(KEY_R)
	if world.sent.slice(1) != [[-1, 41, "take"], [-1, 42, "take"]] or _shown() != ["Loot41"] \
			or ui._foot.text != ui.LEFT_BEHIND.too_heavy % "足もと":
		return "took all by %s, left %s, said %s" % [world.sent.slice(1), _shown(), ui._foot.text]
	_key(KEY_R)
	return "" if ui._foot.text == "重すぎる" and ui.visible else "nothing fits: said %s" % ui._foot.text


## Open by itself the ground closes with the last thing, like a body.
func _ground_alone() -> String:
	await _open()
	world.ground.items = [_salve(42, {"actions": ["take"]})]
	ui.open_for(ui.GROUND)
	await _frame()
	_click(MOUSE_BUTTON_LEFT, _at(42))
	if ui.visible or told != ["薬草軟膏 ×2を拾った"]:
		return "the last thing: open %s, told %s" % [ui.visible, told]
	ui.open_for(ui.GROUND)
	if ui.visible or told[-1] != "足もとには何もない":
		return "bare ground: open %s, told %s" % [ui.visible, told]
	world.ground.items = [_salve(42, {"actions": ["take"]})]
	ui.open_for(ui.GROUND)
	world.ground.items = []
	var before := told.size()
	ui.refresh()
	return "" if not ui.visible and told.size() == before else "the ground emptied: open %s, told %s" % [ui.visible, told]


func _escape() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	_key(KEY_ESCAPE)
	if ui.menu.visible or not ui.visible:
		return "the first Esc: menu %s, window %s" % [ui.menu.visible, ui.visible]
	_key(KEY_ESCAPE)
	if ui.visible or not below.seen.is_empty() or not told.is_empty():
		return "the second Esc: window %s, below %s, told %s" % [ui.visible, below.seen, told]
	# Closed, it takes nothing.
	_key(KEY_ESCAPE)
	_key(KEY_R)
	if below.seen.size() != 2:
		return "closed, %d keys passed" % below.seen.size()
	await _open()
	_click(MOUSE_BUTTON_LEFT, ui.find_child("CloseButton", true, false).get_global_rect().get_center())
	return "" if not ui.visible and below.seen.is_empty() and world.sent.is_empty() else "the close button"


## Every part of the window keeps clicks and the wheel; beside it they reach the world, and other keys do too.
func _claims() -> String:
	await _open()
	var rect := ui.window.get_global_rect()
	var empty_cell := ui._stage.get_global_rect().end - Vector2(20, 20)
	for at: Vector2 in [rect.position + Vector2(40, 6), ui._title.get_global_rect().get_center(), empty_cell,
			ui._foot.get_global_rect().get_center(), rect.end - Vector2(30, 8)]:
		for button: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP]:
			_click(button, at)
	_click(MOUSE_BUTTON_WHEEL_DOWN, _at(21))
	if not below.seen.is_empty() or not world.sent.is_empty() or not ui.visible:
		return "below saw %s, sent %s" % [below.seen, world.sent]
	_click(MOUSE_BUTTON_LEFT, rect.position - Vector2(30, 0))
	_key(KEY_G)
	return "" if below.seen.size() == 2 else "beside the window only %s passed" % [below.seen]


## The folio at `area` has to rest while the window lies over it, or holds a menu or a pinned card.
func _front() -> String:
	await _open()
	var beside := Rect2(16, 120, 870, 470)
	var over := Rect2(16, 120, 950, 470)
	if ui.needs_front(beside) or not ui.needs_front(over):
		return "beside %s, over %s" % [ui.needs_front(beside), ui.needs_front(over)]
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	if not ui.needs_front(beside):
		return "a menu leaves the folio awake"
	await _choose("情報を見る")
	if not ui.needs_front(beside):
		return "a pinned card leaves the folio awake"
	_key(KEY_ESCAPE)
	if ui.needs_front(beside):
		return "the folio still rests after the card"
	ui.close()
	return "closed, the window still claims the front" if ui.needs_front(over) else ""


## While the folio is in front the window shows on but takes nothing, and lets nothing through.
func _rests() -> String:
	await _open()
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	ui.resting = true
	if ui.menu.visible or _card(_at(21)) != "":
		return "menu %s, card %s" % [ui.menu.visible, ui.card.visible]
	_click(MOUSE_BUTTON_LEFT, _at(21))
	_click(MOUSE_BUTTON_RIGHT, _at(21))
	_click(MOUSE_BUTTON_LEFT, ui._take_all.get_global_rect().get_center())
	if not world.sent.is_empty() or ui.menu.visible or not below.seen.is_empty():
		return "clicks: sent %s, menu %s, below %s" % [world.sent, ui.menu.visible, below.seen]
	_key(KEY_R)
	_key(KEY_ESCAPE)
	if not ui.visible or not world.sent.is_empty() or below.seen.size() != 2:
		return "keys: open %s, sent %s, passed %d" % [ui.visible, world.sent, below.seen.size()]
	ui.resting = false
	_click(MOUSE_BUTTON_LEFT, _at(21))
	return "" if world.sent == [[BEETLE, 21, "take"]] else "awake again: sent %s" % [world.sent]


func _drags() -> String:
	await _open()
	var from := ui.window.position
	var grip := ui._title.get_global_rect().get_center()
	_press(MOUSE_BUTTON_LEFT, grip)
	_move(grip + Vector2(-100, 20))
	_move(grip + Vector2(-200, 40))
	_press(MOUSE_BUTTON_LEFT, grip + Vector2(-200, 40), false)
	_move(grip)
	if ui.window.position != from + Vector2(-200, 40):
		return "dragged from %s to %s" % [from, ui.window.position]
	# A narrow window keeps it inside; the place it was put comes back with the room.
	root.size = Vector2i(560, 700)
	await _frame()
	var inside := Rect2(Vector2.ZERO, ui.size).encloses(ui.window.get_global_rect())
	root.size = Vector2i(1360, 800)
	await _frame()
	return "" if inside and ui.window.position == from + Vector2(-200, 40) else "inside %s, back at %s" % [inside, ui.window.position]
