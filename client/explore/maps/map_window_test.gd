extends "res://explore/tests/map_stage.gd"
## The maps a player can choose from: which files are spoken of, in which order and by what name,
## what is kept and what goes, and that a refused one cannot be set out on.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Library := preload("res://explore/maps/map_library.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await CaseRunner.run(self, [_only_maps_are_listed, _a_shut_folder_is_no_empty_one, _the_copy_outlives_the_file,
			_only_the_copy_goes, _the_copy_asked_about_goes, _what_was_said_of_the_copy_holds, _only_the_map_shown_is_set_out_on, _a_copy_that_stays_is_told, _dropped_files_answer, _odd_drops_break_nothing,
			_refused_maps_stay, _names_break_nothing], _leave, func(ran: int) -> String: return "maps chosen: %d cases" % ran)


func _pond(cells: int) -> Dictionary:
	return {"ground": range(cells).map(func(i: int) -> Array: return [740 - i, 740, "road"])}


func _titles() -> Array:
	return _window().entries.map(func(entry: Library.Entry) -> String: return entry.title)


## Every word on the screen.
func _said() -> String:
	return "\n".join(current_scene.find_children("*", "Label", true, false) \
			.filter(func(label: Label) -> bool: return label.is_visible_in_tree()) \
			.map(func(label: Label) -> String: return label.text))


func _only_maps_are_listed() -> String:
	await _open()
	for i in 400:
		_file("note%d.json" % i, '{"name":"private %d"}' % i)
	_put("secret-diary.json", "private words", 0)
	_put("secret-photo.png", _map("絵", "", {}), 0)
	_put("old.json", _map("古い", "", _pond(3)), 900)
	_put("new.JSON", _map("新しい", "", _pond(4)), 5)
	_put("secret-broken.json", _map("壊れた", "", _pond(5)).left(200), 60)
	await _maps()
	if _titles() != ["新しい", "", "古い"]:
		return "listed %s" % [_titles()]
	for i in 3:
		var said := _said()
		if said.contains("secret") or said.contains("private") or said.contains("note"):
			return "a file is named: " + said
		await _tap(KEY_DOWN)
	return "" if _said().contains("読めない地図") else "a damaged map is called: " + _said()


func _file(name: String, text: String) -> void:
	FileAccess.open(_window().library.downloads.path_join(name), FileAccess.WRITE).store_string(text)


func _a_shut_folder_is_no_empty_one() -> String:
	await _open()
	await _maps()
	if not _said().contains("地図は、まだありません"):
		return "an empty folder reads: " + _said()
	await _tap(KEY_ESCAPE)
	_put("kept.json", _map("控え", "", _pond(3)), 5)
	var library: Library = _window().library
	library.hold(library.read()[0])
	OS.execute("chmod", ["311", library.downloads])
	# The superuser reads every folder, so this says nothing there.
	var open_to_all := DirAccess.open(library.downloads).list_dir_begin() == OK
	await _maps()
	var with_copy := _said()
	DirAccess.remove_absolute(library.keep.path_join(DirAccess.get_files_at(library.keep)[0]))
	await _tap(KEY_ESCAPE)
	await _maps()
	var without := _said()
	OS.execute("chmod", ["755", library.downloads])
	if open_to_all:
		return ""
	if not with_copy.contains("控えだけが並んでいます") or not with_copy.contains("控え\n"):
		return "a shut folder with a copy reads: " + with_copy
	return "" if without.contains("ダウンロードの中を見られません") else "a shut folder reads: " + without


func _the_copy_outlives_the_file() -> String:
	await _open()
	_put("new.json", _map("新しい", "", _pond(3)), 5)
	var path := _put("old.json", _map("古い", "", _pond(4)), 3000)
	var library: Library = _window().library
	var old: Library.Entry = library.read()[1]
	var written := old.written
	if not library.hold(old) or not library.hold(library.read()[1]):
		return "no copy was made"
	DirAccess.remove_absolute(path)
	var left := library.read()
	if left.size() != 2 or left[1].title != "古い" or not left[1].kept or left[1].written != written:
		return "the copy is not where its map was: %s" % [left.map(func(e: Library.Entry) -> Array: return [e.title, e.kept, e.written])]
	return "" if DirAccess.get_files_at(library.keep).size() == 1 else "one map was kept twice"


func _only_the_copy_goes() -> String:
	await _open()
	var path := _put("a.json", _map("山", "", _pond(3)), 5)
	var bytes := FileAccess.get_file_as_bytes(path)
	var library: Library = _window().library
	await _maps()
	await _tap(KEY_DELETE)
	if _window().question.visible:
		return "a map without a copy is asked about"
	library.hold(_window().entries[0])
	await _tap(KEY_ESCAPE)
	await _maps()
	await _tap(KEY_DELETE)
	if not _window().question.visible or not _said().contains("一覧には残ります"):
		return "asked: " + _said()
	# Enter alone and Esc keep it.
	await _tap(KEY_ENTER)
	await _tap(KEY_DELETE)
	await _tap(KEY_ESCAPE)
	if DirAccess.get_files_at(library.keep).size() != 1 or not _window().visible:
		return "Enter or Esc took the copy"
	await _hit(_window().find_child("LetGo", true, false))
	await _hit(_window().question.find_child("Yes", true, false))
	if DirAccess.get_files_at(library.keep).size() != 0 or DirAccess.get_files_at(_trash()).size() != 1:
		return "the copy is not in the Trash"
	if FileAccess.get_file_as_bytes(path) != bytes or _titles() != ["山"] or _window().entries[0].kept:
		return "the player's own map did not stay: %s" % [_titles()]
	library.hold(_window().entries[0])
	DirAccess.remove_absolute(path)
	await _tap(KEY_ESCAPE)
	await _maps()
	await _tap(KEY_DELETE)
	if not _said().contains("一覧から消えます"):
		return "of the last copy is said: " + _said()
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	return "" if _titles() == [] and _said().contains("地図は、まだありません") else "after the last copy: " + _said()


## Another map let go over the window while the question is open does not take its place.
func _the_copy_asked_about_goes() -> String:
	await _open()
	_put("a.json", _map("山", "", _pond(3)), 5)
	var library: Library = _window().library
	library.hold(library.read()[0])
	await _maps()
	await _tap(KEY_DELETE)
	var other: String = _dir.get_current_dir().path_join("other.json")
	FileAccess.open(other, FileAccess.WRITE).store_string(_map("海", "", _pond(8)))
	root.files_dropped.emit(PackedStringArray([other]))
	await _judged()
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	var kept: Array = _window().entries.filter(func(entry: Library.Entry) -> bool: return entry.kept)
	return "" if kept.size() == 1 and kept[0].title == "海" and DirAccess.get_files_at(_trash()).size() == 1 \
			else "kept are %s" % [kept.map(func(entry: Library.Entry) -> String: return entry.title)]


## While the question stands, the player's own file goes, and it is asked again before the last one
## goes too; or another window lets the copy go, and that is told.
func _what_was_said_of_the_copy_holds() -> String:
	await _open()
	var path := _put("a.json", _map("山", "", _pond(3)), 5)
	var library: Library = _window().library
	library.hold(library.read()[0])
	await _maps()
	await _tap(KEY_DELETE)
	if not _said().contains("一覧には残ります"):
		return "asked: " + _said()
	DirAccess.remove_absolute(path)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if DirAccess.get_files_at(library.keep).size() != 1:
		return "the last copy went, and it was said to stay in the list"
	if not _window().question.visible or not _said().contains("一覧から消えます"):
		return "then is asked: " + _said()
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	if DirAccess.get_files_at(library.keep).size() != 0 or DirAccess.get_files_at(_trash()).size() != 1 or _titles() != []:
		return "asked again, and the copy did not go"
	await _tap(KEY_ESCAPE)
	_put("a.json", _map("山", "", _pond(3)), 5)
	library.hold(library.read()[0])
	await _maps()
	await _tap(KEY_DELETE)
	DirAccess.remove_absolute(_window().entries[0].path)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	return "" if _said().contains("この地図の控えは、もうありません") and _titles() == ["山"] and not _window().question.visible else "of a copy that is gone is said: " + _said()


## The file was written over, or the copy let go in another window, after the window showed it: no
## journey begins, nothing is kept, and it is told. What is shown then begins.
func _only_the_map_shown_is_set_out_on() -> String:
	await _open()
	var path := _put("a.json", _map("山", "", _pond(3)), 5)
	var title := current_scene
	var library: Library = _window().library
	await _maps()
	FileAccess.open(path, FileAccess.WRITE).store_string(_map("海", "", _pond(8)))
	for kept: bool in [false, true]:
		if kept:
			await _maps()
			if _titles() != ["海"]:
				return "after the file changed are listed %s" % [_titles()]
			library.hold(_window().entries[0])
			DirAccess.remove_absolute(_window().entries[0].path)
		await _tap(KEY_ENTER)
		for i in 20:
			await process_frame
			if current_scene != title:
				return "shown was 「%s」, and a journey began on another" % ("海" if kept else "山")
		if _window().visible or not title._told.text.contains("選んだあとに変わったか、なくなりました"):
			return "said: " + title._told.text
		if DirAccess.dir_exists_absolute(library.keep) and not DirAccess.get_files_at(library.keep).is_empty():
			return "a copy was made of what was not shown"
	await _maps()
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) and current_scene.get_node("JourneySave").title == "海" else "the map shown now does not begin"


func _a_copy_that_stays_is_told() -> String:
	await _open()
	_put("a.json", _map("山", "", _pond(3)), 5)
	var library: Library = _window().library
	library.discard = func(_path: String) -> Error: return FAILED
	library.hold(library.read()[0])
	await _maps()
	await _tap(KEY_DELETE)
	await _tap(KEY_UP)
	await _tap(KEY_ENTER)
	return "" if _said().contains("移せませんでした") and _window().entries[0].kept else "said: " + _said()


func _dropped_files_answer() -> String:
	await _open()
	_put("listed.json", _map("前から", "", _pond(3)), 5)
	var outside: String = _dir.get_current_dir()
	var good := outside.path_join("好き.json")
	var bad := outside.path_join("secret-list.txt")
	FileAccess.open(good, FileAccess.WRITE).store_string(_map("落とした", "", _pond(6)))
	FileAccess.open(bad, FileAccess.WRITE).store_string("private words")
	root.files_dropped.emit(PackedStringArray([good]))
	await _judged()
	if not _window().visible or _titles() != ["落とした", "前から"] or _window().at != 0 or not _window().entries[0].kept:
		return "after the drop: %s" % [_titles()]
	DirAccess.remove_absolute(good)
	root.files_dropped.emit(PackedStringArray([bad]))
	await _judged()
	var said := _said()
	if _window().entries.size() != 3 or not said.contains("壊れているか、スタジオの地図ではありません") or said.contains("secret") or said.contains("private"):
		return "of another file is said: " + said
	await _tap(KEY_ENTER)
	if current_scene._wait.visible or DirAccess.get_files_at(_window().library.keep).size() != 1:
		return "a file that is no map was taken"
	return ""


## A folder, a file that is gone, one far too large, nothing, and the same map twice at once.
func _odd_drops_break_nothing() -> String:
	await _open()
	var outside: String = _dir.get_current_dir()
	var large := outside.path_join("large.json")
	FileAccess.open(large, FileAccess.WRITE).store_string(_map("大きい", "", {}) + " ".repeat(GocchaEditedMap.MAX_BYTES))
	var good := outside.path_join("twice.json")
	FileAccess.open(good, FileAccess.WRITE).store_string(_map("二回", "", _pond(7)))
	root.files_dropped.emit(PackedStringArray())
	root.files_dropped.emit(PackedStringArray([outside, outside.path_join("gone.json"), large, good, good]))
	await _judged()
	var errors: Array = _window().entries.map(func(entry: Library.Entry) -> String: return entry.verdict.get("error", ""))
	if errors.size() != 4 or errors[0] != "" or not errors[1].contains("大きすぎ") or not errors[2].contains("開けません") or not errors[3].contains("開けません"):
		return "the drops answer %s" % [errors]
	return "" if DirAccess.get_files_at(_window().library.keep).size() == 1 else "the same map was kept twice"


func _refused_maps_stay() -> String:
	await _open()
	_put("moat.json", _map("庭", "", _moat()), 1)
	_put("other.json", _map("去年", "", _pond(3), 8), 2)
	await _maps()
	var crypt: Array = _land.sites.filter(func(site: Dictionary) -> bool: return site.kind == "crypt")[0].at
	for reason: String in ["歩いて行けません（東へ %d、南へ %d）" % crypt, "違う土地"]:
		if not _said().contains(reason):
			return "expected %s in: %s" % [reason, _said()]
		await _tap(KEY_ENTER)
		await _hit(_window().find_child("Go", true, false))
		if current_scene._wait.visible:
			return "a refused map was set out on"
		await _tap(KEY_DOWN)
	return ""


## Titles as long as a file may give, alike, and with what looks like markup, all in one size.
func _names_break_nothing() -> String:
	await _open()
	await _maps()
	var size: Vector2 = _window()._book.size
	await _tap(KEY_ESCAPE)
	for i in 40:
		_file("m%d.json" % i, _map(["W".repeat(60), "同じ", "[b]太い[/b] %s {0}"][i % 3], "あ".repeat(60), _pond(i + 1)))
	await _maps()
	if _window().entries.size() != 40:
		return "%d of 40 are listed" % _window().entries.size()
	for i in 45:
		if _window()._book.size != size or not root.get_visible_rect().encloses(_window()._book.get_global_rect()):
			return "map %d makes the window %s, not %s" % [i, _window()._book.size, size]
		await _tap(KEY_DOWN)
	await process_frame
	return "" if _window().at == 39 and _window()._scroll.get_global_rect().encloses(_window()._rows[39].get_global_rect()) else "the last map is out of sight"
