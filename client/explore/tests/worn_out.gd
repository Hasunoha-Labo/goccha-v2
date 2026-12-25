extends RefCounted
## The game a player starts, but with a sword and a vest of sulfur that are half worn out, a whole
## spear and repair kits at the start. Sulfur is brittle, so that one fight wears them through.
## Everything else is what ships.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")
## 14 of 40 and 7 of 35 are left. A blow on the first opponent takes 6.39 of the sword, and one of
## its own 7.48 of the vest.
const GOODS := [
	{"gear": {"item": "sword", "material": "sulfur", "worn_points": 26, "labelled": true}},
	{"gear": {"item": "vest", "material": "sulfur", "worn_points": 28, "labelled": true}},
	{"gear": {"item": "spear", "material": "iron", "worn_points": 0, "labelled": true}},
	{"supply": {"item": "repair_kit", "count": 3}},
]


## Has every new game start with `given`, its definitions put in `folder`. "" or what failed.
static func put(folder: String, given := GOODS) -> String:
	var failure := EditedContent.put(folder, {})
	if failure != "":
		return failure
	var goods := ",".join(given.map(func(good: Dictionary) -> String: return JSON.stringify(good)))
	var path := folder.path_join("content/departure/departure.json")
	var text := FileAccess.get_file_as_string(path)
	var changed := RegEx.create_from_string('(?s)"goods": \\[.*\\]').sub(text, '"goods": [%s]' % goods)
	if changed == text or not FileAccess.open(path, FileAccess.WRITE).store_string(changed):
		return "could not edit %s" % path
	return ""
