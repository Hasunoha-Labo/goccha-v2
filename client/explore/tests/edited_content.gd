extends RefCounted
## A copy of the JSON definitions with some of them changed, for the world to read in their place.

const WorldPort := preload("res://explore/world_port.gd")
const FILES := ["materials/materials", "materials/substances", "items/items", "enemies/enemies", "animals/animals", "people/people", "people/abilities", "dungeons/dwellers", "dungeons/chests", "loot/loot",
	"departure/departure", "residents/shopkeeper", "trade/prices", "trade/shop", "trade/caravan", "trade/trading_house", "rescue/rescue",
	"places/abandoned_mine", "places/crypt", "places/ruins", "places/watchtower", "things/things"]


## Has every new game, save and resume read the copy, put in `folder`. `edits` maps a file of
## FILES to [from, to], where `from` stands there once, or to a Callable that changes what the
## file says, handed to it as a Dictionary. "" or what failed.
static func put(folder: String, edits: Dictionary) -> String:
	for name: String in FILES:
		var file := "content/%s.json" % name
		var text := FileAccess.get_file_as_string(WorldPort.content_root.path_join(file))
		if edits.get(name) is Callable:
			var told: Dictionary = JSON.parse_string(text)
			edits[name].call(told)
			text = JSON.stringify(_whole(told), "  ", false)
		elif edits.has(name):
			if text.count(edits[name][0]) != 1:
				return "%s has not one %s" % [file, edits[name][0]]
			text = text.replace(edits[name][0], edits[name][1])
		DirAccess.make_dir_recursive_absolute(folder.path_join(file).get_base_dir())
		var copy := FileAccess.open(folder.path_join(file), FileAccess.WRITE)
		if text == "" or copy == null or not copy.store_string(text):
			return "could not copy %s" % file
		copy.close()
	WorldPort.content_root = folder
	return ""


## The same with whole numbers as such: Godot reads every number as a float, and writes it as one.
static func _whole(value: Variant) -> Variant:
	if value is float and value == floorf(value):
		return int(value)
	if value is Array:
		return value.map(_whole)
	if value is Dictionary:
		var out := {}
		for key: String in value:
			out[key] = _whole(value[key])
		return out
	return value
