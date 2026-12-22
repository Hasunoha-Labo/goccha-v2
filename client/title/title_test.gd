extends "res://explore/tests/map_stage.gd"
## From the title to a journey and back: what Enter does first, that every journey keeps to its own
## record, and that nobody leaves one without being told. What the shelf of records shows and
## refuses is slots_test.gd's.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const WorldPort := preload("res://explore/world_port.gd")
const TITLE_SCENE := "res://title/title.tscn"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await CaseRunner.run(self, [_the_title_offers_what_there_is, _the_usual_journey_is_the_same, _every_journey_reads_the_looks,
			_a_map_that_cannot_be_kept, _chosen_once, _by_keys_alone, _each_journey_keeps_its_slot, _a_new_journey_risks_no_record,
			_nothing_is_left_running, _left_while_down],
			_leave, func(ran: int) -> String: return "from the title and back: %d cases" % ran)


func _focus() -> String:
	return str(root.gui_get_focus_owner().name) if root.gui_get_focus_owner() != null else ""


func _names() -> Array:
	return current_scene._buttons.map(func(button: Button) -> String: return str(button.name))


func _press(id: String) -> void:
	await _hit(current_scene.find_child(id, true, false))


## A new game in the usual world.
func _new() -> void:
	await _press("New")
	await _press("Usual")


## Goes on with the journey in this slot.
func _go_on(number: int) -> void:
	await _press("Resume")
	await process_frame
	current_scene.slots.choose(number - 1)
	await _tap(KEY_ENTER)


func _seen(number: int) -> Array:
	for slot in JourneySlots.taken():
		if slot.number == number:
			return [slot.kind, slot.title]
	return []


## The answers under the question before leaving, and the one Enter gives.
func _answers() -> Array:
	var asked: Control = _desk().leaving
	return [asked._buttons.map(func(button: Button) -> String: return str(button.name)), str(asked._buttons[asked._at].name)]


## On the map in the folder: "" or that no journey began.
func _set_out() -> String:
	await _maps()
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) else "no journey on the map began"


func _pond() -> Dictionary:
	return {"ground": [[763, 744, "water"], [762, 744, "water"]]}


## The words on every button, from the top.
func _captions() -> Array:
	return current_scene._buttons.map(func(button: Button) -> String:
		return " ".join([button.text] + button.find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text)).strip_edges())


## The owner's menu, and nothing else on it. By keys alone.
func _the_title_offers_what_there_is() -> String:
	for old: Dictionary in [{}, {1: 5}, {3: 5}, {1: 5, 2: 60}]:
		await _open(old)
		var go_on := [] if old.is_empty() else ["つづきから"]
		if _captions() != go_on + ["ニューゲーム", "ゲームを終了する"] or _focus() != ("New" if old.is_empty() else "Resume") or current_scene._told.text != "":
			return "with %s: %s, and Enter goes to %s" % [old.keys(), _captions(), _focus()]
		# Also with one record alone the shelf opens (owner decision).
		if not old.is_empty():
			await _tap(KEY_ENTER)
			if not current_scene.slots.visible:
				return "going on with %s opens no shelf" % [old.keys()]
			await _tap(KEY_ESCAPE)
			if current_scene.slots.visible or _focus() != "Resume" or current_scene.scene_file_path != TITLE_SCENE:
				return "Esc does not go back from the shelf"
		var logo: Vector2 = current_scene._asked.global_position
		if not old.is_empty():
			await _tap(KEY_DOWN)
		await _tap(KEY_ENTER)
		if _captions() != ["いつもの世界", "描いた地図", "もどる"] or _focus() != "Usual":
			return "a new game asks %s, and Enter goes to %s" % [_captions(), _focus()]
		if current_scene._asked.global_position != logo:
			return "the menu moves from one question to the next"
		await _tap(KEY_DOWN)
		await _tap(KEY_DOWN)
		await _tap(KEY_ENTER)
		if _focus() != "New":
			return "back from the new game Enter goes to %s" % _focus()
	# A file dropped on the shelf is shown among the maps.
	await _open({1: 5})
	await _tap(KEY_ENTER)
	root.files_dropped.emit(PackedStringArray())
	return "" if _window().visible and not current_scene.slots.visible else "a drop on the shelf opens no maps"


## Byte for byte the journey the exploration scene begins by itself.
func _the_usual_journey_is_the_same() -> String:
	await _open()
	var stop := func(node: Node) -> void:
		if node.scene_file_path == Driver.SCENE:
			node.ready.connect(node.set_process.bind(false))
	node_added.connect(stop)
	await _new()
	var begun := await _until(Driver.SCENE)
	node_added.disconnect(stop)
	if not begun:
		return "no journey began"
	var paths := [_dir.get_current_dir().path_join("by_title"), _dir.get_current_dir().path_join("by_itself")]
	if current_scene.port._world.save_journey(paths[0]) != "" or WorldPort.new()._world.save_journey(paths[1]) != "":
		return "the journeys could not be written"
	var made := FileAccess.get_file_as_bytes(paths[0])
	return "" if not made.is_empty() and made == FileAccess.get_file_as_bytes(paths[1]) else "the title begins another journey"


## The colours are read anew by a second journey, and a table that broke meanwhile stops it.
func _every_journey_reads_the_looks() -> String:
	var shipped := MaterialLooks.file
	var text := FileAccess.get_file_as_string(shipped)
	var first: Color
	var failure := ""
	await _open()
	for edited: String in ["", RegEx.create_from_string("(\"base\": \")#[0-9a-fA-F]{6}").sub(text, "$1#123456", true), "{}"]:
		if edited != "":
			MaterialLooks.file = _dir.get_current_dir().path_join("looks.json")
			FileAccess.open(MaterialLooks.file, FileAccess.WRITE).store_string(edited)
		# A table that does not read is reported as an error, which is expected here.
		Engine.print_error_messages = edited != "{}"
		await _new()
		var begun := await _until(Driver.SCENE)
		Engine.print_error_messages = true
		if not begun:
			failure = "no journey began"
			break
		if edited == "{}":
			if not current_scene.port.startup_error.contains("looks.json"):
				failure = "a broken table did not stop the second journey"
			else:
				JourneyStart.drop(current_scene)
			break
		var material: String = MaterialLooks._looks.keys()[0]
		var base: Color = MaterialLooks.of(material).base
		if edited == "":
			first = base
		elif base == first or base != Color("#123456"):
			failure = "the second journey shows %s, as the first" % base
			break
		failure = await _leave_with("Go")
		if failure != "":
			break
	MaterialLooks.file = shipped
	MaterialLooks.read()
	return failure


## Nobody sets out on a map the game could not keep.
func _a_map_that_cannot_be_kept() -> String:
	await _open()
	_put("a.json", _map("山", "", {}), 5)
	FileAccess.open(_window().library.keep, FileAccess.WRITE).store_string("no folder")
	await _maps()
	await _tap(KEY_ENTER)
	for i in 5:
		await process_frame
	if current_scene.scene_file_path != TITLE_SCENE:
		return "a journey began on a map without a copy"
	return "" if current_scene._told.text.contains("控えを取れません") else "said: " + current_scene._told.text


## While the land is made, nothing more is taken from the keys.
func _chosen_once() -> String:
	await _open()
	_put("a.json", _map("山", "", _pond()), 5)
	await _maps()
	_window().library.hold(_window().entries[0])
	var chosen := []
	_window().chosen.connect(func(_map_: RefCounted) -> void: chosen.append(1))
	await _tap(KEY_ENTER)
	for code: Key in [KEY_ENTER, KEY_DELETE]:
		for pressed: bool in [true, false]:
			var event := InputEventKey.new()
			event.keycode = code
			event.physical_keycode = code
			event.pressed = pressed
			root.push_input(event)
	if chosen.size() != 1 or _window().question.visible:
		return "chosen %d times, and the question is %s" % [chosen.size(), _window().question.visible]
	return "" if await _until(Driver.SCENE) else "no journey began"


## There and back without a mouse. What is pressed on the way to the title is not taken.
func _by_keys_alone() -> String:
	await _open()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ENTER)
	if _desk().busy() or paused:
		return "Enter does not go back to the game"
	await _tap(KEY_ESCAPE)
	# There is no record to load, so that one is passed over.
	await _tap(KEY_DOWN)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	if not _desk().leaving.visible:
		return "the title is out of the keys' reach"
	await _tap(KEY_DOWN)
	# All in one frame, before the scene can be gone.
	_tap(KEY_ENTER)
	_tap(KEY_ESCAPE)
	await _tap(KEY_F5)
	if not await _until(TITLE_SCENE) or paused:
		return "the title is not there or stands still"
	return "" if JourneySlots.taken().is_empty() else "a journey left without recording was recorded"


## A journey on a map and a usual one are begun, saved, left and gone on with, by F5, F9 and the
## title, and each stays in its slot and what it was.
func _each_journey_keeps_its_slot() -> String:
	await _open()
	_put("a.json", _map("山", "", _pond()), 5)
	var failure := await _set_out()
	if failure != "":
		return failure
	if not JourneySlots.taken().is_empty():
		return "setting out wrote a record"
	await _tap(KEY_F5)
	if _seen(1) != ["on_map", "山"] or JourneySlots.taken().size() != 1:
		return "F5 on a map wrote %s" % [_seen(1)]
	failure = await _leave_with("Go")
	if failure != "":
		return failure
	await _new()
	if not await _until(Driver.SCENE):
		return "no usual journey began"
	var kept := [_bytes(1), PackedByteArray()]
	await _tap(KEY_F5)
	kept[1] = _bytes(2)
	if _seen(2) != ["usual", ""] or _bytes(1) != kept[0] or kept[0] == kept[1]:
		return "F5 on a usual journey beside it wrote %s" % [_seen(2)]
	for number: int in [1, 2]:
		failure = await _leave_with("Go")
		if failure != "":
			return failure
		await _go_on(number)
		if not await _until(Driver.SCENE):
			return "slot %d did not open" % number
		# Once more by F9, whose scene is a new one again.
		var before := current_scene
		await _tap(KEY_F9)
		await _tap(KEY_F9)
		for i in 900:
			await process_frame
			if current_scene != null and current_scene != before:
				break
		for i in 4:
			await process_frame
		var record: Node = current_scene.get_node("JourneySave")
		if current_scene == before or not record.resumed or record.path != JourneySlots.path_of(number):
			return "F9 in slot %d goes on with %s" % [number, record.path]
		await _tap(KEY_F5)
		if not record.notice.text.contains("スロット %d に保存しました" % number) or _bytes(number) == kept[number - 1]:
			return "said: " + record.notice.text
		if _bytes(3 - number) != kept[2 - number] or JourneySlots.taken().size() != 2:
			return "saving slot %d after F9 wrote elsewhere" % number
		if _seen(number) != [["on_map", "山"], ["usual", ""]][number - 1]:
			return "slot %d then holds %s" % [number, _seen(number)]
		kept[number - 1] = _bytes(number)
	return ""


## Beside the record of an earlier journey a new one is recorded at the first press, in a slot of its
## own, and leaving it asks only about itself.
func _a_new_journey_risks_no_record() -> String:
	await _open()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	await _ask()
	if _answers() != [["Save", "Go", "Stay"], "Save"]:
		return "never recorded: %s" % [_answers()]
	await _tap(KEY_ESCAPE)
	if not _desk().menu.visible:
		return "Esc does not go back to the menu"
	await _hit(_desk().menu.find_children("*", "Button", true, false)[3])
	await _tap(KEY_ENTER)
	if not await _until(TITLE_SCENE) or _focus() != "Resume":
		return "recorded and left, and the title offers %s" % _focus()
	var kept := _bytes(1)
	await _new()
	if not await _until(Driver.SCENE):
		return "no second journey began"
	await _ask()
	var asked := _said_on(_desk().leaving)
	if _answers() != [["Save", "Go", "Stay"], "Save"] or not asked.contains("まだ記録していません") or asked.contains("別の旅"):
		return "beside another journey: %s, %s" % [_answers(), asked]
	await _tap(KEY_ENTER)
	if not await _until(TITLE_SCENE) or _bytes(1) != kept or _bytes(2).is_empty():
		return "leaving with a record touched the first one or wrote none"
	await _new()
	if not await _until(Driver.SCENE):
		return "no third journey began"
	await _tap(KEY_F5)
	if not current_scene.get_node("JourneySave").notice.text.contains("スロット 3 に保存しました") or _bytes(1) != kept:
		return "F5 said: " + current_scene.get_node("JourneySave").notice.text
	await _ask()
	asked = _said_on(_desk().leaving)
	return "" if _answers() == [["Save", "Go", "Stay"], "Save"] and asked.contains("に記録しました") else "once recorded: %s, %s" % [_answers(), asked]


## Going in and out leaves no world, no timer, no sound and nothing that listens.
func _nothing_is_left_running() -> String:
	await _open()
	var counts := []
	for i in 3:
		await _new()
		if not await _until(Driver.SCENE):
			return "no journey began"
		var world: WeakRef = weakref(current_scene.port._world)
		var sounds: Node = current_scene.sounds
		var sounding := func() -> int: return sounds._playbacks.filter(sounds._still_alive).size()
		if sounding.call() == 0:
			return "journey %d is silent" % i
		var left := [-1]
		current_scene.tree_exiting.connect(func() -> void: left[0] = sounding.call())
		var failure := await _leave_with("Go")
		if failure != "":
			return failure
		for j in 5:
			await process_frame
		if left[0] != 0:
			return "%d sounds of journey %d still run at the title" % [left[0], i]
		if world.get_ref() != null:
			return "the world of journey %d is still there" % i
		if auto_accept_quit != true:
			return "the title does not close with its window"
		# The window it opens, then the question behind that.
		root.files_dropped.emit(PackedStringArray())
		await _tap(KEY_ESCAPE)
		await _tap(KEY_ESCAPE)
		counts.append([Performance.get_monitor(Performance.OBJECT_NODE_COUNT), Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
				root.files_dropped.get_connections().size()])
	return "" if counts[1] == counts[2] and counts[2][1] == 0 and counts[2][2] == 1 else "nodes, orphans and listeners: %s" % [counts]


## Beaten down in the game's own fight: nothing can be recorded, and the player can still leave.
func _left_while_down() -> String:
	await _open()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	current_scene.set_process(false)
	var drive := Driver.new(self, null, null, current_scene)
	drive.frame(0.0)
	drive.tap(KEY_F5)
	var kept := _bytes(1)
	var fight := RealFight.new(drive)
	var failure := fight.find()
	for i in 40:
		if failure != "" or fight.me().phase == "fallen":
			break
		failure = await fight.stand()
	if fight.me().phase != "fallen":
		return "still standing: " + failure
	# As the body falls, and again under the result.
	for shown: bool in [false, true]:
		for i in 200 if shown else 1:
			drive.frame()
		await process_frame
		await _tap(KEY_ESCAPE)
		if not _desk().menu.visible or not _desk()._save.disabled:
			return "down, and the menu is %s" % ("open" if _desk().menu.visible else "shut")
		await _tap(KEY_F5)
		if _bytes(1) != kept:
			return "the fallen were recorded"
		await _hit(_desk().menu.find_children("*", "Button", true, false)[3])
		if _answers() != [["Go", "Stay"], "Stay"]:
			return "down, and asked %s" % [_answers()]
		if not shown:
			await _tap(KEY_ESCAPE)
			await _tap(KEY_ESCAPE)
			if paused:
				return "the world stands still after the menu"
	# Another window writes the record over while the question promises it.
	if not _said_on(_desk().leaving).contains("は残ります"):
		return "down, and of the record is said: " + _said_on(_desk().leaving)
	_write(1, "another's".to_utf8_buffer())
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if not _desk().leaving.visible or not _said_on(_desk().leaving).contains("この旅の記録は、別の画面で書き換えられました"):
		return "down, and the record that is gone was not told: " + _said_on(_desk().leaving)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if not await _until(TITLE_SCENE) or _bytes(1) != "another's".to_utf8_buffer():
		return "the title did not come or the record changed"
	return "" if _focus() == "Resume" else "the title offers " + _focus()
