extends RefCounted
## The numbers that tests count with: how much the pieces of the kit weigh, how much one carries and
## how hard the beetle at the start is to fell and strikes. They were the game's own once, and stay as
## they are when it is tuned: a test that says what a rule does with a number plays with these, and one
## that says something of what ships does not. As shipped.rs's OWN is for the tests of the world.

const EditedContent := preload("res://explore/tests/edited_content.gd")
const GRAMS := {"sword": 1200, "spear": 1400, "vest": 3900, "scale_armor": 10000, "whetstone": 150, "salve": 300,
	"scroll_identify": 100, "travel_ration": 300, "stone_chunk": 2400}
## How far from the hand the middle of a weapon's weight goes round, and where it strikes. With the
## weight they make how long it takes to raise.
const SWING := {"sword": [208, 294], "spear": [544, 641]}
const REACH := {"sword": 1536, "spear": 2304}
const LASTS := {"sword": 40, "spear": 45, "vest": 35, "scale_armor": 60}
const WHETSTONE_POINTS := 8
## Of a material against iron, in thousandths: its weight and how hard it strikes.
const HEAVY := {"iron": 1000, "bronze": 900, "silver": 900, "gold": 1700}
const STRONG := {"iron": 1000, "silver": 1000, "gold": 1000}
const HARD := {"iron": 60, "silver": 60, "gold": 60, "chitin": 60}
const LOAD_GRAMS := 29000
const LOAD_PER_STRENGTH_GRAMS := 3000
const BEETLE_HP := 44
const BEETLE_POWER := 11
const BEETLE_WINDUP_TICKS := 48
const BEETLE_RECOVERY_TICKS := 44
## Of its shell and of the flesh under it, in hundredths of a millimetre.
const BEETLE_LAYERS := [113, 120]


## Has every new game, save and resume count with them, and with what `more` changes besides, from a
## copy in `folder` (see EditedContent.put). "" or what failed.
static func put(folder: String, more := {}) -> String:
	var failure := EditedContent.put(folder, {
		"items/items": _items, "materials/materials": _materials, "enemies/enemies": _enemies,
		"people/abilities": func(told: Dictionary) -> void:
			told.effects.ordinary_load_g = LOAD_GRAMS
			told.effects.load_per_strength_g = LOAD_PER_STRENGTH_GRAMS,
	})
	return failure if failure != "" else EditedContent.put(folder, more)


## The record of that id in one of the files.
static func of(told: Dictionary, id: String) -> Dictionary:
	return told.records.filter(func(one: Dictionary) -> bool: return one.id == id)[0]


static func _items(told: Dictionary) -> void:
	for id: String in GRAMS:
		of(told, id).base_weight_grams = GRAMS[id]
	for id: String in SWING:
		var weapon: Dictionary = of(told, id).kind.weapon
		weapon.swing_radius_units = SWING[id][0]
		weapon.strikes_at_units = SWING[id][1]
		weapon.reach_units = REACH[id]
	for id: String in LASTS:
		of(told, id).kind.values()[0].durability_points = LASTS[id]
	of(told, "whetstone").kind.supply.effect.mend.durability_points = WHETSTONE_POINTS


static func _materials(told: Dictionary) -> void:
	for id: String in HEAVY:
		of(told, id).multipliers_permille.weight = HEAVY[id]
	for id: String in STRONG:
		of(told, id).multipliers_permille.attack = STRONG[id]
	for id: String in HARD:
		of(told, id).properties_percent.hardness = HARD[id]


static func _enemies(told: Dictionary) -> void:
	var beetle := of(told, "iron_beetle")
	beetle.hp_points = BEETLE_HP
	beetle.attack.power_points = BEETLE_POWER
	beetle.attack.windup_ticks = BEETLE_WINDUP_TICKS
	beetle.attack.recovery_ticks = BEETLE_RECOVERY_TICKS
	for i in BEETLE_LAYERS.size():
		beetle.layers[i].depth_hundredths_mm = BEETLE_LAYERS[i]
