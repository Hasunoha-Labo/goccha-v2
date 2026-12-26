extends RefCounted
## The iron beetle in a scale armour over a shell worn thin, about as hard to get through together as
## the shell alone, and with nothing in its body. Nobody in the game wears anything yet (#120): this
## stands in for whoever will, so that a drop beside the body stays played. What it counts with is the
## tests' own (own_numbers.gd).

const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
## What is left of the shell, in hundredths of a millimetre.
const SHELL := 25


## For `put`: one of them below the crypt and nobody else, for a test that needs one opponent down there
## or what it wears.
static func alone_in_the_crypt() -> Dictionary:
	return {"dungeons/dwellers": func(told: Dictionary) -> void:
		told.places.crypt = [{"enemy": "iron_beetle", "count": 1}]}


## Has every new game, save and resume read them, from a copy in `folder`, with `extra` edits of other
## files. "" or what failed.
static func put(folder: String, extra := {}) -> String:
	var edits := {"enemies/enemies": func(told: Dictionary) -> void:
		var beetle := OwnNumbers.of(told, "iron_beetle")
		beetle.layers[0].depth_hundredths_mm = SHELL
		beetle.gear = {"item": "scale_armor", "material": "iron"}
		beetle.remains = null}
	edits.merge(extra)
	return OwnNumbers.put(folder.path_join("clad_definitions"), edits)
