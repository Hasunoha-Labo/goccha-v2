extends SceneTree
## The loot answer reads into the bag's typed rows, offers only the loot commands, and a broken or
## leaking row takes the right to send commands away.
const Loot := preload("loot_rows.gd")
const BagTest := preload("res://explore/inventory/bag_rows_test.gd")
const Runner := preload("res://explore/tests/case_runner.gd")


## A row as query_loot answers it: a bag row without its place in the tray.
static func good_row(id: int, changes := {}) -> Dictionary:
	var row := BagTest.good_row(id)
	for key: String in Loot.UNPLACED:
		row.erase(key)
	row.actions = ["take", "take_equip"]
	row.merge(changes, true)
	return row


static func good_loot(items: Array, name := "鉄甲虫") -> Dictionary:
	return {"reason": "", "name": name, "items": items, "take_all_blocked": ""}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_intact, _actions, _blocked, _refused, _broken, _hidden],
			func() -> void: pass,
			func(count: int) -> String: return "loot contract: %d cases" % count)


func _intact() -> String:
	var gear := {"thickness": 219, "hardness": 60}
	var loot := Loot.read(good_loot([good_row(21), good_row(22, {"slot": "body", "identified": true,
			"gear_stats": gear, "count": 3, "width": 2, "height": 2})]))
	if not loot.ok() or loot.reason != "" or loot.title != "鉄甲虫" or loot.rows.size() != 2:
		return "intact loot rejected: %s" % [loot.errors]
	var armor: Variant = loot.row(22)
	if armor.gear != gear or armor.size != Vector2i(2, 2) or armor.equipped or armor.retry_tick != -1:
		return "the armor was misread"
	if loot.row(23) != null:
		return "an id from elsewhere has a row"
	var unnamed := Loot.read({"reason": "", "items": [], "take_all_blocked": ""})
	return "" if unnamed.ok() and unnamed.title == "" and unnamed.rows.is_empty() else "an unnamed empty body was rejected"


## Bag commands, the whole-body command and unknown words never become something to press.
func _actions() -> String:
	var loot := Loot.read(good_loot([good_row(21, {"actions": ["take_use", "equip", "take", "take_all", "steal", "take"]})]))
	var row: Variant = loot.row(21)
	return "" if loot.ok() and row.actions == PackedStringArray(["take", "take_use"]) else "offers %s" % [row.actions]


## Only the two limits can keep what is left there; a missing, mistyped or other word is broken.
func _blocked() -> String:
	for word: String in ["", "no_space", "too_heavy"]:
		var loot := Loot.read(good_loot([good_row(21)]).merged({"take_all_blocked": word}, true))
		if not loot.ok() or loot.blocked != word:
			return "%s was read as %s, %s" % [word, loot.blocked, loot.errors]
	for word: Variant in [null, 1, true, "out_of_reach", "full"]:
		if Loot.read(good_loot([good_row(21)]).merged({"take_all_blocked": word}, true)).ok():
			return "accepted %s" % [word]
	var silent := good_loot([good_row(21)])
	silent.erase("take_all_blocked")
	return "accepted no word at all" if Loot.read(silent).ok() else ""


func _refused() -> String:
	for raw: Dictionary in [{"reason": "out_of_reach", "items": []}, {"reason": "unavailable"},
			{"reason": "out_of_reach", "items": [good_row(21)]}]:
		var loot := Loot.read(raw)
		if not loot.ok() or loot.reason != raw.reason or not loot.rows.is_empty():
			return "%s was read as %s" % [raw, loot.rows]
	return ""


func _broken() -> String:
	var broken := [null, [], {}, {"reason": 3, "items": []}, {"reason": ""}, good_loot([]).merged({"items": {}}, true),
		good_loot([]).merged({"name": 4}, true), good_loot([7]), good_loot([good_row(21), good_row(21)]),
		good_loot([good_row(0)]), good_loot([good_row(21, {"count": 0})]), good_loot([good_row(21, {"width": 0})]),
		good_loot([good_row(21, {"slot": "tail"})]), good_loot([good_row(21, {"weight_g": 1.5})])]
	for key: String in good_row(21):
		var row := good_row(21)
		row.erase(key)
		broken.append(good_loot([row]))
	for raw: Variant in broken:
		if Loot.read(raw).ok():
			return "accepted %s" % [raw]
	return ""


## Numbers of a piece nobody has appraised are a leak: the row is not shown at all.
func _hidden() -> String:
	var leak := {"gear_stats": {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}}
	var loot := Loot.read(good_loot([good_row(21, leak), good_row(22)]))
	return "" if not loot.ok() and loot.row(21) == null and loot.row(22) != null else "the leaking row is shown"
