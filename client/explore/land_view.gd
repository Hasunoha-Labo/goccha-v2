extends Node3D
## Draws what the character has perceived standing on the land: buildings, fences, stepping
## stones, the landmark and entrances. One node per known cell that holds such a thing, named
## after the cell and tagged with it. Land arrives as deltas and is never forgotten, so these
## are added or redrawn; a redrawn cell keeps its node and only changes mesh.
## Cells the world has not reported get no node. The ground and the trees and rock on it are
## not drawn here: `terrain` draws them, above ground known or not, and answers for their shape.

const Kit := preload("res://explore/v1_look/kit.gd")
const SiteMarker := preload("res://explore/site_marker.gd")
const StairView := preload("res://explore/stair_view.gd")
const FlightView := preload("res://explore/flight_view.gd")
const Landmarks := preload("res://explore/v1_look/landmarks.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const CaveStair := preload("res://explore/cave/cave_stair.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Things := preload("res://explore/see_through/things.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")

const MEMORY := OwnLook.MEMORY
const REVEAL := 0.40
const DIM := 0.46
const GRACE := 0.08


## A way off a floor below: the world's row for it and what is drawn of it.
class Way:
	extends RefCounted
	var row: Dictionary
	## Where one stands to take it, and that with the cells its steps lie in.
	var cell: Vector2i
	var cells: Array[Vector2i]
	var node: Node3D
	## The drawn mesh as the pointer meets it, and where it stands.
	var mesh: ArrayMesh
	var place: Transform3D
	var stand := AABB(Vector3(-0.2, 0.0, -0.2), Vector3(0.4, 0.03, 0.4))

	## Whether the floor is open over `at`, for the flight that goes down there.
	func opens(at: Vector2i) -> bool:
		return row.leads == "down" and at != cell


class Fade:
	var age := 0.0
	var start := 0.0
	var memory := 0.0
	var reveal_age := 0.0
	var previous: MeshInstance3D
	## The thing is reported gone: once its last mesh has dissolved, the node goes too.
	var gone := false

## At most 256 steps per surface type, and for one with a wind of its own as many again for each step in
## which that dies down, regardless of explored area. Retain overrides until the renderer has consumed all
## deferred instance updates.
static var _covers := {}
static var _filters := {}
static var _look := {"memory": Color(0.105, 0.112, 0.158)}

## Draws the ground; set before the first observation.
var terrain: Node3D
## Draws the buildings, which the pointer meets as it meets all else that stands.
var houses: Node3D
var step_metres := 0.3
var _pending: Dictionary[Vector2i, Fade] = {}
var _started := false
## Only worlds without direct queries need to remember all reported cells.
var sight_query: Callable
var _seen := {}
var _entries := {}
var _nodes := {}
var _meshes := {}
var _boxes := {}
var _picking := Kit.Picking.new()
var _things := Things.new()
## What stands in a cell as `standing` told it last, and the mesh the pointer meets there, where
## that is not the whole.
var _standing: Dictionary[Vector2i, Things.Standing] = {}
var _met: Dictionary[Vector2i, Mesh] = {}
## Spatial index for pointing. Generated sites stand at cell centres, one per cell.
var _sites: Dictionary[Vector2i, SiteMarker] = {}
## Stairs feet stand on, by cell: [model kind, floor centre]. Perceived entrances, and stairs
## up that fill the one cell.
var _stairs: Dictionary[Vector2i, Array] = {}
## The ways off a floor below that the world reports, by their place, and by each cell they fill.
var _ways: Dictionary[Vector2i, Way] = {}
var _way_cells: Dictionary[Vector2i, Way] = {}
## Entrances and shafts still dissolving in or out, by what is now told of their cell. The ground there stays
## open meanwhile, under a lid that gives way as the entrance comes, so no hole shows through the land.
var _turning: Dictionary[Vector2i, Dictionary] = {}
## Surrounding outcrop rock cells mapped to their known cave mouth cell, for picking and see-through.
var _mouth_cells: Dictionary[Vector2i, Vector2i] = {}


## Unlike land deltas, entities are a complete observation. A place keeps the role it was last
## seen to have, so one out of sight is drawn as a memory, by a view that never saw it too.
func refresh_sites(port: RefCounted) -> void:
	_refresh_ways(port)
	var present := {}
	var player: Vector3 = port.player_point()
	for entry: Dictionary in port.snapshot.entities:
		if entry.kind != "site" or not SiteMarker.ROLES.has(entry.get("site_role", "")):
			continue
		var cell: Vector2i = entry.cell
		var marker := _sites.get(cell) as SiteMarker
		if marker == null or marker.site_id != entry.id or marker.role != entry.site_role:
			if marker:
				marker.free()
			var point: Vector3 = port.point(entry.position, 0)
			point.y = terrain.height(point)
			marker = SiteMarker.new(entry, point)
			add_child(marker)
			_sites[cell] = marker
		present[cell] = true
		marker.display(null if entry.visible else _filter(1.0))
		# Sites are walkable. Keep the figure readable through the tent or stones on arrival.
		var distance := player.distance_to(marker.position)
		_cover(marker, lerpf(0.32, 1.0, smoothstep(0.7, 1.3, distance)) if entry.visible else 1.0)
	for cell: Vector2i in _sites.keys():
		if not present.has(cell):
			_sites[cell].free()
			_sites.erase(cell)


func apply(changed: Dictionary) -> void:
	var initial := not _started
	_started = true
	for cell: Vector2i in changed:
		var entry: Dictionary = changed[cell]
		if not sight_query.is_valid():
			_seen[cell] = true
		if _entries.get(cell) == entry:
			continue
		var mesh := _mesh(cell, entry)
		_mouth(cell, entry if mesh else {}, mesh, initial)
		if mesh == null:
			# Nothing drawn stands here, or what stood here is reported gone.
			if _entries.has(cell):
				_entries.erase(cell)
				if initial:
					_nodes[cell].free()
					_nodes.erase(cell)
				else:
					_retire(cell, entry.visible)
			continue
		_entries[cell] = entry.duplicate()
		var fresh := not _nodes.has(cell)
		if fresh:
			_nodes[cell] = _add(cell)
		var node: MeshInstance3D = _nodes[cell]
		if initial:
			_show(node, entry, mesh)
			var memory := 0.0 if entry.visible else 1.0
			_cover(node, 1.0, false, memory)
			node.material_overlay = _filter(memory, OwnLook.of(mesh))
			continue
		var fade := _pending.get(cell) as Fade
		if not fade:
			fade = Fade.new()
			_pending[cell] = fade
			if not fresh:
				fade.memory = 0.0 if node.get_meta("visible") else 1.0
				fade.reveal_age = REVEAL
		fade.start = fade.memory
		fade.age = 0.0
		var old := node.mesh
		_show(node, entry, mesh)
		if fade.gone:
			# Reported again before its last mesh had gone: the new one appears as it leaves.
			fade.gone = false
			fade.reveal_age = 0.0
		elif old and old != node.mesh:
			# A remembered prop may have changed while hidden. Dissolve its
			# last observed mesh into the newly reported one in the same cell.
			if not fade.previous:
				fade.previous = MeshInstance3D.new()
				node.add_child(fade.previous)
			fade.previous.mesh = old
			fade.reveal_age = 0.0


## Dissolves the last mesh seen in a cell whose thing is reported gone, in the same way a
## changed thing leaves; the cell's node holds nothing else meanwhile.
func _retire(cell: Vector2i, visible: bool) -> void:
	var node: MeshInstance3D = _nodes[cell]
	_make_whole(cell)
	var fade := _pending.get(cell) as Fade
	if not fade:
		fade = Fade.new()
		_pending[cell] = fade
		fade.memory = 0.0 if node.get_meta("visible") else 1.0
	node.set_meta("visible", visible)
	fade.start = fade.memory
	fade.age = 0.0
	fade.gone = true
	if node.mesh:
		if not fade.previous:
			fade.previous = MeshInstance3D.new()
			node.add_child(fade.previous)
		fade.previous.mesh = node.mesh
		fade.reveal_age = 0.0
		node.mesh = null
	var beacon := node.get_node_or_null("Beacon")
	if beacon:
		beacon.free()


## Only unsettled observations need work. Discovery and loss of sight may
## overlap; a reversal starts at the current strength of the memory filter.
func advance(delta: float) -> void:
	for cell: Vector2i in _pending.keys():
		var node: MeshInstance3D = _nodes[cell]
		var seen: bool = node.get_meta("visible")
		var fade := _pending[cell]
		fade.age += maxf(delta, 0)
		fade.reveal_age += maxf(delta, 0)
		var coverage := smoothstep(0.0, REVEAL, fade.reveal_age)
		var t := turned(fade.age, seen)
		fade.memory = lerpf(fade.start, 0.0 if seen else 1.0, t)
		if node.mesh:
			_cover(node, coverage, false, fade.memory)
		if fade.previous:
			if coverage >= 1.0:
				fade.previous.free()
				fade.previous = null
			else:
				_cover(fade.previous, coverage, true, fade.memory)
				fade.previous.material_overlay = _filter(fade.memory, OwnLook.of(fade.previous.mesh))
		node.material_overlay = _filter(fade.memory, OwnLook.of(node.mesh))
		var beacon := node.get_node_or_null("Beacon") as OmniLight3D
		if beacon:
			beacon.light_energy = 0.8 * coverage * (1.0 - fade.memory)
			if not seen and t >= 1.0:
				beacon.free()
		if _turning.has(cell):
			if coverage < 1.0:
				terrain.lay_lid(cell, _level(coverage) / 255.0, _is_mouth(_turning[cell]))
			else:
				_settle_mouth(cell, _turning[cell])
		if fade.gone and not fade.previous:
			node.free()
			_nodes.erase(cell)
			_pending.erase(cell)
		elif t >= 1.0 and coverage >= 1.0:
			_pending.erase(cell)


## How far a thing has turned into one in sight, or one that is only remembered, `age` after it came
## into sight or went out of it.
static func turned(age: float, seen: bool) -> float:
	return smoothstep(0.0, REVEAL, age) if seen else smoothstep(GRACE, GRACE + DIM, age)


## Draws what stands in `cells` see-through and brings all else back.
func thin(cells: Dictionary, delta: float) -> void:
	_things.advance(cells, standing, delta)


## What stands in `cell` as it is drawn, or null for nothing, and for what is still on its way into
## the picture or out of it.
func standing(cell: Vector2i) -> Things.Standing:
	var owner: Vector2i = _mouth_cells.get(cell, cell)
	if not _entries.has(owner):
		return null
	if owner != cell:
		return standing(owner)
	var fade := _pending.get(cell) as Fade
	if fade != null and (fade.previous != null or fade.reveal_age < REVEAL):
		return null
	var node: MeshInstance3D = _nodes[cell]
	var thing: Things.Standing = _standing.get(cell)
	if thing == null:
		thing = Things.Standing.new()
		thing.cell = cell
		var c: Vector4i = _entries[cell].corners
		# The banks of what breaks the ground open stay, up to the highest corner.
		var planted := maxi(maxi(c.x, c.y), maxi(c.z, c.w)) if _breaks_ground(_entries[cell]) else mini(mini(c.x, c.y), mini(c.z, c.w))
		thing.whole = node.mesh
		thing.form = Things.Form.of(node.mesh, planted * step_metres)
		thing.place = node.global_transform
		thing.holder = node
		thing.take_out = func(out: bool) -> void: node.layers = 0 if out else 1
		thing.meet = func(mesh: Mesh) -> void: _met[cell] = mesh
		_standing[cell] = thing
	thing.memory = fade.memory if fade != null else 0.0 if node.get_meta("visible") else 1.0
	thing.overlay = node.material_overlay
	return thing


## What stands in `cell` is no longer what it was. If it was see-through, what leaves is whole.
func _make_whole(cell: Vector2i) -> void:
	_standing.erase(cell)
	_met.erase(cell)
	var node: MeshInstance3D = _nodes[cell]
	node.layers = 1
	var drawn := node.get_node_or_null("Thin_%d_%d" % [cell.x, cell.y])
	if drawn != null:
		drawn.free()


## `source` is what the thing is drawn with, if that has a look of its own.
static func _filter(strength: float, source: ShaderMaterial = null) -> ShaderMaterial:
	var level := roundi(strength * 255)
	if level == 0:
		return null
	var key: Variant = level if source == null else [level, source]
	if not _filters.has(key):
		var filter := ShaderMaterial.new()
		filter.shader = OwnLook.memory(source)
		OwnLook.dress(filter, source, level / 255.0)
		filter.render_priority = SeeThrough.LAID_PRIORITY
		filter.set_shader_parameter("memory", level / 255.0)
		_tint(filter)
		_filters[key] = filter
	return _filters[key]


static func _tint(filter: ShaderMaterial) -> void:
	filter.set_shader_parameter("dusk", Vector3(_look.memory.r, _look.memory.g, _look.memory.b))


## Takes the light now shown, one of daylight.gd's looks, for what is only remembered.
func remember_in(look: Dictionary) -> void:
	if is_same(look, _look):
		return
	_look = look
	Things.Form.remember_in(look)
	for filter: ShaderMaterial in _filters.values():
		_tint(filter)


static func _level(amount: float) -> int:
	return clampi(ceili(amount * 255), 1, 255)


static func _cover(node: MeshInstance3D, amount: float, retiring := false, memory := 0.0) -> void:
	for i in node.mesh.get_surface_count():
		var source := node.mesh.surface_get_material(i)
		var calmed := OwnLook.calmed(source, memory)
		if amount >= 1.0:
			if node.get_surface_override_material(i) != calmed:
				node.set_surface_override_material(i, calmed)
			continue
		var level := _level(amount)
		var key := [source if calmed == null else calmed, level, retiring]
		if not _covers.has(key):
			var shader := ShaderMaterial.new()
			shader.shader = OwnLook.reveal(source)
			OwnLook.dress(shader, source if calmed == null else calmed)
			shader.set_shader_parameter("retiring", retiring)
			shader.set_shader_parameter("coverage", level / 255.0)
			if source is StandardMaterial3D:
				shader.set_shader_parameter("roughness", source.roughness)
				shader.set_shader_parameter("beacon", source.emission_enabled)
			_covers[key] = shader
		node.set_surface_override_material(i, _covers[key])


## Whether the character has ever seen `cell`.
func has_seen(cell: Vector2i) -> bool:
	return sight_query.call(cell) if sight_query.is_valid() else _seen.has(cell)


## Whether a stair feet go up or down is known in `cell`.
func is_stair(cell: Vector2i) -> bool:
	return _stairs.has(cell) or _is_entrance(_turning.get(cell, {}))


## The ground point straight below or above `point`; `reported` outside the land. On a
## stair the point stands on its steps.
func on_ground(point: Vector3, reported: Vector3) -> Vector3:
	var height: float = terrain.height(point)
	if height == INF:
		return reported
	var cell := Vector2i(floori(point.x), floori(point.z))
	var stair: Array = _stairs.get(cell, [])
	if not stair.is_empty():
		point.y = _stair_height(cell, stair, point)
	else:
		point.y = height
	return point


## Exact per-foot surface info at world point `point`: {y, stair, tread_z, grade}.
## Used by the protagonist gait to plant each foot squarely on its own tread or slope.
func foot_info(point: Vector3) -> Dictionary:
	var height: float = terrain.height(point)
	if height == INF:
		return {"y": point.y, "stair": false, "tread_z": NAN, "grade": 0.0}
	var cell := Vector2i(floori(point.x), floori(point.z))
	var stair: Array = _stairs.get(cell, [])
	if stair.is_empty():
		return {"y": height, "stair": false, "tread_z": NAN, "grade": 0.0}
	match stair[0]:
		"cave_mouth":
			var entry: Dictionary = _entries.get(cell, {})
			return CaveMouth.foot_info(cell, point, variant(cell), entry.get("corners", Vector4i.ZERO), step_metres)
		"cave_up":
			return CaveStair.foot_info(stair[1], point)
		_:
			return {"y": StairView.stand_height(stair[0], stair[1], point), "stair": true, "tread_z": NAN, "grade": 0.0}


func _stair_height(cell: Vector2i, stair: Array, point: Vector3) -> float:
	match stair[0]:
		"cave_mouth":
			var entry: Dictionary = _entries.get(cell, {})
			return CaveMouth.foot_info(cell, point, variant(cell), entry.get("corners", Vector4i.ZERO), step_metres).y
		"cave_up":
			return CaveStair.stand_height(stair[1], point)
		_:
			return StairView.stand_height(stair[0], stair[1], point)


## A perceived entrance is a stair mouth: its ground is open and feet go down its flight, which a
## cave has of trodden earth. That of a shaft is open too, and feet stay on the boards over it.
## Anything else in the cell, or nothing, closes it again. Both take as long as the mouth takes to
## dissolve, except `at_once`; feet go down only once it is fully drawn. A mouth on its way out is
## no longer drawn once `mesh` takes the place of what came after it: then the ground closes.
func _mouth(cell: Vector2i, entry: Dictionary, mesh: ArrayMesh, at_once: bool) -> void:
	var open := _is_mouth(entry)
	var turning: bool = _turning.has(cell) and (open or _nodes[cell].mesh in [null, mesh])
	if at_once or not turning and open == _is_mouth(_entries.get(cell, {})):
		_settle_mouth(cell, entry)
		return
	_turning[cell] = entry
	# One on its way out keeps what it left of the ground.
	if open:
		terrain.open_ground(cell, true, _left(cell, entry))
		if _breaks_ground(entry):
			_set_outcrop_cells(cell, true)
	else:
		_leave_stairs(cell)


func _settle_mouth(cell: Vector2i, entry: Dictionary) -> void:
	_turning.erase(cell)
	terrain.lift_lid(cell)
	if _is_entrance(entry):
		var c: Vector4i = entry.corners
		var base := mini(mini(c.x, c.y), mini(c.z, c.w)) * step_metres + Landmarks.LIFT
		var kind := "cave_mouth" if _breaks_ground(entry) else "down"
		_stairs[cell] = [kind, Vector3(cell.x + 0.5, base, cell.y + 0.5)]
	else:
		_leave_stairs(cell)
	_set_outcrop_cells(cell, _breaks_ground(entry))
	terrain.open_ground(cell, _is_mouth(entry) or (_way_cells.has(cell) and _way_cells[cell].opens(cell)), _left(cell, entry))


func _set_outcrop_cells(cell: Vector2i, active: bool) -> void:
	var cells: Array[Vector2i] = []
	for off: Vector2i in CaveMouth.OUTCROP_CELLS:
		var rock_cell := cell + off
		if active:
			_mouth_cells[rock_cell] = cell
			cells.append(rock_cell)
		elif _mouth_cells.get(rock_cell) == cell:
			_mouth_cells.erase(rock_cell)
			cells.append(rock_cell)
	if not cells.is_empty():
		terrain.suppress_rock(cells, active)


func _leave_stairs(cell: Vector2i) -> void:
	if not _way_cells.has(cell):
		_stairs.erase(cell)


static func _is_mouth(entry: Dictionary) -> bool:
	return entry.get("feature", "") in ["entrance", "cave_mouth", "shaft"]


static func _is_entrance(entry: Dictionary) -> bool:
	return entry.get("feature", "") in ["entrance", "cave_mouth"]


## Whether it breaks the ground open along an edge of its own, not along the borders of its cell.
static func _breaks_ground(entry: Dictionary) -> bool:
	return entry.get("feature", "") == "cave_mouth"


## The triangles of ground a mouth leaves in its cell, which the terrain draws.
static func _left(cell: Vector2i, entry: Dictionary) -> PackedVector2Array:
	return CaveMouth.turf(variant(cell)) if _breaks_ground(entry) else PackedVector2Array()


## Draws each way off a floor below once the world reports it, at the world's point for it.
func _refresh_ways(port: RefCounted) -> void:
	var told := {}
	var place: String = port.stairs.get("place", "")
	for row: Dictionary in port.stairs.ways:
		told[row.at] = true
		if not _ways.has(row.at):
			_add_way(row, port.point(row.at, 0), place)
	for at: Vector2i in _ways.keys():
		if not told.has(at):
			_drop_way(at)


## Updates daylight falling into cave entry steps from the outside look (`Daylight.look(minute, false)`).
func refresh_cave_daylight(outside: Dictionary) -> void:
	for way: Way in _ways.values():
		var stair: Array = _stairs.get(way.cell, [])
		if not stair.is_empty() and stair[0] == "cave_up":
			var vis: float = terrain.cave.field.lit(way.cell) if terrain != null and terrain.cave != null else 1.0
			CaveStair.update_light(way.node, outside, vis)


## Whether `cell` holds a layered-rock cave stair (outside mouth or inside entry steps).
func is_cave_stair(cell: Vector2i) -> bool:
	var stair: Array = _stairs.get(cell, [])
	return not stair.is_empty() and stair[0] in ["cave_mouth", "cave_up"]


func _add_way(row: Dictionary, point: Vector3, place := "") -> void:
	var way := Way.new()
	way.row = row
	way.cell = Vector2i(floori(point.x), floori(point.z))
	way.cells = [way.cell]
	way.place = Transform3D(Basis.IDENTITY, point)
	if FlightView.is_flight(row):
		way.cells += FlightView.gap(row, way.cell)
		way.mesh = FlightView.flight(row)
	elif row.leads == "out":
		way.mesh = FlightView.ladder(_wall_behind(way.cell))
	elif place != "" and row.get("outside", false) and CaveLook.walls(place).stone == CaveLook.LAID:
		var wall_mask := 0
		if terrain != null and terrain.cave != null:
			var field: RefCounted = terrain.cave.field
			if field.is_wall(way.cell + Vector2i(-1, 0)):
				wall_mask |= CaveStair.WALL_WEST
			if field.is_wall(way.cell + Vector2i(1, 0)):
				wall_mask |= CaveStair.WALL_EAST
			if field.is_wall(way.cell + Vector2i(0, 1)):
				wall_mask |= CaveStair.WALL_SOUTH
		way.mesh = CaveStair.mesh(wall_mask)
		way.stand = CaveStair.TREADS_BOX
		_stairs[way.cell] = ["cave_up", point]
		way.node = CaveStair.create(point, wall_mask)
	else:
		way.place.basis = Basis(Vector3.UP, StairView.YAW.up)
		way.mesh = StairView.source("up")
		way.stand = StairView.TREADS_UP
		_stairs[way.cell] = ["up", point]
	if way.node == null:
		way.node = StairView.create(point) if _stairs.has(way.cell) else _drawn(way)
	# Internal, so it is not counted among the cells that hold something.
	add_child(way.node, false, Node.INTERNAL_MODE_BACK)
	_ways[row.at] = way
	for cell in way.cells:
		_way_cells[cell] = way
		if way.opens(cell):
			terrain.open_ground(cell, true)


func _drop_way(at: Vector2i) -> void:
	var way := _ways[at]
	_ways.erase(at)
	way.node.free()
	_stairs.erase(way.cell)
	for cell in way.cells:
		_way_cells.erase(cell)
		terrain.open_ground(cell, false)


static func _drawn(way: Way) -> Node3D:
	var node := Node3D.new()
	node.name = "Way"
	node.transform = way.place
	var part := MeshInstance3D.new()
	part.mesh = way.mesh
	node.add_child(part)
	return node


## The side of a ladder's cell to lean it on: across from where one comes in.
func _wall_behind(cell: Vector2i) -> Vector2i:
	for side: Vector2i in [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP]:
		if has_seen(cell + side) and not terrain.blocks_feet(cell + side):
			return -side
	return Vector2i.UP


## Whether steps or the hole they go down in fill `cell`, which nobody stands on.
func is_flight(cell: Vector2i) -> bool:
	var way := way_in(cell)
	return way != null and cell != way.cell


## The ways drawn now.
func ways() -> Array[Way]:
	return _ways.values()


## The way that fills `cell`, or null.
func way_in(cell: Vector2i) -> Way:
	return _way_cells.get(cell)


## How far along a ray it first comes down onto the ground of `cell`, between `enter` and
## `leave` where it is over that cell, or INF. A ray that is already under the ground on
## entering meets it there. Outside the land the ground is flat at `level`. The ground is
## flat on either side of a cell's NW-SE diagonal, so the height over it changes evenly
## along each stretch and the meeting is exact.
func ground_met(cell: Vector2i, from: Vector3, along: Vector3, enter: float, leave: float, level: float) -> float:
	var marks := [enter, leave]
	if terrain.covers(cell):
		var across := along.x - along.z
		if across != 0.0:
			var diagonal := ((from.z - cell.y) - (from.x - cell.x)) / across
			if diagonal > enter and diagonal < leave:
				marks.insert(1, diagonal)
	for i in marks.size() - 1:
		var over := _over(cell, from + along * marks[i], level)
		if over <= 0.0:
			return marks[i]
		var after := _over(cell, from + along * marks[i + 1], level)
		if after <= 0.0:
			return lerpf(marks[i], marks[i + 1], over / (over - after))
	return INF


## Height of `point` above the ground of `cell`, also on the cell's edge.
func _over(cell: Vector2i, point: Vector3, level: float) -> float:
	return point.y - (terrain.height_in(cell, point) if terrain.covers(cell) else level)


## Select by the nearest drawn face, then return the whole object: {boxes: its approach boxes,
## cell: the one it stands in, which is the next one for a wall that leans in over `cell`}, or
## {} for none. A fading, removed feature has no current observation to target.
func pointed_in(cell: Vector2i, from: Vector3, along: Vector3, limit: float) -> Dictionary:
	var standing: Dictionary = terrain.natural_met(cell, _picking, from, along)
	var natural: float = standing.along
	var site := _sites.get(cell) as SiteMarker
	var distance := _picking.distance(site.mesh, site.global_transform, from, along) if site else INF
	var flight := _flight_distance(cell, from, along)
	var perceived := INF
	var owner: Vector2i = _mouth_cells.get(cell, cell)
	if _entries.has(owner):
		var node: MeshInstance3D = _nodes[owner]
		perceived = _picking.distance(_met.get(owner, node.mesh), node.global_transform, from, along)
	var house: Dictionary = houses.pointed_in(cell, from, along, limit) if houses != null else {}
	var house_along: float = house.get("along", INF)
	var nearest := minf(minf(natural, flight), limit)
	if house_along < minf(minf(perceived, distance), nearest):
		var hit_cell: Vector2i = house.cell
		if not has_seen(hit_cell):
			for box: AABB in house.boxes:
				var taken := Vector2i(floori(box.position.x), floori(box.position.z))
				if has_seen(taken):
					hit_cell = taken
					break
		return {"boxes": house.boxes, "cell": hit_cell}
	if perceived < minf(distance, nearest):
		return _pointed(owner, _perceived_in(owner))
	if distance < nearest:
		return _pointed(cell, site.approach())
	if flight < minf(natural, limit):
		return _pointed(cell, _flight_in(cell))
	if natural < limit:
		return _pointed(standing.cell, terrain.standing_in(standing.cell))
	return {}


static func _pointed(cell: Vector2i, boxes: Array[AABB]) -> Dictionary:
	return {} if boxes.is_empty() else {"boxes": boxes, "cell": cell}


## Approach boxes in world space, grouped by the thing they belong to.
func things_in(cell: Vector2i) -> Array[Array]:
	var things: Array[Array] = []
	if _sites.has(cell):
		things.append(_sites[cell].approach())
	var of_houses: Array[AABB] = []
	if houses != null:
		of_houses = houses.standing_in(cell)
	var owner: Vector2i = _mouth_cells.get(cell, cell)
	for parts: Array[AABB] in [terrain.standing_in(cell), _perceived_in(owner), _flight_in(cell), of_houses]:
		if not parts.is_empty():
			things.append(parts)
	return things


## Every box standing in a cell, whichever thing it belongs to.
func standing_in(cell: Vector2i) -> Array[AABB]:
	var standing: Array[AABB] = []
	for parts: Array[AABB] in things_in(cell):
		standing.append_array(parts)
	return standing


## How far along a ray it meets the way drawn in `cell`, or INF.
func _flight_distance(cell: Vector2i, from: Vector3, along: Vector3) -> float:
	var way := way_in(cell)
	return INF if way == null else _picking.distance(way.mesh, way.place, from, along)


## Where one stands to take the way in `cell`, whichever part of it was pointed at: on the treads
## of a stair that fills the one cell, between its rails and not on or behind one, else before it.
func _flight_in(cell: Vector2i) -> Array[AABB]:
	var boxes: Array[AABB] = []
	var way := way_in(cell)
	if way != null:
		boxes.append(way.place * way.stand)
	return boxes


func _perceived_in(cell: Vector2i) -> Array[AABB]:
	var standing: Array[AABB] = []
	if _entries.has(cell):
		var key := _shape(cell, _entries[cell])
		if not _boxes.has(key):
			_boxes[key] = Kit.feature_boxes(_entries[cell], variant(cell), step_metres)
		for box: AABB in _boxes[key]:
			standing.append(AABB(box.position + Vector3(cell.x, 0.0, cell.y), box.size))
	return standing


## Which form of its kind stands in a cell.
static func variant(cell: Vector2i) -> int:
	return posmod(cell.x * 7 + cell.y * 13, 4)


## Names everything that decides how the thing in a cell is drawn.
func _shape(cell: Vector2i, entry: Dictionary) -> Array:
	var ground: String = entry.get("ground", "") if _breaks_ground(entry) else ""
	return [entry.feature, entry.corners, variant(cell), ground]


## The mesh of what stands in a cell, or null for bare land, for trees, which the terrain draws, and
## for cells covered by a building told through house_view.gd (which draws it as one thing).
func _mesh(cell: Vector2i, entry: Dictionary) -> ArrayMesh:
	if entry.get("feature") == "house" and houses != null and houses.covers(cell):
		return null
	var key := _shape(cell, entry)
	if not _meshes.has(key):
		_meshes[key] = Kit.feature_mesh(entry, variant(cell), step_metres)
	return _meshes[key]


func _add(cell: Vector2i) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = "Cell_%d_%d" % [cell.x, cell.y]
	node.position = Vector3(cell.x, 0.0, cell.y)
	node.set_meta("cell", cell)
	add_child(node)
	return node


## Points the cell's node at the mesh for its entry; the node itself stays.
func _show(node: MeshInstance3D, entry: Dictionary, mesh: ArrayMesh) -> void:
	node.set_meta("visible", entry.visible)
	if node.mesh != mesh:
		_make_whole(node.get_meta("cell"))
	node.mesh = mesh
	var beacon := node.get_node_or_null("Beacon")
	if entry.feature == "landmark" and entry.visible:
		if beacon == null:
			beacon = OmniLight3D.new()
			beacon.name = "Beacon"
			beacon.light_color = Color("e0af63")
			beacon.light_energy = 0.8
			beacon.omni_range = 6.0
			node.add_child(beacon)
		var c: Vector4i = entry.corners
		beacon.position = Vector3(0.5, mini(mini(c.x, c.y), mini(c.z, c.w)) * step_metres + 8.9, 0.5)
	elif beacon != null and entry.feature != "landmark":
		beacon.free()
