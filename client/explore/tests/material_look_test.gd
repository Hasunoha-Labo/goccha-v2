extends "res://explore/shop/shop_stage.gd"
## What a piece is made of shows on it, in its picture and in the colour of its name once the
## traveller knows it, and nowhere before (#138). Two journeys are played alike, key by key: they
## differ only in what their unidentified sword and scale armour are made of. After every step the
## whole screen of the one is held against the other's, so that a place no list has counts too.

const Screen := preload("res://explore/tests/drawn_screen.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Port := preload("res://explore/world_port.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
## A piece weighs the same of either, and its true weight always shows.
const METALS: Array[String] = ["silver", "bronze"]
const SWORD := "未鑑定の剣"
const ARMOUR := "未鑑定の鱗鎧"
## A step off what lies under the character, still within their reach.
const ASIDE := Vector2(-0.6, 0.0)
const GOODS := """{"$schema": "../schemas/departure.schema.json", "version": 1, "goods": [
	{"gear": {"item": "sword", "material": "%s", "worn_points": 0, "labelled": false}},
	{"gear": {"item": "scale_armor", "material": "%s", "worn_points": 0, "labelled": false}},
	{"gear": {"item": "sword", "material": "iron", "worn_points": 0, "labelled": true}},
	{"gear": {"item": "vest", "material": "mithril", "worn_points": 0, "labelled": true}},
	{"supply": {"item": "scroll_identify", "count": 1}}]}"""

## The screens of the journey under way by what was done before each.
var _screens: Dictionary[String, Dictionary] = {}
var _sword := 0
var _armour := 0


func _cases() -> Array:
	return [_every_place_tells_it_once_known, _what_a_fall_leaves_behind]


## Plays `journey` once for each metal. `told` maps a step to [parts of the paths of what is then
## drawn in the metal's own colour, those of the names written in it]; after any other step the two
## screens have to be the same. In the steps of `nowhere_else` no other place may differ.
func _both(journey: Callable, told: Dictionary, nowhere_else: Array) -> String:
	var shipped := Port.content_root
	var file := FileAccess.get_file_as_string(shipped.path_join("content/departure/departure.json"))
	var played: Array[Dictionary] = []
	for metal in METALS:
		_screens = {}
		var failure := Edited.put(dir.get_current_dir().path_join(metal),
				{"departure/departure": [file, GOODS % [metal, metal]],
				# Enough for the vest that pays for the rest, whatever it is worth.
				"trade/shop": func(told: Dictionary) -> void: told.money = 100000})
		if failure == "":
			await _open(metal + journey.get_method())
			drive.view.houses.synchronous = true
			_sword = _lying(SWORD)
			_armour = _lying(ARMOUR)
			failure = await journey.call()
		Port.content_root = shipped
		if failure != "":
			return "%s: %s" % [metal, failure]
		played.append(_screens)
	if played[0].keys() != played[1].keys() or not played[0].has_all(told.keys()):
		return "played %s and %s" % [played[0].keys(), played[1].keys()]
	for step: String in played[0]:
		var places := Screen.apart(played[0][step], played[1][step])
		var expected: Array = told.get(step, [[], []])
		for place in places:
			if (not told.has(step) or step in nowhere_else) and not expected[0].any(func(part: String) -> bool: return place.contains(part)):
				return "%s: %s tells them apart: %s / %s" % [step, place, played[0][step].get(place), played[1][step].get(place)]
		for i in METALS.size():
			var look := MaterialLooks.of(METALS[i])
			for kind in 2:
				var colour := (look.base if kind == 0 else look.ink).to_html()
				for part: String in expected[kind]:
					if not Array(places).any(func(place: String) -> bool:
							return place.contains(part) and played[i][step].get(place, "").contains(colour)):
						return "%s: nothing at %s is of %s, apart are %s" % [step, part, METALS[i], places]
	return ""


## A card waits and what was picked up flies by the clock, not by the world's time: neither is
## left under way.
func _keep(step: String) -> void:
	await _step()
	for card: Control in drive.view.find_children("*", "Control", true, false):
		if "_deadline" in card:
			card._deadline = 0
	if drive.view.inventory._notice_left > 0.0:
		drive.view.inventory._notice_left = 0.0001
	await _step()
	drive.view.objects.interrupt()
	_screens[step] = Screen.read(drive.view)


func _every_place_tells_it_once_known() -> String:
	return await _both(_through_every_place, {
		"the sword alone known": [["BagModels", "/Icon"], []],
		"known worn": [["Weapon", "WornBody", "/Icon"], []],
		"known in the hand, its card": [["Socket_hand", "Socket_body"], ["InspectionCard"]],
		"known in the hand, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known in the body, its card": [["Socket_hand", "Socket_body"], ["InspectionCard"]],
		"known in the body, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known sword in the bag, its card": [["BagModels"], ["InspectionCard"]],
		"known sword in the bag, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known sword in the bag, lifted": [["HeldItem"], []],
		"known armour in the bag, its card": [["BagModels"], ["InspectionCard"]],
		"known armour in the bag, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known armour in the bag, lifted": [["HeldItem"], []],
		"known sword to be sold": [["BagModels"], ["Counter"]],
		"known sword on the shelf, its card": [["LootModels"], ["InspectionCard"]],
		"known sword on the shelf, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known sword to be bought": [["LootModels"], ["Counter"]],
		"known armour to be sold": [["BagModels"], ["Counter"]],
		"known armour on the shelf, its card": [["LootModels"], ["InspectionCard"]],
		"known armour on the shelf, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known armour to be bought": [["LootModels"], ["Counter"]],
		"known on the ground": [["Body/Model"], []],
		"known sword in the world's menu": [["Body/Model", "TargetMenu"], ["TargetMenu"]],
		"known sword on the world's card": [["Body/Model"], ["TargetCard"]],
		"known armour in the world's menu": [["Body/Model", "TargetMenu"], ["TargetMenu"]],
		"known armour on the world's card": [["Body/Model"], ["TargetCard"]],
		"known sword in the window, its card": [["LootModels"], ["InspectionCard"]],
		"known sword in the window, its menu": [["ItemMenu"], ["ItemMenu"]],
		"known armour in the window, its card": [["LootModels"], ["InspectionCard"]],
		"known armour in the window, its menu": [["ItemMenu"], ["ItemMenu"]],
	}, ["the sword alone known", "known worn"])


## On the ground, in the bag and in the shop before anything is known; then a scroll is read over the
## sword, which waits on a quick slot, and wearing the armour tells what it is.
func _through_every_place() -> String:
	var failure := ""
	for place: Callable in [_on_the_ground, _in_the_bag, _in_the_shop]:
		if failure == "":
			failure = await place.call("unknown")
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	await _settle()
	drive.view.port.bag_action(_sword, BagContract.IDENTIFY_SCROLL)
	for i in 60:
		if _row(_sword).identified:
			break
		drive.frame(TICK)
	if not _row(_sword).identified or _row(_armour).identified:
		return "the scroll told of %s" % [drive.view.port.objects.bag.items.filter(func(row: Dictionary) -> bool: return row.identified)]
	await _keep("the sword alone known")
	drive.tap(KEY_TAB)
	await _settle()
	for place: Callable in [_on_the_body, _in_the_bag, _in_the_shop]:
		if failure == "":
			failure = await place.call("known")
	if failure == "":
		for id: int in [_sword, _armour]:
			drive.view.port.bag_action(id, BagContract.DROP)
			await _settle()
		# How things lie comes from the very spot, so whether the one who stands on them hides them
		# is chance. A step forward leaves them between the character and the camera.
		failure = drive.walk_to(drive.here() + ASIDE, func() -> String: return "")
		await _settle()
	if failure == "":
		failure = await _on_the_ground("known")
	return failure


## In sight, in the menu over the pile it lies in, on its card and in the window over what lies around.
func _on_the_ground(known: String) -> String:
	await _keep(known + " on the ground")
	for id: int in [_sword, _armour]:
		var named := "%s %s" % [known, "sword" if id == _sword else "armour"]
		if not await _open_the_pile():
			return "the pile is not on screen for the %s" % named
		var written := _written(_person(id).name)
		var opened := await _choose(_person(id).name)
		await _keep(named + " in the world's menu")
		if not opened or not await _choose("情報を見る"):
			return "%s offers no card" % named
		# The menu's heading is in the same colour, so the entry in the list is asked by itself.
		var ink := MaterialLooks.ink(_person(id).get("material", ""), UiStyle.PARCHMENT)
		if written != ink or (ink == UiStyle.PARCHMENT) == (known == "known"):
			return "%s is listed in %s, not in %s" % [named, written, ink]
		await _keep(named + " on the world's card")
		drive.tap(KEY_ESCAPE)
	if not await _open_the_pile() or not await _choose("周囲の品を見る"):
		return "no window over the ground"
	for id: int in [_sword, _armour]:
		await _over_a_cell(drive.view.loot._hits.get_node("Loot%d" % id), "%s %s in the window" % [known, "sword" if id == _sword else "armour"])
	drive.tap(KEY_ESCAPE)
	return await _gathered()


## In front of the pile, whose menu names all that lies in it.
func _open_the_pile() -> bool:
	var at := _pixel(_sword)
	if at.is_finite():
		drive.click(MOUSE_BUTTON_RIGHT, at)
		await _step()
	return at.is_finite()


func _gathered() -> String:
	var failure := drive.gather()
	await _settle()
	return failure


## Among the rest, under its card, under its menu and in the hand that moves it.
func _in_the_bag(known: String) -> String:
	drive.tap(KEY_TAB)
	await _settle()
	for id: int in [_sword, _armour]:
		var named := "%s %s in the bag" % [known, "sword" if id == _sword else "armour"]
		await _over_a_cell(_ui()._hit_nodes[id], named)
		var from := _bag_at(id)
		_button(from, true)
		await _step()
		_point(from + Vector2(0, 30))
		await _keep(named + ", lifted")
		_point(from)
		await _step()
		_button(from, false)
		await _steps(2)
	drive.tap(KEY_TAB)
	await _settle()
	return ""


## Chosen to be sold, on the shelf, chosen there and bought back.
func _in_the_shop(known: String) -> String:
	if not drive.view.shop.visible:
		var failure := await _begin_trade()
		if failure != "":
			return failure
	# The shop asks more than it pays: this pays the difference.
	if _in_bag("ミスリル製の胸当て") != 0:
		await _press_at(_bag_at(_in_bag("ミスリル製の胸当て")))
		await _press_at(_button_at(drive.view.shop._do))
	for id: int in [_sword, _armour]:
		var named := "%s %s" % [known, "sword" if id == _sword else "armour"]
		await _press_at(_bag_at(id))
		await _keep(named + " to be sold")
		await _press_at(_button_at(drive.view.shop._do))
		if not drive.view.shop._hits.has_node("Loot%d" % id):
			return "%s was not sold: %s" % [named, _counter()]
		# With the added shop weapons (#414), a sold piece can land below the fold of the shelf.
		var hit: Control = drive.view.shop._hits.get_node("Loot%d" % id)
		drive.view.shop._scroll.ensure_control_visible(hit)
		await _step()
		await _over_a_cell(hit, named + " on the shelf")
		await _press_at(_shelf_at(id))
		await _keep(named + " to be bought")
		await _press_at(_button_at(drive.view.shop._do))
		if _row(id).is_empty():
			return "%s was not bought back: %s" % [named, _counter()]
	drive.tap(KEY_ESCAPE)
	await _settle()
	return ""


## In the hand and over the body, on the doll and on the quick slots.
func _on_the_body(known: String) -> String:
	for id: int in [_sword, _armour]:
		drive.tap(KEY_1 + _bound().find(id))
		await _settle()
		if not _row(id).equipped:
			return "%d is not worn, the slots hold %s" % [id, _bound()]
	await _keep(known + " worn")
	drive.tap(KEY_TAB)
	await _settle()
	await _pull_the_tag()
	for slot: String in ["hand", "body"]:
		await _over_a_cell(_ui().find_child("Socket_" + slot, true, false), "%s in the %s" % [known, slot])
	for id: int in [_sword, _armour]:
		drive.view.port.bag_action(id, BagContract.UNEQUIP)
		await _settle()
	await _pull_the_tag()
	drive.tap(KEY_TAB)
	await _settle()
	return ""


## Slides the page with the doll out or in.
func _pull_the_tag() -> void:
	drive.click(MOUSE_BUTTON_LEFT, _ui().find_child("GearTag", true, false).get_global_rect().get_center())
	_ui()._process(Inventory.SLIDE_SECONDS)
	await _settle()


## The card of the piece in a cell and the menu a right click opens over it.
func _over_a_cell(cell: Control, named: String) -> void:
	var at := cell.get_global_rect().get_center()
	_point(at)
	await _keep(named + ", its card")
	drive.click(MOUSE_BUTTON_RIGHT, at)
	await _keep(named + ", its menu")
	drive.tap(KEY_ESCAPE)
	await _step()


func _choose(text: String) -> bool:
	for button: Button in drive.view.menu.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text == text:
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			await _step()
			return true
	return false


## The colour the open menu lists `text` in.
func _written(text: String) -> Color:
	for button: Button in drive.view.menu.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text == text:
			return button.get_theme_color("font_color")
	return Color.TRANSPARENT


func _lying(name: String) -> int:
	for row: Dictionary in drive.view.port.objects.items:
		if row.name == name:
			return row.observed_id
	return 0


## _pixel() finds what lies on the ground too.
func _person(id: int) -> Dictionary:
	for row: Dictionary in drive.view.port.objects.items:
		if row.observed_id == id:
			return row
	return super(id)


## The window after a fall shows what stays behind: the armour, known by then, and the sword.
func _what_a_fall_leaves_behind() -> String:
	return await _both(_until_the_fall, {
		"after the fall": [["DefeatWindow", "/Icon"], []],
		"the armour's card": [["DefeatWindow", "/Icon"], ["DefeatWindow/InspectionCard"]],
		"the sword's card": [["DefeatWindow/Result", "/Icon"], []],
	}, ["after the fall", "the sword's card"])


func _until_the_fall() -> String:
	var failure := await _gathered()
	if failure != "":
		return failure
	drive.view.port.bag_action(_armour, BagContract.IDENTIFY_SCROLL)
	var fight := RealFight.new(drive)
	failure = fight.find()
	for i in 40:
		if failure != "" or fight.me().phase == "fallen":
			break
		failure = await fight.stand()
	for i in 200:
		drive.frame(TICK)
	await _settle()
	var told: Control = drive.view.defeat
	if not told.visible:
		return "no result: " + failure
	await _keep("after the fall")
	for piece: Array in [["the armour's card", _armour], ["the sword's card", _sword]]:
		_point(told._goods.get_node("Left%d" % piece[1]).get_global_rect().get_center())
		await _keep(piece[0])
	return "" if told.card.visible else "no card over the sword"
