extends SceneTree
## The meshes plants.gd builds against the numbers in a plant's file, and what the catalogue says of the
## game against the game: on the pieces below, which are the test's own. Whether a plant of the collection is
## right is for ``just plants`` to say; of those this asks only that the game opens them.

const Plants := preload("res://plants/plants.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Menu := preload("res://explore/world_menu.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const Runner := preload("res://explore/tests/case_runner.gd")

## Pieces of the test's own, written as a plant's file is, under ids no plant can have. No number in them could
## stand for another: no axis is level, no light full, no colour at an end. Every way through plants.gd is in them: a grain
## along each axis and each of its edges (a box two and a half times as long as it is high, three times, a little more, and
## one as deep as it is wide), an axis of length 0, a form that looks no way of its own, two colours in a form, a far mesh that shares no number with the near one.
const LEAVED := """{"id": "?leaved", "unit": 0.00390625, "colours": {"pale": {"leaf": "90b081"}}, "seasons": {"autumn": {"leaf": "b07020"}, "winter": {"leaf": null}, "gone": {"bark": null, "leaf": null}}, "keys": [
	{"key": "bark", "part": "wood", "hex": "604030", "bark": "ringed", "glow": 0},
	{"key": "leaf", "part": "leaf", "hex": "508040", "bark": null, "glow": 0.5}],
	"shapes": [{"id": "one", "boxes": [-8, -24, -8, 8, 80, 12, 0, 63, -44, 20, 8, -9, 28, 25, 0, 63, 9, 31, -70, 21, 43, 37, 0, 37, 50, 3, 5, 75, 13, 12, 0, 63, 51, 23, 7, 81, 33, 16, 0, 63, 52, 43, 9, 83, 53, 18, 0, 63, 53, 63, 11, 60, 73, 42, 0, 63, 54, 83, 13, 94, 93, 53, 0, 63], "leaves": [8, 60, 0, 10, 76, 6, 40, 62, 9, 1]}]}"""
const COPIED := """{"id": "?copied", "unit": 0.00390625, "part": 0.015625, "turn": 0.0625, "colours": {"pale": {"leaf": "90b081"}}, "seasons": {"autumn": {"leaf": "b07020"}, "winter": {"leaf": null}, "gone": {"bark": null, "leaf": null}}, "keys": [
	{"key": "bark", "part": "wood", "hex": "604030", "bark": "ringed", "glow": 0},
	{"key": "leaf", "part": "leaf", "hex": "508040", "bark": null, "glow": 0.5}],
	"forms": [[4, 1, 3, 2, 1, 4, 5, 9, 12, 60, -20, 8, 2, -3, 12, 13, 64, 12, 5, 1, 6, 10, 11, 30, 30, 9, 3, 2, 14, 14],
		[3, 1, 2, -3, 5, 0, 0, 0, 13, 61, -29, 4, 0, 0, 0, 14, 58, 27, -6, 0, 0, 0, 15, 3, 0, 5, 1, 9, 0, 0, 0, 15, 49, -8, 11, 0, 0, 0, 12, 47, 13, 7, 0, 0, 0, 14]],
	"shapes": [{"id": "one", "boxes": [-8, -24, -8, 8, 80, 12, 0, 63],
		"copies": [0, 6, 60, 5, 40, 12, -9, -7, 30, 14, 5, -11, 28, 6, 11, 8, 13, 0, -5, 40, 3, -33, 10, 12, 9, 25, -8, 4, 13, 21, -7, 12, 5, 12,
			0, 4, 50, -6, 33, 8, 5, -6, 9, 27, 0, 0, 0, 6, 9, 11, 15, 1, -3, 44, 7, 21, 9, -14, 12, -8, 23, -10, 26, 5, 10, -7, 11, 14],
		"far": {"boxes": [-7, -23, -9, 9, 79, 11, 0, 21], "copies": [1, -7, 51, 9, 24, -13, 6, 11, 19, -22, 8, -14, 29, -9, 7, 12, 13, 1, 8, 55, -4, -19, 12, 8, 6, 15, 22, 13, -9, 17, -6, 13, 8, 15]}}]}"""

## How a piece moves: it hangs in the wind and lies on water, and no two of the numbers are the same.
const MOVES := {"sway": {"low": 0.07, "high": 0.4, "reach": 0.03, "tips": 0.02, "out": 0.2, "fixed": []}, "afloat": {"drift": 0.05, "lift": 0.01, "deep": 0.2, "top": 0.15}}
## What the piece with copies hangs on, which stands still.
const FIXED := [[-0.05, -0.1, 0.02, 0.03, 0.3, -0.01], [0.03, 0.3, -0.01, 0.2, 0.28, 0.15]]

var _meshes := 0


func _initialize() -> void:
	Runner.run(self, [_untouched, _built_as_written, _notices_a_difference, _shared, _game_said, _ground, _opened, _unknown], func() -> void: pass,
			func(n: int) -> String: return "plants: %d cases, %d meshes" % [n, _meshes])


## Runs first: loading the game's own scene reads no plant, and no script of the game loads the
## list or a plant with itself.
func _untouched() -> String:
	if load(ProjectSettings.get_setting("application/run/main_scene")) == null:
		return "the game's scene does not load"
	var looked := 0
	var folders := ["res://"]
	while not folders.is_empty():
		var folder: String = folders.pop_back()
		for inner in DirAccess.get_directories_at(folder):
			var path := folder.path_join(inner)
			if path not in ["res://plants", "res://bin", "res://addons"]:
				folders.append(path)
		for file in DirAccess.get_files_at(folder):
			if file.get_extension() in ["gd", "tscn"]:
				looked += 1
				var text := FileAccess.get_file_as_string(folder.path_join(file))
				if "res://plants/catalog" in text or "res://plants/pieces" in text:
					return "%s reads plants past plants.gd" % folder.path_join(file)
	if looked < 50:
		return "only %d of the game's scripts were found" % looked
	Plants.set_wind_time(1.25)
	Plants.set_wind_time(Plants.WIND_ROUND)
	if not is_zero_approx(Plants.wind_time):
		return "wind_time did not wrap to 0 at WIND_ROUND: %s" % Plants.wind_time
	Plants.set_wind_time(0.0)
	return "" if Plants.loaded() == 0 else "plants are read before anyone asks"


## Sums over the drawn sides of one look that do not depend on how a square is split in two:
## for every colour and direction, area and area by place, on the plant and in its bark, in whole
## file units. The direction is that of the corners on the side the normal is on: a stored normal is
## rounded, and one nearly level would fall now this way and now that.
static func _add(sums: Dictionary, colour: String, points: Array, normal: Vector3, barks: Array) -> void:
	var a: Vector3i = points[0]
	var b: Vector3i = points[1]
	var c: Vector3i = points[2]
	var u := b - a
	var v := c - a
	var cross := [u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x]
	var middle := a + b + c
	var size := roundi(sqrt(float(cross[0] ** 2 + cross[1] ** 2 + cross[2] ** 2)))
	var facing := signi(roundi(Vector3(cross[0], cross[1], cross[2]).normalized().dot(normal) * 1000))
	var name := "%s %d %d %d" % [colour, signi(cross[0]) * facing, signi(cross[1]) * facing, signi(cross[2]) * facing]
	var sum: Array = sums.get_or_add(name, [0, 0, 0, 0, 0, 0])
	sum[0] += size
	for k in 3:
		sum[k + 1] += size * middle[k]
	for k in 2:
		sum[k + 4] += size * (barks[0][k] + barks[1][k] + barks[2][k])


## The same sums straight from the file's numbers.
static func _written(file: Dictionary, drawn: Dictionary, colour: String, season: String) -> Dictionary:
	var sums := {}
	var paints := []
	for i in file["keys"].size():
		var hex: Variant = _hex(file, i, colour, season)
		paints.append("" if hex == null else "%s %.2f %s" % [hex, file["keys"][i].glow, file["keys"][i].bark])
	var bare := [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
	for at in range(0, drawn.boxes.size(), 8):
		var n: Array = drawn.boxes.slice(at, at + 8).map(func(v: float) -> int: return int(v))
		if paints[n[6]] == "":
			continue
		# The grain runs up, or along a box more than three times as long as it is high.
		var long := Vector3i(n[3] - n[0], n[4] - n[1], n[5] - n[2])
		var grain := 1
		if maxi(long.x, long.z) > 3 * long.y:
			grain = 0 if long.x >= long.z else 2
		for side in 6:
			if n[7] >> side & 1:
				var axis: int = side / 2
				var i := (axis + 1) % 3
				var j := (axis + 2) % 3
				var corners := []
				for ends: Array in [[0, 0], [3, 0], [3, 3], [0, 3]]:
					var corner := Vector3i.ZERO
					corner[axis] = n[axis + (3 if side % 2 == 0 else 0)]
					corner[i] = n[i + ends[0]]
					corner[j] = n[j + ends[1]]
					corners.append(corner)
				var out := Vector3.ZERO
				out[axis] = 1.0 if side % 2 == 0 else -1.0
				var barks := bare + bare
				if not paints[n[6]].ends_with("<null>"):
					var across := mini(i, j)
					var along := maxi(i, j)
					if across == grain:
						across = along
						along = grain
					barks = corners.map(func(c: Vector3i) -> Vector2i: return Vector2i(c[across], c[along]))
				_add(sums, paints[n[6]], [corners[0], corners[1], corners[2]], out, [barks[0], barks[1], barks[2]])
				_add(sums, paints[n[6]], [corners[0], corners[2], corners[3]], out, [barks[0], barks[2], barks[3]])
	var leaves: Array = drawn.get("leaves", [])
	for at in range(0, leaves.size(), 10):
		var n: Array = leaves.slice(at, at + 10).map(func(v: float) -> int: return int(v))
		if paints[n[9]] == "":
			continue
		var corners := [Vector3i(n[0], n[1], n[2]), Vector3i(n[3], n[4], n[5]), Vector3i(n[6], n[7], n[8])]
		var out := Vector3(corners[1] - corners[0]).cross(Vector3(corners[2] - corners[0])).normalized()
		var paint: String = paints[n[9]].get_slice(" ", 0) + " " + paints[n[9]].get_slice(" ", 1) + " <null>"
		_add(sums, paint, corners, out, bare)
		_add(sums, paint, corners, -out, bare)
	return sums


## The colour of a key in a look, or null where the look leaves it out.
static func _hex(file: Dictionary, key: int, colour: String, season: String) -> Variant:
	var hex: Variant = file["keys"][key].hex
	for over: Dictionary in [file.colours.get(colour, {}), file.seasons.get(season, {})]:
		if over.has(file["keys"][key].key):
			hex = over[file["keys"][key].key]
	return hex


## The triangles of the copies straight from the file's numbers, corner by corner: place, normal, colour, and what it says of bark and glow.
static func _copied(file: Dictionary, drawn: Dictionary, colour: String, season: String) -> Array:
	var found := []
	var copies: Array = drawn.get("copies", [])
	for at in range(0, copies.size(), 17):
		var n: Array = copies.slice(at, at + 17)
		var o := Vector3(n[1], n[2], n[3])
		var a := Vector3(n[4], n[5], n[6])
		var b := Vector3(n[7], n[8], n[9])
		var c := Vector3(n[10], n[11], n[12])
		var said: Array = file.forms[int(n[0])]
		var from := 0
		while from < said.size():
			var hex: Variant = _hex(file, int(said[from + 1]), colour, season)
			var fan := []
			for i in int(said[from]):
				var m: Array = said.slice(from + 2 + 7 * i, from + 9 + 7 * i)
				var place: Vector3 = (o + (a * m[0] + b * m[1] + c * m[2]) * file.part) * file.unit
				var way: Vector3 = (Vector3(n[13], n[14], n[15]) + a.normalized() * m[3] + b.normalized() * m[4] + c.normalized() * m[5]).normalized()
				var tone: Color = Color(hex) * (m[6] * file.turn * n[16] * file.turn) if hex != null else Color.BLACK
				fan.append([place, way, Color(tone, 1.0).clamp(), Vector2(-1.0, file["keys"][int(said[from + 1])].glow)])
			if hex != null:
				for i in range(1, fan.size() - 1):
					found.append_array([fan[0], fan[i], fan[i + 1]])
			from += 2 + 7 * int(said[from])
	return found


## Where a mesh's copies, which follow the ``sides`` triangles of its boxes, differ from the file's; "" if nowhere.
static func _copies_differ(mesh: ArrayMesh, sides: int, wanted: Array) -> String:
	var arrays := mesh.surface_get_arrays(0)
	var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX].slice(sides * 3)
	if order.size() != wanted.size():
		return "%d corners in copies instead of %d" % [order.size(), wanted.size()]
	for i in order.size():
		var place: Vector3 = arrays[Mesh.ARRAY_VERTEX][order[i]]
		var way: Vector3 = arrays[Mesh.ARRAY_NORMAL][order[i]]
		var tone: Color = arrays[Mesh.ARRAY_COLOR][order[i]]
		var want: Array = wanted[i]
		var off: Color = tone - want[2]
		if place.distance_to(want[0]) > 0.0001 or way.dot(want[1]) < 0.9999 or maxf(absf(off.r), maxf(absf(off.g), absf(off.b))) > 0.005 or not arrays[Mesh.ARRAY_TEX_UV2][order[i]].is_equal_approx(want[3]):
			return "corner %d of the copies is %s, %s, %s, %s instead of %s" % [i, place, way, tone, arrays[Mesh.ARRAY_TEX_UV2][order[i]], want]
	return ""


## How many triangles the boxes of a look have.
static func _box_sides(file: Dictionary, drawn: Dictionary, colour: String, season: String) -> int:
	var count := 0
	for at in range(0, drawn.boxes.size(), 8):
		if _hex(file, int(drawn.boxes[at + 6]), colour, season) != null:
			for side in 6:
				count += 2 * (int(drawn.boxes[at + 7]) >> side & 1)
	return count


## Whether a mesh has the plants' finish; "" if it does.
static func _unfinished(mesh: ArrayMesh, fine: bool) -> String:
	var look := mesh.surface_get_material(0) as ShaderMaterial
	if look == null or look.shader.resource_path.get_file() != ("plant_fine.gdshader" if fine else "plant.gdshader") or look.get_shader_parameter("bark") == null:
		return "not the plants' finish"
	return ""


## Where the numbers in a mesh that the wind and the water read are not what the list's words make of a shape's; "" if nowhere.
static func _moved_otherwise(mesh: ArrayMesh, moves: Dictionary) -> String:
	var arrays := mesh.surface_get_arrays(0)
	var gives: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		var at: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
		var given: Dictionary = {"u": at.x, "y": at.y, "v": at.z}.merged(moves.sway).merged(moves.afloat)
		given.far = at.y if moves.sway.fixed.is_empty() else INF
		for line: Array in moves.sway.fixed:
			var ends := given.duplicate()
			for k in 6:
				ends[["au", "ay", "av", "bu", "by", "bv"][k]] = line[k]
			ends.share = _worked_out("sway", "share", ends)
			given.far = minf(given.far, _worked_out("sway", "line", ends))
		given.rise = _worked_out("sway", "rise", given)
		var hold := _worked_out("afloat", "hold", given)
		var wanted := [_worked_out("sway", "bend", given), absf(given.far - moves.sway.low), moves.afloat.drift * hold, moves.afloat.lift * hold]
		for k in 4:
			if absf(gives[4 * i + k] - wanted[k]) > 0.00001:
				return "at %s the wind is given %s instead of %s" % [at, gives.slice(4 * i, 4 * i + 4), wanted]
	return ""


## A formula of the list by its name, worked out.
static func _worked_out(words: String, name: String, given: Dictionary) -> float:
	var text: String = Plants.catalog()[words].get_slice("`%s = " % name, 1).get_slice("`", 0)
	while "^2" in text:
		var end := text.find("^2")
		var start := end - 1
		if text[start] == ")":
			while text.substr(start, end - start).count("(") != text.substr(start, end - start).count(")"):
				start -= 1
		else:
			while start > 0 and text[start - 1].is_valid_identifier():
				start -= 1
		text = text.left(start) + "pow(%s, 2.0)" % text.substr(start, end - start) + text.substr(end + 2)
	var formula := Expression.new()
	formula.parse(text, PackedStringArray(given.keys()))
	return formula.execute(given.values())


## The sums of a mesh as it goes to the screen, or a String for what is wrong with it. Of a plant with
## copies only the first ``most`` triangles, its boxes.
static func _drawn(mesh: ArrayMesh, unit: float, fine: bool, most: int) -> Variant:
	var sums := {}
	if mesh.get_surface_count() != 1:
		return "%d draws" % mesh.get_surface_count()
	var rows: Array = Plants.catalog().bark.rows.keys()
	# A square of bark in file units.
	var square: float = Plants.catalog().bark.size / Plants.catalog().bark.per_metre / unit
	var arrays := mesh.surface_get_arrays(0)
	var order: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for at in range(0, mini(order.size(), most * 3) if fine else order.size(), 3):
		var points := []
		var corners := []
		var barks := []
		for k in 3:
			corners.append(arrays[Mesh.ARRAY_VERTEX][order[at + k]])
			points.append(Vector3i((corners[k] / unit).round()))
			barks.append(Vector2i((arrays[Mesh.ARRAY_TEX_UV][order[at + k]] * square).round()))
		var normal: Vector3 = arrays[Mesh.ARRAY_NORMAL][order[at]]
		# Godot draws a side from where its corners go round clockwise.
		if (corners[2] - corners[0]).cross(corners[1] - corners[0]).dot(normal) <= 0.0:
			return "a side that looks inwards"
		if (corners[2] - corners[0]).cross(corners[1] - corners[0]).normalized().dot(normal) < 0.999:
			return "a normal that is not its side's"
		var paint: Vector2 = arrays[Mesh.ARRAY_TEX_UV2][order[at]]
		var bark: Variant = null if paint.x < 0.0 else rows[roundi(paint.x)]
		if bark == null:
			barks = [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
		var colour: Color = arrays[Mesh.ARRAY_COLOR][order[at]]
		_add(sums, "%s %.2f %s" % [colour.to_html(false), paint.y, bark], points, normal, barks)
	return sums


## How the test's own piece moves.
static func _moves(file: Dictionary) -> Dictionary:
	var moves := MOVES.duplicate(true)
	if file.id == "?copied":
		moves.sway.fixed = FIXED
	return moves


## The test's own pieces, each put where Plants.mesh looks for it.
static func _own() -> Array:
	return [LEAVED, COPIED].map(func(text: String) -> Dictionary:
		var file: Dictionary = JSON.parse_string(text)
		if Plants.row(file.id).is_empty():
			Plants._rows[file.id] = {"id": file.id, "fine": file.has("forms"), "shapes": [{"id": "one", "stage": "grown"}.merged(_moves(file))]}
			Plants._files[file.id] = file
		return file)


func _built_as_written() -> String:
	for file: Dictionary in _own():
		for colour: String in [""] + file.colours.keys():
			for season: String in [""] + file.seasons.keys():
				for far: bool in [false, true]:
					var mesh := Plants.mesh(file.id, "one", colour, season, far)
					var wrong := _differs(mesh, file, _seen_from(file.shapes[0], far), [colour, season])
					if wrong == "" and season != "gone":
						wrong = _unfinished(mesh, file.has("forms")) + _moved_otherwise(mesh, _moves(file))
					if wrong != "":
						return "%s %s %s%s is not what its file says: %s" % [file.id, colour, season, " far" if far else "", wrong]
					_meshes += 1
	return ""


## The part of a shape that says how it is drawn near or far.
static func _seen_from(shape: Dictionary, far: bool) -> Dictionary:
	return shape.far if far and shape.has("far") else shape


## How a mesh differs from the numbers given for it; "" if it does not.
static func _differs(mesh: ArrayMesh, file: Dictionary, shape: Dictionary, look: Array) -> String:
	var fine: bool = file.has("forms")
	if range(file["keys"].size()).all(func(key: int) -> bool: return _hex(file, key, look[0], look[1]) == null):
		return "" if mesh.get_surface_count() == 0 else "something is there"
	var sides := _box_sides(file, shape, look[0], look[1])
	var got: Variant = _drawn(mesh, file.unit, fine, sides)
	if got is String:
		return got
	if got != _written(file, shape, look[0], look[1]):
		return "its boxes or leaves"
	return _copies_differ(mesh, sides, _copied(file, shape, look[0], look[1])) if fine else ""


## The comparison above has to see a moved corner, another colour, another bark and a missing side.
func _notices_a_difference() -> String:
	var boxes := [
		func(s: Dictionary, _f: Dictionary) -> void: s.boxes[0] -= 1,
		func(s: Dictionary, _f: Dictionary) -> void: s.boxes[7] = int(s.boxes[7]) ^ 1,
		func(s: Dictionary, f: Dictionary) -> void: f["keys"][int(s.boxes[6])].hex = "010203",
		func(s: Dictionary, f: Dictionary) -> void: f["keys"][int(s.boxes[6])].bark = "tin",
	]
	var leaves := [func(s: Dictionary, _f: Dictionary) -> void: s.leaves[4] += 1]
	# The place, an axis, the direction and the light of a copy; a corner's place, direction and light.
	var copies := [1, 5, 13, 16].map(func(i: int) -> Callable: return func(s: Dictionary, _f: Dictionary) -> void: s.copies[i] += 1 + 2 * int(i > 12))
	copies += [2, 5, 8].map(func(i: int) -> Callable: return func(s: Dictionary, f: Dictionary) -> void:
		f.forms[int(s.copies[0])][i] += 3)
	copies.append(func(_s: Dictionary, f: Dictionary) -> void: f["keys"][1].glow += 0.25)
	for wanted: Array in [[LEAVED, false, boxes + leaves], [COPIED, false, boxes + copies], [COPIED, true, boxes + copies]]:
		var file: Dictionary = JSON.parse_string(wanted[0])
		var shape := _seen_from(file.shapes[0], wanted[1])
		var mesh := Plants._build(shape, file, {}, {}, _moves(file))
		var wrong := _differs(mesh, file, shape, ["", ""]) + _moved_otherwise(mesh, _moves(file))
		if wrong != "":
			return "the test's own piece: %s" % wrong
		for i in wanted[2].size():
			var other: Dictionary = shape.duplicate(true)
			var from: Dictionary = file.duplicate(true)
			wanted[2][i].call(other, from)
			if _differs(mesh, from, other, ["", ""]) == "":
				return "change %d to the test's own piece%s goes unnoticed: %s" % [i, " far" if wanted[1] else "", wanted[0]]
		for kind: String in MOVES:
			for number: String in MOVES[kind]:
				var moves := _moves(file)
				if number == "fixed":
					moves.sway.fixed = [] if moves.sway.fixed else FIXED
				else:
					moves[kind][number] += 0.01
				if _moved_otherwise(mesh, moves) == "":
					return "another %s of the test's own piece goes unnoticed" % number
	return ""


## Many of a kind can be one draw only while they share one mesh. All plants of a kind of drawing, near and far, share the finish too,
## no finish takes a place in the renderer's table for each batch, and one that is still differs in the wind alone.
func _shared() -> String:
	var finishes := {}
	if ProjectSettings.get_setting("shader_globals/wind_time").value != 0.0:
		return "the wind clock does not start at 0"
	var wind_code := FileAccess.get_file_as_string("res://plants/plant.gdshaderinc")
	var real_time := RegEx.create_from_string("\\bTIME\\b")
	if "global uniform float wind_time;" not in wind_code or real_time.search(wind_code) != null:
		return "plant.gdshaderinc still depends on real TIME"
	if _own().any(func(file: Dictionary) -> bool: return file.id not in Plants.ids()):
		return "the test's own pieces are not in the list"
	for id: String in Plants.ids():
		var shape: String = Plants.shapes(id)[0]
		var near := Plants.mesh(id, shape).surface_get_material(0) as ShaderMaterial
		if Plants.mesh(id, shape, "", "", true).surface_get_material(0) != near or finishes.get_or_add(Plants.row(id).fine, near) != near:
			return "%s has a finish of its own" % id
		var code := near.shader.code + FileAccess.get_file_as_string("res://plants/plant.gdshaderinc")
		if "instance uniform" in code or "discard" in code:
			return "%s has a finish that costs too much" % id
		var said := {"bark": load(Plants.FOLDER + Plants.catalog().bark.file), "even": Plants.catalog().bark.even, "wind": 1.0}
		var toward: Variant = near.get_shader_parameter("toward")
		if not toward is Vector2 or not toward.is_normalized():
			return "%s has a wind %s that is no direction" % [id, toward]
		for name: String in said:
			var given: Variant = near.get_shader_parameter(name)
			if given == null or given != said[name]:
				return "%s is told %s %s, not %s" % [id, name, given, said[name]]
		var still := Plants.still(Plants.mesh(id, shape, "", "", true))
		if still == null or still.shader != near.shader or still.get_shader_parameter("wind") != null or still.get_shader_parameter("bark") != said.bark or still.get_shader_parameter("even") != said.even:
			return "%s does not stand still" % id
		if id.begins_with("?") and Plants.still(Plants.mesh(id, shape, "", "gone")) != null:
			return "%s is given a finish where nothing of it is there" % id
		if Plants.mesh(id, shape) != Plants.mesh(id, shape):
			return "two callers get two meshes of %s" % id
	return "" if finishes.size() == 2 else "%d finishes" % finishes.size()


## What the catalogue states about the game, asked of the game.
func _game_said() -> String:
	var said := Plants.catalog()
	var pines := range(4).map(func(i: int) -> float: return float(_triangles(Kit.Vegetation.pine(i))))
	var tufts := range(3).map(func(i: int) -> float: return float(_triangles(Kit.Vegetation.meadow(i))))
	if said.today.pine != pines or said.today.meadow != tufts:
		return "today's plants have %s and %s triangles, the list says %s" % [pines, tufts, said.today]
	if not is_equal_approx(said.wall.height, CaveLook.HEIGHT) or absf(said.wall.low - CaveLook.HEIGHT * CaveLook.LOW) > 0.001:
		return "walls below ground are %s and %s high, the list says %s" % [CaveLook.HEIGHT, CaveLook.HEIGHT * CaveLook.LOW, said.wall]
	if not is_equal_approx(said.wall.coping, CaveLook.LEVELS[3]):
		return "the coping begins at %s, the list says %s" % [CaveLook.LEVELS[3], said.wall.coping]
	var places := CaveLook.places()
	for on: String in said.on.wall:
		if on != "house" and (not places.has(on) or places[on].stone != CaveLook.BUILT):
			return "plants may climb %s, which has no masonry in the game" % on
	for on: String in said.on.ground:
		if on not in Menu.GROUNDS:
			return "plants may grow on %s, which the game does not draw" % on
	return ""


static func _triangles(mesh: Mesh) -> int:
	var count := 0
	for surface in mesh.get_surface_count():
		count += mesh.surface_get_array_index_len(surface) / 3 if mesh is ArrayMesh else 0
	return count


## How deep the list says a foot goes is deep enough on every cell the game draws whose corners differ by one
## step, wherever the foot is, and no deeper than it has to be: for what stands, and for what is laid on the
## ground where the game lays grass (kit.gd), which leaves out saddles as the contract does.
func _ground() -> String:
	var step: float = Plants.catalog().ground_step
	for mount: String in ["ground", "turf"]:
		var tried := 0
		var bare := 0
		for mask in range(1, 15):
			var corners := Vector4i(mask & 1, mask >> 1 & 1, mask >> 2 & 1, mask >> 3 & 1)
			var entry := {"corners": corners}
			var middle := Vector3(0.5, Kit.ground_height(entry, step, 0.5, 0.5), 0.5)
			# nw, ne, sw, se.
			var up := Vector3(corners.x + corners.z - corners.y - corners.w, 2.0 / step, corners.x + corners.y - corners.z - corners.w).normalized()
			if mount == "turf" and (up.y <= 0.96 or mask in [6, 9]):
				continue
			var pose := Basis(Quaternion(Vector3.UP, up)) if mount == "turf" else Basis.IDENTITY
			for turn in 72:
				for away: float in [0.05, 0.2, 0.35, 0.5, 0.69]:
					for share: float in [1.0, 0.97]:
						var foot := Basis(Vector3.UP, turn * TAU / 72) * Vector3(away, -away * Plants.catalog().deep[mount] * share, 0.0)
						var at := middle + pose * foot
						if at.x < 0.0 or at.z < 0.0 or at.x > 1.0 or at.z > 1.0:
							continue
						tried += 1
						if at.y > Kit.ground_height(entry, step, at.x, at.z) + 0.00001:
							if share == 1.0:
								return "a foot of what is on %s hangs in the air at %s on corners %s" % [mount, foot, corners]
							bare += 1
		if tried < 4000 or bare == 0:
			return "%d feet on %s were tried and %d hung in the air" % [tried, mount, bare]
	return ""


## The game opens every plant of the list in every look, near and far, and finds as many triangles as the list says.
func _opened() -> String:
	if Plants.catalog().plants.is_empty():
		return "the list has no plant"
	for row: Dictionary in Plants.catalog().plants:
		for shape: Dictionary in row.shapes:
			for far: bool in [false, true]:
				for colour: String in [""] + row.colours.keys():
					for season: String in [""] + row.seasons:
						if Plants.mesh(row.id, shape.id, colour, season, far) == null:
							return "%s %s %s %s does not open" % [row.id, shape.id, colour, season]
						_meshes += 1
				var count := _triangles(Plants.mesh(row.id, shape.id, "", "", far))
				if count != int(shape.triangles_far if far else shape.triangles):
					return "%s %s: %d triangles, the list says %s and %s" % [row.id, shape.id, count, shape.triangles, shape.triangles_far]
	return ""


## Asking for what is not in the list, by a name no plant can have, gives nothing and does not end the game.
func _unknown() -> String:
	return "" if Plants.row("?").is_empty() and not Plants.ids().has("?") else "a plant nobody drew"
