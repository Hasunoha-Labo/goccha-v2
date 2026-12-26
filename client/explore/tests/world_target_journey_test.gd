extends "res://explore/tests/expedition_vitals_test.gd"
## The start of the game the way `just run` opens it, worked by pointing alone: take a chosen
## thing from the kit, wear it, strike the beetle down one click at a time, search its body, take
## what it holds, walk the road, go down the stairs and come back. Every command is one the mouse
## asked for.

const Pointer := preload("res://explore/world_pointer.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const SWORD := "鉄製の剣"
const LootRows := preload("res://explore/loot/loot_rows.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const Bodies := preload("res://actor/creature_bodies.gd")

var drive: Driver
var blows := 0
var _last := {}
## Where the road runs, eastward.
var _road := 0.0
## What was taken from the body, and how.
var searched := ""


func _story(dir: String) -> String:
	root.size = Driver.game_window()
	var scene := await _open(dir.path_join("slot"))
	drive = Driver.new(self, null, null, scene)
	drive.frame(STEP)
	for part: Callable in [_kit, _fight, _spoils, _stairs]:
		var failure: String = await part.call()
		if failure != "":
			return "%s: %s" % [part.get_method(), failure]
	print("pointing journey: %d blows, %s, %d things carried" % [blows, searched, scene.port.objects.bag.items.size()])
	print("GOCCHA_WORLD_TARGET_JOURNEY_TEST_OK")
	return ""


func _kit() -> String:
	var port: RefCounted = drive.view.port
	var lying: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.name == SWORD)
	if lying.size() != 1:
		return "no single sword in the kit: %s" % [port.objects.items]
	var sword: int = lying[0].observed_id
	var failure := await _order_on(Pointer.ITEM, sword, "拾う", SWORD)
	if failure != "":
		return failure
	if not _until(func() -> bool: return not _row(port, SWORD).is_empty()) or _sent("pick_up") != [sword]:
		return "asked for the sword %d, sent %s" % [sword, port.issued]
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await _settle()
	_double(_piece(drive, SWORD).get_center())
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	return "" if _row(port, SWORD).equipped else "the sword is not worn"


## The beetle as last seen.
func _beetle() -> Dictionary:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0 and Bodies.has(row.kind):
			_last = row
			break
	return _last


## Walks towards it until it is in plain view, as a player would before pointing at it.
func _into_view(beetle: int) -> void:
	for i in 40:
		if _pixel(Pointer.FOE, beetle).is_finite():
			break
		drive.face(Vector2(_beetle().position - drive.view.port.objects.combatants[0].position))
		drive.hold(KEY_UP, true)
		for step in 6:
			drive.frame()
		drive.hold(KEY_UP, false)
		drive.frame()


## One order, one blow: the beetle is clicked again for each, and never struck unasked.
func _fight() -> String:
	var port: RefCounted = drive.view.port
	_road = drive.here().x
	var beetle: int = _beetle().observed_id
	_into_view(beetle)
	var failure := await _order_on(Pointer.FOE, beetle, "攻撃する")
	if failure != "":
		return failure
	for i in 60:
		var sent := _sent("attack").size()
		if not _until(func() -> bool: return not drive.view.orders.active()):
			return "the order never ended: %s" % [port.issued.slice(-5)]
		if _sent("attack").size() > sent + 1:
			return "one order struck twice"
		# Let the blow land before looking again.
		for wait in 12:
			drive.frame(STEP)
		blows = _sent("attack").size()
		if port.objects.combatants[0].phase == "fallen":
			return "the traveller fell after %d blows" % blows
		if _beetle().phase == "fallen":
			return "" if _sent("attack").all(func(id: int) -> bool: return id == beetle) else "struck another"
		var at := _pixel(Pointer.FOE, beetle)
		if not at.is_finite():
			_into_view(beetle)
			at = _pixel(Pointer.FOE, beetle)
		if not at.is_finite():
			return "the beetle is not on screen"
		drive.click(MOUSE_BUTTON_LEFT, at)
	return "the beetle still stands after %d blows" % blows


## The fallen beetle can be pointed at as what it is, and what its body holds can be taken.
func _spoils() -> String:
	var port: RefCounted = drive.view.port
	for i in 40:
		drive.frame(STEP)
	var body: int = _beetle().observed_id
	var asked := _sent("attack").size()
	var failure := await _search(body)
	if failure != "":
		return failure
	if not port.query_loot(body).items.is_empty() or _sent("attack").size() != asked:
		return "after %s the body holds %s: %s" % [searched, port.query_loot(body), port.issued.slice(-5)]
	return ""


## Searches the body from its menu and takes one thing by the window's own menu: a piece to wear
## when the body has one, else the first that can be taken. The world, not the window, says
## that it moved.
func _search(body: int) -> String:
	var port: RefCounted = drive.view.port
	var loot: Control = drive.view.loot
	var failure := await _order_on(Pointer.BODY, body, "漁る")
	if failure != "":
		return failure
	if not _until(func() -> bool: return loot.visible):
		return "the body never opened: %s" % [port.query_loot(body)]
	var rows: Array = loot.loot.rows
	var chosen: Variant = null
	for action: String in [LootRows.TAKE_EQUIP, LootRows.TAKE]:
		for row: Variant in rows:
			if chosen == null and row.offers(action):
				chosen = [row, action]
	if chosen == null:
		return "nothing to take from %s" % [rows.map(func(row: Variant) -> String: return row.name)]
	var row: Variant = chosen[0]
	var cell: Control = loot.find_child("Loot%d" % row.id, true, false)
	await process_frame
	drive.click(MOUSE_BUTTON_RIGHT, cell.get_global_rect().get_center())
	await process_frame
	var label: String = LootPanel.LABELS[chosen[1]]
	var pressed := false
	for button: Button in loot.menu.find_children("*", "Button", true, false):
		if not pressed and button.text == label and button.is_visible_in_tree() and not button.disabled:
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			pressed = true
	if not pressed:
		return "no %s for %s in the body's menu" % [label, row.name]
	drive.frame()
	var left: Array = port.query_loot(body).get("items", [])
	var carried: Array = port.objects.bag.items.filter(func(item: Dictionary) -> bool: return item.observed_id == row.id)
	if left.any(func(item: Dictionary) -> bool: return item.observed_id == row.id) or carried.size() != 1 \
			or (chosen[1] == LootRows.TAKE_EQUIP and not carried[0].get("equipped", false)):
		return "%s by %s: left %s, carried %s" % [row.name, label, left.size(), carried]
	searched = "%s を%s" % [row.name, label]
	if loot.visible:
		drive.tap(KEY_ESCAPE)
		drive.frame()
	return "the body's window stayed open" if loot.visible else ""


func _stairs() -> String:
	var port: RefCounted = drive.view.port
	var marker: Vector3 = port.landmark_point()
	# Back to the road first, off which the beetle waits.
	var failure := drive.walk_to(Vector2(_road, drive.here().y), func() -> String: return "")
	if failure == "":
		failure = drive.walk_to(Vector2(_road, marker.z + 4.0), func() -> String: return "")
	if failure != "":
		return failure
	var surface: Vector2i = port.area_size()
	failure = await _order_on(Pointer.STAIRS, 0, "迷宮へ下りる")
	if failure != "":
		return failure
	if not _until(func() -> bool: return port.stairs.return_at != null):
		return "never went down: %s" % [port.issued.slice(-4)]
	if port.area_size() == surface or drive.view.orders.active() or drive.view.menu.is_open():
		return "the order or the menu came down the stairs"
	var landing := drive.here()
	# Walk a few steps off by the ground, then back up by the stair itself.
	failure = drive.walk_to(landing - 2.5 * Vector2(port.stairs.ways[0].towards), func() -> String: return "")
	if failure != "":
		return failure
	failure = await _order_on(Pointer.STAIRS, 0, "地上へ戻る")
	if failure != "":
		return failure
	if not _until(func() -> bool: return port.stairs.return_at == null) or port.area_size() != surface:
		return "never came back up: %s" % [port.issued.slice(-4)]
	return ""


## Right-clicks the thing and presses the entry that ends in `label`, in the submenu called
## `under` when the thing lies in a pile. Opening orders nothing.
func _order_on(kind: String, id: int, label: String, under := "") -> String:
	var at := _pixel(kind, id)
	if not at.is_finite():
		return "%s %d is not on screen" % [kind, id]
	var asked: int = drive.view.port.issued.size()
	drive.click(MOUSE_BUTTON_RIGHT, at)
	if drive.view.port.issued.size() != asked:
		return "opening the menu sent %s" % [drive.view.port.issued.slice(asked)]
	await process_frame
	if not await _still("%s_%s" % [kind, label]):
		return "no capture"
	var buttons := func() -> Array: return drive.view.menu.menu.find_children("*", "Button", true, false) \
			.filter(func(button: Button) -> bool: return button.is_visible_in_tree() and not button.disabled)
	if under != "" and not buttons.call().any(func(button: Button) -> bool: return button.text.ends_with(label)):
		for button: Button in buttons.call():
			if button.text == under:
				drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
				await process_frame
				break
	for button: Button in buttons.call():
		if button.text.ends_with(label):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return ""
	return "no %s on %s %d" % [label, kind, id]


## The pixel nearest to where the thing stands that shows it, or INF when none does.
func _pixel(kind: String, id: int) -> Vector2:
	var port: RefCounted = drive.view.port
	var place := Vector3.INF
	for row: Dictionary in port.objects.combatants + port.objects.items:
		if row.observed_id == id and id != 0:
			place = port.point(row.position, 0)
	if kind == Pointer.STAIRS:
		var gate := Driver.nearest_gate(port)
		if not gate.is_empty():
			place = port.point(gate.position, 0)
		if port.stairs.return_at != null:
			place = port.point(port.stairs.return_at, 0)
	if not place.is_finite():
		return Vector2.INF
	var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(place))
	for ring in range(0, 120, 4):
		for step in 16:
			var at := centre + Vector2.from_angle(step * TAU / 16) * ring
			if not root.get_visible_rect().has_point(at) or _covered(at):
				continue
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") == kind and found.get("id", 0) == id:
				return at
	return Vector2.INF


## Whether a HUD panel would take the click.
func _covered(at: Vector2) -> bool:
	_motion(at)
	return root.gui_get_hovered_control() != null


func _until(done: Callable) -> bool:
	for i in 400:
		if done.call():
			return true
		drive.frame(STEP)
	return false


## The first argument of every `command` sent so far.
func _sent(command: String) -> Array:
	return drive.view.port.issued.filter(func(entry: Array) -> bool: return entry[0] == command) \
			.map(func(entry: Array) -> Variant: return entry[1])
