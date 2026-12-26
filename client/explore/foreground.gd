extends RefCounted
## What to draw see-through, so that a fight, a person, a chest or whatever else has a body can be
## read while it is in sight. Below ground cave/cave_field.gd tells: walls with known floor right
## behind them, and those near the camera's side of the player and of every body in sight. Above
## ground whatever stands free, be it a tree, a rock, a house or a fence, goes as a whole by one rule.
## Only what the observer sees right now asks for it, and only what the observer has seen gives way:
## it uncovers ground and bodies that are drawn already, and adds nothing to them.

const CombatView := preload("res://explore/combat_view.gd")
const Things := preload("res://explore/see_through/things.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
## Half the width kept clear for a body and its weapon or horn [m].
const HALF_WIDTH := 0.3
## Which of what things() gives are the houses.
const HOUSES := 2
## How far before an opponent its horn is looked at [m].
const HORN := 0.6


## Thins what stands in front of the bodies in sight, and brings the rest back.
static func clear(camera: Camera3D, player: Vector3, port: RefCounted, terrain: Node3D, land: Node3D, houses: Node3D, delta: float) -> void:
	SeeThrough.seen_from(camera.global_position.distance_to(camera.look + Vector3.UP * FreeCamera.TARGET_HEIGHT))
	if terrain.cave != null:
		terrain.cave.advance(deg_to_rad(camera.yaw), bodies(player, port), delta)
	else:
		var points := spots(player, port, terrain)
		var before := things(camera.global_position, points, terrain, land, houses)
		terrain.thin(before[0], delta)
		land.thin(before[1], delta)
		houses.thin(before[2], delta)


## Where the player and every body near them in sight stand, exactly: a wall goes down by as much as
## one of them comes nearer, so a cell would not do.
static func bodies(player: Vector3, port: RefCounted) -> Array[Vector2]:
	var found: Array[Vector2] = [Vector2(player.x, player.z)]
	for row in _in_sight(port):
		var at: Vector3 = port.point(row.position, 0)
		found.append(Vector2(at.x, at.z))
	return found


## Every body near the observer that it sees right now, but its own: people, opponents, chests, sacks,
## carts and whatever the world comes to tell of beside them. Only what lies on the ground is too
## small to be one.
static func _in_sight(port: RefCounted) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for kind: String in port.objects:
		var rows: Variant = port.objects[kind]
		if kind == "items" or not rows is Array:
			continue
		for row: Variant in rows:
			if kind == "combatants" and (CombatView.problem(row) != "" or row.observed_id == 0):
				continue
			# What is part of a wall has no body before it.
			if row.get("visible", kind == "combatants") and row.get("blocks", true) and port.is_near(row.position):
				found.append(row)
	return found


## Ground points to keep in view: the player's feet, every body in sight, and before one that
## fights its horn.
static func spots(player: Vector3, port: RefCounted, terrain: Node3D) -> Array[Vector3]:
	var found: Array[Vector3] = [player]
	for row in _in_sight(port):
		var at: Vector3 = port.point(row.position, 0)
		at.y = terrain.height(at)
		if not at.is_finite():
			continue
		found.append(at)
		if not row.has("phase"):
			continue
		var horn := at + Vector3(sin(row.heading), 0.0, cos(row.heading)) * HORN
		horn.y = terrain.height(horn)
		if horn.is_finite():
			found.append(horn)
	return found


## The cells of what stands free and hides some of a body at any of `points` from `eye`, as
## [of those the terrain draws, of those the land view draws, of the houses]. A thing is judged as a whole, by its
## drawn shape and nothing else, and at any distance: from low down it hides a body far behind it.
## The terrain also draws trees nobody has seen; they stay as they are. Of a house only what was seen
## of it is told, so all of it gives way.
static func things(eye: Vector3, points: Array[Vector3], terrain: Node3D, land: Node3D, houses: Node3D) -> Array[Dictionary]:
	var sources: Array[Node3D] = [terrain, land, houses]
	var found: Array[Dictionary] = [{}, {}, {}]
	for point in points:
		# A thing that reaches over many cells is asked once.
		var asked := {}
		var flat := Vector2(eye.x - point.x, eye.z - point.z)
		var far := flat.length()
		if far < HALF_WIDTH:
			continue
		var way := flat / far
		# Row by row along the longer side of the line, the cells from which something reaches into
		# the band to the eye.
		var along := Vector2i.RIGHT if absf(way.x) >= absf(way.y) else Vector2i.DOWN
		var across := Vector2i.ONE - along
		var lean := way.dot(across) / way.dot(along)
		var wide := (HALF_WIDTH + Things.OVERHANG) / absf(way.dot(along)) + absf(lean) * 0.5
		var from := Vector2(point.x, point.z)
		var start := floori(from.dot(along))
		for i in absi(floori(Vector2(eye.x, eye.z).dot(along)) - start) + 1:
			var row := start + i * int(signf(way.dot(along)))
			var middle := from.dot(across) + lean * (row + 0.5 - from.dot(along))
			for column in range(floori(middle - wide), floori(middle + wide) + 1):
				var cell := along * row + across * column
				var seen: bool = land.has_seen(cell)
				for source in sources.size():
					if found[source].has(cell) or not (seen or source == HOUSES):
						continue
					var thing: Things.Standing = sources[source].standing(cell)
					if thing == null or asked.has(thing) or found[source].has(thing.cell):
						continue
					asked[thing] = true
					# Keep a cave mouth's rock solid while the body is inside its own cell viewed
					# from the open front (+Z); ordinary stone entrances and viewing from behind
					# still thin so nothing hides the hero.
					if source == 1 and land.is_cave_stair(thing.cell) and Vector2i(floori(point.x), floori(point.z)) == thing.cell and eye.z > point.z + 0.1:
						continue
					if thing.hides(point, eye, HALF_WIDTH):
						found[source][thing.cell] = true
	return found
