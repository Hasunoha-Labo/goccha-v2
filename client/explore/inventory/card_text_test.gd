extends "folio_stage.gd"
## The item card in small windows: its text keeps the pixels it has in v1's design window, with
## every word, whole and inside the window, from the first frame. In the design window and above
## it keeps v1's own sizes.
const DESIGN := Vector2i(1360, 820)
const SMALL: Array[Vector2i] = [Vector2i(1080, 640), Vector2i(520, 550), Vector2i(600, 1000)]
## The hint against the worn sword's lines, a stack, and a long name with every difference.
const PIECES: Array[int] = [11, 12, 14, 19]

## Words and sizes of each card in the design window.
var _design := {}


func _suite() -> String:
	return "card_text_test"


func _cases() -> Array:
	return [_mount, _design_window, _small_windows, _resized_under_the_card, _menu_and_wearing]


func _rows() -> Array:
	var spear := ContractTest.good_row(19)
	spear.merge({"name": "アダマンタイト製の鎧通しの槍", "weight_g": 7560, "identified": true,
			"description": "勢い 31　硬さ 100　間合い 2.25 m　予備 0.31 秒 / 硬直 0.38 秒", "appearance": "spear",
			"gear_stats": {"force": 31, "hardness": 100, "reach": 2304, "windup_ticks": 20, "recovery_ticks": 24},
			"actions": ["equip", "move"], "x": 2, "y": 0, "width": 1, "height": 3}, true)
	return super() + [spear]


func _window(pixels: Vector2i) -> float:
	root.size = pixels
	await _frame()
	return root.get_final_transform().get_scale().y


func _labels() -> Array:
	return ui.card.find_children("*", "Label", true, false)


## [words, font size] of each line of the card. Where a line breaks may differ by a rounding.
func _told() -> Array:
	return _labels().map(func(label: Label) -> Array:
		return [label.text.replace("\n", "").replace("　", "").replace(" · ", ""), label.get_theme_font_size("font_size")])


## Shows the card of `id` as the pointer reaches it, and what is wrong with it, or "".
func _card(id: int) -> String:
	var at := _center("Item%d" % id)
	if await _hover(at) == "":
		return "no card of %d" % id
	var first := ui.card.size
	await process_frame
	await process_frame
	var box := ui.card.get_global_rect()
	if ui.card.size != first:
		return "the card of %d appears as %s and settles to %s" % [id, first, ui.card.size]
	if not Rect2(Vector2.ZERO, ui.size).encloses(box) or box.has_point(at):
		return "the card of %d at %s leaves %s or covers the pointer %s" % [id, box, ui.size, at]
	for label: Label in _labels():
		if not box.encloses(label.get_global_rect()) or label.get_visible_line_count() < label.get_line_count():
			return "'%s' at %s is cut by %s" % [label.text, label.get_global_rect(), box]
	_motion(Vector2(2, 2))
	ui.card.hide_card()
	return ""


func _design_window() -> String:
	if await _window(DESIGN) != 1.0:
		return "the design window is scaled"
	for id in PIECES:
		var failure := await _card(id)
		if failure != "":
			return failure
		_design[id] = _told_by(id)
		if _design[id].any(func(line: Array) -> bool: return line[1] not in [11, 12, 13]):
			return "v1's sizes changed: %s" % [_design[id]]
		if ui.card.custom_minimum_size.x != 264.0:
			return "v1's width changed: %s" % ui.card.custom_minimum_size
		ui.card.hide_card()
	if not str(_design[19]).contains("硬さ +40") or not str(_design[19]).contains("重さ +4.0s"):
		return "the longest card lacks its differences: %s" % [_design[19]]
	return ""


func _told_by(id: int) -> Array:
	ui.card.watch(id, func() -> Array: return Card.item_rows(ui.bag.row(id), ui.bag, ""))
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui.card.layout(ui.size, Vector2(2, 2))
	return _told()


func _small_windows() -> String:
	for pixels in SMALL:
		var scale := await _window(pixels)
		if scale >= 1.0:
			return "%s is not a small window" % pixels
		for id in PIECES:
			var failure := await _card(id)
			if failure != "":
				return "%s: %s" % [pixels, failure]
			var told := _told_by(id)
			if told.map(func(line: Array) -> String: return line[0]) != _design[id].map(func(line: Array) -> String: return line[0]):
				return "%s: the card of %d tells %s instead of %s" % [pixels, id, told, _design[id]]
			for i in told.size():
				if told[i][1] * scale < _design[id][i][1] - 0.5:
					return "%s: '%s' is drawn %.1f pixels high" % [pixels, told[i][0], told[i][1] * scale]
			ui.card.hide_card()
	return ""


## A card on screen while the window changes takes the new window's sizes at once.
func _resized_under_the_card() -> String:
	_told_by(19)
	if ui.card.custom_minimum_size.x <= 264.0:
		return "the small window's card is not widened"
	root.size = DESIGN
	await process_frame
	ui.card.layout(ui.size, Vector2(2, 2))
	if ui.card.custom_minimum_size.x != 264.0 or _told() != _design[19]:
		return "the card kept the small window's sizes: %s" % [_told()]
	ui.card.hide_card()
	return ""


## The wider card never takes the clicks of the pieces under it.
func _menu_and_wearing() -> String:
	await _window(Vector2i(520, 550))
	await _hover(_center("Item12"))
	var covered := ui.card.get_global_rect()
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item12"))
	await _frame()
	if covered.size.x <= 264.0 or ui.card.visible or not ui.menu.visible or not _button("使う"):
		return "no menu under the card"
	await _frame()
	if world.commands.is_empty() or world.commands[-1].slice(0, 2) != [12, "use"]:
		return "the menu sent %s" % [world.commands]
	await _hover(_center("Item11"))
	_left(_center("Item14"), true, true)
	_left(_center("Item14"), false)
	await _frame()
	if world.commands[-1].slice(0, 2) != [14, "equip"]:
		return "the double click sent %s" % [world.commands]
	if not await _shot("card_520x550"):
		return "no capture"
	root.size = DESIGN
	await _frame()
	return ""
