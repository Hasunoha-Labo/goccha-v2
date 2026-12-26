extends RefCounted
## What content/enemies/enemies.json says of a creature, whole numbers as floats, and how long the
## blows of the game take.

static var _read := {}


static func of(id: String) -> Dictionary:
	for record: Dictionary in _records():
		if record.id == id:
			return record
	return {}


## Every creature it defines.
static func ids() -> Array[String]:
	var out: Array[String] = []
	for record: Dictionary in _records():
		out.append(record.id)
	return out


## The `tell` of an observed windup of it, or {} for a body that is in no world yet.
static func tell(id: String, ramming := false) -> Dictionary:
	var record := of(id)
	if record.is_empty():
		return {}
	var contact: Dictionary = record.attack.contact
	var rush := int(record.ram.duration_ticks) if ramming and record.ram != null else 0
	return {"near": int(contact.near_units), "near_half": int(contact.near_half_width_units),
		"far": int(contact.far_units), "far_half": int(contact.far_half_width_units), "reach": int(record.attack.reach_units),
		"rush_ticks": rush}


## `row` as the world tells it of a creature of this kind: with its tell while it winds up.
static func told(row: Dictionary, id: String, ramming := false) -> Dictionary:
	var ground := tell(id, ramming) if row.phase == "windup" else {}
	return row if ground.is_empty() else row.merged({"tell": ground})


## The blow of each of them, the slowest first: [windup, strike, recovery] in ticks.
static func blows() -> Array[Array]:
	var out: Array[Array] = []
	for record: Dictionary in _records():
		out.append(_blow(record.attack))
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return out


## The same of a weapon in the hero's hand.
static func wielded(weapon: String) -> Array:
	for record: Dictionary in _records("items/items.json"):
		if record.id == weapon:
			# As crates/sim/items/src/swing.rs has it (REAL_SCALE = 2): here only to try blows as long as they are.
			var load := float(record.base_weight_grams) * pow(record.kind.weapon.swing_radius_units * 2.0, 2)
			return [roundi(sqrt(8265e-10 / 4.0 * (load + 277333333.0))), _strike_ticks(), roundi(sqrt(8808e-10 / 4.0 * (load + 956e6)))]
	return []


static func _blow(of_it: Dictionary) -> Array:
	return [int(of_it.windup_ticks), _strike_ticks(), int(of_it.recovery_ticks)]


## Everybody's strike lasts as long, by client/combat.tsv.
static func _strike_ticks() -> int:
	for line in FileAccess.get_file_as_string("res://combat.tsv").split("\n"):
		var row := line.split("\t")
		if row[0] == "impact":
			return int(row[1])
	return 0


static func _records(content := "enemies/enemies.json") -> Array:
	if not _read.has(content):
		var file := ProjectSettings.globalize_path("res://").path_join("../content").path_join(content)
		_read[content] = JSON.parse_string(FileAccess.get_file_as_string(file)).records
	return _read[content]
