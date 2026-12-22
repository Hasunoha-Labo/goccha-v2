extends "shop_stage.gd"
## Every line the counter can show, in the game's own window beside the game's own folio, at the
## sizes that give the shelf from four to eight columns: nothing is cut, nothing widens the window,
## and the line ends right before the buttons or, above them, at the counter's right edge. In the game's own
## window only a line that counts the pieces chosen for an exchange is long enough to go above them.

const Stall := preload("stall.gd")
## Window size -> the columns it gives the shelf. 420x525 is the smallest logical screen, 560x700.
const SIZES := {Vector2i(1360, 820): 7, Vector2i(640, 700): 5, Vector2i(680, 700): 6, Vector2i(420, 525): 8, Vector2i(580, 700): 4}
const SUMS: Array[int] = [3, 240, 100000]
## The answers whose line tells a sum; every other one is looked at beside the largest price alone.
const WITH_SUM: Array[String] = ["", "goods_needed", "insufficient_money"]

## Lines put beside the buttons in one row, in two, and in rows of their own.
var _placed := [0, 0, 0]
## The window's width with an empty counter.
var _wide := 0.0


func _cases() -> Array:
	return [_nothing_is_cut, _beside_the_drawer]


func _nothing_is_cut() -> String:
	await _open("fit")
	var failure := await _begin_trade()
	for size: Vector2i in SIZES:
		if failure != "":
			break
		root.size = size
		await _steps(4)
		var shop: Control = drive.view.shop
		if shop._grid.columns != SIZES[size]:
			return "%s gives %d columns" % [size, shop._grid.columns]
		_placed = [0, 0, 0]
		shop._drop_choice()
		shop._rebuild()
		await _steps(2)
		_wide = shop.window.size.x
		failure = await _all_lines(shop)
		print("%s, %d columns: %d lines in one row, %d in two, %d above the buttons" % ([size, shop._grid.columns] + _placed))
		if failure != "":
			failure = "%s: %s" % [size, failure]
	return failure


## The whole shop shows beside the folio with the gear page in and out, and the bag page is there or one
## press of the tag away; so too when the shop opens on a bag whose gear page is out. Only on the smallest
## screen do the two not stand side by side: there the gear page goes and the folio rests.
func _beside_the_drawer() -> String:
	var ui: Control = drive.view.inventory
	var shop: Control = drive.view.shop
	var keeper: int = drive.view.visit.partner
	var shown := {}
	for size: Vector2i in SIZES.keys() + [Vector2i(900, 700)]:
		root.size = size
		await _steps(4)
		var wide: float = shop.window.size.x
		var beside := size != Vector2i(420, 525)
		for how: String in ["in", "out", "opened with it out", "in again"]:
			if how == "opened with it out":
				shop.close()
				await _steps(2)
				if not ui.book.visible:
					drive.tap(KEY_TAB)
					await _steps(2)
				if not ui.gear_open:
					await _press_at(ui._tag.get_global_rect().get_center())
					await _steps(30)
				if not ui.gear_open:
					return "%s: no gear page without the shop" % size
				drive.view._trade(keeper)
				await _steps(4)
			elif how != "in" and beside:
				await _press_at(ui._tag.get_global_rect().get_center())
				await _steps(30)
			var window: Rect2 = shop.window.get_global_rect()
			var folio: Rect2 = ui.book.get_global_rect()
			if ui.spread:
				folio = folio.merge(ui._tag.get_global_rect())
			if not shop.visible or not Rect2(Vector2.ZERO, shop.size).encloses(window) or window.intersects(folio) == beside \
					or drive.view.windows.folio_rests() == beside or ui.gear_open != (beside and how.contains("out")) \
					or ui._left_page.visible != (ui.spread or not ui.gear_open) or window.size.x != wide:
				return "%s, %s: shop %s, folio %s, gear %s, both %s, bag page %s, resting %s" % [size, how, window, folio,
						ui.gear_open, ui.spread, ui._left_page.visible, drive.view.windows.folio_rests()]
			if how == "out":
				shown[size] = [ui.spread, shop._grid.columns]
	return "" if shown[Vector2i(1360, 820)] == [true, 7] and shown[Vector2i(900, 700)] == [true, 4] and not shown[Vector2i(640, 700)][0] \
			else "with the gear page out: %s" % shown


func _all_lines(shop: Control) -> String:
	var refusals: Array = GocchaExplore.trade_vocabulary().refusals
	var shelf: int = shop.stall.rows[0].id
	var held := _in_bag("鑑定の巻物")
	# The longest name there is, and a stack of it.
	for id: int in [shelf, held]:
		var row: RefCounted = shop.stall.row(id) if id == shelf else shop.bag.row(id)
		row.name = "未鑑定のキチンの素材片"
		row.count = 12
	for side: int in [shelf, held]:
		shop._stop_barter()
		shop._picked_id = side if side == shelf else 0
		shop._selling_id = side if side == held else 0
		var offer: Stall.Offer = shop.stall.offer(side)
		for sum: int in SUMS:
			for code: String in [""] + refusals:
				if sum != SUMS[-1] and not code in WITH_SUM:
					continue
				offer.refusal = code
				offer.money = Stall.NO_PRICE if code == "not_traded" else sum + shop.stall.money
				for notice: String in ([""] if code == "" else ["", shop._why(code)]):
					shop._notice = notice
					var failure := await _look(shop)
					if failure != "":
						return failure
	shop._bartering = true
	shop._notice = ""
	for count in [0, 2, 12]:
		shop._goods.assign(range(count))
		for sum: int in SUMS:
			for code: String in [""] + refusals:
				if sum != SUMS[-1] and not code in WITH_SUM:
					continue
				for paid: int in ([sum, 0, -sum] if code == "" else [sum]):
					shop._terms = {"reason": code, "price_money": 100000, "goods_money": 100000 - paid, "short_money": sum}
					var failure := await _look(shop)
					if failure != "":
						return failure
	shop._stop_barter()
	shop._notice = ""
	return ""


func _look(shop: Control) -> String:
	shop._rebuild()
	await process_frame
	await process_frame
	var counter: Rect2 = shop._counter.get_global_rect()
	var said := "'%s' for '%s'" % [_line(), shop._what.text]
	if absf(shop.window.size.x - _wide) > 0.5:
		return "%s makes the window %s wide, not %s" % [said, shop.window.size.x, _wide]
	if not Rect2(Vector2.ZERO, shop.size).encloses(shop.window.get_global_rect()):
		return "%s pushes the window to %s" % [said, shop.window.get_global_rect()]
	for label: Label in shop._counter.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree() or label.text == "":
			continue
		var wide := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
				label.get_theme_font_size("font_size")).x
		if label.clip_text or label.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING \
				or label.get_visible_line_count() != label.get_line_count() \
				or (label.autowrap_mode == TextServer.AUTOWRAP_OFF and label.size.x < floorf(wide)) \
				or not counter.encloses(label.get_global_rect()):
			return "%s: '%s' is cut: %s of %d at %s in %s" % [said, label.text, label.get_visible_line_count(),
					label.get_line_count(), label.get_global_rect(), counter]
	if _line() == "":
		return ""
	var button: Rect2 = (shop._cancel if shop._cancel.visible else shop._do).get_global_rect()
	var last: Control = shop._tail if shop._tail.visible else shop._sum if shop._sum.visible else shop._foot
	var end := last.get_global_rect().end
	var above: bool = shop._said.get_parent() != shop._bottom
	var room_end: float = shop._do.get_global_rect().end.x if above else button.position.x - shop.GAP
	if absf(end.x - room_end) > 1.0 or (above and end.y > button.position.y):
		return "%s ends at %s, the buttons begin at %s" % [said, end, button]
	if not above and absf(counter.size.y - _usual(shop)) > 0.5:
		return "%s beside the buttons makes the counter %s high" % [said, counter.size.y]
	if above and root.size == Vector2i(1360, 820) and not shop._bartering:
		return "%s leaves the buttons' row in the game's own window" % said
	_placed[2 if above else 1 if shop._count.visible else 0] += 1
	return ""


## The counter's height with nothing below but the buttons.
func _usual(shop: Control) -> float:
	var lines: Control = shop._counter.get_child(0)
	return maxf(shop.COUNTER_HEIGHT, lines.get_child(0).size.y + 2 + shop.BUTTON_HEIGHT
			+ shop._counter.get_theme_stylebox("panel").get_minimum_size().y)
