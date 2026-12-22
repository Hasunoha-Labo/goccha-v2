extends "res://explore/tests/save_stage.gd"
## The game's own start played up to the beetle's body, and the body worked through its window by
## the mouse and the keys alone: the world is clicked to open it, the window's own menu takes, and
## F5 and F9 keep and bring back the moment. Nothing here calls loot_action itself.

const Pointer := preload("res://explore/world_pointer.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const LootRows := preload("res://explore/loot/loot_rows.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const CladBeetle := preload("res://explore/tests/clad_beetle.gd")

## What the window said outside itself as it closed, in order.
var said: Array[String] = []


func _loot() -> LootPanel:
	return drive.view.loot


## Fights the beetle with the sword on 1 until it falls, then drinks the salve on 2; with only the one
## salve carried, 2 is left waiting at ×0. Answers [the body's id, ""], or [0, what went wrong].
func _fell(drained := true) -> Array:
	var port: RefCounted = drive.view.port
	drive.tap(KEY_1)
	await _settle()
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	if not _until_windup(240):
		return [0, "no opponent"]
	drive.hold(KEY_UP, false)
	for i in 300:
		drive.frame(TICK)
		if port.objects.combatants[0].hp < port.objects.combatants[0].max_hp:
			break
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	for i in 600:
		if port.query_attack(_foe().observed_id) == "":
			drive.hold(KEY_UP, false)
			drive.tap(KEY_J)
		drive.frame(TICK)
		if _foe().phase == "fallen":
			break
	drive.hold(KEY_UP, false)
	await _settle()
	if _foe().phase != "fallen":
		return [0, "the beetle still stands"]
	drive.tap(KEY_2)
	await _settle()
	if drained and (_named("薬草軟膏") != 0 or _shows(1) != ["×0", true]):
		return [0, "the salve on 2 was not drunk to ×0: %s" % [_shows(1)]]
	return [_foe().observed_id, ""]


## Clicks the body where it lies and lets the walk end; the window opens by itself when reached.
func _click_body(body: int) -> String:
	var at := _pixel(Pointer.BODY, body)
	if not at.is_finite():
		return "the body %d is not on screen" % body
	drive.click(MOUSE_BUTTON_LEFT, at)
	for i in 400:
		if _loot().visible or not drive.view.orders.active():
			break
		drive.frame(TICK)
	await _settle()
	return ""


## Clicks the body and waits for its window.
func _open_body(body: int) -> String:
	var failure := await _click_body(body)
	if failure == "" and not _loot().visible:
		failure = "the body's window did not open: %s" % [drive.view.port.issued.slice(-4)]
	return failure


## Right-clicks the piece in the open window, for the window's menu.
func _menu_on(id: int) -> String:
	var cell: Control = _loot().find_child("Loot%d" % id, true, false)
	if cell == null:
		return "no piece %d in the window" % id
	_motion(cell.get_global_rect().get_center())
	await process_frame
	drive.click(MOUSE_BUTTON_RIGHT, cell.get_global_rect().get_center())
	await process_frame
	return "" if _loot().menu.visible else "no menu on piece %d" % id


## Right-clicks the piece in the open window and presses `label` in the window's menu.
func _choose(id: int, label: String) -> String:
	var failure := await _menu_on(id)
	if failure != "":
		return failure
	var offered := _offered()
	for button: Button in _buttons():
		if button.text == label:
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			await _settle()
			return ""
	return "no %s for %d in %s" % [label, id, offered]


## What the window's menu offers now.
func _offered() -> Array:
	return _buttons().map(func(button: Button) -> String: return button.text)


func _buttons() -> Array:
	return _loot().menu.find_children("*", "Button", true, false) \
			.filter(func(button: Button) -> bool: return button.is_visible_in_tree() and not button.disabled)


## Everything the pinned or hovered card says.
func _card_text() -> String:
	var card: Control = _loot().card
	if not card.visible:
		return ""
	var lines := card.find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text)
	return "\n".join(lines)


## The piece's place count: the bag, the ground and the body together.
func _places(id: int) -> int:
	var port: RefCounted = drive.view.port
	var named := func(item: Dictionary) -> bool: return item.observed_id == id
	var carried: int = port.objects.bag.items.filter(named).size()
	var lying: int = port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.get("visible", true) and named.call(item)).size()
	var on_body: bool = port.query_loot(_foe().observed_id).get("items", []).any(named)
	# The body offers what fell beside it, so a piece both lying and offered is one piece. One
	# carried and still offered is two.
	return carried + lying + (1 if on_body and lying == 0 else 0)


## Everything observed (the tick, where everyone stands, the bag and what is worn), the slots,
## what the slots show, the camera and what the body offers.
func _moment() -> Array:
	var port: RefCounted = drive.view.port
	return [_seen(), _bound(), _off(), range(10).map(_shows), drive.view.camera.state(),
			port.query_loot(_foe().observed_id)]


## The pixel nearest to where the thing stands that shows it, or INF when none does.
func _pixel(kind: String, id: int) -> Vector2:
	var port: RefCounted = drive.view.port
	var place := Vector3.INF
	for row: Dictionary in port.objects.combatants + port.objects.items:
		if row.observed_id == id and id != 0:
			place = port.point(row.position, 0)
	if not place.is_finite():
		return Vector2.INF
	var centre: Vector2 = drive.view.camera.unproject_position(drive.view.pointer.on_ground(place))
	for ring in range(0, 120, 4):
		for step in 16:
			var at := centre + Vector2.from_angle(step * TAU / 16) * ring
			if not root.get_visible_rect().has_point(at):
				continue
			_motion(at)
			if root.gui_get_hovered_control() != null:
				continue
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") == kind and found.get("id", 0) == id:
				return at
	return Vector2.INF


func _motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


## Loads `path` and listens to the new scene's window.
func _load_from(path: String) -> String:
	current_scene.get_node("JourneySave").path = path
	var failure := await _load()
	if failure != "":
		return failure
	_loot().feedback.connect(said.append)
	await _settle()
	return ""


func _listen() -> void:
	_loot().feedback.connect(said.append)


## Every loot_action the window sent since `from`, with what the world answered.
func _sent_loot(from := 0) -> Array:
	return drive.view.port.issued.slice(from).filter(func(entry: Array) -> bool: return entry[0] == "loot_action") \
			.map(func(entry: Array) -> Array: return [entry[1][2], entry[2]])
