extends "res://explore/tests/save_stage.gd"
## The save tests' stage with the shopkeeper of the game within reach, played by the mouse alone.
## A test of the shop's window extends this.

const Edited := preload("res://explore/tests/edited_content.gd")
const Pointer := preload("res://explore/world_pointer.gd")

## Called after every frame the stage plays, by a film.
var each := Callable()
## The time of one frame.
var pace := TICK


func _step() -> void:
	drive.frame(pace)
	await process_frame
	if each.is_valid():
		await each.call()


## On the way, where no window has anything to do between two frames, only a film waits for each.
func _walk() -> void:
	if each.is_valid():
		await _step()
	else:
		drive.frame(TICK)


func _steps(count: int) -> void:
	for i in count:
		await _step()


## Waypoints down the main street from the north gate to the store on the square.
const STREET: Array[Vector2] = [
	Vector2(768.5, 742.5),
	Vector2(768.5, 748.5),
	Vector2(768.5, 754.5),
	Vector2(768.5, 760.5),
	Vector2(765.5, 763.5),
	Vector2(763.5, 763.5),
]


## Takes what lies at the start, walks down the main street until the shopkeeper comes near enough
## to know, clicks on them and goes with them until the trade begins. "" or what went wrong.
func _begin_trade() -> String:
	var gathered := drive.gather(0, TICK)
	if gathered != "":
		return gathered
	var keeper := 0
	var next := 0
	for i in 2400:
		await _walk()
		keeper = _keeper()
		if keeper != 0 and _pixel(keeper).is_finite():
			break
		if drive.view.port.snapshot.player.destination == null:
			var seen := _distant_resident()
			if seen != 0 and _pixel(seen).is_finite():
				drive.click(MOUSE_BUTTON_LEFT, _pixel(seen))
			elif next < STREET.size():
				var spot := _ground_pixel(STREET[next])
				next += 1
				if spot.is_finite():
					drive.click(MOUSE_BUTTON_LEFT, spot)
	if keeper == 0 or not _pixel(keeper).is_finite():
		return "no shopkeeper on screen"
	await _click_person(keeper)
	for i in 3000:
		if not drive.view.orders.active():
			break
		await _walk()
	await _steps(3)
	return "" if drive.view.shop.visible else "the walk ended in no trade: %s" % [drive.view.port.issued.slice(-5)]


func _distant_resident() -> int:
	for row: Dictionary in drive.view.port.objects.residents:
		if row.visible and row.get("calling", "") == "shopkeeper":
			return row.observed_id
	return 0


func _ground_pixel(tile: Vector2) -> Vector2:
	var ground: Vector3 = drive.view.pointer.on_ground(Vector3(tile.x, 0.0, tile.y))
	if drive.view.camera.is_position_behind(ground):
		return Vector2.INF
	var centre: Vector2 = drive.view.camera.unproject_position(ground)
	if root.get_visible_rect().has_point(centre) and drive.view.pointer.at(centre).get("kind", "") == Pointer.GROUND:
		return centre
	for ring in range(4, 96, 4):
		for step in 16:
			var at := centre + Vector2.from_angle(step * TAU / 16) * ring
			if root.get_visible_rect().has_point(at) and drive.view.pointer.at(at).get("kind", "") == Pointer.GROUND:
				return at
	return Vector2.INF


func _click_person(id: int) -> void:
	drive.click(MOUSE_BUTTON_LEFT, _pixel(id))
	await _step()


func _keeper() -> int:
	for row: Dictionary in drive.view.port.objects.residents:
		if row.visible and drive.view.port.query_trade(row.observed_id).reason in ["", "out_of_reach"]:
			return row.observed_id
	return 0


func _person(id: int) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.residents:
		if row.observed_id == id:
			return row
	return {}


## A pixel that shows the person, or INF.
func _pixel(id: int) -> Vector2:
	var foot: Vector3 = drive.view.pointer.on_ground(drive.view.port.point(_person(id).position, 0))
	var centre: Vector2 = drive.view.camera.unproject_position(foot)
	for ring in range(0, 120, 4):
		for step in 16:
			var at := centre + Vector2.from_angle(step * TAU / 16) * ring
			if root.get_visible_rect().has_point(at) and drive.view.pointer.at(at).get("id", 0) == id:
				return at
	return Vector2.INF


# --- the window ---


## The first piece of the shelf called `name`, or 0.
func _on_shelf(name: String) -> int:
	for row: Dictionary in drive.view.visit.view.get("shop", []):
		if row.name == name:
			return row.observed_id
	return 0


func _in_bag(name: String) -> int:
	for row: Dictionary in drive.view.port.objects.bag.items:
		if row.name == name and not row.equipped:
			return row.observed_id
	return 0


## The last cell of the bag from which that many are free, or (-1, -1).
func _free(cells: Vector2i) -> Vector2i:
	var taken: Array = drive.view.port.objects.bag.items.map(func(row: Dictionary) -> Rect2i:
		return Rect2i(row.x, row.y, row.width, row.height))
	for y in range(4 - cells.y, -1, -1):
		for x in range(8 - cells.x, -1, -1):
			if not taken.any(func(other: Rect2i) -> bool: return other.intersects(Rect2i(Vector2i(x, y), cells))):
				return Vector2i(x, y)
	return -Vector2i.ONE


func _shelf_at(id: int) -> Vector2:
	var hit: Control = drive.view.shop._hits.get_node("Loot%d" % id)
	return hit.get_global_rect().get_center()


func _bag_at(id: int) -> Vector2:
	var hit: Control = drive.view.inventory._hit_nodes[id]
	return hit.get_global_rect().get_center()


func _button_at(button: Button) -> Vector2:
	return button.get_global_rect().get_center()


## The middle of a cell of the bag.
func _cell_at(cell: Vector2i) -> Vector2:
	var tray: Control = drive.view.inventory._tray_stage
	return tray.get_global_transform() * ((Vector2(cell) + Vector2.ONE * 0.5) * drive.view.inventory.CELL)


func _point(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _button(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)


## Moves there and clicks, and gives every window its frames.
func _press_at(at: Vector2) -> void:
	_point(at)
	await _step()
	for pressed in [true, false]:
		_button(at, pressed)
		await _step()
	await _step()


## `over` is called with the piece held over where it is let go next.
func _drag(from: Vector2, to: Vector2, over := Callable()) -> void:
	_point(from)
	await _step()
	_button(from, true)
	await _step()
	for part in [0.2, 0.6, 1.0]:
		_point(from.lerp(to, part))
		await _step()
	if over.is_valid():
		over.call()
	_button(to, false)
	await _steps(2)


## What the counter reads: the piece, its price, the line under it and the button.
func _counter() -> Array:
	var shop: Control = drive.view.shop
	return [shop._what.text, shop._price.text() if shop._price.visible else "", _line(), shop._do.text if shop._do.visible else ""]


func _line() -> String:
	var shop: Control = drive.view.shop
	return (shop._count.text + "　" if shop._count.visible else "") + shop._foot.text + (shop._sum.text() + shop._tail.text if shop._sum.visible else "")
