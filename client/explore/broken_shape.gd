extends RefCounted
## What is left of a piece that broke (#120, owner: 「もっとはっきり壊す」): one rule over the piece's own
## proportions, so that every kind of gear breaks and every view of it shows the same break. A long
## piece snaps across; a broad one loses the plates of BITES. Whole cells go, never triangles, so that
## whatever is left is closed.

const ItemLook := preload("res://explore/item_look.gd")
## A piece this many times as long as it is wide or deep is long, held at its low end.
const LONG := 2.0
## How much of a long piece is left, and how many voxels more stand in each half-voxel column.
const LEFT := 0.42
const STUBS: Array[float] = [0.0, 2.0, 0.5, 3.0, 1.0, 1.5, 0.0, 2.5]
## A broad piece from the front, stretched over it: "#" is gone, front to back.
const BITES: Array[String] = [
	"####............",
	"#####...........",
	"#####...........",
	"####..........##",
	"##..........####",
	"......##...#####",
	"..#..####.######",
	".###############",
	"################",
]
## A ray goes a little off a cell's middle, where two triangles of a face meet.
const ASIDE := Vector2(0.003, 0.0017)


## Whether what stands at `at` breaks off, of a piece that fills `box`: x across it, y up, z to the
## front, in voxels.
static func lost(at: Vector3, box: AABB) -> bool:
	var share := (at - box.position) / box.size
	if box.size.y >= LONG * maxf(box.size.x, box.size.z):
		var column := posmod(floori(at.x * 2.0) + 3 * floori(at.z * 2.0), STUBS.size())
		return at.y > box.position.y + box.size.y * LEFT + STUBS[column]
	var row := clampi(floori((1.0 - share.y) * BITES.size()), 0, BITES.size() - 1)
	return BITES[row][clampi(floori(share.x * BITES[row].length()), 0, BITES[row].length() - 1)] == "#"


## `whole`, a model made of cells this many metres wide (ItemLook.cell()), without what breaks off,
## about the same origin.
static func cut(whole: Mesh, wide: float) -> ArrayMesh:
	var paints := {}
	for surface in whole.get_surface_count():
		paints[surface] = whole.surface_get_material(surface)
	return ItemLook.voxels(left(whole, wide), Vector3.ZERO, wide, paints)


## The cells() of `whole` that do not break off.
static func left(whole: Mesh, wide: float) -> Dictionary:
	var bounds := whole.get_aabb()
	var box := AABB(bounds.position / ItemLook.PITCH, bounds.size / ItemLook.PITCH)
	var kept := cells(whole, wide)
	for cell: Vector3i in kept.keys():
		if lost((Vector3(cell) + Vector3.ONE * 0.5) * wide / ItemLook.PITCH, box):
			kept.erase(cell)
	return kept


## The cells `model` fills, each with the surface nearest to it: between where a ray along each line of
## cells enters the model and where it leaves.
static func cells(model: Mesh, wide: float) -> Dictionary:
	var filled := {}
	var depths := {}
	for axis in 3:
		var lines := _crossings(model, axis, wide)
		for line: Vector2i in lines:
			var crossed: Array = lines[line]
			crossed.sort()
			var inside := 0
			for i in crossed.size() - 1:
				inside += crossed[i][1]
				if inside == 0:
					continue
				var from := roundi(crossed[i][0])
				var to := roundi(crossed[i + 1][0])
				for depth in range(from, to):
					var cell := Vector3i.ZERO
					cell[axis] = depth
					cell[(axis + 1) % 3] = line.x
					cell[(axis + 2) % 3] = line.y
					var near := depth - from <= to - 1 - depth
					var away := depth - from if near else to - 1 - depth
					if away < depths.get(cell, 1 << 30):
						depths[cell] = away
						filled[cell] = crossed[i if near else i + 1][2]
	return filled


## Where the lines of cells along `axis` cross the triangles: line -> [[depth, 1 into the model or -1
## out of it, surface]].
static func _crossings(model: Mesh, axis: int, wide: float) -> Dictionary:
	var lines := {}
	for surface in model.get_surface_count():
		var arrays := model.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in range(0, order.size(), 3):
			var a := points[order[i]] / wide
			var b := points[order[i + 1]] / wide
			var c := points[order[i + 2]] / wide
			var flat: Array[Vector2] = []
			for point: Vector3 in [a, b, c]:
				flat.append(Vector2(point[(axis + 1) % 3], point[(axis + 2) % 3]))
			var area := (flat[1] - flat[0]).cross(flat[2] - flat[0])
			if absf(area) < 0.0001:
				continue
			var low := flat[0].min(flat[1]).min(flat[2]).floor()
			var high := flat[0].max(flat[1]).max(flat[2]).ceil()
			for u in range(int(low.x), int(high.x)):
				for v in range(int(low.y), int(high.y)):
					var at := Vector2(u, v) + Vector2(0.5, 0.5) + ASIDE - flat[0]
					var toward_b := at.cross(flat[2] - flat[0]) / area
					var toward_c := (flat[1] - flat[0]).cross(at) / area
					if toward_b < 0.0 or toward_c < 0.0 or toward_b + toward_c > 1.0:
						continue
					var depth := a[axis] + toward_b * (b[axis] - a[axis]) + toward_c * (c[axis] - a[axis])
					# Godot's front faces are clockwise.
					lines.get_or_add(Vector2i(u, v), []).append([depth, 1 if area > 0.0 else -1, surface])
	return lines
