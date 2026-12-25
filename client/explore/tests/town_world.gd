extends "res://explore/tests/wood_world.gd"
## A meadow with houses of the towns on it (houses.json, written by crates/sim/tests/houses.rs), told of
## as a world with towns tells of them. No land has such houses yet.

## Those told of, by the corner of their rows.
var standing := {}
## From how far a house is in sight [m].
var sight := SIGHT
## Each as it was told of last, and the revision that came with.
var _told := {}
var _told_at := {}


## Every house of a kind in the list, in its order.
static func kinds(kind: String) -> Array:
	var all: Array = JSON.parse_string(FileAccess.get_file_as_string("res://explore/tests/houses.json"))
	return all.filter(func(house: Dictionary) -> bool: return house.kind == kind)


## Builds a house with its north-west corner at `at`.
func build(house: Dictionary, at: Vector2i) -> void:
	standing[at] = {"at": at, "height": 1, "storeys": house.storeys, "look": house.look, "fires": house.fires}
	look()


func buildings(since_revision: int) -> Array:
	return standing.keys().filter(func(at: Vector2i) -> bool: return _told_at[at] > since_revision).map(
			func(at: Vector2i) -> Dictionary: return _told[at])


## Any stairs lead back to where they are.
func use_stairs() -> String:
	return ""


func look() -> void:
	super()
	var before := _revision
	for at: Vector2i in standing:
		var row: Dictionary = standing[at].duplicate()
		var rows: Array = row.storeys[0].rows
		var from := Vector2(at)
		row.visible = _position.distance_to(_position.clamp(from, from + Vector2(rows[0].length(), rows.size()))) < sight
		if _told.get(at) != row:
			_told[at] = row
			_told_at[at] = before + 1
			_revision = before + 1
