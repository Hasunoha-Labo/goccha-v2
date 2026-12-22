extends RefCounted
## v1 ba6af630 src/view/upland_details_3d.gd, ridge and _shard.
const Blocks := preload("res://explore/v1_look/blocks.gd")
const CUT := [Vector2(0, 0.32), Vector2(0.29, 0), Vector2(0.87, 0), Vector2(1, 0.17),
	Vector2(1, 0.59), Vector2(0.63, 1), Vector2(0, 1)]


## `low` keeps the foot of the rock and drops its height to v1's 0.29, for rock that stands
## in front of what has to be seen.
static func ridge(variant: int, low := false) -> ArrayMesh:
	var b := Blocks.new()
	var rise := 0.29 if low else 1.0
	var split := variant * 4 - 5
	var peak := 29 + variant * 2
	var rake := Vector2(0.17 + variant * 0.03, -0.32) * rise
	var base := Color("696257").darkened(0.04 * variant)
	shard(b, Rect2(-16, -16, 32, 32), 9 * rise, rake * 0.5, base.darkened(0.18))
	shard(b, Rect2(-16, -12, 17 + split, 25), (peak - 5) * rise, rake, base)
	shard(b, Rect2(-14, -11, 13 + split, 19), peak * rise, rake, base.lightened(0.04))
	shard(b, Rect2(split, -13, 15 - split, 22), (24 - split) * rise, rake, base.darkened(0.08))
	shard(b, Rect2(-9, 7, 21, 9), (16 + split) * rise, rake, base.darkened(0.12))
	shard(b, Rect2(5, -15, 11, 8), 13 * rise, rake, base)
	return b.mesh()


static func shard(b: Blocks, rect: Rect2, height: float, rake: Vector2, tone: Color) -> void:
	var low: Array[Vector3] = []
	var high: Array[Vector3] = []
	for corner: Vector2 in CUT:
		var foot := rect.position + rect.size * corner
		var top := foot * 0.82 + Vector2(0.09, -0.07) * height
		low.append(Vector3(foot.x, -4, foot.y) / 32.0)
		high.append(Vector3(top.x, height + top.dot(rake), top.y) / 32.0)
	for i in high.size():
		var j := (i + 1) % high.size()
		b.tri(low[i], low[j], high[i], tone)
		b.tri(high[i], low[j], high[j], tone)
		if i > 0 and j != 0:
			b.tri(high[0], high[i], high[j], tone.lightened(0.065))
