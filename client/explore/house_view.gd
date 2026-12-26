extends Node3D
## The buildings the character knows of, each as it last saw its outside, one node a building.
##
## One that stands before the character is seen through as a whole. Nothing of its inside is drawn,
## whether or not it was ever seen: the ground goes on under it (the owner's choice, #240).
##
## To make one takes longer than a frame lasts, so a thread does it, one house at a time and the
## nearest first. Until then its ground is bare, and then it comes into view as all else does that is
## newly seen. One that is near the character already is waited for.

const LandView := preload("res://explore/land_view.gd")
const Things := preload("res://explore/see_through/things.gd")
const Form := preload("res://explore/see_through/form.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
## Read when the first building is told of: a game without one does without it.
const EXTERIOR := "res://exterior/exterior.gd"
## So near nothing may be missing, nor come up out of nothing [m from the character to its walls].
const NEAR := 4.0
## At an arrival nothing is shown yet, so more can be waited for: about what the screen shows.
const ARRIVAL := 12.0
## Maximum built exteriors kept across scene reloads, stair crossings and rescues.
const CACHE_LIMIT := 64

static var _cache: Dictionary[String, Array] = {}


class House extends Node3D:
	## As the world told of it last.
	var row: Dictionary
	var outside: Node3D
	var thing: Things.Standing
	## What the pointer meets of it: all of it, or nothing while it is seen through.
	var met: Mesh
	## How much it looks remembered, 0 to 1: now, and when it last came into sight or went out of it.
	var memory := 0.0
	var start := 0.0
	## How long ago that was, and for how long it has been coming into view [s].
	var age := INF
	var shown := 0.0


## One house on its way.
class Job:
	var row: Dictionary
	var task := -1
	var drawn: RefCounted
	var parts: Form.Parts
	var paints: Array

	func run() -> void:
		drawn = load(EXTERIOR).draw(row)
		if drawn == null:
			return
		var surfaces: Array[Array] = drawn.surfaces()
		paints = surfaces.map(func(surface: Array) -> Array: return surface[1])
		parts = Form.parted(surfaces.map(func(surface: Array) -> Array: return surface[0]), 0.0, true)

	func end() -> void:
		WorkerThreadPool.wait_for_task_completion(task)


var step_metres := 0.3
## Draws the ground; set before the first building is told of.
var terrain: Node3D
## When true, waits for every queued house on the frame it is told of (for deterministic whole-screen tests).
var synchronous := false
## By the north-west corner of its rows, which no two share.
var _houses: Dictionary[Vector2i, House] = {}
var _by_cell: Dictionary[Vector2i, House] = {}
## Every cell covered by a building told by the world, whether its mesh stands or is still being
## made: cell -> row.at, and each building's last-told cells by row.at.
var _covered: Dictionary[Vector2i, Vector2i] = {}
var _known_cells: Dictionary[Vector2i, Array] = {}
## What of which house is over a cell, eaves over the ground beside it included: [house, box].
var _over: Dictionary[Vector2i, Array] = {}
## What the world told of those still to be made.
var _waiting: Dictionary[Vector2i, Dictionary] = {}
## Houses already known at arrival, so cold and warm caches place them alike.
var _at_arrival: Dictionary[Vector2i, bool] = {}
var _job: Job
var _started := false
var _things := Things.new()
var _picking := Kit.Picking.new()


## Records which cells the buildings in `told` cover, before land_view.gd draws the same frame.
func note(told: Array) -> void:
	for row: Dictionary in told:
		var at: Vector2i = row.at
		var cells := cells_of(row)
		if _known_cells.get(at) == cells:
			continue
		for old: Vector2i in _known_cells.get(at, []):
			if _covered.get(old) == at:
				_covered.erase(old)
		_known_cells[at] = cells
		for cell in cells:
			_covered[cell] = at


## Whether a building told by the world covers `cell`, whether its mesh stands or is still being made.
func covers(cell: Vector2i) -> bool:
	return _covered.has(cell)


## Takes the buildings that are new or not as they were, as world_port.gd buildings() tells of them.
## `hero` is where the character stands.
func refresh(told: Array, hero: Vector3, delta: float) -> void:
	note(told)
	for row: Dictionary in told:
		var house := _houses.get(row.at) as House
		if house != null and not _waiting.has(row.at) and _same(house.row, row):
			_look(house, row)
		else:
			if not _started:
				_at_arrival[row.at] = true
			_waiting[row.at] = row
	_make(hero, NEAR if _started else ARRIVAL)
	for house: House in _houses.values():
		_fade(house, maxf(delta, 0.0))
	_started = true


## Whether two rows show the same outside.
static func _same(one: Dictionary, other: Dictionary) -> bool:
	return ["storeys", "look", "fires", "height"].all(func(what: String) -> bool: return one.get(what) == other.get(what))


static func _cache_key(row: Dictionary) -> String:
	return JSON.stringify([row.storeys, row.look, row.get("fires", [])])


## Sets the thread to work on the nearest house, and takes what it has done. While one that is still
## missing is nearer than `near`, it is waited for.
func _make(hero: Vector3, near: float) -> void:
	while not _waiting.is_empty():
		var next: Vector2i = _waiting.keys()[0]
		for at in _waiting:
			if _away(_waiting[at], hero) < _away(_waiting[next], hero):
				next = at
		if _job == null:
			var key := _cache_key(_waiting[next])
			if _cache.has(key):
				var row: Dictionary = _waiting[next]
				_waiting.erase(next)
				var cached: Array = _cache[key]
				_place(row, load(EXTERIOR).Outside.new(cached[0], cached[1]), cached[2])
				continue
			_job = Job.new()
			_job.row = _waiting[next]
			_job.task = WorkerThreadPool.add_task(_job.run, false, "a house")
		if not synchronous and not WorkerThreadPool.is_task_completed(_job.task) and _away(_waiting[next], hero) >= near:
			return
		_finish()


## Stands the house at hand, once it is ready.
func _finish() -> void:
	var job := _job
	job.end()
	_job = null
	var at: Vector2i = job.row.at
	# Told meanwhile that it looks otherwise, it is made again.
	if _same(_waiting[at], job.row):
		job.row = _waiting[at]
		_waiting.erase(at)
	if job.drawn == null:
		return
	var exterior: GDScript = load(EXTERIOR)
	var outside: Node3D = exterior.stand(job.drawn)
	var paints: Array[Material] = []
	paints.assign(job.paints.map(exterior.paint_of))
	var form := Form.new(job.parts, paints)
	var key := _cache_key(job.row)
	if not _cache.has(key):
		if _cache.size() >= CACHE_LIMIT:
			_cache.erase(_cache.keys()[0])
		var meshes: Array[ArrayMesh] = []
		for body: MeshInstance3D in outside.bodies:
			meshes.append(body.mesh)
		_cache[key] = [meshes, outside.shade.mesh, form]
	_place(job.row, outside, form)


func _place(row: Dictionary, outside: Node3D, form: Form) -> void:
	var at: Vector2i = row.at
	var house := House.new()
	var before := _houses.get(at) as House
	house.name = "House_%d_%d" % [at.x, at.y]
	house.position = Vector3(at.x, row.height * step_metres, at.y)
	house.outside = outside
	house.add_child(house.outside)
	house.row = row
	house.memory = 0.0 if row.visible else 1.0
	# At an arrival all is there at once, and one that is made anew goes on as it was.
	var arrival := _at_arrival.erase(at)
	house.shown = LandView.REVEAL if not _started or arrival else 0.0
	if before != null:
		house.shown = before.shown
		house.row = before.row
		house.memory = before.memory
		house.start = before.start
		house.age = before.age
		_drop(before)
	add_child(house)
	_houses[at] = house
	house.thing = _standing_of(house, form, cells_of(row))
	_look(house, row)
	_fade(house, 0.0)


func _standing_of(house: House, form: Form, cells: Array[Vector2i]) -> Things.Standing:
	var thing := Things.Standing.new()
	thing.cell = cells[0]
	# What it casts its shadow with is its whole shape, only plainer.
	thing.whole = house.outside.shade.mesh
	thing.form = form
	thing.place = Transform3D(Basis.IDENTITY, house.position)
	thing.holder = house
	thing.take_out = func(out: bool) -> void:
		for body: MeshInstance3D in house.outside.bodies:
			body.layers = 0 if out else 1
		house.outside.shade.visible = not out
	house.met = thing.whole
	thing.meet = func(mesh: Mesh) -> void: house.met = mesh
	for cell in cells:
		_by_cell[cell] = house
	for box in form.boxes:
		var placed: AABB = thing.place * box
		for cell in _under(placed):
			_over.get_or_add(cell, []).append([house, placed])
	terrain.clear_meadow(cells)
	return thing


func _drop(house: House) -> void:
	for cell in cells_of(house.row):
		_by_cell.erase(cell)
	for box in house.thing.form.boxes:
		for cell in _under(house.thing.place * box):
			_over[cell] = _over[cell].filter(func(entry: Array) -> bool: return entry[0] != house)
	_houses.erase(house.row.at)
	house.free()


static func _under(box: AABB) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in range(floori(box.position.z), ceili(box.end.z)):
		for x in range(floori(box.position.x), ceili(box.end.x)):
			cells.append(Vector2i(x, y))
	return cells


## What the houses fill of `cell`, each square metre up to its own top.
func standing_in(cell: Vector2i) -> Array[AABB]:
	var boxes: Array[AABB] = []
	for entry: Array in _over.get(cell, []):
		var box: AABB = entry[1]
		var low := Vector2(box.position.x, box.position.z).max(Vector2(cell))
		var high := Vector2(box.end.x, box.end.z).min(Vector2(cell + Vector2i.ONE))
		boxes.append(AABB(Vector3(low.x, box.position.y, low.y), Vector3(high.x - low.x, box.size.y, high.y - low.y)))
	return boxes


## The cells of the land a building stands on, row by row.
static func cells_of(row: Dictionary) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	var rows: Array = row.storeys[0].rows
	for y in rows.size():
		for x: int in rows[y].length():
			if rows[y][x] != "_":
				found.append(row.at + Vector2i(x, y))
	return found


static func _away(row: Dictionary, hero: Vector3) -> float:
	var rows: Array = row.storeys[0].rows
	var from := Vector2(row.at)
	var to := from + Vector2(rows[0].length(), rows.size())
	var flat := Vector2(hero.x, hero.z)
	return flat.distance_to(flat.clamp(from, to))


## What may change of a house that stands: whether it is in sight.
func _look(house: House, row: Dictionary) -> void:
	if row.visible != house.row.visible:
		house.start = house.memory
		house.age = 0.0
	house.row = row


func _fade(house: House, delta: float) -> void:
	var turned := LandView.turned(house.age, house.row.visible)
	if delta > 0.0 and turned >= 1.0 and house.shown >= LandView.REVEAL:
		return
	house.age += delta
	house.shown += delta
	house.memory = lerpf(house.start, 0.0 if house.row.visible else 1.0, LandView.turned(house.age, house.row.visible))
	house.thing.memory = house.memory
	house.thing.overlay = LandView._filter(house.memory)
	for body: MeshInstance3D in house.outside.bodies:
		body.material_overlay = house.thing.overlay
		LandView._cover(body, smoothstep(0.0, LandView.REVEAL, house.shown))


## What stands in `cell`, or null for nothing, and for what is still coming into view.
func standing(cell: Vector2i) -> Things.Standing:
	var house := _by_cell.get(cell) as House
	return house.thing if house != null and house.shown >= LandView.REVEAL else null


## The building over `cell`, be it only with its eaves, if a ray meets what is drawn of it nearer than
## `limit`, as land_view.gd pointed_in() tells of a thing: {boxes: the ground it takes, cell by cell, cell:
## one of its own}.
func pointed_in(cell: Vector2i, from: Vector3, along: Vector3, limit: float) -> Dictionary:
	var asked: Array[House] = []
	var nearest: House
	for entry: Array in _over.get(cell, []):
		var house: House = entry[0]
		# Seen through, a house has nothing left to meet: the pointer goes for what shows there.
		if house in asked or house.met.get_surface_count() == 0:
			continue
		asked.append(house)
		var met := _picking.distance(house.met, house.global_transform, from, along)
		if met < limit:
			limit = met
			nearest = house
	if nearest == null:
		return {}
	var boxes: Array[AABB] = []
	for taken in cells_of(nearest.row):
		boxes.append(AABB(Vector3(taken.x, nearest.position.y, taken.y), Vector3.ONE))
	return {"boxes": boxes, "cell": cell if _by_cell.get(cell) == nearest else nearest.thing.cell, "along": limit}


## Draws what stands in `cells` see-through and brings all else back.
func thin(cells: Dictionary, delta: float) -> void:
	_things.advance(cells, standing, delta)


func _exit_tree() -> void:
	if _job != null:
		_job.end()
		_job = null
