extends RefCounted
## A golden sword in the departure cache instead of the lighter silver one. Its weight, shown before
## it is known as after, takes the whole kit and the stone by it just over where one is overburdened,
## and would not without the gold. Goes over the tests' own numbers (own_numbers.gd), which are put
## first: it is them that it counts with.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const SWORD := "黄金製の剣"
const STONE_GRAMS := 4760


## Has every new game, save and resume read them, from a copy in `folder`. "" or what failed.
static func put(folder: String) -> String:
	return EditedContent.put(folder.path_join("heavy_definitions"), {
		"departure/departure": func(told: Dictionary) -> void:
			for good: Dictionary in told.goods:
				if good.has("gear") and not good.gear.labelled:
					good.gear.material = "gold",
		"items/items": func(told: Dictionary) -> void: OwnNumbers.of(told, "stone_chunk").base_weight_grams = STONE_GRAMS,
	})
