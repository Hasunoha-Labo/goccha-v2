extends RefCounted
## Adapted from v1 ba6af630 src/view/building_exterior.gd (_bell). The entrance's flight is
## v1 assets/models/stairs_down.glb as v1 src/view/zone_terrain_chunk_3d.gd placed it.
const Shaft := preload("res://explore/v1_look/shaft.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const Buildings := preload("res://explore/v1_look/buildings.gd")
const StairView := preload("res://explore/stair_view.gd")
const STONE := [Color("817468"), Color("968674"), Color("746d67"), Color("a19481")]
const GOLD := Color("e8b743")


static func tower(b: Blocks) -> void:
	b.voxel(Vector3(0, 0, 0), Vector3(32, 12, 32), STONE[2])
	b.voxel(Vector3(2, 12, 2), Vector3(30, 227, 30), Buildings.BONE)
	for x in [1, 26]:
		for z in [1, 26]:
			b.voxel(Vector3(x, 10, z), Vector3(x + 5, 230, z + 5), Buildings.OAK)
	for level in 4:
		var y := 16 + 52 * level
		b.voxel(Vector3(1, y, 1), Vector3(31, y + 4, 31), Buildings.OAK)
		b.voxel(Vector3(12, y + 16, 1), Vector3(20, y + 36, 31), Buildings.DARK)
		b.voxel(Vector3(1, y + 16, 12), Vector3(31, y + 36, 20), Buildings.DARK)
		for edge in [y + 13, y + 36]:
			b.voxel(Vector3(9, edge, 0), Vector3(23, edge + 3, 32), Buildings.HONEY)
			b.voxel(Vector3(0, edge, 9), Vector3(32, edge + 3, 23), Buildings.HONEY)
		b.voxel(Vector3(15, y + 16, 0), Vector3(17, y + 36, 32), Buildings.OAK)
		b.voxel(Vector3(0, y + 16, 15), Vector3(32, y + 36, 17), Buildings.OAK)
	b.voxel(Vector3(0, 224, 0), Vector3(32, 230, 32), Buildings.OAK)
	for x in [2, 26]:
		for z in [2, 26]:
			b.voxel(Vector3(x, 230, z), Vector3(x + 4, 258, z + 4), Buildings.OAK)
	b.voxel(Vector3(7, 233, 7), Vector3(25, 237, 25), GOLD)
	b.box(Vector3(0.3, 7.4, 0.3), Vector3(0.7, 8, 0.7), GOLD, true)
	for i in 5:
		var w := i * 3
		b.voxel(Vector3(w, 256 + 4*i, w), Vector3(32-w, 260 + 4*i, 32-w), Color("397579").darkened(0.04*i))
	b.voxel(Vector3(14, 276, 14), Vector3(18, 284, 18), GOLD)


## The flight is v1's own stairs_down at full depth, its floor frame flat on the lowest
## corner. LandView opens the ground of a perceived entrance cell, so the pit shows only once
## the entrance is known; walls run from the frame up to the ground on every edge of a
## sloping cell.
static func entrance(b: Blocks, heights: Vector4i, step: float) -> void:
	_stairs(b)
	_edges(b, heights, step)
	# The piers and their plinths stand on the frame, clear of the pit's mouth.
	for x in [0, 29]:
		for row in 7:
			var y := row * 8
			b.voxel(Vector3(x, y, 1), Vector3(x + PIER, y + 7.8, 8), STONE[row % 4])
		for y in [0, 51]:
			b.voxel(Vector3(x, y, 0), Vector3(x + PIER, y + 5, 9), STONE[1])
	for i in 3:
		var w := 7 + 3 * i
		var y := 56 + 4 * i
		b.voxel(Vector3(0, y, 1), Vector3(w, y + 4, 8), STONE[i])
		b.voxel(Vector3(32-w, y, 1), Vector3(32, y + 4, 8), STONE[i])
	b.voxel(Vector3(12, 61, 0), Vector3(20, 70, 9), STONE[3])
	b.voxel(Vector3(14, 63, 9), Vector3(18, 67, 10), Color("397579"))


## The shaft (shaft.gd) in a cell whose ground is open, with walls up to the ground about it.
static func shaft(b: Blocks, heights: Vector4i, step: float) -> void:
	Shaft.build(b)
	_edges(b, heights, step)


## The mouth of a small cave (cave_mouth.gd), closed to the ground on every slope.
static func cave_mouth(b: Blocks, variant: int, ground: String, heights: Vector4i, step: float) -> void:
	CaveMouth.build(b, variant, CaveMouth.GROUND.get(ground, CaveMouth.EARTH), heights, step)


## Depth of v1's pit floor under its frame.
const PIT := -0.68
## Voxels across a pier: v1's pit opens 3 voxels (0.095 m) inside the cell's edge.
const PIER := 3
## The frame sits this far over the lowest corner, clear of the ground beside it.
const LIFT := 0.012


## v1's model turned as StairView turns it, faces in v1's colours. The deeper a face, the
## less daylight reaches it.
static func _stairs(b: Blocks) -> void:
	var mesh := StairView.source("down")
	var turn := Basis(Vector3.UP, StairView.YAW.down)
	for surface in mesh.get_surface_count():
		var colour := StairView.flat_colour(StairView.face_name(mesh, surface))
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in range(0, indices.size(), 3):
			var corners: Array[Vector3] = []
			var depth := 0.0
			for k in 3:
				var p := vertices[indices[i + k]]
				depth += clampf(-p.y, 0.0, -PIT) / 3.0
				corners.append(turn * p + Vector3(0.5, LIFT, 0.5))
			b.tri(corners[0], corners[1], corners[2], colour.darkened(depth * 0.3))


## Where the ground beside the cell stands over the frame, a wall closes the gap.
static func _edges(b: Blocks, heights: Vector4i, step: float) -> void:
	var low := mini(mini(heights.x, heights.y), mini(heights.z, heights.w))
	# Corners clockwise from the north-west, with their heights over the frame.
	var at := [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)]
	var up := [heights.x - low, heights.y - low, heights.w - low, heights.z - low]
	var colour := StairView.flat_colour("stone_dark")
	for i in 4:
		var a: Vector3 = at[i]
		var d: Vector3 = at[(i + 1) % 4]
		var ha: float = up[i] * step
		var hd: float = up[(i + 1) % 4] * step
		if ha <= 0.0 and hd <= 0.0:
			continue
		# Seen from inside the cell.
		b.tri(a + Vector3.UP * LIFT, d + Vector3.UP * maxf(hd, LIFT), d + Vector3.UP * LIFT, colour)
		b.tri(a + Vector3.UP * LIFT, a + Vector3.UP * maxf(ha, LIFT), d + Vector3.UP * maxf(hd, LIFT), colour)
