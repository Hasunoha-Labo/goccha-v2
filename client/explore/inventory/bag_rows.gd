extends RefCounted
## Bag rows of the observation (#76, #156), read once per observation into typed rows.
## The action and refusal vocabulary is #156's BagContract, which Rust owns.
## A missing or mistyped field is a broken contract: the bag stays readable but no
## command may be sent from it. Fields the observer legitimately does not know
## (an empty appearance or description, a null retry tick) are not errors.

## Commands a row may offer. Anything else in `actions` is shown nowhere and never sent.
const ROW_ACTIONS := BagContract.ROW_ACTIONS
## Commands on the whole bag, sent with BagContract.WHOLE_BAG, which no row may use.
const BAG_ACTIONS := BagContract.BAG_ACTIONS
## Refusals the bridge answers with. An unknown refusal is still a refusal.
const REFUSALS := BagContract.REFUSALS
## Equipment slots the observation names (not in the bridge's vocabulary yet). Empty: not worn.
const SLOTS: PackedStringArray = ["hand", "body", "head"]
## The integers `gear_stats` (#76) carries per slot: what a fight counts with the piece on now.
const GEAR_FIELDS := {"hand": ["force", "hardness", "reach", "windup_ticks", "recovery_ticks"],
	"body": ["thickness", "hardness"]}
## How worn a piece is, as Rust names it (goccha_items Condition), from whole to useless.
const CONDITIONS: PackedStringArray = ["good", "used", "worn", "broken"]
## The tray is as wide as the world's bag; its height follows max_slots.
const COLUMNS := GocchaExplore.BAG_COLUMNS
const ItemLook := preload("res://explore/item_look.gd")


class Row:
	extends RefCounted
	var id := 0
	var name := ""
	var count := 1
	var weight_g := 0
	var slot := ""
	var equipped := false
	var identified := true
	var description := ""
	var appearance := ""
	## The registered model key (#136 ItemLook.public_key), or "" when the look has no model.
	var look := ""
	## What the piece is made of, or "" while the world does not tell: unidentified or not gear.
	var material := ""
	## Whether its holder knows it to be broken.
	var broken := false
	var actions := PackedStringArray()
	var unknown_actions := PackedStringArray()
	var cell := Vector2i(-1, -1)
	var size := Vector2i.ONE
	var rotated := false
	## Earliest tick of the next appraisal attempt, or -1 when none is published.
	var retry_tick := -1
	## `gear_stats`, what counts now, or empty while the world gives none: unidentified or not gear.
	var gear: Dictionary = {}
	## `durability`: points, max and which of CONDITIONS that is, or empty while the world gives
	## none: unidentified or not gear.
	var durability: Dictionary = {}
	## The kind of a supply whose next piece can take the place of the last one, or "" for
	## everything that only stands for itself. Names and looks are never compared instead.
	var refill_key := ""

	func offers(action: String) -> bool:
		return actions.has(action)

	func rect() -> Rect2i:
		return Rect2i(cell, size)


class Bag:
	extends RefCounted
	var rows: Array[Row] = []
	var errors := PackedStringArray()
	var weight_g := 0
	var max_weight_g := 0
	var used_slots := 0
	var max_slots := 0
	var columns := COLUMNS
	var lines := 0

	## Commands may be sent only from an intact observation.
	func ok() -> bool:
		return errors.is_empty()

	func row(id: int) -> Row:
		for candidate: Row in rows:
			if candidate.id == id:
				return candidate
		return null

	func worn(slot: String) -> Row:
		for candidate: Row in rows:
			if candidate.equipped and candidate.slot == slot:
				return candidate
		return null


static func read(raw: Variant) -> Bag:
	var bag := Bag.new()
	if typeof(raw) != TYPE_DICTIONARY:
		bag.errors.append("bag is not a dictionary")
		return bag
	var data: Dictionary = raw
	for key: String in ["weight_g", "max_weight_g", "used_slots", "max_slots"]:
		if typeof(data.get(key)) != TYPE_INT or int(data[key]) < 0:
			bag.errors.append("bag.%s must be a non-negative integer" % key)
	if typeof(data.get("items")) != TYPE_ARRAY:
		bag.errors.append("bag.items must be an array")
	if not bag.ok():
		return bag
	bag.weight_g = data.weight_g
	bag.max_weight_g = data.max_weight_g
	bag.used_slots = data.used_slots
	bag.max_slots = data.max_slots
	if bag.max_slots % COLUMNS != 0:
		bag.errors.append("bag.max_slots %d is not a whole number of %d-cell lines" % [bag.max_slots, COLUMNS])
	bag.lines = bag.max_slots / COLUMNS
	var seen := {}
	var items: Array = data.items
	for index in items.size():
		var row := _row(items[index], index, bag)
		if row == null:
			continue
		if seen.has(row.id):
			bag.errors.append("items[%d] repeats observed_id %d" % [index, row.id])
			continue
		seen[row.id] = true
		bag.rows.append(row)
	return bag


static func _row(raw: Variant, index: int, bag: Bag) -> Row:
	var where := "items[%d]" % index
	if typeof(raw) != TYPE_DICTIONARY:
		bag.errors.append("%s is not a dictionary" % where)
		return null
	var data: Dictionary = raw
	var problems := PackedStringArray()
	for key: String in ["observed_id", "count", "weight_g", "x", "y", "width", "height"]:
		_expect(data, key, TYPE_INT, "an integer", problems)
	for key: String in ["name", "slot", "description", "appearance"]:
		_expect(data, key, TYPE_STRING, "a string", problems)
	for key: String in ["equipped", "identified", "rotated"]:
		_expect(data, key, TYPE_BOOL, "a boolean", problems)
	var actions: Variant = data.get("actions")
	if not data.has("actions"):
		problems.append("actions is missing")
	elif typeof(actions) != TYPE_ARRAY:
		problems.append("actions must be an array")
	else:
		for action: Variant in actions:
			if typeof(action) != TYPE_STRING and typeof(action) != TYPE_STRING_NAME:
				problems.append("actions must hold strings")
				break
	var retry: Variant = data.get("retry_tick")
	if retry != null and (typeof(retry) != TYPE_INT or int(retry) < 0):
		problems.append("retry_tick must be null or a non-negative integer")
	if problems.is_empty():
		if data.has("gear_stats"):
			_check_gear(data, problems)
		if data.has("durability"):
			_check_durability(data, problems)
		# As with the numbers below, a material that gives an unidentified piece away is a broken row.
		if data.has("material"):
			if typeof(data.material) != TYPE_STRING or data.material == "":
				problems.append("material must be a non-empty string")
			elif data.slot == "" or not data.identified:
				problems.append("material on a row that may not have one")
		if data.has("refill_key"):
			if typeof(data.refill_key) != TYPE_STRING or data.refill_key == "":
				problems.append("refill_key must be a non-empty string")
			elif data.slot != "" or not data.identified:
				problems.append("refill_key on a row that may not have one")
		if int(data.observed_id) <= 0:
			problems.append("observed_id must be positive")
		if int(data.count) < 1 or int(data.weight_g) < 0:
			problems.append("count and weight_g are out of range")
		if int(data.width) < 1 or int(data.height) < 1:
			problems.append("width and height must be positive")
		if str(data.name) == "":
			problems.append("name is empty")
		if data.slot != "" and not SLOTS.has(data.slot):
			problems.append("slot %s is not an equipment slot" % data.slot)
		if data.equipped and data.slot == "":
			problems.append("equipped without a slot")
		var area := Rect2i(int(data.x), int(data.y), int(data.width), int(data.height))
		if data.equipped:
			if area.position != Vector2i(-1, -1):
				problems.append("equipped items have no tray cell")
		elif area.position.x < 0 or area.position.y < 0 or area.end.x > COLUMNS or area.end.y > bag.lines:
			problems.append("tray cell %s lies outside the %d×%d tray" % [area, COLUMNS, bag.lines])
	if not problems.is_empty():
		bag.errors.append("%s: %s" % [where, "; ".join(problems)])
		return null
	var row := Row.new()
	row.id = data.observed_id
	row.name = data.name
	row.count = data.count
	row.weight_g = data.weight_g
	row.slot = data.slot
	row.equipped = data.equipped
	row.identified = data.identified
	row.description = data.description
	row.appearance = data.appearance
	row.look = ItemLook.public_key(data)
	row.material = ItemLook.public_material(data)
	row.broken = ItemLook.public_broken(data)
	row.cell = Vector2i(data.x, data.y)
	row.size = Vector2i(data.width, data.height)
	row.rotated = data.rotated
	row.retry_tick = -1 if retry == null else int(retry)
	row.gear = data.get("gear_stats", {})
	row.durability = data.get("durability", {})
	row.refill_key = data.get("refill_key", "")
	for action: Variant in actions:
		var text := str(action)
		if ROW_ACTIONS.has(text):
			if not row.actions.has(text):
				row.actions.append(text)
		elif not row.unknown_actions.has(text):
			row.unknown_actions.append(text)
	return row


## How long until the next appraisal attempt, in words a player reads.
## Returns "" when no retry time is published.
static func retry_text(retry_tick: int, now_tick: int, ticks_per_second: float) -> String:
	if retry_tick < 0 or ticks_per_second <= 0.0:
		return ""
	var seconds := ceili((retry_tick - now_tick) / ticks_per_second)
	if seconds <= 0:
		return "今すぐ再鑑定できます"
	if seconds < 60:
		return "再鑑定まであと約 %d 秒" % seconds
	var minutes := ceili(seconds / 60.0)
	if minutes < 60:
		return "再鑑定まであと約 %d 分" % minutes
	return "再鑑定まであと約 %d 時間 %d 分" % [minutes / 60, minutes % 60]


## Numbers for a piece its holder has not identified would be a leak, so they break the contract
## like a wrong field does, and nothing of them is shown.
static func _check_gear(data: Dictionary, problems: PackedStringArray) -> void:
	var fields: Array = GEAR_FIELDS.get(data.slot, [])
	if fields.is_empty() or not data.identified:
		problems.append("gear_stats on a row that may not have them")
	elif typeof(data.gear_stats) != TYPE_DICTIONARY or data.gear_stats.size() != fields.size():
		problems.append("gear_stats must hold exactly %s" % [fields])
	else:
		for key: String in fields:
			if typeof(data.gear_stats.get(key)) != TYPE_INT or int(data.gear_stats[key]) < 0:
				problems.append("gear_stats.%s must be a non-negative integer" % key)


## The same leak rule as _check_gear.
static func _check_durability(data: Dictionary, problems: PackedStringArray) -> void:
	var left: Variant = data.durability
	if data.slot == "" or not data.identified:
		problems.append("durability on a row that may not have it")
	elif typeof(left) != TYPE_DICTIONARY or left.size() != 3 or typeof(left.get("points")) != TYPE_INT \
			or typeof(left.get("max")) != TYPE_INT or typeof(left.get("condition")) != TYPE_STRING:
		problems.append("durability must hold points, max and condition")
	elif left.points < 0 or left.max < 1 or left.points > left.max or not CONDITIONS.has(left.condition):
		problems.append("durability is out of range")


## A field the observer left out and one it sent with the wrong type are told apart.
static func _expect(data: Dictionary, key: String, type: int, what: String, problems: PackedStringArray) -> void:
	if not data.has(key):
		problems.append("%s is missing" % key)
	elif typeof(data[key]) != type:
		problems.append("%s must be %s" % [key, what])
