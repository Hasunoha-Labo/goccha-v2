extends "map_stage.gd"
## Stills of the title, the maps chosen from it, and the menu Esc opens over a journey. The maps
## are drawn here on this build's land and judged by the game itself. Arguments after `--` are the
## parts to draw, of PARTS; all of them by default. Nothing outside a temporary folder is read.
## Through tools/offscreen/run.sh.

const EditedMap := preload("res://explore/edited_map.gd")
## The cells before the shop's door and those of the first two houses.
const DOORS := [Vector2i(769, 750), Vector2i(767, 762), Vector2i(769, 762)]
const PARTS := ["title", "list", "refused", "journey", "copy", "records", "older"]
const LONG := "むかしむかし山の奥の、そのまた奥にあったという、だれも名前を知らない湖と、そのほとりで暮らした人たちの村の長い長い物語"

var _lake: Dictionary


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var parts: Array = Array(OS.get_cmdline_user_args()).filter(func(name: String) -> bool: return name in PARTS)
	_lake = _drawn()
	var failure := ""
	for part: String in parts if not parts.is_empty() else PARTS:
		await _open()
		failure = await call("_" + part)
		if failure != "":
			_fail("%s: %s" % [part, failure])
			return
	await _leave()
	print("GOCCHA_TITLE_STILLS_OK")
	quit()


func _fail(why: String) -> void:
	push_error(why)
	quit(1)


# --- the game ----------------------------------------------------------------


func _still(called: String) -> void:
	for i in 2:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % called)


# --- the maps ----------------------------------------------------------------


## A lake with an island, a road around it, a wood and a hamlet, north-west of the start, and a pond
## and young trees that show from the start itself. What the
## game does not allow is taken out again, cell by cell, as its refusals name it.
func _drawn() -> Dictionary:
	var ground := {}
	var standing := {}
	var middle := Vector2(744, 736)
	for y in range(716, 758):
		for x in range(716, 764):
			var away := (Vector2(x, y) - middle) / Vector2(1.35, 1.0)
			var far := away.length() + 1.4 * sin(away.angle() * 3.0) + 0.7 * sin(away.angle() * 7.0)
			var cell := Vector2i(x, y)
			if far < 9.0 and far > 2.6:
				ground[cell] = "water"
			elif far > 10.0 and far < 11.4:
				ground[cell] = "road"
			elif far > 12.5 and far < 17.0 and x < 742 and (x * 7 + y * 13) % 5 < 2:
				standing[cell] = "tree"
	for at: Vector2i in [Vector2i(752, 723), Vector2i(756, 724), Vector2i(749, 722), Vector2i(757, 728)]:
		standing[at] = "house"
	for x in range(747, 760):
		standing[Vector2i(x, 719)] = "fence"
	standing[Vector2i(744, 736)] = "tower"
	for y in range(743, 748):
		for x in range(762, 766):
			if Vector2(x - 763.5, y - 745).length() < 2.4:
				ground[Vector2i(x, y)] = "water"
	for at: Vector2i in [Vector2i(771, 743), Vector2i(773, 745), Vector2i(772, 747), Vector2i(774, 748), Vector2i(770, 745)]:
		standing[at] = "tree"
	for i in 400:
		var drawn := {"ground": _rows(ground), "standing": _rows(standing)}
		var told: Dictionary = EditedMap.judge(_map("", "", drawn).to_utf8_buffer())
		if not told.has("error"):
			print("MAPS the lake keeps %d and %d cells after %d refusals, cut off %s" % [ground.size(), standing.size(), i, told.cut_off])
			return drawn
		if not told.has("cell") or not (ground.erase(told.cell) or standing.erase(told.cell)):
			push_error("the lake cannot be drawn: %s" % told.error)
			return drawn
	return {}


static func _rows(cells: Dictionary) -> Array:
	return cells.keys().map(func(at: Vector2i) -> Array: return [at.x, at.y, cells[at]])


## Water before some doors of the town.
func _cut_off() -> Dictionary:
	var wet: Array = DOORS.map(func(at: Vector2i) -> Array: return [at.x, at.y, "water"])
	return {"ground": _lake.ground + wet, "standing": _lake.standing}


func _several() -> void:
	_put("goccha-seed7-draft (3).json", _map("湖のほとり", "ミナト", _lake), 4)
	_put("goccha-seed7-draft (2).json", _map("湖のほとり", "ミナト", {"ground": _lake.ground}), 55)
	_put("goccha-seed7-draft (1).json", _map("", "", {"standing": _lake.standing}), 180)
	_put("a.json", _map(LONG, "ながいながい名前の、町でいちばん絵を描くのが好きな人たちの集まり", _lake), 1500)
	_put("b.json", _map("島と橋", "そら", _cut_off()), 1700)
	_put("c.json", _map("出られない庭", "そら", _moat()), 3000)
	_put("d.json", _map("去年の地図", "ミナト", _lake, 8), 60 * 24 * 40)
	_put("e.json", _map("こわれた地図", "だれか", _lake).left(700), 60 * 24 * 41)
	for i in 5:
		_put("f%d.json" % i, _map("練習 %d" % (5 - i), "ミナト", {"ground": _lake.ground.slice(0, 40 + i * 30)}), 60 * 24 * (50 + i))
	# Other people's files are not spoken of.
	_put("bank-statement.json", '{"name":"private","balance":1}', 1)
	_put("diary.json", "not json at all", 2)


# --- the parts ---------------------------------------------------------------


func _title() -> String:
	await _still("1a_no_record")
	await _open({1: 60 * 22})
	await _still("1b_one_record")
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _still("1c_after_new_game")
	await _tap(KEY_ESCAPE)
	if root.gui_get_focus_owner().name != "New":
		return "Esc does not go back"
	# As it will be once there is a screen behind it (#285).
	current_scene._put("", [["Resume", "つづきから", print], ["New", "ニューゲーム", print],
			["Settings", "設定", print], ["Quit", "ゲームを終了する", print]])
	await _still("1f_with_settings")
	return ""


func _list() -> String:
	await _open({1: 60 * 22, 2: 60 * 30})
	_several()
	await _maps()
	if _window().entries.size() != 13:
		return "%d maps are listed" % _window().entries.size()
	await _still("2a_maps")
	await _tap(KEY_ESCAPE)
	if _window().visible or root.gui_get_focus_owner().name != "Maps":
		return "Esc does not go back to the title"
	await _open()
	await _maps()
	await _still("2b_no_maps")
	return ""


func _refused() -> String:
	_several()
	await _maps()
	for i in 5:
		await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	if not _window().visible:
		return "a refused map can be set out on"
	await _still("2c_refused")
	return ""


func _journey() -> String:
	await _open({1: 60 * 22})
	_put("goccha-seed7-draft.json", _map("湖のほとり", "ミナト", _lake), 4)
	await _maps()
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	await _still("3a_journey_on_the_map")
	var desk: CanvasLayer = current_scene.get_node("PauseDesk")
	await _tap(KEY_ESCAPE)
	await _still("3b_pause_menu")
	desk._ask()
	await _still("3c_leaving_unrecorded")
	await _tap(KEY_ENTER)
	if not await _until("res://title/title.tscn"):
		return "the title did not come back"
	await _still("3d_back_at_the_title")
	await _maps()
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no second journey began"
	current_scene.get_node("PauseDesk")._ask()
	await _still("3e_leaving_beside_another_record")
	return ""


## A map the game keeps a copy of.
func _copy() -> String:
	_put("goccha-seed7-draft.json", _map("湖のほとり", "ミナト", _lake), 4)
	await _maps()
	_window().library.hold(_window().entries[0])
	await _tap(KEY_ESCAPE)
	await _maps()
	await _still("4a_kept_copy")
	await _tap(KEY_DELETE)
	if not _window().question.visible:
		return "nothing is asked before the copy goes"
	await _still("4b_copy_to_the_trash")
	return ""


## Journeys the game itself recorded, with the cards and pictures it made of them, left and gone on
## with by keys and by the menu; only their age is made up.
func _records() -> String:
	_put("goccha-seed7-draft.json", _map("湖のほとり", "ミナト", _lake), 4)
	await _maps()
	await _tap(KEY_ENTER)
	for number: int in [1, 2, 3]:
		if not await _until(Driver.SCENE):
			return "no journey %d began" % number
		if number == 3:
			current_scene.camera.distance = 25.0
			for i in 5:
				await process_frame
		await _tap(KEY_F5)
		if number == 1:
			await _still("5a_recorded")
		var desk: CanvasLayer = current_scene.get_node("PauseDesk")
		desk._ask()
		# The answers have no places before this.
		await process_frame
		await _hit(desk.leaving.find_child("Save" if number == 2 else "Go", true, false))
		if not await _until("res://title/title.tscn"):
			return "the title did not come back"
		if number < 3:
			await _tap(KEY_DOWN)
			await _tap(KEY_ENTER)
			await _tap(KEY_ENTER)
	for slot in JourneySlots.taken():
		if slot.picture == null or slot.place != "above" or slot.title != ("湖のほとり" if slot.number == 1 else ""):
			return "the card of slot %d says %s, %s and has %s" % [slot.number, slot.title, slot.place, slot.picture]
	_age(JourneySlots.path_of(1), 60 * 26)
	_age(JourneySlots.path_of(3), 60 * 24 * 3)
	await _shelf("5b_three_journeys")
	_write(1, _bytes(1).slice(0, 900), 60 * 26)
	await _tap(KEY_ESCAPE)
	await _shelf("5c_one_is_damaged")
	await _tap(KEY_ENTER)
	return "" if await _until(Driver.SCENE) else "the journey did not go on"


func _shelf(called: String) -> void:
	await _tap(KEY_ENTER)
	for i in 4:
		await process_frame
	await _still(called)


## The first record was written by the build d76b67e1 with its own F5; only its age is made up.
func _older() -> String:
	_write(1, FileAccess.get_file_as_bytes("res://explore/tests/saves/main_d76b67e1.goccha"), 60 * 22)
	current_scene._open()
	await _shelf("6a_made_by_an_older_version")
	await _tap(KEY_ESCAPE)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _tap(KEY_ENTER)
	if not await _until(Driver.SCENE):
		return "no journey began"
	await _tap(KEY_F5)
	await _still("6b_recorded_beside_it")
	current_scene.get_node("PauseDesk")._ask()
	await _still("6c_leaving_beside_it")
	# What another window of the game did meanwhile to the record, then to the shelf and to a map.
	var good := _bytes(2)
	_write(2, _bytes(1))
	await _hit(_desk().leaving.find_child("Go", true, false))
	await _still("6d_leaving_a_record_written_over")
	await _hit(_desk().leaving.find_child("Go", true, false))
	if not await _until("res://title/title.tscn"):
		return "the title did not come back"
	_write(2, good)
	await _tap(KEY_ENTER)
	_write(2, good.slice(0, 900))
	await _tap(KEY_ENTER)
	for i in 10:
		await process_frame
	await _still("6e_written_over_on_the_shelf")
	await _tap(KEY_ESCAPE)
	var map := _put("goccha-seed7-draft.json", _map("湖のほとり", "ミナト", _lake), 4)
	await _maps()
	FileAccess.open(map, FileAccess.WRITE).store_string(_map("島と橋", "そら", {}))
	await _tap(KEY_ENTER)
	for i in 10:
		await process_frame
	await _still("6f_map_written_over")
	return ""
