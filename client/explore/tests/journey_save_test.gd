extends SceneTree
## The scene is replaced on successful resume. Never read or write the player's slot.

const Driver := preload("res://explore/tests/driver.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const NoticeLayout := preload("res://explore/tests/notice_layout.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const WorldPort := preload("res://explore/world_port.gd")
const TICK := GocchaExplore.TICK_USEC
## The definitions only a new journey reads.
const STARTING := ["dungeons/chests", "dungeons/dwellers", "departure/departure", "residents/shopkeeper", "trade/shop"]
## The one a journey digs its crypts by each time it is opened.
const DUG_BY := "places/crypt"
## A window small enough for the folio to fold and ScreenScale to keep its text legible.
const SMALL := Vector2i(520, 550)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var dir := DirAccess.create_temp("journey")
	var path := dir.get_current_dir().path_join("旅.goccha")
	var failure := OwnNumbers.put(dir.get_current_dir().path_join("own"))
	if failure == "":
		failure = _bridge(path)
	if failure == "":
		failure = await _play(dir.get_current_dir().path_join("slot"))
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _bridge(path: String) -> String:
	# The game's own start: issued gear and supplies and an appraiser, created
	# from the same tables WorldPort reads. The session keeps them for saving.
	var texts := WorldPort.definitions()
	if texts.has(""):
		return "definition tables not found"
	var live: GocchaExplore = GocchaExplore.expedition(7, 64, texts[0], texts[1], texts[2], texts[3], texts[4]).world
	var stone: Dictionary = live.object_snapshot().items[0]
	for i in 5:
		live.advance(16 * TICK)
	live.move_to(stone.position)
	live.advance(TICK + 300)
	if live.save_journey(path) != "":
		return "bridge did not save"
	for i in texts.size():
		var other := texts.duplicate()
		other[i] = "changed"
		if GocchaExplore.resume_journey(path, other[0], other[1], other[2], other[3], other[4]).get("error") != "incompatible_definitions":
			return "resume ignored table %d" % i
	var swapped := _two_layouts(path, texts)
	if swapped != "":
		return swapped
	var other: GocchaExplore = WorldPort.resume_journey(path).world
	for result: String in ["", "unavailable"]:
		for world: GocchaExplore in [live, other]:
			if world.query_pick_up(stone.observed_id) != result or world.pick_up(stone.observed_id, -1, -1) != result:
				return "different pickup decision"
		if other.save_journey(path) != "":
			return "failed to replace save"
		other = WorldPort.resume_journey(path).world
	for i in 64:
		if live.snapshot() != other.snapshot() or live.object_snapshot() != other.object_snapshot() or live.land(0) != other.land(0):
			return "different observation after reload"
		if live.advance(16 * TICK) != other.advance(16 * TICK):
			return "different events after reload"
	var crowded := _with_more_than_a_place_holds(path)
	if crowded == "":
		crowded = _without_what_starts_one(path)
	return crowded if crowded != "" else _without_what_digs_its_floors(path)


## One creature more than the crypt has room for starts no journey, and the file that asks for it
## is named. A journey already begun is not asked.
func _with_more_than_a_place_holds(path: String) -> String:
	var shipped := WorldPort.content_root
	var dir := DirAccess.create_temp("crowded")
	var failure := EditedContent.put(dir.get_current_dir(), {"dungeons/dwellers": ['"count": 5', '"count": 6']})
	if failure == "":
		var texts := WorldPort.definitions()
		var begun := GocchaExplore.expedition(7, 64, texts[0], texts[1], texts[2], texts[3], texts[4])
		var told := "content/dungeons/dwellers.json: places.crypt: 6 creatures, more than the 5 it has room for"
		var resumed: Dictionary = WorldPort.resume_journey(path)
		if begun.has("world") or begun.get("error") != told:
			failure = "six creatures in the crypt: %s" % [begun]
		elif not resumed.has("world") or resumed.world.save_journey(path) != "":
			failure = "six creatures closed a journey already begun: %s" % [resumed]
	WorldPort.content_root = shipped
	return failure


## A journey goes on without the files that only start one, missing or no longer readable: it
## resumes as it was, and its quick slots still name their supplies.
func _without_what_starts_one(path: String) -> String:
	var whole: GocchaExplore = WorldPort.resume_journey(path).world
	var name := WorldPort.supply_name("salve")
	if name == "":
		return "the salve has no name"
	var shipped := WorldPort.content_root
	var dir := DirAccess.create_temp("started")
	var failure := ""
	for file: String in STARTING:
		var folder := dir.get_current_dir().path_join(file.get_file())
		failure = EditedContent.put(folder, {}) if failure == "" else failure
		var edited := folder.path_join("content/%s.json" % file)
		for text: String in ["missing", "{}"]:
			if failure != "":
				break
			if text == "missing":
				DirAccess.remove_absolute(edited)
			else:
				FileAccess.open(edited, FileAccess.WRITE).store_string(text)
			var resumed: Dictionary = WorldPort.resume_journey(path)
			if not resumed.has("world") or resumed.world.object_snapshot() != whole.object_snapshot():
				failure = "with %s %s: %s" % [file, text, resumed.get("error", "another journey")]
			elif WorldPort.supply_name("salve") != name:
				failure = "with %s %s the quick slots lost their names" % [file, text]
			elif resumed.world.save_journey(path) != "":
				failure = "with %s %s the journey could not be saved" % [file, text]
		WorldPort.content_root = shipped
	return failure


## Without the definition its crypt is dug by, a journey is refused with the reason and its file is
## left as it was.
func _without_what_digs_its_floors(path: String) -> String:
	var record := FileAccess.get_file_as_bytes(path)
	var shipped := WorldPort.content_root
	var dir := DirAccess.create_temp("undug")
	var failure := EditedContent.put(dir.get_current_dir(), {})
	var edited := dir.get_current_dir().path_join("content/%s.json" % DUG_BY)
	for text: String in ["missing", "{}"]:
		if failure != "":
			break
		if text == "missing":
			DirAccess.remove_absolute(edited)
		else:
			FileAccess.open(edited, FileAccess.WRITE).store_string(text)
		var error: String = WorldPort.resume_journey(path).get("error", "")
		if error != "incompatible_definitions" or FileAccess.get_file_as_bytes(path) != record:
			failure = "with %s %s the journey opened or its file changed: %s" % [DUG_BY, text, error]
	WorldPort.content_root = shipped
	return failure


## Two layout tables in one process: each session keeps the floors of its own, and a
## record opens only under the table that dug them.
func _two_layouts(path: String, texts: Array) -> String:
	var kept := FileAccess.get_file_as_bytes(path)
	var edited := texts.duplicate()
	edited[4] = texts[4].replace("\t44\t34\t", "\t48\t36\t")
	if edited[4] == texts[4]:
		return "layout edit changed nothing"
	var wide: GocchaExplore = GocchaExplore.expedition(7, 64, edited[0], edited[1], edited[2], edited[3], edited[4]).world
	if wide.save_journey(path) != "unsupported_version" or FileAccess.get_file_as_bytes(path) != kept:
		return "another layout overwrote the record"
	var own := path + ".wide"
	if wide.save_journey(own) != "":
		return "edited layouts could not be saved"
	if WorldPort.resume_journey(own).get("error") != "incompatible_definitions":
		return "the current table opened a record of other floors"
	var back := GocchaExplore.resume_journey(own, edited[0], edited[1], edited[2], edited[3], edited[4])
	if not back.has("world") or back.world.snapshot() != wide.snapshot():
		return "edited layouts did not resume"
	return ""


func _play(path: String) -> String:
	var scene: Node = load(Driver.SCENE).instantiate()
	var slot := scene.get_node("JourneySave")
	slot.path = path
	root.add_child(scene)
	current_scene = scene
	scene.set_process(false)
	var drive := Driver.new(self, null, null, scene)
	for i in 5:
		drive.frame(16 * TICK / 1000000.0)
	drive.tap(KEY_G)
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var expected: Dictionary = scene.port.snapshot
	var objects: Dictionary = scene.port.objects
	var land: Dictionary = scene.port.known_land()
	if not expected.paused or objects.bag.items.size() != 1:
		return "did not pause with the stone"
	drive.tap(KEY_F5)
	if not FileAccess.file_exists(path):
		return "F5 did not save"
	var covered := await NoticeLayout.check(scene)
	if covered != "":
		return covered
	drive.tap(KEY_SPACE)
	drive.frame()
	var later: Dictionary = scene.port.snapshot
	slot.path = path.path_join("missing")
	drive.tap(KEY_F5)
	if not slot.notice.text.contains("保存できません") or scene.port.snapshot != later:
		return "failed save disturbed play"
	slot.path = path + ".bad"
	var file := FileAccess.open(slot.path, FileAccess.WRITE)
	file.store_string("bad")
	file.close()
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	if current_scene != scene or scene.port.snapshot != later or not slot.notice.text.contains("壊れ"):
		return "bad file disturbed the scene"
	var future := FileAccess.get_file_as_bytes(path)
	future[6] += 1
	file = FileAccess.open(slot.path, FileAccess.WRITE)
	file.store_buffer(future)
	file.close()
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	if current_scene != scene or not slot.notice.text.contains("ゲームの決まりが違う版の記録なので読み込めません"):
		return "unsupported version disturbed the scene"
	# The longest line the save shows.
	slot._notice(slot.WORDS.elsewhere)
	for window: Vector2i in [Driver.game_window(), SMALL]:
		root.size = window
		await process_frame
		covered = await NoticeLayout.check(scene)
		if covered != "":
			return "%s: %s" % [window, covered]
	root.size = Driver.game_window()
	await process_frame
	# What it did not write itself it never writes over, and asks nothing: it takes another place.
	var foreign: String = slot.path
	drive.tap(KEY_F5)
	if FileAccess.get_file_as_bytes(foreign) != future or slot.path == foreign or not slot.notice.text.contains("保存しました"):
		return "beside another build's record: " + slot.notice.text
	if WorldPort.resume_journey(slot.path).has("error"):
		return "the record beside it does not load"
	slot.path = path
	drive.tap(KEY_F9)
	if current_scene != scene or not slot.notice.text.contains("未保存"):
		return "missing load confirmation"
	drive.tap(KEY_F9)
	await scene_changed
	var fresh := current_scene
	fresh.set_process(false)
	if fresh.port.snapshot != expected or fresh.port.objects != objects or fresh.port.known_land() != land:
		return "fresh scene did not resume the saved game"
	if fresh.get_node("JourneySave").notice.text != "旅の記録から再開しました":
		return "fresh scene did not report the resumed record"
	drive = Driver.new(self, null, null, fresh)
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await process_frame
	await process_frame
	var folio: Control = fresh.find_child("Inventory", true, false)
	var weight: String = folio.book.find_child("WeightText", true, false).text
	if not folio.book.visible or folio.bag.rows.size() != 1 or folio.bag.rows[0].name != "石材" or weight != "2.4s / 29.0s":
		return "the folio did not show the carried stone: %s" % weight
	drive.tap(KEY_SPACE)
	drive.frame()
	if fresh.port.snapshot.tick <= expected.tick:
		return "clock did not resume"
	return await _menu(fresh, drive)


## A pause menu calls the same requests as F5 and F9. A confirmation never
## outlives a pause change and never answers another request or key.
func _menu(scene: Node, drive: Driver) -> String:
	var slot := scene.get_node("JourneySave")
	var seen: Array[String] = []
	slot.notice_changed.connect(func(text: String) -> void: seen.append(text))
	if not slot.has_record():
		return "menu cannot see the record"
	var before := FileAccess.get_file_as_bytes(slot.path)
	# What takes back the question of the menu's load: a pause, the menu, and a save, which then
	# does its own work at once.
	for withdraw: Callable in [func() -> void:
			paused = true
			paused = false, slot.cancel_pending, drive.tap.bind(KEY_F5)]:
		slot.request_load()
		if not slot.notice.text.contains("もう一度読み込む") or seen.back() != slot.notice.text:
			return "menu load did not ask first"
		withdraw.call()
		slot.request_load()
		await process_frame
		if current_scene != scene or not slot.notice.text.contains("もう一度読み込む"):
			return "a withdrawn question was answered"
		slot.cancel_pending()
	if FileAccess.get_file_as_bytes(slot.path) == before or not seen.any(func(text: String) -> bool: return text.contains("保存しました")):
		return "one F5 did not write over the journey's own record"
	# Loading from a paused menu replaces the scene with a running one.
	paused = true
	slot.request_load()
	slot.request_load()
	await scene_changed
	if paused or current_scene == scene:
		return "menu load left the game paused"
	var running := current_scene
	running.set_process(false)
	# A scene stopped at its startup error has nothing to save or leave.
	var resumed_slot := running.get_node("JourneySave")
	var kept := FileAccess.get_file_as_bytes(resumed_slot.path)
	running.port.startup_error = "broken"
	for request in [resumed_slot.request_save, resumed_slot.request_load]:
		request.call()
		request.call()
	for i in 3:
		await process_frame
	running.port.startup_error = ""
	if current_scene != running or FileAccess.get_file_as_bytes(resumed_slot.path) != kept:
		return "a failed start still saved or loaded"
	return ""
