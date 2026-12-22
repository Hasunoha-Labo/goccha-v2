extends RefCounted
## A hand-made 40 x 36 valley in the bridge's terrain v0 form, for the chunk tests: a river,
## a hill with a rock face, roads, a dirt path and pines. Test-only; the game grows its land
## from a seed.

const SIZE := Vector2i(40, 36)


static func terrain(request: Rect2i) -> Dictionary:
	var rect := request.intersection(Rect2i(Vector2i.ZERO, SIZE))
	if not rect.has_area():
		return {}
	var data := {
		"origin": rect.position, "size": rect.size,
		"heights": PackedByteArray(), "ground": PackedByteArray(), "natural": PackedByteArray(),
		"ground_names": PackedStringArray(["grass", "road", "dirt", "stone", "water", "rock"]),
		"natural_names": PackedStringArray(["", "tree"]),
	}
	for z in range(rect.position.y, rect.end.y + 1):
		for x in range(rect.position.x, rect.end.x + 1):
			var river := absf(x - 24.5 - sin(z * 0.5))
			var hill := Vector2(x - 15, z - 11).length()
			var h := 0 if river < 2.45 else 1
			if hill < 5.8 and not (x >= 19 and z >= 15):
				h = 5 if hill < 4.5 else 2
			data.heights.append(h)
			if x == rect.end.x or z == rect.end.y:
				continue
			var ground := 0
			if Vector2i(x, z) in [Vector2i(27, 18), Vector2i(19, 15)]:
				ground = 3
			elif z == 17 and x >= 14 and x <= 17:
				ground = 1
			elif z == 18 and x >= 14 and x <= 17:
				ground = 2
			elif absf(x - 24 - sin((z + 0.5) * 0.5)) < 1.45:
				ground = 4
			elif absf(z - 19 - sin(x * 0.5)) < 1:
				ground = 1
			elif x == 20 and z < 19:
				ground = 2
			elif hill < 5.3 and z >= 13 and x < 18:
				ground = 5
			data.ground.append(ground)
			var forest := x < 14 or x > 26 or z < 13 or z > 22
			var tree := ground == 0 and river > 3.35 and hill > 6.65 and ((forest and hash(Vector2i(x, z)) % 4 == 0)
				or Vector2i(x, z) in [Vector2i(18, 16), Vector2i(22, 15), Vector2i(15, 21)])
			data.natural.append(1 if tree else 0)
	return data
