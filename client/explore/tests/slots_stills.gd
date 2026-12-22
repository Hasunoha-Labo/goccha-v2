extends "title_stills.gd"
## Stills of the slots with journeys laid in by hand: only the pictures in them are real, taken in
## the game as a record would take them. Through tools/offscreen/run.sh.

const PastCreature := preload("res://explore/tests/past_creature.gd")
const SlotsWindow := preload("res://title/slots_window.gd")
const SlotPicture := preload("res://explore/slot_picture.gd")
const MINUTE := 60
const HOUR := 60 * MINUTE
const DAY := 24 * HOUR

var _seen := {}
var _slots: Control


func _run() -> void:
	_lake = _drawn()
	var failure := await _look_around()
	if failure != "":
		_fail(failure)
		return
	await _shown()
	await _leave()
	print("GOCCHA_SLOTS_STILLS_OK")
	quit()


# --- real pictures -------------------------------------------------------------


func _set_foot(world: Object) -> Driver:
	await _leave()
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.world = world
	view.get_node("JourneySave").path = _dir.get_current_dir().path_join("walk")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	return Driver.new(self, null, null, view)


func _keep(called: String) -> void:
	for i in 3:
		current_scene.tick(1.0 / 30.0)
		await process_frame
	var spent := Time.get_ticks_usec()
	var image: Image = await SlotPicture.take(current_scene)
	print("PICTURE %s %s in %.1f ms, %d bytes as WebP" % [called, image.get_size(),
			(Time.get_ticks_usec() - spent) / 1000.0, image.save_webp_to_buffer(true, 0.8).size()])
	image.save_png("/out/picture_%s.png" % called)
	root.get_texture().get_image().save_png("/out/view_%s.png" % called)
	_seen[called] = ImageTexture.create_from_image(image)


func _look_around() -> String:
	var drive := await _set_foot(null)
	await _keep("town")
	var port: RefCounted = drive.view.port
	var road := Vector2(drive.here().x, port.landmark_point().z + 4.0)
	var failure := PastCreature.walk(drive, road)
	if failure != "":
		return failure
	await _keep("gate")
	var gate := Vector2.INF
	for e: Dictionary in port.snapshot.entities:
		if e.visible and e.kind == "dungeon_entrance":
			gate = Vector2(e.position) / GocchaExplore.UNITS_PER_TILE
	failure = drive.walk_to(gate + Vector2.UP * Driver.ARRIVE / 2, func() -> String: return "")
	if failure != "":
		return failure
	drive.view._take_stairs()
	if port.stairs.return_at == null:
		return "did not go down"
	for i in 40:
		drive.frame()
	await _keep("below")
	drive = await _set_foot(EditedMap.begin(_map("湖のほとり", "ミナト", _lake).to_utf8_buffer()).world)
	await _keep("lake")
	print("walked north: ", drive.walk_to(drive.here() + Vector2(0, -7), func() -> String: return ""))
	await _keep("lake_road")
	drive = await _set_foot(null)
	print("walked south: ", drive.walk_to(drive.here() + Vector2(0, 6), func() -> String: return ""))
	await _keep("south")
	return ""


# --- the slots -----------------------------------------------------------------


func _slot(number: int, ago: int, kind: String, title: String, place: String, picture: String, refused := "") -> SlotsWindow.Slot:
	var slot := SlotsWindow.Slot.new()
	slot.number = number
	slot.written = int(Time.get_unix_time_from_system()) - ago
	slot.kind = kind
	slot.title = title
	slot.place = place
	slot.picture = _seen.get(picture)
	slot.refused = refused
	slot.judged = true
	return slot


func _lay_out(called: String, taken: Array[SlotsWindow.Slot]) -> void:
	_slots.open(taken)
	for i in 3:
		await process_frame
	await _still(called)


func _shown() -> void:
	await _open({1: 60})
	current_scene._column.hide()
	_slots = current_scene.slots
	await _lay_out("7a_one", [_slot(1, 35 * MINUTE, "usual", "", "above", "town")])
	await _lay_out("7b_record_of_today_without_a_card", [_slot(1, 22 * HOUR, "", "", "", "")])
	await _lay_out("7c_several", [_slot(1, 26 * HOUR, "usual", "", "above", "gate"),
			_slot(2, 35 * MINUTE, "on_map", "湖のほとり", "above", "lake"),
			_slot(3, 3 * DAY, "usual", "", "below", "below"), _slot(5, 5 * DAY, "on_map", LONG, "above", "lake_road")])
	_slots._ask_clear()
	await _still("7g_before_clearing")
	_slots.question.hide()
	await _lay_out("7d_damaged_and_another_version", [_slot(1, 26 * HOUR, "usual", "", "above", "gate"),
			_slot(2, 35 * MINUTE, "", "", "", "", "damaged"), _slot(3, 3 * DAY, "usual", "", "below", "below", "older"),
			_slot(4, 4 * DAY, "on_map", "湖のほとり", "above", "lake", "newer")])
	await _lay_out("7e_last_one_unreadable", [_slot(1, 6 * DAY, "usual", "", "above", "south", "another"),
			_slot(2, 3 * DAY, "on_map", "湖のほとり", "above", "lake"),
			_slot(3, 25 * HOUR, "usual", "", "below", "below", "another"), _slot(4, 35 * MINUTE, "usual", "", "above", "gate", "another")])
	var pictures := ["town", "lake", "below", "gate", "lake_road", "south", "below", "town"]
	var ages := [30 * HOUR, 35 * MINUTE, 3 * DAY, 4 * DAY, 9 * DAY, 12 * DAY, 20 * DAY, 41 * DAY]
	var full: Array[SlotsWindow.Slot] = []
	for i in 8:
		var on_map: bool = pictures[i].begins_with("lake")
		full.append(_slot(i + 1, ages[i], "on_map" if on_map else "usual", {1: "湖のほとり", 4: "島と橋"}.get(i, ""),
				"below" if pictures[i] == "below" else "above", pictures[i], "another" if i > 4 else ""))
	await _lay_out("7f_eight_taken", full)
	_slots._scroll.scroll_vertical = 9999
	for i in 2:
		await process_frame
	await _still("7f2_eight_taken_below")
	var usual := root.size
	root.size = Vector2i(560, 700)
	await process_frame
	await _lay_out("7i_eight_taken_in_a_small_window", full)
	root.size = usual
	await process_frame
	for slot in full:
		slot.refused = "another"
	await _lay_out("7h_none_can_be_opened", full)
