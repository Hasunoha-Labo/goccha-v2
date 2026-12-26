extends "res://actor/tests/worn_clearance.gd"
## The same for made-up trunks, sleeves and helmets worn together, on lattices of 32, 64 and 128 cells to the metre
## (worn_samples.gd), with every weapon one hand holds.
##
## A sleeve half a cell thick beside a trunk as thick fills all the room the arms get, and has none left where
## the motions bring the elbow in, as they do in a crouch: there its upper inside goes into the side of the trunk,
## under the arm. The trunk's square corners meet the shaft of a spear in one blow. Both are held to what was measured.

const WornSamples := preload("res://actor/tests/worn_samples.gd")
const ALL := "trunk_128+sleeves_128+helmet_128"
const RUBS := {"arms": 34, "weapon": 6}


func _run() -> void:
	WornSamples.take()
	super()


func _looks() -> Array[String]:
	return ["", "suit_32", "suit_64", "suit_128", ALL]


func _more(look: String, kind: String) -> int:
	return RUBS[kind] if kind == "weapon" or look == ALL else 0


func _controls() -> Array[Callable]:
	return [_unfitted_arms_are_caught, _thick_sleeves_are_caught]


## Sleeves twice as thick go into the trunk by more than is let pass, stooping along, where most goes in.
func _thick_sleeves_are_caught() -> void:
	var most := {}
	for look: String in ["", "trunk_128+thick_sleeves_128"]:
		var figure := _figure({"hand": "sword", "body": look})
		figure.crouched = true
		most[look] = 0
		for frame in 90:
			figure.place(Vector3(0, 0, frame * float(LOW_PACES[0][1]) * DT), 0.0)
			figure.advance(DT)
			if frame % EVERY == EVERY - 1:
				most[look] = maxi(most[look], _count(figure, "low walk", look).arms)
		figure.free()
	print("control, thick sleeves: %s" % most)
	if most.values()[1] - most[""] <= _more(ALL, "arms"):
		failures.append("sleeves too thick for the trunk are not caught: %s" % most)


func _dress(figure: Node3D, look: Dictionary) -> void:
	figure.wear(look.merged({"body": ""}, true))
	if look.body != "":
		figure.body().put_on(Array(look.body.split("+")).map(func(key: String) -> Array: return [key, false]), true)
