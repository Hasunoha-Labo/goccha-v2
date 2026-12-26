extends SceneTree
## The outsides of buildings as the game joins them: the same placements and default looks as the
## reference in Python (plans.json), refusals with a reason, meshes that face outwards, and nothing of
## it read by a game that shows no such building.

const EXTERIOR := "res://exterior/exterior.gd"
const PLAN := "res://exterior/exterior_plan.gd"
const FONT := "res://assets/MPLUSRounded1c-Medium.ttf"
const GAME := "res://explore/explore.tscn"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure: String = await _a_land_without_a_town_goes_without_it()
	for check: Callable in [_plans, _looks, _damaged, _refusals, _meshes, _outside, _names]:
		if failure == "":
			failure = check.call()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _a_land_without_a_town_goes_without_it() -> String:
	var game: Node3D = load(GAME).instantiate()
	# The game's own land begins in sight of a town.
	game.world = GocchaExplore.frontier(7)
	root.add_child(game)
	for i in 3:
		await process_frame
	var reached := ResourceLoader.has_cached(EXTERIOR) or ResourceLoader.has_cached(PLAN)
	game.queue_free()
	await process_frame
	if reached:
		return "starting the game loaded the outsides of buildings"
	if load(EXTERIOR).loaded() != 0:
		return "the outsides of buildings were read before anyone asked"
	return ""


func _samples() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://exterior/tests/plans.json"))


func _plans() -> String:
	var plans: Array = _samples().plans
	for i in plans.size():
		var lines := _lines(plans[i][0])
		if lines.size() != int(plans[i][1]) or "\n".join(lines).sha256_text() != plans[i][2]:
			return "building %d of plans.json is joined differently: %d parts for %d" % [i, lines.size(), plans[i][1]]
		if not load(EXTERIOR).refusals(plans[i][0]).is_empty():
			return "building %d of plans.json is refused" % i
	print("buildings compared: %d" % plans.size())
	return "" if plans.size() > 30 else "too few buildings to compare"


func _lines(building: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	for p: Array in load(PLAN).assemble(building, load(EXTERIOR).catalog()):
		lines.append("%s %d %d %d %d %d %s %d" % [p[0], p[1].x, p[1].y, p[1].z, p[2], p[3], p[4], p[5]])
	lines.sort()
	return lines


## The default looks are the reference's, and what one building does to its look stays its own.
func _looks() -> String:
	var exterior: GDScript = load(EXTERIOR)
	for entry: Array in _samples().looks:
		var look: Dictionary = exterior.look(entry[0], int(entry[1]))
		if look != entry[2]:
			return "%s %d has another look" % [entry[0], entry[1]]
		for field: String in look:
			if look[field] is Array:
				look[field].append("spoilt")
		look.clear()
		if exterior.look(entry[0], int(entry[1])) != entry[2]:
			return "%s %d: changing a look changed the next one" % [entry[0], entry[1]]
	return ""


## Odd and broken input: refused in the reference's words, or read as it reads it. Numbers come from JSON
## as 3.0; a look built in the game may hold 3.
func _damaged() -> String:
	var cases: Array = _samples().damaged
	var refused := 0
	for i in cases.size():
		for whole: bool in [false, true]:
			var building: Dictionary = _meant(cases[i][0], whole)
			var wrong: PackedStringArray = load(EXTERIOR).refusals(building)
			if wrong != PackedStringArray(cases[i][1]):
				return "damaged building %d: %s for %s in %s" % [i, wrong, cases[i][1], building]
			if wrong.is_empty() and "\n".join(_lines(building)).sha256_text() != cases[i][2]:
				return "damaged building %d is joined differently: %s" % [i, building]
			refused += int(not wrong.is_empty() and not whole)
	print("damaged buildings compared: %d, refused: %d" % [cases.size(), refused])
	return "" if refused > 300 and cases.size() - refused > 20 else "too few damaged buildings"


func _meant(value: Variant, whole: bool) -> Variant:
	if value is Dictionary:
		var found := {}
		for key: String in value:
			found[key] = _meant(value[key], whole)
		return found
	if value is Array:
		return value.map(func(one: Variant) -> Variant: return _meant(one, whole))
	if value is String and value.begins_with("@"):
		return {"@nan": NAN, "@inf": INF, "@-inf": -INF}[value]
	return int(value) if whole and value is float and absf(value) < 1e9 and value == floorf(value) else value


func _refusals() -> String:
	var rows := {"rows": ["###", "#.#", "#d#"]}
	for case: Array in [
		[{"cover": "gold_leaf"}, "look.cover: there is no gold_leaf"],
		[{"hat": "red"}, "look.hat is not a field"],
		[{"walls": "frame"}, "look.walls is not a list"],
		[{"own": [{"storey": 0, "at": [1, 2], "cover": "tile"}]}, "look.own 0: cover is not a choice for this place"],
		[{"own": [{"chimney": 0, "stack": "gun"}]}, "look.own 0.stack: there is no gun"],
	]:
		var found: PackedStringArray = load(EXTERIOR).refusals({"storeys": [rows], "look": case[0]})
		if found != PackedStringArray([case[1]]):
			return "%s was answered with %s" % [case[0], found]
	if load(EXTERIOR).refusals({"storeys": [{"rows": ["##"]}, {"rows": ["###"]}]}).is_empty():
		return "an upper storey may reach past the lower one"
	return ""


func _meshes() -> String:
	var exterior: GDScript = load(EXTERIOR)
	var building := {"storeys": [{"rows": ["#w#w#", "w...#", "##d##"]}, {"rows": ["#w#", "#w#"]}], "look": exterior.look("inn", 3)}
	var built: Dictionary = exterior.meshes(building)
	if not built.has([0, "wall", 0]) or not built.has([0, "roof", -1]) or not built.has([1, "top", -1]):
		return "the meshes are not parted by storey, layer and side: %s" % [built.keys()]
	var faces := 0
	for group: Array in built:
		var mesh: ArrayMesh = built[group]
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			for at in range(0, corners.size(), 3):
				var a := points[corners[at]]
				var out := (points[corners[at + 2]] - a).cross(points[corners[at + 1]] - a).normalized()
				if out.dot(normals[corners[at]]) < 0.99:
					return "a face of %s is drawn inside out" % [group]
				faces += 1
	return "" if faces > 5000 else "only %d faces" % faces


## The outside leaves out only what lies against another part, and the shadow lies within the building.
func _outside() -> String:
	var exterior: GDScript = load(EXTERIOR)
	for use: String in ["inn", "house", "guildhall"]:
		var building := {"storeys": [{"rows": ["#w#", "w.#", "#d#"]}, {"rows": ["#w#", "###"]}], "look": exterior.look(use, 3)}
		var placements: Array = load(PLAN).assemble(building, exterior.catalog())
		var filled := {}
		for placement: Array in placements:
			for face: Array in _unit_faces(exterior, placement):
				filled[face] = true
		var covered: Array = exterior._covered(placements)
		var open := {}
		var kept := 0
		var left := 0
		for i in placements.size():
			var numbers: PackedInt32Array = exterior._rectangles(placements[i][0], placements[i][2])
			for at in range(0, numbers.size(), 7):
				var hidden := _faces_of(numbers, at, placements[i][1]).all(func(face: Array) -> bool:
						return filled.has([face[0] ^ 1, face[1]]))
				if hidden != covered[i].has(at):
					return "%s: rectangle %d of %s is %s" % [use, at / 7, placements[i][0], "left in" if hidden else "left out"]
				kept += int(not hidden)
				left += int(hidden)
				if not hidden:
					for face: Array in _faces_of(numbers, at, placements[i][1]):
						open[face] = true
		var stand: Node3D = exterior.outside(building)
		var faces := 0
		var drawn := {}
		var bounds := AABB()
		for face in 6:
			var seen: ArrayMesh = stand.bodies[face].mesh
			bounds = seen.get_aabb() if face == 0 else bounds.merge(seen.get_aabb())
			for surface in seen.get_surface_count():
				faces += seen.surface_get_array_index_len(surface) / 6
				var arrays := seen.surface_get_arrays(surface)
				for face_: Array in _drawn_faces(arrays, face, exterior.catalog().unit):
					if drawn.has(face_):
						stand.free()
						return "%s: voxel side %s is drawn twice" % [use, face_]
					drawn[face_] = true
				for normal: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
					if normal[face / 2] != (1.0 if face % 2 == 0 else -1.0):
						return "a face that looks %s is with those that look %d" % [normal, face]
		var shade: ArrayMesh = stand.shade.mesh
		var within := bounds.grow(0.001).encloses(shade.get_aabb())
		var size: int = shade.surface_get_array_index_len(0) / 6
		stand.free()
		if drawn != open:
			return "%s: joining changed what is drawn: %d sides of voxels for %d" % [use, drawn.size(), open.size()]
		if faces * 10 > kept * 9 or left * 6 < kept or size * 3 > kept or not within:
			return "%s: %d drawn of %d, %d left out, %d cast the shadow, within: %s" % [use, faces, kept, left, size, within]
	return ""


func _unit_faces(exterior: GDScript, placement: Array) -> Array:
	var numbers: PackedInt32Array = exterior._rectangles(placement[0], placement[2])
	var found := []
	for at in range(0, numbers.size(), 7):
		found.append_array(_faces_of(numbers, at, placement[1]))
	return found


## [face, place] of each voxel's side in the rectangles of a surface, as _faces_of has them.
func _drawn_faces(arrays: Array, face: int, unit: float) -> Array:
	var axis := face / 2
	var found := []
	for at in range(0, arrays[Mesh.ARRAY_INDEX].size(), 6):
		var box := AABB(arrays[Mesh.ARRAY_VERTEX][arrays[Mesh.ARRAY_INDEX][at]], Vector3.ZERO)
		for corner in range(1, 6):
			box = box.expand(arrays[Mesh.ARRAY_VERTEX][arrays[Mesh.ARRAY_INDEX][at + corner]])
		var low := Vector3i((box.position / unit).round())
		var size := Vector3i((box.end / unit).round()) - low
		found.append_array(_faces_of(PackedInt32Array([face, low[axis], low[(axis + 1) % 3], low[(axis + 2) % 3], size[(axis + 1) % 3], size[(axis + 2) % 3]]), 0, Vector3i.ZERO))
	return found


## [face, place] of each voxel's side in a rectangle.
func _faces_of(numbers: PackedInt32Array, at: int, origin: Vector3i) -> Array:
	var axis := numbers[at] / 2
	var found := []
	for i in numbers[at + 4]:
		for j in numbers[at + 5]:
			var place := origin
			place[axis] += numbers[at + 1]
			place[(axis + 1) % 3] += numbers[at + 2] + i
			place[(axis + 2) % 3] += numbers[at + 3] + j
			found.append([numbers[at], place])
	return found


func _names() -> String:
	var catalog: Dictionary = load(EXTERIOR).catalog()
	var font: FontFile = load(FONT)
	var words: Array = catalog.groups.values() + catalog.pictures.values()
	for field: String in catalog.look:
		words.append(catalog.look[field].name_ja)
		if catalog.look[field].choices is Dictionary:
			words.append_array(catalog.look[field].choices.values())
	for kind: String in catalog.choices:
		words.append_array(catalog.choices[kind].values())
	for name: String in catalog.colours:
		words.append(catalog.colours[name].name_ja)
	for use: String in catalog.trades:
		words.append(catalog.trades[use].name_ja)
	for clash: Dictionary in catalog.clashes:
		words.append(clash.reason_ja)
	for word: String in words:
		for letter in word:
			if not font.has_char(letter.unicode_at(0)):
				return "%s: the game's font has no %s" % [word, letter]
	return ""
