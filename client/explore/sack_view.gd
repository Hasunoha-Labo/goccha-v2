extends Node3D
## The sacks a fallen traveller left behind, each where the character last saw it (#120). One out
## of sight keeps its shape under the filter of remembered things, as a chest does: it never moves.
## All are drawn alike, and nothing here says what is in one.

const LandView := preload("res://explore/land_view.gd")
const ObjectView := preload("res://explore/object_view.gd")
const MODEL := preload("res://assets/v2/props/left_sack.glb")


class Sack extends Node3D:
	var parts: Array[MeshInstance3D] = []
	## How much it looks remembered, 0 to 1.
	var memory := 0.0


var _sacks: Dictionary[int, Sack] = {}


## Shows `port.objects.sacks` as of this frame. An emptied one is no longer among them.
func refresh(port: RefCounted, terrain: Node3D, real_delta: float) -> void:
	var present := {}
	for row: Dictionary in port.objects.get("sacks", []):
		var id: int = row.observed_id
		present[id] = true
		var sack := _sacks.get(id) as Sack
		var fresh := sack == null
		if fresh:
			sack = _make(id)
		var point: Vector3 = port.point(row.position, 0)
		point.y = terrain.height(point)
		sack.position = point
		sack.basis = ObjectView.lean(terrain, point)
		var target := 0.0 if row.visible else 1.0
		_fade(sack, target if fresh else move_toward(sack.memory, target, real_delta / LandView.DIM))
	for id: int in _sacks.keys():
		if not present.has(id):
			_sacks[id].free()
			_sacks.erase(id)


## What is drawn of sack `id`, or null.
func shown(id: int) -> Node3D:
	return _sacks.get(id)


## Every sack drawn, whether in sight or remembered.
func standing() -> Array:
	return _sacks.values()


## Only a change is written: at rest the dark of the floor may lie over a sack in sight.
static func _fade(sack: Sack, memory: float) -> void:
	if memory == sack.memory:
		return
	sack.memory = memory
	var filter := LandView._filter(memory)
	for part in sack.parts:
		part.material_overlay = filter


func _make(id: int) -> Sack:
	var sack := Sack.new()
	sack.name = "Sack%d" % id
	sack.add_child(MODEL.instantiate())
	for part: Node in sack.find_children("*", "MeshInstance3D", true, false):
		sack.parts.append(part)
	add_child(sack)
	_sacks[id] = sack
	return sack
