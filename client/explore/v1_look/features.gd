extends RefCounted
## v1 ba6af630 src/view/upland_details_3d.gd, scree and boulder tones.
const Landmarks := preload("res://explore/v1_look/landmarks.gd")
const Buildings := preload("res://explore/v1_look/buildings.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const Upland := preload("res://explore/v1_look/upland.gd")


static func build(entry: Dictionary, variant: int, step: float) -> ArrayMesh:
	var c: Vector4i = entry.corners
	var base := minf(mini(c.x, c.y), mini(c.z, c.w)) * step
	var b := Blocks.new()
	b.base = base
	match entry.feature:
		"house":
			Buildings.house(b, variant)
		"fence":
			Buildings.fence(b, variant)
		"landmark":
			Landmarks.tower(b)
		"entrance":
			Landmarks.entrance(b, c, step)
		"shaft":
			Landmarks.shaft(b, c, step)
		"cave_mouth":
			Landmarks.cave_mouth(b, variant, entry.get("ground", ""), c, step)
		"stones":
			_stones(b, variant)
		_:
			return null
	return b.mesh()


## How high each of the stepping stones is [voxels], before its top leans.
const SLABS_HIGH: Array[int] = [5, 6, 3]


static func _stones(b: Blocks, variant: int) -> void:
	var rake := Vector2(0.04, -0.07)
	var slabs := _slabs(variant)
	var tones: Array[Color] = [Color("76716a"), Color("847e71"), Color("626570")]
	for i in slabs.size():
		Upland.shard(b, slabs[i], SLABS_HIGH[i], rake, tones[i])


## The stepping stones as boxes of voxels, each within the top one treads on: the stones lean, so
## their feet lie elsewhere, in the water, and their corners are cut.
static func slab_boxes(variant: int) -> Array[AABB]:
	var boxes: Array[AABB] = []
	var slabs := _slabs(variant)
	for i in slabs.size():
		var top := Upland.tread_of(slabs[i], SLABS_HIGH[i])
		boxes.append(AABB(Vector3(top.position.x, 0, top.position.y), Vector3(top.size.x, SLABS_HIGH[i], top.size.y)))
	return boxes


## What each of the stepping stones covers of its cell [m from its corner].
static func slabs(variant: int) -> Array[Rect2]:
	var made: Array[Rect2] = []
	for slab in _slabs(variant):
		made.append(Rect2(slab.position / 32.0, slab.size / 32.0))
	return made


static func _slabs(variant: int) -> Array[Rect2]:
	var shift := variant % 3 - 1
	return [Rect2(2 + shift, 2, 19, 12), Rect2(11 - shift, 15, 19, 15), Rect2(3, 18, 7, 8)]
