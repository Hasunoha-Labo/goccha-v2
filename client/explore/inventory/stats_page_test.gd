extends "folio_stage.gd"
## The status page of the folio: how it opens, that it tells what the world answered and nothing
## else, and that it stands clear of the screen's edges and the hotbar at any size.

const StatsPage := preload("stats_page.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const SEED := 121


func _suite() -> String:
	return "stats_page_test"


func _cases() -> Array:
	return [_shows_the_traveller_of_the_game, _every_slot_has_a_place, _opens_and_closes, _tells_what_the_world_answers, _stands_at_every_size, _a_worn_piece_has_its_card]


static func _own() -> Dictionary:
	return {
		"points": {"strength": 10, "dexterity": 10, "vitality": 10, "perception": 10, "intellect": 11},
		"most_load_g": 29000, "recovery_per_hour": 60, "appraisal": {"perception": 0, "intellect": 44},
		"blow": {"force": 30, "hardness": 60, "reach": 1536, "windup_ticks": 10, "recovery_ticks": 16},
		"cover": {"thickness": 219, "hardness": 60},
	}


## What `_own` tells of: the blow of the sword in the hand and what the mail covers.
func _dressed() -> Array:
	var rows := _rows()
	rows[3].merge({"equipped": true, "actions": ["unequip"], "x": -1, "y": -1}, true)
	return rows


func _start() -> String:
	if ui.port != port:
		world.own = _own()
		var failure := await _mount()
		if failure != "":
			return failure
	world.own = _own()
	_observe(_dressed())
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _frame()
	return ""


func _shown() -> String:
	return ui.page if ui.book.visible else "closed"


## The new game itself, with the issued sword and mail picked up and put on: the page and the status
## beside it tell of the same body. The cases after this one read a fixed observation instead.
func _shows_the_traveller_of_the_game() -> String:
	var hands := RealFight.new(drive)
	for key: String in ["sword", "scale_armor"]:
		var id: int = await hands.carried(key)
		var failure := await hands.wear(id) if id != 0 else "no %s at the start" % key
		if failure != "":
			return failure
	drive.tap(KEY_K)
	await _frame()
	if _shown() != "stats":
		return "K left the folio at " + _shown()
	var bag: Dictionary = hands.port.objects.bag
	var worn: Array = bag.items.filter(func(row: Dictionary) -> bool: return row.equipped)
	var least: int = worn.reduce(func(sum: int, row: Dictionary) -> int: return sum + row.weight_g, 0)
	if worn.size() != 2 or bag.weight_g < least:
		return "%d pieces worn, %d g of %d g carried" % [worn.size(), least, bag.weight_g]
	if not await _shot("stats_page"):
		return "no still"
	drive.tap(KEY_K)
	await _frame()
	return "" if _shown() == "closed" else "a second K left the folio at " + _shown()


## A slot of the world without a place here would have no row.
func _every_slot_has_a_place() -> String:
	var here := StatsPage.PLACES.map(func(place: Array) -> String: return place[2])
	for slot: String in BagContract.WORN_SLOTS:
		if slot not in here:
			return "the world names %s, the folio %s" % [slot, here]
	return ""


func _opens_and_closes() -> String:
	var failure := await _start()
	if failure != "":
		return failure
	drive.tap(KEY_ESCAPE)
	await _frame()
	# What was open, what is done, what is open then.
	for step: Array in [["closed", KEY_K, "stats"], ["stats", KEY_K, "closed"], ["closed", KEY_TAB, "bag"], ["bag", KEY_K, "stats"],
			["stats", KEY_TAB, "bag"], ["bag", "StatsTab", "stats"], ["stats", "StatsTab", "stats"], ["stats", KEY_T, "stats"], ["stats", "BagTab", "bag"],
			["bag", KEY_K, "stats"], ["stats", KEY_ESCAPE, "closed"], ["closed", KEY_TAB, "bag"], ["bag", KEY_TAB, "closed"]]:
		if _shown() != step[0]:
			return "%s before %s" % [_shown(), step]
		if step[1] is String:
			drive.click(MOUSE_BUTTON_LEFT, _center(step[1]))
		else:
			drive.tap(step[1])
		await _frame()
		var pages := [_node("BagPage").is_visible_in_tree(), _node("StatsPage").is_visible_in_tree(), _node("GearTag").is_visible_in_tree()]
		var on: String = step[2]
		var closes: String = ui._tabs.close_button.tooltip_text
		if on != "closed" and closes != "閉じる (%s・Esc)" % ("K" if on == "stats" else "Tab"):
			return "%s is said to %s" % [on, closes]
		if _shown() != on or pages != [on == "bag", on == "stats", on == "bag"]:
			return "%s came to %s, bag, status and tag %s" % [step, _shown(), pages]
	# Both keys before the folio has seen the first: the one after them opens the bag.
	drive.tap(KEY_K)
	drive.tap(KEY_K)
	drive.tap(KEY_TAB)
	await _frame()
	if _shown() != "bag":
		return "K, K and Tab at once came to " + _shown()
	drive.tap(KEY_TAB)
	await _frame()
	return "" if world.commands.is_empty() else "a key of the status page sent %s" % [world.commands]


func _texts(under: String) -> PackedStringArray:
	var out := PackedStringArray()
	var from := _node(under)
	for label: Label in from.find_children("*", "Label", true, false) if from != null else []:
		out.append(label.text)
	return out


## Every number is the world's own, and a field the world has nothing for is unlit and says so.
func _tells_what_the_world_answers() -> String:
	var failure := await _start()
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	drive.tap(KEY_K)
	var dice := RandomNumberGenerator.new()
	dice.seed = SEED
	for i in 60:
		var own := _own()
		var wants := {
			"Cover": ["守り", "2.19 mm", "硬60"], "Blow": ["一撃の硬さ", "60"], "BlowTime": ["一撃の時間", "0.16+0.25", "秒"],
			"WornHand": ["右手", "鉄製の剣", "勢い", "30", "間合い", "1.5 m"],
		}
		var has_progress := dice.randf() < 0.5
		if has_progress:
			own.progress = {}
		for ability: String in StatsPage.ABILITIES:
			own.points[ability] = dice.randi_range(1, 100)
			wants[ability.capitalize()] = [StatsPage.ABILITIES[ability][1], str(own.points[ability])]
			if dice.randf() < 0.3:
				own.points.erase(ability)
				wants[ability.capitalize()][1] = StatsPage.NONE
			elif has_progress and dice.randf() < 0.7:
				own.progress[ability] = Vector2i(dice.randi_range(0, 59), 60)
		for later: Array in [["evasion", "Evasion", "DV", "%d"], ["accuracy", "Accuracy", "命中", "%+d"], ["magic_power", "MagicPower", "魔力", "%d"],
				["magic_guard", "MagicGuard", "魔防", "%d"], ["critical_permille", "CriticalPermille", "会心", "%.1f%%"]]:
			var known := dice.randf() < 0.5
			var value := dice.randi_range(0 if later[0] == "critical_permille" else -5, 40)
			if known:
				own[later[0]] = value
			var shown: String = StatsPage.NONE if not known else later[3] % (value / 10.0 if later[0] == "critical_permille" else value)
			wants[later[1]] = [later[2], shown]
		for plaque: Array in [["allegiance", "Allegiance", "所属", "冒険者ギルド"], ["camp", "Camp", "野営地", "北の森"]]:
			var known := dice.randf() < 0.5
			if known:
				own[plaque[0]] = plaque[3]
			wants[plaque[1]] = [plaque[2], plaque[3] if known else StatsPage.NONE]
		var skills := {}
		for skill: String in StatsPage.SKILLS:
			var level := dice.randi_range(1, 20)
			var known := dice.randf() < 0.5
			if known:
				skills[skill] = {"level": level, "progress": Vector2i(1, 3)}
			wants[skill.capitalize()] = [StatsPage.SKILLS[skill][0], "Lv.%d" % level if known else StatsPage.NONE]
		own.skills = skills
		if dice.randf() < 0.5:
			own.perks = ["堅牢", "夜目"]
		if dice.randf() < 0.3:
			own.erase("blow")
			wants.Blow = ["一撃の硬さ", "未鑑定"]
			wants.BlowTime = ["一撃の時間", "未鑑定"]
		if dice.randf() < 0.3:
			own.cover = {"thickness": 0, "hardness": 0}
			wants.Cover = ["守り", "なし"]
		world.own = own
		await _frame()
		for part: String in wants:
			if Array(_texts(part)) != wants[part]:
				return "%s reads %s, not %s, of %s" % [part, _texts(part), wants[part], own]
			var unlit: bool = StatsPage.NONE in wants[part]
			if (_node(part).modulate == StatsPage.UNLIT) != unlit:
				return "%s is lit: %s, of %s" % [part, not unlit, own]
		for ability: String in StatsPage.ABILITIES:
			var gauge := _node(ability.capitalize()).find_child("Growth", true, false)
			var lit: bool = own.points.has(ability)
			var towards: Vector2i = own.get("progress", {}).get(ability, Vector2i.ZERO)
			var expected := float(towards.x) if towards.y > 0 else float(int(lit and has_progress))
			if gauge.value != expected:
				return "%s growth gauge is %s, not %s, of %s" % [ability, gauge.value, expected, own]
		var perks_node := _node("Perks") as Label
		var want_perks: String = "、".join(PackedStringArray(own.perks)) if own.has("perks") else StatsPage.NONE
		if perks_node.text != want_perks or (perks_node.modulate == StatsPage.UNLIT) != (not own.has("perks")):
			return "perks read %s (modulate %s) of %s" % [perks_node.text, perks_node.modulate, own]
	world.own = _own()
	await _frame()
	return ""


func _stands_at_every_size() -> String:
	var failure := await _start()
	if failure != "":
		return failure
	if _shown() != "stats":
		drive.tap(KEY_TAB)
		drive.tap(KEY_K)
	var least := 1.0
	var clear := 0
	var notices := [
		[true, ""],
		[false, "長い知らせを確かめるための文。\n二行目に折り返した知らせも状態の頁の文字に重ならない。"],
		[true, "長い知らせを確かめるための文。\n二行目に折り返した知らせも状態の頁の文字に重ならない。"],
	]
	for wide: int in [560, 640, 693, 800, 840, 900, 1024, 1152, 1280, 1366, 1600, 1920]:
		for high: int in [480, 540, 600, 700, 720, 768, 900, 1080]:
			for long: bool in [false, true]:
				var rows := _dressed()
				if long:
					rows[2].name = "とても長い銘を持つアダマンタイト製の両手持ちの大きな剣"
				_observe(rows)
				ui.size = Vector2(wide, high)
				port.paused = true
				ui._feedback = ""
				ui._notice_left = 0.0
				await _frame()
				var area := Rect2(Vector2.ZERO, ui.size)
				var book := ui.book.get_global_rect()
				var page := _node("StatsPage").get_global_rect()
				if not area.encloses(book) or not book.encloses(page):
					return "%s: the folio %s, its page %s" % [ui.size, book, page]
				if book.intersects(ui.hotbar.get_global_rect()):
					return "%s: the folio %s is on the hotbar %s" % [ui.size, book, ui.hotbar.get_global_rect()]
				for label: Label in _node("StatsPage").find_children("*", "Label", true, false):
					var room := label.get_global_rect()
					if not page.grow(0.5).encloses(room) or not label.clip_text and label.size.x < label.get_minimum_size().x:
						return "%s: %s at %s leaves %s" % [ui.size, label.text, room, page]
				if high >= 700:
					least = minf(least, ui.book.scale.x)
					for note: Array in notices:
						port.paused = note[0]
						if note[1] != "":
							ui._notify(note[1])
						else:
							ui._feedback = ""
							ui._notice_left = 0.0
						await _frame()
						failure = _notice_covers_nothing(area)
						if failure != "":
							return "%s (%s): %s" % [ui.size, note, failure]
						clear += 1
	port.paused = false
	ui._feedback = ""
	ui._notice_left = 0.0
	_observe(_dressed())
	print("the least scale from 560 x 700 on: %.2f, the notice clear of %d pages" % [least, clear])
	ui.size = Vector2(693, 733)
	await _frame()
	return "" if await _shot("stats_page_narrow") else "no still"


func _notice_covers_nothing(area: Rect2) -> String:
	if not ui.notice.visible:
		return "no notice"
	var over: Rect2 = ui.notice.get_global_rect()
	if not area.encloses(over):
		return "the notice %s leaves %s" % [over, area]
	if over.intersects(ui.hotbar.get_global_rect()):
		return "the notice %s is on the hotbar %s" % [over, ui.hotbar.get_global_rect()]
	for label: Label in _node("StatsPage").find_children("*", "Label", true, false):
		if label.is_visible_in_tree() and over.intersects(label.get_global_rect()):
			return "the notice %s is over %s at %s" % [over, label.text, label.get_global_rect()]
	return ""


func _a_worn_piece_has_its_card() -> String:
	var failure := await _start()
	if failure != "":
		return failure
	if _shown() != "stats":
		drive.tap(KEY_TAB)
		drive.tap(KEY_K)
	await _frame()
	for worn: Array in [["WornHand", "鉄製の剣"], ["WornBody", "鉄製の鱗鎧"]]:
		var told := await _hover(_center(worn[0]))
		if not told.begins_with(worn[1]):
			return "%s says %s" % [worn[0], told]
	return "" if (await _hover(_center("Strength"))) == "" else "an ability has the card of a piece"
