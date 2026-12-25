extends Node3D
## Stands in for the protagonist and keeps what the view hands it each frame, so a test can
## check the pose the view gives (point, world time, intent) apart from how a figure shows it.

signal footstep(foot: StringName)

var paused := false
var time_scale := 1.0
var off: Variant = null
## One entry per place or teleport: {kind, at, heading, intent, sim_time, paused}.
var handed: Array[Dictionary] = []
## Every look handed to wear(), in order; worn() is the one shown.
var looks: Array[Dictionary] = []
var _worn := {"hand": "", "body": ""}


func place(at: Vector3, heading: float, intent := false, sim_time := NAN) -> void:
	handed.append({"kind": &"place", "at": at, "heading": heading, "intent": intent, "sim_time": sim_time, "paused": paused})
	position = at


func teleport(at: Vector3, heading: float) -> void:
	handed.append({"kind": &"teleport", "at": at, "heading": heading, "intent": false, "sim_time": NAN, "paused": paused})
	position = at


func wear(look: Dictionary) -> void:
	looks.append(look.duplicate())


func worn() -> Dictionary:
	return _worn.duplicate()


## The protagonist puts on the last look handed to it here, paused or not.
func advance(_real_delta: float) -> void:
	if not looks.is_empty():
		_worn = looks[-1].duplicate()
