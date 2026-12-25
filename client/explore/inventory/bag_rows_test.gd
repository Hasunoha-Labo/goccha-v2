extends SceneTree
## The bag contract reads an intact observation into typed rows, and refuses to vouch for one
## with a missing or mistyped field. Fields the observer does not know are not errors.
const Contract := preload("bag_rows.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const Items := preload("item_text.gd")
const LEFT := {"points": 12, "max": 40, "condition": "worn"}
const GEAR := {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}


static func good_row(id := 11) -> Dictionary:
	return {
		"observed_id": id, "name": "未鑑定の槍", "count": 1, "weight_g": 4200, "slot": "hand",
		"equipped": false, "identified": false, "description": "", "appearance": "spear",
		"actions": ["equip", "move", "rotate", "identify"], "x": 0, "y": 0, "width": 1, "height": 4,
		"rotated": false, "retry_tick": null,
	}


static func good_bag(rows: Array) -> Dictionary:
	return {"items": rows, "used_slots": 4, "max_slots": 32, "weight_g": 4200, "max_weight_g": 30000}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_intact, _unknowns, _broken_fields, _broken_bag, _placement, _retry, _refusals],
			func() -> void: pass,
			func(count: int) -> String: return "bag contract: %d cases" % count)


func _intact() -> String:
	var worn := good_row(12)
	worn.merge({"equipped": true, "x": -1, "y": -1, "identified": true, "name": "鉄製の剣",
			"appearance": "sword", "actions": ["unequip"], "retry_tick": 840}, true)
	var bag := Contract.read(good_bag([good_row(), worn]))
	if not bag.ok() or bag.rows.size() != 2 or bag.lines != 4:
		return "intact bag rejected: %s" % [bag.errors]
	var spear := bag.row(11)
	if spear.size != Vector2i(1, 4) or spear.retry_tick != -1 or not spear.offers("identify"):
		return "row fields lost"
	worn.gear_stats = GEAR.duplicate()
	if Contract.read(good_bag([worn])).row(12).gear != GEAR or not bag.row(12).gear.is_empty():
		return "gear numbers lost, or made up where the row has none"
	worn.durability = LEFT.duplicate()
	if Contract.read(good_bag([worn])).row(12).durability != LEFT or not bag.row(12).durability.is_empty():
		return "durability lost, or made up where the row has none"
	worn.material = "silver"
	if Contract.read(good_bag([worn])).row(12).material != "silver" or bag.row(12).material != "":
		return "the material is lost, or made up where the row has none"
	if bag.worn("hand") != bag.row(12) or bag.row(12).retry_tick != 840:
		return "worn lookup or retry tick"
	return ""


func _unknowns() -> String:
	var row := good_row()
	row.description = ""
	row.appearance = ""
	row.erase("retry_tick")
	row.actions = ["move", "teleport", "pack", "move"]
	var bag := Contract.read(good_bag([row]))
	if not bag.ok():
		return "legitimate unknowns treated as errors: %s" % [bag.errors]
	var read := bag.row(11)
	if read.actions != PackedStringArray(["move"]) or read.unknown_actions != PackedStringArray(["teleport", "pack"]):
		return "unknown or bag-only actions leaked into the row: %s %s" % [read.actions, read.unknown_actions]
	return ""


func _broken_fields() -> String:
	var cases := {
		"missing x": func(r: Dictionary) -> void: r.erase("x"),
		"string weight": func(r: Dictionary) -> void: r.weight_g = "4200",
		"float width": func(r: Dictionary) -> void: r.width = 1.0,
		"null actions": func(r: Dictionary) -> void: r.actions = null,
		"number in actions": func(r: Dictionary) -> void: r.actions = ["move", 3],
		"text retry": func(r: Dictionary) -> void: r.retry_tick = "840",
		"negative retry": func(r: Dictionary) -> void: r.retry_tick = -5,
		"int identified": func(r: Dictionary) -> void: r.identified = 0,
		"id zero": func(r: Dictionary) -> void: r.observed_id = 0,
		"unknown slot": func(r: Dictionary) -> void: r.slot = "tail",
		"worn without slot": func(r: Dictionary) -> void: r.merge({"slot": "", "equipped": true, "x": -1, "y": -1}, true),
		"worn with a cell": func(r: Dictionary) -> void: r.equipped = true,
		"missing name": func(r: Dictionary) -> void: r.erase("name"),
		"a material for an unidentified piece": func(r: Dictionary) -> void: r.material = "silver",
		"a material on a supply": func(r: Dictionary) -> void: r.merge({"identified": true, "slot": "", "material": "silver"}, true),
		"an empty material": func(r: Dictionary) -> void: r.merge({"identified": true, "material": ""}, true),
		"no text for a material": func(r: Dictionary) -> void: r.merge({"identified": true, "material": null}, true),
		"numbers for an unidentified piece": func(r: Dictionary) -> void: r.gear_stats = GEAR.duplicate(),
		"null numbers": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": null}, true),
		"a number missing": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": {"force": 30, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}}, true),
		"a number as a float": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": GEAR.merged({"reach": 1536.0}, true)}, true),
		"a negative time": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": GEAR.merged({"windup_ticks": -1}, true)}, true),
		"a number too many": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": GEAR.merged({"speed": 3})}, true),
		"armour numbers on a weapon": func(r: Dictionary) -> void: r.merge({"identified": true, "gear_stats": {"thickness": 219, "hardness": 60}}, true),
		"durability of an unidentified piece": func(r: Dictionary) -> void: r.durability = LEFT.duplicate(),
		"durability of a supply": func(r: Dictionary) -> void: r.merge({"identified": true, "slot": "", "durability": LEFT}, true),
		"null durability": func(r: Dictionary) -> void: r.merge({"identified": true, "durability": null}, true),
		"durability without its condition": func(r: Dictionary) -> void: r.merge({"identified": true, "durability": {"points": 12, "max": 40}}, true),
		"an unknown condition": func(r: Dictionary) -> void: r.merge({"identified": true, "durability": LEFT.merged({"condition": "rusty"}, true)}, true),
		"more durability than its whole": func(r: Dictionary) -> void: r.merge({"identified": true, "durability": LEFT.merged({"points": 41}, true)}, true),
		"durability as a float": func(r: Dictionary) -> void: r.merge({"identified": true, "durability": LEFT.merged({"points": 12.0}, true)}, true),
		"a refill key on gear": func(r: Dictionary) -> void: r.merge({"identified": true, "refill_key": "spear"}, true),
		"a refill key on an unidentified piece": func(r: Dictionary) -> void: r.merge({"slot": "", "refill_key": "salve"}, true),
		"an empty refill key": func(r: Dictionary) -> void: r.merge({"identified": true, "slot": "", "refill_key": ""}, true),
		"a refill key as a name": func(r: Dictionary) -> void: r.merge({"identified": true, "slot": "", "refill_key": &"salve"}, true),
		"numbers on a supply": func(r: Dictionary) -> void: r.merge({"identified": true, "slot": "", "gear_stats": GEAR.duplicate()}, true),
	}
	for label: String in cases:
		var row := good_row()
		cases[label].call(row)
		var bag := Contract.read(good_bag([row]))
		if bag.ok() or bag.row(11) != null:
			return "accepted a row with %s" % label
	var bare := good_row()
	bare.erase("x")
	bare.weight_g = "4200"
	var told := "; ".join(Contract.read(good_bag([bare])).errors)
	if not told.contains("x is missing") or not told.contains("weight_g must be an integer") or told.contains("x must be"):
		return "missing and mistyped fields not told apart: %s" % told
	var twice := Contract.read(good_bag([good_row(), good_row()]))
	if twice.ok():
		return "accepted a repeated observed_id"
	return ""


func _broken_bag() -> String:
	for raw: Variant in [null, [], {"items": []}, good_bag([]).merged({"max_slots": 30}, true),
			good_bag([]).merged({"weight_g": "0"}, true), good_bag([]).merged({"items": {}}, true)]:
		if Contract.read(raw).ok():
			return "accepted bag %s" % [raw]
	if not Contract.read(good_bag([])).ok():
		return "an empty bag is valid"
	return ""


func _placement() -> String:
	var outside := good_row()
	outside.merge({"x": 7, "width": 2, "height": 1}, true)
	var below := good_row()
	below.merge({"y": 1}, true)
	for row: Dictionary in [outside, below]:
		if Contract.read(good_bag([row])).ok():
			return "accepted a cell outside the tray: %s" % [row]
	return ""


func _retry() -> String:
	var expected := {
		[-1, 0, 30.0]: "", [300, 300, 30.0]: "今すぐ再鑑定できます", [301, 300, 30.0]: "再鑑定まであと約 1 秒",
		[600, 0, 30.0]: "再鑑定まであと約 20 秒", [3600, 0, 30.0]: "再鑑定まであと約 2 分",
		[30 * 3600 * 2, 0, 30.0]: "再鑑定まであと約 2 時間 0 分",
	}
	for args: Array in expected:
		var text := Contract.retry_text(args[0], args[1], args[2])
		if text != expected[args]:
			return "retry %s read %s" % [args, text]
		if text.contains("tick"):
			return "retry shows ticks"
	return ""


## Every refusal the bridge can answer reads as words, never as its raw code.
func _refusals() -> String:
	for code: String in BagContract.REFUSALS:
		var text := Items.refusal(code)
		if text == "" or text.contains(code) or text.to_utf8_buffer().size() == text.length():
			return "refusal %s shown as %s" % [code, text]
	if Items.refusal("cooldown") != "まだ手がかりが掴めない。しばらく時間を置こう。" or Items.refusal("strange") != "今はできない":
		return "refusal wording differs from v1 or leaks an unknown code"
	return ""
