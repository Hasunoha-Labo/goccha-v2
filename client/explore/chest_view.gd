extends Node3D
## The chests the character knows of, each where and as it last saw it: shut, or standing open
## for good. One out of sight keeps its shape under the filter of remembered things, since it
## never moves; what may have changed meanwhile is not told. Nothing here says what is in one:
## all shut chests are drawn alike, and so are all open ones.
##
## The lid turns only for a chest this character has just opened (`lift`), and only by the time
## the world runs. One that was found open, or stood open when a journey was resumed or a floor
## entered again, is drawn open at once, without a motion or a sound.
##
## One that leaves its cell free is part of a wall: the wall draws it, and what is drawn here is
## its lid from the moment it is taken off, which ends leaning before the wall.

const LandView := preload("res://explore/land_view.gd")
const Shelf := preload("res://explore/shelf_front.gd")
const BODY := preload("res://assets/v2/props/chest_body.glb")
const LID := preload("res://assets/v2/props/chest_lid.glb")

## tools/art/chest.py draws both on one grid of 1/32 m: the lid turns about the back edge of
## the rim, and the middle of its front edge is where a hand takes it.
const HINGE := Vector3(0.0, 9.0 / 32.0, -7.0 / 32.0)
const EDGE := Vector3(0.0, 1.0 / 32.0, 14.5 / 32.0)
## How far before the middle of its cell it is drawn, still inside the cell [m]. A body can come
## no nearer than the cell's edge, and an arm is short.
const FORWARD := 0.24
## How far the lid leans back when open [degrees], and how long it takes [s].
const OPEN := 105.0
const LIFT_SECONDS := 0.45
## How far it goes beyond that before it comes to rest, as a share of the turn.
const REBOUND := 0.7

## The lid the character lifted has come to rest.
signal lifted(id: int)


class Chest extends Node3D:
	var lid := Node3D.new()
	var parts: Array[MeshInstance3D] = []
	## What it is where a wall draws it, else null.
	var shelf: Shelf
	var open := false
	## The lid's turn so far, 0 to 1, and whether it is turning.
	var turn := 0.0
	var turning := false
	## How much it looks remembered, 0 to 1.
	var memory := 0.0


var _chests: Dictionary[int, Chest] = {}
## Openings that begin with the next observation: chest id -> [hero, touched].
var _due := {}


## Shows `port.objects.chests` as of this frame and moves on what is moving.
func refresh(port: RefCounted, terrain: Node3D, real_delta: float) -> void:
	var present := {}
	for row: Dictionary in port.objects.get("chests", []):
		var id: int = row.observed_id
		present[id] = true
		var chest := _chests.get(id) as Chest
		var fresh := chest == null
		if fresh:
			chest = _make(id) if row.blocks else _make_shelf(id)
		if row.opened and not chest.open:
			chest.open = true
			chest.turn = 1.0
		if chest.shelf != null:
			chest.shelf.refresh(row, port, terrain)
			_pose(chest)
			continue
		var point: Vector3 = port.point(row.position, 0) + Vector3(sin(row.heading), 0.0, cos(row.heading)) * FORWARD
		point.y = terrain.height(point)
		chest.position = point
		chest.rotation.y = row.heading
		_pose(chest)
		var target := 0.0 if row.visible else 1.0
		_fade(chest, target if fresh else move_toward(chest.memory, target, real_delta / LandView.DIM))
	for id: int in _chests.keys():
		if not present.has(id):
			_chests[id].free()
			_chests.erase(id)
	if not port.paused:
		for id: int in _due.keys():
			_begin(id, _due[id][0], _due[id][1])
		_due.clear()
		_advance(maxf(real_delta, 0.0))


## The character opens chest `id`, which the world has just taken. Once it is seen to stand,
## `hero` reaches for the lid if it is free to, and the lid turns when the hand is there;
## otherwise it turns at once. `touched` is called as it begins to turn.
func lift(id: int, hero: Node3D, touched: Callable) -> void:
	var chest := _chests.get(id) as Chest
	if chest != null and not chest.open:
		chest.open = true
		_due[id] = [hero, touched]


func _begin(id: int, hero: Node3D, touched: Callable) -> void:
	# By id: the chest may be gone, or be another drawing of it, by the time the hand is there.
	var begin := func() -> void:
		var there := _chests.get(id) as Chest
		if there != null and there.open and not there.turning and there.turn == 0.0:
			there.turning = true
			touched.call()
	var edge := func() -> Vector3:
		var there := _chests.get(id) as Chest
		if there == null:
			return Vector3.INF
		return there.shelf.edge() if there.shelf != null else there.lid.global_transform * EDGE
	if not hero.has_method("reach") or not hero.reach(edge, begin):
		begin.call()


## Ends every motion where it leads to: the world shown is another one, or an earlier moment.
func interrupt() -> void:
	for id: int in _chests:
		_chests[id].free()
	_chests.clear()
	_due.clear()


## What is drawn of chest `id`, or null.
func shown(id: int) -> Node3D:
	return _chests.get(id)


## Every chest drawn that stands by itself, whether in sight or remembered.
func standing() -> Array:
	return _chests.values().filter(func(chest: Chest) -> bool: return chest.shelf == null)


## How far the lid of `id` is up, 0 to 1, for checks; -1 for none.
func raised(id: int) -> float:
	if not _chests.has(id):
		return -1.0
	var chest := _chests[id]
	return chest.turn if chest.shelf != null else -rad_to_deg(chest.lid.rotation.x) / OPEN


func _advance(delta: float) -> void:
	var risen: Array[int] = []
	for id: int in _chests:
		var chest := _chests[id]
		if not chest.turning:
			continue
		chest.turn = minf(chest.turn + delta / LIFT_SECONDS, 1.0)
		chest.turning = chest.turn < 1.0
		_pose(chest)
		if not chest.turning:
			risen.append(id)
	for id in risen:
		lifted.emit(id)


static func _pose(chest: Chest) -> void:
	if chest.shelf != null:
		chest.shelf.pose(chest.turn)
		return
	# It starts with the hand's pull, runs on past upright and settles back against its hinge.
	var left := chest.turn - 1.0
	var share := 1.0 + (REBOUND + 1.0) * left * left * left + REBOUND * left * left
	chest.lid.rotation.x = -deg_to_rad(OPEN) * share


## Only a change is written: at rest the dark of the floor may lie over a chest in sight.
static func _fade(chest: Chest, memory: float) -> void:
	if memory == chest.memory:
		return
	chest.memory = memory
	var filter := LandView._filter(memory)
	for part in chest.parts:
		part.material_overlay = filter


func _make_shelf(id: int) -> Chest:
	var chest := Chest.new()
	chest.name = "Shelf%d" % id
	chest.shelf = Shelf.new()
	chest.add_child(chest.shelf)
	add_child(chest)
	_chests[id] = chest
	return chest


func _make(id: int) -> Chest:
	var chest := Chest.new()
	chest.name = "Chest%d" % id
	chest.lid.name = "Lid"
	chest.lid.position = HINGE
	chest.add_child(BODY.instantiate())
	chest.lid.add_child(LID.instantiate())
	chest.add_child(chest.lid)
	for part: Node in chest.find_children("*", "MeshInstance3D", true, false):
		chest.parts.append(part)
	add_child(chest)
	_chests[id] = chest
	return chest
