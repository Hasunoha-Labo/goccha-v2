extends SceneTree
## #196, on the real world and bridge: two swords of one name and look lie at the feet, one of a
## material too heavy for the load. Within reach each shows its own weight before a hand tries, and
## the folio's ground line and the Alt outline answer by it as G then does. Everything else there,
## and all that is shown from afar, is the same for both.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const WorldPort := preload("res://explore/world_port.gd")
const LootPanel := preload("res://explore/loot/loot_panel.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const SWORD := "未鑑定の剣"
## Together with the vest a load that leaves room for an iron sword and not for a golden one.
const BALLAST := """  "records": [
    {"id": "lead", "name": "鉛", "base_weight_grams": %d,
      "size": {"width_units": 192, "height_units": 192, "thickness_units": 192},
      "kind": {"supply": {"effect": {"heal": {"hp_points": 1}}}}},"""
const LYING := """  "goods": [
    {"supply": {"item": "lead", "count": 1}},"""
const UNTRADED := """  "items": [
    {"item": "lead", "worth_money": null},"""

var drive: Driver


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await CaseRunner.run(self, [_two_swords], func() -> void: await drive.dispose(),
			func(count: int) -> String: return "weights on the ground: %d cases" % count)


func _two_swords() -> String:
	var iron_g: int = OwnNumbers.GRAMS.sword
	@warning_ignore("integer_division")
	var gold_g: int = iron_g * OwnNumbers.HEAVY.gold / 1000
	var lead_g: int = OwnNumbers.LOAD_GRAMS - OwnNumbers.GRAMS.vest - iron_g
	var weights := [[iron_g, "%.1fs" % (iron_g / 1000.0)], [gold_g, "%.1fs" % (gold_g / 1000.0)]]
	var ballast := BALLAST % lead_g
	var shown := []
	var told := []
	var dir := DirAccess.create_temp("weights")
	var shipped := WorldPort.content_root
	for material: String in ["iron", "gold"]:
		if drive != null:
			await drive.dispose()
		var edited := OwnNumbers.put(dir.get_current_dir().path_join("own"))
		if edited == "":
			edited = EditedContent.put(dir.get_current_dir().path_join("ballast"), {
				"items/items": ['  "records": [', ballast], "departure/departure": ['  "goods": [', LYING],
				"trade/prices": ['  "items": [', UNTRADED]})
		if edited == "":
			edited = EditedContent.put(dir.get_current_dir().path_join(material),
					{"departure/departure": ["silver", material]})
		if edited != "":
			return edited
		var texts := WorldPort.definitions()
		WorldPort.content_root = shipped
		drive = Driver.new(self, GocchaExplore.expedition(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M,
				texts[0], texts[1], texts[2], texts[3], texts[4]).world)
		await _settle()
		for name: String in ["鉛", "鉄製の胸当て"]:
			var failure := _offer(name)
			if failure != "":
				return failure
			drive.tap(KEY_G)
			await _settle()
		var failure := _offer(SWORD)
		if failure != "":
			return failure
		shown.append(await _before())
		var far: Variant = _from_afar(shown[-1][4])
		if far is String:
			return far
		shown[-1].append(far)
		failure = _offer(SWORD)
		if failure != "":
			return failure
		drive.tap(KEY_G)
		await _settle()
		told.append([drive.view.port.issued.back()[2], drive.view._status.text])
	if shown[0][1] != "" or shown[1][1] != "too_heavy":
		return "G is not answered by the weight: %s and %s" % [shown[0][1], shown[1][1]]
	if not shown[0][3].has(shown[0][4]) or shown[1][3].has(shown[1][4]):
		return "Alt rims %s and %s, the swords are %d and %d" % [shown[0][3], shown[1][3], shown[0][4], shown[1][4]]
	if not shown[0][6][0] or shown[0][6][4].size() < 2:
		return "the window over the ground shows %s" % [shown[0]]
	for i in 2:
		var row: Dictionary = shown[i][5].items.filter(func(item: Dictionary) -> bool: return item.observed_id == shown[i][4])[0]
		if row.weight_g != weights[i][0]:
			return "the ground row weighs %d, not %d" % [row.weight_g, weights[i][0]]
		row.weight_g = 0
		var window := str(shown[i][6])
		if window.count(weights[i][1]) < 2 or window.contains(weights[1 - i][1]):
			return "the card and the menu do not show %s: %s" % [weights[i][1], window]
		# What the weight alone decides has been read above; the rest must be the same.
		shown[i] = [shown[i][0], shown[i][2], shown[i][4], shown[i][5], window.replace(weights[i][1], ""), shown[i][7]]
	if shown[0] != shown[1]:
		return "but for the weight the iron sword shows\n%s\nand the golden one\n%s" % shown
	if told[0][0] != "" or told[1][0] != "too_heavy" or not told[1][1].contains("拾えなかった　重すぎる"):
		return "G told %s" % [told]
	return ""


## What decides the sword's rim from a few steps off, and what Alt rims there, where the sword is
## covered by its pile. Then back again.
func _from_afar(sword: int) -> Variant:
	var here := drive.here()
	var failure := drive.walk_to(here + Vector2(0, 2.5), func() -> String: return "")
	drive.hold(KEY_ALT, true)
	drive.frame()
	var reason: String = drive.view.port.query_pick_up(sword)
	var rims := [reason, drive.view.objects.rimmed(), drive.view.objects.rimmed(true)]
	drive.hold(KEY_ALT, false)
	if failure == "" and (reason != "out_of_reach" or rims[2].is_empty()):
		failure = "from afar the sword %d is told and rimmed as %s" % [sword, rims]
	if failure == "":
		failure = drive.walk_to(here, func() -> String: return "")
	return rims if failure == "" else failure


func _offer(name: String) -> String:
	return "" if drive.choose_at_hand(name) else "%s is not offered: %s" % [name, drive.view.pickup._choices]


## The prompt, the answer G would get, whether Alt rims the sword, the ground's own rows, and the
## window over them: where each thing lies and how large, what is written there, its menu and card.
func _before() -> Array:
	var view := drive.view
	var target: int = view.pickup.target
	var prompt: String = view.pickup.text
	drive.hold(KEY_ALT, true)
	drive.frame()
	var rims: Array = view.objects.rimmed()
	drive.hold(KEY_ALT, false)
	var panel: LootPanel = view.loot
	panel.open_for(panel.GROUND)
	drive.tap(KEY_TAB)
	await _settle()
	var answer: String = view.port.query_pick_up(target)
	var sword := panel.loot.row(target)
	var cells := panel._hits.get_children().map(func(hit: Control) -> Array: return [hit.name, hit.position, hit.size, _texts(hit)])
	var card := Card.item_rows(sword, panel.bag, "")
	panel._pointer = panel._hits.get_child(0).get_global_rect().get_center()
	panel._open_menu(target)
	var window := [panel.visible, panel._title.text, panel._foot.text, panel._take_all.disabled, cells, card, _texts(panel.menu)]
	drive.tap(KEY_ESCAPE)
	panel.close()
	drive.tap(KEY_TAB)
	await _settle()
	return [prompt, answer, rims.filter(func(id: int) -> bool: return id != target), rims, target, view.port.query_ground(), window]


func _texts(node: Node) -> Array:
	return node.find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text) \
			+ node.find_children("*", "Button", true, false).map(func(button: Button) -> String: return button.text)


func _settle() -> void:
	drive.frame()
	await process_frame
	await process_frame
