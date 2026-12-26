extends SceneTree
## The loot window over the played exploration scene: in the place of the scene's own, with the
## scene's bag, camera and status lines. The body and the ground are stand-ins, so that they hold
## things of every size; the pieces have the looks and numbers the real supplies have.
## With --capture it also draws the window for inspection, at the usual size and in narrow ones.
const Driver := preload("res://explore/tests/driver.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WorldPort := preload("res://explore/world_port.gd")
const Panel_ := preload("loot_panel.gd")
const Bodies := preload("loot_bodies.gd")
const RowsTest := preload("loot_rows_test.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const BEETLE := 5
## Windows with room beside the folio's one page for all columns, for some, and for none.
const NARROW := {"loot_narrow_beside": [Vector2i(800, 600), 8], "loot_narrow_shrunk": [Vector2i(600, 1000), 4],
	"loot_narrow_over": [Vector2i(520, 550), 8]}

var drive: Driver
var ui: Panel_
var world := Bodies.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var texts := WorldPort.definitions()
	drive = Driver.new(self, GocchaExplore.expedition(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M,
			texts[0], texts[1], texts[2], texts[3], texts[4]).world)
	await _frame()
	await Runner.run(self, [_prepare, _nothing_below, _keys, _compared, _menu, _left_behind, _beside_folio, _narrow, _ground, _told_outside],
			func() -> void: await drive.dispose(),
			func(count: int) -> String:
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_LOOT_SCENE_TEST_OK")
				return "loot in the scene: %d cases" % count)


func _frame() -> void:
	drive.frame(0)
	await process_frame
	await process_frame


func _shot(tag: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % tag) == OK


func _at(id: int) -> Vector2:
	return ui.find_child("Loot%d" % id, true, false).get_global_rect().get_center()


func _hover(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui._process(0.0)


func _orders() -> Array:
	return drive.view.port.issued.filter(func(command: Array) -> bool: return command[0] in ["move_to", "attack", "pick_up", "use_stairs"])


static func _piece(id: int) -> Dictionary:
	return {21: RowsTest.good_row(21, {"name": "鉄製の鱗鎧", "weight_g": 10000, "slot": "body", "identified": true,
			"description": "厚さ 0.88 mm　硬さ 60", "appearance": "scale_armor", "gear_stats": {"thickness": 88, "hardness": 60}, "width": 3, "height": 2}),
	22: RowsTest.good_row(22, {"weight_g": 1400, "height": 5, "description": "未鑑定：鑑定・鑑定の巻物・装備で正体が判明"}),
	23: RowsTest.good_row(23, {"name": "薬草軟膏", "count": 2, "weight_g": 600, "slot": "", "identified": true,
			"description": "体力を 12 回復", "appearance": "salve", "actions": ["take", "take_use"], "width": 1, "height": 1}),
	24: RowsTest.good_row(24, {"name": "鉄製の剣", "weight_g": 1200, "identified": true, "description": "勢い 30　硬さ 60　間合い 1.5 m",
			"appearance": "sword", "gear_stats": {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}, "height": 3}),
	25: RowsTest.good_row(25, {"name": "銀の指輪", "weight_g": 6, "slot": "", "identified": true, "appearance": "silver_ring",
			"actions": ["take"], "height": 1}),
	26: RowsTest.good_row(26, {"name": "鑑定の巻物", "weight_g": 100, "slot": "", "identified": true, "appearance": "scroll_identify",
			"actions": ["take"], "height": 1})}[id]


## The supplies are taken and the identified armor is worn, so the window compares with real gear.
func _prepare() -> String:
	var view := drive.view
	var stuck := drive.gather()
	if stuck != "":
		return stuck
	for row: Dictionary in view.port.objects.bag.items:
		if row.slot == "body" and row.actions.has(BagContract.EQUIP):
			if view.port.bag_action(row.observed_id, BagContract.EQUIP) != "":
				return "could not wear %s" % row.name
			break
	world.objects = view.port.objects.duplicate(true)
	world.add(BEETLE, "鉄甲虫", [21, 22, 23, 24, 25, 26].map(_piece))
	ui = Panel_.new(world)
	var hud: Node = view.loot.get_parent()
	hud.add_child(ui)
	hud.move_child(ui, view.loot.get_index())
	view.loot.queue_free()
	view.loot = ui
	ui.feedback.connect(view.pickup.feedback.emit)
	ui.open_for(BEETLE)
	await _frame()
	if not ui.visible or not ui.bag.ok() or ui.bag.worn("body") == null:
		return "opened %s over bag %s" % [ui.visible, ui.bag.errors]
	return "" if await _shot("loot_wide") else "could not save the capture"


## Clicks, the wheel and a right drag on the window move neither the figure nor the camera.
func _nothing_below() -> String:
	var view := drive.view
	var before := [_orders().size(), view.camera.distance, view.camera.yaw, view.camera.pitch]
	for at: Vector2 in [ui._foot.get_global_rect().get_center(), ui._title.get_global_rect().get_center(), _at(21)]:
		for button: MouseButton in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_DOWN]:
			drive.click(button, at)
	drive.click(MOUSE_BUTTON_LEFT, ui._foot.get_global_rect().get_center())
	drive.click(MOUSE_BUTTON_RIGHT, ui._foot.get_global_rect().get_center())
	# As a hand clicks: frames pass before the button is let go.
	var at := _at(25)
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.pressed = pressed
		root.push_input(event, true)
		await _frame()
	var after := [_orders().size(), view.camera.distance, view.camera.yaw, view.camera.pitch]
	if after != before or world.sent != [[BEETLE, 25, "take"]]:
		return "from %s to %s, sent %s" % [before, after, world.sent]
	return ""


## R takes loot without tilting the camera it also tilts, held or repeated; Esc closes this window
## before the folio under it.
func _keys() -> String:
	var view := drive.view
	var bag: Dictionary = world.objects.bag.duplicate(true)
	world.limit(0, 0)
	var pitch: float = view.camera.pitch
	drive.hold(KEY_R, true)
	var echo := InputEventKey.new()
	echo.physical_keycode = KEY_R
	echo.pressed = true
	echo.echo = true
	Input.parse_input_event(echo)
	Input.flush_buffered_events()
	for i in 3:
		drive.frame()
	drive.hold(KEY_R, false)
	if view.camera.pitch != pitch or world.sent.size() != 2 or world.sent[1] != [BEETLE, 0, "take_all"]:
		return "R: pitch %s to %s, sent %s" % [pitch, view.camera.pitch, world.sent]
	world.objects.bag = bag
	drive.tap(KEY_TAB)
	await _frame()
	drive.tap(KEY_ESCAPE)
	if ui.visible or not view.pickup.is_bag_open():
		return "Esc left the window %s and the folio %s" % [ui.visible, view.pickup.is_bag_open()]
	drive.tap(KEY_TAB)
	ui.open_for(BEETLE)
	drive.hold(KEY_R, false)
	await _frame()
	return "" if ui.visible and not view.pickup.is_bag_open() else "could not go on"


func _compared() -> String:
	_hover(_at(21))
	if not ui.card.visible:
		return "no card"
	await _frame()
	var text := "\n".join(ui.card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
	if not text.contains("比較（装備中の") or not text.contains("厚さ"):
		return "the card says %s" % text
	return "" if await _shot("loot_compare") else "could not save the capture"


func _menu() -> String:
	drive.click(MOUSE_BUTTON_RIGHT, _at(21))
	await _frame()
	if not ui.menu.visible or world.sent.size() != 2:
		return "menu %s, sent %s" % [ui.menu.visible, world.sent]
	if not await _shot("loot_menu"):
		return "could not save the capture"
	drive.tap(KEY_ESCAPE)
	return ""


## With the load the supplies really are and cells for everything, what is too heavy stays.
func _left_behind() -> String:
	var bag: Dictionary = world.objects.bag
	var spare: int = bag.max_weight_g - bag.weight_g
	var expected_left: Array = []
	var left_g := spare
	for row: Dictionary in world.bodies[BEETLE].items:
		if row.weight_g <= left_g:
			left_g -= row.weight_g
		else:
			expected_left.append(row.observed_id)
	world.limit(bag.max_slots, spare)
	drive.tap(KEY_R)
	await _frame()
	if not ui.visible or expected_left.is_empty() or world.ids(BEETLE) != expected_left or ui._foot.text != ui.LEFT_BEHIND.too_heavy % "亡骸":
		return "left %s (expected %s), said %s" % [world.ids(BEETLE), expected_left, ui._foot.text]
	return "" if await _shot("loot_left_behind") else "could not save the capture"


## A body clicked beside the open folio: both stand side by side, and one card tells about the piece.
## The body leaves room for the folio's gear page, in or out, which takes one of its eight columns here.
func _beside_folio() -> String:
	ui.close()
	world.objects = drive.view.port.objects.duplicate(true)
	world.add(BEETLE, "鉄甲虫", [21, 22, 23, 24, 25, 26].map(_piece) + [_piece(22).merged({"observed_id": 27}, true),
			_piece(24).merged({"observed_id": 28}, true)])
	drive.tap(KEY_TAB)
	await _frame()
	ui.open_for(BEETLE)
	await _frame()
	var folio: Control = drive.view.find_child("Inventory", true, false)
	var window := ui.window.get_global_rect()
	if ui._scroll.size.y != 8 * ui.CELL or ui._grid.columns != 7 or window.intersects(folio.hotbar.get_global_rect()):
		return "%d columns, %s high, over the hotbar at %s" % [ui._grid.columns, ui._scroll.size.y, window]
	_hover(Vector2(window.position.x + 200, 20))
	await _frame()
	if not await _shot("loot_full_beside_folio"):
		return "could not save the capture"
	_hover(_at(21))
	folio.card.layout(folio.size, _at(21))
	await _frame()
	var apart: bool = not folio.book.get_global_rect().intersects(ui.window.get_global_rect())
	if not ui.visible or not folio.book.visible or not apart or not ui.card.visible or folio.card.visible:
		return "window %s, folio %s, cards %s and %s" % [ui.window.get_global_rect(), folio.book.get_global_rect(),
				ui.card.visible, folio.card.visible]
	if not await _shot("loot_beside_folio"):
		return "could not save the capture"
	drive.tap(KEY_TAB)
	await _frame()
	return ""


func _narrow() -> String:
	var fill: Array = []
	for i in 9:
		fill.append(world.bodies[BEETLE].items[i % 3].merged({"observed_id": 60 + i}, true))
	world.add(BEETLE, "鉄甲虫", fill)
	drive.tap(KEY_TAB)
	var failure := ""
	for tag: String in NARROW:
		root.size = NARROW[tag][0]
		await _frame()
		await _frame()
		var book: Control = drive.view.inventory.book
		var over: bool = book.get_global_rect().intersects(ui.window.get_global_rect())
		if ui._grid.columns != NARROW[tag][1] or over != (tag == "loot_narrow_over") or over != drive.view.windows.folio_rests() \
				or not Rect2(Vector2.ZERO, ui.size).encloses(ui.window.get_global_rect()):
			failure = "%s: %d columns, window %s, folio %s in %s" % [tag, ui._grid.columns, ui.window.get_global_rect(),
					book.get_global_rect(), ui.size]
			break
		if not await _shot(tag):
			failure = "could not save the capture"
			break
	root.size = Driver.game_window()
	drive.tap(KEY_TAB)
	await _frame()
	return failure


## The ground at the feet: by itself, and beside the folio opened after it. It closes when bare.
func _ground() -> String:
	ui.close()
	world.ground.items = [_piece(24), _piece(21), _piece(26), _piece(23), _piece(25)]
	_hover(Vector2(400, 700))
	ui.open_for(ui.GROUND)
	await _frame()
	if not ui.visible or ui._title.text != "足もと" or not await _shot("ground_alone"):
		return "the ground alone: open %s as %s" % [ui.visible, ui._title.text]
	drive.tap(KEY_TAB)
	await _frame()
	if not ui.visible or ui.source_id != ui.GROUND or not await _shot("ground_beside_folio"):
		return "beside the folio: open %s on %s" % [ui.visible, ui.source_id]
	world.ground.items = []
	await _frame()
	if ui.visible:
		return "bare ground beside the folio stayed open"
	drive.tap(KEY_TAB)
	await _frame()
	return ""


## The window closed with the last piece: the status line says so, once.
func _told_outside() -> String:
	world.add(BEETLE, "鉄甲虫", [RowsTest.good_row(70, {"weight_g": 100, "height": 1})])
	ui.open_for(BEETLE)
	await _frame()
	drive.tap(KEY_R)
	await _frame()
	if ui.visible or not drive.view._status.text.contains("品をすべて拾った"):
		return "open %s, status %s" % [ui.visible, drive.view._status.text]
	return "" if await _shot("loot_done") else "could not save the capture"
