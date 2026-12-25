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


static func _stones(b: Blocks, variant: int) -> void:
	var rake := Vector2(0.04, -0.07)
	var slabs := _slabs(variant)
	Upland.shard(b, slabs[0], 5, rake, Color("76716a"))
	Upland.shard(b, slabs[1], 6, rake, Color("847e71"))
	Upland.shard(b, slabs[2], 3, rake, Color("626570"))


## What each of the stepping stones covers of its cell [m from its corner].
static func slabs(variant: int) -> Array[Rect2]:
	var made: Array[Rect2] = []
	for slab in _slabs(variant):
		made.append(Rect2(slab.position / 32.0, slab.size / 32.0))
	return made


static func _slabs(variant: int) -> Array[Rect2]:
	var shift := variant % 3 - 1
	return [Rect2(2 + shift, 2, 19, 12), Rect2(11 - shift, 15, 19, 15), Rect2(3, 18, 7, 8)]
