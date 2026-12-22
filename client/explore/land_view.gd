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
const Landmarks := preload("res://explore/v1_look/landmarks.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")

const DISCOVERY := preload("res://explore/reveal.gdshader")
const MEMORY := preload("res://explore/memory.gdshader")
const REVEAL := 0.40
const DIM := 0.46
const GRACE := 0.08

class Fade:
	var age := 0.0
	var start := 0.0
	var memory := 0.0
	var reveal_age := 0.0
	var previous: MeshInstance3D
	## The thing is reported gone: once its last mesh has dissolved, the node goes too.
	var gone := false

## At most 256 steps per surface type, regardless of explored area. Retain
## overrides until the renderer has consumed all deferred instance updates.
static var _covers := {}
static var _filters := {}
static var _tone := Color(0.14, 0.15, 0.21)

## Draws the ground; set before the first observation.
var terrain: Node3D
var step_metres := 0.3
var _pending: Dictionary[Vector2i, Fade] = {}
var _started := false
## Every cell the world has reported seen, whatever stands there.
var _seen := {}
var _entries := {}
var _nodes := {}
var _meshes := {}
var _boxes := {}
var _picking := Kit.Picking.new()
## Spatial index for pointing. Generated sites stand at cell centres, one per cell.
var _sites: Dictionary[Vector2i, SiteMarker] = {}
## Stairs feet stand on, by cell: [model kind, floor centre]. Perceived entrances, and the
## return stair the world reports below ground.
var _stairs: Dictionary[Vector2i, Array] = {}
var _return_cell := Vector2i.MAX
## The return stair's imported mesh, the one Explore draws there.
var _return_flight: ArrayMesh
## Entrances still dissolving in: their ground opens once they are fully drawn, so no hole
## shows through the land meanwhile.
var _opening: Dictionary[Vector2i, Dictionary] = {}


## Unlike land deltas, entities are a complete observation. Out of sight the bridge
## omits site_role; retain only the drawing we actually saw for this same place.
func refresh_sites(port: RefCounted) -> void:
	_refresh_return_stair(port)
	var present := {}
	var player: Vector3 = port.player_point()
	for entry: Dictionary in port.snapshot.entities:
		if entry.kind != "site":
			continue
		var cell: Vector2i = entry.cell
		var marker := _sites.get(cell) as SiteMarker
		if entry.visible:
			if not SiteMarker.ROLES.has(entry.get("site_role", "")):
				continue
			if marker == null or marker.site_id != entry.id or marker.role != entry.site_role:
				if marker:
					marker.free()
				var point: Vector3 = port.point(entry.position, 0)
				point.y = terrain.height(point)
				marker = SiteMarker.new(entry, point)
				add_child(marker)
				_sites[cell] = marker
		elif marker == null or marker.site_id != entry.id:
			continue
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
		_seen[cell] = true
		if _entries.get(cell) == entry:
			continue
		var mesh := _mesh(cell, entry)
		var shown := _nodes.get(cell) as MeshInstance3D
		_mouth(cell, entry if mesh else {},
				not initial and mesh != null and (shown == null or shown.mesh != mesh or _opening.has(cell)))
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
			node.material_overlay = _filter(0.0 if entry.visible else 1.0)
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
		var t := smoothstep(0.0, REVEAL, fade.age) if seen else smoothstep(GRACE, GRACE + DIM, fade.age)
		fade.memory = lerpf(fade.start, 0.0 if seen else 1.0, t)
		if node.mesh:
			_cover(node, coverage)
		if fade.previous:
			if coverage >= 1.0:
				fade.previous.free()
				fade.previous = null
			else:
				_cover(fade.previous, coverage, true)
				fade.previous.material_overlay = _filter(fade.memory)
		node.material_overlay = _filter(fade.memory)
		var beacon := node.get_node_or_null("Beacon") as OmniLight3D
		if beacon:
			beacon.light_energy = 0.8 * coverage * (1.0 - fade.memory)
			if not seen and t >= 1.0:
				beacon.free()
		if coverage >= 1.0 and _opening.has(cell):
			_mouth(cell, _opening[cell])
		if fade.gone and not fade.previous:
			node.free()
			_nodes.erase(cell)
			_pending.erase(cell)
		elif t >= 1.0 and coverage >= 1.0:
			_pending.erase(cell)


static func _filter(strength: float) -> ShaderMaterial:
	var level := roundi(strength * 255)
	if level == 0:
		return null
	if not _filters.has(level):
		var filter := ShaderMaterial.new()
		filter.shader = MEMORY
		filter.render_priority = SeeThrough.LAID_PRIORITY
		filter.set_shader_parameter("memory", level / 255.0)
		_tint(filter)
		_filters[level] = filter
	return _filters[level]


static func _tint(filter: ShaderMaterial) -> void:
	filter.set_shader_parameter("tone", Vector3(_tone.r, _tone.g, _tone.b))


## Takes the tone remembered things fade towards in the light now shown.
func remember_in(tone: Color) -> void:
	if tone == _tone:
		return
	_tone = tone
	for filter: ShaderMaterial in _filters.values():
		_tint(filter)


static func _cover(node: MeshInstance3D, amount: float, retiring := false) -> void:
	for i in node.mesh.get_surface_count():
		if amount >= 1.0:
			if node.get_surface_override_material(i):
				node.set_surface_override_material(i, null)
			continue
		var source := node.mesh.surface_get_material(i) as StandardMaterial3D
		var level := clampi(ceili(amount * 255), 1, 255)
		var key := [source, level, retiring]
		if not _covers.has(key):
			var shader := ShaderMaterial.new()
			shader.shader = DISCOVERY
			shader.set_shader_parameter("retiring", retiring)
			shader.set_shader_parameter("coverage", level / 255.0)
			shader.set_shader_parameter("roughness", source.roughness)
			shader.set_shader_parameter("beacon", source.emission_enabled)
			_covers[key] = shader
		node.set_surface_override_material(i, _covers[key])


## Whether the character has ever seen `cell`.
func has_seen(cell: Vector2i) -> bool:
	return _seen.has(cell)


## Whether a stair feet go up or down is known in `cell`.
func is_stair(cell: Vector2i) -> bool:
	return _stairs.has(cell) or _opening.has(cell)


## The ground point straight below or above `point`; `reported` outside the land. On a
## stair the point stands on its steps.
func on_ground(point: Vector3, reported: Vector3) -> Vector3:
	var height: float = terrain.height(point)
	if height == INF:
		return reported
	var stair: Array = _stairs.get(Vector2i(floori(point.x), floori(point.z)), [])
	point.y = StairView.stand_height(stair[0], stair[1], point) if stair else height
	return point


## A perceived entrance is a stair mouth: its ground is open and feet go down its flight.
## Anything else in the cell, or nothing, closes it again. One that `waits` is dissolving in
## and opens when it is fully drawn.
func _mouth(cell: Vector2i, entry: Dictionary, waits := false) -> void:
	var open: bool = entry.get("feature", "") == "entrance"
	_opening.erase(cell)
	if open and waits:
		_opening[cell] = entry
		return
	if open:
		var c: Vector4i = entry.corners
		var base := mini(mini(c.x, c.y), mini(c.z, c.w)) * step_metres + Landmarks.LIFT
		_stairs[cell] = ["down", Vector3(cell.x + 0.5, base, cell.y + 0.5)]
	elif _stairs.has(cell) and cell != _return_cell:
		_stairs.erase(cell)
	terrain.open_ground(cell, open)


## Explore draws the return stair at the world's point for it, on its floor.
func _refresh_return_stair(port: RefCounted) -> void:
	var at: Variant = port.stairs.return_at
	var cell := Vector2i.MAX
	if at != null:
		var point: Vector3 = port.point(at, 0)
		cell = Vector2i(floori(point.x), floori(point.z))
		_stairs[cell] = ["up", point]
	if cell != _return_cell:
		_stairs.erase(_return_cell)
		_return_cell = cell
		_return_flight = StairView.source("up") if at != null else null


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
	var nearest := minf(minf(natural, flight), limit)
	if _entries.has(cell):
		var node: MeshInstance3D = _nodes[cell]
		var perceived := _picking.distance(node.mesh, node.global_transform, from, along)
		if perceived < minf(distance, nearest):
			return _pointed(cell, _perceived_in(cell))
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
	for parts: Array[AABB] in [terrain.standing_in(cell), _perceived_in(cell), _flight_in(cell)]:
		if not parts.is_empty():
			things.append(parts)
	return things


## Every box standing in a cell, whichever thing it belongs to.
func standing_in(cell: Vector2i) -> Array[AABB]:
	var standing: Array[AABB] = []
	for parts: Array[AABB] in things_in(cell):
		standing.append_array(parts)
	return standing


## How far along a ray it meets the return stair drawn in `cell`, or INF.
func _flight_distance(cell: Vector2i, from: Vector3, along: Vector3) -> float:
	if cell != _return_cell:
		return INF
	var at := Transform3D(Basis(Vector3.UP, StairView.YAW.up), _stairs[cell][1])
	return _picking.distance(_return_flight, at, from, along)


## The treads of the return stair, between its rails: whichever part was pointed at, the
## character comes to stand on the flight, not on a rail or behind it.
func _flight_in(cell: Vector2i) -> Array[AABB]:
	var boxes: Array[AABB] = []
	if cell == _return_cell:
		var at := Transform3D(Basis(Vector3.UP, StairView.YAW.up), _stairs[cell][1])
		boxes.append(at * StairView.TREADS_UP)
	return boxes


func _perceived_in(cell: Vector2i) -> Array[AABB]:
	var standing: Array[AABB] = []
	if _entries.has(cell):
		var key := _shape(cell, _entries[cell])
		if not _boxes.has(key):
			_boxes[key] = Kit.feature_boxes(_entries[cell], _variant(cell), step_metres)
		for box: AABB in _boxes[key]:
			standing.append(AABB(box.position + Vector3(cell.x, 0.0, cell.y), box.size))
	return standing


func _variant(cell: Vector2i) -> int:
	return posmod(cell.x * 7 + cell.y * 13, 4)


## Names everything that decides how the thing in a cell is drawn.
func _shape(cell: Vector2i, entry: Dictionary) -> Array:
	return [entry.feature, entry.corners, _variant(cell)]


## The mesh of what stands in a cell, or null for bare land and for trees, which the terrain
## draws.
func _mesh(cell: Vector2i, entry: Dictionary) -> ArrayMesh:
	var key := _shape(cell, entry)
	if not _meshes.has(key):
		_meshes[key] = Kit.feature_mesh(entry, _variant(cell), step_metres)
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
