extends "res://actor/tests/head_overlap_test.gd"
## The same with a made-up helmet on the head, on each lattice, over a trunk (worn_samples.gd).

const WornSamples := preload("res://actor/tests/worn_samples.gd")


func _play_all() -> void:
	WornSamples.take()
	for key: String in ["suit_32", "suit_64", "suit_128"]:
		var figure := _figure()
		figure.wear({"hand": "sword", "body": key})
		_play(figure, key)
