extends RefCounted
## A character put together from the parts list: one body plus at most one part a slot, each
## colour channel in any of its choices. Reads res://actor/parts/catalog.json and the part
## files beside it, which tools/art/parts writes; the rules are in that package's docstring and
## this is their second implementation (the catalog's sample hashes hold the two together).
##
## look() adds the figure to worn_body.gd as a look, which rig.gd show_character() draws on
## the protagonist's skeleton; look_work.gd does the same beside the main thread.

const PartsHang := preload("res://actor/parts_hang.gd")
const WornBody := preload("res://actor/worn_body.gd")
const ROOT := "res://actor/parts/"
const STEPS: Array[Vector3i] = [
	Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD,
]

static var _catalog: Dictionary = {}
static var _rows: Dictionary = {}
static var _parts: Dictionary = {}
## Held while `_parts` is read or added to: a look may be worked out on a worker thread.
static var _parts_gate := Mutex.new()


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROOT + "catalog.json"))
		assert(parsed is Dictionary, "%scatalog.json is not a JSON object" % ROOT)
		_catalog = parsed
		var place := 0
		for category: String in _catalog.parts:
			for row: Dictionary in _catalog.parts[category]:
				_rows[row.id] = row
				if row.slot in _catalog.sways:
					row.region = PartsHang.number(place, row.slot == "ears")
					place += 1
	return _catalog


## The list's rows by part id.
static func rows() -> Dictionary:
	catalog()
	return _rows


## A part as {"slot", "swatches", "cells": cell -> [material name, region]}, a tail with its shape
## under a back piece as "carried", another part of this form. A shape that sways has "hang", as
## parts_hang.gd read() gives it.
static func part(id: String) -> Dictionary:
	_parts_gate.lock()
	if not _parts.has(id):
		var row: Dictionary = rows()[id]
		var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ROOT + str(row.file)))
		_parts[id] = _shape(doc, doc, row, 0)
		if doc.has("carried"):
			_parts[id].carried = _shape(doc.carried, doc, row, PartsHang.CARRIED)
	var found: Dictionary = _parts[id]
	_parts_gate.unlock()
	return found


static func _shape(shape: Dictionary, doc: Dictionary, row: Dictionary, piece: int) -> Dictionary:
	var flat: Array = shape.cells
	var cells := {}
	for i in range(0, flat.size(), 5):
		cells[Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2]))] = [str(doc.materials[int(flat[i + 3])]), int(flat[i + 4])]
	var out := {"slot": str(row.slot), "swatches": doc.swatches, "cells": cells}
	if shape.has("hang"):
		out.hang = PartsHang.read(cells.keys(), shape.hang, int(row.region) + piece)
	return out


## The parts as they are worn together, slot -> part: a tail that goes under the back piece in its
## carried shape, the back piece lifted off it and long hair parted over it.
static func _as_worn(by_slot: Dictionary) -> Dictionary:
	var out := {}
	for slot: String in by_slot:
		out[slot] = part(by_slot[slot])
	if [by_slot.get("back"), by_slot.get("tail")] in catalog().carried:
		out.tail = out.tail.carried
		var lifted := {}
		for cell: Vector3i in out.back.cells:
			if cell.z > int(catalog().tail_carried.row):
				lifted[cell] = out.back.cells[cell]
		out.back = (out.back as Dictionary).merged({"cells": lifted}, true)
	if out.has("tail") and out.has("hair"):
		out.hair = (out.hair as Dictionary).merged({"cells": _parted(out.hair.cells, out.tail.cells)}, true)
	return out


## The catalog's hair_parted rule.
static func _parted(hair: Dictionary, tail: Dictionary) -> Dictionary:
	var below := int(catalog().hair_parted.below)
	var rows := int(catalog().hair_parted.rows)
	var over := {}
	for cell: Vector3i in tail:
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in rows + 1:
					var at := cell + Vector3i(x, y, z)
					if at.z < below and hair.has(at):
						over[at] = true
	if over.is_empty():
		return hair
	var kept := {}
	var frontier: Array[Vector3i] = []
	for cell: Vector3i in hair:
		if cell.z >= below:
			kept[cell] = hair[cell]
			frontier.append(cell)
	while not frontier.is_empty():
		var cell: Vector3i = frontier.pop_back()
		for step in STEPS:
			var near := cell + step
			if hair.has(near) and not over.has(near) and not kept.has(near):
				kept[near] = hair[near]
				frontier.append(near)
	return kept


static func _by_slot(ids: Array) -> Dictionary:
	var out := {}
	for id: String in ids:
		var slot: String = part(id).slot
		assert(not out.has(slot), "two parts in the %s slot" % slot)
		out[slot] = id
	return out


## The figure's cells as cell -> [material name, region, part id]: later slots over earlier
## ones, and hair hidden where a headgear cell stands between it and the middle of the head.
static func compose(ids: Array) -> Dictionary:
	var order := {}
	for slot: Dictionary in catalog().slots:
		order[slot.id] = order.size()
	var by_slot := _by_slot(ids)
	var worn := _as_worn(by_slot)
	assert(by_slot.has("body"), "a character needs its body")
	var slots := by_slot.keys()
	slots.sort_custom(func(a: String, b: String) -> bool: return order[a] < order[b])
	var owner := {}
	var below := {}
	var tuck: Dictionary = catalog().hair_tuck
	for slot: String in slots:
		var cells: Dictionary = worn[slot].cells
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
		for cell: Vector3i in worn.hair.cells:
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
		for cell: Vector3i in worn.hair.cells:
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
	var key := look_key(ids, chosen)
	if not WornBody.has_look(key):
		WornBody.add_look(key, composed(ids, chosen))
	return key


static func look_key(ids: Array, chosen: Dictionary = {}) -> String:
	var picked := PackedStringArray()
	for channel: Dictionary in catalog().channels:
		picked.append("%s=%s" % [channel.channel, chosen.get(channel.channel, channel.choices[0].id)])
	var sorted_ids := ids.duplicate()
	sorted_ids.sort()
	return "character:%s:%s" % ["+".join(PackedStringArray(sorted_ids)), ",".join(picked)]


## The figure as worn_body.gd add_look() takes it. Once catalog() has been read, this may run on
## a worker thread.
static func composed(ids: Array, chosen: Dictionary) -> Dictionary:
	var body: String = catalog().body
	var skin := _name(colour(body, "skin", chosen))
	var neck := _name(colour(body, "skin_s", chosen))
	var numbers := {neck: 0}
	# The number of each part's material, which many cells share.
	var known := {}
	var flat := PackedInt32Array()
	var figure := compose(ids)
	var hanging := {}
	var hangs := {}
	for worn: Dictionary in _as_worn(_by_slot(ids)).values():
		if worn.has("hang"):
			hanging[worn.slot] = worn.hang.region
			for region: int in worn.hang.region.values():
				hangs[region] = worn.hang.pieces[(region - PartsHang.FIRST) % PartsHang.CARRIED]
	var regions := {}
	for cell: Vector3i in figure:
		var entry: Array = figure[cell]
		var region: int = (hanging.get(rows()[entry[2]].slot, {}) as Dictionary).get(cell, entry[1]) if not hanging.is_empty() else entry[1]
		if not hanging.is_empty():
			regions[cell] = region
		var of_part: Dictionary = known.get_or_add(entry[2], {})
		if not of_part.has(entry[0]):
			of_part[entry[0]] = numbers.get_or_add(_name(colour(entry[2], entry[0], chosen)), numbers.size())
		flat.append_array(PackedInt32Array([cell.x, cell.y, cell.z, of_part[entry[0]], region]))
	return {"cells": flat, "materials": numbers.keys(), "skin": skin, "neck": neck, "hang": PartsHang.plan(regions, hangs)}


static func _name(swatch: Array) -> String:
	return "rgb/%s/%s/%s" % swatch
