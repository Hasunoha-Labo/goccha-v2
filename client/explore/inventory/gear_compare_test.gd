extends SceneTree
## What the item card says a piece would change. Differences appear only between two pieces of one
## slot whose numbers are both published in the same observation; nothing is kept from another one.
const Contract := preload("bag_rows.gd")
const ContractTest := preload("bag_rows_test.gd")
const Card := preload("item_card.gd")
const Durability := preload("durability_gauge.gd")
const Items := preload("item_text.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const SWORD := {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16}
## What the world gives for a broken weapon: the bare hand's blow.
const BARE := {"force": 18, "hardness": 40, "reach": 1440, "windup_ticks": 16, "recovery_ticks": 28}
const SPEAR := {"force": 28, "hardness": 60, "reach": 2304, "windup_ticks": 20, "recovery_ticks": 24}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_directions, _same, _units, _unknown, _transfer, _worn_down],
			func() -> void: pass,
			func(count: int) -> String: return "gear comparison: %d cases" % count)


## A bag row; numbers of null stand for a piece without them.
func _piece(id: int, title: String, numbers: Variant, worn: bool, slot := "hand", weight := 3600) -> Dictionary:
	var row := ContractTest.good_row(id)
	row.merge({"name": title, "slot": slot, "identified": true, "weight_g": weight, "description": "説明",
			"equipped": worn, "x": -1 if worn else id % 8, "y": -1 if worn else 0}, true)
	if numbers != null:
		row.gear_stats = numbers.duplicate()
	return row


## The card's rows for `id`, or null when the bag is not a valid observation.
func _lines(rows: Array, id: int) -> Variant:
	var bag := Contract.read(ContractTest.good_bag(rows))
	return Card.item_rows(bag.row(id), bag, "") if bag.ok() else null


## Every difference as [text, better].
func _chips(lines: Array) -> Array:
	var chips := []
	for line: Array in lines:
		if line[0] is Array:
			chips.append_array(line)
	return chips


func _says(lines: Array, words: String) -> bool:
	return lines.any(func(line: Array) -> bool: return line[0] is String and line[0].contains(words))


## Shorter times and less weight are better; more of the rest is.
func _directions() -> String:
	var sword := _piece(1, "鉄製の剣", SWORD, true)
	var spear := _piece(2, "鉄製の槍", SPEAR, false, "hand", 4200)
	var lines: Variant = _lines([sword, spear], 2)
	if lines == null or not _says(lines, "比較（装備中の鉄製の剣）") or _says(lines, "現在の装備"):
		return "no comparison: %s" % [lines]
	if _chips(lines) != [["勢い -2", false], ["間合い +0.75 m", true], ["予備 +0.16 秒", false], ["硬直 +0.13 秒", false], ["重さ +0.6s", false]]:
		return "spear for sword: %s" % [_chips(lines)]
	lines = _lines([_piece(1, "鉄製の剣", SWORD, false), _piece(2, "鉄製の槍", SPEAR, true, "hand", 4200)], 1)
	if _chips(lines) != [["勢い +2", true], ["間合い -0.75 m", false], ["予備 -0.16 秒", true], ["硬直 -0.13 秒", true], ["重さ -0.6s", true]]:
		return "sword for spear: %s" % [_chips(lines)]
	lines = _lines([_piece(3, "鉄製の胸当て", {"thickness": 75, "hardness": 60}, true, "body", 3000),
			_piece(4, "鉄製の鱗鎧", {"thickness": 219, "hardness": 60}, false, "body", 6200)], 4)
	if _chips(lines) != [["厚さ +1.44 mm", true], ["重さ +3.2s", false]]:
		return "scale for breastplate: %s" % [_chips(lines)]
	return ""


func _same() -> String:
	var lines: Variant = _lines([_piece(1, "鉄製の剣", SWORD, true), _piece(2, "鉄製の剣", SWORD, false)], 2)
	if not _chips(lines).is_empty() or not _says(lines, "性能差なし"):
		return "two alike: %s" % [lines]
	return ""


## The descriptions' own rounding (equipment.rs readable_units_round_once_at_output).
func _units() -> String:
	var told := [Items.metres(1536), Items.metres(2304), Items.metres(1024), Items.metres(10240),
			Items.seconds(10), Items.seconds(20), Items.seconds(64), Items.seconds(1),
			Items.millimetres(219), Items.millimetres(140), Items.millimetres(100), Items.millimetres(5)]
	if told != ["1.5 m", "2.25 m", "1 m", "10 m", "0.16 秒", "0.31 秒", "1 秒", "0.02 秒", "2.19 mm", "1.4 mm", "1 mm", "0.05 mm"]:
		return "units read %s" % [told]
	return ""


## Without both pieces' numbers there is no comparison, no difference and no stand-in value.
func _unknown() -> String:
	var sword := _piece(1, "鉄製の剣", SWORD, true)
	var spear := _piece(2, "鉄製の槍", SPEAR, false, "hand", 4200)
	var hidden := _piece(2, "未鑑定の槍", null, false, "hand", 4200)
	hidden.identified = false
	var cases := {
		"an unidentified spear": [[sword, hidden], true],
		"an empty hand": [[spear], false],
		"only armour worn": [[_piece(3, "鉄製の鱗鎧", {"thickness": 219, "hardness": 60}, true, "body"), spear], false],
		"the worn piece itself": [[_piece(2, "鉄製の槍", SPEAR, true)], false],
		"a supply": [[sword, _piece(2, "砥石", null, false, "")], false],
	}
	for label: String in cases:
		var lines: Variant = _lines(cases[label][0], 2)
		if lines == null:
			return "%s: not a valid bag" % label
		if _says(lines, "比較") or _says(lines, "性能差なし") or not _chips(lines).is_empty() or _says(lines, "重さ"):
			return "%s is compared: %s" % [label, lines]
		if _says(lines, "現在の装備") != cases[label][1]:
			return "%s: the worn piece is %s" % [label, "named" if not cases[label][1] else "not named"]
	return ""


## The same piece in another's bag, who has not identified it, and back: each card tells only
## what its own observation publishes. A leaked number voids the bag rather than show.
func _transfer() -> String:
	var sword := _piece(1, "鉄製の剣", SWORD, true)
	var known := _piece(2, "鉄製の槍", SPEAR, false, "hand", 4200)
	var unknown := _piece(2, "未鑑定の槍", null, false, "hand", 4200)
	unknown.identified = false
	var first: Variant = _lines([sword, known], 2)
	var second: Variant = _lines([sword, unknown], 2)
	if _chips(first).size() != 5 or not _chips(second).is_empty() or _says(second, "鉄製の槍"):
		return "knowledge went over: %s" % [second]
	if _lines([sword, known], 2) != first:
		return "the numbers did not come back: %s" % [first]
	var leaked := unknown.merged({"gear_stats": SPEAR})
	return "" if _lines([sword, leaked], 2) == null else "a leaked number is accepted"


## A piece's card tells what is left of it. A broken one gives nothing until it is mended: its
## numbers are dim, and it is compared by what counts now.
func _worn_down() -> String:
	var sword := _piece(1, "鉄製の剣", BARE, true)
	sword.durability = {"points": 0, "max": 40, "condition": "broken"}
	var spear := _piece(2, "鉄製の槍", SPEAR, false, "hand", 4200)
	spear.durability = {"points": 45, "max": 45, "condition": "good"}
	var gauges := func(lines: Array) -> Array:
		return lines.filter(func(line: Array) -> bool: return line[0] is Dictionary).map(func(line: Array) -> Dictionary: return line[0])
	var broken: Array = _lines([sword, spear], 1)
	if gauges.call(broken) != [sword.durability]:
		return "a broken sword: %s" % [broken]
	var beside: Array = _lines([sword, spear], 2)
	if gauges.call(beside) != [spear.durability] or not _says(beside, "比較（装備中の鉄製の剣・破損）") or _chips(beside) != [
			["勢い +10", true], ["硬さ +20", true], ["間合い +0.84 m", true], ["予備 +0.06 秒", false], ["硬直 -0.06 秒", true], ["重さ +0.6s", false]]:
		return "a spear for a broken sword: %s" % [beside]
	var dim := func(lines: Array) -> bool:
		return lines.any(func(line: Array) -> bool: return line[0] is String and line[0] == "説明" and line[1] == Card.UiStyle.STONE)
	if not dim.call(broken) or dim.call(beside):
		return "the numbers that do not count: %s, %s" % [broken, beside]
	var hidden := _piece(2, "未鑑定の槍", null, false, "hand", 4200)
	hidden.identified = false
	var unknown: Array = _lines([sword, hidden], 2)
	if not dim.call(unknown) or unknown[-1] != [sword.durability] or not _chips(unknown).is_empty():
		return "an unknown spear for a broken sword: %s" % [unknown]
	var whole := sword.merged({"gear_stats": SWORD, "durability": {"points": 40, "max": 40, "condition": "good"}}, true)
	var snapped := spear.merged({"gear_stats": BARE, "durability": {"points": 0, "max": 45, "condition": "broken"}}, true)
	var lost: Array = _lines([whole, snapped], 2)
	if not dim.call(lost) or not _says(lost, "比較（装備中の鉄製の剣）") or _chips(lost)[0] != ["勢い -12", false]:
		return "a broken spear for a sword: %s" % [lost]
	var vest := _piece(3, "鉄製の胸当て", {"thickness": 0, "hardness": 0}, true, "body", 2400)
	vest.durability = {"points": 0, "max": 35, "condition": "broken"}
	var mail: Array = _lines([vest, _piece(4, "鉄製の鱗鎧", {"thickness": 219, "hardness": 60}, false, "body", 6200)], 4)
	if _chips(mail).slice(0, 2) != [["厚さ +2.19 mm", true], ["硬さ +60", true]]:
		return "scale for a broken vest: %s" % [mail]
	sword.gear_stats = SWORD
	sword.durability = {"points": 12, "max": 40, "condition": "worn"}
	var compared: Array = _lines([sword, spear], 2)
	if gauges.call(compared) != [spear.durability]:
		return "a spear for a worn sword: %s" % [compared]
	var texts := {"good": "耐久 45 / 45　良好", "worn": "耐久 12 / 40　摩耗", "broken": "耐久 0 / 40　破損", "used": "耐久 28 / 40　中古"}
	for left: Dictionary in [spear.durability, sword.durability, {"points": 0, "max": 40, "condition": "broken"},
			{"points": 28, "max": 40, "condition": "used"}]:
		if Durability.caption(left) != texts[left.condition]:
			return "%s reads %s" % [left, Durability.caption(left)]
	return ""
