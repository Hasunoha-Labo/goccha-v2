extends SceneTree
## Start exactly as just run does. All state changes come from raw game input.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const Furniture := preload("res://furniture/furniture.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE

var drive: Driver
var gate := Vector2.INF
var saves := DirAccess.create_temp("stairs")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	await CaseRunner.run(self, [_journey], _finish, _summary)


func _summary(ran: int) -> String:
	if OS.get_cmdline_user_args().has("--capture"):
		print("GOCCHA_EXPLORE_STAIRS_TEST_OK")
	return "explore stairs: %d default journey" % ran


func _stairs(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


## With the bag open the stairs at hand stay unused, in either direction: the key reaches no
## command and no floor changes. Pause still answers, and a click on the folio or its key strip
## orders nothing. The bag is closed again at the end, where the same key must work.
func _bag_blocks_stairs(unicode: int, prompt: String) -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var land: Node3D = view.land
	var here := drive.here()
	drive.frame(0.0)
	if not port.stairs.available or not view._status.text.contains(prompt):
		return "no stairs at hand to block: %s" % view._status.text
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await process_frame
	await process_frame
	var folio: Control = view.find_child("Inventory", true, false)
	if not view.pickup.is_bag_open() or not folio.book.visible or not folio._hints.visible:
		return "the folio did not open at the stairs"
	if view._status.text.contains(prompt):
		return "the stairs are offered behind the open bag"
	# The log keeps only its newest entries, so count from empty.
	port.issued.clear()
	_stairs(unicode)
	var book: Rect2 = folio.book.get_global_rect()
	for at: Vector2 in [Vector2(book.get_center().x, book.end.y - 6.0), folio._hints.get_global_rect().get_center()]:
		drive.click(MOUSE_BUTTON_LEFT, at)
	if not port.issued.is_empty():
		return "input on the open bag reached the world: %s" % [port.issued]
	if view.land != land or not is_instance_valid(land) or drive.here() != here or not view.pickup.is_bag_open():
		return "the floor changed behind the open bag"
	drive.tap(KEY_SPACE)
	if not port.paused:
		return "the open bag blocked pause"
	drive.tap(KEY_SPACE)
	drive.tap(KEY_ESCAPE)
	drive.frame(0.0)
	if port.paused or view.pickup.is_bag_open() or not view._status.text.contains(prompt):
		return "the stairs are not offered again with the bag closed: %s" % view._status.text
	return ""


func _walk(to: Vector2) -> String:
	return drive.walk_to(to, func() -> String: return "")


const SIDES: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
## Tiles kept from a creature the player has seen, a little beyond where it takes notice.
const BERTH := 4.6
## Where creatures were seen on this floor, by observation handle.
var wary := {}


## Whether a step from `from` onto `cell` comes too near a creature. One first seen from inside its berth, as
## round a corner, is still walked away from; without `from` no such cell will do.
func _avoided(cell: Vector2i, from := cell) -> bool:
	return wary.values().any(func(at: Vector2) -> bool:
		var away := at.distance_to(Vector2(cell) + Vector2(0.5, 0.5))
		return away < BERTH and away <= at.distance_to(Vector2(from) + Vector2(0.5, 0.5)))


static func _floor(known: Dictionary, cell: Vector2i) -> bool:
	return known.has(cell) and not known[cell].ground in ["rock", "water"] and not known[cell].feature in ["pillar", "opening"]


## Remembered floor by fewest steps from where the player stands, as each cell's previous cell.
## Goes round creatures the player has seen, and round chests and what else fills its cells.
func _paths(known: Dictionary) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0:
			wary[row.observed_id] = Vector2(row.position) / UNIT
	var start := Vector2i(drive.here().floor())
	var shut: Array = drive.view.port.objects.chests.map(func(row: Dictionary) -> Vector2i: return Vector2i(row.position / UNIT))
	for thing: Dictionary in drive.view.port.things_after(0):
		var row := Furniture.row(thing.piece)
		if row.blocks:
			var turn := Vector2(thing.facing).angle_to(Vector2.DOWN)
			for own: Array in row.cells:
				shut.append(thing.cell + Vector2i(Vector2(own[0], own[1]).rotated(-turn).round()))
	var came := {start: start}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var at: Vector2i = queue.pop_front()
		for side in SIDES:
			if _floor(known, at + side) and not came.has(at + side) and not shut.has(at + side) and not _avoided(at + side, at):
				came[at + side] = at
				queue.append(at + side)
	return came


## Walks with held keys from cell centre to cell centre over remembered floor, turning only at
## bends, then onto `goal` itself. `found` may end the walk early; it returns "found" then.
func _travel(goal: Vector2, found := Callable()) -> String:
	var known: Dictionary = drive.view.port.known_land()
	var came := _paths(known)
	var cell := Vector2i(goal.floor())
	if not came.has(cell):
		return "no remembered way to %s" % goal
	var cells: Array[Vector2i] = [cell]
	while came[cells[0]] != cells[0]:
		cells.push_front(came[cells[0]])
	var legs: Array[Vector2] = []
	for i in range(1, cells.size()):
		if i + 1 == cells.size() or cells[i + 1] - cells[i] != cells[i] - cells[i - 1]:
			legs.append(Vector2(cells[i]) + Vector2(0.5, 0.5))
	legs.append(goal)
	for leg in legs:
		var failed: String = drive.walk_to(leg, func() -> String:
			return "found" if found.is_valid() and found.call() else "")
		if failed != "":
			return failed
	return ""


## The chests and creatures seen on this floor so far.
func _met() -> int:
	for row: Dictionary in drive.view.port.objects.combatants:
		if row.observed_id != 0:
			wary.get_or_add(row.observed_id, Vector2(row.position) / UNIT)
	return drive.view.port.objects.chests.size() + wary.size()


## The ring among what is in sight, or {}.
func _ring() -> Dictionary:
	for item: Dictionary in drive.view.port.objects.items:
		if item.visible and item.appearance == "silver_ring":
			return item
	return {}


## Walks to a free cell from whose middle `item` is in reach, as it may lie on what fills its own.
func _travel_beside(item: Dictionary) -> String:
	var at := Vector2(item.position) / UNIT
	var came := _paths(drive.view.port.known_land())
	for side: Vector2i in [Vector2i.ZERO] + SIDES:
		var cell := Vector2i(at.floor()) + side
		var middle := Vector2(cell) + Vector2(0.5, 0.5)
		if came.has(cell) and middle.distance_to(at) <= 1.0:
			return _travel(middle)
	return "no free cell beside %s" % at


## Goes on to the next of what is in reach until it is `item`.
func _mark(item: Dictionary) -> bool:
	for i in drive.view.port.objects.items.size():
		if drive.view.pickup.target == item.observed_id:
			return true
		drive.tap(KEY_X)
		drive.frame()
	return drive.view.pickup.target == item.observed_id


## Explores as a player does by sight: walks to the nearest remembered floor that borders
## unseen land until `found` holds, and thinks again where a chest or a creature comes into sight.
func _explore(found: Callable) -> String:
	for i in 200:
		if found.call():
			return ""
		var known: Dictionary = drive.view.port.known_land()
		var came := _paths(known)
		var edge: Variant = null
		for cell: Vector2i in came:
			if not _avoided(cell) and SIDES.any(func(side: Vector2i) -> bool: return not known.has(cell + side)):
				edge = cell
				break
		if edge == null:
			return "explored the whole floor without finding it"
		var met := _met()
		var failed := _travel(Vector2(edge) + Vector2(0.5, 0.5), func() -> bool:
			return found.call() or _met() != met)
		if failed != "" and failed != "found":
			return failed
	return "still exploring after 200 legs"


func _still(name: String) -> String:
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("/out/" + name + ".png") != OK:
			return "failed to capture " + name
	return ""


func _finish() -> void:
	await drive.dispose()


func _reopen() -> String:
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var port: RefCounted = drive.view.port
	var path: String = drive.view.get_node("JourneySave").path
	drive.tap(KEY_F5)
	if not drive.view.get_node("JourneySave").notice.text.contains("保存しました"):
		return "failed to save on floor"
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	var fresh: RefCounted = drive.view.port
	if fresh.snapshot != port.snapshot or fresh.objects != port.objects or fresh.known_land() != port.known_land():
		return "floor observations changed on reload"
	var below: bool = port.stairs.return_at != null
	if fresh.stairs != port.stairs or (drive.view.land.ways().size() != port.stairs.ways.size()):
		return "lost or stale stairs after reload"
	if _sky_shown() == below:
		return "wrong floor lighting after reload"
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	return ""


func _sky_shown() -> bool:
	return drive.view.daylight.environment.background_mode == Environment.BG_SKY


func _check_body() -> String:
	# A correct Node3D origin can still leave the skinned body underground
	# when a walking pose tries to plant a foot on the previous floor.
	var skeleton: Skeleton3D = drive.view.player.skeleton()
	var chest := skeleton.get_bone_global_pose(skeleton.find_bone("chest"))
	var height: float = (skeleton.global_transform * chest.origin).y - drive.view.player.global_position.y
	if not (height > 0.2 and height < 1.5):
		return "chest height after warp: %f m" % height
	return ""


## The way that leads there as the world tells of it on this floor, or {}.
func _way(leads: String) -> Dictionary:
	for way: Dictionary in drive.view.port.stairs.ways:
		if way.leads == leads:
			return way
	return {}


## Walks to the stairs seen and clicks on their steps from there, which offers them; one floor on by the key.
## Notes how the floor is left.
func _down_a_flight(floors: Array[Dictionary]) -> String:
	var port: RefCounted = drive.view.port
	var way := _way("down")
	var down := Vector2(way.at) / UNIT
	var failed := _travel(down)
	drive.frame()
	if failed != "":
		return failed
	if not drive.view._status.text.contains(">  下の階へ下りる"):
		return "the stairs down are not offered: %s" % drive.view._status.text
	var step := Vector2i(down.floor()) + Vector2i(way.towards)
	if not DrawnGround.open(drive.view, step):
		return "the ground is still drawn over the steps at %s" % step
	if absf(drive.view.player.position.y) > 0.001:
		return "the figure does not stand on level floor before the steps"
	floors.append({"up": Vector2(_way("up").at) / UNIT, "down": down, "land": port.known_land()})
	_stairs(62)
	wary.clear()
	var up := _way("up")
	if up.is_empty() or drive.here() != Vector2(up.at) / UNIT or up.outside:
		return "the stairs down ended at %s" % drive.here()
	drive.frame()
	return _check_body()


## From where the last floor's stairs lead up, to where those of the first lead out.
func _up_every_flight(floors: Array[Dictionary]) -> String:
	for i in range(floors.size() - 1, -1, -1):
		_stairs(60)
		wary.clear()
		var left := floors[i]
		if drive.here() != left.down or drive.view.port.known_land() != left.land:
			return "floor %d is not as it was left" % (i + 1)
		var failed := _travel(left.up)
		if failed != "":
			return "up from floor %d: %s" % [i + 1, failed]
	return ""


func _approach() -> String:
	var port: RefCounted = drive.view.port
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no visible guide"
	# Follow the cemetery road towards the light until the entrance is seen, round the beetle
	# that comes to meet the walker.
	var failed := PastCreature.walk(drive, Vector2(drive.here().x, marker.z + 4.0))
	if failed != "":
		return failed
	gate = Vector2.INF
	var seen := Driver.nearest_gate(port)
	if not seen.is_empty():
		gate = Vector2(seen.position) / UNIT
	if not gate.is_finite() or port.stairs.available:
		return "expected a visible but distant gate"
	failed = _walk(gate)
	if failed != "" or not port.stairs.available:
		return "could not approach gate " + failed
	return ""


func _journey() -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var region: Vector2i = port.area_size()
	if region != Vector2i.ONE * GocchaExplore.DEFAULT_RADIUS_M * 2 or port.stairs.available:
		return "expected normal surface without nearby stairs"
	var surface: Node3D = view.land
	_stairs(62)
	if port.last_refusal != "no_stairs" or view.land != surface:
		return "remote stairs changed the scene"
	drive.tap(KEY_G)
	drive.frame()
	if port.objects.bag.items.size() != 1:
		return "could not take the starting stone"
	var failed := _approach()
	if failed != "":
		return failed
	failed = await _still("gate")
	if failed != "":
		return failed
	failed = await _bag_blocks_stairs(62, ">  迷宮へ下りる")
	if failed != "":
		return failed
	var old_land: Dictionary = port.known_land()
	drive.hold(KEY_W, true)
	drive.frame()
	drive.hold(KEY_W, false)
	_stairs(62)
	if is_instance_valid(surface) or port.area_size() == region or port.stairs.return_at == null:
		return "surface did not close"
	var landing := Vector2(port.stairs.return_at) / UNIT
	if drive.here() != landing or not view.camera.attached or view.land.ways().is_empty():
		return "same-tick player, camera or stair failed to move"
	if not port.objects.items.is_empty() or not port.objects.residents.is_empty() \
			or port.snapshot.entities.any(func(e: Dictionary) -> bool: return e.kind != "stair"):
		return "surface objects leaked into basement"
	if view.land.get_child_count() or view.objects.get_child_count() or view.terrain.covers(Vector2i(gate)):
		return "surface drawing or picking survived descent"
	drive.frame()
	failed = _check_body()
	if failed != "":
		return failed
	failed = await _still("landing")
	if failed != "":
		return failed
	var floors: Array[Dictionary] = []
	while true:
		failed = _explore(func() -> bool: return not _ring().is_empty() or not _way("down").is_empty())
		if failed != "":
			return "on floor %d: %s" % [floors.size() + 1, failed]
		if not _ring().is_empty():
			break
		failed = _down_a_flight(floors)
		if failed != "":
			return "on floor %d: %s" % [floors.size() + 1, failed]
		landing = drive.here()
	if floors.is_empty() or floors.size() > 2:
		return "%d floors to go down in a crypt" % floors.size()
	if port.stairs.available or view.pickup.target:
		return "expected a distant find with no nearby stair"
	var ring := _ring()
	failed = _travel_beside(ring)
	if failed != "" or not _mark(ring):
		return "could not approach find " + failed
	failed = await _still("ring")
	if failed != "":
		return failed
	failed = await _reopen()
	if failed != "":
		return failed
	view = drive.view
	port = view.port
	if not _mark(ring):
		return "reloaded a different ring"
	drive.tap(KEY_G)
	drive.frame()
	for i in 60:
		if not view.orders.active():
			break
		drive.frame()
	failed = _travel(landing)
	if failed != "":
		return failed
	failed = await _bag_blocks_stairs(60, "<  上の階へ上る")
	if failed != "":
		return failed
	var last: Dictionary = port.known_land()
	var beside: Array = port.objects.items.map(func(item: Dictionary) -> int: return item.observed_id)
	if beside.is_empty():
		return "nothing lay beside the ring"
	failed = _up_every_flight(floors)
	if failed != "":
		return failed
	failed = await _bag_blocks_stairs(60, "<  地上へ戻る")
	if failed != "":
		return failed
	landing = floors[0].up
	var basement: Dictionary = port.known_land()
	_stairs(60)
	if port.area_size() != region or drive.here() != gate or not view.land.ways().is_empty():
		return "wrong return location or stale landing"
	if not view.terrain.covers(Vector2i(gate)) or not view.land.get_child_count() or port.known_land() != old_land:
		return "surface drawing or memory was lost"
	drive.tap(KEY_TAB)
	drive.frame()
	failed = _check_body()
	if failed != "":
		return failed
	if port.objects.bag.items.size() != 2 or port.objects.bag.items[1].observed_id != ring.observed_id:
		return "lost identity or contents of bag"
	# The folio reads the observation on its own frame, then lays both carried items out.
	await process_frame
	await process_frame
	var folio: Control = view.find_child("Inventory", true, false)
	if folio == null or not folio.book.visible or not folio.bag.ok() \
			or folio.bag.rows.map(func(row: Variant) -> String: return row.name) != ["石材", "銀の指輪"] \
			or not folio._hit_nodes.has(ring.observed_id):
		return "carried items missing from the folio"
	# Closed again, so the return capture shows the place.
	drive.tap(KEY_TAB)
	drive.frame()
	failed = await _still("return")
	if failed != "":
		return failed
	drive.tap(KEY_C)
	drive.frame()
	failed = await _still("return_other")
	if failed != "":
		return failed
	failed = await _reopen()
	if failed != "":
		return failed
	port = drive.view.port
	_stairs(62)
	if port.known_land() != basement or not port.objects.items.is_empty() or drive.here() != landing:
		return "basement memory or pickup lost on revisit"
	# All the way down once more over the floors as they are remembered, and up again.
	for i in floors.size():
		failed = _travel(floors[i].down)
		if failed != "":
			return "back on floor %d: %s" % [i + 1, failed]
		_stairs(62)
	# What lay beside the ring is remembered there, and the ring is not.
	var left: Array = port.objects.items.map(func(item: Dictionary) -> int: return item.observed_id)
	if port.known_land() != last or left != beside or left.has(ring.observed_id):
		return "the last floor is not as it was left"
	failed = _up_every_flight(floors)
	if failed != "":
		return failed
	# The same live world can also be supplied to a fresh scene while below.
	var live: Object = port._world
	landing = drive.here()
	await drive.dispose()
	drive = Driver.new(self, live)
	if drive.view.land.ways().is_empty() or drive.here() != landing or _sky_shown():
		return "opening downstairs lost the exit or basement lighting"
	_stairs(60)
	if drive.here() != gate or not drive.view.land.ways().is_empty():
		return "could not return after reopening the scene"
	print("default stairs: %s -> %s -> %s -> %s, %d g" % [
			gate, landing, Vector2(ring.position) / UNIT, gate, port.objects.bag.weight_g])
	return ""
