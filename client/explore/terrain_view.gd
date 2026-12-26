extends Node3D
## Draws the shape of the land, its ground and the trees and rock on it, as square chunks
## around the camera. All of it comes from the world's terrain. Above ground that is the same
## whether or not the character has been there; below ground it holds only land the character
## has seen, and nothing is drawn in the rest. What has to be perceived everywhere (buildings,
## entrances, people, things) is not in it and is drawn by LandView. One node per chunk, named
## after it and tagged with the cells it covers.

const Kit := preload("res://explore/v1_look/kit.gd")
const Cave := preload("res://explore/cave/cave.gd")
const PlacedView := preload("res://explore/placed_view.gd")
const Things := preload("res://explore/see_through/things.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
const Prepare := preload("res://explore/see_through/prepare.gd")
const Plants := preload("res://plants/plants.gd")
const Water := preload("res://explore/water/water.gd")
const LID := preload("res://explore/v1_look/lid.gdshader")
## Cells along a chunk's side.
const CHUNK := 32
## Stop before starting another surface chunk once this much time has gone.
## A single build is indivisible. Keep the count limit even on fast machines.
const BUILD_USEC := 2000
const LOOK_AHEAD := 0.25
## Metres that a chunk's hills and trees rise at most, and that their crowns and shadows reach
## past its edge.
const TALLEST := 12.0
const BORDER := 12.0
## Beyond the live meshes keep at most this many other surface height patches, unless more are in use.
const SPARE_PATCHES := 24
const BUILT_PER_FRAME := 2
## A chunk is let go once it is this many chunks further than `reach`, so a camera moving
## back and forth over an edge does not rebuild it every time.
const KEPT_BEYOND := 1.0
## The steepest cell edge the world lets anyone walk [height steps].
const SLOPE_LIMIT_STEPS := 1

## How far from the point the camera looks at chunks are drawn, in chunks. A setting: fewer
## chunks cost less to draw.
var reach := 5.0
## The three meadow meshes thin out in steps. The tallest (flowers) stays longest.
## Keep the renderer's hysteresis so a small camera movement cannot flicker a batch.
var meadow_distance := 64.0:
	set(value):
		if value == meadow_distance:
			return
		meadow_distance = value
		for chunk: Node3D in _chunks.values():
			_meadow_range(chunk)
var step_metres := 0.3
## What a floor below ground is drawn with, or null above ground.
var cave: Cave
## The things that stay which were found here.
var placed := PlacedView.new()
## Cells along the side of the chunks this land is drawn in.
var side := CHUNK

var _port: RefCounted
var _area := Rect2i()
var _data := {}
## Chunks whose data was asked for since the last trim.
var _read := {}
var _chunks := {}
var _last_centre := Vector2.INF
## Cells whose ground is left open for a stair mouth that LandView draws, with what is left of it.
var _openings := {}
## Cells whose generic rock ridges are suppressed once a known cave outcrop replaces them.
var _suppressed_rock := {}
## The ground of such cells while it comes or goes.
var _lids: Dictionary[Vector2i, Node3D] = {}
## Cells where no plant of the meadow is drawn.
var _cleared := {}
var _things := Things.new()
## The water above ground, null where there is none, once it was asked for.
var _water: Water
var _wind_time := 0.0
var _poured := false
var _entered := false


## `port` answers terrain(Rect2i) and area_size(), and after its first observation `stairs`.
func open(port: RefCounted) -> void:
	_port = port
	_area = Rect2i(Vector2i.ZERO, port.area_size())
	placed.name = "Placed"
	placed.step_metres = step_metres
	# Internal, so it is not counted among the chunks.
	add_child(placed, false, Node.INTERNAL_MODE_BACK)


## The first observation of a floor tells whether it lies below ground, and in what kind of place.
func _enter() -> void:
	if _entered:
		return
	_entered = true
	# Below ground too: from there one climbs to the land without another loading picture.
	Prepare.standing(self)
	var stairs: Variant = _port.get("stairs")
	if not stairs is Dictionary or stairs.get("place", "") == "":
		return
	cave = Cave.new(_area.size, stairs.place)
	add_child(cave, false, Node.INTERNAL_MODE_BACK)
	placed.cave = cave
	side = Cave.Look.PATCH
	_data.clear()


## Whatever the screen shows and the player stands on is drawn at once, also when the view
## jumps, tilts or zooms out. Only what lies outside the screen waits for its turn, nearest
## first. Underground the field still needs all its patches on arrival.
func show_around(look: Vector3, player: Vector3, camera: Camera3D = null) -> void:
	_enter()
	var first := not _last_centre.is_finite()
	var centre := Vector2(look.x, look.z) / side
	var far := reach * CHUNK / side
	var ahead := Vector2.ZERO
	if not first and cave == null:
		ahead = _last_centre.direction_to(centre) * LOOK_AHEAD
	_last_centre = centre
	var under := _key(Vector2i(floori(player.x), floori(player.z)))
	var wanted := _missing(centre, far)
	# Only spend a spare frame on the leading edge. Never prefetch past the
	# retention band or continue work queued before a change of direction.
	if wanted.is_empty() and not ahead.is_zero_approx():
		wanted = _missing(centre + ahead, far)
		if wanted.size() > 1:
			wanted.resize(1)
	if not _chunks.has(under) and _bounds(under).has_area():
		wanted.erase(under)
		wanted.push_front(under)
	var limit := BUILT_PER_FRAME * (CHUNK / side) ** 2
	var start := Time.get_ticks_usec()
	var shown := _shown_test(camera, first) if not wanted.is_empty() else Callable()
	var waiting: Array[Vector2i] = []
	var made := 0
	for key: Vector2i in wanted:
		if key == under or shown.call(key):
			_build(key)
			made += 1
		else:
			waiting.append(key)
	for key: Vector2i in waiting:
		if first or made >= limit or (made > 0 and cave == null and Time.get_ticks_usec() - start >= BUILD_USEC):
			break
		_build(key)
		made += 1
	for key: Vector2i in _chunks.keys():
		if key != under and _away(key, centre) > far + KEPT_BEYOND * CHUNK / side:
			_chunks[key].free()
			_chunks.erase(key)
	_trim_data()


## Answers whether the screen needs a chunk now: the camera sees some of the space it can fill.
## Without a camera all of an arrival is needed, and nothing after it.
func _shown_test(camera: Camera3D, first: bool) -> Callable:
	if cave != null or camera == null:
		return func(_key: Vector2i) -> bool: return first
	var planes := camera.get_frustum()
	return func(key: Vector2i) -> bool:
		var half := Vector3(CHUNK / 2.0 + BORDER, TALLEST / 2.0, CHUNK / 2.0 + BORDER)
		var middle := Vector3((key.x + 0.5) * CHUNK, half.y, (key.y + 0.5) * CHUNK)
		# The planes face out of what the camera sees.
		return planes.all(func(p: Plane) -> bool: return p.distance_to(middle) <= p.normal.abs().dot(half))


func _missing(centre: Vector2, far: float) -> Array[Vector2i]:
	var wanted: Array[Vector2i] = []
	var last := _key(_area.end - Vector2i.ONE)
	for y in range(maxi(floori(centre.y - far), 0), mini(floori(centre.y + far), last.y) + 1):
		for x in range(maxi(floori(centre.x - far), 0), mini(floori(centre.x + far), last.x) + 1):
			var key := Vector2i(x, y)
			if not _chunks.has(key) and _away(key, centre) <= far:
				wanted.append(key)
	wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _away(a, centre) < _away(b, centre))
	return wanted


## Height queries can also touch undrawn ground, such as that under every remembered item. What
## was read since the last trim is about to be read again and stays, past the spare count too.
## Only evict data which can be reread intact. Cave data participates in discovery and wall
## reconstruction.
func _trim_data() -> void:
	var used := _read
	_read = {}
	if cave != null or _data.size() <= _chunks.size() + SPARE_PATCHES:
		return
	for key: Vector2i in _data.keys():
		if not _chunks.has(key) and not used.has(key):
			_data.erase(key)
			if _data.size() <= _chunks.size() + SPARE_PATCHES:
				break


## Draws the cells of `changed` the terrain knew nothing of when it was read, at once. Only
## the chunks that hold such a cell or border it are read and built again, so walking over
## known land, or anywhere above ground, builds nothing.
func discover(changed: Dictionary) -> void:
	_enter()
	var walls := placed.find(_port)
	if _pour() != null:
		_water.see(changed)
	var fresh: Dictionary = cave.learn(changed) if cave != null else changed
	_draw_again(fresh.merged(walls))


## Draws what stands in place of the wall `behind` with its lid off, or with it come loose and still
## there. The piece, or "" where none that opens is known.
func loosen(behind: Vector2i, opened: bool) -> String:
	var before := placed.drawn_in(behind)
	var piece := placed.loosen(behind, opened)
	if placed.drawn_in(behind) != before:
		_draw_again({behind: true})
	return piece


func _draw_again(fresh: Dictionary) -> void:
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


## Leaves the ground of `cell` undrawn but for the triangles of `left` while `open`, or draws it again.
## Only the chunk that holds the cell is rebuilt, at once, so no frame shows the old ground with the new mouth.
func open_ground(cell: Vector2i, open: bool, left := PackedVector2Array()) -> void:
	if _openings.get(cell) == (left if open else null):
		return
	if open:
		_openings[cell] = left
	else:
		_openings.erase(cell)
	_rebuild(_key(cell))


## Suppresses generic rock ridges on `cells` once a known cave mouth outcrop replaces them,
## or restores them if the mouth leaves. Before discovery, rock draws as ordinary terrain.
func suppress_rock(cells: Array[Vector2i], suppressed: bool) -> void:
	var dirty := {}
	for cell in cells:
		if suppressed == _suppressed_rock.has(cell):
			continue
		if suppressed:
			_suppressed_rock[cell] = true
		else:
			_suppressed_rock.erase(cell)
		dirty[_key(cell)] = true
	for key: Vector2i in dirty:
		_rebuild(key)


## Draws no plants of the meadow in `cells` any more: something stands there that is seen through.
func clear_meadow(cells: Array[Vector2i]) -> void:
	for cell in cells:
		_cleared[cell] = true
		if _chunks.has(_key(cell)):
			_clear(_chunks[_key(cell)], cell)


static func _clear(chunk: Node3D, cell: Vector2i) -> void:
	var plant: Array = chunk.get_meta("meadows", {}).get(cell, [])
	if not plant.is_empty():
		plant[2] = Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
		plant[0].set_instance_transform(plant[1], plant[2])


## Lays the ground of `cell` over its open stair mouth while the entrance there comes, or, not
## `opening`, goes. `coverage` is how much there is of what comes.
func lay_lid(cell: Vector2i, coverage: float, opening: bool) -> void:
	var lid: Node3D = _lids.get(cell)
	if lid == null:
		lid = Kit.chunk(_terrain(_key(cell)), Rect2i(cell, Vector2i.ONE), step_metres)
		lid.name = "Lid_%d_%d" % [cell.x, cell.y]
		_meadow_range(lid)
		for part: GeometryInstance3D in lid.get_children():
			var material := ShaderMaterial.new()
			if part.name == &"Ground":
				material = _ground_lid(_key(cell))
			else:
				var mesh: Mesh = part.multimesh.mesh if part is MultiMeshInstance3D and part.multimesh != null \
						else part.mesh if part is MeshInstance3D else null
				var source := OwnLook.of(mesh)
				material.shader = OwnLook.reveal(source)
				OwnLook.dress(material, source)
			part.material_override = material
		_lids[cell] = lid
		# Internal, so it is not counted among the chunks.
		add_child(lid, false, Node.INTERNAL_MODE_BACK)
	for part: GeometryInstance3D in lid.get_children():
		part.material_override.set_shader_parameter("coverage", coverage)
		part.material_override.set_shader_parameter("retiring", opening)


## The ground of a chunk as it is drawn, also beside water, that can dissolve.
func _ground_lid(key: Vector2i) -> ShaderMaterial:
	var ground: MeshInstance3D = _chunks[key].get_node_or_null("Ground") if _chunks.has(key) else null
	if ground != null and ground.material_override != null:
		return ground.material_override.duplicate()
	var material := ShaderMaterial.new()
	material.shader = LID
	for tile: String in Kit.TILES:
		material.set_shader_parameter(tile, Kit.TILES[tile])
	return material


func lift_lid(cell: Vector2i) -> void:
	if _lids.has(cell):
		_lids[cell].free()
		_lids.erase(cell)


func _rebuild(key: Vector2i) -> void:
	if _chunks.has(key):
		_chunks[key].free()
		_build(key)


func _build(key: Vector2i) -> void:
	var chunk := Kit.chunk(_terrain(key), _bounds(key), step_metres, _openings,
			cave.ground if cave != null else null, _suppressed_rock)
	if cave != null:
		cave.walls.build(chunk, _bounds(key), _middle_height)
	elif _pour() != null:
		_water.lay(chunk, _bounds(key))
	chunk.name = "Chunk_%d_%d" % [key.x, key.y]
	_meadow_range(chunk)
	for cell: Vector2i in chunk.get_meta("meadows", {}):
		if _cleared.has(cell):
			_clear(chunk, cell)
	_chunks[key] = chunk
	add_child(chunk)


## Lets the water run on by `delta` seconds in the light of `daylight`.
func run_water(delta: float, daylight: Node) -> void:
	if _water != null:
		_water.advance(delta, daylight)


## Lets the plants' wind run on by `delta` seconds, on this view's own clock.
func run_wind(delta: float) -> void:
	_wind_time = fposmod(_wind_time + maxf(delta, 0.0), Plants.WIND_ROUND)
	Plants.set_wind_time(_wind_time)


func _pour() -> Water:
	if not _poured and cave == null:
		_poured = true
		_water = Water.of(_port, _area.size, step_metres)
	return _water


func _meadow_range(chunk: Node3D) -> void:
	for batch in chunk.get_children():
		if batch.has_meta("meadow"):
			var tier: int = batch.get_meta("meadow")
			batch.visibility_range_end = meadow_distance + (tier - 1) * 12.0
			batch.visibility_range_end_margin = 3.0


## Lays the dark below ground over what stands on it. Call it once the frame's bodies are drawn.
## `foes` are the opponents in sight, `things` all else.
func shade(things: Array, foes: Array) -> void:
	if cave != null:
		cave.shade(things, foes)


## Draws what is rooted in `cells` see-through and brings all else back.
func thin(cells: Dictionary, delta: float) -> void:
	_things.advance(cells, standing, delta)


## The tree or rock that stands in `cell`, as it is drawn, or null.
func standing(cell: Vector2i) -> Things.Standing:
	var chunk: Node3D = _chunks.get(_key(cell))
	if chunk == null:
		return null
	if not chunk.has_meta("standing"):
		chunk.set_meta("standing", {})
	var known: Dictionary = chunk.get_meta("standing")
	if not known.has(cell):
		known[cell] = null
		for record: Array in _placed(cell):
			var thing := Things.Standing.new()
			thing.cell = cell
			thing.whole = record[2]
			thing.form = Things.Form.of(record[2])
			thing.place = record[1]
			thing.holder = chunk
			thing.instanced = true
			thing.take_out = _put.bind(record)
			thing.meet = func(mesh: Mesh) -> void: record[0] = mesh
			known[cell] = thing
	return known[cell]


## Takes an instance out of its batch or puts it back where it stood.
static func _put(out: bool, record: Array) -> void:
	var batch: MultiMeshInstance3D = record[3]
	var place: Transform3D = (batch.get_parent() as Node3D).transform.affine_inverse() * record[1]
	record[5] = Transform3D(Basis.from_scale(Vector3.ZERO), place.origin) if out else place
	batch.multimesh.set_instance_transform(record[4], record[5])
	if record.size() > 6 and record[6] != null:
		(record[6] as MultiMeshInstance3D).multimesh.set_instance_transform(record[4], record[5])


func _placed(cell: Vector2i) -> Array:
	var chunk: Node3D = _chunks.get(_key(cell))
	return [] if chunk == null else chunk.get_meta("targets", {}).get(cell, [])


## Height of the ground at `point`, or INF outside the land. Where the terrain knows nothing
## it is the level the terrain gives for that, which tells nothing about the land either.
func height(point: Vector3) -> float:
	var cell := Vector2i(floori(point.x), floori(point.z))
	return height_in(cell, point) if _area.has_point(cell) else INF


## The top of the found thing that `point` lies over, or null. Nobody walks on one, so what stands on
## its feet asks for `height`.
func top(point: Vector3) -> PlacedView.Top:
	return placed.top(point)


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
	if not _area.has_point(cell) or _suppressed_rock.has(cell):
		return []
	return Kit.natural_boxes(_terrain(_key(cell)), cell, step_metres)


func _key(cell: Vector2i) -> Vector2i:
	return Vector2i((Vector2(cell) / side).floor())


func _bounds(key: Vector2i) -> Rect2i:
	return Rect2i(key * side, Vector2i.ONE * side).intersection(_area)


## Distance from a chunk's middle to `centre`, in chunks.
static func _away(key: Vector2i, centre: Vector2) -> float:
	return (Vector2(key) + Vector2(0.5, 0.5)).distance_to(centre)


## A chunk's terrain with the cells around it the kit draws its edges by. Heights may be
## requested even outside the drawn region.
func _terrain(key: Vector2i) -> Dictionary:
	_read[key] = true
	if not _data.has(key):
		var data: Dictionary = _port.terrain(_bounds(key).grow(Kit.HALO if cave == null else 1))
		_data[key] = data if cave == null or data.is_empty() else cave.filled(data)
	return _data[key]
