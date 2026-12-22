extends RefCounted
## A character put together from the parts list: one body plus at most one part a slot, each
## colour channel in any of its choices. Reads res://actor/parts/catalog.json and the part
## files beside it, which tools/art/parts writes; the rules are in that package's docstring and
## this is their second implementation (the catalog's sample hashes hold the two together).
##
## look() adds the figure to worn_body.gd as a look, which rig.gd show_character() draws on
## the protagonist's skeleton.

const WornBody := preload("res://actor/worn_body.gd")
const ROOT := "res://actor/parts/"
const STEPS: Array[Vector3i] = [
	Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD,
]

static var _catalog: Dictionary = {}
static var _rows: Dictionary = {}
static var _parts: Dictionary = {}


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "catalog.json"))
		assert(parsed is Dictionary, "%scatalog.json is not a JSON object" % ROOT)
		_catalog = parsed
		for category: String in _catalog.parts:
			for row: Dictionary in _catalog.parts[category]:
				_rows[row.id] = row
	return _catalog


## The list's rows by part id.
static func rows() -> Dictionary:
	catalog()
	return _rows


## A part as {"slot", "swatches", "cells": cell -> [material name, region]}.
static func part(id: String) -> Dictionary:
	if not _parts.has(id):
		var row: Dictionary = rows()[id]
		var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + str(row.file)))
		var flat: Array = doc.cells
		var cells := {}
		for i in range(0, flat.size(), 5):
			cells[Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2]))] = [str(doc.materials[int(flat[i + 3])]), int(flat[i + 4])]
		_parts[id] = {"slot": str(row.slot), "swatches": doc.swatches, "cells": cells}
	return _parts[id]


## The figure's cells as cell -> [material name, region, part id]: later slots over earlier
## ones, and hair hidden where a headgear cell stands between it and the middle of the head.
static func compose(ids: Array) -> Dictionary:
	var order := {}
	for slot: Dictionary in catalog().slots:
		order[slot.id] = order.size()
	var by_slot := {}
	for id: String in ids:
		var slot: String = part(id).slot
		assert(not by_slot.has(slot), "two parts in the %s slot" % slot)
		by_slot[slot] = id
	assert(by_slot.has("body"), "a character needs its body")
	var slots := by_slot.keys()
	slots.sort_custom(func(a: String, b: String) -> bool: return order[a] < order[b])
	var owner := {}
	var below := {}
	var tuck: Dictionary = catalog().hair_tuck
	for slot: String in slots:
		var cells: Dictionary = part(by_slot[slot]).cells
		for cell: Vector3i in cells:
			if slot == tuck.hides and owner.has(cell):
				below[cell] = owner[cell]
			owner[cell] = [cells[cell][0], cells[cell][1], by_slot[slot]]
	if by_slot.has(tuck.hides) and by_slot.has(tuck.under):
		var plates: Dictionary = part(by_slot[tuck.under]).cells
		var middle := Vector3i(int(tuck.middle_doubled[0]), int(tuck.middle_doubled[1]), int(tuck.middle_doubled[2]))
		var hair: String = by_slot[tuck.hides]
		var kept := {}
		var frontier: Array[Vector3i] = []
		for cell: Vector3i in part(hair).cells:
			if owner[cell][2] == hair and not _tucked(cell, plates, middle, int(tuck.steps)):
				kept[cell] = false
		# Hair still joined, through hair, to a cell of the figure that is not hair.
		for cell: Vector3i in kept:
			for step in STEPS:
				if owner.has(cell + step) and owner[cell + step][2] != hair and not kept[cell]:
					kept[cell] = true
					frontier.append(cell)
		while not frontier.is_empty():
			var cell: Vector3i = frontier.pop_back()
			for step in STEPS:
				if kept.get(cell + step) == false:
					kept[cell + step] = true
					frontier.append(cell + step)
		for cell: Vector3i in part(hair).cells:
			if owner[cell][2] == hair and not kept.get(cell, false):
				# Hair painted on the scalp gives the cell back to what it covered.
				if below.has(cell):
					owner[cell] = below[cell]
				else:
					owner.erase(cell)
	return owner


## Why the list keeps two of these parts apart or holds one of them back, "" when a player
## may wear them together. compose() still draws whatever it is given.
static func refused(ids: Array) -> String:
	for id: String in ids:
		if rows()[id].has("held"):
			return "%s is held: it fails '%s' in motion" % [id, rows()[id].held]
	for pair: Array in catalog().apart:
		if pair[0] in ids and pair[1] in ids:
			return "%s and %s are not worn together (%s)" % pair
	return ""


static func _tucked(cell: Vector3i, plates: Dictionary, middle: Vector3i, steps: int) -> bool:
	var start := cell * 2 + Vector3i.ONE
	for i in range(1, steps):
		var sum := start * (steps - i) + middle * i
		var at := Vector3i(_floor_div(sum.x, 2 * steps), _floor_div(sum.y, 2 * steps), _floor_div(sum.z, 2 * steps))
		if at != cell and plates.has(at):
			return true
	return false


static func _floor_div(value: int, by: int) -> int:
	@warning_ignore("integer_division")
	var quotient := value / by
	return quotient - 1 if value % by != 0 and value < 0 else quotient


## [rrggbb, roughness, metallic] of a part's material under the chosen channel colours
## (channel -> choice id; a channel left out takes its first choice).
static func colour(id: String, material: String, chosen: Dictionary) -> Array:
	for channel: Dictionary in catalog().channels:
		if material in channel.materials:
			var pick: Dictionary = channel.choices[0]
			for choice: Dictionary in channel.choices:
				if choice.id == chosen.get(channel.channel, pick.id):
					pick = choice
			return [str(pick.swatches[material]), 0.94, 0.0]
	var own: Dictionary = part(id).swatches
	var swatch: Array = own[material] if own.has(material) else catalog().swatches[material]
	return [str(swatch[0]), float(swatch[1]), float(swatch[2])]


## Cell count and sha256 of the figure, as the catalog's `sample_hash` says.
static func sample_hash(ids: Array, chosen: Dictionary) -> Array:
	var composed := compose(ids)
	var lines := PackedStringArray()
	for cell: Vector3i in composed:
		var entry: Array = composed[cell]
		lines.append("%d,%d,%d,%s,%d" % [cell.x, cell.y, cell.z, colour(entry[2], entry[0], chosen)[0], entry[1]])
	lines.sort()
	return [lines.size(), ("\n".join(lines) + "\n").sha256_text()]


## Adds the figure to worn_body.gd and returns its look key, for rig.gd show_character().
static func look(ids: Array, chosen: Dictionary = {}) -> String:
	var picked := PackedStringArray()
	for channel: Dictionary in catalog().channels:
		picked.append("%s=%s" % [channel.channel, chosen.get(channel.channel, channel.choices[0].id)])
	var sorted_ids := ids.duplicate()
	sorted_ids.sort()
	var key := "character:%s:%s" % ["+".join(PackedStringArray(sorted_ids)), ",".join(picked)]
	if not WornBody.has_look(key):
		var composed := compose(ids)
		var cells := {}
		for cell: Vector3i in composed:
			var entry: Array = composed[cell]
			cells[cell] = [_name(colour(entry[2], entry[0], chosen)), entry[1]]
		var body: String = catalog().body
		WornBody.add_look(key, cells, _name(colour(body, "skin", chosen)), _name(colour(body, "skin_s", chosen)))
	return key


static func _name(swatch: Array) -> String:
	return "rgb/%s/%s/%s" % swatch
