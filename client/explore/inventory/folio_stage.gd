extends SceneTree
## The stage the folio tests play on: the normal exploration mount, then the folio reading a
## fixed observation through the real WorldPort, with raw mouse and key events on the same
## viewport. A test extends this and lists its cases.
const Inventory := preload("inventory.gd")
const Card := preload("item_card.gd")
const ContractTest := preload("bag_rows_test.gd")
const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
var drive: Driver
var ui: Inventory
var world := FakeWorld.new()
var port := WorldPort.new(world)


## Answers the calls WorldPort makes for the bag, and records the commands it receives.
class FakeWorld extends Object:
	var commands: Array = []
	var refusal := ""
	## Called with (id, action) after an accepted command, to change the observation.
	var on_accept := Callable()
	var objects := {"items": [], "bag": ContractTest.good_bag([])}
	var own := {}

	func object_snapshot() -> Dictionary:
		return objects.duplicate(true)

	func person() -> Dictionary:
		return own

	func query_pick_up(_id: int) -> String:
		return ""

	func bag_action(id: int, action: String, x: int, y: int) -> String:
		commands.append([id, action, x, y])
		if refusal == "" and on_accept.is_valid():
			on_accept.call(id, action)
		return refusal


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	# The new game as it is played: the issued supplies and the encounter on the real bridge.
	var texts := WorldPort.definitions()
	drive = Driver.new(self, GocchaExplore.expedition(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M,
			texts[0], texts[1], texts[2], texts[3], texts[4]).world)
	await _frame()
	ui = drive.view.find_child("Inventory", true, false)
	await Runner.run(self, _cases(),
			func() -> void:
				await drive.dispose()
				world.free(),
			func(count: int) -> String:
				# tools/offscreen/run.sh keeps the captures only with this script's own marker.
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_%s_OK" % _suite().to_upper())
				return "%s: %d cases" % [_suite(), count])


## The test's file name, which its capture marker and summary carry.
func _suite() -> String:
	return ""


func _cases() -> Array:
	return []


func _frame() -> void:
	drive.frame(0)
	await process_frame
	await process_frame


func _shot(tag: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % tag) == OK


func _rows() -> Array:
	var spear := ContractTest.good_row(11)
	spear.actions = ["equip", "move", "rotate", "identify", "identify_scroll", "teleport"]
	spear.description = "未鑑定：鑑定・鑑定の巻物・装備で正体が判明"
	# Its look is not public until appraisal.
	spear.appearance = ""
	var salve := ContractTest.good_row(12)
	salve.merge({"name": "薬草軟膏", "count": 3, "weight_g": 900, "slot": "", "identified": true,
			"description": "体力を 12 回復", "appearance": "salve", "actions": ["use", "move"],
			"x": 4, "y": 1, "width": 1, "height": 1}, true)
	var sword := ContractTest.good_row(13)
	sword.merge({"name": "鉄製の剣", "weight_g": 3600, "equipped": true, "identified": true,
			"description": "勢い 30　硬さ 60　間合い 1.5 m　予備 0.16 秒 / 硬直 0.25 秒", "appearance": "sword", "actions": ["unequip"],
			"durability": {"points": 28, "max": 40, "condition": "used"},
			"gear_stats": {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16},
			"x": -1, "y": -1, "width": 1, "height": 3}, true)
	var armor := ContractTest.good_row(14)
	armor.merge({"name": "鉄製の鱗鎧", "weight_g": 6200, "slot": "body", "identified": true,
			"description": "厚さ 2.19 mm　硬さ 60", "appearance": "scale_armor", "actions": ["move", "equip"],
			"durability": {"points": 60, "max": 60, "condition": "good"},
			"gear_stats": {"thickness": 219, "hardness": 60}, "x": 5, "y": 1, "width": 3, "height": 2}, true)
	var whetstone := ContractTest.good_row(15)
	whetstone.merge({"name": "砥石", "count": 2, "weight_g": 300, "slot": "", "identified": true,
			"description": "武器の耐久を 8 回復", "appearance": "whetstone", "actions": ["move"],
			"x": 2, "y": 3, "width": 1, "height": 1}, true)
	var lantern := ContractTest.good_row(16)
	lantern.merge({"name": "古い角灯", "weight_g": 700, "slot": "", "identified": true,
			"description": "", "appearance": "lantern", "actions": ["move"],
			"x": 5, "y": 3, "width": 1, "height": 1}, true)
	# The tiny pieces #138 shows larger than life (ring 3×, scroll 2×) share the tray's one scale.
	var ring := ContractTest.good_row(17)
	ring.merge({"name": "銀の指輪", "weight_g": 10, "slot": "", "identified": true, "description": "",
			"appearance": "silver_ring", "actions": ["move"], "x": 3, "y": 1, "width": 1, "height": 1}, true)
	var scroll := ContractTest.good_row(18)
	scroll.merge({"name": "鑑定の巻物", "weight_g": 100, "slot": "", "identified": true, "description": "",
			"appearance": "scroll_identify", "actions": ["move"], "x": 1, "y": 0, "width": 1, "height": 1}, true)
	return [spear, salve, sword, armor, whetstone, lantern, ring, scroll]


func _observe(rows: Array) -> void:
	world.objects.bag = ContractTest.good_bag(rows)
	port.objects = world.object_snapshot()


## Replaces the live folio with one that reads the fixed observation, and opens it.
func _mount() -> String:
	var parent := ui.get_parent()
	ui.free()
	_observe(_rows())
	ui = Inventory.new(port, drive.view.pickup, drive.view.get_node("JourneySave"))
	ui.explain_abilities(drive.view.inspection)
	parent.add_child(ui)
	# The scene's folio is this one now, for everything that shares the screen with it.
	drive.view.inventory = ui
	drive.tap(KEY_TAB)
	await _frame()
	return "" if ui.book.visible and ui.bag.ok() else "the fixed observation did not open: %s" % [ui.bag.errors]


func _node(name: String) -> Control:
	return ui.find_child(name, true, false)


func _center(name: String) -> Vector2:
	return _node(name).get_global_rect().get_center()


## Presses the tag on the folio's right edge, which brings the gear page out or puts it away.
## "" when it did. The page's way is stepped to its end, not waited for.
func _gear(shown := true) -> String:
	if ui.gear_open == shown:
		return "the gear page is already %s" % ("out" if shown else "away")
	drive.click(MOUSE_BUTTON_LEFT, _center("GearTag"))
	ui._process(Inventory.SLIDE_SECONDS)
	await _frame()
	return "" if _node("EquipmentPage").is_visible_in_tree() == shown else "the tag did not bring the gear page %s" % ("out" if shown else "back in")


## Lets `seconds` go by for the folio, by this call alone: the case has stopped its own frames.
func _pass(seconds: float) -> void:
	ui._process(seconds)
	await _frame()


func _button(text: String) -> bool:
	for button: Button in ui.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.begins_with(text):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return true
	return false


func _motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _left(at: Vector2, pressed: bool, twice := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.double_click = twice
	root.push_input(event, true)


## Hover long enough for the card's v1 delay, then lay it out.
func _hover(at: Vector2) -> String:
	_motion(at)
	# The card keeps v1's delay in wall-clock time; wait it out without spending frames.
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	ui.card.layout(ui.size, at)
	if not ui.card.visible:
		return ""
	var lines := PackedStringArray()
	for label: Label in ui.card.find_children("*", "Label", true, false):
		lines.append(label.text)
	return "\n".join(lines)


func _travelled() -> bool:
	return drive.view.port.issued.any(func(command: Array) -> bool: return command[0] == "move_to")


## What is wrong with the open folio's place in `area` below `status`, or "". The gear page
## stands beside the bag, or in its place where both do not fit.
func _stands(area: Vector2, status: Control) -> String:
	var book := ui.book.get_global_rect()
	var strip := ui._hints.get_global_rect()
	var bar := ui.hotbar.get_global_rect()
	var tag := _node("GearTag").get_global_rect()
	var bag := _node("BagPage").is_visible_in_tree()
	var gear := _node("EquipmentPage").is_visible_in_tree()
	if gear != ui.gear_open or bag == (gear and area.x < 1000.0) or ui.spread != (bag and gear):
		return "the bag page is %s, the gear page %s, open %s" % [bag, gear, ui.gear_open]
	if absf(book.end.x - tag.position.x - 8.0 * ui.book.scale.x) > 1.0 or tag.position.y < book.position.y or tag.end.y > book.end.y:
		return "the tag %s is not on the right edge of %s" % [tag, book]
	if not ui._hints.visible:
		return "no key strip"
	for part: Rect2 in [book, tag, strip, bar]:
		if not Rect2(Vector2.ZERO, area).encloses(part):
			return "%s leaves the area" % part
	if book.intersects(strip) or book.intersects(bar) or strip.intersects(bar):
		return "book %s, strip %s and hotbar %s overlap" % [book, strip, bar]
	if bar.position.y - strip.end.y > 80.0 and ui.book.scale.x < 1.0:
		return "shrunk to %s with room to spare" % ui.book.scale
	if ui.book.scale.x < Inventory.MIN_ZOOM:
		return "shrunk to %s" % ui.book.scale
	if absf(strip.end.x - book.end.x) > 1.0 and ui.spread:
		return "the strip ends at %s, the folio at %s" % [strip.end.x, book.end.x]
	if area.x >= 1360.0:
		if ui.book.scale != Vector2.ONE or book.position != Vector2(16, status.get_rect().end.y + 8):
			return "the folio is at %s, scale %s" % [book.position, ui.book.scale]
		if book.end.x > area.x * 0.7:
			return "the folio covers the world on the right: %s" % book
	elif area.y > 700.0 and ui.book.scale.x < 0.95:
		return "the single page shrank to %s" % ui.book.scale
	if area.y > 600.0 and book.intersects(status.get_global_rect()):
		return "the folio covers the status panel"
	return ""
