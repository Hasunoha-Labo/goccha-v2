extends "floor_save_test.gd"
## Shelves of the game's own crypt whose lids came loose, through the real world: one that holds
## something and one that holds nothing look, read and are marked alike until each is open. A click
## takes the lid off, the window shows what is in it, somebody stands on the cell before it, and a
## journey saved and resumed keeps the lid off.

const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const Furniture := preload("res://furniture/furniture.gd")
const AJAR := preload("res://explore/cave/cave_set_in.gd").AJAR
## On the floor in the middle, from where one arrives: to where one looks at each of two shelves.
const TO_THE_SHELVES: Array[Array] = [
	[Vector2(18.5, 19.5), Vector2(15.5, 20.5)],
	[Vector2(18.5, 19.5), Vector2(26.5, 19.5), Vector2(26.5, 26.5), Vector2(26.5, 34.5)],
]


func _cases() -> Array:
	return [_two_shelves_below]


func _two_shelves_below() -> String:
	await _open("shelf")
	var failure := _reach_the_stairs()
	if failure != "":
		return failure
	_use_stairs()
	failure = CryptByStart.go(drive.view.port, CryptByStart.DOWN[0], drive.frame.bind(8 * TICK))
	if failure != "":
		return failure
	_use_stairs()
	var looks := []
	var held := []
	for way: Array in TO_THE_SHELVES:
		failure = CryptByStart.go(drive.view.port, way, drive.frame.bind(8 * TICK))
		if failure != "":
			return failure
		drive.frame()
		var row := _nearest()
		if row.is_empty() or row.opened or not row.visible:
			return "before a shelf: %s of %s" % [row, drive.view.port.objects.chests]
		looks.append(_look(row))
		var got := await _opens(row)
		if got[0] != "":
			return got[0]
		held.append(got[1])
	if not looks[0][5].ends_with(AJAR):
		return "the wall shows %s" % looks[0][5]
	if looks[0] != looks[1]:
		return "they differ before anybody opened them: %s" % [looks]
	print("alike: %s, in them: %s" % [looks[0], held])
	return "" if held.has(0) and held.max() > 0 else "both are alike inside too: %s" % [held]


## The shelf that opens nearest to the player.
func _nearest() -> Dictionary:
	var best := {}
	for row: Dictionary in drive.view.port.objects.chests:
		if not row.blocks and (best.is_empty() or _away(row) < _away(best)):
			best = row
	return best


func _away(row: Dictionary) -> float:
	return drive.here().distance_to(Vector2(row.position) / GocchaExplore.UNITS_PER_TILE)


func _wall(row: Dictionary) -> Vector2i:
	var at := Vector2(row.position) / GocchaExplore.UNITS_PER_TILE - Vector2(sin(row.heading), cos(row.heading))
	return Vector2i(at.floor())


func _front(id: int) -> Node3D:
	return drive.view.chests.shown(id).get_node("Front")


## Over the middle of the place in the wall.
func _pixel(id: int) -> Vector2:
	var place := _front(id).get_node("Place") as MeshInstance3D
	return drive.view.camera.unproject_position(place.global_transform * place.mesh.get_aabb().get_center())


## All that tells one from another from outside: what the pointer, the menu, the mark and the wall say.
func _look(row: Dictionary) -> Array:
	var view := drive.view
	var id: int = row.observed_id
	var met: Dictionary = view.pointer.at(_pixel(id))
	drive.click(MOUSE_BUTTON_RIGHT, _pixel(id))
	var labels: Array = view.menu.menu._main_box.find_children("*", "Button", true, false).map(func(one: Button) -> String: return one.text)
	var title: String = view.menu._title(view.menu.target) if view.menu.is_open() else "no menu"
	view.menu.close()
	var marked: bool = view.pickup.marked() == id and view.holder_ring.visible
	var keys := row.keys()
	keys.sort()
	# `_b` is a cell-hashed decorative variant of the same ajar shelf, independent of contents.
	var wall_look: String = view.terrain.placed.drawn_in(_wall(row)).replace("_b ", " ")
	return [met.get("kind"), met.get("id") == id, title, labels, marked, wall_look,
			_front(id).get_node("Lid").visible, keys, view.port.query_loot(id), view.port.query_open_chest(id)]


## Opened by a click, looked into, emptied, saved and resumed: ["" or what went wrong, how much was in it].
func _opens(row: Dictionary) -> Array:
	var view := drive.view
	var id: int = row.observed_id
	var said: Array[String] = []
	view.loot.feedback.connect(func(message: String) -> void: said.append(message))
	drive.click(MOUSE_BUTTON_LEFT, _pixel(id))
	for i in 400:
		drive.frame()
		if view.chests.raised(id) > 0.0:
			break
	var lid := _front(id).get_node("Lid") as MeshInstance3D
	var way: float = view.chests.raised(id)
	if way <= 0.0 or way >= 0.95 or not lid.visible or view.loot.visible or not view.port.chest(id).opened:
		return ["the lid at %s after a click: %s" % [way, view.port.issued.slice(-3)], 0]
	for i in 60:
		drive.frame()
	var open: String = Furniture.row(view.terrain.placed._opening[_wall(row)][0]).lid.open
	if view.chests.raised(id) != 1.0 or view.terrain.placed.drawn_in(_wall(row)) != open:
		return ["at rest: the lid at %s, the wall %s" % [view.chests.raised(id), view.terrain.placed.drawn_in(_wall(row))], 0]
	if drive.here().distance_to(Vector2(row.position) / GocchaExplore.UNITS_PER_TILE) > 1.0:
		return ["opened from %s" % drive.here(), 0]
	var inside: Dictionary = view.port.query_loot(id)
	if inside.reason != "":
		return ["the open one says %s" % [inside], 0]
	var count: int = inside.items.size()
	if view.loot.visible != (count > 0) or said != ([] if count > 0 else ["棚墓には骨しか残っていない。"]):
		return ["with %d in it the window is %s and says %s" % [count, view.loot.visible, said], 0]
	if count > 0:
		if view.port.loot_action(id, 0, "take_all") != "":
			return ["what is in it cannot be taken: %s" % [inside], 0]
		drive.frame()
	if not view.port.query_loot(id).items.is_empty():
		return ["not emptied: %s" % [view.port.query_loot(id)], 0]
	view.loot.close()
	# Nothing stands on the ground before it.
	var at := Vector2(row.position) / GocchaExplore.UNITS_PER_TILE
	var failure := CryptByStart.go(view.port, [at], drive.frame.bind(8 * TICK))
	if failure != "":
		return [failure, 0]
	var leans := lid.global_transform
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return [failure, 0]
	view = drive.view
	drive.frame()
	lid = _front(id).get_node("Lid")
	if not view.port.chest(id).opened or not lid.visible or not lid.global_transform.is_equal_approx(leans) \
			or view.terrain.placed.drawn_in(_wall(row)) != open or not view.port.query_loot(id).items.is_empty():
		return ["resumed with the lid at %s, not %s, the wall %s" % [lid.global_transform, leans, view.terrain.placed.drawn_in(_wall(row))], 0]
	return ["", count]
