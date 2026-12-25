extends RefCounted
## Ground and walls for the pictures of plants: hand-made land in the bridge's terrain form, drawn
## by the game's own kit. Test-only.

const Kit := preload("res://explore/v1_look/kit.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const Water := preload("res://explore/water/water.gd")
## A step of ground, which all flat land here is high, and how far below it the face of water lies (crates/water SUNK).
const STEP := 0.3
const SUNK := 0.14
## A masonry wall below ground (cave_look.gd HEIGHT, and its INSET from the cell's edge).
const WALL := CaveLook.HEIGHT
const FACE := 0.07
## How far the edge of its top stands inside the cell.
const EDGE := 0.02
## From the foot of a wall's face to where what hangs from its top has its origin.
const LEDGE := Vector3(0, WALL, FACE - EDGE)


## Land of `size` cells whose `cell` answers [ground, tree] and `level` a corner's height in steps.
static func data(size: Vector2i, cell: Callable, level: Callable) -> Dictionary:
	var made := {
		"origin": Vector2i.ZERO, "size": size,
		"heights": PackedByteArray(), "ground": PackedByteArray(), "natural": PackedByteArray(),
		"ground_names": PackedStringArray(["grass", "road", "dirt", "stone", "water", "rock"]),
		"natural_names": PackedStringArray(["", "tree"]),
	}
	for z in size.y + 1:
		for x in size.x + 1:
			made.heights.append(level.call(x, z))
			if x < size.x and z < size.y:
				var said: Array = cell.call(x, z)
				made.ground.append(made.ground_names.find(said[0]))
				made.natural.append(int(said[1]))
	return made


## The land as the game draws it, with its clear water over a dug bed; `light` tells the water its sky.
static func land(made: Dictionary, light: Node = null) -> Node3D:
	var bounds := Rect2i(Vector2i.ONE, made.size - Vector2i.ONE * 2)
	var ground := Kit.chunk(made, bounds)
	if light != null and made.ground.has(made.ground_names.find("water")):
		var port := Port.new()
		port.made = made
		var water: Water = Water.of(port, made.size, STEP)
		var seen := {}
		for z in made.size.y:
			for x in made.size.x:
				seen[Vector2i(x, z)] = {"visible": true, "feature": ""}
		water.see(seen)
		water.lay(ground, bounds)
		water.advance(0.0, light)
		ground.set_meta("water", water)
	return ground


## The shape of a hand-made land, asked for as the bridge's.
class Port extends RefCounted:
	var made: Dictionary

	func terrain(_area: Rect2i) -> Dictionary:
		return made


## How high the origin of a plant stands on flat land.
static func level(row: Dictionary) -> float:
	return STEP - (SUNK if row.mount == "water" else 0.0)


## A flat square with the ground the plant wants under it: grass, or a strip of water or earth, `half` metres to each end of its middle.
static func plain(side: int, row: Dictionary, half := 1e6) -> Dictionary:
	var kind := "grass"
	if row.mount == "water":
		kind = "water"
	elif row.mount in ["wall", "ledge"]:
		kind = "stone"
	elif row.on[0] != "grass":
		kind = row.on[0]
	return data(Vector2i(side, side), func(x: int, z: int) -> Array:
		var off := absi(x - z) if row.mount not in ["wall", "ledge"] else 9
		if absf(x + z + 1 - side) * sqrt(0.5) > half:
			off = 9
		return [kind if off < 3 or row.mount in ["wall", "ledge"] else "grass", false],
		func(_x: int, _z: int) -> int: return 1)


## A cell of wall behind `at`, whose face is the plane z = at.z: a house's, or masonry.
static func wall(parent: Node3D, at: Vector3, house := false, high := WALL) -> void:
	if house:
		var body := MeshInstance3D.new()
		body.mesh = Kit.feature_mesh({"feature": "house", "corners": Vector4i.ZERO}, 0)
		# A house's wall stands 3/32 m inside its cell.
		body.position = at + Vector3(-0.5, 0, -1.0 + 3.0 / 32.0)
		parent.add_child(body)
		return
	for part: Array in [[Vector3(1, high, 1), Vector3(0, high * 0.5, -0.5)], [Vector3(1, 0.17, 1.14), Vector3(0, 0.085, -0.5)], [Vector3(1, 0.1, 1.1), Vector3(0, high - 0.05, -0.5)]]:
		var body := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = part[0]
		body.mesh = box
		body.position = at + part[1]
		var paint := StandardMaterial3D.new()
		var stones := CaveLook.walls("ruins")
		paint.albedo_texture = stones.side_picture
		paint.albedo_color = stones.side_tint
		paint.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		paint.uv1_triplanar = true
		paint.uv1_scale = Vector3.ONE / float(stones.side_metres.x)
		body.material_override = paint
		parent.add_child(body)


## The height in the middle of a cell and the way up there, as kit.gd stands trees and lays grass.
static func spot(made: Dictionary, cell: Vector2i) -> Array:
	var at := func(x: int, z: int) -> float: return made.heights[z * (made.size.x + 1) + x] * 0.3
	var nw: float = at.call(cell.x, cell.y)
	var ne: float = at.call(cell.x + 1, cell.y)
	var sw: float = at.call(cell.x, cell.y + 1)
	var se: float = at.call(cell.x + 1, cell.y + 1)
	var up := Vector3(nw + sw - ne - se, 2.0, nw + ne - sw - se).normalized()
	return [Vector3(cell.x + 0.5, (nw + se) * 0.5, cell.y + 0.5), up]


## Many of one mesh in one draw, as kit.gd batches its trees.
static func batch(parent: Node3D, mesh: Mesh, places: Array) -> void:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.mesh = mesh
	many.instance_count = places.size()
	for i in places.size():
		many.set_instance_transform(i, places[i])
	var node := MultiMeshInstance3D.new()
	node.multimesh = many
	parent.add_child(node)
