extends RefCounted
## v1 ba6af630 src/view/{zone_terrain_chunk_3d,ground_mesh_3d,zone_landscape_3d}.gd.
## Data is terrain v0 for bounds.grow(1), clipped to the region by the bridge.
## The one-cell halo supplies corner blends and normals only. No skirts or
## instances are emitted for it. Parent the returned node at world origin.
## Land the observer never saw is the ground UNKNOWN: nothing is drawn there, and
## the land beside it looks the same whatever it is.

const Picking := preload("res://explore/v1_look/picking.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const Features := preload("res://explore/v1_look/features.gd")
const Upland := preload("res://explore/v1_look/upland.gd")
const Trees := preload("res://explore/see_through/trees.gd")
const TILES := {
	"grass": preload("res://assets/v1/terrain/tile_grass.png"),
	"road": preload("res://assets/v1/terrain/tile_road.png"),
	"dirt": preload("res://assets/v1/terrain/tile_earth_bed.png"),
	"stone": preload("res://assets/v1/terrain/tile_stone_floor.png"),
	"rock": preload("res://assets/v1/terrain/tile_bedrock.png"),
}
const WEIGHTS := {
	"road": Color(1, 0, 0, 0), "dirt": Color(0, 1, 0, 0),
	"rock": Color(0, 0, 1, 0), "stone": Color(0, 0, 0, 1),
}
const UNKNOWN := "unknown"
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


## Apply the caller's memory material to each geometry, leaving the shared
## opaque materials intact. Pass null to return the chunk to full visibility.
static func set_chunk_overlay(root: Node3D, overlay: Material) -> void:
	for child in root.get_children():
		if child is GeometryInstance3D:
			child.material_overlay = overlay


## `openings` holds world cells whose ground is not drawn: perceived stair mouths, which
## draw their own pit and walls. `below` is what the ground is painted with below ground, where
## the walls are not the kit's.
static func chunk(data: Dictionary, bounds: Rect2i, step_metres := 0.3, openings := {}, below: Material = null) -> Node3D:
	var root := Node3D.new()
	var region := Rect2i() if data.is_empty() else bounds.intersection(Rect2i(data.origin, data.size))
	root.set_meta("bounds", region)
	if not region.has_area():
		return root
	root.position = Vector3(region.position.x, 0, region.position.y)
	var surface := MeshInstance3D.new()
	surface.name = "Ground"
	var grid := Grid.new(data, step_metres)
	grid.openings = openings
	grid.ridges = below == null
	var batches := {}
	# Keep only pickable placements, before the renderer takes the instance buffer.
	# The root cell owns the instance, including on chunk seams. Grass is decoration.
	var targets := {}
	root.set_meta("targets", targets)
	surface.mesh = grid.build(region, batches)
	if grid.indices.is_empty():
		surface.free()
		return root
	surface.mesh.surface_set_material(0, below if below != null else _ground_material())
	root.add_child(surface)
	for mesh: Mesh in batches:
		var transforms: Array = batches[mesh]
		var batch := MultiMeshInstance3D.new()
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = mesh
		instances.instance_count = transforms.size()
		var pickable := not Grid._grass.values().has(mesh)
		for i in transforms.size():
			var pose: Transform3D = transforms[i]
			instances.set_instance_transform(i, pose)
			if pickable:
				var world := root.transform * pose
				var cell := Vector2i(floori(world.origin.x), floori(world.origin.z))
				# The mesh drawn and its place; then, to draw rock low, the mesh as placed and
				# its slot in the batch.
				targets.get_or_add(cell, []).append([mesh, world, mesh, batch, i])
		batch.multimesh = instances
		root.add_child(batch)
	return root


## The low form of a rock's mesh, or null for anything else.
static func low(mesh: Mesh) -> ArrayMesh:
	return Grid._low_ridges.get(mesh)


## How a tree is drawn see-through, by its mesh, or nothing for anything else: the mesh of its
## `foot`, which stays solid, and of the `rest`; how far it reaches from where it is planted, to
## the side and up [m]; and the materials of the rest, as see_through/trees.gd makes them.
static func thin(mesh: Mesh) -> Dictionary:
	return Grid._thin.get(mesh, {})


## How far the widest tree so far reaches to the side [m].
static func widest() -> float:
	return Grid._widest


static func _ground_material() -> ShaderMaterial:
	if not _material:
		_material = ShaderMaterial.new()
		_material.shader = preload("res://explore/v1_look/ground.gdshader")
		for key: String in TILES:
			_material.set_shader_parameter(key, TILES[key])
	return _material


class Grid:
	static var _ridges := {}
	## Each ridge's low form, by its mesh.
	static var _low_ridges := {}
	static var _pines := {}
	## Each tree's see-through form, by its mesh.
	static var _thin := {}
	static var _widest := 0.0
	static var _grass := {}
	var natural: PackedByteArray
	var natural_names: PackedStringArray
	var size: Vector2i
	var origin: Vector2i
	var heights: PackedByteArray
	var ground: PackedByteArray
	var names: PackedStringArray
	var step: float
	var openings := {}
	## Whether rock stands up as ridges.
	var ridges := true
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var blend := PackedVector2Array()
	var indices := PackedInt32Array()

	func _init(data: Dictionary, step_metres: float) -> void:
		size = data.size
		origin = data.origin
		heights = data.heights
		ground = data.ground
		natural = data.natural
		natural_names = data.natural_names
		names = data.ground_names
		step = step_metres

	func _height(x: int, z: int) -> float:
		return heights[clampi(z, 0, size.y) * (size.x + 1) + clampi(x, 0, size.x)] * step

	func _corner(local: Vector2i, p: Vector2i) -> void:
		var x := p.x
		var z := p.y
		vertices.append(Vector3(local.x, _height(x, z), local.y))
		normals.append(Vector3(_height(x - 1, z) - _height(x + 1, z), 2,
				_height(x, z - 1) - _height(x, z + 1)).normalized())
		var weights := Color(0, 0, 0, 0)
		var wet := 0
		var seen := 0
		for dz in 2:
			for dx in 2:
				var offset := clampi(z - dz, 0, size.y - 1) * size.x + clampi(x - dx, 0, size.x - 1)
				var kind := names[ground[offset]]
				if kind == UNKNOWN:
					continue
				seen += 1
				weights += WEIGHTS.get(kind, Color(0, 0, 0, 0))
				if kind == "water":
					wet += 1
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
				var kind := names[ground[p.y * size.x + p.x]]
				if kind == UNKNOWN or openings.has(p + origin):
					continue
				var a := z * stride + x
				var d := a + stride + 1
				var mid := vertices.size()
				var centre := (vertices[a] + vertices[d]) * 0.5
				vertices.append(centre)
				normals.append((normals[a] + normals[d]).normalized())
				colors.append(WEIGHTS.get(kind, Color(0, 0, 0, 0)))
				var paths := colors[a] + colors[a + 1] + colors[d] + colors[d - 1]
				# Averaging the four corners filters the 3x3 road mask with
				# [1,2,1] in both directions. Retain the centre to separate
				# parallel roads and keep the core of every paved cell.
				var road := colors[mid].r
				if kind == "road":
					road = maxf(0.58, paths.r * 0.25)
				elif kind == "grass":
					road = minf(0.28, paths.r * 0.25)
				blend.append(Vector2(1 if kind == "water" else 0, road))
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
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result

	## Only the root cell owns the instance. Never use chunk-local coordinates
	## or the draw order for variant selection.
	func _place(batches: Dictionary, p: Vector2i, kind: String, centre: Vector3, normal: Vector3) -> void:
		var roll := hash(p + origin) & 0x7fffffff
		var basis := Basis(Vector3.UP, (roll >> 4) % 4 * PI / 2)
		var variant := roll % 3
		if kind == "rock" and ridges:
			if not _ridges.has(variant):
				_ridges[variant] = Upland.ridge(variant)
				_low_ridges[_ridges[variant]] = Upland.ridge(variant, true)
			batches.get_or_add(_ridges[variant], []).append(Transform3D(basis, centre))
		if natural_names[natural[p.y * size.x + p.x]] == "tree":
			var species := (roll >> 5) % 4
			if not _pines.has(species):
				_pines[species] = Vegetation.pine(species)
				_grow(_pines[species], Vegetation.pine(species, -INF, Vegetation.FOOT), Vegetation.pine(species, Vegetation.FOOT))
			var turn := Basis(Vector3.UP, (roll % 157) * 0.04)
			batches.get_or_add(_pines[species], []).append(Transform3D(turn, centre))
		elif kind == "grass" and normal.y > 0.96 and (roll >> 8) % 5 < 2:
			if variant == 2 and (roll >> 15) % 3 != 0:
				variant = roll % 2
			if not _grass.has(variant):
				_grass[variant] = Vegetation.meadow(variant)
			var slope := Basis(Quaternion(Vector3.UP, normal))
			batches.get_or_add(_grass[variant], []).append(Transform3D(slope * basis, centre))

	static func _grow(whole: Mesh, foot: Mesh, rest: Mesh) -> void:
		var box := whole.get_aabb()
		var reach := maxf(maxf(-box.position.x, box.end.x), maxf(-box.position.z, box.end.z))
		_widest = maxf(_widest, reach)
		_thin[whole] = {"foot": foot, "rest": rest, "reach": reach, "height": box.end.y}.merged(Trees.materials(
				preload("res://explore/see_through/tree_claim.gdshader"), preload("res://explore/see_through/tree_faces.gdshader"),
				preload("res://explore/see_through/tree_open.gdshader")))
