extends RefCounted
## What a screen point shows of the world. The drawn faces decide: whatever face lies first
## along the pointer's ray is what was pointed at, and nothing near it stands in when the ray
## misses. A creature, person or item is named only by its public handle, and only while its
## body is drawn, which is while the character sees it.

const Picking := preload("res://explore/v1_look/picking.gd")

## What `at` can name. A fallen enemy is a BODY, a living one a FOE.
const FOE := "foe"
const BODY := "body"
const ITEM := "item"
const PERSON := "person"
const SELF := "self"
const CHEST := "chest"
const SACK := "sack"
const CART := "cart"
const STAIRS := "stairs"
const GROUND := "ground"

## How far along the pointer's ray the ground is looked for [m].
const REACH := 160.0
## A thing met within this distance of the ground counts as met first [m].
const TIE := 0.0001
## The land hides a body only where it is met at least this far in front of it, so the ground a
## body rests on does not cover it [m].
const SLACK := 0.005
## Ground named by a click stays this far inside its cell, two units of the world's grid [m].
const INSIDE := 0.002
## A place named on a pointed thing stays this far inside the thing's cell [m].
const EDGE := 0.05

## The exploration view, read for what it draws now; its land is replaced on every floor.
var _view: Node3D
## Intersection trees of the rigid meshes.
var _shapes := Picking.new()


func _init(view: Node3D) -> void:
	_view = view


## {} where the ray meets nothing, otherwise {kind, point} with `point` on the ground in scene
## units, and: `id` for a FOE, BODY, ITEM, PERSON, CHEST, SACK or CART, `kind_key` for the creatures, `name`
## for an ITEM or PERSON, `way` for STAIRS, as WorldPort tells kinds of them, `cell` for GROUND: that of the ground, or of what
## was met standing on it.
func at(screen: Vector2) -> Dictionary:
	var camera: Camera3D = _view.camera
	var from := camera.project_position(screen, camera.near)
	var along := camera.project_ray_normal(screen)
	var body := _first_body(from, along)
	var land := _follow(from, along, REACH if body.is_empty() else body.along - SLACK)
	if land.is_empty():
		return body.get("target", {})
	if land.buried:
		return {}
	var stair := _stair_in(land.cell)
	if not stair.is_empty():
		return stair
	return {"kind": GROUND, "point": _place(land, from, along), "cell": land.cell}


## The place a click on a screen point names. Where the pointer meets something standing on
## the ground before the ground itself, the place lies on that thing, at its nearest point to
## the player: the world walks onto what can be walked on and stops beside what cannot, on the
## near side; otherwise the place is the ground under the pointer. The ground, trees and rock
## are the terrain's, which below ground holds only what the character has seen: the rest is
## level and empty to the pointer, rock or not. Of what has to be perceived only the reported
## things are in the way, so a click names nothing the character has not seen. Outside the land
## the ground counts as level with the player. The pointer starts where drawing does, on the near
## plane: what is cut away in front of it is not in the way. INF when the ray meets nothing
## within reach, or starts under the ground (the camera has been pushed into a slope).
func ground(screen: Vector2) -> Vector3:
	var camera: Camera3D = _view.camera
	var from := camera.project_position(screen, camera.near)
	var along := camera.project_ray_normal(screen)
	var land := _follow(from, along, REACH)
	return Vector3.INF if land.is_empty() or land.buried else _place(land, from, along)


## What of the land is drawn between two points, as `_follow` tells it, or {}.
func land_between(from: Vector3, to: Vector3) -> Dictionary:
	return _follow(from, from.direction_to(to), from.distance_to(to))


## The first body along the ray: {along, target}, or {}. The player's own figure counts, since
## it covers what is behind it.
func _first_body(from: Vector3, along: Vector3) -> Dictionary:
	var best := {}
	for candidate: Array in _bodies():
		for part: MeshInstance3D in _parts(candidate[0]):
			var met := _met(part, from, along)
			if met < best.get("along", INF):
				best = {"along": met, "target": candidate[1]}
	return best


## The body that is drawn now of what the player sees as `id`: {parts, target}, with the target a
## click on it names, or {}.
func body_of(id: int) -> Dictionary:
	for candidate: Array in _bodies():
		if candidate[1].get("id", 0) == id:
			return {"parts": _parts(candidate[0]), "target": candidate[1]}
	return {}


## Every body drawn now as [its node, the target it names].
func _bodies() -> Array[Array]:
	var port: RefCounted = _view.port
	var found: Array[Array] = []
	for row: Dictionary in port.objects.get("combatants", []):
		var drawn: Node3D = _view.combat.creatures.get(row.observed_id) if row.observed_id > 0 else null
		if drawn != null:
			found.append([drawn, {"kind": BODY if row.phase == "fallen" else FOE,
				"id": row.observed_id, "kind_key": row.kind, "point": port.point(row.position, 0)}])
	for rows: Array in [[port.objects.items, ITEM], [port.objects.residents, PERSON]]:
		for row: Dictionary in rows[0]:
			var marker: Node3D = _view.objects.shown(row.observed_id)
			if row.visible and marker != null:
				found.append([marker, {"kind": rows[1], "id": row.observed_id, "name": called(rows[1], row),
					"point": port.point(row.position, 0)}])
	# None of these moves by itself, so a remembered one that is drawn is as good a target as one in sight.
	for rows: Array in [["chests", _view.chests, CHEST], ["sacks", _view.sacks, SACK], ["carts", _view.carts, CART]]:
		for row: Dictionary in port.objects.get(rows[0], []):
			var holder: Node3D = rows[1].shown(row.observed_id)
			if holder != null:
				found.append([holder, {"kind": rows[2], "id": row.observed_id, "point": port.point(row.position, 0)}])
	for way: RefCounted in _view.land.ways():
		found.append([way.node, _way(way)])
	found.append([_view.player, {"kind": SELF, "point": port.player_point()}])
	return found


## What a person or a thing on the ground is called: by its name, or from too far to tell, by what it is.
static func called(kind: StringName, row: Dictionary) -> String:
	return row.name if row.name != "" else "人" if kind == PERSON else "落ちている品"


## The selection ring lies on the ground around an item and is no part of it.
static func _parts(body: Node3D) -> Array[MeshInstance3D]:
	var parts: Array[MeshInstance3D] = []
	for node: Node in [body] + body.find_children("*", "MeshInstance3D", true, false):
		var part := node as MeshInstance3D
		if part != null and part.name != "Ring" and part.mesh != null and part.is_visible_in_tree():
			parts.append(part)
	return parts


## How far along the ray the nearest face of `part` turned to the camera lies, or INF.
func _met(part: MeshInstance3D, from: Vector3, along: Vector3) -> float:
	var inward := part.global_transform.affine_inverse()
	var local := inward.basis * along
	var skeleton := part.get_node_or_null(part.skeleton) as Skeleton3D if part.skin != null else null
	if skeleton != null:
		return _met_posed(part, skeleton, inward * from, local.normalized()) / local.length()
	return _shapes.distance(part.mesh, Transform3D.IDENTITY, inward * from, local.normalized()) / local.length()


## The same for a mesh bent by its bones, which the engine bakes only where it really draws.
static func _met_posed(part: MeshInstance3D, skeleton: Skeleton3D, from: Vector3, along: Vector3) -> float:
	var binds: Array[Transform3D] = []
	for i in part.skin.get_bind_count():
		var bone := part.skin.get_bind_bone(i)
		if bone < 0:
			bone = skeleton.find_bone(part.skin.get_bind_name(i))
		binds.append(skeleton.get_bone_global_pose(bone) * part.skin.get_bind_pose(i))
	var nearest := INF
	for surface in part.mesh.get_surface_count():
		var arrays := part.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var each := weights.size() / points.size()
		var posed := PackedVector3Array()
		posed.resize(points.size())
		for i in weights.size():
			if weights[i] > 0.0:
				posed[i / each] += binds[bones[i]] * points[i / each] * weights[i]
		var corners: Variant = arrays[Mesh.ARRAY_INDEX]
		if corners == null:
			corners = PackedInt32Array(range(posed.size()))
		for i in range(0, corners.size(), 3):
			var a := posed[corners[i]]
			var b := posed[corners[i + 1]]
			var c := posed[corners[i + 2]]
			if (b - a).cross(c - a).dot(along) > 0.0:
				var met: Variant = Geometry3D.ray_intersects_triangle(from, along, a, b, c)
				if met != null:
					nearest = minf(nearest, from.distance_to(met))
	return nearest


## The stairs that fill `cell`: an entrance the character knows, or a way off a floor below.
func _stair_in(cell: Vector2i) -> Dictionary:
	var port: RefCounted = _view.port
	for entity: Dictionary in port.snapshot.entities:
		if entity.kind == "dungeon_entrance" and entity.cell == cell:
			var out := {"kind": STAIRS, "way": port.way_in(entity), "point": port.point(entity.position, 0)}
			if entity.has("walk"):
				out.walk = entity.walk
			return out
	var way: RefCounted = _view.land.way_in(cell)
	return {} if way == null else _way(way)


func _way(way: RefCounted) -> Dictionary:
	var out := {"kind": STAIRS, "way": _view.port.way_kind(way.row), "point": way.place.origin}
	if way.row.has("walk"):
		out.walk = way.row.walk
	return out


## Walk-through destination for a clicked passage with walked steps, or INF for ordinary clicks.
func walk_target(found: Dictionary) -> Vector3:
	if found.get("kind") != STAIRS or not (found.get("walk") is Dictionary):
		return Vector3.INF
	var w: Dictionary = found.walk
	var cell := Vector2i(floori(found.point.x), floori(found.point.z))
	var dir := Vector2(w.towards)
	var unit: float = _view.port.units_per_tile()
	var past := clampf(float(w.line) / unit - 0.5 + 0.10, 0.10, 0.16)
	var pt := Vector2(cell) + Vector2(0.5, 0.5) + dir * past
	return on_ground(Vector3(pt.x, 0.0, pt.y))


## Follows the ray over the land for `reach`: {} when it meets nothing, otherwise {cell: of what
## it meets, thing: the approach boxes of what stands there, or none for the ground itself,
## along: how far the ground lies, buried: it began under the ground}. It is followed from cell
## to cell and met exactly in each, so nothing drawn is stepped over.
func _follow(from: Vector3, along: Vector3, reach: float) -> Dictionary:
	var land: Node3D = _view.land
	var cell := Vector2i(floori(from.x), floori(from.z))
	var turn := Vector2i(int(signf(along.x)), int(signf(along.z)))
	var enter := 0.0
	while enter < reach:
		# How far along the ray the next cell line lies each way; none for a way it does not go.
		var east := (cell.x + maxi(turn.x, 0) - from.x) / along.x if turn.x != 0 else INF
		var south := (cell.y + maxi(turn.y, 0) - from.z) / along.z if turn.y != 0 else INF
		var leave := minf(minf(east, south), reach)
		var met: float = land.ground_met(cell, from, along, enter, leave, _view.player.position.y)
		if enter == 0.0 and met == 0.0:
			return {"cell": cell, "thing": [] as Array[AABB], "along": 0.0, "buried": true}
		# At a tie with the ground, prefer the thing standing on it.
		var thing: Dictionary = land.pointed_in(cell, from, along, minf(met, leave) + TIE)
		if not thing.is_empty():
			return {"cell": thing.cell, "thing": thing.boxes, "along": met, "buried": false}
		if met < INF:
			return {"cell": cell, "thing": [] as Array[AABB], "along": met, "buried": false}
		if east < south:
			cell.x += turn.x
		else:
			cell.y += turn.y
		enter = leave
	return {}


func _place(land: Dictionary, from: Vector3, along: Vector3) -> Vector3:
	if not land.thing.is_empty():
		return _beside(land.thing)
	var at_ground: Vector3 = from + along * land.along
	var cell: Vector2i = land.cell
	# A wall is met on the cell's edge; the place named lies in the cell it belongs to.
	return on_ground(Vector3(clampf(at_ground.x, cell.x + INSIDE, cell.x + 1.0 - INSIDE), 0.0,
			clampf(at_ground.z, cell.y + INSIDE, cell.y + 1.0 - INSIDE)))


## The ground at the point of `thing` nearest the player, whichever of its boxes the pointer
## met: a window on the far side of a house names the same place as its near wall. Each box
## counts as far as it reaches inside the cell it stands in.
func _beside(thing: Array[AABB]) -> Vector3:
	var player: Vector3 = _view.player.position
	var here := Vector2(player.x, player.z)
	var near := Vector2.INF
	for box: AABB in thing:
		var centre := box.get_center()
		var cell := Vector2(floorf(centre.x), floorf(centre.z))
		var low := Vector2(box.position.x, box.position.z).max(cell + Vector2.ONE * EDGE)
		var high := Vector2(box.end.x, box.end.z).min(cell + Vector2.ONE * (1.0 - EDGE))
		var point := here.clamp(low, high)
		if here.distance_squared_to(point) < here.distance_squared_to(near):
			near = point
	return on_ground(Vector3(near.x, 0.0, near.y))


## The ground point straight below or above `point`.
func on_ground(point: Vector3) -> Vector3:
	return _view.land.on_ground(point, Vector3(point.x, _view.player.position.y, point.z))
