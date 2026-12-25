extends SceneTree
## The houses of the towns in the game's own scene, on a meadow: none is missing near the character,
## the others come one after another off the frame, each looks remembered like all else that is out
## of sight, and one that stands before the character is seen through as a whole, down to the ground.

const Driver := preload("res://explore/tests/driver.gd")
const Town := preload("res://explore/tests/town_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const HouseView := preload("res://explore/house_view.gd")
const LandView := preload("res://explore/land_view.gd")
const Daylight := preload("res://explore/daylight.gd")
const Exterior := preload("res://exterior/exterior.gd")
const Form := preload("res://explore/see_through/form.gd")
const KINDS := ["house", "general_store", "tavern_inn", "town_hall", "chapel", "smithy", "storehouse"]

var world: Town
var drive: Driver
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_none_is_missing_nearby, _is_there_after_the_stairs, _comes_into_view_once, _looks_remembered_out_of_sight, _is_made_anew,
			_is_seen_through_as_a_whole, _no_sun_falls_in, _a_thread_draws_the_same],
			_close, func(count: int) -> String: return "houses in the scene: %d cases%s" % [count, _summary])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _town(at: Vector2, houses: Dictionary[Vector2i, Dictionary]) -> void:
	await _close()
	world = load("res://explore/tests/town_world.gd").new(Town.meadow(Vector2i(64, 40)), at)
	for corner in houses:
		world.build(houses[corner], corner)
	drive = Driver.new(self, world)


func _view() -> HouseView:
	return drive.view.houses


func _house(at: Vector2i) -> HouseView.House:
	return _view()._houses.get(at)


## Waits until every house told of stands, and has come into view.
func _all_stand() -> String:
	for i in 2000:
		drive.frame(0.02)
		if _view()._waiting.is_empty():
			for k in 60:
				drive.frame(0.02)
			return ""
		OS.delay_msec(2)
	return "the houses never came to stand"


## However the character goes about, no house is missing that is near; at an arrival none is within
## ARRIVAL. The others are not waited for, and all come in the end.
func _none_is_missing_nearby() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 240
	var houses: Dictionary[Vector2i, Dictionary] = {}
	var all := Town.kinds("house")
	for i in 12:
		houses[Vector2i(4 + i % 6 * 10, 6 + i / 6 * 16)] = all[i]
	await _town(Vector2(8.0, 3.0), houses)
	drive.frame()
	for at in houses:
		var away := HouseView._away(world.standing[at], drive.view.port.player_point())
		if away < HouseView.ARRIVAL and (_house(at) == null or _house(at).shown < LandView.REVEAL):
			return "at the arrival the house %.1f m off is missing" % away
	var first: int = _view()._houses.size()
	if first == houses.size():
		return "all %d houses were waited for" % first
	var late := 0
	for i in 40:
		world.warp(Vector2(rng.randf_range(2.0, 62.0), rng.randf_range(2.0, 38.0)))
		drive.frame()
		for at in houses:
			var away := HouseView._away(world.standing[at], drive.view.port.player_point())
			if _house(at) == null:
				late += 1
				if away < HouseView.NEAR:
					return "the house %.1f m off is missing" % away
	var wrong := _all_stand()
	if wrong != "" or _view()._houses.size() != houses.size():
		return "%s; %d of %d stand" % [wrong, _view()._houses.size(), houses.size()]
	_summary += ", %d of %d there at once" % [first, houses.size()]
	return ""


## The view starts anew on another floor, and back above ground every house the character knows is there.
func _is_there_after_the_stairs() -> String:
	var houses: Dictionary[Vector2i, Dictionary] = {}
	for i in 4:
		houses[Vector2i(4 + i * 14, 8)] = Town.kinds("house")[i]
	await _town(Vector2(8.0, 5.0), houses)
	var wrong := _all_stand()
	if wrong != "":
		return wrong
	var before := _view()
	drive.view._take_stairs()
	if is_instance_valid(before):
		return "the view did not start anew"
	for at in houses:
		var away := HouseView._away(world.standing[at], drive.view.port.player_point())
		if away < HouseView.ARRIVAL and _house(at) == null:
			return "the house %.1f m off is missing after the stairs" % away
	wrong = _all_stand()
	return wrong if wrong != "" or _view()._houses.size() == houses.size() else \
			"only %d of %d houses are there after the stairs" % [_view()._houses.size(), houses.size()]


## The first house one meets on the way comes into view as any other does, also when it is made anew
## meanwhile.
func _comes_into_view_once() -> String:
	var at := Vector2i(20, 14)
	var houses := Town.kinds("house")
	await _town(Vector2(12.0, 15.0), {})
	for i in 4:
		drive.frame(0.02)
	world.build(houses[0], at)
	while _house(at) == null:
		drive.frame(0.02)
	var first := _house(at)
	world.build(houses[3], at)
	var before := first.shown
	if before >= LandView.REVEAL * 0.5:
		return "the first house is there at once"
	for i in 2000:
		drive.frame(0.0001)
		if _house(at) != first:
			return "" if _house(at).shown < LandView.REVEAL * 0.5 + 0.0001 * i else "made anew it is there at once"
		OS.delay_msec(2)
	return "it was not made anew"


## One that comes to stand or goes out of sight goes by the same clock as all else on the land.
func _looks_remembered_out_of_sight() -> String:
	var at := Vector2i(20, 14)
	var stone := Vector2i(18, 12)
	await _town(Vector2(4.0, 4.0), {at: Town.kinds("house")[0]})
	world.stand(stone, "landmark")
	var wrong := _all_stand()
	if wrong != "":
		return wrong
	if _house(at).memory != 1.0:
		return "a house out of sight looks remembered by %.2f" % _house(at).memory
	world.warp(Vector2(20.5, 12.5))
	for i in 40:
		drive.frame(0.02)
	if _house(at).memory != 0.0:
		return "a house in sight looks remembered by %.2f" % _house(at).memory
	world.warp(Vector2(40.0, 30.0))
	for i in 40:
		drive.frame(0.02)
		var node: MeshInstance3D = drive.view.land._nodes[stone]
		var body: MeshInstance3D = _house(at).outside.bodies[0]
		if node.material_overlay != body.material_overlay:
			return "after %.2f s the house and the landmark beside it are not equally grey" % (0.02 * (i + 1))
	return "" if _house(at).memory == 1.0 else "it never looked remembered"


## What it was stays until what it is now is ready, and it never comes into view a second time.
func _is_made_anew() -> String:
	var at := Vector2i(20, 14)
	var houses := Town.kinds("house")
	await _town(Vector2(4.0, 20.0), {at: houses[0]})
	var wrong := _all_stand()
	if wrong != "":
		return wrong
	var before := _house(at)
	world.standing.erase(at)
	world.build(houses[3], at)
	for i in 2000:
		drive.frame(0.02)
		if _house(at) == null:
			return "nothing stood there meanwhile"
		if _house(at).shown < LandView.REVEAL:
			return "what is made anew comes into view again"
		if _view()._waiting.is_empty():
			break
		OS.delay_msec(2)
	if is_instance_valid(before):
		return "what stood there before still does"
	return "" if _house(at).row.look == houses[3].look else "it still looks as it did"


## Of every kind: before the character all of its outside goes, down to the ground, and no flower stands
## on the ground that shows. It all comes back.
func _is_seen_through_as_a_whole() -> String:
	for i in KINDS.size():
		var at := Vector2i(20, 14)
		var house: Dictionary = Town.kinds(KINDS[i])[i % 4]
		await _town(Vector2(4.0, 4.0), {at: house})
		var wrong := _all_stand()
		if wrong != "":
			return wrong
		# Right behind its north wall, seen from the south.
		var hero := Vector2(at.x + house.storeys[0].rows[0].rstrip("_").length() - 0.5, at.y - 0.6)
		world.warp(hero)
		for k in 4:
			drive.frame(0.5)
		var node := _house(at)
		var thin := node.find_children("Thin_*", "Node3D", false, false)
		if thin.size() != 1 or node.outside.shade.visible \
				or node.outside.bodies.any(func(body: MeshInstance3D) -> bool: return body.layers != 0):
			return "a %s before the character is not seen through" % KINDS[i]
		var form: Form = node.thing.form
		if form.foot.get_surface_count() != 0 or form.rest.get_aabb().position.y > 0.01:
			return "something of a %s stays solid" % KINDS[i]
		var plant := _plant_in(HouseView.cells_of(node.row))
		if plant != "":
			return plant
		world.warp(Vector2(hero.x, at.y + 16.0))
		for k in 4:
			drive.frame(0.5)
		if not node.find_children("Thin_*", "Node3D", false, false).is_empty() or not node.outside.shade.visible \
				or node.outside.bodies.any(func(body: MeshInstance3D) -> bool: return body.layers != 1):
			return "a %s behind the character stays see-through" % KINDS[i]
		# Ground that is drawn anew stays clear.
		var key: Vector2i = drive.view.terrain._key(at)
		drive.view.terrain._rebuild(key)
		plant = _plant_in(HouseView.cells_of(node.row))
		if plant != "":
			return "after the ground was drawn anew " + plant
	return ""


func _plant_in(cells: Array[Vector2i]) -> String:
	var others := 0
	for chunk: Node3D in drive.view.terrain._chunks.values():
		var meadows: Dictionary = chunk.get_meta("meadows")
		for cell: Vector2i in meadows:
			var shown: bool = meadows[cell][2].basis.determinant() > 0.0
			if shown and cell in cells:
				return "a plant grows at %s in the house" % cell
			others += int(shown)
	return "" if others > 0 else "no plant grows anywhere"


## The shadow of a house has no hole: from anywhere on the ground inside its walls the sun is hidden
## at every hour. Else a patch of light would lie there when the house is seen through. A ray may still
## slip past where two parts meet; a window left open lets in ten times as many as are allowed here.
func _no_sun_falls_in() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 47
	var rays := 0
	var through := []
	for i in KINDS.size() * 2:
		var house: Dictionary = Town.kinds(KINDS[i % KINDS.size()])[i % 4]
		var outside := Exterior.outside(house)
		var shape: TriangleMesh = outside.shade.mesh.generate_triangle_mesh()
		outside.free()
		var cells := HouseView.cells_of({"at": Vector2i.ZERO, "storeys": house.storeys})
		for k in 600:
			var from: Array = Daylight.look(rng.randi_range(0, 24 * 60 - 1), false).from
			var cell := cells[rng.randi_range(0, cells.size() - 1)]
			var point := Vector3(cell.x + rng.randf(), 0.01, cell.y + rng.randf())
			if from[2] <= 0.0 or _in_a_wall(point, cells):
				continue
			rays += 1
			if shape.intersect_ray(point, Basis.from_euler(Vector3(-deg_to_rad(from[1]), deg_to_rad(from[0]), 0.0)).z).is_empty():
				through.append([house.kind, point, from])
	_summary += ", %d of %d rays of the sun fall in" % [through.size(), rays]
	return "" if through.size() * 1000 <= rays else "%d of %d rays of the sun fall in: %s" % [through.size(), rays, through.slice(0, 5)]


static func _in_a_wall(point: Vector3, cells: Array[Vector2i]) -> bool:
	const THICK := 0.15
	for x: float in [-THICK, 0.0, THICK]:
		for z: float in [-THICK, 0.0, THICK]:
			if Vector2i(floori(point.x + x), floori(point.z + z)) not in cells:
				return true
	return false


## What a thread works out for the see-through parts are the faces the house is drawn with.
func _a_thread_draws_the_same() -> String:
	for kind: String in KINDS:
		var house: Dictionary = Town.kinds(kind)[1]
		var drawn := Exterior.draw(house)
		var outside := Exterior.stand(drawn)
		var one := 0.0
		for body in outside.bodies:
			for surface in body.mesh.get_surface_count():
				one += _area(body.mesh.surface_get_arrays(surface))
		outside.free()
		var other := 0.0
		for surface: Array in drawn.surfaces():
			other += _area(surface[0])
		if one <= 0.0 or absf(one - other) > one * 0.001:
			return "of a %s %.2f m² are drawn, %.2f m² go see-through" % [kind, one, other]
	return ""


static func _area(arrays: Array) -> float:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var all := 0.0
	for t in range(0, order.size(), 3):
		all += (points[order[t + 1]] - points[order[t]]).cross(points[order[t + 2]] - points[order[t]]).length() / 2.0
	return all
