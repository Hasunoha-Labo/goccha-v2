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
		"stones":
			_stones(b, variant)
		_:
			return null
	return b.mesh()


static func _stones(b: Blocks, variant: int) -> void:
	var rake := Vector2(0.04, -0.07)
	var shift := variant % 3 - 1
	Upland.shard(b, Rect2(2 + shift, 2, 19, 12), 5, rake, Color("76716a"))
	Upland.shard(b, Rect2(11 - shift, 15, 19, 15), 6, rake, Color("847e71"))
	Upland.shard(b, Rect2(3, 18, 7, 8), 3, rake, Color("626570"))
