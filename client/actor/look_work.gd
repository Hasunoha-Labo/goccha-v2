extends RefCounted
## The looks of composed characters worked out on worker threads, so that somebody seen for the
## first time does not hold up the frame. Only the mesh is made on the main thread, by ready().
##
## Work begins when a look is asked for and never ahead of it, and those who ask for the same look
## share it. A worker holds plain data only, so whoever asked may be gone before it is done.

const CharacterParts := preload("res://actor/character_parts.gd")
const LookSurfaces := preload("res://actor/look_surfaces.gd")
const Rig := preload("res://actor/rig.gd")
const WornBody := preload("res://actor/worn_body.gd")


## Looks worked out at the same time. The main thread and the workers wait for each other's memory:
## with two, a figure made meanwhile takes twice as long; with six, four to ten times.
const AT_ONCE := 2


class Work:
	var task := -1
	var composed := {}
	var surfaces := {}


## What is being worked out or waits to be taken, by the rig it is for and the look.
static var _begun: Dictionary[String, Work] = {}


## Whether show_character() can draw the look on `rig` without working it out. If not, has it worked
## out as soon as a worker is free, for whoever asks again; with `wait`, before this returns.
static func ready(rig: Rig, ids: Array, chosen: Dictionary, wait := false) -> bool:
	var key := CharacterParts.look_key(ids, chosen)
	if rig.has_mesh(key):
		return true
	var name := "%s|%s" % [rig.identity, key]
	if not _begun.has(name):
		if not wait and _running() >= AT_ONCE:
			return false
		_begun[name] = _begin(ids.duplicate(), chosen.duplicate(), WornBody.data(), rig.skinning())
	var work := _begun[name]
	if not wait and not WorkerThreadPool.is_task_completed(work.task):
		return false
	_begun.erase(name)
	WorkerThreadPool.wait_for_task_completion(work.task)
	if not WornBody.has_look(key):
		WornBody.add_look(key, work.composed)
	rig.take_mesh(key, work.surfaces)
	return true


## Waits for the workers to leave what nobody took, and forgets it.
static func settle() -> void:
	for work: Work in _begun.values():
		WorkerThreadPool.wait_for_task_completion(work.task)
	_begun.clear()


static func _running() -> int:
	return _begun.values().filter(func(work: Work) -> bool: return not WorkerThreadPool.is_task_completed(work.task)).size()


static func _begin(ids: Array, chosen: Dictionary, doc: Dictionary, skinning: Array) -> Work:
	var work := Work.new()
	# A shallow copy: the main thread adds looks and never touches the rest.
	doc = doc.duplicate()
	doc.erase("looks")
	work.task = WorkerThreadPool.add_task(func() -> void: _run(work, ids, chosen, doc, skinning), false, "a person's look")
	return work


static func _run(work: Work, ids: Array, chosen: Dictionary, doc: Dictionary, skinning: Array) -> void:
	var composed := CharacterParts.composed(ids, chosen)
	var neck: int = composed.materials.find(composed.neck)
	work.surfaces = LookSurfaces.of(WornBody.unpacked(composed.cells), neck, doc, skinning[0], skinning[1])
	work.composed = composed
