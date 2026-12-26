extends "save_stage.gd"
## A map saved by the World Studio's own page, played in the game's own scene: the traveller
## walks over the raised ground, the road and the stepping stones and is stopped by a fence that
## only the map has. The journey is saved and resumed with F5 and F9.

const EditedMap := preload("res://explore/edited_map.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const WorldPort := preload("res://explore/world_port.gd")
const HouseView := preload("res://explore/house_view.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const Shares := preload("res://actor/tests/shares.gd")
## What tells the game's land apart, as this build makes it.
const LAND := "res://../crates/map/land.json"
const TODAY := "res://explore/tests/maps/land.json"
const HOUSE := "res://explore/tests/maps/studio-house.json"
## The map of TODAY was drawn where the town of this build stands: it is laid on the meadow north of it.
const NORTH := 28
const HILL := Vector2(768.5, 720.5)
const TURN := Vector2(759.5, 720.5)
## The north edge of the fence's cell (759, 726).
const FENCE := 726.0


func _cases() -> Array:
	return Shares.mine(get_script(), [_the_fence_stops_the_walk, _the_same_steps_without_the_map, _a_studio_house_is_drawn_and_fades,
			_a_bad_file_says_why, _damage_anywhere_is_seen, _each_place_is_told_by_a_name_of_its_own,
			_a_shut_shop_is_told, _a_map_without_changes_is_the_games_own_start,
			_what_a_map_is_called_and_changes_is_told, _the_largest_file_is_opened,
			_a_tree_on_a_cliff_is_played, _the_games_own_faults_are_not_the_maps])


func _enter(world: Object, slot: String) -> void:
	if current_scene != null:
		await current_scene.close()
		current_scene.free()
	var scene: Node = load(Driver.SCENE).instantiate()
	scene.get_node("JourneySave").path = dir.get_current_dir().path_join(slot)
	scene.world = world
	root.add_child(scene)
	current_scene = scene
	scene.set_process(false)
	drive = Driver.new(self, null, null, scene)
	drive.frame(0.0)


## Walks to the turn and holds on southwards: [failure, the heights walked at, where it ended].
func _cross() -> Array:
	var heights := [drive.view.player.position.y]
	var note := func() -> String:
		heights.append(drive.view.player.position.y)
		return ""
	for goal: Vector2 in [HILL, TURN]:
		var failure: String = drive.walk_to(goal, note)
		if failure != "":
			return [failure, heights, drive.here()]
	_south(90)
	return ["", heights, drive.here()]


func _south(frames: int) -> void:
	_go(Vector2.DOWN, frames)


func _north(frames: int) -> void:
	_go(Vector2.UP, frames)


func _go(way: Vector2, frames: int) -> void:
	drive.face(way)
	drive.hold(KEY_UP, true)
	for i in frames:
		drive.frame()
	drive.hold(KEY_UP, false)
	drive.frame()


## The saved map in today's format, as one drawn on the land of this build.
func _redrawn() -> String:
	var kept: Dictionary = JSON.parse_string(_text(LAND))
	var map: Dictionary = JSON.parse_string(_text(TODAY))
	map.version = int(map.version)
	map.land = {"seed": int(map.land.seed), "fingerprint": kept.fingerprint}
	for part: String in ["heights", "ground", "standing"]:
		map[part] = map[part].map(func(row: Array) -> Array:
			return [int(row[0]), int(row[1]) - NORTH, int(row[2]) if part == "heights" else row[2]])
	return JSON.stringify(map, "", false)


func _text(path: String) -> String:
	return FileAccess.get_file_as_string(ProjectSettings.globalize_path(path))


func _the_fence_stops_the_walk() -> String:
	var slot := dir.get_current_dir().path_join("map.json")
	FileAccess.open(slot, FileAccess.WRITE).store_string(_redrawn())
	var begun: Dictionary = EditedMap.open(slot)
	if begun.has("error"):
		return begun.error
	if begun.notice != "":
		return "told '%s' of a map that cuts nothing off" % begun.notice
	await _enter(begun.world, "map")
	var walked := _cross()
	if walked[0] != "":
		return walked[0]
	var climbed: float = walked[1].max() - walked[1][0]
	if climbed < 0.25:
		return "the raised ground lifted the traveller by %.2f m" % climbed
	var end: Vector2 = walked[2]
	if end.y < FENCE - 1.0 or end.y >= FENCE:
		return "ended at %s, not before the fence" % end
	var failure := _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	drive.frame(0.0)
	if not drive.here().is_equal_approx(end):
		return "resumed at %s, saved at %s" % [drive.here(), end]
	_south(30)
	return "" if drive.here().y < FENCE else "the resumed journey lost the fence"


func _the_same_steps_without_the_map() -> String:
	await _open("plain")
	var walked := _cross()
	if walked[0] != "":
		return walked[0]
	if walked[1].max() - walked[1][0] > 0.01:
		return "there is a hill without the map"
	return "" if walked[2].y > FENCE + 0.5 else "stopped at %s without the map" % walked[2]


## A one-cell house placed by World Studio has no building record: it is drawn by LandView,
## stops the walk, can be pointed at and fades see-through, while cells of real town buildings
## (including those still being built) never appear in LandView.
func _a_studio_house_is_drawn_and_fades() -> String:
	var kept: Dictionary = JSON.parse_string(_text(LAND))
	var cell := Vector2i(766, 721)
	var map := {"format": "goccha.map", "version": 1,
			"land": {"seed": 7, "fingerprint": kept.fingerprint},
			"standing": [[cell.x, cell.y, "house"]]}
	var begun: Dictionary = EditedMap.begin(JSON.stringify(map).to_utf8_buffer())
	if begun.has("error"):
		return begun.error
	# Clear the static cache so distant buildings are still building in _waiting on frame 0.
	HouseView._cache.clear()
	await _enter(begun.world, "studio_house")
	var houses: Node3D = drive.view.houses
	var land: Node3D = drive.view.land
	var known_buildings: Array = drive.view.port._world.buildings(0)
	if known_buildings.is_empty():
		return "no town building is known at start"
	var waiting := 0
	for row: Dictionary in known_buildings:
		waiting += int(houses._waiting.has(row.at))
		for taken: Vector2i in houses.cells_of(row):
			if not houses.covers(taken):
				return "real building cell %s is not marked covered" % taken
			if land._nodes.has(taken):
				return "real building cell %s is also drawn by LandView" % taken
	if waiting == 0:
		return "expected at least one known building to still be queued on frame 0"
	for goal: Vector2 in [HILL, Vector2(cell.x + 0.5, cell.y - 0.8)]:
		var failure: String = drive.walk_to(goal, func() -> String: return "")
		if failure != "":
			return failure
	for i in 30:
		drive.frame(0.05)
	if houses.covers(cell):
		return "studio house cell %s was marked covered by HouseView" % cell
	var node: MeshInstance3D = land._nodes.get(cell)
	if node == null or node.mesh == null:
		return "studio house at %s is not drawn by LandView" % cell
	if land.standing_in(cell).is_empty():
		return "studio house at %s has no standing boxes" % cell
	_south(40)
	if drive.here().y >= cell.y:
		return "walked into the studio house: %s" % drive.here()
	# Stand behind the studio house from the south camera: it goes see-through.
	drive.view.camera.yaw = 0.0
	drive.view.camera.pitch = 39.0
	for i in 4:
		drive.frame(0.5)
	var thin := node.get_node_or_null("Thin_%d_%d" % [cell.x, cell.y])
	if thin == null or node.layers != 0:
		return "studio house at %s did not fade see-through when hiding the hero" % cell
	# Turn the camera to the north so the house is solid again, then point at it.
	drive.view.camera.yaw = 180.0
	for i in 4:
		drive.frame(0.5)
	if node.get_node_or_null("Thin_%d_%d" % [cell.x, cell.y]) != null or node.layers != 1:
		return "studio house at %s stayed see-through after turning away" % cell
	var box := node.global_transform * node.mesh.get_aabb()
	var screen: Vector2 = drive.view.camera.unproject_position(box.get_center())
	var found: Dictionary = drive.view.pointer.at(screen)
	if found.get("kind") != "ground" or found.get("cell") != cell:
		return "pointing at studio house %s returned %s" % [cell, found]
	drive.view.menu.open(found, screen)
	var labels: Array = drive.view.menu.menu.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	var ok: bool = drive.view.menu.is_open() and labels.has("家")
	drive.view.menu.close()
	if not ok:
		return "right-clicking studio house opened %s" % [labels]
	for row: Dictionary in drive.view.port._world.buildings(0):
		for taken: Vector2i in houses.cells_of(row):
			if land._nodes.has(taken):
				return "real building cell %s appeared in LandView after walking" % taken
	return ""


func _a_bad_file_says_why() -> String:
	var text := _redrawn()
	var ground := "[757,722,\"road\"]"
	var standing := "[753,722,\"tree\"]"
	var spoiled := {
		"": "壊れている",
		text.left(500): "壊れている",
		"[".repeat(400000): "壊れている",
		" ".repeat(600000): "大きすぎ",
		text.replace('"seed":7', '"seed":8'): "違う土地",
		text.replace('"version":1', '"version":9'): "形式",
		text.replace(ground, "[764,741,\"road\"]"): "変えられています（東へ 764、南へ 741）",
		text.replace(standing, "[768,736,\"fence\"]"): "旅の始まる場所に立てません（東へ 768、南へ 736）",
		text.replace(ground, "[768,735,\"water\"]"): "落ちている石が埋まっています（東へ 768、南へ 735）",
		text.replace(ground, _moat()): "最初の墓所へ歩いて行けません（東へ 768、南へ 686）",
		text.replace("[753,722,\"grass\"]", "[753,722,\"water\"]"): "置けないものがあります（東へ 753、南へ 722）",
		text.replace(ground, "[757,722,\"lava\"]"): "読み取れないマスがあります（東へ 757、南へ 722）",
		text.replace("[762,719,5]", "[762,719,99]"): "読み取れない高さがあります（東へ 762、南へ 719）",
		text.replace('"title":""', '"title":"%s"' % "あ".repeat(61)): "題名か作者の名前が長すぎる",
		text.replace(ground, "[768,687,\"water\"]"): "墓地、積石のある場所に立てません（東へ 768、南へ 687）",
		FileAccess.get_file_as_string(HOUSE): "まだゲームで使えません",
	}
	for map: String in spoiled:
		var begun: Dictionary = EditedMap.begin(map.to_utf8_buffer())
		if not begun.get("error", "").contains(spoiled[map]):
			return "%s... gives %s" % [map.left(40), begun]
	var missing: Dictionary = EditedMap.open("res://no_such_map.json")
	if not missing.get("error", "").contains("開けません"):
		return "a missing file gives %s" % missing
	return ""


## Every byte of the file counts, on the whole way from the disk to the sentence for the player.
func _damage_anywhere_is_seen() -> String:
	var slot := dir.get_current_dir().path_join("bytes.json")
	var whole := _redrawn().strip_edges().to_utf8_buffer()
	var damaged := {}
	for step in 24:
		var at := step * (whole.size() - 1) / 23
		damaged["cut off at %d" % at] = whole.slice(0, at)
		for byte: int in [0x00, 0x80, 0xff]:
			var put := whole.duplicate()
			put.insert(at, byte)
			damaged["%x put in at %d" % [byte, at]] = put
			var other := whole.duplicate()
			other[at] = byte
			damaged["%x in place of %d" % [byte, at]] = other
	for byte in 256:
		if not byte in [0x20, 0x09, 0x0a, 0x0d]:
			damaged["%x after the end" % byte] = whole + PackedByteArray([byte])
	damaged["text after a NUL"] = whole + PackedByteArray([0]) + "broken suffix".to_utf8_buffer()
	damaged["the map twice"] = whole + whole
	damaged["a byte order mark"] = PackedByteArray([0xef, 0xbb, 0xbf]) + whole
	for how: String in damaged:
		FileAccess.open(slot, FileAccess.WRITE).store_buffer(damaged[how])
		var opened: Dictionary = EditedMap.open(slot)
		if not opened.get("error", "").contains("壊れている"):
			return "%s gives %s" % [how, opened]
	return ""


## Water all around the start, its first step north left dry.
func _moat() -> String:
	var rows: Array[String] = []
	for x: int in [767, 768, 769]:
		for y: int in range(734, 739):
			if x != 768 or y == 734 or y > 736:
				rows.append("[%d,%d,\"water\"]" % [x, y])
	return ",".join(rows)


## The game's own start and the map's are begun in two places. Both save the same journey.
func _a_map_without_changes_is_the_games_own_start() -> String:
	var map: Dictionary = JSON.parse_string(_redrawn())
	var plain := '{"format":"goccha.map","version":1,"land":{"seed":7,"fingerprint":"%s"}}'
	var begun: Dictionary = EditedMap.begin((plain % map.land.fingerprint).to_utf8_buffer())
	if begun.has("error"):
		return begun.error
	var saves: Array[PackedByteArray] = []
	for slot: String in ["own", "unedited"]:
		if slot == "own":
			await _open(slot)
		else:
			await _enter(begun.world, slot)
		_south(20)
		var failure := _save()
		if failure != "":
			return failure
		saves.append(FileAccess.get_file_as_bytes(dir.get_current_dir().path_join(slot)))
	if saves[0].is_empty():
		return "nothing was saved"
	return "" if saves[0] == saves[1] else "the two journeys differ"


func _a_shut_shop_is_told() -> String:
	var text := _redrawn().replace("[753,722,\"tree\"]", "[762,763,\"fence\"]")
	var begun: Dictionary = EditedMap.begin(text.to_utf8_buffer())
	return "" if begun.get("notice", "").contains("街の店") else "told %s" % begun


## All of them at once, and two hamlets of which one alone would read differently.
func _each_place_is_told_by_a_name_of_its_own() -> String:
	var all := ["general_store", "house", "hamlet_0", "hamlet_1", "hamlet_2", "ruins", "watchtower",
			"abandoned_mine"]
	var told := {
		all: "廃鉱、街の店、漁村、森の集落、鉱山集落、遺跡、街の家、見張り塔",
		["hamlet_1", "hamlet_2"]: "漁村、森の集落",
		["hamlet_1"]: "森の集落",
		["hamlet_2"]: "漁村",
	}
	for places: Array in told:
		var begun: Dictionary = EditedMap.begin(_without(places).to_utf8_buffer())
		var expected: String = "この地図では歩いて行けない場所：" + told[places]
		if begun.get("notice", "") != expected:
			return "%s gives %s" % [places, begun]
	var names: Array = EditedMap.PLACES.values()
	for place: String in names:
		if names.count(place) > 1:
			return "two places are called %s" % place
	return ""


## The game's land with water before every door of these places, and around those without a door.
func _without(places: Array) -> String:
	var land: Dictionary = JSON.parse_string(_text(LAND))
	var wet := {}
	for site: Dictionary in land.sites:
		var name: String = site.kind.trim_prefix("town.").get_slice(".", 0)
		if site.duty != "tell" or not name in places:
			continue
		var door := Vector2i(site.door[0], site.door[1])
		if site.door != site.at:
			wet[door] = true
			continue
		for side: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			# The tower stands south of its way in, and no map may change it.
			if site.kind != "watchtower" or side != Vector2i.DOWN:
				wet[door + side] = true
	var ground: Array = wet.keys().map(func(at: Vector2i) -> Array: return [at.x, at.y, "water"])
	var standing: Array = wet.keys().map(func(at: Vector2i) -> Array: return [at.x, at.y, "none"])
	return JSON.stringify({"format": "goccha.map", "version": 1, "ground": ground,
			"standing": standing, "land": {"seed": 7, "fingerprint": land.fingerprint}})


func _what_a_map_is_called_and_changes_is_told() -> String:
	var text := _redrawn().replace('"title":"","author":""', '"title":"川辺の宿","author":"だれか"')
	var given := WorldPort.definitions()
	var begun: Dictionary = GocchaEditedMap.set_out(text.to_utf8_buffer(), given[0],
			PackedStringArray(given.slice(1)), JourneyStart.text(8, 0))
	var told := [begun.get("title"), begun.get("author"), begun.get("changed_cells"),
			begun.get("changed_corners"), begun.get("cut_off")]
	if told != ["川辺の宿", "だれか", 40, 20, PackedStringArray()]:
		return "told %s" % [told]
	var opened: Dictionary = EditedMap.begin(text.to_utf8_buffer())
	told = [opened.get("title"), opened.get("author"), opened.get("notice")]
	if told != ["川辺の宿", "だれか", ""]:
		return "the client passes on %s" % [told]
	# No hamlet of today's land lives on these.
	var notice: String = EditedMap._notice(PackedStringArray(["hamlet.farming", "hamlet.trade"]))
	return "" if notice == "この地図では歩いて行けない場所：農村、交易の集落" else notice


func _the_largest_file_is_opened() -> String:
	var slot := dir.get_current_dir().path_join("large.json")
	var map := _redrawn().to_utf8_buffer()
	for size: int in [500000, 500001]:
		var text := map.duplicate()
		text.resize(size)
		for i in range(map.size(), size):
			text[i] = 0x20
		FileAccess.open(slot, FileAccess.WRITE).store_buffer(text)
		var error: String = EditedMap.open(slot).get("error", "")
		if error != "" if size == 500000 else not error.contains("大きすぎ"):
			return "%d bytes give '%s'" % [size, error]
	return ""


## The studio lets one raise the ground under a tree of the land and saves only the heights.
func _a_tree_on_a_cliff_is_played() -> String:
	var kept: Dictionary = JSON.parse_string(_text(LAND))
	var map := {"format": "goccha.map", "version": 1,
			"land": {"seed": 7, "fingerprint": kept.fingerprint},
			"heights": [[792, 706, 9], [793, 706, 9]]}
	var begun: Dictionary = EditedMap.begin(JSON.stringify(map).to_utf8_buffer())
	if begun.has("error"):
		return begun.error
	await _enter(begun.world, "cliff")
	for goal: Vector2 in [HILL, Vector2(792.5, 720.5), Vector2(792.5, 708.5)]:
		var failure: String = drive.walk_to(goal, func() -> String: return "")
		if failure != "":
			return failure
	_north(60)
	var end: Vector2 = drive.here()
	if end.y < 707.0 or end.y > 708.0:
		return "stands at %s, not before the tree" % end
	var failure := _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	_north(30)
	return "" if drive.here().is_equal_approx(end) else "resumed and went to %s" % drive.here()


## What is wrong with the game's own files is said as that, with its place.
func _the_games_own_faults_are_not_the_maps() -> String:
	var map := _redrawn().to_utf8_buffer()
	var root: String = WorldPort.content_root
	var start: String = WorldPort.start_file
	WorldPort.content_root = dir.get_current_dir()
	var without_content: String = EditedMap.begin(map).get("error", "")
	WorldPort.content_root = root
	var crowded := EditedContent.put(dir.get_current_dir().path_join("crowded"), {"dungeons/dwellers": ['"count": 5', '"count": 6']})
	var too_many: String = EditedMap.begin(map).get("error", "")
	WorldPort.content_root = root
	if crowded != "":
		return crowded
	WorldPort.start_file = dir.get_current_dir().path_join("none.json")
	var without_start: String = EditedMap.begin(map).get("error", "")
	WorldPort.start_file = start
	for error: String in [without_content, too_many, without_start]:
		var lines := error.split("\n")
		if not lines[0].contains("定義を確認") or lines.size() < 2 or lines[1] == "":
			return "says '%s'" % error
	return "" if not EditedMap.begin(map).has("error") else "the fault stays"
