extends SceneTree
## The real bridge and HUD, including targeting, stack use, a rejected move and appraisal.

const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const NAMED := ["content/materials/materials.json: .: ", "content/knowledge/appraisal.tsv: ",
	"client/combat.tsv: combat: ", "content/vitals/metabolism.tsv: ", "content/dungeons/layouts.tsv: "]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var own := DirAccess.create_temp("own")
	var failure := OwnNumbers.put(own.get_current_dir())
	var texts := WorldPort.definitions()
	var world: Variant = null
	# As they are they start a game. With any one unreadable, its own file is named.
	for i in [-1, 0, 1, 2, 3, 4]:
		var given := texts.duplicate()
		if i >= 0:
			given[i] = "invalid"
		var begun := GocchaExplore.expedition(7, 64, given[0], given[1], given[2], given[3], given[4])
		if i < 0:
			world = begun.get("world")
		elif begun.has("world") or not begun.get("error", "").begins_with(NAMED[i]):
			failure = "definition %d was answered with %s" % [i, begun]
	# The third land has no river. Named, it is still the one that begins; asked for every dungeon,
	# the first land from it on that has them all does, whichever that is in lands this small.
	var named: Dictionary = GocchaExplore.expedition(3, 64, texts[0], texts[1], texts[2], texts[3], texts[4])
	var whole: Array[int] = []
	while failure == "" and (whole.is_empty() or 2 + whole.size() < whole[0]):
		var begun := GocchaExplore.set_out(3 + whole.size(), 64, true, texts[0], PackedStringArray(texts.slice(1)),
				JourneyStart.text(8, 0))
		whole.append(begun.under_way.arrive().world.seed() if begun.has("under_way") else -1)
	if failure == "" and (named.world.seed() != 3 or whole[0] <= 3 or whole.count(whole[0]) != whole.size()):
		failure = "from the third land: %s named, %s with every dungeon, by the land asked from" % [named.world.seed(), whole]
	if world == null or failure != "":
		push_error("invalid departure configuration: " + failure)
		quit(1)
		return
	var drive := Driver.new(self, world)
	failure = await _check(drive)
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_EXPEDITION_ITEMS_TEST_OK")
	print("GOCCHA_TEST_OK")
	quit()


func _check(drive: Driver) -> String:
	await _step(drive)
	var port: RefCounted = drive.view.port
	var hud: Label = drive.view.pickup
	var ui: Control = drive.view.find_child("Inventory", true, false)
	if ui == null or not ui.bag.ok():
		return "the folio is not mounted on the real bag: %s" % [ui.bag.errors if ui != null else "none"]
	for name in ["鉄製の剣", "砥石", "砥石"]:
		var failure := await _pick(drive, name)
		if failure != "":
			return failure
	drive.tap(KEY_TAB)
	await _step(drive)
	# Exactly one bag: the folio, with the ground prompt in its footer and nothing listed by the HUD.
	if not ui.book.visible or hud.self_modulate.a != 0 or hud.text.contains("枠") or hud.text.contains("s　"):
		return "the bag is not shown once, by the folio: %s" % hud.text
	var camera: Camera3D = drive.view.camera
	var yaw: float = camera.yaw
	var pitch: float = camera.pitch
	drive.hold(KEY_E, true)
	drive.hold(KEY_R, true)
	drive.frame()
	drive.hold(KEY_E, false)
	drive.hold(KEY_R, false)
	if camera.yaw == yaw or camera.pitch == pitch:
		return "camera controls stopped working in the bag"
	var sword := _named_row(port, "鉄製の剣")
	drive.tap(KEY_P)
	if not port.paused or sword.equipped or sword.rotated:
		return "the bag intercepted a camera or pause key"
	drive.tap(KEY_P)
	yaw = camera.yaw
	pitch = camera.pitch
	# Equip by double clicking the sword in the tray.
	_double(drive, _at(ui, sword.observed_id))
	await _step(drive)
	if camera.yaw != yaw or camera.pitch != pitch:
		return "equipping moved the camera"
	var bag: Dictionary = port.objects.bag
	if bag.items.size() != 2 or not bag.items[0].equipped or bag.items[1].count != 2:
		return "incorrect equipped or stacked rows: " + str(bag)
	if port.bag_action(bag.items[0].observed_id, "move", 0, 0) != "unavailable" or port.objects.bag != bag:
		return "moved an equipped item"
	# Repair once through the whetstone's context menu.
	var whetstone := _named_row(port, "砥石")
	var had: int = port.objects.bag.items[0].durability.points
	drive.click(MOUSE_BUTTON_RIGHT, _at(ui, whetstone.observed_id))
	await _step(drive)
	if not _button(drive, ui, "使う"):
		return "the whetstone menu offers no use"
	await _step(drive)
	if _named_row(port, "砥石").count != 1 or port.objects.bag.items[0].durability.points != had + OwnNumbers.WHETSTONE_POINTS:
		return "did not repair exactly once"
	if not ui._footer.text.contains("砥石") or not ui._footer.text.contains("使った"):
		return "the repair was not acknowledged: " + ui._footer.text
	# The last whetstone by double click, then unequip by double clicking the hand socket.
	_double(drive, _at(ui, whetstone.observed_id))
	await _step(drive)
	drive.click(MOUSE_BUTTON_LEFT, ui.find_child("GearTag", true, false).get_global_rect().get_center())
	ui._process(ui.SLIDE_SECONDS)
	await _step(drive)
	_double(drive, ui.find_child("Socket_hand", true, false).get_global_rect().get_center())
	await _step(drive)
	bag = port.objects.bag
	if bag.items.size() != 1 or bag.items[0].equipped or bag.used_slots != 3:
		return "unequip or consumption failed: " + str(bag)
	var id: int = bag.items[0].observed_id
	_motion(drive, _at(ui, id))
	drive.tap(KEY_T)
	await _step(drive)
	if not _placed(port, id, 0, 0, 3, 1) or ui.find_child("Item%d" % id, true, false).size != Vector2(3, 1) * 52:
		return "rotation was not reflected in the bag: " + str(port.objects.bag)
	if not _button(drive, ui, "自動整理"):
		return "no pack button"
	await _step(drive)
	if not _placed(port, id, 0, 0, 1, 3):
		return "packing was not reflected in the bag: " + str(port.objects.bag)
	# The ground prompt keeps working with the bag open.
	var failure := await _pick(drive, "鉄製の槍")
	if failure != "":
		return failure
	if not _button(drive, ui, "重量順"):
		return "no weight order button"
	await _step(drive)
	var spear := _named_row(port, "鉄製の槍")
	if spear.weight_g != OwnNumbers.GRAMS.spear or not _placed(port, spear.observed_id, 0, 0, 5, 1) or not _placed(port, id, 5, 0, 1, 3):
		return "weight order was not reflected in the bag: " + str(port.objects.bag)
	var weight: Label = ui.book.find_child("WeightText", true, false)
	if weight.text != "%.1fs / %.1fs" % [port.objects.bag.weight_g / 1000.0, port.objects.bag.max_weight_g / 1000.0]:
		return "public weight not shown: " + weight.text
	var contract := _contract(port)
	if contract != "":
		return contract
	var appraisal := await _appraise(drive, ui)
	if appraisal != "":
		return appraisal
	if port.issued.any(func(command: Array) -> bool: return command[0] == "move_to"):
		return "a click on the folio reached the world: %s" % [port.issued]
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("/out/bag.png") != OK:
			return "capture failed"
	return ""


## Advances the world, then lets the folio read the observation (process_frame fires before
## nodes process, so the second wait is the first one after the folio's _process).
func _step(drive: Driver) -> void:
	drive.frame()
	await process_frame
	await process_frame


## Chooses `name` on the ground with X and picks it up with G, the bag open or not.
func _pick(drive: Driver, name: String) -> String:
	if not drive.choose_at_hand(name):
		return "supply missing: " + name
	await _step(drive)
	var before := _count(drive.view.port, name)
	drive.tap(KEY_G)
	await _step(drive)
	if _count(drive.view.port, name) != before + 1:
		return "%s was not picked up" % name
	return ""


func _at(ui: Control, id: int) -> Vector2:
	return ui.find_child("Item%d" % id, true, false).get_global_rect().get_center()


func _motion(drive: Driver, at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)


func _double(drive: Driver, at: Vector2) -> void:
	_motion(drive, at)
	for twice in [false, true]:
		for pressed in [true, false]:
			var event := InputEventMouseButton.new()
			event.position = at
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			event.double_click = twice and pressed
			root.push_input(event, true)


func _button(drive: Driver, ui: Control, text: String) -> bool:
	for button: Button in ui.find_children("*", "Button", true, false):
		if button.is_visible_in_tree() and button.text.begins_with(text):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return true
	return false


func _named_row(port: RefCounted, name: String) -> Dictionary:
	for row: Dictionary in port.objects.bag.items:
		if row.name == name:
			return row
	return {}


func _placed(port: RefCounted, id: int, x: int, y: int, width: int, height: int) -> bool:
	var row := _find(port, id)
	return row.get("x") == x and row.get("y") == y and row.get("width") == width and row.get("height") == height


# The unlabelled cache sword and the scroll through the folio's menu. Seed 7's first roll
# decides the self-appraisal; either outcome must leave a consistent bag.
func _appraise(drive: Driver, ui: Control) -> String:
	var port: RefCounted = drive.view.port
	for item: Dictionary in port.objects.items:
		var keyed := {"未鑑定の剣": "sword", "鑑定の巻物": "scroll_identify", "砥石": "whetstone"}
		if keyed.has(item.name) and item.get("appearance", "") != keyed[item.name]:
			return "ground appearance key missing: " + str(item)
	for name in ["未鑑定の剣", "鑑定の巻物"]:
		var failure := await _pick(drive, name)
		if failure != "":
			return failure
	var sword := _named_row(port, "未鑑定の剣")
	if sword.is_empty():
		return "unidentified sword missing: " + str(port.objects.bag.items)
	@warning_ignore("integer_division")
	var cache_sword_g: int = OwnNumbers.GRAMS.sword * OwnNumbers.HEAVY.silver / 1000
	if sword.identified or sword.weight_g != cache_sword_g or sword.appearance != "sword" or sword.has("retry_tick") \
			or not sword.description.begins_with("未鑑定："):
		return "unidentified row leaks or misses the hint: " + str(sword)
	drive.click(MOUSE_BUTTON_RIGHT, _at(ui, sword.observed_id))
	await _step(drive)
	if not _button(drive, ui, "自分で鑑定"):
		return "the menu offers no self-appraisal"
	await _step(drive)
	var after: Dictionary = _find(port, sword.observed_id)
	if after.identified:
		if after.name != "銀製の剣" or after.weight_g != cache_sword_g:
			return "self appraisal did not reveal: " + str(after)
		if port.bag_action(sword.observed_id, "identify_scroll") != "known" or _count(port, "鑑定の巻物") != 1:
			return "a known piece spent a scroll"
	else:
		if not after.has("retry_tick") or "identify" in after.actions:
			return "failed appraisal did not start the wait: " + str(after)
		if port.bag_action(sword.observed_id, "identify") != "cooldown":
			return "retry was not refused during the wait"
		if not ui._footer.text.contains("再鑑定まであと") or ui._footer.text.contains("tick"):
			return "the wait is not shown in words: " + ui._footer.text
		drive.click(MOUSE_BUTTON_RIGHT, _at(ui, sword.observed_id))
		await _step(drive)
		if not _button(drive, ui, "巻物で鑑定"):
			return "the menu offers no scroll"
		await _step(drive)
		after = _find(port, sword.observed_id)
		if not after.identified or after.name != "銀製の剣" or _count(port, "鑑定の巻物") != 0:
			return "scroll did not reveal exactly once: " + str(port.objects.bag)
	await _step(drive)
	if not ui._footer.text.contains("鑑定結果　銀製の剣"):
		return "appraisal result not reported: " + ui._footer.text
	if drive.view._status.text.contains("受け付けられなかった操作"):
		return "a bag refusal reached the status line as a raw code: " + drive.view._status.text
	if not after.description.contains("間合い 1.5 m") or not after.description.contains("予備 0.16 秒 / 硬直 0.23 秒"):
		return "tooltip units: " + after.description
	return ""


func _find(port: RefCounted, id: int) -> Dictionary:
	for row: Dictionary in port.objects.bag.items:
		if row.observed_id == id:
			return row
	return {}


func _count(port: RefCounted, name: String) -> int:
	for row: Dictionary in port.objects.bag.items:
		if row.name == name:
			return row.count
	return 0


# One closed vocabulary on both sides, and malformed input is never a command.
# Typed GDScript parameters would coerce 0.4 or true into the whole-bag handle 0.
func _contract(port: RefCounted) -> String:
	var vocabulary: Dictionary = GocchaExplore.bag_vocabulary()
	for pair in [["row_actions", BagContract.ROW_ACTIONS], ["bag_actions", BagContract.BAG_ACTIONS],
			["refusals", BagContract.REFUSALS], ["worn_slots", BagContract.WORN_SLOTS]]:
		if str(vocabulary[pair[0]]) != str(pair[1]):
			return "BagContract.%s differs from Rust: %s" % [pair[0], vocabulary[pair[0]]]
	var row: Dictionary = port.objects.bag.items[0]
	var id: int = row.observed_id
	if id == BagContract.WHOLE_BAG:
		return "a row used the whole-bag handle"
	for row_action: String in row.actions:
		if row_action not in BagContract.ROW_ACTIONS:
			return "row offers an action outside the vocabulary: " + row_action
	var before: Dictionary = port.objects.duplicate(true)
	var malformed: Array = [
		[0.4, BagContract.PACK], [true, BagContract.PACK], [0.0, BagContract.SORT_WEIGHT],
		[null, BagContract.PACK], [float(id), BagContract.EQUIP], [str(id), BagContract.EQUIP],
		[id, StringName(BagContract.EQUIP)], [id, 5], [BagContract.WHOLE_BAG, BagContract.EQUIP],
		[id, BagContract.PACK], [id, "Equip"], [id, ""], [-id, BagContract.EQUIP],
		[id, BagContract.EQUIP, 0, 0], [id, BagContract.MOVE], [id, BagContract.MOVE, 0.0, 0],
		[id, BagContract.MOVE, 0, 256], [BagContract.WHOLE_BAG, BagContract.PACK, 0, 0],
	]
	for call: Array in malformed:
		var result: String = port.callv("bag_action", call)
		if result != BagContract.UNAVAILABLE or port.objects != before:
			return "malformed %s became %s" % [str(call), result]
	if port.bag_action(BagContract.WHOLE_BAG, BagContract.SORT_WEIGHT) != BagContract.ACCEPTED:
		return "a well-formed whole-bag action was refused"
	return ""
