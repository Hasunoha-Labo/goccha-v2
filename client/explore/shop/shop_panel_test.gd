extends SceneTree
## The shop's window against a stand-in shopkeeper, played with raw mouse and key events. The sums
## the stand-in names do not add up on purpose: the window repeats what the world says and works
## nothing out. The bag's side of it needs the folio and is in shop_trade_test.gd.
const PressOrder := preload("res://explore/ui/press_order.gd")
const ShopPanel := preload("shop_panel.gd")
const Visit := preload("visit.gd")
const BagTest := preload("res://explore/inventory/bag_rows_test.gd")
const RowsTest := preload("res://explore/loot/loot_rows_test.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const KEEPER := 9
const SWORD := 21
const SALVE := 22
const UNKNOWN := 23
const ARMOR := 31

var world: Keeper
var visit: Visit
var ui: ShopPanel
var told: Array[String] = []
var closings := 0
var below := Below.new()


class Below extends Node:
	var seen: Array[InputEvent] = []

	func _unhandled_input(event: InputEvent) -> void:
		if event.is_pressed():
			seen.append(event)


class Keeper extends RefCounted:
	var objects := {"bag": {}, "residents": [{"observed_id": KEEPER, "name": "ミナ"}]}
	var trade := {}
	var terms := {"reason": "goods_needed", "price_money": 900, "goods_money": 0, "short_money": 777}
	var asked: Array = []
	var sent: Array = []
	## What the next command answers.
	var answer := ""
	## The bag after the next piece sold, where a test has one.
	var left := {}

	func kept_trade(id: Variant) -> Dictionary:
		return query_trade(id)

	func query_trade(_id: Variant) -> Dictionary:
		return trade.duplicate(true)

	func trade_action(id: Variant, item: Variant, action: Variant, _cell := Vector2i(-1, -1)) -> String:
		sent.append([id, item, action])
		if answer == "":
			var from: Array = trade.shop if action == "buy" else trade.bag
			var to: Array = trade.bag if action == "buy" else trade.shop
			for row: Dictionary in from:
				if row.observed_id == item:
					from.erase(row)
					to.append(row)
					break
			if not left.is_empty():
				objects.bag = left
				trade.bag = left.items.map(func(row: Dictionary) -> Dictionary: return row.merged({"price_money": 6, "refusal": ""}))
		return answer

	func query_exchange(id: Variant, item: Variant, goods: Variant) -> Dictionary:
		asked.append([id, item, goods])
		return terms.duplicate()

	func exchange_action(id: Variant, item: Variant, goods: Variant) -> String:
		sent.append([id, item, goods])
		return answer


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1360, 820)
	root.add_child(below)
	root.add_child(PressOrder.new(func() -> Array: return [ui.menu, ui], [] as Array[Callable]))
	await Runner.run(self, [_shows, _a_press_only_picks, _a_double_click_buys, _the_rest_of_a_stack, _the_menu, _every_refusal_has_words, _a_broken_piece,
			_why_not, _unidentified, _barter, _barter_never_buys, _barter_ends, _an_empty_shelf_stays, _the_world_ends_it,
			_broken, _keys, _resting],
			func() -> void: ui.free(), func(count: int) -> String: return "shop panel: %d cases" % count)


func _row(id: int, name: String, price: int, refusal := "", changes := {}) -> Dictionary:
	var row := RowsTest.good_row(id, {"name": name, "weight_g": 300, "slot": "", "identified": true, "description": "",
			"appearance": "salve", "actions": [], "x": -1, "y": -1, "width": 1, "height": 1, "equipped": false, "rotated": false})
	row.merge({"price_money": price, "refusal": refusal}, true)
	row.merge(changes, true)
	return row


func _open() -> void:
	if ui != null:
		ui.free()
	world = Keeper.new()
	world.objects.bag = BagTest.good_bag([BagTest.good_row(ARMOR)])
	world.trade = {"reason": "", "money": 120, "shop_money": 1380, "bag": [_row(ARMOR, "鉄製の鱗鎧", 900, "goods_needed")],
		"shop": [_row(SWORD, "鋼の剣", 1025, "insufficient_money", {"slot": "hand", "height": 3, "appearance": "sword"}),
			_row(SALVE, "薬草軟膏", 12),
			_row(UNKNOWN, "未鑑定の剣", 60, "", {"slot": "hand", "height": 3, "identified": false, "appearance": ""})]}
	visit = Visit.new(world)
	ui = ShopPanel.new(world, visit)
	told.clear()
	closings = 0
	below.seen.clear()
	ui.feedback.connect(func(message: String) -> void: told.append(message))
	ui.closed.connect(func() -> void: closings += 1)
	root.add_child(ui)
	ui.open_for(KEEPER)
	await _frame()


func _frame() -> void:
	await process_frame
	await process_frame


func _tick() -> void:
	visit.refresh()
	ui.refresh()


func _hit(id: int) -> Control:
	return ui._hits.get_node_or_null("Loot%d" % id)


func _at(id: int) -> Vector2:
	return _hit(id).get_global_rect().get_center()


func _move(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _click(button: MouseButton, at: Vector2, twice := false) -> void:
	_move(at)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.position = at
		event.pressed = pressed
		event.double_click = twice and pressed
		root.push_input(event, true)


func _key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)


## The counter places its buttons a frame after they are shown.
func _press(button: Button) -> void:
	await process_frame
	_click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())


func _texts(node: Node) -> Array:
	return node.find_children("*", "Label", true, false).filter(func(l: Label) -> bool:
		return l.is_visible_in_tree()).map(func(l: Label) -> String: return l.text)


## The piece, its caption, its price, the line below and the button.
func _counter() -> Array:
	var line: String = (ui._count.text + "　" if ui._count.visible else "") + ui._foot.text + (ui._sum.text() + ui._tail.text if ui._sum.visible else "")
	return [ui._what.text, ui._caption.text, ui._price.text() if ui._price.visible else "", line, ui._do.text if ui._do.visible else ""]


func _shows() -> String:
	await _open()
	if ui._title.text != "ミナの店" or ui._purse.text() != "120" or ui._till.text() != "1,380":
		return "the head reads %s, %s, %s" % [ui._title.text, ui._purse.text(), ui._till.text()]
	for each: Array in [[SWORD, "1,025"], [SALVE, "12"], [UNKNOWN, "60"]]:
		if _texts(_hit(each[0]).get_node("Tag")) != [each[1]]:
			return "%d is tagged %s" % [each[0], _texts(_hit(each[0]).get_node("Tag"))]
	for id: int in [SWORD, SALVE, UNKNOWN]:
		var tag := (_hit(id).get_node("Tag") as Control).get_global_rect()
		if not _hit(id).get_global_rect().encloses(tag):
			return "the tag of %d at %s leaves its piece at %s" % [id, tag, _hit(id).get_global_rect()]
	if ui._grid.columns != 8 or not root.get_visible_rect().encloses(ui.window.get_global_rect()):
		return "%d columns at %s" % [ui._grid.columns, ui.window.get_global_rect()]
	return "" if _counter() == ["", "", "", "", ""] else "the counter opens with %s" % [_counter()]


## A press costs nothing, unlike over a body. The button buys, and says so.
func _a_press_only_picks() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	if not world.sent.is_empty() or _counter() != ["薬草軟膏", "買う値段", "12", "", "買う"] or ui._do.disabled:
		return "a press sent %s and shows %s" % [world.sent, _counter()]
	await _press(ui._do)
	if world.sent != [[KEEPER, SALVE, "buy"]] or _hit(SALVE) != null or _counter() != ["", "", "", "", ""]:
		return "the button sent %s and shows %s" % [world.sent, _counter()]
	return "" if below.seen.is_empty() else "the world under the window saw %s" % [below.seen]


func _a_double_click_buys() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	_click(MOUSE_BUTTON_LEFT, _at(SALVE), true)
	if world.sent != [[KEEPER, SALVE, "buy"]]:
		return "sent %s" % [world.sent]
	# A piece out of reach of the purse is asked for all the same, and the world's word is told.
	world.answer = "insufficient_money"
	_click(MOUSE_BUTTON_LEFT, _at(SWORD), true)
	# The counter turns to the piece that was asked for, whatever was picked before.
	if _counter() != ["鋼の剣", "買う値段", "1,025", "所持金が足りない　あと905", "買う"] or _hit(SWORD) == null:
		return "refused: %s" % [_counter()]
	# A word the shelf did not say before is told too.
	world.trade.shop[0].refusal = ""
	_tick()
	_click(MOUSE_BUTTON_LEFT, _at(SWORD), true)
	return "" if _counter()[3] == "所持金が足りない" else "refused anew: %s" % [_counter()]


## Of two stacks alike, the one sold from stays chosen, not the smaller one that comes first.
func _the_rest_of_a_stack() -> String:
	await _open()
	var stack := func(id: int, count: int, x: int) -> Dictionary:
		return BagTest.good_row(id).merged({"name": "携帯食", "count": count, "slot": "", "identified": true, "appearance": "",
				"actions": [], "x": x, "height": 1}, true)
	world.objects.bag = BagTest.good_bag([stack.call(41, 3, 5), stack.call(42, 10, 0)])
	world.trade.bag = [_row(41, "携帯食", 6), _row(42, "携帯食", 6)]
	_tick()
	world.left = BagTest.good_bag([stack.call(41, 3, 5), stack.call(43, 9, 0)])
	ui._offer_sale(42)
	await _press(ui._do)
	return "" if world.sent == [[KEEPER, 42, "sell"]] and ui._selling_id == 43 else "sent %s, chosen is %s" % [world.sent, _counter()]


func _the_menu() -> String:
	await _open()
	for each: Array in [[SALVE, "買う", false], [SWORD, "買う（所持金が足りない）", true]]:
		_click(MOUSE_BUTTON_RIGHT, _at(each[0]))
		await _frame()
		var buttons := ui.menu.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.is_visible_in_tree())
		if buttons.map(func(b: Button) -> Array: return [b.text, b.disabled]) != [[each[1], each[2]], ["情報を見る", false]]:
			return "the menu of %d: %s" % [each[0], buttons.map(func(b: Button) -> Array: return [b.text, b.disabled])]
		if each[2]:
			_key(KEY_ESCAPE)
		else:
			await _press(buttons[0])
		await _frame()
	return "" if world.sent == [[KEEPER, SALVE, "buy"]] and ui.visible else "sent %s" % [world.sent]


## The world's whole vocabulary, each word told apart from every other.
func _every_refusal_has_words() -> String:
	await _open()
	var words := {}
	for code: String in GocchaExplore.trade_vocabulary().refusals:
		if not ShopPanel.REFUSALS.has(code):
			return "%s has no words" % code
		words[ShopPanel.REFUSALS[code]] = true
	return "" if words.size() == ShopPanel.REFUSALS.size() and words.size() == GocchaExplore.trade_vocabulary().refusals.size() \
			else "%d words for %s" % [words.size(), GocchaExplore.trade_vocabulary().refusals]


func _why_not() -> String:
	for each: Array in [["insufficient_money", "所持金が足りない　あと905"], ["no_space", "鞄に空きがない"], ["too_heavy", "重さの上限を超える"]]:
		await _open()
		world.trade.shop[0].refusal = each[0]
		_tick()
		_click(MOUSE_BUTTON_LEFT, _at(SWORD))
		if _counter() != ["鋼の剣", "買う値段", "1,025", each[1], "買う"] or not ui._do.disabled or not await _ends_right():
			return "%s: %s" % [each[0], _counter()]
		await _press(ui._do)
		if not world.sent.is_empty():
			return "%s: a dead button sent %s" % [each[0], world.sent]
	for each: Array in [["", "", "売る", false], ["goods_needed", "店の金が足りない。残りは棚の品で受け取れる", "品で受け取る", false],
			["shop_cannot_pay", "店の金と棚の品を合わせても、売値に届かない", "売る", true], ["equipped", "身に着けている品は、外してから売る", "売る", true]]:
		await _open()
		world.trade.bag[0].refusal = each[0]
		_tick()
		ui._offer_sale(ARMOR)
		if _counter() != [ui.bag.row(ARMOR).name, "売る値段", "900", each[1], each[2]] or ui._do.disabled != each[3]:
			return "selling, %s: %s" % [each[0], _counter()]
		# Let go over the shelf, a piece does what its button would.
		if each[3]:
			ui._drop_from_bag(ARMOR)
			if not world.sent.is_empty() or ui._bartering:
				return "a drop past a dead button, %s: %s" % [each[0], world.sent]
	await _open()
	world.trade.bag[0].refusal = "not_traded"
	world.trade.bag[0].erase("price_money")
	_tick()
	ui._offer_sale(ARMOR)
	return "" if _counter() == [ui.bag.row(ARMOR).name, "", "", "この品は店では扱わない", "売る"] and ui._do.disabled else "%s" % [_counter()]


## A broken piece on the shelf compares by what counts now.
func _a_broken_piece() -> String:
	await _open()
	var worn := BagTest.good_row(41)
	worn.merge({"name": "鉄製の剣", "slot": "hand", "equipped": true, "identified": true, "x": -1, "y": -1,
			"gear_stats": {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}}, true)
	world.objects.bag = BagTest.good_bag([worn])
	world.trade.shop[0].merge({"identified": true, "description": "勢い 33", "durability": {"points": 0, "max": 40, "condition": "broken"},
			"gear_stats": {"force": 18, "hardness": 40, "reach": 1440, "windup_ticks": 16, "recovery_ticks": 28}}, true)
	_tick()
	_move(_at(SWORD))
	ui._process(0.0)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui._process(0.0)
	var card := "\n".join(_texts(ui.card))
	for part: String in ["勢い 33", "勢い -12"]:
		if not card.contains(part):
			return "no %s in %s" % [part, card]
	return ""


## Wherever an unidentified piece shows, only the price the world shows for it does.
func _unidentified() -> String:
	await _open()
	_click(MOUSE_BUTTON_LEFT, _at(UNKNOWN))
	if _counter() != ["未鑑定の剣", "買う値段", "60", "", "買う"]:
		return "picked: %s" % [_counter()]
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui._process(0.0)
	var card := "\n".join(_texts(ui.card))
	if not card.contains("未鑑定") or card.contains("勢い") or card.contains("60"):
		return "the card tells %s" % card
	ui._offer_sale(ARMOR)
	ui._start_barter()
	_click(MOUSE_BUTTON_LEFT, _at(UNKNOWN))
	if _texts(_hit(UNKNOWN).get_node("Tag")) != ["60"] or _counter()[2] != "900":
		return "chosen: %s, %s" % [_texts(_hit(UNKNOWN)), _counter()]
	# A row that tells more of it than its owner knows is not read at all.
	await _open()
	world.trade.shop[2].gear_stats = {"force": 1, "hardness": 1, "reach": 1, "windup_ticks": 1, "recovery_ticks": 1}
	_tick()
	return "" if _hit(UNKNOWN) == null and not ui.stall.ok() else "a leaking row is shown"


func _barter() -> String:
	await _open()
	ui._offer_sale(ARMOR)
	await _press(ui._do)
	if not world.sent.is_empty() or world.asked != [[KEEPER, ARMOR, PackedInt64Array()]] \
			or _counter().slice(3) != ["0点を選択　あと777分の品を棚から選ぶ", "交換する"] or not ui._do.disabled or not ui._cancel.visible:
		return "it begins with %s, sent %s, asked %s" % [_counter(), world.sent, world.asked]
	# What the world says of the choice, in its own figures.
	for each: Array in [
			[SWORD, {"reason": "", "goods_money": 500}, "1点を選択　店から400を受け取る", false],
			[SALVE, {"reason": "", "goods_money": 900}, "2点を選択　金のやり取りは無い", false],
			[UNKNOWN, {"reason": "", "goods_money": 930}, "3点を選択　店に30を払う", false],
			[SALVE, {"reason": "insufficient_money", "goods_money": 9000}, "2点を選択　売値と所持金を合わせても足りない", true],
			[SALVE, {"reason": "no_space"}, "3点を選択　鞄に空きがない", true],
			[SALVE, {"reason": "too_heavy"}, "2点を選択　重さの上限を超える", true],
			[SALVE, {"reason": "shop_cannot_pay"}, "3点を選択　店の金と棚の品を合わせても、売値に届かない", true]]:
		world.terms.merge(each[1], true)
		_click(MOUSE_BUTTON_LEFT, _at(each[0]))
		if not await _ends_right():
			return "'%s' does not end before the buttons" % _counter()[3]
		if _counter()[3] != each[2] or ui._do.disabled != each[3]:
			return "%s: %s" % [each[1], _counter()]
	var goods := PackedInt64Array([SWORD, UNKNOWN, SALVE])
	if world.asked[-1] != [KEEPER, ARMOR, goods]:
		return "asked of %s" % [world.asked[-1]]
	for id: int in goods:
		var edge := _hit(id).get_node_or_null("Chosen") as Panel
		if edge == null or edge.get_theme_stylebox("panel").border_width_left < 4 or edge.size != _hit(id).size:
			return "%d is chosen without a frame of its own" % id
	# A piece that leaves the shelf leaves the choice.
	world.trade.shop.remove_at(1)
	world.terms.reason = ""
	_tick()
	if ui._goods != [SWORD, UNKNOWN] or world.asked[-1][2] != PackedInt64Array([SWORD, UNKNOWN]):
		return "still chosen: %s" % [ui._goods]
	await _press(ui._do)
	if world.sent != [[KEEPER, ARMOR, PackedInt64Array([SWORD, UNKNOWN])]] or ui._bartering \
			or _counter()[3] != "":
		return "sent %s, then %s" % [world.sent, _counter()]
	return ""


## The price ends the upper line, the buttons end the lower one, and right before them ends whatever
## the line says, with a sum in it or without.
func _ends_right() -> bool:
	await process_frame
	var last: Control = ui._tail if ui._tail.visible else ui._sum if ui._sum.visible else ui._foot
	var button: Button = ui._cancel if ui._cancel.visible else ui._do
	var price := ui._price.get_global_rect()
	return absf(button.get_global_rect().position.x - last.get_global_rect().end.x - 6.0) <= 1.0 \
			and absf(price.end.x - ui._do.get_global_rect().end.x) <= 1.0 and price.end.y <= button.get_global_rect().position.y \
			and ui._foot.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT


func _barter_never_buys() -> String:
	await _open()
	ui._offer_sale(ARMOR)
	ui._start_barter()
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	_click(MOUSE_BUTTON_LEFT, _at(SALVE), true)
	if not ui._goods.is_empty() or not world.sent.is_empty():
		return "two presses leave %s chosen and sent %s" % [ui._goods, world.sent]
	_click(MOUSE_BUTTON_RIGHT, _at(SALVE))
	await _frame()
	var labels := ui.menu.find_children("*", "Button", true, false).filter(func(b: Button) -> bool:
		return b.is_visible_in_tree()).map(func(b: Button) -> String: return b.text)
	return "" if labels == ["情報を見る"] else "the menu offers %s" % [labels]


## A refused exchange keeps the choice; Esc and the button leave it, and only then does Esc close.
func _barter_ends() -> String:
	await _open()
	ui._offer_sale(ARMOR)
	ui._start_barter()
	world.terms.reason = ""
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	world.answer = "no_space"
	await _press(ui._do)
	if not ui._bartering or ui._goods != [SALVE] or _counter()[3] != "鞄に空きがない":
		return "refused: %s, %s" % [ui._goods, _counter()]
	await _press(ui._cancel)
	if ui._bartering or _counter()[4] != "品で受け取る" or _hit(SALVE).has_node("Chosen"):
		return "left by the button: %s" % [_counter()]
	ui._start_barter()
	_key(KEY_ESCAPE)
	if ui._bartering or not ui.visible or _counter()[4] != "品で受け取る":
		return "left by Esc: %s, open %s" % [_counter(), ui.visible]
	# The piece is no longer in the bag.
	ui._start_barter()
	world.trade.bag.clear()
	world.objects.bag = BagTest.good_bag([])
	_tick()
	if ui._bartering or _counter()[0] != "":
		return "the piece went: %s" % [_counter()]
	_key(KEY_ESCAPE)
	return "" if not ui.visible and closings == 1 and not visit.active() else "still open"


func _an_empty_shelf_stays() -> String:
	await _open()
	world.trade.shop.clear()
	_tick()
	if not ui.visible:
		return "it closed over an empty shelf: %s" % [told]
	ui._offer_sale(ARMOR)
	return "" if _counter()[4] == "品で受け取る" else "%s" % [_counter()]


func _the_world_ends_it() -> String:
	for each: Array in [["out_of_reach", "店の人と離れたので、取引を終えた"], ["unavailable", "店の人が見えなくなったので、取引を終えた"],
			["fallen", "倒れたので、取引を終えた"]]:
		await _open()
		world.trade.reason = each[0]
		_tick()
		if ui.visible or told != [each[1]] or closings != 1:
			return "%s: open %s, told %s, closed %d times" % [each[0], ui.visible, told, closings]
	await _open()
	world.trade.reason = "out_of_reach"
	ui.open_for(KEEPER)
	return "" if not ui.visible and told == ["今は取引できない"] else "opened out of reach: %s" % [told]


func _broken() -> String:
	await _open()
	world.trade.shop[0].erase("refusal")
	_tick()
	if not ui.visible or ui._foot.text != ShopPanel.UNREADABLE or ui._do.visible:
		return "a broken answer shows %s" % [_counter()]
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	_click(MOUSE_BUTTON_LEFT, _at(SALVE), true)
	ui._offer_sale(ARMOR)
	return "" if world.sent.is_empty() and world.asked.is_empty() else "sent %s" % [world.sent]


## R takes nothing here and goes on to the camera.
func _keys() -> String:
	await _open()
	_key(KEY_R)
	return "" if world.sent.is_empty() and below.seen.size() == 1 else "R sent %s, below saw %s" % [world.sent, below.seen]


## While the folio is before it, the window starts nothing.
func _resting() -> String:
	await _open()
	ui.resting = true
	_click(MOUSE_BUTTON_LEFT, _at(SALVE))
	_click(MOUSE_BUTTON_LEFT, _at(SALVE), true)
	_click(MOUSE_BUTTON_RIGHT, _at(SALVE))
	return "" if world.sent.is_empty() and _counter()[0] == "" and not ui.menu.visible else "it answered: %s" % [_counter()]
