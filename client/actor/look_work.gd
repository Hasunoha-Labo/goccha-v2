extends RefCounted
## The looks of composed characters, and of whoever puts on what was not worn before, worked out on worker
## threads, so that they do not hold up the frame. Only the mesh is made on the main thread, by ready() and
## worn().
##
## Work begins when a look is asked for and never ahead of it, and those who ask for the same look
## share it. A worker holds plain data only, so whoever asked may be gone before it is done.

const CharacterParts := preload("res://actor/character_parts.gd")
const Rig := preload("res://actor/rig.gd")
const WornBody := preload("res://actor/worn_body.gd")


## Looks worked out at the same time. The main thread and the workers wait for each other's memory:
## with two, a figure made meanwhile takes twice as long; with six, four to ten times.
const AT_ONCE := 2


class Work:
	var task := -1
	var composed := {}
	var surfaces := {}

	func is_done() -> bool:
		return WorkerThreadPool.is_task_completed(task)

	func wait() -> void:
		WorkerThreadPool.wait_for_task_completion(task)


## What is being worked out or waits to be taken, by the rig it is for and the look.
static var _begun: Dictionary[String, Work] = {}


## Whether show_character() can draw the look on `rig` without working it out. If not, has it worked
## out as soon as a worker is free, for whoever asks again; with `wait`, before this returns.
static func ready(rig: Rig, ids: Array, chosen: Dictionary, wait := false) -> bool:
	var key := CharacterParts.look_key(ids, chosen)
	if rig.has_mesh(key):
		return true
	ids = ids.duplicate()
	chosen = chosen.duplicate()
	var doc := _shared()
	var skinning := rig.skinning()
	var work := _done(rig.mesh_name(key), wait, func(work: Work) -> void:
		work.composed = CharacterParts.composed(ids, chosen)
		work.surfaces = WornBody.surfaces(work.composed, [], doc, skinning[0], skinning[1]))
	if work == null:
		return false
	if not WornBody.has_look(key):
		WornBody.add_look(key, work.composed)
	rig.take_mesh(key, [], work.surfaces)
	return true


## Whether `rig` can draw the look `key`, which is there, in `worn` (worn_piece.gd), as ready() says it of a
## character.
static func worn(rig: Rig, key: String, pieces: Array, wait := false) -> bool:
	if rig.has_mesh(key, pieces):
		return true
	pieces = pieces.duplicate(true)
	var look: Dictionary = WornBody.data().looks[key]
	var doc := _shared()
	var skinning := rig.skinning()
	var work := _done(rig.mesh_name(key, pieces), wait, func(work: Work) -> void:
		work.surfaces = WornBody.surfaces(look, pieces, doc, skinning[0], skinning[1]))
	if work == null:
		return false
	rig.take_mesh(key, pieces, work.surfaces)
	return true


## Waits for the workers to leave what nobody took, and forgets it.
static func settle() -> void:
	for work: Work in _begun.values():
		work.wait()
	_begun.clear()


static func _running() -> int:
	return _begun.values().filter(func(work: Work) -> bool: return not work.is_done()).size()


## What `job` made of the work called `name`, or null while it is being done or waits for a worker.
static func _done(name: String, wait: bool, job: Callable) -> Work:
	if not _begun.has(name):
		if not wait and _running() >= AT_ONCE:
			return null
		var begun := Work.new()
		begun.task = WorkerThreadPool.add_task(job.bind(begun), false, "a look")
		_begun[name] = begun
	var work := _begun[name]
	if not wait and not work.is_done():
		return null
	_begun.erase(name)
	work.wait()
	return work


## worn_looks.json for a worker: the main thread adds looks and never touches the rest.
static func _shared() -> Dictionary:
	var doc := WornBody.data().duplicate()
	doc.erase("looks")
	return doc
