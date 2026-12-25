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
## Read when the first building is told of: a game without one does without it.
const EXTERIOR := "res://exterior/exterior.gd"
## So near nothing may be missing, nor come up out of nothing [m from the character to its walls].
const NEAR := 4.0
## At an arrival nothing is shown yet, so more can be waited for: about what the screen shows.
const ARRIVAL := 12.0


class House extends Node3D:
	## As the world told of it last.
	var row: Dictionary
	var outside: Node3D
	var thing: Things.Standing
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
## By the north-west corner of its rows, which no two share.
var _houses: Dictionary[Vector2i, House] = {}
var _by_cell: Dictionary[Vector2i, House] = {}
## What the world told of those still to be made.
var _waiting: Dictionary[Vector2i, Dictionary] = {}
var _job: Job
var _started := false
var _things := Things.new()


## Takes the buildings that are new or not as they were, as world_port.gd buildings() tells of them.
## `hero` is where the character stands.
func refresh(told: Array, hero: Vector3, delta: float) -> void:
	for row: Dictionary in told:
		var house := _houses.get(row.at) as House
		if house != null and not _waiting.has(row.at) and _same(house.row, row):
			_look(house, row)
		else:
			_waiting[row.at] = row
	_make(hero, NEAR if _started else ARRIVAL)
	for house: House in _houses.values():
		_fade(house, maxf(delta, 0.0))
	_started = true


## Whether two rows show the same outside.
static func _same(one: Dictionary, other: Dictionary) -> bool:
	return ["storeys", "look", "fires", "height"].all(func(what: String) -> bool: return one.get(what) == other.get(what))


## Sets the thread to work on the nearest house, and takes what it has done. While one that is still
## missing is nearer than `near`, it is waited for.
func _make(hero: Vector3, near: float) -> void:
	while not _waiting.is_empty():
		var next: Vector2i = _waiting.keys()[0]
		for at in _waiting:
			if _away(_waiting[at], hero) < _away(_waiting[next], hero):
				next = at
		if _job == null:
			_job = Job.new()
			_job.row = _waiting[next]
			_job.task = WorkerThreadPool.add_task(_job.run, false, "a house")
		if not WorkerThreadPool.is_task_completed(_job.task) and _away(_waiting[next], hero) >= near:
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
	var house := House.new()
	var before := _houses.get(at) as House
	house.name = "House_%d_%d" % [at.x, at.y]
	house.position = Vector3(at.x, job.row.height * step_metres, at.y)
	house.outside = load(EXTERIOR).stand(job.drawn)
	house.add_child(house.outside)
	house.row = job.row
	house.memory = 0.0 if job.row.visible else 1.0
	# At an arrival all is there at once, and one that is made anew goes on as it was.
	house.shown = 0.0 if _started else LandView.REVEAL
	if before != null:
		house.shown = before.shown
		house.row = before.row
		house.memory = before.memory
		house.start = before.start
		house.age = before.age
		_drop(before)
	add_child(house)
	_houses[at] = house
	var paints: Array[Material] = []
	paints.assign(job.paints.map(load(EXTERIOR).paint_of))
	house.thing = _standing_of(house, Form.new(job.parts, paints), cells_of(job.row))
	_look(house, job.row)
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
	thing.meet = func(_mesh: Mesh) -> void: pass
	for cell in cells:
		_by_cell[cell] = house
	terrain.clear_meadow(cells)
	return thing


func _drop(house: House) -> void:
	for cell in cells_of(house.row):
		_by_cell.erase(cell)
	_houses.erase(house.row.at)
	house.free()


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


## Draws what stands in `cells` see-through and brings all else back.
func thin(cells: Dictionary, delta: float) -> void:
	_things.advance(cells, standing, delta)


func _exit_tree() -> void:
	if _job != null:
		_job.end()
		_job = null
