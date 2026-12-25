extends "res://explore/tests/expedition_vitals_test.gd"
## The traveller beaten down with the whole kit in the bag, through ordinary play.

const SWORD := "鉄製の剣"
const SPEAR := "鉄製の槍"
const UNKNOWN := "未鑑定の剣"
const SMALL := Vector2i(520, 550)


func _story(dir: String) -> String:
	var failure := await _fall(dir.path_join("fall"))
	if failure == "":
		print("%d orders refused after the fall" % refused)
		print("GOCCHA_EXPEDITION_VITALS_FALL_TEST_OK")
	return failure


## Beaten down with the whole kit in the bag, the iron sword worn: every order the folio can
## give is refused in the same words and changes nothing, the bag can still be read, pausing
## works, and F9 gives back a traveller who can eat. Both pages show in the game's window.
func _fall(path: String) -> String:
	root.size = Driver.game_window()
	var scene := await _open(path)
	var drive := Driver.new(self, null, null, scene)
	var port: RefCounted = scene.port
	var folio := _folio(drive)
	drive.frame(STEP)
	for i in port.objects.items.size():
		drive.tap(KEY_G)
		drive.frame(STEP)
	drive.tap(KEY_TAB)
	await _settle()
	_double(_piece(drive, SWORD).get_center())
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	if not _row(port, SWORD).get("equipped", false):
		return "the sword was not worn before the fight"
	var kept: Dictionary = port.objects.bag
	drive.tap(KEY_F5)
	var beaten := _beaten(drive)
	if beaten != "" or not FileAccess.file_exists(path):
		return "the traveller did not fall after saving: " + beaten

	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await _settle()
	var bag: Dictionary = port.objects.bag
	var vitals: Dictionary = port.snapshot.vitals
	if not scene.pickup.is_bag_open() or not folio.book.visible or folio._hit_nodes.size() != bag.items.size() - 1 \
			or _total(bag.items) != 2 or bag != kept:
		return "a fallen traveller cannot look into the bag"
	if folio._footer.text.contains(FALLEN_TOLD):
		return "the fall itself is told as a refusal: " + folio._footer.text
	var at := _piece(drive, SPEAR).get_center()
	_motion(at)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	folio.card.layout(folio.size, at)
	var told := "\n".join(folio.card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
	if not folio.card.visible or not told.contains("勢い 28") or not told.contains("比較（装備中の%s）" % SWORD):
		return "a fallen traveller cannot read the spear's card: " + told

	drive.click(MOUSE_BUTTON_LEFT, folio.find_child("GearTag", true, false).get_global_rect().get_center())
	folio._process(folio.SLIDE_SECONDS)
	await _settle()
	if not folio.gear_open:
		return "a fallen traveller cannot bring the gear page out"
	var menu := func(name: String, choice: String) -> String:
		var opened := await _menu(drive, name)
		return opened if opened != "" else "" if _choose(drive, choice) else "no %s in the menu" % choice
	var button := func(text: String) -> String:
		for found: Button in folio.book.find_children("*", "Button", true, false):
			if found.is_visible_in_tree() and found.text == text:
				drive.click(MOUSE_BUTTON_LEFT, found.get_global_rect().get_center())
				return ""
		return "no button " + text
	var orders := {
		BagContract.USE: menu.bind(RATION, "使う"),
		BagContract.IDENTIFY_SCROLL: menu.bind(UNKNOWN, "巻物で鑑定"),
		BagContract.IDENTIFY: menu.bind(UNKNOWN, "自分で鑑定"),
		BagContract.ROTATE: func() -> String:
			_motion(_piece(drive, UNKNOWN).get_center())
			drive.tap(KEY_T)
			return "",
		BagContract.PACK: button.bind("自動整理"),
		BagContract.SORT_WEIGHT: button.bind("重量順"),
		BagContract.EQUIP: func() -> String:
			_double(_piece(drive, SPEAR).get_center())
			return "",
		BagContract.UNEQUIP: func() -> String:
			_double(folio.find_child("Socket_hand", true, false).get_global_rect().get_center())
			return "",
		BagContract.MOVE: func() -> String:
			_drag(_piece(drive, RATION).get_center(), _free_cell(folio, bag))
			return "",
	}
	for action: String in orders:
		var asked: int = port.issued.size()
		var failure: String = await orders[action].call()
		if failure == "":
			drive.frame(0.0)
			await _settle()
			failure = _unmoved(port, asked, action, bag, vitals)
		if failure == "" and not folio._footer.text.contains(FALLEN_TOLD):
			failure = "the folio tells " + folio._footer.text
		if failure != "":
			return "%s after the fall: %s" % [action, failure]
	if not await _still("fallen_open"):
		return "no capture"
	# With the bag closed, in a window too small for both pages, the hotbar is told of on its card.
	drive.tap(KEY_TAB)
	root.size = SMALL
	drive.frame(0.0)
	await _settle()
	var asked: int = port.issued.size()
	drive.tap(KEY_1 + folio.hotbar.bound.find(_row(port, RATION).observed_id))
	drive.frame(0.0)
	await _settle()
	var failure := _unmoved(port, asked, BagContract.USE, bag, vitals)
	if failure != "" or not folio.notice.visible or folio._notice_text.text != FALLEN_TOLD \
			or not root.get_visible_rect().encloses(folio.notice.get_global_rect()):
		return "the hotbar after the fall: %s, told '%s'" % [failure, folio._notice_text.text]
	if not await _still("fallen_closed_small"):
		return "no capture"
	root.size = Driver.game_window()
	drive.tap(KEY_SPACE)
	if not port.paused:
		return "a fallen traveller cannot pause"
	drive.tap(KEY_SPACE)

	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	drive.frame(0.0)
	if current_scene.port.objects.combatants[0].hp == 0 or current_scene.port.objects.bag != kept:
		return "F9 did not bring the traveller back with the saved bag"
	return await _eat(drive, path, 2)


## The middle of the last cell of the tray that no piece covers.
func _free_cell(folio: Control, bag: Dictionary) -> Vector2:
	var taken: Array = bag.items.filter(func(r: Dictionary) -> bool: return not r.equipped) \
			.map(func(r: Dictionary) -> Rect2i: return Rect2i(r.x, r.y, r.width, r.height))
	var tray: Rect2 = folio._tray_stage.get_global_rect()
	for i in range(bag.max_slots - 1, -1, -1):
		var cell := Vector2i(i % 8, i / 8)
		if not taken.any(func(box: Rect2i) -> bool: return box.has_point(cell)):
			return tray.position + (Vector2(cell) + Vector2.ONE * 0.5) * folio.CELL * folio.book.scale
	return Vector2.ZERO


func _drag(from: Vector2, to: Vector2) -> void:
	_motion(from)
	_left(from, true)
	_motion(to)
	_left(to, false)
