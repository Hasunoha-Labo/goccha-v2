extends RefCounted
## What query_loot answers for one fallen body (#120), read into the bag's typed rows so that the
## item card and the comparison with worn gear take loot and bag pieces alike. A row is a bag row
## without its place in the tray; the bag's own reader checks every field, and that nothing of an
## unidentified piece is given away.

const BagRows := preload("res://explore/inventory/bag_rows.gd")
const TAKE := "take"
const TAKE_EQUIP := "take_equip"
const TAKE_USE := "take_use"
## Sent with WHOLE_BODY; no row may offer it.
const TAKE_ALL := "take_all"
const WHOLE_BODY := 0
## What a bag row says about its place in the tray. Loot has none, and a query row may leave it out.
const UNPLACED := {"x": 0, "y": 0, "equipped": false, "rotated": false, "retry_tick": null}
## What `take_all_blocked` may say: "" while anything left fits, else why the first piece does not.
const BLOCKS: Array[String] = ["", "no_space", "too_heavy"]
const ROW_ACTIONS: Array[String] = [TAKE, TAKE_EQUIP, TAKE_USE]

## Why the body cannot be looked into now, or "".
var reason := ""
## The body's public name, or "" when the observer has none for it.
var title := ""
## Why nothing that is left fits, as the world judges it. Free cells alone cannot tell: a piece also
## needs them side by side.
var blocked := ""
var rows: Array[BagRows.Row] = []
var errors := PackedStringArray()


## Commands may be sent only from an intact answer.
func ok() -> bool:
	return errors.is_empty()


func row(id: int) -> BagRows.Row:
	for candidate: BagRows.Row in rows:
		if candidate.id == id:
			return candidate
	return null


static func read(raw: Variant) -> RefCounted:
	var loot := new()
	if typeof(raw) != TYPE_DICTIONARY or typeof(raw.get("reason")) != TYPE_STRING:
		loot.errors.append("loot needs a reason")
		return loot
	loot.reason = raw.reason
	if loot.reason != "":
		return loot
	if typeof(raw.get("name", "")) != TYPE_STRING:
		loot.errors.append("loot.name must be a string")
	else:
		loot.title = raw.get("name", "")
	var blocks: Variant = raw.get("take_all_blocked")
	if typeof(blocks) != TYPE_STRING or not BLOCKS.has(blocks):
		loot.errors.append("loot.take_all_blocked must be one of %s" % [BLOCKS])
	else:
		loot.blocked = blocks
	if typeof(raw.get("items")) != TYPE_ARRAY:
		loot.errors.append("loot.items must be an array")
		return loot
	var items: Array = raw.items.map(func(item: Variant) -> Variant:
		return item.merged(UNPLACED, true) if item is Dictionary else item)
	var checked := BagRows.read({"weight_g": 0, "max_weight_g": 0, "used_slots": 0,
			"max_slots": BagRows.COLUMNS * BagRows.COLUMNS, "items": items})
	loot.errors.append_array(checked.errors)
	loot.rows = checked.rows
	for each: BagRows.Row in loot.rows:
		# The bag's reader knows none of the loot actions, so they arrive among the unknown ones.
		each.actions = PackedStringArray(ROW_ACTIONS.filter(
				func(action: String) -> bool: return each.unknown_actions.has(action)))
	return loot
