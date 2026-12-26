extends RefCounted
## v1 ba6af630 src/view/{zone_terrain_chunk_3d,ground_mesh_3d,zone_landscape_3d}.gd.
## Data is terrain v0 for bounds.grow(HALO), clipped to the region by the bridge.
## The halo supplies corner blends, normals and how paving lies only: one cell of it is
## enough where nothing is paved. No skirts or instances are emitted for it. Parent the returned node at world origin.
## Land the observer never saw is the ground UNKNOWN: nothing is drawn there, and
## the land beside it looks the same whatever it is.

const Picking := preload("res://explore/v1_look/picking.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const Features := preload("res://explore/v1_look/features.gd")
const Upland := preload("res://explore/v1_look/upland.gd")
const Paving := preload("res://explore/v1_look/paving.gd")
const Plants := preload("res://plants/plants.gd")
const HALO := Paving.REACH
const TILES := {
	"grass": preload("res://assets/v1/terrain/tile_grass.png"),
	"road": preload("res://assets/v1/terrain/tile_road.png"),
	"dirt": preload("res://assets/v1/terrain/tile_earth_bed.png"),
	"stone": preload("res://assets/v1/terrain/tile_stone_floor.png"),
	"rock": preload("res://assets/v1/terrain/tile_bedrock.png"),
	"cartway": preload("res://assets/v2/terrain/tile_setts.png"),
	"footway": preload("res://assets/v2/terrain/tile_flags.png"),
}
## What `stone` is above ground, where the land's rock lies bare; below ground it is a laid floor.
const STONY := preload("res://assets/v2/terrain/tile_stony.png")
const WEIGHTS := {
	"road": Color(1, 0, 0, 0), "dirt": Color(0, 1, 0, 0),
	"rock": Color(0, 0, 1, 0), "stone": Color(0, 0, 0, 1),
	# Its verge is trodden earth.
	"cartway": Color(0, 1, 0, 0),
}
const UNKNOWN := "unknown"
## Cells along the squares a chunk's trees and rock are drawn in. The renderer leaves out what is
## out of view by whole batches: smaller ones draw fewer triangles, in more draw calls.
const BATCH := 8
static var _material: ShaderMaterial


static func ground_height(entry: Dictionary, step_metres: float, u: float, v: float) -> float:
	var h: Vector4i = entry.corners
	if u >= v:
		return (h.x + (h.y - h.x) * u + (h.w - h.y) * v) * step_metres
	return (h.x + (h.w - h.z) * u + (h.z - h.x) * v) * step_metres


## Caller caches by feature, corners, variant and step. The mesh uses the
## north-west corner as its origin, with absolute y and no underlying floor.
static func feature_mesh(entry: Dictionary, variant: int, step_metres := 0.3) -> ArrayMesh:
	return Features.build(entry, posmod(variant, 4), step_metres)


## World coordinates. A tree belongs to its root cell; grass is not a target.
static func natural_boxes(data: Dictionary, cell: Vector2i, step_metres := 0.3) -> Array[AABB]:
	return Picking.natural(data, cell, step_metres)


## Same cell-local frame and variant as feature_mesh. No targets for bare terrain.
static func feature_boxes(entry: Dictionary, variant: int, step_metres := 0.3) -> Array[AABB]:
	return Picking.feature(entry, posmod(variant, 4), step_metres)


## Every tree and rock that chunk() can set on the land.
static func standing() -> Array[ArrayMesh]:
	var found: Array[ArrayMesh] = []
	for variant in 3:
		found.append(Grid.ridge(variant))
	for species in Vegetation.PINES.size():
		found.append(Grid.pine(species))
	return found


## `openings` holds world cells whose ground is open: perceived stair mouths, which draw their own
## pit and walls. With each go the triangles of ground it leaves, by places in the cell. `below` is
## what the ground is painted with below ground, where the walls are not the kit's. `no_rock` holds
## world cells where generic rock ridges are suppressed because a known cave outcrop stands there.
static func chunk(data: Dictionary, bounds: Rect2i, step_metres := 0.3, openings := {}, below: Material = null, no_rock := {}) -> Node3D:
	var root := Node3D.new()
	var region := Rect2i() if data.is_empty() else bounds.intersection(Rect2i(data.origin, data.size))
	root.set_meta("bounds", region)
	if not region.has_area():
		return root
	root.position = Vector3(region.position.x, 0, region.position.y)
	# Empty underground patches keep their bounds for later discoveries.
	# There are no corners or pickable instances to build in one.
	if below != null and data.ground.count(data.ground_names.find(UNKNOWN)) == data.ground.size():
		root.set_meta("targets", {})
		return root
	var surface := MeshInstance3D.new()
	surface.name = "Ground"
	var grid := Grid.new(data, step_metres)
	grid.openings = openings
	grid.ridges = below == null
	grid.no_rock = no_rock
	var batches := {}
	# Keep only pickable placements, before the renderer takes the instance buffer.
	# The root cell owns the instance, including on chunk seams. Grass and kerbs are decoration.
	var targets := {}
	root.set_meta("targets", targets)
	# The one plant of the meadow in a cell: [the instances, which of them, what was last put there].
	var meadows := {}
	root.set_meta("meadows", meadows)
	surface.mesh = grid.build(region, batches)
	if grid.indices.is_empty():
		surface.free()
		return root
	surface.mesh.surface_set_material(0, below if below != null else _ground_material())
	root.add_child(surface)
	for mesh: Mesh in batches:
		var meadow: Variant = Grid._grass.find_key(mesh)
		# How far grass is drawn goes by the middle of its batch, so other squares would show other grass.
		# Kerbs are too few and too small for more draw calls to pay.
		var decoration: bool = meadow != null or grid.kerbs.has(mesh)
		var far_mesh: ArrayMesh = null if decoration else Plants.far_of(mesh)
		var far_from := Plants.far_from() if far_mesh != null else 0.0
		for transforms: Array in [batches[mesh]] if decoration else _squares(batches[mesh]):
			var batch := MultiMeshInstance3D.new()
			var instances := MultiMesh.new()
			instances.transform_format = MultiMesh.TRANSFORM_3D
			instances.mesh = mesh
			instances.instance_count = transforms.size()
			if meadow != null:
				batch.set_meta("meadow", meadow)
			var far_batch: MultiMeshInstance3D = null
			var far_instances: MultiMesh = null
			if far_mesh != null:
				batch.visibility_range_end = far_from
				far_batch = MultiMeshInstance3D.new()
				far_instances = MultiMesh.new()
				far_instances.transform_format = MultiMesh.TRANSFORM_3D
				far_instances.mesh = far_mesh
				far_instances.instance_count = transforms.size()
				far_batch.visibility_range_begin = far_from
				far_batch.set_meta("far_lod", true)
				# The renderer measures from the middle of a batch's box. From a middle of its own each, both or
				# neither would be drawn where the one gives way to the other.
				var one := mesh.get_aabb().merge(far_mesh.get_aabb())
				var box: AABB = transforms[0] * one
				for pose: Transform3D in transforms:
					box = box.merge(pose * one)
				batch.custom_aabb = box
				far_batch.custom_aabb = box
			for i in transforms.size():
				var pose: Transform3D = transforms[i]
				instances.set_instance_transform(i, pose)
				if far_instances != null:
					far_instances.set_instance_transform(i, pose)
				var world := root.transform * pose
				var cell := Vector2i(floori(world.origin.x), floori(world.origin.z))
				if meadow != null:
					meadows[cell] = [instances, i, pose]
				if not decoration:
					# The mesh drawn and its place; then, to draw it otherwise, the mesh as placed,
					# its slot in the batch, what was last put there and its far LOD batch if any.
					targets.get_or_add(cell, []).append([mesh, world, mesh, batch, i, pose, far_batch])
			batch.multimesh = instances
			root.add_child(batch)
			if far_batch != null:
				far_batch.multimesh = far_instances
				root.add_child(far_batch)
	return root


## The placements of one mesh, parted by the square of BATCH cells they stand in.
static func _squares(transforms: Array) -> Array:
	var squares := {}
	for pose: Transform3D in transforms:
		squares.get_or_add(Vector2i(int(pose.origin.x) / BATCH, int(pose.origin.z) / BATCH), []).append(pose)
	return squares.values()


static func _ground_material() -> ShaderMaterial:
	if not _material:
		_material = ShaderMaterial.new()
		_material.shader = preload("res://explore/v1_look/ground.gdshader")
		paint(_material)
	return _material


## Gives `material` the pictures the ground above is painted with.
static func paint(material: ShaderMaterial) -> void:
	for key: String in TILES:
		material.set_shader_parameter(key, STONY if key == "stone" else TILES[key])


class Grid:
	static var _ridges := {}
	static var _pines := {}
	static var _grass := {}
	var natural: PackedByteArray
	var natural_names: PackedStringArray
	var size: Vector2i
	var origin: Vector2i
	var heights: PackedByteArray
	var ground: PackedByteArray
	var names: PackedStringArray
	var palette := PackedColorArray()
	var unknown: int
	var water: int
	var cartway: int
	var step: float
	var openings := {}
	## Whether rock stands up as ridges.
	var ridges := true
	## World cells where generic rock ridges are suppressed for a known cave outcrop.
	var no_rock := {}
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var blend := PackedVector2Array()
	var indices := PackedInt32Array()
	## By the first of its five vertices, how each cell set apart lies.
	var paved := {}
	## The kerb meshes placed.
	var kerbs := {}

	func _init(data: Dictionary, step_metres: float) -> void:
		size = data.size
		origin = data.origin
		heights = data.heights
		ground = data.ground
		natural = data.natural
		natural_names = data.natural_names
		names = data.ground_names
		# Resolve the chunk's ground codes once, before blending four cells at each corner.
		unknown = names.find(UNKNOWN)
		water = names.find("water")
		cartway = names.find(Paving.CARTWAY)
		for kind in names:
			palette.append(WEIGHTS.get(kind, Color(0, 0, 0, 0)))
		step = step_metres

	func _corner(local: Vector2i, p: Vector2i) -> void:
		var x := p.x
		var z := p.y
		# The corner itself is in bounds. At a clipped edge reuse its height
		# for the missing neighbour of the normal.
		var stride := size.x + 1
		var i := z * stride + x
		var west := heights[i - 1 if x > 0 else i] * step
		var east := heights[i + 1 if x < size.x else i] * step
		var north := heights[i - stride if z > 0 else i] * step
		var south := heights[i + stride if z < size.y else i] * step
		vertices.append(Vector3(local.x, heights[i] * step, local.y))
		normals.append(Vector3(west - east, 2, north - south).normalized())
		var weights := Color(0, 0, 0, 0)
		var wet := 0
		var seen := 0
		var carts := 0
		for dz in 2:
			for dx in 2:
				var offset := clampi(z - dz, 0, size.y - 1) * size.x + clampi(x - dx, 0, size.x - 1)
				var code := ground[offset]
				if code == unknown:
					continue
				seen += 1
				weights += palette[code]
				if code == water:
					wet += 1
				elif code == cartway:
					carts += 1
		# A road runs up to a cart way as to more of itself.
		if weights.r > 0:
			weights += Color(carts, -carts, 0, 0)
		var share := 1.0 / maxi(seen, 1)
		colors.append(weights * share)
		blend.append(Vector2(wet, weights.r) * share)

	## Two parallel paths may touch all four corners of a grass tile. Keep
	## their soil off the shared edge between two such grass tiles. Both
	## owners make the same split, including when loaded in separate chunks.
	func _grass_edge(a: int, d: int, mid: int, neighbor: Vector2i) -> void:
		var p := neighbor.clamp(Vector2i.ZERO, size - Vector2i.ONE)
		if names[ground[p.y * size.x + p.x]] == "grass" and (colors[a].r + colors[a].g + colors[d].r + colors[d].g) > 0.0:
			var edge := vertices.size()
			vertices.append((vertices[a] + vertices[d]) * 0.5)
			normals.append((normals[a] + normals[d]).normalized())
			colors.append(Color(0, 0, 0, 0))
			# Follow the shared corner weights except between parallel verges.
			var road := (colors[a].r + colors[d].r) * 0.5
			blend.append(Vector2(0, minf(road, 0.25)))
			indices.append_array(PackedInt32Array([a, edge, mid, edge, d, mid]))
		else:
			indices.append_array(PackedInt32Array([a, d, mid]))

	## Draws only `left` of the cell with the corners `ring` about `mid`. Each point is what the whole
	## cell is there, so that the same light falls on it and the same picture lies on it.
	func _leave(left: PackedVector2Array, ring: Array[int], mid: int) -> void:
		for at in left:
			var off := at - Vector2(0.5, 0.5)
			var side := (1 if off.x > 0 else 3) if absf(off.x) > absf(off.y) else (0 if off.y < 0 else 2)
			var out := 2.0 * maxf(absf(off.x), absf(off.y))
			var along := 0.5 + off.dot([Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP][side]) / out
			var i := ring[side]
			var j := ring[(side + 1) % 4]
			indices.append(vertices.size())
			vertices.append(vertices[mid].lerp(vertices[i].lerp(vertices[j], along), out))
			normals.append(normals[mid].lerp(normals[i].lerp(normals[j], along), out).normalized())
			colors.append(colors[mid].lerp(colors[i].lerp(colors[j], along), out))
			blend.append(blend[mid].lerp(blend[i].lerp(blend[j], along), out))

	## Centre lies on the NW-SE diagonal. The fan preserves both original
	## planes while keeping a one-cell-wide path visible at its centre.
	func build(region: Rect2i, batches: Dictionary) -> ArrayMesh:
		var offset := region.position - origin
		var stride := region.size.x + 1
		for z in region.size.y + 1:
			for x in stride:
				_corner(Vector2i(x, z), offset + Vector2i(x, z))
		for z in region.size.y:
			for x in region.size.x:
				var p := offset + Vector2i(x, z)
				var code := ground[p.y * size.x + p.x]
				var left: Variant = openings.get(p + origin)
				if code == unknown or left != null and left.is_empty():
					continue
				var kind := names[code]
				var a := z * stride + x
				var d := a + stride + 1
				var lies := _lies(p)
				if not lies.is_empty() and left == null:
					_set_apart(batches, p, lies, [a, a + 1, d - 1, d])
					_place(batches, p, kind, (vertices[a] + vertices[d]) * 0.5, normals[a])
					continue
				var mid := vertices.size()
				var centre := (vertices[a] + vertices[d]) * 0.5
				vertices.append(centre)
				normals.append((normals[a] + normals[d]).normalized())
				colors.append(palette[code])
				var paths := colors[a] + colors[a + 1] + colors[d] + colors[d - 1]
				# Averaging the four corners filters the 3x3 road mask with
				# [1,2,1] in both directions. Retain the centre to separate
				# parallel roads and keep the core of every paved cell.
				var road := colors[mid].r
				if kind == "road":
					road = maxf(0.58, paths.r * 0.25)
				elif kind == "grass":
					road = minf(0.28, paths.r * 0.25)
				blend.append(Vector2(1 if code == water else 0, road))
				if left != null:
					_leave(left, [a, a + 1, d, d - 1], mid)
					continue
				if kind == "grass" and paths.r + paths.g > 0:
					_grass_edge(a, a + 1, mid, p + Vector2i.UP)
					_grass_edge(a + 1, d, mid, p + Vector2i.RIGHT)
					_grass_edge(d, d - 1, mid, p + Vector2i.DOWN)
					_grass_edge(d - 1, a, mid, p + Vector2i.LEFT)
				else:
					indices.append_array(PackedInt32Array([a, a + 1, mid, a + 1, d, mid,
							d, d - 1, mid, d - 1, a, mid]))
				_place(batches, p, kind, centre, normals[mid])
		var result := ArrayMesh.new()
		if indices.is_empty():
			return result
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = blend
		arrays[Mesh.ARRAY_INDEX] = indices
		if not paved.is_empty():
			var lies := PackedByteArray()
			lies.resize(vertices.size() * 4)
			for first: int in paved:
				for i in 20:
					lies[first * 4 + i] = paved[first][i % 4]
				# Which corner of the cell a vertex is, and 4 for its middle.
				for i in 5:
					lies[(first + i) * 4 + 3] |= i << 1
			arrays[Mesh.ARRAY_CUSTOM0] = lies
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result

	func _name_at(p: Vector2i) -> String:
		return names[ground[p.y * size.x + p.x]] if Rect2i(Vector2i.ZERO, size).has_point(p) else ""

	## How a cell lies that may not blend into the next one, or nothing.
	func _lies(p: Vector2i) -> PackedByteArray:
		var kind := _name_at(p)
		if kind == Paving.CARTWAY or kind == Paving.FOOTWAY:
			return Paving.lie(func(by: Vector2i) -> String: return _name_at(p + by))
		# Above ground `stone` is no laid floor.
		return PackedByteArray() if ridges else Paving.floor_edge(func(by: Vector2i) -> String: return _name_at(p + by))

	## Gives a cell vertices of its own, which all tell how it lies. `around` holds the shared
	## ones: north-west, north-east, south-west and south-east.
	func _set_apart(batches: Dictionary, p: Vector2i, lies: PackedByteArray, around: Array[int]) -> void:
		var first := vertices.size()
		var own := palette[ground[p.y * size.x + p.x]]
		for i: int in around:
			vertices.append(vertices[i])
			normals.append(normals[i])
			colors.append(colors[i])
			blend.append(blend[i])
		vertices.append((vertices[around[0]] + vertices[around[3]]) * 0.5)
		normals.append((normals[around[0]] + normals[around[3]]).normalized())
		colors.append(own)
		blend.append(Vector2(0, own.r))
		for side: Array in [[0, 1], [1, 3], [3, 2], [2, 0]]:
			indices.append_array(PackedInt32Array([first + side[0], first + side[1], first + 4]))
		paved[first] = lies
		if lies[0] != Paving.FEET:
			return
		var high := PackedFloat32Array(around.map(func(i: int) -> float: return vertices[i].y))
		for i in 4:
			if lies[2] & 1 << i:
				var mesh := Paving.kerb(hash(p + origin) & 0x7fffffff)
				kerbs[mesh] = true
				var corner := Vector2(vertices[around[0]].x, vertices[around[0]].z)
				batches.get_or_add(mesh, []).append(Paving.kerb_place(i, corner, high))

	static func ridge(variant: int) -> ArrayMesh:
		if not _ridges.has(variant):
			_ridges[variant] = Upland.ridge(variant)
		return _ridges[variant]

	static func pine(species: int) -> ArrayMesh:
		if not _pines.has(species):
			_pines[species] = Vegetation.pine(species)
		return _pines[species]

	## Only the root cell owns the instance. Never use chunk-local coordinates
	## or the draw order for variant selection.
	func _place(batches: Dictionary, p: Vector2i, kind: String, centre: Vector3, normal: Vector3) -> void:
		var roll := hash(p + origin) & 0x7fffffff
		var basis := Basis(Vector3.UP, (roll >> 4) % 4 * PI / 2)
		var variant := roll % 3
		if kind == "rock" and ridges and not no_rock.has(p + origin):
			batches.get_or_add(ridge(variant), []).append(Transform3D(basis, centre))
		if natural_names[natural[p.y * size.x + p.x]] == "tree":
			var species := (roll >> 5) % 4
			var turn := Basis(Vector3.UP, (roll % 157) * 0.04)
			batches.get_or_add(pine(species), []).append(Transform3D(turn, centre))
		elif kind == "grass" and normal.y > 0.96 and (roll >> 8) % 5 < 2:
			if variant == 2 and (roll >> 15) % 3 != 0:
				variant = roll % 2
			if not _grass.has(variant):
				_grass[variant] = Vegetation.meadow(variant)
			var slope := Basis(Quaternion(Vector3.UP, normal))
			batches.get_or_add(_grass[variant], []).append(Transform3D(slope * basis, centre))
