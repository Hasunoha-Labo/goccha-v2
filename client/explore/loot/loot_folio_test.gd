extends "res://explore/inventory/folio_stage.gd"
## Things carried between the bag and the ground by the mouse, on the real world and bridge: a bag
## thing let go over the world lies at the feet, and so does one let go over the window on the
## ground, which stands beside the folio once it was opened; one dragged back lands in the very
## cell it was let go on.
const LootPanel := preload("loot_panel.gd")
const PressOrder := preload("res://explore/ui/press_order.gd")

var _anchor := 0


func _suite() -> String:
	return "loot_folio_test"


func _cases() -> Array:
	return [_onto_the_world, _not_onto_the_world, _tag_beside_the_ground, _tag_in_sight, _another_screen, _never_under_the_ground, _review_cases, _parked_and_carried, _still_where_it_opened, _tag_between_widths, _down_and_up, _where_nothing_happens, _menu_over_the_ground, _let_go_elsewhere, _g_and_the_window_at_once, _worn, _stays_until_closed, _keys, _goods_stay, _tab_moves_nothing]


func _panel() -> LootPanel:
	return drive.view.loot


func _drag(from: Vector2, to: Vector2) -> void:
	_motion(from)
	_left(from, true)
	_motion(from.lerp(to, 0.5))
	_motion(to)
	_left(to, false)


func _loot_at(id: int) -> Vector2:
	return _panel().find_child("Loot%d" % id, true, false).get_global_rect().get_center()


## The centre of a tray cell.
func _tray_at(cell: Vector2i) -> Vector2:
	return ui._tray_stage.get_global_transform() * ((Vector2(cell) + Vector2.ONE * 0.5) * ui.CELL)


## The tray cells nothing lies on, from the last one.
func _free_cells() -> Array:
	var cells := []
	for y in range(ui.bag.lines - 1, -1, -1):
		for x in range(7, -1, -1):
			if not ui.bag.rows.any(func(row: Variant) -> bool: return not row.equipped and row.rect().has_point(Vector2i(x, y))):
				cells.append(Vector2i(x, y))
	return cells


func _sent(command: String) -> Array:
	return drive.view.port.issued.filter(func(entry: Array) -> bool: return entry[0] == command)


## A small loose thing in the bag, no stack: that lies apart on the ground.
func _small() -> Variant:
	for row: Variant in ui.bag.rows:
		if not row.equipped and row.count == 1 and row.size == Vector2i.ONE and row.offers(BagContract.DROP):
			return row
	return null


## A spot with no window over it, also with one open beside the folio.
func _world_side() -> Vector2:
	return Vector2(ui.size.x * 0.5, 20)


func _at_the_feet() -> Array:
	return drive.view.port.query_ground().items


## Opens the window over the ground and the folio beside it. One thing lies there throughout, so
## that the window does not close with the last one.
func _open_ground() -> String:
	if _panel().visible and ui.book.visible:
		return ""
	if not ui.book.visible:
		drive.tap(KEY_TAB)
		await _frame()
	if _at_the_feet().is_empty():
		_drag(_center("Item%d" % _small().id), _world_side())
		await _frame()
	drive.tap(KEY_TAB)
	await _frame()
	_panel().open_for(LootPanel.GROUND)
	drive.tap(KEY_TAB)
	await _frame()
	if not _panel().visible or _panel().loot.rows.is_empty() or not ui.book.visible:
		return "the ground did not open beside the folio"
	_anchor = _panel().loot.rows[0].id
	return ""


## What lies there besides the one thing.
func _laid() -> Array:
	return _panel().loot.rows.filter(func(row: Variant) -> bool: return row.id != _anchor)


## The folio opens alone, with the bag page only, and the tag brings the gear page out beside it. A bag thing let go over the world goes down at the feet
## and nowhere else, and the folio says so before and after.
func _onto_the_world() -> String:
	var stuck := drive.gather()
	if stuck != "":
		return stuck
	drive.tap(KEY_TAB)
	await _frame()
	if _panel().visible or ui.spread or ui.gear_open:
		return "the folio opened with the ground %s, both pages %s" % [_panel().visible, ui.spread]
	stuck = await _gear()
	if stuck != "" or not ui.spread or ui.free_room().size.x < 100:
		return "%s: both pages %s, room %s" % [stuck, ui.spread, ui.free_room()]
	if not await _shot("folio_alone"):
		return "capture"
	var world_side := Vector2(ui.free_room().get_center().x, ui.book.get_global_rect().get_center().y)
	var row: Variant = _small()
	_motion(_center("Item%d" % row.id))
	_left(_center("Item%d" % row.id), true)
	_motion(world_side)
	await _frame()
	if not ui._footer.text.contains("放すと足もとに置く") or not await _shot("folio_over_world"):
		return "over the world the folio says %s" % ui._footer.text
	_left(world_side, false)
	await _frame()
	if _sent("bag_action") != [["bag_action", [row.id, "drop", -1, -1], ""]]:
		return "sent %s" % [_sent("bag_action")]
	if ui.bag.row(row.id) != null or _at_the_feet().map(func(each: Dictionary) -> String: return each.name) != [row.name] \
			or not ui._footer.text.contains("置いた") or ui._footer.text.contains("放すと") or _panel().visible:
		return "let go over the world: bag %s, ground %s, told %s" % [ui.bag.row(row.id), _at_the_feet(), ui._footer.text]
	return "" if _sent("move_to").is_empty() else "something walked: %s" % [_sent("move_to")]


## What is worn stays on, and over any part of the screen's own furniture, or outside the game's
## window, nothing goes down.
func _not_onto_the_world() -> String:
	var row: Variant = _small()
	var lies := _at_the_feet().size()
	var status: Control = drive.view.status_panel
	for to: Array in [["the hints", ui._hints.get_global_rect().get_center()], ["the status", status.get_global_rect().get_center()],
			["the quick slots", ui.hotbar.get_global_rect().get_center()], ["the folio's edge", ui.book.get_global_rect().position + Vector2(4, 200)],
			["outside", Vector2(ui.size.x + 40, 300)], ["above", Vector2(ui.size.x * 0.5, -5)]]:
		_drag(_center("Item%d" % row.id), to[1])
		await _frame()
		if ui.bag.row(row.id) == null or _at_the_feet().size() != lies:
			return "let go over %s it went down" % to[0]
	return ""


## Beside the open ground, both where nobody has moved them, the gear page slides out and back, at the
## window v1 was drawn for and at a wide one. The ground has left room for it and stays as it is.
func _tag_beside_the_ground() -> String:
	var failure := await _open_ground()
	for case: Array in [[Vector2i(1360, 820), 7], [Vector2i(1920, 1080), 8]]:
		if failure != "":
			break
		await _show_on(case[0])
		var window := _panel().window.get_global_rect()
		for out: bool in [true, false]:
			failure = await _press_and_slide(3) if failure == "" else failure
			if failure == "" and (ui.gear_open != out or ui.spread != out or _panel()._grid.columns != case[1] \
					or _panel().window.get_global_rect() != window):
				failure = "%s: gear %s, both %s, %d columns at %s" % [case[0], ui.gear_open, ui.spread, _panel()._grid.columns, _panel().window.get_global_rect()]
			if failure == "" and out and not await _shot("tag_beside_%d" % ui.size.x):
				failure = "no capture"
	await _show_on(Driver.game_window())
	return failure if failure != "" else "" if _sent("move_to").is_empty() else "something walked: %s" % [_sent("move_to")]


func _show_on(screen: Vector2i) -> void:
	root.size = screen
	await _frame()
	await _frame()


func _carry_folio(by: float) -> void:
	_drag(_center("StitchGrip"), _center("StitchGrip") + Vector2(by, 0))
	await _frame()


func _carry_ground(by: Vector2) -> void:
	var bar: Vector2 = _panel().find_child("TitleBar", true, false).get_global_rect().position + Vector2(60, 8)
	_drag(bar, bar + by)
	await _frame()


## Both windows open with the gear page away, where they stand when nobody has moved them.
func _put_back() -> void:
	if ui.gear_open:
		ui._toggle_gear()
		await _pass(Inventory.SLIDE_SECONDS)
	_panel()._home = Vector2.INF
	_panel()._layout()
	ui._offset = Vector2.ZERO
	ui._layout()
	await _frame()


## What is wrong if the ground lies over the folio or its tag, or the folio takes no input.
## The ground over the folio, over any of the tag while both pages show, or over all of the tag. A swap
## moves neither the folio nor the tag, so there the tag may stay partly under a ground put there.
func _covered() -> String:
	var window := _panel().window.get_global_rect()
	var folio := ui.book.get_global_rect()
	var tag := _node("GearTag").get_global_rect()
	if _panel().visible and (window.intersects(folio.merge(tag) if ui.spread else folio) or drive.view.windows.folio_rests() \
			or window.encloses(Rect2(folio.end.x, tag.position.y, tag.end.x - folio.end.x, tag.size.y))):
		return "gear %s, %.2f out: the ground %s over the folio %s, resting %s" % [ui.gear_open, ui._slide, window, folio, drive.view.windows.folio_rests()]
	return ""


## Where the tag can be pressed: its middle, or what the ground leaves of it.
func _tag_shown() -> Vector2:
	var tag := _node("GearTag").get_global_rect()
	var folio := ui.book.get_global_rect()
	for part: float in [0.5, 0.25, 0.75, 0.01, 0.99]:
		var at := Vector2(lerpf(folio.end.x, tag.end.x, part), tag.get_center().y)
		if not _panel().covers(at):
			return at
	return tag.get_center()


## Presses the tag and lets the page go all its way in `steps`, never under the ground.
func _press_and_slide(steps: int) -> String:
	ui.set_process(false)
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	var failure := await _slide_on(steps)
	ui.set_process(true)
	return failure


func _slide_on(steps: int) -> String:
	for step in steps:
		await _pass(Inventory.SLIDE_SECONDS / steps * 1.01)
		var covered := _covered()
		if covered != "":
			return "step %d of %d: %s" % [step + 1, steps, covered]
	return ""


## The width of the ground is the screen's alone: the same with the gear page away, on its way, out and in
## place of the bag page, wherever the two windows stand, and after a piece is taken. So the goods stay
## under the pointer (GEAR-08): what is left keeps its place, and the next click takes the piece shown there.
func _goods_stay() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	for row: Variant in ui.bag.rows.filter(func(row: Variant) -> bool: return not row.equipped):
		_drag(_center("Item%d" % row.id), _world_side())
		await _frame()
	if _panel().loot.rows.size() < 6:
		return "only %d pieces on the ground" % _panel().loot.rows.size()
	for screen: Vector2i in [Vector2i(770, 615), Vector2i(960, 615), Vector2i(1360, 820), Vector2i(1440, 900), Vector2i(1920, 1080)]:
		await _show_on(screen)
		await _put_back()
		var wide := _panel().window.size.x
		# The ground's distance from the folio, how far the folio is carried, and whether the tag is pressed.
		for case: Array in [[INF, 0.0, false], [INF, 0.0, true], [10.0, 0.0, false], [10.0, 0.0, true], [38.0, 0.0, false], [-120.0, 0.0, false], [INF, 180.0, true]]:
			if failure != "":
				break
			await _put_back()
			ui._offset = Vector2(case[1], 0)
			ui._layout()
			if case[0] != INF:
				_panel()._home = Vector2(ui.book.get_global_rect().end.x + case[0], 136)
				_panel()._layout()
			await _frame()
			var widths := [_panel().window.size.x]
			var out: bool = case[2] and not drive.view.windows.folio_rests()
			if case[2]:
				ui.set_process(false)
				drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
				for step in 4:
					await _pass(Inventory.SLIDE_SECONDS * 0.26)
					widths.append(_panel().window.size.x)
				ui.set_process(true)
			var order: Array = _panel().loot.rows.map(func(row: Variant) -> int: return row.id)
			order.sort_custom(func(a: int, b: int) -> bool: return _loot_at(a).x < _loot_at(b).x)
			var shown := {}
			for id: int in order:
				shown[id] = _loot_at(id)
			var taken: int = _sent("pick_up").size()
			for id: int in [order[1], order[2]]:
				_motion(shown[id])
				_left(shown[id], true)
				_left(shown[id], false)
				await _frame()
				widths.append(_panel().window.size.x)
			var asked: Array = _sent("pick_up").slice(taken).map(func(entry: Array) -> int: return entry[1])
			var moved := order.slice(3).filter(func(id: int) -> bool: return _loot_at(id) != shown[id])
			if asked != [order[1], order[2]] or not moved.is_empty() or widths.any(func(width: float) -> bool: return width != wide) \
					or out != ui.gear_open:
				failure = "%s, %s: clicked %s, took %s, moved %s, widths %s not %s, gear %s" % [screen, case, order.slice(1, 3), asked, moved, widths, wide, ui.gear_open]
			await _put_back()
			for row: Variant in ui.bag.rows.filter(func(row: Variant) -> bool: return not row.equipped):
				_drag(_center("Item%d" % row.id), _world_side())
				await _frame()
	await _show_on(Driver.game_window())
	return failure


## Nor does opening or closing the bag with Tab move the goods or the window (GEAR-11): standing alone it
## has the place and the columns it has beside the folio. The goods all lie on the ground from the case before.
func _tab_moves_nothing() -> String:
	var failure := await _open_ground()
	if failure != "" or _panel().loot.rows.size() < 6:
		return "%s: %d pieces on the ground" % [failure, _panel().loot.rows.size()]
	for screen: Vector2i in [Vector2i(1360, 820), Vector2i(1440, 900), Vector2i(1280, 720), Vector2i(960, 615)]:
		await _show_on(screen)
		var beside := _lies()
		for open: bool in [false, true]:
			drive.tap(KEY_TAB)
			await _frame()
			var lies := _lies()
			if ui.book.visible != open or not _panel().visible or lies != beside:
				failure = "%s, folio %s: %s, with the folio open %s" % [screen, ui.book.visible, lies, beside]
				break
		if failure != "":
			break
	await _show_on(Driver.game_window())
	return failure


## Where the window stands and where each thing in it is seen.
func _lies() -> Array:
	return [_panel().window.get_global_rect()] + _panel().loot.rows.map(func(row: Variant) -> Array: return [row.id, _loot_at(row.id)])


## GEAR-05: a tag that can be seen beside the ground works, however little of it shows, pressed and with
## a piece held over it, and the swap moves neither window. A ground below the tag is no hindrance.
func _tag_in_sight() -> String:
	var failure := await _open_ground()
	var tried := 0
	for screen: Vector2i in [Vector2i(770, 615), Vector2i(960, 615), Vector2i(1360, 820)]:
		await _show_on(screen)
		for gap: int in [1, 2, 12, 22, 32, 42, 46]:
			for below: float in [0.0, 200.0]:
				for held: bool in [false, true]:
					if failure != "":
						break
					await _put_back()
					_panel()._home = Vector2(ui.book.get_global_rect().end.x + gap, 136.0 + below)
					_panel()._layout()
					await _frame()
					await _frame()
					var window := _panel().window.get_global_rect()
					var tag := _node("GearTag").get_global_rect()
					var folio := ui.book.get_global_rect()
					var shown := Vector2(folio.end.x + (0.5 if window.position.y < tag.end.y else 20.0), tag.get_center().y)
					var how := "%s, gap %s, ground %s, held %s" % [screen, gap, window, held]
					if window.position.x != folio.end.x + gap:
						return "%s: not beside %s" % [how, folio]
					tried += 1
					if held:
						var from := _center("Item%d" % _wearable("body").id)
						_motion(from)
						_left(from, true)
						_motion(shown)
						ui.set_process(false)
						await _pass(Inventory.TAG_DWELL)
						ui.set_process(true)
						await _frame()
						if not ui.gear_open or ui._drag_id == 0:
							failure = "gear %s, in the hand %d" % [ui.gear_open, ui._drag_id]
						drive.tap(KEY_ESCAPE)
						_left(shown, false)
						await _frame()
					else:
						for out: bool in [true, false]:
							drive.click(MOUSE_BUTTON_LEFT, shown)
							await _frame()
							if failure == "" and (ui.gear_open != out or ui.spread or _node("BagPage").visible == out \
									or _panel().window.get_global_rect() != window or _node("GearTag").get_global_rect() != tag):
								failure = "wanted out %s: gear %s, both %s, ground %s" % [out, ui.gear_open, ui.spread, _panel().window.get_global_rect()]
					if failure == "" and ui.gear_open:
						failure = "the page stayed"
					if failure != "":
						failure = "%s: %s" % [how, failure]
	await _put_back()
	await _show_on(Driver.game_window())
	if failure == "":
		failure = await _tag_out_of_reach()
	await _put_back()
	return failure if failure != "" or tried == 84 else "%d tried" % tried


## The ground over all of the tag, beside the folio, puts a swapped page away. A folio under the ground
## rests, and its tag takes no piece and promises nothing, though it shows.
func _tag_out_of_reach() -> String:
	var end := ui.book.get_global_rect().end.x
	for gap: int in [12, 0]:
		_panel()._home = Vector2(end + gap, 136)
		_panel()._layout()
		await _frame()
		if gap == 12:
			drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
			await _frame()
		if ui.gear_open != (gap == 12) or ui.spread or drive.view.windows.folio_rests():
			return "gap %d: gear %s, both %s, resting %s" % [gap, ui.gear_open, ui.spread, drive.view.windows.folio_rests()]
	await _put_back()
	var from := _center("Item%d" % _wearable("body").id)
	_motion(from)
	_left(from, true)
	_motion(_center("GearTag"))
	var lit := _node("GearTag").modulate
	_panel()._home = Vector2(8, 136)
	_panel()._layout()
	await _pass(Inventory.TAG_DWELL)
	_motion(_center("GearTag") + Vector2.ONE)
	if lit != Inventory.Chrome.GearTag.RECEIVING or ui.gear_open or _node("GearTag").modulate == lit or ui._hint().contains("装備の頁が開く"):
		return "under the ground: gear %s, the tag %s then %s, told %s" % [ui.gear_open, lit, _node("GearTag").modulate, ui._hint()]
	drive.tap(KEY_ESCAPE)
	_left(ui._pointer, false)
	return ""


## GEAR-06 and GEAR-07: on a screen that grew at once, pages that fit side by side stay out, and the
## ground is as high and as wide as one opened there.
func _another_screen() -> String:
	var failure := await _open_ground()
	for case: Array in [[Vector2i(1360, 820), Vector2i(1920, 1080), true], [Vector2i(1360, 820), Vector2i(2560, 1440), true],
			[Vector2i(1360, 820), Vector2i(1366, 768), true], [Vector2i(1360, 820), Vector2i(1440, 900), true],
			[Vector2i(1360, 500), Vector2i(1360, 820), false], [Vector2i(1920, 1080), Vector2i(1360, 820), true]]:
		if failure != "":
			break
		await _show_on(case[0])
		await _put_back()
		if case[2]:
			failure = await _gear()
		await _show_on(case[1])
		var left := [ui.gear_open, ui.spread, _panel().window.get_global_rect(), _panel()._scroll.size, _panel()._grid.columns]
		await _put_back()
		_panel().close()
		await _frame()
		_panel().open_for(LootPanel.GROUND)
		await _frame()
		if case[2] and failure == "":
			failure = await _gear()
		await _frame()
		var fresh := [ui.gear_open, ui.spread, _panel().window.get_global_rect(), _panel()._scroll.size, _panel()._grid.columns]
		if failure == "" and (left != fresh or ui.spread != case[2]):
			failure = "%s to %s: %s, opened there %s" % [case[0], case[1], left, fresh]
	await _put_back()
	await _show_on(Driver.game_window())
	return failure


## What the page does by itself, or the screen does to it, never brings the folio or its tag under the
## ground while the page is out or on its way: looked at in every step, on narrow and wide screens,
## wherever the player had put the two, with the way broken into by another size of the screen, by
## the grip and by a piece held over the tag. Both stay where the player put them, and a page that
## came by way of another size stands as one opened there.
func _never_under_the_ground() -> String:
	var failure := await _open_ground()
	var panel := _panel()
	var tried := 0
	var screens: Array[Vector2i] = [Vector2i(420, 525), Vector2i(580, 615), Vector2i(770, 615), Vector2i(960, 615), Vector2i(1360, 820), Vector2i(1920, 1080)]
	# The folio and the ground from their own places: as they are, one or both moved, crossed over, and
	# crossed so close that the ground cannot take its whole width back.
	for moved: Array in [[0.0, Vector2.INF], [180.0, Vector2.INF], [0.0, Vector2(540, 196)], [700.0, Vector2(20, 300)], [430.0, Vector2(8, 136)]]:
		for screen in screens:
			for breaks: String in ["", "size", "grip", "held"]:
				await _show_on(screen)
				await _put_back()
				panel._home = moved[1]
				panel._layout()
				ui._offset = Vector2(moved[0], 0)
				ui._layout()
				await _frame()
				if _covered() != "":
					# Here the player's own places lie over each other.
					continue
				tried += 1
				failure = await _breaks_in(breaks, screens[(screens.find(screen) + 1 + tried % 5) % 6])
				if failure == "" and breaks != "grip" and (ui._offset != Vector2(moved[0], 0) or panel._home != moved[1]):
					failure = "the player's places became %s and %s" % [ui._offset, panel._home]
				if failure != "":
					await _put_back()
					await _show_on(Driver.game_window())
					return "moved %s on %s, %s: %s" % [moved, screen, breaks, failure]
	await _show_on(Driver.game_window())
	await _put_back()
	return "" if tried == 84 else "%d tried" % tried


func _breaks_in(breaks: String, other: Vector2i) -> String:
	var grip := Vector2.ZERO
	ui.set_process(false)
	if breaks == "held":
		var from := _center("Item%d" % _wearable("body").id)
		_motion(from)
		_left(from, true)
		_motion(_tag_shown())
		await _pass(Inventory.TAG_DWELL)
	else:
		drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
	if not ui.gear_open:
		return "the page did not come"
	var failure := await _way(0.4)
	match breaks if failure == "" else "":
		"size":
			root.size = other
			await _frame()
		"grip":
			grip = _center("StitchGrip")
			_motion(grip)
			_left(grip, true)
	for step in 4:
		if failure == "":
			if grip != Vector2.ZERO:
				grip.x += 16.0
				_motion(grip)
			failure = await _way(0.2)
	if grip != Vector2.ZERO:
		_left(grip, false)
	if failure == "":
		failure = await _way(0.2)
	if breaks == "size" and failure == "":
		# As it stands when it is opened here. Pages that would show side by side here have stayed out.
		if not ui.gear_open:
			drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
			if ui.spread:
				return "came to %s without the gear page, which slides out there" % other
			drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
			ui.gear_open = false
			ui._layout()
		var places := [ui.gear_open, ui.spread, ui.book.position, ui.book.scale, _panel().window.get_global_rect()]
		if ui.gear_open:
			ui.gear_open = false
			ui._slide = 0.0
			ui._layout()
			ui._show_gear(true)
			await _pass(Inventory.SLIDE_SECONDS)
		var fresh := [ui.gear_open, ui.spread, ui.book.position, ui.book.scale, _panel().window.get_global_rect()]
		if places != fresh:
			failure = "came to %s as %s, opened there it is %s" % [other, places, fresh]
	var out := ui.gear_open
	if breaks == "held":
		drive.tap(KEY_ESCAPE)
		_left(ui._pointer, false)
	elif failure == "" and ui.gear_open:
		drive.click(MOUSE_BUTTON_LEFT, _tag_shown())
	for step in 5:
		if failure == "":
			failure = await _way(0.21)
	ui.set_process(true)
	if failure == "" and (ui.gear_open or ui._slide > 0.0):
		return "the page did not go away"
	# Nor does the ground take the room back over the folio once the page is away.
	return failure if failure != "" or not out else _covered()


## A part of the page's way. While it is out or going, nothing may lie over the folio.
func _way(part: float) -> String:
	await _pass(Inventory.SLIDE_SECONDS * part)
	return _covered() if ui.gear_open or ui._slide > 0.0 else ""


func _wearable(slot: String) -> Variant:
	for row: Variant in ui.bag.rows:
		if row.slot == slot and not row.equipped and row.offers(BagContract.EQUIP):
			return row
	return null


## The ways the reviews of this page found to bring the ground over the tag, by their names there.
func _review_cases() -> String:
	var failure := await _open_ground()
	for case: Callable in [_gear_02_carried_and_wide, _gear_02_ground_near_one_page, _gear_02_shrunk_after_opening, _gear_02_crossed, _gear_04_grip_on_the_way]:
		if failure == "":
			var issued: int = drive.view.port.issued.size()
			failure = await case.call()
			ui.set_process(true)
			if failure == "":
				failure = _covered()
			if failure == "" and ui.gear_open:
				failure = await _gear(false)
			if failure == "" and drive.view.port.issued.size() != issued:
				failure = "sent %s" % [drive.view.port.issued.slice(issued)]
			if failure != "":
				failure = "%s: %s" % [case.get_method(), failure]
			await _put_back()
	await _show_on(Driver.game_window())
	return failure


func _gear_02_carried_and_wide() -> String:
	await _show_on(Vector2i(1920, 820))
	await _carry_folio(88.0)
	var failure := await _press_and_slide(4)
	await _show_on(Vector2i(1440, 820))
	return failure


func _gear_02_ground_near_one_page() -> String:
	await _show_on(Vector2i(770, 615))
	await _carry_ground(Vector2(540.0 - _panel().window.position.x, 0))
	var failure := await _press_and_slide(4)
	if failure == "" and not ui.gear_open:
		failure = "the page did not come"
	await _show_on(Vector2i(1360, 820))
	return failure


func _gear_02_shrunk_after_opening() -> String:
	await _show_on(Vector2i(1360, 820))
	await _carry_folio(180.0)
	var failure := await _press_and_slide(4)
	if failure == "" and (not ui.gear_open or ui.spread):
		failure = "gear %s, both %s" % [ui.gear_open, ui.spread]
	await _show_on(Vector2i(960, 615))
	return failure


func _gear_02_crossed() -> String:
	for screen: Vector2i in [Vector2i(1360, 820), Vector2i(1920, 820)]:
		await _put_back()
		await _show_on(screen)
		await _carry_folio(544.0)
		await _carry_ground(Vector2(60.0 - _panel().window.position.x, 0))
		if absf(_panel().window.position.x - 60.0) > 1.0 or ui.book.position.x < _panel().window.get_rect().end.x or _covered() != "":
			return "%s: they start at %s and %s" % [screen, _panel().window.position, ui.book.position]
		ui.set_process(false)
		drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
		await _pass(0.05)
		root.size = Vector2i(1360, 820)
		await _frame()
		var failure := await _way(0.25)
		var was := ui.gear_open
		drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
		if failure != "" or ui.gear_open == was:
			return "%s: %s, gear %s" % [screen, failure, ui.gear_open]
		await _pass(Inventory.SLIDE_SECONDS)
	return ""


func _gear_04_grip_on_the_way() -> String:
	await _show_on(Vector2i(1360, 820))
	ui.set_process(false)
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	var failure := await _way(0.5)
	var grip := _center("StitchGrip")
	_motion(grip)
	_left(grip, true)
	for step in 4:
		grip.x += 16.0
		_motion(grip)
		failure = await _way(0.0625) if failure == "" else failure
	_left(grip, false)
	for step in 4:
		failure = await _way(0.1) if failure == "" else failure
	return failure


## Where the ground is in the way, a piece held over the tag brings the gear page in place of the bag
## page and goes on to the part it is let go on. A ground put over both pages by hand, and a ground
## opened under them, sends the gear page away at once.
func _parked_and_carried() -> String:
	var failure := await _open_ground()
	await _carry_ground(Vector2(540.0 - _panel().window.position.x, 0))
	var piece: Variant = _wearable("body")
	var tag := _node("GearTag").get_global_rect()
	ui.set_process(false)
	var from := _center("Item%d" % piece.id)
	_motion(from)
	_left(from, true)
	_motion(tag.get_center())
	await _pass(Inventory.TAG_DWELL)
	if failure == "" and (not ui.gear_open or ui.spread or ui._drag_id != piece.id or not ui._cursor.visible \
			or _node("GearTag").get_global_rect() != tag or _covered() != ""):
		failure = "held: gear %s, both %s, in the hand %d, the tag %s, %s" % [ui.gear_open, ui.spread, ui._drag_id, _node("GearTag").get_global_rect(), _covered()]
	_motion(_center("Socket_body"))
	_left(_center("Socket_body"), false)
	await _pass(Inventory.SLIDE_SECONDS)
	ui.set_process(true)
	await _frame()
	if failure == "" and (ui.bag.worn("body") == null or ui.bag.worn("body").id != piece.id or not ui.gear_open):
		failure = "let go on the chest: worn %s, gear %s" % [ui.bag.worn("body"), ui.gear_open]
	ui._send(piece.id, BagContract.UNEQUIP)
	await _frame()
	await _put_back()
	for way: String in ["by hand", "opened"]:
		if failure != "":
			break
		if way == "opened":
			_panel().close()
			await _frame()
			await _carry_folio(180.0)
		failure = await _gear()
		if failure == "" and not ui.spread:
			failure = "%s: both pages do not show" % way
		if way == "opened":
			_panel().open_for(LootPanel.GROUND)
			await _frame()
		else:
			await _carry_ground(Vector2(-300, 0))
		await _frame()
		if failure == "" and (ui.gear_open or ui.spread or not _node("BagPage").visible):
			failure = "%s: gear %s, both %s" % [way, ui.gear_open, ui.spread]
		await _put_back()
	return failure


## GEAR-01: at the screen's edge the folio moves under a piece that rests on the tag. Let go without
## having been carried on, it is not worn, whatever part has come under it, and the page goes back.
func _still_where_it_opened() -> String:
	var failure := await _open_ground()
	_panel().close()
	await _frame()
	await _carry_folio(761.0)
	var piece: Variant = _wearable("body")
	var from := _center("Item%d" % piece.id)
	var at := _node("GearTag").get_global_rect().position + Vector2(25.5, 81)
	var issued: int = drive.view.port.issued.size()
	ui.set_process(false)
	_motion(from)
	_left(from, true)
	_motion(at)
	await _pass(Inventory.TAG_DWELL)
	await _pass(Inventory.SLIDE_SECONDS)
	var opened := ui.gear_open
	var under := ui._slot_under_pointer()
	_left(at, false)
	await _pass(Inventory.SLIDE_SECONDS)
	ui.set_process(true)
	await _frame()
	var row: Variant = ui.bag.row(piece.id)
	if failure == "" and (not opened or under != "body" or ui.gear_open or drive.view.port.issued.size() != issued or row == null or row.equipped):
		failure = "opened %s over '%s', then open %s, sent %s" % [opened, under, ui.gear_open, drive.view.port.issued.slice(issued)]
	await _put_back()
	return failure


## The narrowest rooms in which the ground stands beside the folio stay what they were before the
## tag: the folio shrinks by the tag's width at most. Where both pages do not fit beside the ground
## the tag changes them over, and a ground opened beside both pages leaves the bag page.
func _tag_between_widths() -> String:
	var failure := await _open_ground()
	var full: float = Inventory.LEFT_PAGE_WIDTH + 44.0
	# The folio's page with its margins, and the narrowest ground beside it.
	var first := full + 32.0 + _panel().least_width()
	for case: Array in [[first - 1.0, false], [first, true], [first + 20.0, true], [first + 40.0, true], [first + 41.0, true], [1067.0, true]]:
		if failure != "":
			break
		for part: Control in [ui, _panel()]:
			part.size = Vector2(case[0], 820)
		for step in 2:
			await _frame()
		for out: bool in [true, false]:
			var beside := not _panel().window.get_global_rect().intersects(ui.book.get_global_rect())
			if beside != case[1] or drive.view.windows.folio_rests() == beside or ui.spread \
					or ui.book.scale.x < full / (full + 41.0) - 0.01 or (case[0] >= first + 41.0 and ui.book.scale.x != 1.0):
				failure = "%s wide: beside %s, folio %s scale %s, ground %s" % [case[0], beside, ui.book.get_global_rect(), ui.book.scale,
						_panel().window.get_global_rect()]
			elif beside:
				failure = await _gear(out)
			if failure != "":
				break
	if failure == "":
		# Both pages fit at this width only without the ground.
		_panel().close()
		await _frame()
		failure = await _gear()
		if failure == "" and not ui.spread:
			failure = "both pages do not fit without the ground"
		_panel().open_for(LootPanel.GROUND)
		await _frame()
		if failure == "" and (ui.gear_open or not _node("BagPage").visible):
			failure = "opening the ground left the gear page"
	for part: Control in [ui, _panel()]:
		part.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	return failure


func _down_and_up() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	var panel := _panel()
	if panel.resting or panel.window.get_global_rect().intersects(ui.book.get_global_rect()):
		return "beside the folio: resting %s, %s" % [panel.resting, panel.window.get_global_rect()]
	var row: Variant = _small()
	var over := panel._scroll.get_global_rect().get_center()
	_motion(_center("Item%d" % row.id))
	_left(_center("Item%d" % row.id), true)
	_motion(over)
	await _frame()
	if panel.window.self_modulate == Color.WHITE or not panel.resting:
		return "the ground does not show that it takes the thing"
	_left(over, false)
	await _frame()
	if ui.bag.row(row.id) != null or _laid().size() != 1 or _laid()[0].name != row.name \
			or panel.window.self_modulate != Color.WHITE:
		return "put down: bag %s, ground %d" % [ui.bag.row(row.id), panel.loot.rows.size()]
	if not await _shot("ground_put_down"):
		return "capture"
	# Up again into the very cell, with the pending cell shown on the way.
	var id: int = _laid()[0].id
	var cell: Vector2i = _free_cells()[0]
	_motion(_loot_at(id))
	_left(_loot_at(id), true)
	_motion(_tray_at(cell))
	await _frame()
	if ui._overlay.drag_preview.get("pos") != cell or not ui._cursor.visible or _sent("pick_up").slice(-1)[0][1] == id:
		return "on the way: %s, cursor %s" % [ui._overlay.drag_preview, ui._cursor.visible]
	if not await _shot("ground_drag_up"):
		return "capture"
	_left(_tray_at(cell), false)
	await _frame()
	var back: Array = ui.bag.rows.filter(func(each: Variant) -> bool: return each.cell == cell and each.name == row.name)
	if back.size() != 1 or not _laid().is_empty() or not panel.visible or ui._cursor.visible:
		return "taken up: %s, ground %d" % [back.size(), panel.loot.rows.size()]
	return "" if _sent("move_to").is_empty() else "something walked: %s" % [_sent("move_to")]


## A drop beside the cells, half over the edge or onto a taken cell takes nothing up.
func _where_nothing_happens() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	var row: Variant = _small()
	_drag(_center("Item%d" % row.id), _panel()._scroll.get_global_rect().get_center())
	await _frame()
	var id: int = _laid()[0].id
	var taken: int = _sent("pick_up").size()
	for to: Vector2 in [_center("Footer"), _world_side(), _panel()._foot.get_global_rect().get_center()]:
		_drag(_loot_at(id), to)
		await _frame()
		if _sent("pick_up").size() != taken or _panel().loot.row(id) == null or ui._cursor.visible:
			return "let go at %s: %s" % [to, _sent("pick_up").slice(taken)]
	# Grabbed by its lower half and let go on the first row, a tall thing would begin above the tray.
	# The world reads (-1, -1) as anywhere, so no cell off the tray is ever sent.
	var tall: Variant = null
	for each: Variant in ui.bag.rows:
		if not each.equipped and each.size.y >= 2:
			tall = each
	_drag(_center("Item%d" % tall.id), _panel()._scroll.get_global_rect().get_center())
	await _frame()
	var heavy: int = _panel().loot.rows.filter(func(each: Variant) -> bool: return each.size.y >= 2)[0].id
	var foot := _loot_at(heavy) + Vector2(0, (tall.size.y - 1) * 0.5 * ui.CELL)
	_drag(foot, _tray_at(Vector2i(0, 0)))
	await _frame()
	if _sent("pick_up").size() != taken or _panel().loot.row(heavy) == null:
		return "above the tray: %s" % [_sent("pick_up").slice(taken)]
	# A plain click takes each up again, wherever it fits.
	for each: int in [heavy, id]:
		var at := _loot_at(each)
		_motion(at)
		for pressed: bool in [true, false]:
			_left(at, pressed)
			await _frame()
	return "" if _laid().is_empty() and _sent("pick_up").size() == taken + 2 else "clicks left %s" % [_panel().loot.rows.size()]


## Where the button is let go counts, not the last cell the pointer was seen over.
func _let_go_elsewhere() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	_drag(_center("Item%d" % _small().id), _panel()._scroll.get_global_rect().get_center())
	await _frame()
	var id: int = _laid()[0].id
	var taken: int = _sent("pick_up").size()
	var cells := _free_cells()
	for to: Vector2 in [_center("Footer"), _tray_at(cells[1])]:
		_motion(_loot_at(id))
		_left(_loot_at(id), true)
		_motion(_tray_at(cells[0]))
		_left(to, false)
		await _frame()
		if to == _center("Footer") and _sent("pick_up").size() != taken:
			return "let go beside the cells: %s" % [_sent("pick_up").slice(taken)]
	return "" if ui.bag.rows.any(func(row: Variant) -> bool: return not row.equipped and row.cell == cells[1]) \
			else "let go on %s: %s" % [cells[1], _sent("pick_up").slice(taken)]


## The folio's menu opens over the ground window, and every slot in it can be clicked.
func _menu_over_the_ground() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	root.size = Vector2i(800, 600)
	await _frame()
	await _frame()
	var usable: Variant = null
	for row: Variant in ui.bag.rows:
		if row.offers(BagContract.USE) and (usable == null or row.cell.x > usable.cell.x):
			usable = row
	drive.click(MOUSE_BUTTON_RIGHT, _center("Item%d" % usable.id))
	await _frame()
	if not _button("ホットバーに登録"):
		return "no slot list"
	await _frame()
	var slot: Control = ui.menu._sub_box.find_children("*", "Button", true, false)[5]
	var at := slot.get_global_rect().end - Vector2(6, 6)
	if not _panel().covers(at):
		return "the slot list %s is not over the ground %s" % [slot.get_global_rect(), _panel().window.get_global_rect()]
	if ui.hotbar.bound[5] == usable.id:
		return "slot 6 already holds the thing"
	drive.click(MOUSE_BUTTON_LEFT, at)
	await _frame()
	var bound: bool = ui.hotbar.bound[5] == usable.id
	root.size = Driver.game_window()
	await _frame()
	await _frame()
	if not bound or ui.menu.visible or ui.get_index() > drive.view.loot.get_index():
		return "slot 6 clicked: %s, menu %s" % [ui.hotbar.bound, ui.menu.visible]
	return ""


## G and the window mean the same thing in one frame, whichever comes first: it is taken once, and
## nobody says it could not be. What is taken all at once after G is only what G left.
func _g_and_the_window_at_once() -> String:
	var panel := _panel()
	for how: String in ["G, let go", "let go, G", "G, click", "click, G", "G, take all", "take all, G"]:
		var failure := await _open_ground()
		if failure != "":
			return failure
		_drag(_center("Item%d" % _small().id), panel._scroll.get_global_rect().get_center())
		await _frame()
		await _frame()
		var id: int = _laid()[0].id if _laid().size() == 1 else 0
		if drive.view.pickup.target != id:
			drive.tap(KEY_X)
		if id == 0 or drive.view.pickup.target != id:
			return "%s: G means %d, %d things lie there" % [how, drive.view.pickup.target, panel.loot.rows.size()]
		var at := _loot_at(id)
		var sent: int = _sent("pick_up").size()
		_motion(at)
		if how.contains("let go"):
			_left(at, true)
			_motion(_tray_at(_free_cells()[0]))
		for step in how.split(", "):
			match step:
				"G":
					drive.tap(KEY_G)
				"let go":
					_left(_tray_at(_free_cells()[0]), false)
				"click":
					drive.click(MOUSE_BUTTON_LEFT, at)
				"take all":
					panel.take_all()
		var told: String = ui._footer.text + panel._foot.text
		await _frame()
		var asked: Array = _sent("pick_up").slice(sent).map(func(entry: Array) -> int: return entry[1])
		asked.sort()
		var all := [_anchor, id]
		all.sort()
		if asked != (all if how.contains("take all") else [id]) or panel.visible == how.contains("take all"):
			return "%s: sent %s" % [how, _sent("pick_up").slice(sent)]
		if told.contains("拾えな"):
			return "%s: told %s" % [how, told]
	return ""


## What is worn comes off first.
func _worn() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	var piece: Variant = null
	for row: Variant in ui.bag.rows:
		if row.offers(BagContract.EQUIP):
			piece = row
	drive.click(MOUSE_BUTTON_LEFT, _center("Item%d" % piece.id))
	ui._send(piece.id, BagContract.EQUIP)
	await _frame()
	failure = await _gear()
	if failure != "":
		return failure
	for to: Vector2 in [_panel()._scroll.get_global_rect().get_center(), _world_side()]:
		ui._notify("")
		_drag(_center("Socket_%s" % piece.slot), to)
		await _frame()
		if ui.bag.worn(piece.slot) == null or not _laid().is_empty() or not ui._footer.text.contains("外してから"):
			return "worn: %s, told %s" % [ui.bag.worn(piece.slot), ui._footer.text]
	return ""


## Opened once, the ground stays as the folio closes and opens. Closed, it does not come back by
## itself.
func _stays_until_closed() -> String:
	var failure := await _open_ground()
	if failure != "":
		return failure
	for open: bool in [false, true]:
		drive.tap(KEY_TAB)
		await _frame()
		if not _panel().visible or ui.book.visible != open:
			return "folio %s, ground %s" % [ui.book.visible, _panel().visible]
	drive.click(MOUSE_BUTTON_LEFT, _panel().find_child("CloseButton", true, false).get_global_rect().get_center())
	await _frame()
	if _panel().visible or not ui.book.visible:
		return "×: ground %s, folio %s" % [_panel().visible, ui.book.visible]
	drive.tap(KEY_TAB)
	await _frame()
	drive.tap(KEY_TAB)
	await _frame()
	return "" if not _panel().visible else "the ground came back by itself"


## Esc closes the window over the ground first and the folio next. R takes all, as the button says,
## beside the folio as well as alone, and does not turn the view.
func _keys() -> String:
	var panel := _panel()
	for beside: bool in [true, false]:
		var failure := await _open_ground()
		if failure != "":
			return failure
		if not beside:
			drive.tap(KEY_TAB)
			await _frame()
		var cap: Control = panel._take_all.get_node("KeycapRow").get_child(1)
		if ui.book.visible != beside or not cap.is_visible_in_tree():
			return "folio %s, R is shown %s" % [ui.book.visible, cap.is_visible_in_tree()]
		var sent: int = _sent("pick_up").size()
		var lay: int = panel.loot.rows.size()
		drive.hold(KEY_R, true)
		# The window closes under the key, which is still down.
		await _frame()
		var held := PressOrder.pressed("explore_tilt_up")
		drive.hold(KEY_R, false)
		if held or _sent("pick_up").size() != sent + lay or panel.visible:
			return "R beside the folio %s: the view turns %s, sent %s" % [beside, held, _sent("pick_up").slice(sent)]
	var failure := await _open_ground()
	if failure != "":
		return failure
	for left: Array in [[false, true], [false, false]]:
		drive.tap(KEY_ESCAPE)
		await _frame()
		if [panel.visible, ui.book.visible] != left:
			return "Esc: ground %s, folio %s" % [panel.visible, ui.book.visible]
	return ""
