extends RefCounted
## Which rock to draw low and which trees see-through, so that a fight, a chest, a sack or a cart in
## sight can be read. Below ground cave/cave_field.gd tells: walls with known floor right behind
## them, and those near the camera's side of the player and of every opponent, chest, sack and cart
## in sight. Above ground an outcrop is no room's wall: the cells are those the lines from the
## camera to those bodies pass through below the rock's top. A tree goes as a whole.
## Only what the observer sees right now asks for it, and only rock and trees the observer has seen
## give way: it uncovers ground and bodies that are drawn already, and adds nothing to them.

const CombatView := preload("res://explore/combat_view.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
## Half the width kept clear for a body and its weapon or horn [m].
const HALF_WIDTH := 0.3
## Rock further than this in front of a body stays whole, however low the camera is tilted:
## v1's two cells, corner to corner [m].
const REACH := 2.8
## How far before an opponent its horn is looked at [m].
const HORN := 0.6


## Lowers what stands in front of the bodies in sight, and lets the rest rise.
static func clear(camera: Camera3D, player: Vector3, port: RefCounted, terrain: Node3D, land: Node3D, delta: float) -> void:
	if terrain.cave != null:
		terrain.cave.advance(deg_to_rad(camera.yaw), bodies(player, port), delta)
	else:
		var points := spots(player, port, terrain)
		terrain.sink(cells(camera.global_position, points, terrain, land), delta)
		terrain.thin(trees(camera.global_position, points, terrain, land), delta)


## Where the player and every opponent, chest, sack and cart in sight stand, exactly: a wall goes down
## by as much as one of them comes nearer, so a cell would not do.
static func bodies(player: Vector3, port: RefCounted) -> Array[Vector2]:
	var found: Array[Vector2] = [Vector2(player.x, player.z)]
	for row in _in_sight(port):
		var at: Vector3 = port.point(row.position, 0)
		found.append(Vector2(at.x, at.z))
	for at in _holders(port):
		found.append(Vector2(at.x, at.z))
	return found


static func _in_sight(port: RefCounted) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var rows: Variant = port.objects.get("combatants")
	for row: Variant in rows if rows is Array else []:
		if CombatView.problem(row) == "" and row.observed_id != 0 and row.get("visible", true):
			found.append(row)
	return found


## Chests, sacks and carts.
static func _holders(port: RefCounted) -> Array[Vector3]:
	var found: Array[Vector3] = []
	for list: String in ["chests", "sacks", "carts"]:
		for row: Dictionary in port.objects.get(list, []):
			if row.visible:
				found.append(port.point(row.position, 0))
	return found


## Ground points to keep in view: the player's feet, every chest, sack and cart in sight, and for every
## opponent in sight its body and its horn.
static func spots(player: Vector3, port: RefCounted, terrain: Node3D) -> Array[Vector3]:
	var found: Array[Vector3] = [player]
	for holder in _holders(port):
		holder.y = terrain.height(holder)
		found.append(holder)
	for row in _in_sight(port):
		var at: Vector3 = port.point(row.position, 0)
		var ahead := Vector3(sin(row.heading), 0.0, cos(row.heading))
		for reach: float in [0.0, HORN]:
			var point := at + ahead * reach
			point.y = terrain.height(point)
			# Past the rock a horn runs into there is nothing more to show.
			if not point.is_finite() or terrain.rock_top(_cell(point)) > -INF:
				break
			found.append(point)
	return found


## Cells of seen rock between `eye` and any of `spots`.
static func cells(eye: Vector3, points: Array[Vector3], terrain: Node3D, land: Node3D) -> Dictionary:
	var found := {}
	for point in points:
		var away := Vector3(eye.x - point.x, 0.0, eye.z - point.z)
		if away.length() < HALF_WIDTH:
			continue
		var side := away.normalized().cross(Vector3.UP) * HALF_WIDTH
		for shift: float in [-1.0, 0.0, 1.0]:
			_follow(point + side * shift, eye + side * shift, terrain, land, found)
	return found


## The cells of the seen trees that hide some of a body at any of `points` from `eye`. A tree is
## judged as a whole, by how far it reaches; from low down one hides a body from many cells off.
static func trees(eye: Vector3, points: Array[Vector3], terrain: Node3D, land: Node3D) -> Dictionary:
	var found := {}
	for point in points:
		var flat := Vector2(eye.x - point.x, eye.z - point.z)
		var far := flat.length()
		if far < HALF_WIDTH:
			continue
		var way := flat / far
		var rise := (eye.y - point.y) / far
		# Row by row along the longer side of the line, the cells near enough to it.
		var along := Vector2i.RIGHT if absf(way.x) >= absf(way.y) else Vector2i.DOWN
		var across := Vector2i.ONE - along
		var pace := way.dot(along)
		var wide := (HALF_WIDTH + Kit.widest()) / absf(pace)
		var from := Vector2(point.x, point.z)
		var start := floori(from.dot(along))
		for i in absi(floori(Vector2(eye.x, eye.z).dot(along)) - start) + 1:
			var row := start + i * int(signf(pace))
			var middle := from.dot(across) + way.dot(across) * (row + 0.5 - from.dot(along)) / pace
			for column in range(floori(middle - wide), floori(middle + wide) + 1):
				var cell := along * row + across * column
				var tree: Dictionary = {} if found.has(cell) else terrain.tree(cell)
				if tree.is_empty():
					continue
				var off := Vector2(tree.at.x, tree.at.z) - from
				var ahead := off.dot(way)
				if ahead > 0.0 and ahead < far and absf(off.cross(way)) < tree.reach + HALF_WIDTH \
						and tree.top > point.y + rise * maxf(ahead - tree.reach, 0.0) and land.has_seen(cell):
					found[cell] = true
	return found


## Walks the cells under the line from the ground at `from` up to `eye`.
static func _follow(from: Vector3, eye: Vector3, terrain: Node3D, land: Node3D, found: Dictionary) -> void:
	var flat := Vector2(eye.x - from.x, eye.z - from.z)
	var way := flat.normalized()
	var rise := (eye.y - from.y) / flat.length()
	var cell := _cell(from)
	# The body's edge reaches into rock beside it, which is not in front of it.
	if terrain.rock_top(cell) > -INF:
		return
	var turn := Vector2i(int(signf(way.x)), int(signf(way.y)))
	while true:
		var east := (cell.x + maxi(turn.x, 0) - from.x) / way.x if turn.x != 0 else INF
		var south := (cell.y + maxi(turn.y, 0) - from.z) / way.y if turn.y != 0 else INF
		var gone := minf(east, south)
		if gone >= minf(REACH, flat.length()):
			return
		if east < south:
			cell.x += turn.x
		else:
			cell.y += turn.y
		if land.has_seen(cell) and terrain.rock_top(cell) > from.y + rise * gone:
			found[cell] = true


static func _cell(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x), floori(point.z))
