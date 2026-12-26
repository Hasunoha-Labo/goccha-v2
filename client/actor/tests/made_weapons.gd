extends RefCounted
## Weapons that exist only as definitions, for the world and the figures to read beside the shipped ones.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")

static var _shipped := ""
static var _folder: DirAccess


## Has everybody read a copy of the definitions with a weapon more for each of `rows`: [id, grams,
## [width, height, thickness], [the same broken], [width_mm, thickness_mm], reach, radius, strikes_at].
## "" or what failed. restore() ends it.
static func add(rows: Array) -> String:
	var records := ""
	var prices := ""
	for row: Array in rows:
		records += ",\n" + JSON.stringify({
			"id": row[0], "name": "試作の武器", "base_weight_grams": row[1], "size": _sides(row[2]),
			"kind": {"weapon": {
				"broken_size": _sides(row[3]), "durability_points": 40,
				"form": {"width_mm": row[4][0], "thickness_mm": row[4][1]},
				"reach_units": row[5], "swing_radius_units": row[6], "strikes_at_units": row[7],
			}},
		})
		prices += JSON.stringify({"item": row[0], "worth_money": 100}) + ","
	var items := FileAccess.get_file_as_string(WorldPort.content_root.path_join("content/items/items.json"))
	_shipped = WorldPort.content_root
	_folder = DirAccess.create_temp("weapons")
	return EditedContent.put(_folder.get_current_dir(), {
		"items/items": [items, items.insert(items.rfind("]"), records)],
		"trade/prices": ["\"items\": [", "\"items\": [" + prices],
	})


static func restore() -> void:
	WorldPort.content_root = _shipped
	_folder = null


static func _sides(of: Array) -> Dictionary:
	return {"width_units": of[0], "height_units": of[1], "thickness_units": of[2]}
