extends SceneTree
## The stage the title, its shelf and the maps are tested and pictured on: the title in a scene of
## its own with slots and folders of its own. Never look into the player's folders, nor write there,
## nor fill the computer's Trash.

const Driver := preload("res://explore/tests/driver.gd")
const TITLE := preload("res://title/title.tscn")
const Title := preload("res://title/title.gd")
const WorldPort := preload("res://explore/world_port.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
## This build's land: its mark, its start and its places.
const LAND := "res://../crates/map/land.json"

var _dir := DirAccess.create_temp("maps")
var _folders := 0
var _land: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string(ProjectSettings.globalize_path(LAND)))


func _leave() -> void:
	if current_scene != null:
		if current_scene.has_method("close"):
			await current_scene.close()
		current_scene.free()
	paused = false


## The title, with new folders and no records but these: {slot's number: how old [min]}, none of
## which could be read.
func _open(old := {}) -> void:
	await _leave()
	_folders += 1
	JourneySlots.folder = _dir.get_current_dir().path_join("journeys%d" % _folders)
	JourneySlots.discard = _throw_away
	DirAccess.make_dir_absolute(JourneySlots.folder)
	for number: int in old:
		_write(number, "a record".to_utf8_buffer(), old[number])
	Title.pick = func() -> int: return WorldPort.SEED
	var title: Control = TITLE.instantiate()
	title.window.library.downloads = _dir.get_current_dir().path_join("downloads%d" % _folders)
	title.window.library.keep = _dir.get_current_dir().path_join("keep%d" % _folders)
	title.window.library.discard = _throw_away
	DirAccess.make_dir_recursive_absolute(title.window.library.downloads)
	root.add_child(title)
	current_scene = title
	await process_frame


func _trash() -> String:
	return _dir.get_current_dir().path_join("trash%d" % _folders)


func _throw_away(path: String) -> Error:
	DirAccess.make_dir_absolute(_trash())
	return DirAccess.rename_absolute(path, _trash().path_join(path.get_file()))


## Puts a record into a slot, as old as it says [min].
func _write(number: int, bytes: PackedByteArray, minutes := 0) -> void:
	var file := FileAccess.open(JourneySlots.path_of(number), FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	if minutes > 0:
		_age(JourneySlots.path_of(number), minutes)


func _bytes(number: int) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(JourneySlots.path_of(number))


## What another window of the game does to a slot when its player lets the record go.
func _lose(number: int) -> void:
	DirAccess.remove_absolute(JourneySlots.path_of(number))


func _desk() -> CanvasLayer:
	return current_scene.get_node("PauseDesk")


## From the journey to the question before leaving it.
func _ask() -> void:
	await _tap(KEY_ESCAPE)
	await _hit(_desk().menu.find_child("Title", true, false))


## Leaves with the answer called `id`: "" or that the title did not come.
func _leave_with(id: String) -> String:
	await _ask()
	await _hit(_desk().leaving.find_child(id, true, false))
	return "" if await _until(TITLE.resource_path) and not paused else "the title did not come"


static func _said_on(part: Control) -> String:
	return "\n".join(part.find_children("*", "Label", true, false).map(func(label: Label) -> String: return label.text))


func _window() -> Control:
	return current_scene.window


func _tap(code: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)
	await process_frame


func _hit(what: Control) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = what.get_global_rect().get_center()
		event.global_position = event.position
		event.pressed = pressed
		root.push_input(event, true)
	await process_frame


## The pointer stirs where it lies on `what`.
func _stir(what: Control) -> void:
	var event := InputEventMouseMotion.new()
	event.position = what.get_global_rect().get_center()
	event.global_position = event.position
	event.relative = Vector2.ONE
	root.push_input(event, true)
	await process_frame


func _age(path: String, minutes: int) -> void:
	# Both the Mac's touch and Linux's know this form.
	var at := Time.get_datetime_dict_from_unix_time(int(Time.get_unix_time_from_system()) - minutes * 60)
	OS.set_environment("TZ", "UTC")
	OS.execute("touch", ["-t", "%04d%02d%02d%02d%02d.%02d" % [at.year, at.month, at.day, at.hour, at.minute, at.second], path])
	OS.unset_environment("TZ")


func _put(name: String, text: String, minutes_ago: int) -> String:
	var path: String = _window().library.downloads.path_join(name)
	FileAccess.open(path, FileAccess.WRITE).store_string(text)
	_age(path, minutes_ago)
	return path


func _maps() -> void:
	if current_scene.find_child("Maps", true, false) == null:
		await _hit(current_scene.find_child("New", true, false))
	await _hit(current_scene.find_child("Maps", true, false))
	await _judged()


func _judged() -> void:
	var window: Control = _window()
	var until := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < until:
		await process_frame
		if GocchaEditedMap.ready() and window.entries.all(func(entry: RefCounted) -> bool: return not entry.verdict.is_empty()):
			break
		OS.delay_msec(1)
	for i in 3:
		await process_frame


func _until(scene: String) -> bool:
	var until := Time.get_ticks_msec() + 20_000
	while Time.get_ticks_msec() < until:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == scene:
			for j in 4:
				await process_frame
			return true
		OS.delay_msec(1)
	return false


func _map(title: String, author: String, drawn: Dictionary, seed_ := 7) -> String:
	return JSON.stringify({"format": "goccha.map", "version": 1, "title": title, "author": author,
			"land": {"seed": seed_, "fingerprint": _land.fingerprint}, "heights": drawn.get("heights", []),
			"ground": drawn.get("ground", []), "standing": drawn.get("standing", []), "buildings": []})


## A map on whose land the traveller could not leave the start.
func _moat() -> Dictionary:
	var ground := []
	var start := Vector2i(_land.start[0], _land.start[1])
	for x: int in range(-1, 2):
		for y: int in range(-2, 3):
			# The start and the good before it stay dry.
			if x != 0 or not y in [-1, 0]:
				ground.append([start.x + x, start.y + y, "water"])
	return {"ground": ground}
