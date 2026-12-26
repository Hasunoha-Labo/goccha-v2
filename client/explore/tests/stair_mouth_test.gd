extends SceneTree
## A stair mouth or a shaft opens the drawn ground only while the land holds a perceived one there, or one
## that dissolves in or out under a lid of that ground, through every rebuild of the chunk, and feet stand on the steps drawn, on flat and sloping
## cells. Read from the drawn meshes.

const Kit := preload("res://explore/v1_look/kit.gd")
const TerrainView := preload("res://explore/terrain_view.gd")
const LandView := preload("res://explore/land_view.gd")
const StairView := preload("res://explore/stair_view.gd")
const Landmarks := preload("res://explore/v1_look/landmarks.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const STEP := 0.3
const MOUTH := Vector2i(10, 12)
## North-west, north-east, south-west, south-east, in height steps: the east side is higher.
const SLOPE := Vector4i(2, 4, 2, 4)
## What leaves the ground of its cell open. Feet go down an entrance and into a cave, and stay on
## a shaft's boards.
const OPEN := ["entrance", "cave_mouth", "shaft"]


## Land 128 cells square, level at 2 steps except the mouth's east corners.
class Land:
	extends RefCounted
	var stairs := {"available": false, "return_at": null, "place": "", "ways": []}
	var snapshot := {"entities": []}
	var tree_at := Vector2i(-1, -1)

	func area_size() -> Vector2i:
		return Vector2i(128, 128)

	func player_point() -> Vector3:
		return Vector3.ZERO

	func point(position: Vector2i, _elevation: int) -> Vector3:
		var unit := float(GocchaExplore.UNITS_PER_TILE)
		return Vector3(position.x / unit, 0.0, position.y / unit)

	func terrain(rect: Rect2i) -> Dictionary:
		var area := rect.intersection(Rect2i(Vector2i.ZERO, area_size()))
		var heights := PackedByteArray()
		for y in area.size.y + 1:
			for x in area.size.x + 1:
				var corner := area.position + Vector2i(x, y)
				heights.append(4 if corner == MOUTH + Vector2i(1, 0) or corner == MOUTH + Vector2i.ONE else 2)
		var ground := PackedByteArray()
		ground.resize(area.size.x * area.size.y)
		var natural := PackedByteArray()
		natural.resize(area.size.x * area.size.y)
		if area.has_point(tree_at):
			var local := tree_at - area.position
			natural[local.y * area.size.x + local.x] = 1
		return {"origin": area.position, "size": area.size, "heights": heights, "ground": ground,
				"ground_names": PackedStringArray(["stone"]), "natural": natural,
				"natural_names": PackedStringArray(["", "tree"])}


var _land := Land.new()
var _terrain: Node3D
var _view: Node3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await process_frame
	Runner.run(self, [_sloped_walls, _opens_and_closes, _never_a_hole, _survives_chunk_rebuild, _return_flight_feet, _lid_keeps_fine_plant_look],
			_finish, func(n: int) -> String: return "stair mouth: %d cases" % n)


func _finish() -> void:
	if _view:
		_view.free()


func _open() -> void:
	_view = Node3D.new()
	root.add_child(_view)
	_terrain = TerrainView.new()
	_terrain.name = "Terrain"
	_terrain.step_metres = STEP
	_view.add_child(_terrain)
	_terrain.open(_land)
	var land := LandView.new()
	land.step_metres = STEP
	land.terrain = _terrain
	_view.add_child(land)
	_view.set_meta("land", land)
	_terrain.show_around(_centre(MOUTH), _centre(MOUTH))


func _land_view() -> Node3D:
	return _view.get_meta("land")


static func _centre(cell: Vector2i) -> Vector3:
	return Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)


static func _entry(feature: String) -> Dictionary:
	return {"feature": feature, "corners": SLOPE, "visible": true, "ground": "stone"}


## In the middle of `cell`: a cave leaves some of it at the borders.
func _ground_drawn(cell: Vector2i) -> bool:
	return DrawnGround.height(_terrain, _centre(cell)) != INF


## On the sloping cell the frame lies on the lowest corner; walls of the flight's dark stone
## rise from it to the ground on the north, east and south edges, none on the level west.
func _sloped_walls() -> String:
	var mesh := Kit.feature_mesh(_entry("entrance"), 0, STEP)
	var wall := StairView.flat_colour("stone_dark")
	var base := 2 * STEP
	var tops := {"north": -INF, "east": -INF, "south": -INF, "west": -INF}
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in vertices.size():
		# Vertex colours are stored at 8 bits a channel.
		var off := colours[i] - wall
		if maxf(maxf(absf(off.r), absf(off.g)), absf(off.b)) > 2.0 / 255.0:
			continue
		var v := vertices[i]
		for edge: String in tops:
			var on := {"north": is_zero_approx(v.z), "east": is_equal_approx(v.x, 1.0),
					"south": is_equal_approx(v.z, 1.0), "west": is_zero_approx(v.x)}
			if on[edge]:
				tops[edge] = maxf(tops[edge], v.y)
	var high := 4 * STEP
	if not is_equal_approx(tops.east, high) or not is_equal_approx(tops.north, high) or not is_equal_approx(tops.south, high):
		return "the high edges are not walled up to the ground: %s, ground at %.2f" % [tops, high]
	if tops.west > base + Landmarks.LIFT + 0.001:
		return "the level west edge has a wall up to %.2f" % tops.west
	if mesh.get_aabb().position.y > base - 0.6:
		return "the flight does not go down from the lowest corner: %s" % mesh.get_aabb()
	return ""


## The land's entrance opens the ground of its cell alone; anything else there, or nothing,
## draws the ground again. Feet go down the drawn flight while it is open.
func _opens_and_closes() -> String:
	_open()
	var land := _land_view()
	if not _ground_drawn(MOUTH):
		return "the ground is open before any entrance is perceived"
	land.apply({MOUTH: _entry("entrance")})
	if _ground_drawn(MOUTH):
		return "a perceived entrance left its ground drawn"
	for side: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if not _ground_drawn(MOUTH + side):
			return "the ground beside the mouth was opened at %s" % (MOUTH + side)
	var feet: Vector3 = land.on_ground(_centre(MOUTH), Vector3.INF)
	var node := land.get_node("Cell_%d_%d" % [MOUTH.x, MOUTH.y]) as MeshInstance3D
	var drawn := _carried(DrawnGround.upward_faces(node), feet)
	if absf(drawn - feet.y) > 0.002 or feet.y > 2 * STEP - 0.1:
		return "in the mouth the feet are at %.3f, the flight drawn at %.3f" % [feet.y, drawn]
	# Another thing there, or nothing, and the entrance again: each dissolves, and the ground with it.
	for feature: String in ["landmark", "entrance", "", "shaft", "landmark", "cave_mouth", "", "entrance"]:
		var opens := feature in OPEN
		land.apply({MOUTH: _entry(feature)})
		land.advance(LandView.REVEAL * 0.5)
		var failed := _closed_over()
		if failed != "":
			return "halfway to \"%s\" %s" % [feature, failed]
		if _lid() == null:
			return "the ground did not dissolve halfway to \"%s\"" % feature
		if not is_equal_approx(land.on_ground(_centre(MOUTH), Vector3.INF).y, _terrain.height(_centre(MOUTH))):
			return "feet go down a flight that is not whole, halfway to \"%s\"" % feature
		land.advance(LandView.REVEAL * 0.6)
		if _ground_drawn(MOUTH) == opens or _lid() != null:
			return "the ground is not settled once \"%s\" is fully drawn" % feature
		if (land.on_ground(_centre(MOUTH), Vector3.INF).y < _terrain.height(_centre(MOUTH)) - 0.1) != (feature in ["entrance", "cave_mouth"]):
			return "feet do not stand on what is drawn for \"%s\"" % feature
	return ""


## Whatever is reported there and whenever, in every frame the ground is drawn or its lid and
## what opens it share out the cell, and once nothing changes only an entrance or a shaft leaves it open.
func _never_a_hole() -> String:
	var land := _land_view()
	var random := RandomNumberGenerator.new()
	random.seed = 60
	var lids := 0
	for run in 200:
		var told := []
		for change in 4:
			var entry := _entry(["entrance", "cave_mouth", "shaft", "landmark", "tower", ""][random.randi() % 6])
			entry.visible = random.randf() < 0.7
			told.append(entry.feature)
			land.apply({MOUTH: entry})
			for i in random.randi_range(1, 4):
				land.advance(LandView.REVEAL * random.randf_range(0.02, 0.4))
				var failed := _closed_over()
				if failed != "":
					return "after %s %s" % [told, failed]
				lids += int(_lid() != null)
		land.advance(LandView.REVEAL * 3)
		if _ground_drawn(MOUTH) == (told.back() in OPEN) or _lid() != null:
			return "after %s the ground is not settled" % [told]
	if lids < 200:
		return "only %d frames had a lid" % lids
	land.apply({MOUTH: _entry("entrance")})
	land.advance(LandView.REVEAL * 1.1)
	return ""


func _lid() -> Node3D:
	return _terrain.get_node_or_null("Lid_%d_%d" % [MOUTH.x, MOUTH.y])


## Whether nothing behind the land shows at the mouth, or what is wrong.
func _closed_over() -> String:
	var lid := _lid()
	if _ground_drawn(MOUTH):
		return "" if lid == null else "a lid lies on ground that is drawn"
	var node := _land_view().get_node_or_null("Cell_%d_%d" % [MOUTH.x, MOUTH.y]) as MeshInstance3D
	if node == null:
		return "the ground is open and nothing stands there"
	var mouths := OPEN.map(func(feature: String) -> AABB: return Kit.feature_mesh(_entry(feature), LandView.variant(MOUTH), STEP).get_aabb())
	var covers := []
	for part: MeshInstance3D in [node] + node.find_children("*", "MeshInstance3D", false, false):
		if part.mesh == null or part.mesh.get_aabb() not in mouths:
			continue
		covers.append(part.get_surface_override_material(0))
	if lid != null:
		covers.append(lid.get_node("Ground").material_override)
	# At the same threshold one keeps the pixels that the other leaves.
	for cover: ShaderMaterial in covers:
		if cover == null or covers.any(func(other: ShaderMaterial) -> bool:
				return other != null and other.get_shader_parameter("coverage") == cover.get_shader_parameter("coverage") \
						and other.get_shader_parameter("retiring") != cover.get_shader_parameter("retiring")):
			return ""
	return "the ground is open where nothing fills it"


## A chunk let go far away and drawn again keeps the mouth open.
func _survives_chunk_rebuild() -> String:
	var far := Vector3(120.0, 0.0, 120.0)
	var old := DrawnGround.chunk_over(_terrain, MOUTH)
	_terrain.reach = 0.5
	_terrain.show_around(far, far)
	if is_instance_valid(old) and old.get_parent() == _terrain:
		return "the mouth's chunk was not let go"
	for i in 8:
		_terrain.show_around(_centre(MOUTH), _centre(MOUTH))
	var chunk := DrawnGround.chunk_over(_terrain, MOUTH)
	if chunk == null or chunk == old:
		return "the mouth's chunk was not drawn again"
	if _ground_drawn(MOUTH) or not _ground_drawn(MOUTH + Vector2i.RIGHT):
		return "the redrawn chunk lost the mouth or opened its neighbour"
	return ""


## On the return flight below, feet stand on its treads, and beside it on the floor; a rail
## beside a tread does not lift them.
func _return_flight_feet() -> String:
	var cell := Vector2i(40, 40)
	var at := Vector2i(cell) * GocchaExplore.UNITS_PER_TILE + Vector2i.ONE * (GocchaExplore.UNITS_PER_TILE / 2)
	_land.stairs.ways = [{"at": at, "leads": "up", "outside": true}]
	var land := _land_view()
	land.refresh_sites(_land)
	var stair := StairView.create(_land.point(at, 0))
	_view.add_child(stair)
	var flight := stair.get_node("Flight") as MeshInstance3D
	var faces := DrawnGround.upward_faces(flight)
	var centre := _centre(cell)
	# Up the flight the rail climbs to 1.02 m beside a 0.77 m tread: out of any stride.
	for spot: Vector2 in [Vector2(0, 0), Vector2(0.2, 0), Vector2(0.3, 0), Vector2(0.33, 0), Vector2(-0.3, 0),
			Vector2(0.3, -0.4), Vector2(-0.3, -0.4), Vector2(0.3, 0.3)]:
		var point := centre + Vector3(spot.x, 0.0, spot.y)
		var feet: Vector3 = land.on_ground(point, Vector3.INF)
		# Only the treads along the flight from the body may carry it.
		var reach := -INF
		for dz in [-StairView.STRIDE, 0.0, StairView.STRIDE]:
			for h: float in DrawnGround.heights_under(faces, Vector2(point.x, point.z + dz)):
				reach = maxf(reach, h)
		var under := DrawnGround.heights_under(faces, Vector2(point.x, point.z))
		if under.is_empty() or feet.y > reach + 0.002 or feet.y < under.max() - 0.002:
			return "on the return flight at %s the feet are at %.3f, treads under %s" % [spot, feet.y, under]
	var beside: Vector3 = land.on_ground(centre + Vector3(0.8, 0.0, 0.0), Vector3.INF)
	if not is_equal_approx(beside.y, _terrain.height(beside)):
		return "beside the return flight the feet are at %.3f" % beside.y
	_land.stairs.ways = []
	land.refresh_sites(_land)
	if not is_equal_approx(land.on_ground(centre, Vector3.INF).y, _terrain.height(centre)):
		return "feet still climb a return flight that is gone"
	stair.free()
	return ""


## A dissolving lid over a cell that holds a fine plant keeps its bark, wind and two-sided sheets.
func _lid_keeps_fine_plant_look() -> String:
	var cell := Vector2i(14, 14)
	_land.tree_at = cell
	_terrain._data.clear()
	_terrain.lay_lid(cell, 0.5, true)
	var lid := _terrain.get_node_or_null("Lid_%d_%d" % [cell.x, cell.y]) as Node3D
	var failure := ""
	var checked := 0
	if lid == null:
		failure = "no lid built for a cell with a fine plant"
	else:
		for part: GeometryInstance3D in lid.get_children():
			if part.name == &"Ground":
				continue
			var mesh: Mesh = part.multimesh.mesh if part is MultiMeshInstance3D and part.multimesh != null \
					else part.mesh if part is MeshInstance3D else null
			var source := OwnLook.of(mesh)
			if source == null:
				continue
			checked += 1
			var over := part.material_override as ShaderMaterial
			if over == null or over.shader != OwnLook.REVEAL_SHEETS:
				failure = "fine plant lid part does not use the dissolve shader"
				break
			if over.get_shader_parameter("own_look") != true:
				failure = "fine plant lid lost own_look"
				break
			for uniform: String in ["bark", "even", "wind", "toward"]:
				if over.get_shader_parameter(uniform) != source.get_shader_parameter(uniform):
					failure = "fine plant lid has %s=%s instead of %s" % [uniform, over.get_shader_parameter(uniform), source.get_shader_parameter(uniform)]
					break
			if failure != "":
				break
	_terrain.lift_lid(cell)
	_land.tree_at = Vector2i(-1, -1)
	_terrain._data.clear()
	if failure == "" and checked == 0:
		return "no fine plant part was found on the lid"
	return failure


static func _carried(faces: PackedVector3Array, feet: Vector3) -> float:
	var near := INF
	for dz in [-DrawnGround.REACH, 0.0, DrawnGround.REACH]:
		for h: float in DrawnGround.heights_under(faces, Vector2(feet.x, feet.z + dz)):
			if absf(h - feet.y) < absf(near - feet.y):
				near = h
	return near
