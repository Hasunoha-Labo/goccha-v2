extends RefCounted
## The small models that stand on the map of known land, one for every kind of place, cut from the
## game's own blocks. They look south, stand on y = 0 and are made for land whose cells are a unit large.

const Blocks := preload("res://explore/v1_look/blocks.gd")
const Marker := preload("res://explore/site_marker.gd")
const OAK := Color("634027")
const PLASTER := Color("edd5a4")
const TILE := Color("b9503a")
const SLATE := Color("3e4959")
const STONE := Color("9a93a0")
const DARK_STONE := Color("6d6876")
const ROCK := Color("8a8379")
const HOLLOW := Color("120e14")
const IRON := Color("565b66")
const PLANK := Color("b37c4b")
const LEAF := Color("5f9a45")
const CHALK := Color("b9ae9b")
const HOUSES := ["house", "general_store", "tavern_inn", "chapel", "town_hall", "workshop"]

static var _made := {}
static var _trees: Array[ArrayMesh] = []


static func of(kind: String) -> ArrayMesh:
	if not _made.has(kind):
		var b := Blocks.new()
		if kind in HOUSES:
			_house(b, kind)
		elif kind == "camp":
			_made[kind] = _camp()
			return _made[kind]
		else:
			_place(b, kind)
		_made[kind] = b.mesh()
	return _made[kind]


## How far a model reaches from its middle, and how high.
static func reach(kind: String) -> Vector3:
	var box := of(kind).get_aabb()
	return Vector3(maxf(-box.position.x, box.end.x), box.end.y, maxf(-box.position.z, box.end.z))


## Frees what is kept between maps, for a run that ends.
static func forget() -> void:
	_made.clear()
	_trees.clear()


static func _camp() -> ArrayMesh:
	# The tent the camp itself is, in the size of a model.
	var tent := Marker._tent()
	var grown := ArrayMesh.new()
	for surface in tent.get_surface_count():
		var tool := SurfaceTool.new()
		tool.append_from(tent, surface, Transform3D(Basis(Vector3.UP, 0.5).scaled(Vector3.ONE * 3.6), Vector3.ZERO))
		tool.commit(grown)
		grown.surface_set_material(surface, tent.surface_get_material(surface))
	return grown


static func _house(b: Blocks, kind: String) -> void:
	var w := 1.02
	var q := 0.74
	var tall := 2.0 if kind in ["tavern_inn", "general_store", "town_hall"] else 1.55
	b.box(Vector3(-w, -0.4, -q), Vector3(w, 0.25, q), Color("71645a"))
	b.box(Vector3(-w + 0.08, 0.2, -q + 0.08), Vector3(w - 0.08, tall, q - 0.08), PLASTER)
	for x: float in [-w, w - 0.2]:
		b.box(Vector3(x, 0.2, q - 0.2), Vector3(x + 0.2, tall, q), OAK)
	b.box(Vector3(-0.3, 0.2, q - 0.1), Vector3(0.3, 1.05, q + 0.04), OAK.darkened(0.2))
	var tile: Color = SLATE.lightened(0.12) if kind == "town_hall" else TILE
	for i in 3:
		var inset := i * 0.29
		b.box(Vector3(-w - 0.12, tall + i * 0.3, -q - 0.13 + inset), Vector3(w + 0.12, tall + i * 0.3 + 0.3, q + 0.13 - inset), tile.lightened(0.035 * i))
	if kind == "chapel":
		b.box(Vector3(-0.5, tall, -0.5), Vector3(0.5, tall + 2.2, 0.5), PLASTER)
		b.box(Vector3(-0.65, tall + 2.2, -0.65), Vector3(0.65, tall + 2.6, 0.65), SLATE)
		b.box(Vector3(-0.35, tall + 2.6, -0.35), Vector3(0.35, tall + 3.2, 0.35), SLATE)
	elif kind == "workshop":
		b.box(Vector3(0.35, tall, -0.55), Vector3(0.8, tall + 1.5, -0.1), ROCK)


static func _place(b: Blocks, kind: String) -> void:
	match kind:
		"crypt":
			_tomb(b)
		"watchtower":
			_ground(b, 2.2, ROCK)
			for i in 4:
				b.box(Vector3(-1.6 + i * 0.08, 0.4 + i * 1.5, -1.6 + i * 0.08), Vector3(1.6 - i * 0.08, 1.9 + i * 1.5, 1.6 - i * 0.08), Color("a19a8c").darkened(0.05 * (i % 2)))
			b.box(Vector3(-1.95, 6.4, -1.95), Vector3(1.95, 7.0, 1.95), OAK)
			for x: float in [-1.95, -0.45, 1.05]:
				for z: float in [-1.95, 1.15]:
					b.box(Vector3(x, 7.0, z), Vector3(x + 0.9, 7.8, z + 0.8), Color("b3ab9c"))
			_door(b, 1.62)
		"abandoned_mine", "mine_mouth":
			for step: Array in [[3.0, 1.4], [2.4, 2.8], [1.5, 4.0]]:
				b.box(Vector3(-step[0], -0.4, -2.6), Vector3(step[0], step[1], 1.0), ROCK.darkened(0.04 * step[1]))
			b.box(Vector3(-1.1, -0.4, 0.9), Vector3(1.1, 2.2, 1.12), HOLLOW)
			for x: float in [-1.5, 1.05]:
				b.box(Vector3(x, -0.4, 0.8), Vector3(x + 0.45, 2.4, 1.5), OAK)
			b.box(Vector3(-1.8, 2.3, 0.8), Vector3(1.8, 2.8, 1.55), PLANK)
			if kind == "abandoned_mine":
				b.box(Vector3(-1.3, 0.7, 1.4), Vector3(1.3, 1.1, 1.6), PLANK.darkened(0.2))
			else:
				for x: float in [-0.6, 0.4]:
					b.box(Vector3(x, 0.0, 1.1), Vector3(x + 0.2, 0.2, 3.0), IRON)
				b.box(Vector3(-0.8, 0.3, 1.9), Vector3(0.8, 1.1, 2.9), IRON.darkened(0.2))
				b.box(Vector3(-0.6, 1.1, 2.0), Vector3(0.6, 1.4, 2.8), Color("c89b3f"))
		"ruins":
			_ground(b, 2.8, Color("a19a8c"))
			for post: Array in [[-2.3, -2.0, 4.2], [0.0, -2.0, 4.6], [2.3, -2.0, 2.4], [-2.3, 1.6, 2.0], [2.3, 1.6, 3.6]]:
				b.box(Vector3(post[0] - 0.45, 0.3, post[1] - 0.45), Vector3(post[0] + 0.45, post[2], post[1] + 0.45), Color("c9c0ae"))
			b.box(Vector3(-2.9, 4.2, -2.55), Vector3(0.6, 4.9, -1.45), Color("b3ab9c"))
			b.box(Vector3(-1.0, 0.3, -0.8), Vector3(1.0, 0.42, 0.9), HOLLOW)
		"rock_cave":
			# A dark hole among rocks: nobody built anything here.
			_ground(b, 1.5, ROCK)
			b.box(Vector3(-0.9, 0.3, -0.7), Vector3(0.9, 0.42, 0.9), HOLLOW)
			for rock: Array in [[-1.6, -1.6, 1.7, 1.5], [0.1, -1.7, 1.5, 1.1], [-1.7, 0.1, 0.8, 0.8], [0.9, -0.2, 0.8, 0.6]]:
				b.box(Vector3(rock[0], -0.4, rock[1]), Vector3(rock[0] + rock[2], rock[3], rock[1] + rock[2] * 0.6), ROCK.darkened(0.06 * rock[3]))
		"up", "down":
			_flight(b, 2, kind == "up")
		"out":
			for x: float in [-0.35, 0.25]:
				b.box(Vector3(x, 0.0, -0.1), Vector3(x + 0.12, 1.7, 0.02), PLANK)
			for i in 5:
				b.box(Vector3(-0.3, 0.2 + i * 0.32, -0.08), Vector3(0.3, 0.3 + i * 0.32, 0.04), PLANK.lightened(0.15))
		"back_way":
			_ground(b, 1.3, ROCK)
			b.box(Vector3(-0.8, 0.3, -0.8), Vector3(0.8, 0.42, 0.8), HOLLOW)
			for x: float in [-0.35, 0.2]:
				b.box(Vector3(x, 0.3, -0.7), Vector3(x + 0.18, 1.7, -0.5), PLANK)
			b.box(Vector3(-0.35, 1.1, -0.72), Vector3(0.38, 1.28, -0.52), PLANK)
		"sack":
			b.box(Vector3(-0.8, 0.0, -0.6), Vector3(0.8, 1.1, 0.6), Color("b48a55"))
			b.box(Vector3(-0.55, 1.1, -0.4), Vector3(0.55, 1.5, 0.4), Color("9c7444"))
			b.box(Vector3(-0.3, 1.5, -0.25), Vector3(0.3, 2.0, 0.25), Color("c79d66"))
			b.box(Vector3(-0.36, 1.42, -0.3), Vector3(0.36, 1.58, 0.3), Color("7c2f27"))
		"former_settlement":
			for wall: Array in [[-2.2, -1.6, 0.6, -1.1, 1.3], [-2.2, -1.6, -1.7, 1.2, 0.9], [1.4, -0.4, 1.9, 1.6, 1.5], [-0.6, 1.1, 1.9, 1.6, 0.7]]:
				b.box(Vector3(wall[0], -0.4, wall[1]), Vector3(wall[2], wall[4], wall[3]), Color("a19a8c"))
			b.box(Vector3(-1.2, -0.4, -0.6), Vector3(-0.8, 1.9, -0.2), OAK)
			b.box(Vector3(-0.8, 0.0, -0.5), Vector3(1.2, 0.4, -0.1), OAK.lightened(0.08))
		"lookout":
			for x: float in [-1.3, 0.95]:
				for z: float in [-1.3, 0.95]:
					b.box(Vector3(x, -0.4, z), Vector3(x + 0.35, 4.0, z + 0.35), OAK)
			b.box(Vector3(-1.6, 3.4, -1.6), Vector3(1.6, 3.8, 1.6), PLANK)
			for z: float in [-1.6, 1.35]:
				b.box(Vector3(-1.6, 4.3, z), Vector3(1.6, 4.55, z + 0.25), PLANK.darkened(0.15))
			b.box(Vector3(-1.8, 5.4, -1.8), Vector3(1.8, 5.8, 1.8), OAK.lightened(0.1))
			for x: float in [-1.4, 1.1]:
				b.box(Vector3(x, 3.8, -1.4), Vector3(x + 0.3, 5.4, -1.1), OAK)
				b.box(Vector3(x, 3.8, 1.1), Vector3(x + 0.3, 5.4, 1.4), OAK)
		"logging_site":
			for log: Array in [[0.0, -0.9], [0.0, 0.0], [0.0, 0.9], [0.75, -0.45], [0.75, 0.45], [1.5, 0.0]]:
				b.box(Vector3(-1.9, log[0], log[1] - 0.4), Vector3(1.7, log[0] + 0.72, log[1] + 0.4), Color("7a5233"))
				b.box(Vector3(1.7, log[0] + 0.06, log[1] - 0.33), Vector3(1.8, log[0] + 0.66, log[1] + 0.33), Color("d8b078"))
			b.box(Vector3(-0.4, -0.3, 1.7), Vector3(0.5, 0.6, 2.5), Color("7a5233"))
			b.box(Vector3(-0.32, 0.6, 1.78), Vector3(0.42, 0.68, 2.42), Color("d8b078"))
		"gathering":
			for i in 5:
				var at := Vector3(cos(i * 1.3), 0.0, sin(i * 1.3)) * 1.1
				b.box(at + Vector3(-0.38, -0.2, -0.38), at + Vector3(0.38, 0.8 + 0.2 * (i % 3), 0.38), LEAF.lightened(0.06 * i))
				b.box(at + Vector3(-0.15, 0.8 + 0.2 * (i % 3), -0.15), at + Vector3(0.15, 1.1 + 0.2 * (i % 3), 0.15), [Color("e8d9f2"), Color("e2b94a")][i % 2])
		"ford":
			for i in 4:
				b.box(Vector3(-2.7 + i * 1.5, -0.4, -0.5 + 0.4 * (i % 2)), Vector3(-1.7 + i * 1.5, 0.7, 0.4 + 0.4 * (i % 2)), Color("b3ab9c"))
		"cemetery":
			# Open in the middle, where the way into a tomb may be.
			for i in 9:
				var turn := TAU * (i + 0.5) / 9.0
				var at := Vector3(sin(turn) * 5.6, 0.0, cos(turn) * 4.2)
				b.box(at + Vector3(-0.55, -0.4, -0.2), at + Vector3(0.55, 1.2 + 0.4 * (i % 2), 0.2), STONE.lightened(0.18))
				if i % 3 == 0:
					b.box(at + Vector3(-0.3, 1.2, -0.18), at + Vector3(0.3, 1.9, 0.18), STONE.lightened(0.18))
		"memorial":
			b.box(Vector3(-1.4, -0.4, -1.2), Vector3(1.4, 0.4, 1.2), DARK_STONE)
			b.box(Vector3(-1.0, 0.4, -0.8), Vector3(1.0, 0.9, 0.8), STONE)
			b.box(Vector3(-0.55, 0.9, -0.4), Vector3(0.55, 4.0, 0.4), STONE.lightened(0.15))
			b.box(Vector3(-0.3, 4.0, -0.25), Vector3(0.3, 4.5, 0.25), STONE.lightened(0.15))
			b.box(Vector3(-0.7, 0.9, 0.8), Vector3(0.7, 1.2, 1.1), LEAF)
		"rockfall":
			for rock: Array in [[-1.7, -0.9, 1.5, 1.5], [-0.3, -0.5, 1.7, 1.0], [-0.9, 0.5, 1.2, 0.7], [0.9, 0.7, 0.8, 0.5], [0.5, -1.5, 1.0, 0.8]]:
				b.box(Vector3(rock[0], -0.4, rock[1]), Vector3(rock[0] + rock[2], rock[3], rock[1] + rock[2] * 0.8), ROCK.darkened(0.06 * (rock[2] * 5.0 - 4.0)))
		"cairn":
			for i in 4:
				var half := 1.2 - i * 0.27
				b.box(Vector3(-half, i * 0.65 - 0.2, -half * 0.85), Vector3(half * 0.92, i * 0.65 + 0.45, half * 0.8), ROCK.lightened(0.05 * i))
		"waymark":
			b.box(Vector3(-0.3, -0.4, -0.3), Vector3(0.3, 5.0, 0.3), OAK)
			b.box(Vector3(-0.2, 3.5, 0.2), Vector3(2.6, 4.6, 0.6), Color("c58d57"))
			b.box(Vector3(-2.3, 2.1, 0.2), Vector3(0.2, 3.1, 0.6), PLANK)
		"grove":
			for tree: Array in [[-1.3, 0.4, 0.8], [1.2, 0.7, 0.9], [0.1, -0.9, 1.15]]:
				b.box(Vector3(tree[0] - 0.2, -0.3, tree[1] - 0.2), Vector3(tree[0] + 0.2, 1.0, tree[1] + 0.2), OAK)
				for i in 3:
					var half: float = (1.15 - i * 0.32) * tree[2]
					b.box(Vector3(tree[0] - half, 0.8 + i * 1.05 * tree[2], tree[1] - half), Vector3(tree[0] + half, 0.8 + (i + 1) * 1.05 * tree[2], tree[1] + half), Color("4d8a3f").lightened(0.07 * i))
		"plaza_well":
			b.box(Vector3(-0.8, -0.2, -0.8), Vector3(0.8, 0.8, 0.8), Color("9a958c"))
			b.box(Vector3(-0.5, 0.8, -0.5), Vector3(0.5, 0.86, 0.5), Color("23566e"))
			b.box(Vector3(-0.95, 1.9, -0.95), Vector3(0.95, 2.3, 0.95), TILE)
			for x: float in [-0.8, 0.6]:
				b.box(Vector3(x, 0.8, -0.1), Vector3(x + 0.2, 1.9, 0.1), OAK)
		_:
			# Only its shape was seen: a block that has not been cut yet.
			for i in 3:
				var half := 1.5 - i * 0.4
				b.box(Vector3(-half, i * 1.2 - 0.2, -half), Vector3(half, i * 1.2 + 1.0, half), Color("a09f90").darkened(0.04 * i))


static func _ground(b: Blocks, half: float, tone: Color) -> void:
	b.box(Vector3(-half, -0.4, -half), Vector3(half, 0.3, half), tone)


static func _door(b: Blocks, front: float) -> void:
	b.box(Vector3(-0.6, 0.3, front - 0.1), Vector3(0.6, 2.0, front + 0.06), HOLLOW)


static func _tomb(b: Blocks) -> void:
	b.box(Vector3(-3.4, -0.4, -2.6), Vector3(3.4, 0.6, 3.0), DARK_STONE)
	b.box(Vector3(-2.8, 0.6, -2.2), Vector3(2.8, 3.9, 2.0), STONE)
	for x: float in [-2.9, 1.9]:
		b.box(Vector3(x, 0.6, 1.6), Vector3(x + 1.0, 4.0, 2.7), STONE.lightened(0.14))
	b.box(Vector3(-1.4, 0.6, 1.9), Vector3(1.4, 3.1, 2.06), HOLLOW)
	for i in 3:
		b.box(Vector3(-3.4 + i * 0.95, 3.9 + i * 0.75, -2.7), Vector3(3.4 - i * 0.95, 4.65 + i * 0.75, 3.0), DARK_STONE.lightened(0.10 * i))
	b.box(Vector3(-0.45, 4.3, 3.0), Vector3(0.45, 5.4, 3.12), Color("e7dcc0"))


## A flight of steps that begins beside its own cell and goes on over the `run` open cells it takes, east,
## for a floor whose cells are a unit large. One that goes down gets dark.
static func flight(run: int, up: bool) -> ArrayMesh:
	var b := Blocks.new()
	_flight(b, run, up)
	return b.mesh()


static func _flight(b: Blocks, run: int, up: bool) -> void:
	for i in run * 3:
		var high := (i + 1) * 0.13 if up else -(i + 1) * 0.10
		var tone := CHALK if up else CHALK.darkened(minf(i * 0.16, 0.94))
		b.box(Vector3(0.5 + i / 3.0, -0.4 if up else high - 0.1, -0.5), Vector3(0.5 + (i + 1) / 3.0, high, 0.5), tone)
		# The edge of each step.
		b.box(Vector3(0.5 + (i if up else i + 0.75) / 3.0, high, -0.5), Vector3(0.5 + (i + 0.25 if up else i + 1.0) / 3.0, high + 0.012, 0.5), tone.lightened(0.25 if up else 0.12))


## A fir and a broad tree, for chart_trees.gdshader: their colours are as they are to be seen.
static func trees() -> Array[ArrayMesh]:
	if _trees.is_empty():
		_trees.append(_tree(Color("3c7040"), [[1.75, 0.6, 1.3], [1.4, 1.3, 2.1], [1.05, 2.1, 2.9], [0.7, 2.9, 3.7], [0.35, 3.7, 4.6]]))
		_trees.append(_tree(Color("55803c"), [[1.2, 0.9, 1.3], [1.65, 1.3, 2.3], [1.4, 2.3, 2.9], [0.85, 2.9, 3.3]]))
	return _trees


static func _tree(needle: Color, tiers: Array) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tier(tool, Color("6a4630"), 0.3, -0.3, 1.0)
	for i in tiers.size():
		# A square and a cross of it: no corner sticks out.
		for shape: Vector2 in [Vector2(1.0, 0.62), Vector2(0.62, 1.0), Vector2(0.84, 0.84)]:
			_tier(tool, needle.lightened(0.07 * i), tiers[i][0], tiers[i][1], tiers[i][2], shape)
	tool.index()
	return tool.commit()


static func _tier(tool: SurfaceTool, tone: Color, half: float, low: float, high: float, shape := Vector2.ONE) -> void:
	var h := shape * half
	var corners := [Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)]
	_face(tool, corners.map(func(at: Vector2) -> Vector3: return Vector3(at.x, high, at.y)), Vector3.UP, tone.lightened(0.10))
	for side: Array in [[3, 2, Vector3.BACK, 0.26], [0, 3, Vector3.LEFT, 0.10], [2, 1, Vector3.RIGHT, 0.34]]:
		var a: Vector2 = corners[side[0]]
		var c: Vector2 = corners[side[1]]
		_face(tool, [Vector3(a.x, high, a.y), Vector3(c.x, high, c.y), Vector3(c.x, low, c.y), Vector3(a.x, low, a.y)], side[2], tone.darkened(side[3]))


static func _face(tool: SurfaceTool, corners: Array, normal: Vector3, tone: Color) -> void:
	for i: int in [0, 1, 2, 0, 2, 3]:
		tool.set_normal(normal)
		tool.set_color(tone)
		tool.add_vertex(corners[i])


## The tray itself round a room, all of one piece with its floor.
static func tray(room: Rect2, deep: float, rim: float, foot: float) -> ArrayMesh:
	var b := Blocks.new()
	var a := room.position
	var d := room.end
	b.box(Vector3(a.x, deep - 1.0, a.y), Vector3(d.x, deep, d.y), Color("2f2826"))
	var top := 1.6
	var beam := Color("5c3a23")
	for side in 2:
		var z0 := d.y if side else a.y - rim
		var parts := maxi(roundi((room.size.x + rim * 2.0) / 26.0), 1)
		var long := (room.size.x + rim * 2.0) / parts
		for i in parts:
			var from := a.x - rim + i * long
			var tone := beam.lightened(0.05 * ((i * 3 + side) % 3))
			b.box(Vector3(from, foot, z0), Vector3(from + long - 0.3, top, z0 + rim), tone)
			b.box(Vector3(from, top, z0 + 1.4), Vector3(from + long - 0.3, top + 0.7, z0 + rim - 1.4), tone.lightened(0.12))
		var x0 := d.x if side else a.x - rim
		parts = maxi(roundi(room.size.y / 22.0), 1)
		long = room.size.y / parts
		for i in parts:
			var from := a.y + i * long
			var tone := beam.lightened(0.05 * ((i * 2 + side + 1) % 3))
			b.box(Vector3(x0, foot, from), Vector3(x0 + rim, top, from + long - 0.3), tone)
			b.box(Vector3(x0 + 1.4, top, from), Vector3(x0 + rim - 1.4, top + 0.7, from + long - 0.3), tone.lightened(0.12))
		for other in 2:
			var c := Vector3(x0 + rim * 0.5, 0.0, (d.y if other else a.y - rim) + rim * 0.5)
			b.box(c + Vector3(-3.9, foot, -3.9), c + Vector3(3.9, top + 1.2, 3.9), IRON)
			b.box(c + Vector3(-2.8, top + 1.2, -2.8), c + Vector3(2.8, top + 1.8, 2.8), Color("757c89"))
			b.box(c + Vector3(-1.2, top + 1.8, -1.2), c + Vector3(1.2, top + 3.1, 1.2), Color("c89b3f"))
	return b.mesh()


## The foot of the character's own piece, and the pointer over it, which no shade falls on.
static func hero_foot() -> ArrayMesh:
	if not _made.has("hero foot"):
		var b := Blocks.new()
		for i in 20:
			var c := Vector3(cos(TAU * i / 20), 0.0, sin(TAU * i / 20)) * 3.6
			b.box(c + Vector3(-0.66, 0.05, -0.66), c + Vector3(0.66, 0.85, 0.66), Color("f0b73a"))
		_made["hero foot"] = b.mesh()
	return _made["hero foot"]


static func hero_pointer() -> ArrayMesh:
	if not _made.has("hero pointer"):
		var b := Blocks.new()
		for i in 6:
			b.box(Vector3(-0.5 - i * 0.72, i * 1.05, -0.5), Vector3(0.5 + i * 0.72, 1.05 + i * 1.05, 0.5), Color("ffc02e").lightened(0.05 * i))
			b.box(Vector3(-1.4 - i * 0.72, i * 1.05 - 0.9, -1.2), Vector3(1.4 + i * 0.72, 0.3 + i * 1.05, -0.6), Color("3a2110"))
		b.box(Vector3(-5.0, 5.4, -1.2), Vector3(5.0, 7.3, -0.6), Color("3a2110"))
		var made := b.mesh()
		var flat := StandardMaterial3D.new()
		flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		flat.vertex_color_use_as_albedo = true
		flat.vertex_color_is_srgb = true
		made.surface_set_material(0, flat)
		_made["hero pointer"] = made
	return _made["hero pointer"]
