extends RefCounted
## The game a player starts, but with a sword and a vest that are nearly worn out, a whole spear
## and repair kits at the start, and WEAR points a blow in place of the shipped ones, so that one
## fight wears them through. Everything else is what ships.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")
const WEAR := 7
## 14 of 40 and 7 of 35 are left.
const GOODS := [
	{"gear": {"item": "sword", "material": "iron", "worn_points": 26, "labelled": true}},
	{"gear": {"item": "vest", "material": "iron", "worn_points": 28, "labelled": true}},
	{"gear": {"item": "spear", "material": "iron", "worn_points": 0, "labelled": true}},
	{"supply": {"item": "repair_kit", "count": 3}},
]


## Has every new game start with `given` and lose `wear` points a blow, its definitions put in
## `folder`. "" or what failed.
static func put(folder: String, given := GOODS, wear := WEAR) -> String:
	var failure := EditedContent.put(folder, {})
	if failure != "":
		return failure
	var goods := ",".join(given.map(func(good: Dictionary) -> String: return JSON.stringify(good)))
	var points := '"wear_points_per_blow": \\d+'
	for edit: Array in [["departure/departure", '(?s)"goods": \\[.*\\]', '"goods": [%s]' % goods],
			["items/items", points, points.replace("\\d+", str(wear))]]:
		var path := folder.path_join("content/%s.json" % edit[0])
		var text := FileAccess.get_file_as_string(path)
		var changed := RegEx.create_from_string(edit[1]).sub(text, edit[2], true)
		if changed == text or not FileAccess.open(path, FileAccess.WRITE).store_string(changed):
			return "could not edit %s" % path
	return ""
