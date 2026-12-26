extends "res://actor/tests/hurt_recoil.gd"
## Of made-up armour on the finest lattice (worn_samples.gd).

const WornSamples := preload("res://actor/tests/worn_samples.gd")


func _run() -> void:
	WornSamples.take()
	super()


func _look() -> String:
	return "suit_128"


func _controls() -> Array[Callable]:
	return []
