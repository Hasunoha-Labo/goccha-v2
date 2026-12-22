extends SceneTree
## #211, #120: records earlier builds wrote with their own F5 (seed 7, a radius of 64 m): main at
## e1403ef8, whose items were TSV, and main at d76b67e1, the last with one kind of enemy, saved
## in the middle of a beetle's windup. F9 says each is of an earlier build and leaves the scene
## alone, and F5 leaves it where it is and records the journey in a slot of its own.

const Driver := preload("res://explore/tests/driver.gd")
const WorldPort := preload("res://explore/world_port.gd")
## Each build, and words only its header holds.
const RECORDS := {"e1403ef8": "catalog\t4\t5\n", "d76b67e1": "\"horn\""}
const FORMAT := 11


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	for build: String in RECORDS:
		var dir := DirAccess.create_temp("previous")
		var scene: Node = load(Driver.SCENE).instantiate()
		var slot := scene.get_node("JourneySave")
		slot.path = dir.get_current_dir().path_join("旅.goccha")
		var failure := _protected(scene, slot, build)
		await scene.close()
		scene.free()
		if failure != "":
			push_error("%s: %s" % [build, failure])
			quit(1)
			return
	print("records of earlier builds: %d" % RECORDS.size())
	print("GOCCHA_TEST_OK")
	quit()


func _protected(scene: Node, slot: Node, build: String) -> String:
	var record := FileAccess.get_file_as_bytes("res://explore/tests/saves/main_%s.goccha" % build)
	var file := FileAccess.open(slot.path, FileAccess.WRITE)
	if record.is_empty() or not file.store_buffer(record):
		return "could not copy the record"
	file.close()
	# Written by that build: the words are in no later header.
	if record.decode_u16(6) != FORMAT or not _holds(record, RECORDS[build]):
		return "the record is not of that build"
	root.add_child(scene)
	current_scene = scene
	scene.set_process(false)
	var drive := Driver.new(self, null, null, scene)
	for i in 5:
		drive.frame()
	var before: Dictionary = scene.port.snapshot
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	if current_scene != scene or scene.port.snapshot != before:
		return "F9 disturbed the scene"
	if not slot.notice.text.contains("前の版のゲームの記録なので読み込めません（記録は形式 %d、" % FORMAT):
		return "F9 said: " + slot.notice.text
	var kept: String = slot.path
	if FileAccess.get_file_as_bytes(kept) != record:
		return "F9 changed the record"
	drive.tap(KEY_F5)
	if FileAccess.get_file_as_bytes(kept) != record:
		return "F5 wrote over the record"
	if slot.path == kept or not slot.notice.text.contains("保存しました"):
		return "F5 said: " + slot.notice.text
	if WorldPort.resume_journey(slot.path).has("error"):
		return "the new record does not load"
	return ""


func _holds(record: PackedByteArray, text: String) -> bool:
	return record.hex_encode().contains(text.to_ascii_buffer().hex_encode())
