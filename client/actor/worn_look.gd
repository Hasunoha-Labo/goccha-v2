extends RefCounted
## What a figure wears, read only from public observation rows: the appearance key in each
## body slot. A bag row says where an item sits (`slot`, `equipped`) and how it looks to its
## observer (`appearance`, and `material` once that is known); a combat row says how the
## combatant looks this tick (`weapon`, `armor`). Names and ids are never read, so two swords
## of different metals give the same look until their observer knows them apart.
##
## A look is {"hand": key, "body": key}; an empty key means nothing is drawn there. A piece of a
## known material adds "hand_material" or "body_material", whose absence says nothing, and a broken
## one "hand_broken" or "body_broken". It is built anew from the current rows alone, so gear whose
## row is gone is gone too. No row says whether a weapon is drawn or put away, so nothing here does
## either.

const ItemLook := preload("res://explore/item_look.gd")
const SLOTS: Array[String] = ["hand", "body"]
## Those of them that are worn on the body, each a piece of its own (worn_piece.gd).
const WORN: Array[String] = ["body"]
const EMPTY := {"hand": "", "body": ""}
## After a slot's name, the key of what its piece is made of.
const MATERIAL := "_material"
## After a slot's name, the key that is there and true only while its piece is broken.
const BROKEN := "_broken"


## The player's look in a port's `objects`: the player's own combat row (observed_id 0)
## while the world reports one, else the bag's worn rows. The combat row is the look of this
## tick; a slot it leaves empty or malformed is hidden, unless the bag of the same observation
## has a broken piece there: that counts for nothing in the fight and is still on. No combat row
## tells a material: that comes from the bag's row for the same slot, of the same observation,
## where it is a piece of the same look.
static func observed(objects: Dictionary) -> Dictionary:
	var carried := from_bag(objects.get("bag"))
	var rows: Variant = objects.get("combatants")
	if rows is Array:
		for row: Variant in rows:
			if row is Dictionary and typeof(row.get("observed_id")) == TYPE_INT and row.observed_id == 0:
				var look := {"hand": _key(row.get("weapon")), "body": _key(row.get("armor"))}
				for slot in SLOTS:
					if look[slot] == "" and carried.has(slot + BROKEN):
						look[slot] = carried[slot]
						look[slot + BROKEN] = true
					if look[slot] == carried[slot] and carried.has(slot + MATERIAL):
						look[slot + MATERIAL] = carried[slot + MATERIAL]
				return look
	return carried


## The look the observer's own bag rows describe. Rows that are not worn, sit in a slot the
## figure does not draw, or carry no String appearance leave their slot empty.
static func from_bag(bag: Variant) -> Dictionary:
	var look := EMPTY.duplicate()
	if not bag is Dictionary:
		return look
	var rows: Variant = (bag as Dictionary).get("items")
	if not rows is Array:
		return look
	for row: Variant in rows:
		if not row is Dictionary or row.get("equipped") != true:
			continue
		var slot: Variant = row.get("slot")
		var appearance: Variant = row.get("appearance")
		if slot is String and slot in SLOTS and appearance is String:
			look[slot] = appearance
			if ItemLook.public_material(row) != "":
				look[slot + MATERIAL] = ItemLook.public_material(row)
			if ItemLook.public_broken(row):
				look[slot + BROKEN] = true
	return look


static func _key(value: Variant) -> String:
	return value if value is String else ""
