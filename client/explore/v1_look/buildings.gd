extends RefCounted
## Adapted from v1 ba6af630 src/view/building_exterior.gd. One 32-voxel
## facade bay per observation: the gable and ridge continue along X without
## assuming whether an adjacent bay exists. Neither side projects past the lot.
const Blocks := preload("res://explore/v1_look/blocks.gd")
const OAK := Color("634027")
const HONEY := Color("bd8656")
const BONE := Color("edd5a4")
const TILE := Color("aa4c36")
const DARK := Color("3e4959")


static func house(b: Blocks, variant: int) -> void:
	b.voxel(Vector3(1, 0, 3), Vector3(31, 51, 29), BONE.darkened(0.08))
	b.voxel(Vector3(0, 0, 2), Vector3(32, 6, 30), Color("71645a"))
	for x in [0, 28]:
		for z in [2, 26]:
			b.voxel(Vector3(x, 5, z), Vector3(x + 4, 52, z + 4), OAK)
	for y in [6, 39, 48]:
		b.voxel(Vector3(0, y, 2), Vector3(32, y + 3, 30), OAK)
	for z in [1, 28]:
		if variant == 1 and z > 1:
			_shutters(b)
		else:
			_window(b, z)
	for x in [0, 29]:
		b.voxel(Vector3(x, 7, 14), Vector3(x + 3, 54, 18), OAK)
	roof(b, variant)


## The renderer and the pointer use the same silhouette, including the gaps above the eaves.
static func roof(b: Blocks, variant: int) -> void:
	# Stepped tile courses, staggered joints, cap and chimney.
	b.voxel(Vector3(0, 51, 0), Vector3(32, 54, 32), OAK.darkened(0.12))
	for course in 5:
		var inset := course * 3
		var y := 54 + 3 * course
		var tone := TILE.lightened(0.028 * course)
		b.voxel(Vector3(0, y, inset), Vector3(32, y + 3, 32 - inset), tone)
		for x in range(4 + 8 * (course % 2), 31, 16):
			for z in [inset, 29 - inset]:
				b.voxel(Vector3(x, y + 1, z), Vector3(x + 1, y + 3.3, z + 3), tone.darkened(0.18))
	b.voxel(Vector3(0, 69, 13), Vector3(32, 71, 19), TILE.darkened(0.19))
	if variant == 3:
		b.voxel(Vector3(9, 55, 6), Vector3(19, 76, 14), DARK)
		b.voxel(Vector3(7, 76, 4), Vector3(21, 80, 16), Color("b38562"))
		b.voxel(Vector3(10, 80, 7), Vector3(18, 81, 13), Color("392e28"))


static func _shutters(b: Blocks) -> void:
	b.voxel(Vector3(5, 2, 28), Vector3(27, 37, 30), OAK)
	for i in 5:
		var x := 7 + i * 3.6
		b.voxel(Vector3(x, 3, 30), Vector3(x + 3.35, 34, 31), HONEY.darkened(0.08 * (i % 2)))
	for y in [7, 28]:
		b.voxel(Vector3(7, y, 31), Vector3(25, y + 2, 32), OAK)
	b.voxel(Vector3(19, 16, 31), Vector3(22, 19, 32), Color("e8b743"))
	b.voxel(Vector3(2, 36, 28), Vector3(30, 39, 32), TILE.darkened(0.15))


static func _window(b: Blocks, z: int) -> void:
	var front := 30.7 if z > 1 else 0.3
	b.voxel(Vector3(6, 16, z), Vector3(26, 36, z + 3), OAK)
	for x in [8, 17]:
		b.voxel(Vector3(x, 19, front), Vector3(x + 7, 33, front + 1), DARK)
		b.voxel(Vector3(x + 1, 27, front - 0.1), Vector3(x + 6, 32, front + 1.1), Color("9cb1ac"))
	b.voxel(Vector3(5, 15, front), Vector3(27, 18, front + 1), HONEY)


static func fence(b: Blocks, variant: int) -> void:
	var top := 26 + variant
	b.voxel(Vector3(13, 0, 13), Vector3(19, top, 19), OAK)
	b.voxel(Vector3(12, top, 12), Vector3(20, top + 2, 20), HONEY)
	b.voxel(Vector3(14, top + 2, 14), Vector3(18, top + 3, 18), Color("d4a476"))
	for y in [8, 19]:
		b.voxel(Vector3(0, y, 15), Vector3(32, y + 4, 18), Color("976141"))
		b.voxel(Vector3(15, y, 0), Vector3(18, y + 4, 32), Color("996047"))
		b.voxel(Vector3(12, y, 12), Vector3(20, y + 2, 20), Color("58473b"))
