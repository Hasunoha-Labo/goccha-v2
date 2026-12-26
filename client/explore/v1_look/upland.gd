extends RefCounted
## v1 ba6af630 src/view/upland_details_3d.gd, ridge and _shard.
const Blocks := preload("res://explore/v1_look/blocks.gd")
const CUT := [Vector2(0, 0.32), Vector2(0.29, 0), Vector2(0.87, 0), Vector2(1, 0.17),
	Vector2(1, 0.59), Vector2(0.63, 1), Vector2(0, 1)]


static func ridge(variant: int) -> ArrayMesh:
	var b := Blocks.new()
	var split := variant * 4 - 5
	var peak := 29 + variant * 2
	var rake := Vector2(0.17 + variant * 0.03, -0.32)
	var base := Color("696257").darkened(0.04 * variant)
	shard(b, Rect2(-16, -16, 32, 32), 9, rake * 0.5, base.darkened(0.18))
	shard(b, Rect2(-16, -12, 17 + split, 25), peak - 5, rake, base)
	shard(b, Rect2(-14, -11, 13 + split, 19), peak, rake, base.lightened(0.04))
	shard(b, Rect2(split, -13, 15 - split, 22), 24 - split, rake, base.darkened(0.08))
	shard(b, Rect2(-9, 7, 21, 9), 16 + split, rake, base.darkened(0.12))
	shard(b, Rect2(5, -15, 11, 8), 13, rake, base)
	return b.mesh()


## Where the top of a shard lies over a place on its foot.
static func _over(foot: Vector2, height: float) -> Vector2:
	return foot * 0.82 + Vector2(0.09, -0.07) * height


## A part of such a shard's top that is stone right into its corners: between the ends of the first
## and the last but one of the cuts, whose lines meet no other cut.
static func tread_of(rect: Rect2, height: float) -> Rect2:
	var from := _over(rect.position + rect.size * CUT[0], height)
	return Rect2(from, _over(rect.position + rect.size * CUT[5], height) - from)


static func shard(b: Blocks, rect: Rect2, height: float, rake: Vector2, tone: Color) -> void:
	var low: Array[Vector3] = []
	var high: Array[Vector3] = []
	for corner: Vector2 in CUT:
		var foot := rect.position + rect.size * corner
		var top := _over(foot, height)
		low.append(Vector3(foot.x, -4, foot.y) / 32.0)
		high.append(Vector3(top.x, height + top.dot(rake), top.y) / 32.0)
	for i in high.size():
		var j := (i + 1) % high.size()
		b.tri(low[i], low[j], high[i], tone)
		b.tri(high[i], low[j], high[j], tone)
		if i > 0 and j != 0:
			b.tri(high[0], high[i], high[j], tone.lightened(0.065))
