extends Node3D
## Draws the shape of the land, its ground and the trees and rock on it, as square chunks
## around the camera. All of it comes from the world's terrain. Above ground that is the same
## whether or not the character has been there; below ground it holds only land the character
## has seen, and nothing is drawn in the rest. What has to be perceived everywhere (buildings,
## entrances, people, things) is not in it and is drawn by LandView. One node per chunk, named
## after it and tagged with the cells it covers.

const Kit := preload("res://explore/v1_look/kit.gd")
const Cave := preload("res://explore/cave/cave.gd")
const Trees := preload("res://explore/see_through/trees.gd")
const DISSOLVE := preload("res://explore/reveal.gdshader")
## Cells along a chunk's side.
const CHUNK := 32
## Chunks built in one frame at most, nearest first, so walking on never stalls a frame.
const BUILT_PER_FRAME := 2
## A chunk is let go once it is this many chunks further than `reach`, so a camera moving
## back and forth over an edge does not rebuild it every time.
const KEPT_BEYOND := 1.0
## How long rock takes to sink out of the way or rise again [s].
const SINK_SECONDS := 0.2
## The steepest cell edge the world lets anyone walk [height steps].
const SLOPE_LIMIT_STEPS := 1

## How far from the point the camera looks at chunks are drawn, in chunks. A setting: fewer
## chunks cost less to draw.
var reach := 5.0
var step_metres := 0.3
## What a floor below ground is drawn with, or null above ground.
var cave: Cave
## Cells along the side of the chunks this land is drawn in.
var side := CHUNK

var _port: RefCounted
var _area := Rect2i()
var _data := {}
var _chunks := {}
## Cells whose ground is left open for a stair mouth that LandView draws.
var _openings := {}
## How much of its full height still shows of each rock drawn low, from 1 down to 0.
var _sinking: Dictionary[Vector2i, float] = {}
var _trees := Trees.new()
var _settled := false
var _entered := false


## `port` answers terrain(Rect2i) and area_size(), and after its first observation `stairs`.
func open(port: RefCounted) -> void:
	_port = port
	_area = Rect2i(Vector2i.ZERO, port.area_size())


## The first observation of a floor tells whether it lies below ground, and in what kind of place.
func _enter() -> void:
	if _entered:
		return
	_entered = true
	var stairs: Variant = _port.get("stairs")
	if not stairs is Dictionary or stairs.get("return_at") == null:
		return
	cave = Cave.new(_area.size, stairs.get("place", ""))
	# Internal, so it is not counted among the chunks.
	add_child(cave, false, Node.INTERNAL_MODE_BACK)
	side = Cave.Look.PATCH
	_data.clear()


## Keeps the chunks around `look` and the one under `player` drawn. The first call draws all
## of them at once; later calls add a few per frame.
func show_around(look: Vector3, player: Vector3) -> void:
	_enter()
	var first := _chunks.is_empty()
	var centre := Vector2(look.x, look.z) / side
	var wanted: Array[Vector2i] = []
	# `reach` in this land's own chunks.
	var far := reach * CHUNK / side
	var last := _key(_area.end - Vector2i.ONE)
	for y in range(maxi(floori(centre.y - far), 0), mini(floori(centre.y + far), last.y) + 1):
		for x in range(maxi(floori(centre.x - far), 0), mini(floori(centre.x + far), last.x) + 1):
			var key := Vector2i(x, y)
			if _away(key, centre) <= far and _bounds(key).has_area() and not _chunks.has(key):
				wanted.append(key)
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _away(a, centre) < _away(b, centre))
	# The ground the player stands on is always drawn, wherever the camera has gone.
	var under := Vector2i((Vector2(player.x, player.z) / side).floor())
	if not _chunks.has(under) and _bounds(under).has_area():
		wanted.erase(under)
		wanted.push_front(under)
	for key: Vector2i in wanted.slice(0, wanted.size() if first else BUILT_PER_FRAME * (CHUNK / side) ** 2):
		_build(key)
	for key: Vector2i in _chunks.keys():
		if key != under and _away(key, centre) > far + KEPT_BEYOND * CHUNK / side:
			_chunks[key].free()
			_chunks.erase(key)


## Draws the cells of `changed` the terrain knew nothing of when it was read, at once. Only
## the chunks that hold such a cell or border it are read and built again, so walking over
## known land, or anywhere above ground, builds nothing.
func discover(changed: Dictionary) -> void:
	_enter()
	var fresh: Dictionary = cave.field.learn(changed) if cave != null else changed
	var stale := {}
	for cell: Vector2i in fresh if not _data.is_empty() else {}:
		for corner: Vector2i in [Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i.ONE]:
			var key := _key(cell + corner)
			if not stale.has(key) and _data.has(key) and (cave != null or _unknown(_data[key], cell)):
				stale[key] = true
	for key: Vector2i in stale:
		_data.erase(key)
		_rebuild(key)


static func _unknown(data: Dictionary, cell: Vector2i) -> bool:
	if data.is_empty() or not Rect2i(data.origin, data.size).has_point(cell):
		return false
	var at: Vector2i = cell - data.origin
	return data.ground_names[data.ground[at.y * data.size.x + at.x]] == Kit.UNKNOWN


## Leaves the ground of `cell` undrawn while `open`, or draws it again. Only the chunk that
## holds the cell is rebuilt, at once, so no frame shows the old ground with the new mouth.
func open_ground(cell: Vector2i, open: bool) -> void:
	if _openings.has(cell) == open:
		return
	if open:
		_openings[cell] = true
	else:
		_openings.erase(cell)
	_rebuild(_key(cell))


func _rebuild(key: Vector2i) -> void:
	if _chunks.has(key):
		_chunks[key].free()
		_build(key)


func _build(key: Vector2i) -> void:
	var chunk := Kit.chunk(_terrain(key), _bounds(key), step_metres, _openings, cave.ground if cave != null else null)
	if cave != null:
		cave.walls.build(chunk, _bounds(key), _middle_height)
	chunk.name = "Chunk_%d_%d" % [key.x, key.y]
	_chunks[key] = chunk
	add_child(chunk)


## Lays the dark below ground over what stands on it. Call it once the frame's bodies are drawn.
## `foes` are the opponents in sight, `things` all else.
func shade(things: Array, foes: Array) -> void:
	if cave != null:
		cave.shade(things, foes)


## Draws the rock in `cells` low and lets all other rock rise to its full height again, as v1
## cut the walls in front of people: the foot stays, the shadow stays that of the whole rock,
## and the pointer meets what is drawn. The first call shows the end state at once.
func sink(cells: Dictionary, delta: float) -> void:
	for cell: Vector2i in cells:
		if not _sinking.has(cell):
			_sinking[cell] = 1.0
	for cell: Vector2i in _sinking.keys():
		var rock := _rock(cell)
		var goal := 0.0 if cells.has(cell) else 1.0
		var level := move_toward(_sinking[cell], goal, delta / SINK_SECONDS) if _settled else goal
		if not rock.is_empty():
			_draw_rock(cell, rock, level)
		if level >= 1.0 or rock.is_empty():
			_sinking.erase(cell)
		else:
			_sinking[cell] = level
	_settled = true


## Draws the trees rooted in `cells` see-through and brings all others back.
func thin(cells: Dictionary, delta: float) -> void:
	_trees.advance(cells, _tree, delta)


## Where the tree rooted in `cell` stands, how far it reaches to the side and how high up it goes,
## or nothing where none is drawn.
func tree(cell: Vector2i) -> Dictionary:
	var record := _tree(cell)
	if record.is_empty():
		return {}
	var form := Kit.thin(record[2])
	var at: Vector3 = record[1].origin
	return {"at": at, "reach": form.reach, "top": at.y + form.height}


## Top of the rock standing in `cell` at its full height, or -INF where none is drawn.
func rock_top(cell: Vector2i) -> float:
	var rock := _rock(cell)
	return -INF if rock.is_empty() else (rock[1] * rock[2].get_aabb()).end.y


## The kit's record of the rock drawn in `cell`, or nothing.
func _rock(cell: Vector2i) -> Array:
	for instance: Array in _placed(cell):
		if Kit.low(instance[2]) != null:
			return instance
	return []


func _tree(cell: Vector2i) -> Array:
	for instance: Array in _placed(cell):
		if not Kit.thin(instance[2]).is_empty():
			return instance
	return []


func _placed(cell: Vector2i) -> Array:
	var chunk: Node3D = _chunks.get(_key(cell))
	return [] if chunk == null else chunk.get_meta("targets", {}).get(cell, [])


## `level` of the full rock dissolves over its low form. A chunk drawn anew gets its low rock
## again here.
func _draw_rock(cell: Vector2i, rock: Array, level: float) -> void:
	var chunk: Node3D = _chunks[_key(cell)]
	var place: Transform3D = chunk.transform.affine_inverse() * rock[1]
	var title := "Low_%d_%d" % [cell.x, cell.y]
	var drawn := chunk.get_node_or_null(title) as Node3D
	var whole := level >= 1.0
	if whole == (drawn == null):
		if drawn != null:
			_fade(drawn, level)
		return
	var slot: MultiMeshInstance3D = rock[3]
	slot.multimesh.set_instance_transform(rock[4], place if whole else Transform3D(Basis.from_scale(Vector3.ZERO), place.origin))
	rock[0] = rock[2] if whole else Kit.low(rock[2])
	if whole:
		drawn.free()
		return
	drawn = Node3D.new()
	drawn.name = title
	drawn.transform = place
	for part: Array in [["Foot", rock[0], GeometryInstance3D.SHADOW_CASTING_SETTING_OFF],
			["Leaving", rock[2], GeometryInstance3D.SHADOW_CASTING_SETTING_OFF],
			["Shadow", rock[2], GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY]]:
		var node := MeshInstance3D.new()
		node.name = part[0]
		node.mesh = part[1]
		node.cast_shadow = part[2]
		drawn.add_child(node)
	var material := ShaderMaterial.new()
	material.shader = DISSOLVE
	drawn.get_node("Leaving").set_surface_override_material(0, material)
	chunk.add_child(drawn)
	_fade(drawn, level)


static func _fade(drawn: Node3D, level: float) -> void:
	var leaving: MeshInstance3D = drawn.get_node("Leaving")
	leaving.visible = level > 0.0
	(leaving.get_surface_override_material(0) as ShaderMaterial).set_shader_parameter("coverage", level)


## Height of the ground at `point`, or INF outside the land. Where the terrain knows nothing
## it is the level the terrain gives for that, which tells nothing about the land either.
func height(point: Vector3) -> float:
	var cell := Vector2i(floori(point.x), floori(point.z))
	return height_in(cell, point) if _area.has_point(cell) else INF


## Height of the ground of `cell` at `point`, which may lie on the cell's edge.
func height_in(cell: Vector2i, point: Vector3) -> float:
	return Kit.ground_height({"corners": corners(cell)}, step_metres,
			clampf(point.x - cell.x, 0.0, 1.0), clampf(point.z - cell.y, 0.0, 1.0))


func _middle_height(cell: Vector2i) -> float:
	return height_in(cell, Vector3(cell.x + 0.5, 0.0, cell.y + 0.5))


func covers(cell: Vector2i) -> bool:
	return _area.has_point(cell)


## Heights of a cell's corners in steps: north-west, north-east, south-west, south-east.
func corners(cell: Vector2i) -> Vector4i:
	var data: Dictionary = _terrain(_key(cell))
	var at: Vector2i = cell - data.origin
	var stride: int = data.size.x + 1
	var i := at.y * stride + at.x
	var heights: PackedByteArray = data.heights
	return Vector4i(heights[i], heights[i + 1], heights[i + stride], heights[i + stride + 1])


## Whether the ground of `cell` itself keeps feet off it, as goccha-sim area.rs has it: rock,
## water, or a cliff.
func blocks_feet(cell: Vector2i) -> bool:
	var data: Dictionary = _terrain(_key(cell))
	var at: Vector2i = cell - data.origin
	if data.ground_names[data.ground[at.y * data.size.x + at.x]] in ["rock", "water"]:
		return true
	var c := corners(cell)
	return maxi(maxi(absi(c.x - c.y), absi(c.z - c.w)), maxi(absi(c.x - c.z), absi(c.y - c.w))) > SLOPE_LIMIT_STEPS


## The tree or rock drawn in or over `cell` that a ray meets first: {along, cell}, how far along
## the ray and the cell it stands in, which may be the next one where a wall strays over its
## edge. `along` is INF where it meets none.
func natural_met(cell: Vector2i, ray: Kit.Picking, from: Vector3, along: Vector3) -> Dictionary:
	var met := {"along": INF, "cell": cell}
	if cave != null:
		met = cave.walls.met(cell, ray, from, along)
	# The actual rotated instances uploaded for this cell.
	for instance: Array in _placed(cell):
		var distance := ray.distance(instance[0], instance[1], from, along)
		if distance < met.along:
			met = {"along": distance, "cell": cell}
	return met


## The boxes of the tree or rock standing in a cell, in world space.
func standing_in(cell: Vector2i) -> Array[AABB]:
	if not _area.has_point(cell):
		return []
	return Kit.natural_boxes(_terrain(_key(cell)), cell, step_metres)


func _key(cell: Vector2i) -> Vector2i:
	return Vector2i((Vector2(cell) / side).floor())


func _bounds(key: Vector2i) -> Rect2i:
	return Rect2i(key * side, Vector2i.ONE * side).intersection(_area)


## Distance from a chunk's middle to `centre`, in chunks.
static func _away(key: Vector2i, centre: Vector2) -> float:
	return (Vector2(key) + Vector2(0.5, 0.5)).distance_to(centre)


## A chunk's terrain with one cell around it, which the kit blends its edges with. Kept until
## the character sees more of it, so heights can be asked for land that is not drawn.
func _terrain(key: Vector2i) -> Dictionary:
	if not _data.has(key):
		var data: Dictionary = _port.terrain(_bounds(key).grow(1))
		_data[key] = data if cave == null or data.is_empty() else cave.filled(data)
	return _data[key]
