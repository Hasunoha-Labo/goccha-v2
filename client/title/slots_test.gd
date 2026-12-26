extends "res://explore/tests/map_stage.gd"
## The shelf of journeys: what it shows, what it opens, and that no journey loses its record to
## another, to a second window of the game, or to a card that is late, damaged or not its own.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const MapWindow := preload("res://explore/maps/map_window.gd")
const SlotPicture := preload("res://explore/slot_picture.gd")
const Sounds := preload("res://actor/protagonist_sounds.gd")
## What the build d76b67e1 wrote with its own F5, in an older format.
const OLDER := "res://explore/tests/saves/main_d76b67e1.goccha"
const TITLE_SCENE := "res://title/title.tscn"
const RED := Color(1.0, 0.0, 0.0)
const BLUE := Color(0.0, 0.0, 1.0)

## Two records of this build, a moment apart.
var _good: Array[PackedByteArray] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var world: GocchaExplore = WorldPort.new()._world
	for i in 2:
		var path := _dir.get_current_dir().path_join("good%d" % i)
		world.save_journey(path)
		_good.append(FileAccess.get_file_as_bytes(path))
		world.advance(16 * GocchaExplore.TICK_USEC)
	await CaseRunner.run(self, [_each_slot_shows_its_journey, _a_card_of_something_else_shows_nothing, _what_cannot_be_opened_says_why,
			_none_can_be_opened, _a_row_grows_when_all_are_taken, _the_keys_and_the_pointer_choose, _only_the_one_asked_about_goes,
			_a_question_goes_with_its_shelf, _what_stays_is_told, _only_what_is_shown_goes_on, _f9_reads_what_it_asked_about, _leaving_tells_of_the_record, _another_window_is_not_written_over, _the_record_comes_before_its_picture, _leaving_waits_for_the_picture, _on_the_way_back_nothing_is_recorded,
			_the_picture_shows_no_more_than_the_view, _it_folds_with_the_window],
			_leave, func(ran: int) -> String: return "the shelf of journeys: %d cases" % ran)


func _picture(colour: Color) -> Image:
	var image := Image.create_empty(SlotPicture.KEPT.x, SlotPicture.KEPT.y, false, Image.FORMAT_RGB8)
	image.fill(colour)
	return image


func _card(number: int, kind: String, title: String, place: String, picture: Image) -> void:
	var path: String = JourneySlots.path_of(number)
	JourneySlots.write_card(path, JourneySlots.digest(path), kind, title, place, picture)


func _seen(slot: JourneySlots.Slot) -> Array:
	return [slot.kind, slot.title, slot.place, null if slot.picture == null else _colour(slot.picture.get_image())]


func _colour(image: Image) -> String:
	var at := image.get_pixel(100, 60)
	return "red" if at.r > 0.8 and at.b < 0.2 else "blue" if at.b > 0.8 and at.r < 0.2 else str(at)


## What is on the shelf's place with this number: its words from the top.
func _words(number: int) -> Array:
	return current_scene.slots._niches[number - 1].find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text)


func _parts(number: int) -> Array:
	return current_scene.slots._niches[number - 1].get_children().map(func(part: Node) -> String: return str(part.name))


func _shelf() -> void:
	await _tap(KEY_ENTER)
	for i in current_scene.slots.slots.size() + 2:
		await process_frame


## Goes on with the first one shown.
func _on() -> String:
	await _shelf()
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) else "the journey did not go on"


## A new journey in the usual world, from a title without records: "" or that none began.
func _begin() -> String:
	await _open()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) else "no journey began"


## Until another scene than `before` is there, or `timeout_ms` ms are over. One on its way by then has 20 s more.
func _changed(before: Node, timeout_ms := 20_000) -> bool:
	var until := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < until + (20_000 if current_scene == null else 0):
		await process_frame
		if current_scene != null and current_scene != before:
			return true
		OS.delay_msec(1)
	return false


## True if the scene changes away from `before` within `frames` frames or while `journey` is going back.
func _changed_within(before: Node, journey: Node, frames: int) -> bool:
	var until := Time.get_ticks_msec() + 20_000
	for i in frames:
		await process_frame
		if current_scene != null and current_scene != before:
			return true
	while is_instance_valid(journey) and journey.going_back and Time.get_ticks_msec() < until:
		await process_frame
		if current_scene != null and current_scene != before:
			return true
		OS.delay_msec(1)
	return current_scene != null and current_scene != before


## Newest first, each in its own place, with its picture, its land, where and when.
func _each_slot_shows_its_journey() -> String:
	await _open()
	_write(1, _good[0], 60 * 30)
	_write(2, _good[1], 5)
	_write(5, _good[0], 90)
	_card(1, "usual", "", "above", _picture(RED))
	_card(2, "on_map", "湖のほとり", "below", _picture(BLUE))
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	if not shelf.visible or current_scene._column.visible or shelf.at != 1 or shelf.slots.size() != JourneySlots.LEAST:
		return "Enter goes to place %d of %d" % [shelf.at + 1, shelf.slots.size()]
	var at := func(number: int) -> String: return MapWindow.when(FileAccess.get_modified_time(JourneySlots.path_of(number)))
	for told: Array in [[1, ["1", "地上　" + at.call(1)]], [2, ["2", "湖のほとり", "地下　" + at.call(2)]],
			[5, ["5", "旅の記録", at.call(5)]], [3, ["3　空き"]], [8, ["8　空き"]]]:
		if _words(told[0]) != told[1]:
			return "place %d says %s, not %s" % [told[0], _words(told[0]), told[1]]
	if _seen(shelf.slots[0]) != ["usual", "", "above", "red"] or _seen(shelf.slots[1]) != ["on_map", "湖のほとり", "below", "blue"]:
		return "the pictures are %s and %s" % [_seen(shelf.slots[0]), _seen(shelf.slots[1])]
	if "frame_lit" not in _parts(2) or "book" not in _parts(5) or "bar" in _parts(1) + _parts(2) + _parts(5):
		return "the places are drawn with %s, %s, %s" % [_parts(1), _parts(2), _parts(5)]
	# The newest has a picture. The one without a card says how it gets one.
	if shelf._told.text != "":
		return "the newest says: " + shelf._told.text
	shelf.choose(4)
	if not shelf._told.text.contains("次に記録すると") or shelf._go.disabled:
		return "the one without a card says: " + shelf._told.text
	await _tap(KEY_ESCAPE)
	if shelf.visible or not current_scene._column.visible or str(root.gui_get_focus_owner().name) != "Resume":
		return "Esc does not go back to the title"
	return ""


## The crash between a record and its card, and every card that is not that record's own: the
## journey is there and opens, and nothing is said of it that belongs to another.
func _a_card_of_something_else_shows_nothing() -> String:
	await _open()
	_write(1, _good[0])
	_card(1, "on_map", "湖のほとり", "below", _picture(RED))
	var card: String = JourneySlots.path_of(1) + ".card"
	var whole := FileAccess.get_file_as_string(card)
	# Recorded once more, and gone before the new card was written.
	_write(1, _good[1])
	if _seen(JourneySlots.taken()[0]) != ["", "", "", null]:
		return "another record's card shows %s" % [_seen(JourneySlots.taken()[0])]
	_write(1, _good[0])
	if _seen(JourneySlots.taken()[0]) != ["on_map", "湖のほとり", "below", "red"]:
		return "its own card shows %s" % [_seen(JourneySlots.taken()[0])]
	var own: Dictionary = JSON.parse_string(whole)
	var spoilt := {"half a card": whole.left(whole.length() / 2), "nothing": "", "a list": "[]", "a number": "7"}
	for part: String in own:
		for other: Variant in [null, 7, "他", {}, ["below"]]:
			var changed := own.duplicate()
			changed[part] = other
			spoilt["%s = %s" % [part, other]] = JSON.stringify(changed)
	var small := own.duplicate()
	small.picture = Marshalls.raw_to_base64(Image.create_empty(9, 9, false, Image.FORMAT_RGB8).save_webp_to_buffer())
	spoilt["a picture of another size"] = JSON.stringify(small)
	for what: String in spoilt:
		FileAccess.open(card, FileAccess.WRITE).store_string(spoilt[what])
		var seen := _seen(JourneySlots.taken()[0])
		var part := what.get_slice(" = ", 0)
		var left := {"kind": ["", "", "below", "red"], "title": ["on_map", "", "below", "red"], "place": ["on_map", "湖のほとり", "", "red"],
				"picture": ["on_map", "湖のほとり", "below", null], "a picture of another size": ["on_map", "湖のほとり", "below", null]}
		var expected: Array = left.get(part, ["", "", "", null])
		if what == "title = 他":
			expected = ["on_map", "他", "below", "red"]
		if seen != expected:
			return "with %s the card shows %s" % [what, seen]
	current_scene._open()
	var failure := await _on()
	return "with a spoilt card " + failure if failure != "" else ""


## Another build's and damaged ones keep their places, say why and hide none; the first is the
## newest that can be opened.
func _what_cannot_be_opened_says_why() -> String:
	await _open()
	var newer := _good[0].duplicate()
	newer.encode_u16(6, newer.decode_u16(6) + 1)
	_write(1, _good[0], 60)
	_write(2, FileAccess.get_file_as_bytes(OLDER), 5)
	_write(3, newer, 4)
	_write(4, _good[1].slice(0, 900), 3)
	# Older than the one Enter goes to, so it is only read once the shelf is there.
	_write(5, _good[1].slice(0, 900), 90)
	_card(2, "usual", "", "above", _picture(RED))
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	if shelf.at != 0:
		return "Enter goes to place %d" % (shelf.at + 1)
	for told: Array in [[2, "別の版なので開けません"], [3, "別の版なので開けません"], [4, "壊れていて開けません"], [5, "壊れていて開けません"]]:
		if _words(told[0])[-1] != told[1]:
			return "place %d says %s" % [told[0], _words(told[0])]
	if "bar" not in _parts(2) or "bar" not in _parts(3) or "book_broken" not in _parts(4) or _words(1).size() != 3:
		return "drawn with %s, %s; the good one says %s" % [_parts(2), _parts(4), _words(1)]
	# By other definitions.
	var shipped := WorldPort.content_root
	var text := FileAccess.get_file_as_string(shipped.path_join("content/rescue/rescue.json"))
	var found := RegEx.create_from_string("\"[a-z_]+\": \\d+").search(text).get_string()
	var failure := EditedContent.put(_dir.get_current_dir().path_join("edited"), {"rescue/rescue": [found, found + "1"]})
	if failure == "":
		# Looked at before, and refused only now.
		await _tap(KEY_ENTER)
		for i in 10:
			await process_frame
		if current_scene.scene_file_path != TITLE_SCENE or current_scene._wait.visible or _words(1)[-1] != "別の版なので開けません" or not shelf._go.disabled or not shelf._told.text.contains("消えずに残っています"):
			failure = "one refused after it was looked at: %s, %s" % [_words(1), shelf._told.text]
	if failure == "":
		await _tap(KEY_ESCAPE)
		await _shelf()
		if _words(1)[-1] != "別の版なので開けません" or _words(4)[-1] != "壊れていて開けません":
			failure = "under other definitions they say %s, %s" % [_words(1), _words(4)]
	WorldPort.content_root = shipped
	if failure != "":
		return failure
	# One that breaks after it was looked at stays, and says so.
	await _tap(KEY_ESCAPE)
	await _shelf()
	_write(1, _good[0].slice(0, 900))
	await _tap(KEY_ENTER)
	for i in 5:
		await process_frame
	if current_scene.scene_file_path != TITLE_SCENE or current_scene._wait.visible or not shelf.visible or _words(1)[-1] != "壊れていて開けません" or not shelf._go.disabled:
		return "one that broke meanwhile: %s" % [_words(1)]
	return "" if shelf._told.text.contains("書き換えられたので、開いていません") else "said: " + shelf._told.text


## Then nothing is opened, all of them are there, and a new journey takes a free place.
func _none_can_be_opened() -> String:
	await _open()
	var older := FileAccess.get_file_as_bytes(OLDER)
	for number in range(1, 9):
		_write(number, older, number)
	current_scene._open()
	await _shelf()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	var shelf: Control = current_scene.slots
	if not shelf.visible or not shelf._go.disabled or shelf.at != 0 or shelf._clear.disabled:
		return "place %d, and going on is %s" % [shelf.at + 1, "off" if shelf._go.disabled else "on"]
	if not shelf._told.text.contains("「ニューゲーム」"):
		return "said: " + shelf._told.text
	for number in range(1, 9):
		if _words(number)[-1] != "別の版なので開けません":
			return "place %d says %s" % [number, _words(number)]
	await _tap(KEY_ESCAPE)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	await _tap(KEY_F5)
	var journey := current_scene.get_node("JourneySave")
	if journey.path != JourneySlots.path_of(9) or not journey.notice.text.contains("スロット 9 に保存しました"):
		return "recorded as %s, said %s" % [journey.path.get_file(), journey.notice.text]
	for number in range(1, 9):
		if _bytes(number) != older:
			return "place %d was touched" % number
	var failure := await _leave_with("Go")
	if failure == "":
		failure = await _on()
	return failure if failure != "" else "" if current_scene.get_node("JourneySave").path == JourneySlots.path_of(9) else "another one went on"


func _a_row_grows_when_all_are_taken() -> String:
	for given: Array in [[7, 8], [8, 12], [12, 16]]:
		await _open()
		for number in range(1, given[0] + 1):
			_write(number, _good[0], number)
		current_scene._open()
		await _shelf()
		var shelf: Control = current_scene.slots
		if shelf.slots.size() != given[1] or _words(given[0] + 1) != ["%d　空き" % (given[0] + 1)]:
			return "%d taken, and %d places" % [given[0], shelf.slots.size()]
	# A free one between them is taken first.
	await _open()
	for number: int in [1, 3, 4]:
		_write(number, _good[0])
	return "" if JourneySlots.free_path() == JourneySlots.path_of(2) and JourneySlots.number_of(JourneySlots.path_of(2)) == 2 \
			and ["journey_map.goccha", "journey_1.goccha", "journey_02.goccha", "journey.goccha.17.old", "journey.goccha.card"].all(
			func(file: String) -> bool: return JourneySlots.number_of(file) == 0) else "the free one is " + JourneySlots.free_path()


func _the_keys_and_the_pointer_choose() -> String:
	await _open()
	for number: int in [1, 2, 4, 6]:
		_write(number, _good[number % 2], number)
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	for step: Array in [[KEY_LEFT, 1], [KEY_RIGHT, 2], [KEY_RIGHT, 4], [KEY_RIGHT, 4], [KEY_DOWN, 6], [KEY_DOWN, 6], [KEY_UP, 2], [KEY_LEFT, 1]]:
		await _tap(step[0])
		if shelf.at + 1 != step[1]:
			return "%s went to place %d, not %d" % [OS.get_keycode_string(step[0]), shelf.at + 1, step[1]]
	await _hit(shelf._niches[2])
	if shelf.at + 1 != 1:
		return "an empty place was chosen"
	await _hit(shelf._niches[5])
	if shelf.at + 1 != 6 or current_scene.scene_file_path != TITLE_SCENE:
		return "a press chose place %d" % (shelf.at + 1)
	await _hit(shelf._go)
	if not await _until(Driver.SCENE):
		return "the button did not go on"
	return "" if current_scene.get_node("JourneySave").path == JourneySlots.path_of(6) else "another one went on"


## Asked first, and Enter alone keeps it. What goes is the record chosen and its card, to the Trash.
func _only_the_one_asked_about_goes() -> String:
	await _open()
	for number: int in [1, 2, 3]:
		_write(number, _good[number % 2], number * 10)
		_card(number, "usual", "", "above", _picture(RED))
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	await _tap(KEY_RIGHT)
	await _tap(KEY_DELETE)
	var asked := _said_on(shelf.question)
	if not shelf.question.visible or not asked.contains("ゴミ箱") or not asked.contains("\n2\n"):
		return "asked: " + asked
	await _tap(KEY_ENTER)
	if shelf.question.visible or JourneySlots.taken().size() != 3:
		return "Enter alone does not keep it"
	await _tap(KEY_DELETE)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	var gone := Array(DirAccess.get_files_at(_trash()))
	gone.sort()
	if gone != ["journey_2.goccha", "journey_2.goccha.card"] or FileAccess.get_file_as_bytes(_trash().path_join(gone[0])) != _good[0]:
		return "in the Trash: %s" % [gone]
	if not shelf.visible or shelf.at != 0 or _words(2) != ["2　空き"] or _bytes(1) != _good[1] or _bytes(3) != _good[1]:
		return "then place %d is chosen, and the second says %s" % [shelf.at + 1, _words(2)]
	for i in 2:
		await _tap(KEY_DELETE)
		await _tap(KEY_UP)
		await _tap(KEY_ENTER)
	var names: Array = current_scene._buttons.map(func(button: Button) -> String: return str(button.name))
	return "" if not shelf.visible and names == ["New", "Settings", "Quit"] and current_scene._column.visible else "with none left: %s" % [names]


func _what_stays_is_told() -> String:
	await _open()
	_write(1, _good[0], 10)
	_write(2, _good[0], 20)
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	# Recorded in another window while the question stands.
	await _tap(KEY_RIGHT)
	await _tap(KEY_DELETE)
	_write(2, _good[1])
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if _bytes(2) != _good[1] or not shelf._told.text.contains("ゴミ箱へ移していません") or shelf.at != 1:
		return "one written meanwhile: place %d, %s" % [shelf.at + 1, shelf._told.text]
	JourneySlots.discard = func(_path: String) -> Error: return FAILED
	await _tap(KEY_DELETE)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if _bytes(2) != _good[1] or not shelf._told.text.contains("移せませんでした"):
		return "a full Trash says: " + shelf._told.text
	await _tap(KEY_LEFT)
	if shelf._told.text.contains("移せません"):
		return "it is still said of the next one"
	# Let go in another window while the question stands.
	JourneySlots.discard = _throw_away
	await _tap(KEY_DELETE)
	_lose(1)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if shelf._told.text != "スロット 1 の記録は、もうありません" or _words(1) != ["1　空き"] or _bytes(2) != _good[1]:
		return "of one that is gone is said: %s, and the first says %s" % [shelf._told.text, _words(1)]
	return ""


## A question is about the one it names, whatever happens to the screen: a window made smaller
## keeps it, and a file let go over the shelf, which opens the maps, takes it away.
func _a_question_goes_with_its_shelf() -> String:
	await _open()
	for number: int in [1, 2, 3]:
		_write(number, _good[number % 2], number * 10)
	current_scene._open()
	await _shelf()
	var shelf: Control = current_scene.slots
	await _tap(KEY_RIGHT)
	await _tap(KEY_RIGHT)
	await _tap(KEY_DELETE)
	if not _said_on(shelf.question).contains("\n3\n"):
		return "asked: " + _said_on(shelf.question)
	var map: String = _dir.get_current_dir().path_join("dropped.json")
	FileAccess.open(map, FileAccess.WRITE).store_string(_map("海", "", {}))
	root.files_dropped.emit(PackedStringArray([map]))
	await _judged()
	if not _window().visible or shelf.visible:
		return "a map let go over the shelf is not shown"
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ESCAPE)
	await _tap(KEY_UP)
	await _shelf()
	if not shelf.visible or shelf.at != 0:
		return "the shelf is not there again"
	if shelf.question.visible:
		await _hit(shelf.question.find_child("Yes", true, false))
		return "the question about slot 3 outlived its shelf, and answered it left %s" % [JourneySlots.taken().map(func(slot: JourneySlots.Slot) -> int: return slot.number)]
	await _tap(KEY_RIGHT)
	await _tap(KEY_DELETE)
	var usual := root.size
	root.size = Vector2i(560, 700)
	for i in 3:
		await process_frame
	var asked: bool = shelf.question.visible and _said_on(shelf.question).contains("\n2\n")
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	root.size = usual
	await process_frame
	var left: Array = JourneySlots.taken().map(func(slot: JourneySlots.Slot) -> int: return slot.number)
	left.sort()
	return "" if asked and left == [1, 3] else "in a smaller window it asks of the second: %s, and left are %s" % [asked, left]


## The shelf shows one journey, and another window records another there, or lets it go: nothing
## opens, and the shelf tells and shows what there is now.
func _only_what_is_shown_goes_on() -> String:
	await _open()
	for number: int in [1, 2]:
		_write(number, _good[0], number * 10)
		_card(number, "usual", "", "above", _picture(BLUE))
	current_scene._open()
	await _shelf()
	var title := current_scene
	var shelf: Control = title.slots
	_write(1, _good[1])
	_card(1, "on_map", "湖のほとり", "below", _picture(RED))
	await _tap(KEY_ENTER)
	if await _changed(title, 200):
		return "shown was a journey without a map, and it went on with 「%s」" % current_scene.get_node("JourneySave").title
	if not shelf.visible or title._wait.visible or not shelf._told.text.contains("開いていません") or _words(1)[1] != "湖のほとり":
		return "then slot 1 shows %s and is said: %s" % [_words(1), shelf._told.text]
	_lose(1)
	await _tap(KEY_ENTER)
	if await _changed(title, 200) or shelf._told.text != "スロット 1 の記録は、もうありません" or _words(1) != ["1　空き"] or shelf.at != 1:
		return "of one that is gone is said: %s, and place %d is chosen" % [shelf._told.text, shelf.at + 1]
	_lose(2)
	await _tap(KEY_ENTER)
	if await _changed(title, 200) or shelf.visible or not title._column.visible or title._told.text != "スロット 2 の記録は、もうありません":
		return "of the last one that is gone is said: " + title._told.text
	# What the shelf shows after telling goes on.
	await _open()
	_write(1, _good[0], 10)
	current_scene._open()
	await _shelf()
	_write(1, _good[1])
	_card(1, "on_map", "湖のほとり", "below", _picture(RED))
	await _tap(KEY_ENTER)
	for i in 10:
		await process_frame
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) and current_scene.get_node("JourneySave").title == "湖のほとり" else "what is shown now does not go on"


## The second F9 opens the record the first one asked about. When another window wrote there
## since, also while the picture is waited for, it is asked again and nothing is given up.
func _f9_reads_what_it_asked_about() -> String:
	var failure := await _begin()
	if failure != "":
		return failure
	var here := current_scene
	var journey := here.get_node("JourneySave")
	journey.picture = func(_view: Node3D) -> Image: return _picture(BLUE)
	await _tap(KEY_F5)
	await _tap(KEY_F9)
	if not journey.notice.text.contains("記録に戻ります"):
		return "F9 said: " + journey.notice.text
	# A map let go over the journey puts a line of its own there, and the question is gone.
	root.files_dropped.emit(PackedStringArray())
	if journey.notice.text.contains("記録に戻ります"):
		return "a dropped map is not answered"
	await _tap(KEY_F9)
	if await _changed_within(here, journey, 40) or not journey.notice.text.contains("記録に戻ります"):
		return "F9 answered a question that was no longer shown"
	_write(1, _good[1])
	await _tap(KEY_F9)
	if await _changed_within(here, journey, 40):
		return "F9 asked about its own record and opened another window's"
	if not journey.notice.text.contains("別の画面で書き換えられています"):
		return "of the other's record F9 said: " + journey.notice.text
	_lose(1)
	await _tap(KEY_F9)
	if await _changed_within(here, journey, 40) or journey.notice.text != "旅の記録がありません":
		return "of a record that is gone F9 said: " + journey.notice.text
	journey.picture = func(_view: Node3D) -> Image:
		for i in 60:
			await process_frame
		return _picture(BLUE)
	await _tap(KEY_F5)
	await _tap(KEY_F9)
	await _tap(KEY_F9)
	_write(1, _good[1])
	if await _changed_within(here, journey, 120):
		return "on the way back it opened another window's record"
	if not journey.notice.text.contains("別の画面で書き換えられています"):
		return "on the way back F9 said: " + journey.notice.text
	# The progress is still there, and goes to a slot of its own.
	await _tap(KEY_F5)
	if _bytes(1) != _good[1] or _bytes(2).is_empty():
		return "after that F5 said: " + journey.notice.text
	return ""


## Before leaving is told what became of the journey's record, and when that changes while the
## question stands, it is told again before anything is given up.
func _leaving_tells_of_the_record() -> String:
	var failure := await _begin()
	if failure != "":
		return failure
	await _tap(KEY_F5)
	_write(1, _good[1])
	await _ask()
	var said := _said_on(_desk().leaving)
	if said.contains("まだ記録していません") or not said.contains("この旅の記録は、別の画面で書き換えられました。記録せずに戻ると"):
		return "of a record written over is said: " + said
	await _hit(_desk().leaving.find_child("Save", true, false))
	if not await _until(TITLE_SCENE) or _bytes(1) != _good[1] or _bytes(2).is_empty():
		return "recorded and left, and the slots are %s" % [JourneySlots.taken().size()]
	failure = await _begin()
	if failure != "":
		return failure
	await _tap(KEY_F5)
	_lose(1)
	await _ask()
	said = _said_on(_desk().leaving)
	if said.contains("まだ記録していません") or not said.contains("この旅の記録は、なくなっています"):
		return "of a record that is gone is said: " + said
	await _tap(KEY_ESCAPE)
	await _tap(KEY_F5)
	await _hit(_desk().menu.find_child("Title", true, false))
	if not _said_on(_desk().leaving).contains("に記録しました"):
		return "recorded again, and is said: " + _said_on(_desk().leaving)
	_write(1, _good[1])
	var here := current_scene
	await _hit(_desk().leaving.find_child("Go", true, false))
	if await _changed(here, 300):
		return "the progress was given up for a record that was no longer there"
	if not _desk().leaving.visible or not _said_on(_desk().leaving).contains("別の画面で書き換えられました"):
		return "then is said: " + _said_on(_desk().leaving)
	await _hit(_desk().leaving.find_child("Go", true, false))
	return "" if await _until(TITLE_SCENE) and _bytes(1) == _good[1] else "the title did not come"


## Two windows of the game on one journey, and two that each began one: the second to record
## never writes over the first, and its card goes with it.
func _another_window_is_not_written_over() -> String:
	await _open()
	_write(1, _good[0], 5)
	current_scene._open()
	var failure := await _on()
	if failure != "":
		return failure
	var journey := current_scene.get_node("JourneySave")
	journey.picture = func(_view: Node3D) -> Image: return _picture(BLUE)
	_write(1, _good[1])
	_card(1, "on_map", "湖のほとり", "below", _picture(RED))
	if journey.is_own():
		return "the other window's record is taken for its own"
	await _tap(KEY_F9)
	if not journey.notice.text.contains("別の画面で書き換えられています"):
		return "F9 would open it without a word: " + journey.notice.text
	await _tap(KEY_F5)
	if _bytes(1) != _good[1] or journey.path != JourneySlots.path_of(2) or _bytes(2).is_empty():
		return "recorded as " + journey.path.get_file()
	if not journey.notice.text.contains("スロット 1 には別の記録があるので、スロット 2 に"):
		return "said: " + journey.notice.text
	var slots: Dictionary = {}
	for slot in JourneySlots.taken():
		slots[slot.number] = _seen(slot)
	if slots != {1: ["on_map", "湖のほとり", "below", "red"], 2: ["", "", "above", "blue"]}:
		return "the cards show %s" % [slots]
	# From now on that is its place, and what it wrote there itself it writes over.
	await _tap(KEY_F5)
	if journey.path != JourneySlots.path_of(2) or FileAccess.file_exists(JourneySlots.path_of(3)):
		return "it went on to " + journey.path.get_file()
	failure = await _leave_with("Go")
	if failure != "":
		return failure
	# Begun, and before its first record another window took the place that was free.
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	_write(3, _good[0])
	await _tap(KEY_F5)
	if _bytes(3) != _good[0] or current_scene.get_node("JourneySave").path != JourneySlots.path_of(4):
		return "a new one is recorded as " + current_scene.get_node("JourneySave").path.get_file()
	return ""


## The record is whole while its picture is still to come, and an earlier picture that comes late
## is not put to a later record.
func _the_record_comes_before_its_picture() -> String:
	await _open()
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	current_scene.set_process(false)
	var journey := current_scene.get_node("JourneySave")
	var frames := [6, 2]
	var colours := [RED, BLUE]
	journey.picture = func(_view: Node3D) -> Image:
		var late: int = frames.pop_front()
		var colour: Color = colours.pop_front()
		for i in late:
			await process_frame
		return _picture(colour)
	journey.save()
	var first: Array = JourneySlots.taken()
	if first.size() != 1 or WorldPort.resume_journey(JourneySlots.path_of(1)).has("error"):
		return "the record waits for its picture"
	if _seen(first[0]) != ["usual", "", "above", null]:
		return "before its picture the card shows %s" % [_seen(first[0])]
	current_scene.port.advance(1.0)
	journey.save()
	for i in 10:
		await process_frame
	var seen := _seen(JourneySlots.taken()[0])
	return "" if seen == ["usual", "", "above", "blue"] else "after both the card shows %s" % [seen]


func _leaving_waits_for_the_picture() -> String:
	for way: String in ["title", "load"]:
		await _open()
		await _tap(KEY_ENTER)
		await _tap(KEY_ENTER)
		if not await _until(Driver.SCENE):
			return "no journey began"
		var journey := current_scene.get_node("JourneySave")
		journey.picture = func(_view: Node3D) -> Image:
			# Longer than the sounds take to end.
			var until := Time.get_ticks_msec() + Sounds.RELEASE_TIMEOUT_MS + 100
			while Time.get_ticks_msec() < until:
				OS.delay_msec(10)
				await process_frame
			return _picture(RED)
		if way == "title":
			var failure := await _leave_with("Save")
			if failure != "":
				return failure
		else:
			var before := current_scene
			await _tap(KEY_F5)
			await _tap(KEY_F9)
			await _tap(KEY_F9)
			if not await _changed(before):
				return "F9 did not load"
			if current_scene.get_node("JourneySave").kind != "usual":
				return "loaded, and it is no longer of the usual world"
		var seen := _seen(JourneySlots.taken()[0])
		if seen != ["usual", "", "above", "red"]:
			return "gone by %s, and the card shows %s" % [way, seen]
	return ""


## Once F9 is confirmed the progress is given up: nothing more is written over the record it goes
## back to, nothing is asked, it goes back once, and the journey then runs. By every way there is
## from the menu and beside it.
func _on_the_way_back_nothing_is_recorded() -> String:
	for way: String in ["keys", "title", "menu"]:
		var failure := await _begin()
		if failure != "":
			return failure
		var before := current_scene
		var journey := before.get_node("JourneySave")
		journey.picture = func(_view: Node3D) -> Image:
			for i in 60:
				await process_frame
			return _picture(RED)
		await _tap(KEY_F5)
		var record := _bytes(1)
		var begun := []
		var count := func(node: Node) -> void:
			if node.scene_file_path == Driver.SCENE:
				begun.append(node)
		node_added.connect(count)
		var desk := _desk()
		if way != "menu":
			await _tap(KEY_ESCAPE)
		await _tap(KEY_F9)
		await _tap(KEY_F9)
		match way:
			"keys":
				for code: Key in [KEY_F5, KEY_F9, KEY_F9]:
					await _tap(code)
				await _hit(desk._save)
			"title":
				await _hit(desk.menu.find_child("Title", true, false))
				if desk.leaving.visible:
					await _hit(desk.leaving.find_child("Save", true, false))
					return "on the way back it asks about leaving, and recorded: %s" % [_bytes(1) != record]
				await _tap(KEY_DOWN)
				await _tap(KEY_ENTER)
			"menu":
				await _tap(KEY_ESCAPE)
		var back := await _changed(before)
		for i in 60:
			await process_frame
		node_added.disconnect(count)
		if _bytes(1) != record or JourneySlots.taken().size() != 1:
			return "on the way back, by %s, the given up progress was recorded" % way
		if not back:
			return "by %s it does not go back" % way
		if begun.size() != 1 or not current_scene.get_node("JourneySave").is_own():
			return "by %s it went back %d times" % [way, begun.size()]
		if paused:
			return "by %s the journey it went back to stands still" % way
	return ""


## Inside the window's own view in both directions, whatever its shape.
func _the_picture_shows_no_more_than_the_view() -> String:
	var shape := Vector2(SlotPicture.SIZE).aspect()
	for aspect: float in [0.4, 0.8, 1.2, 1.66, 3.0]:
		var half := tan(deg_to_rad(SlotPicture.narrowed(26.0, aspect)) / 2.0)
		var whole := tan(deg_to_rad(26.0) / 2.0)
		if half > whole * 1.0001 or half * shape > whole * aspect * 1.0001 or half < whole * 0.2:
			return "in a view %f wide it shows %f of %f" % [aspect, half, whole]
	return ""


func _it_folds_with_the_window() -> String:
	await _open()
	for number in range(1, 6):
		_write(number, _good[0], number)
	current_scene._open()
	await _shelf()
	await _tap(KEY_RIGHT)
	var usual := root.size
	for window: Vector2i in [Vector2i(520, 550), Vector2i(560, 700), Vector2i(1000, 700), Vector2i(1920, 1080), usual]:
		root.size = window
		for i in 3:
			await process_frame
		var shelf: Control = current_scene.slots
		var room := root.get_visible_rect()
		for part: Control in [shelf._shelf, shelf.find_child("lantern", true, false), shelf._go, shelf._clear, shelf._told]:
			if not room.encloses(part.get_global_rect()):
				return "in %s it is at %s in %s" % [window, part.get_global_rect(), room]
		if shelf.at != 1 or not shelf._scroll.get_global_rect().encloses(shelf._niches[1].get_global_rect().grow(-1.0)):
			return "in %s the chosen one is out of sight" % window
	return ""
