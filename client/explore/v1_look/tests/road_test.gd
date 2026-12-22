extends SceneTree

const Kit := preload("res://explore/v1_look/kit.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
# An elbow on the chunk boundary, parallel roads, a fork, a dirt join,
# a water gap and a steep rock face. No observation or feature data.
const MAP := [
	".........",
	"rrr......",
	"..rr.....",
	"...rrr~rr",
	"....r....",
	"rrrrrrrrr",
	"....d....",
	"rrrrr#rrr",
	".........",
]


func _initialize() -> void:
	Runner.run(self, [_roads, _seam], func() -> void: pass,
			func(n: int) -> String: return "road surface: %d cases" % n)


func _sample(bounds: Rect2i) -> Dictionary:
	var rect := bounds.grow(1)
	var ground := PackedByteArray()
	var heights := PackedByteArray()
	for z in range(rect.position.y, rect.end.y + 1):
		for x in range(rect.position.x, rect.end.x + 1):
			heights.append(8 if x == 6 and z == 8 else 0)
			if x < rect.end.x and z < rect.end.y:
				ground.append(".rd~#".find(MAP[z][x]))
	var natural := PackedByteArray()
	natural.resize(ground.size())
	var chunk := Kit.chunk({
		"origin": rect.position, "size": rect.size, "ground": ground, "heights": heights,
		"ground_names": PackedStringArray(["grass", "road", "dirt", "water", "rock"]),
		"natural": natural, "natural_names": PackedStringArray([""]),
	}, bounds)
	var arrays: Array = chunk.get_node("Ground").mesh.surface_get_arrays(0)
	var result := {}
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][i] + chunk.position
		result[Vector2(p.x, p.z)] = [arrays[Mesh.ARRAY_TEX_UV][i], p.y]
	chunk.free()
	return result


func _roads() -> String:
	var samples := _sample(Rect2i(1, 1, 7, 7))
	for z in range(1, 8):
		for x in range(1, 8):
			var uv: Vector2 = samples[Vector2(x + 0.5, z + 0.5)][0]
			var kind: String = MAP[z][x]
			if kind == "r" and uv.y < 0.57:
				return "road lost its core at %d,%d" % [x, z]
			if kind != "r" and uv.y > 0.30:
				return "paving covers another centre at %d,%d" % [x, z]
			if (uv.x == 1.0) != (kind == "~"):
				return "water changed at %d,%d" % [x, z]
	var bend: Vector2 = samples[Vector2(3.5, 2.5)][0]
	if bend.y >= 1.0 or samples[Vector2(4.5, 2.5)][0].y <= 0.0:
		return "unfiltered diagonal"
	if samples[Vector2(2, 6.5)][0].y > 0.30:
		return "paving crossed the grass strip"
	if not is_equal_approx(samples[Vector2(5.5, 7.5)][1], 1.2):
		return "changed NW-SE plane on steep terrain"
	return ""


func _seam() -> String:
	var whole := _sample(Rect2i(1, 1, 7, 7))
	for bounds in [Rect2i(1, 1, 3, 7), Rect2i(4, 1, 4, 7)]:
		var part := _sample(bounds)
		for p in part:
			if part[p] != whole.get(p):
				return "split changed height or material at %s" % p
	return ""
