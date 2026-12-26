extends RefCounted
## The game a player starts, but with a sword and a vest of sulfur that are half worn out, a whole
## spear and repair kits at the start. Sulfur is brittle, so that one fight wears them through.
## Everything else is what ships.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")
## How much of each is left, in thousandths of what it lasts for: the sword is not marked as worn
## yet, and the vest gives way to the next blow.
const LEFT := {"sword": 350, "vest": 200}


static func goods() -> Array:
	return [
		{"gear": {"item": "sword", "material": "sulfur", "worn_points": _worn("sword"), "labelled": true}},
		{"gear": {"item": "vest", "material": "sulfur", "worn_points": _worn("vest"), "labelled": true}},
		{"gear": {"item": "spear", "material": "iron", "worn_points": 0, "labelled": true}},
		{"supply": {"item": "repair_kit", "count": 3}},
	]


## Has every new game start with `given`, its definitions put in `folder`. "" or what failed.
static func put(folder: String, given := goods()) -> String:
	return EditedContent.put(folder, {"departure/departure": func(departure: Dictionary) -> void: departure.goods = given})


static func _worn(piece: String) -> int:
	var kind: Dictionary = item(piece).kind
	var lasts := int(kind.values()[0].durability_points)
	return lasts - ceili(lasts * LEFT[piece] / 1000.0)


## What the definitions say of an item.
static func item(id: String) -> Dictionary:
	var items: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldPort.content_root.path_join("content/items/items.json")))
	return items.records.filter(func(one: Dictionary) -> bool: return one.id == id)[0]
