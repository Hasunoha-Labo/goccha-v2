extends SceneTree
## The furniture as the game builds it: every piece in its last colour has the corners, normals and
## looks that a reader of the published files gets (samples.json, written by
## tools/art/test_furniture.py), faces outwards, and stays out of a game that places none.

const FURNITURE := "res://furniture/furniture.gd"
const FONT := "res://assets/MPLUSRounded1c-Medium.ttf"
const GAME := "res://explore/explore.tscn"
const OUTLOOK := {0: Vector3.RIGHT, 1: Vector3.LEFT, 2: Vector3.UP, 3: Vector3.DOWN, 4: Vector3.BACK, 5: Vector3.FORWARD}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure: String = await _the_game_starts_without_furniture()
	if failure == "":
		failure = _every_mesh_is_what_the_files_say()
	if failure == "":
		failure = _the_pictures_stand_as_tested()
	if failure == "":
		failure = _colours_and_lamps()
	if failure == "":
		failure = _names()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## The scripts of the running game, and what they load, do not reach the list or a piece.
func _the_game_starts_without_furniture() -> String:
	var game: Node3D = load(GAME).instantiate()
	root.add_child(game)
	for i in 3:
		await process_frame
	var reached := ResourceLoader.has_cached(FURNITURE)
	game.queue_free()
	await process_frame
	if reached:
		return "starting the game loaded %s" % FURNITURE
	if load(FURNITURE).loaded() != 0:
		return "furniture was read before anyone asked for it"
	return ""


func _every_mesh_is_what_the_files_say() -> String:
	var furniture: GDScript = load(FURNITURE)
	var samples: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://furniture/tests/samples.json"))
	var ids: Array = furniture.ids()
	if ids.size() < 100 or ids.size() != samples.size():
		return "%d pieces and %d samples" % [ids.size(), samples.size()]
	for id: String in ids:
		var colour: Variant = furniture.row(id).colour
		var mesh: ArrayMesh = furniture.mesh(id, "" if colour == null else str(colour.choices[-1]))
		var lines := PackedStringArray()
		for surface in mesh.get_surface_count():
			var failure := _lines(mesh, surface, lines)
			if failure != "":
				return "%s: %s" % [id, failure]
		for one: RefCounted in furniture.loose(id):
			var at: Vector3 = (one.place.origin * 10000.0).round()
			lines.append("%s %d,%d,%d %d" % [one.id, at.x, at.y, at.z, roundi(one.shade * 10000)])
		lines.sort()
		if "\n".join(lines).sha256_text() != samples[id]:
			return "%s is not drawn as its file says" % id
	print("pieces compared: %d" % ids.size())
	return ""


## The pictures put everything where the tests have looked for what carries it.
func _the_pictures_stand_as_tested() -> String:
	var stage: GDScript = load("res://furniture/tests/stage.gd")
	var samples: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://furniture/tests/stages.json"))
	var told := {}
	for script: String in ["furniture_sheet", "trades_rooms", "homes_rooms"]:
		var held: Dictionary = load("res://furniture/tests/%s.gd" % script).get_script_constant_map()
		var plans: Dictionary = held.SCENES if script == "furniture_sheet" else held.ROOMS
		for room: String in plans:
			var placed: Dictionary = stage.of(plans[room])
			placed.pieces.append_array(stage.over(plans[room]))
			told["%s/%s" % [script, room]] = placed
	for id: String in load(FURNITURE).ids():
		told["alone/" + id] = stage.alone(id)
	if told.size() != samples.size():
		return "%d pictures and %d tested" % [told.size(), samples.size()]
	for key: String in told:
		if stage.words(told[key]).sha256_text() != samples.get(key):
			return "%s does not stand as it was tested" % key
	print("pictures compared: %d" % told.size())
	return ""


## One line a rectangle: face, corners in 1/128 m, colour, metalness, roughness, glow, and what one
## sees through of a film.
func _lines(mesh: ArrayMesh, surface: int, lines: PackedStringArray) -> String:
	var arrays := mesh.surface_get_arrays(surface)
	var paint: StandardMaterial3D = mesh.surface_get_material(surface)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if corners.size() * 4 != points.size() * 6:
		return "%d corners for %d points" % [corners.size(), points.size()]
	for at in range(0, corners.size(), 3):
		var a := points[corners[at]]
		# Godot's front is clockwise, so the cross product points away from the normal.
		var out := (points[corners[at + 2]] - a).cross(points[corners[at + 1]] - a).normalized()
		if out.dot(normals[corners[at]]) < 0.99:
			return "a face is drawn inside out"
	var glow: float = paint.emission_energy_multiplier if paint.emission_enabled else 0.0
	var matte := paint.specular_mode == BaseMaterial3D.SPECULAR_DISABLED
	var film := paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	if matte and paint.roughness < 0.95 - 0.0001:
		return "a matte face shines"
	for first in range(0, points.size(), 4):
		var face := -1
		for i: int in OUTLOOK:
			if normals[first].dot(OUTLOOK[i]) > 0.99:
				face = i
		var seen := []
		for i in 4:
			var at := (points[first + i] * 128.0).round()
			seen.append([int(at.x), int(at.y), int(at.z)])
		seen.sort_custom(func(a: Array, b: Array) -> bool: return a < b)
		var words := seen.map(func(at: Array) -> String: return ",".join(at.map(func(n: int) -> String: return str(n))))
		var hex := (paint.albedo_color if glow > 0.0 else colours[first]).to_html(false)
		if glow > 0.0 and paint.emission.to_html(false) != hex:
			return "a face glows in another colour than its own"
		lines.append("%d %s %s %d %s %d" % [face, " ".join(words), hex, roundi(paint.metallic * 1000),
			"matte" if matte else str(roundi(paint.roughness * 1000)), roundi(glow * 1000)]
			+ (" %d" % roundi(paint.albedo_color.a * 1000) if film else ""))
	return ""


func _colours_and_lamps() -> String:
	var furniture: GDScript = load(FURNITURE)
	if furniture.mesh("bookshelf") == furniture.mesh("bookshelf", "bone"):
		return "a chosen colour changes nothing"
	if furniture.mesh("bookshelf") != furniture.mesh("bookshelf", "wood"):
		return "the default colour is built twice"
	for id: String in furniture.ids():
		var lamp: OmniLight3D = furniture.light(id)
		if (lamp != null) != (furniture.row(id).light != null):
			return "%s has a lamp in the list or in the game, not in both" % id
		if lamp != null:
			lamp.free()
	return ""


## Every Japanese name can be written in the game's font.
func _names() -> String:
	var catalog: Dictionary = load(FURNITURE).catalog()
	var names := {}
	for row: Dictionary in catalog.pieces:
		names[row.id] = row.name_ja
	for group: String in ["mounts", "kinds"]:
		names.merge(catalog[group])
	for table: String in catalog.colours:
		for id: String in catalog.colours[table]:
			names["%s %s" % [table, id]] = catalog.colours[table][id].name_ja
	var font: Font = load(FONT)
	for id: String in names:
		for character: String in str(names[id]):
			if not font.has_char(character.unicode_at(0)):
				return "%s: the game's font has no %s" % [id, character]
	return ""
