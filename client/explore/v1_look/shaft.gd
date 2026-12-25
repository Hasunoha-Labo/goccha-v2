extends RefCounted
## v2's own: the shaft one climbs out of at the back of a crypt. It was dug to raise the water
## that broke in below, so a windlass still stands over it. Boards cover the half one steps out
## on; a ladder stands in the other. Lengths in voxels, 32 to the cell.

const Blocks := preload("res://explore/v1_look/blocks.gd")
const Buildings := preload("res://explore/v1_look/buildings.gd")
## The frame sits this far over the lowest corner, clear of the ground beside it.
const LIFT := 0.4
const KERB := 3.0
## Where the hole ends and the boards begin, and how deep it is drawn: only the dark lies below.
const BOARDS := 14.0
const DEEP := 44.0
const STONE: Array[Color] = [Color("8b8478"), Color("7a7469"), Color("958e81"), Color("6d685f")]
const PLANK := Color("8a6f4c")
const ROPE := Color("b7a27a")
const DARK := Color("0b0a0d")
## What the pointer meets, as [from, to]: the frame, the windlass and the head of the ladder.
const PARTS: Array[Array] = [
	[Vector3(0, 0, 0), Vector3(32, 2, 32)],
	[Vector3(0, 2, 6), Vector3(3, 38, 10)],
	[Vector3(29, 2, 6), Vector3(32, 38, 10)],
	[Vector3(3, 29, 5), Vector3(29, 35, 11)],
	[Vector3(10, 2, 2), Vector3(22, 22, 5)],
]


static func build(b: Blocks) -> void:
	for i in 4:
		# Two stones a side, laid about the hole.
		var from := i * 8.0
		for side in [0.0, 32.0 - KERB]:
			b.voxel(Vector3(from, -6, side), Vector3(from + 7.8, 2.0 + i % 2 * 0.4, side + KERB), STONE[(i + int(side)) % 4])
			b.voxel(Vector3(side, -6, from), Vector3(side + KERB, 1.8 + i % 2 * 0.4, from + 7.8), STONE[(i + 1 + int(side)) % 4])
	_hole(b)
	for i in 5:
		var z := BOARDS + i * 3.1
		b.voxel(Vector3(KERB, -1, z), Vector3(32 - KERB, LIFT + 0.3 * (i % 2), z + 2.8), PLANK.darkened(0.08 * (i * 3 % 4)))
	b.voxel(Vector3(KERB, -4, BOARDS), Vector3(32 - KERB, -1, BOARDS + 2), Buildings.OAK)
	_ladder(b)
	_windlass(b)


## The sides of the hole, losing the light downwards.
static func _hole(b: Blocks) -> void:
	var last := 8
	for i in last:
		var low := -DEEP * (i + 1) / last
		var high := -DEEP * i / last
		var colour := STONE[i % 4].lerp(DARK, minf(0.25 + i * 0.16, 1.0))
		b.voxel(Vector3(0, low, 0), Vector3(KERB, high, 32), colour)
		b.voxel(Vector3(32 - KERB, low, 0), Vector3(32, high, 32), colour)
		b.voxel(Vector3(KERB, low, 0), Vector3(32 - KERB, high, KERB - 1), colour)
		b.voxel(Vector3(KERB, low, BOARDS + 1), Vector3(32 - KERB, high, BOARDS + 3), colour)
	b.voxel(Vector3(0, -DEEP - 1, 0), Vector3(32, -DEEP, 32), DARK)


static func _ladder(b: Blocks) -> void:
	for x in [10.0, 20.0]:
		b.voxel(Vector3(x, -DEEP, 3), Vector3(x + 2, 22, 5), PLANK)
	for i in 10:
		var y := -DEEP + 5 + i * 6.5
		b.voxel(Vector3(12, y, 3.3), Vector3(20, y + 1.5, 4.7), ROPE.darkened(clampf(-y / DEEP, 0, 0.8)))


static func _windlass(b: Blocks) -> void:
	for x in [0.0, 29.0]:
		b.voxel(Vector3(x, 2, 6), Vector3(x + 3, 38, 10), Buildings.OAK)
		b.voxel(Vector3(x + 0.5, 2, 10), Vector3(x + 2.5, 14, 13), Buildings.OAK.darkened(0.15))
	b.voxel(Vector3(3, 30.5, 6.5), Vector3(29, 33.5, 9.5), PLANK.darkened(0.2))
	b.voxel(Vector3(9, 29, 5), Vector3(17, 35, 11), ROPE)
	for i in 3:
		b.voxel(Vector3(9.5 + i * 2.6, 28.8, 4.8), Vector3(10.6 + i * 2.6, 35.2, 11.2), ROPE.darkened(0.25))
	b.voxel(Vector3(16, -DEEP, 10), Vector3(17, 30, 11), ROPE.darkened(0.1))
	# The crank, down as it was left.
	b.voxel(Vector3(28.5, 22, 10), Vector3(30.5, 33, 11.5), Buildings.OAK.darkened(0.2))
	b.voxel(Vector3(24, 21, 10), Vector3(30.5, 23, 11.5), PLANK)


static func boxes() -> Array[AABB]:
	var all: Array[AABB] = []
	for part in PARTS:
		all.append(AABB(part[0], part[1] - part[0]))
	return all
