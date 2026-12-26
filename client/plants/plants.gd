extends RefCounted
## Plants, read from the files tools/art/plants writes: the list in res://plants/catalog.json and
## one file a plant. The contract (axes, mounts, looks, wind) is that package's docstring.
##
## A mesh is one draw, and many of a kind are one draw: put the shared mesh into a MultiMesh as
## v1_look/kit.gd does with the pines and the grass. A shape has a near and a far mesh with one
## outline and one material: show the far one from far_from() metres from the eye on, the same for every plant. The wind moves both:
## override the material with still(mesh) where the land is only remembered. All plants share two materials, one for
## those the list's row calls fine and one for the others. No material here has an instance uniform, which would
## take a place in a small table for every batch.
##
## For a second material that is to draw the same plant (see-through, memory):
## - COLOR.rgb is the colour in sRGB. UV is the place in the bark, in squares of it. UV2.x is the bark's
##   row in the picture, below 0 for none; UV2.y is the light it gives as a multiple of its colour.
## - Where the list's row says fine, a leaf is one face for both its sides: cull nothing, and take NORMAL
##   as it is on both. The game's see-through and memory layers (see_through/own_look.gd) do.
## - The wind (blown() in plant.gdshaderinc) reads the vertex in the plant's own space, whose origin is its
##   foot, MODEL_MATRIX, the global wind_time, the uniforms wind and toward, and CUSTOM0, which give() makes of the shape's numbers
##   in the list. With the same and the same matrix a leaf moves the same; vertices moved into another space do not,
##   nor does a point put between two of them, unless it goes where the edge it lies on goes.
##
## Nothing here runs until someone asks for a plant, and a plant reads only its own file. Do not
## preload the list or a plant from a script the game loads at start.

const FOLDER := "res://plants/"
## A box's corners by its sides, +x -x +y -y +z -z: 1 takes the higher end of an axis. Clockwise
## from outside, which is Godot's front.
const SIDES := [
	[Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(1, 1, 0)],
	[Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(0, 0, 1)],
	[Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)],
	[Vector3(0, 0, 0), Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(1, 0, 0)],
	[Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 0, 1)],
	[Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)],
]
const OUTLOOK: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]
## Where the wind goes. One direction for all, so that a wood sways together.
const TOWARD := Vector2(0.829, 0.5593)
## The wind's clock starts over after this long [s], before its numbers grow coarse (as water.gd).
## Every frequency in plant.gdshaderinc is a multiple of 0.002 rad/s, so all waves close every 1000 * PI s.
const WIND_ROUND := 4000.0 * PI

static var wind_time := 0.0
static var _catalog := {}
static var _rows := {}
static var _files := {}
static var _meshes := {}
static var _far_of := {}
static var _finishes := {}


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		_catalog = _read("catalog.json")
		for row: Dictionary in _catalog.plants:
			_rows[row.id] = row
	return _catalog


static func ids() -> Array:
	catalog()
	return _rows.keys()


## The list's row of a plant, or an empty one for an id it does not have.
static func row(id: String) -> Dictionary:
	catalog()
	return _rows.get(id, {})


## From how many metres from the eye on a plant is drawn by its far mesh.
static func far_from() -> float:
	return catalog().far.from


## Everything read or built so far; for the check that the game starts without plants.
static func loaded() -> int:
	return _rows.size() + _files.size() + _meshes.size()


## Tells all plant shaders what time [s] their wind is at.
static func set_wind_time(seconds: float) -> void:
	var now := fposmod(seconds, WIND_ROUND)
	if now != wind_time:
		wind_time = now
		RenderingServer.global_shader_parameter_set(&"wind_time", wind_time)


## The names of a plant's shapes, all or those of one stage.
static func shapes(id: String, stage := "") -> Array:
	return row(id).shapes.filter(func(shape: Dictionary) -> bool: return stage == "" or shape.stage == stage) \
			.map(func(shape: Dictionary) -> String: return shape.id)


## One shape in a colour and a season, shared between callers; its own colours without them. Null,
## with an error, for what the list does not have.
## A shape without a far mesh of its own is the same near and far. In a look that leaves all of it out, as
## an annual's winter may, the mesh has no surface.
static func mesh(id: String, shape: String, colour := "", season := "", far := false) -> ArrayMesh:
	if row(id).is_empty():
		push_error("no plant called %s" % id)
		return null
	far = far and row(id).fine
	var name := "|".join([id, shape, colour, season, "far" if far else ""])
	if _meshes.has(name):
		return _meshes[name]
	if not _files.has(id):
		_files[id] = _read(row(id).file)
	var file: Dictionary = _files[id]
	var drawn := {}
	for each: Dictionary in file.shapes:
		if each.id == shape:
			drawn = each
	if drawn.is_empty() or (colour != "" and colour not in file.colours) or (season != "" and season not in file.seasons):
		push_error("%s has no %s" % [id, name])
		return null
	var moves: Dictionary = row(id).shapes.filter(func(each: Dictionary) -> bool: return each.id == shape)[0]
	var built := _build(drawn.get("far", drawn) if far else drawn, file, file.colours.get(colour, {}), file.seasons.get(season, {}), moves)
	if built.get_surface_count() > 0:
		built.surface_set_material(0, _finish(row(id).fine))
	if not far and row(id).fine and drawn.has("far"):
		_far_of[built] = [id, shape, colour, season]
	_meshes[name] = built
	return built


## The far mesh for a near plant mesh from mesh(), or null if the shape has none.
static func far_of(plant: Mesh) -> ArrayMesh:
	if not _far_of.has(plant):
		return null
	var args: Array = _far_of[plant]
	return mesh(args[0], args[1], args[2], args[3], true)


## The finish of a plant's mesh in still air, shared between callers, to lay over its own. Null for a
## mesh that is not of these plants, or is empty.
static func still(plant: Mesh) -> ShaderMaterial:
	var own: Material = null if plant.get_surface_count() == 0 else plant.surface_get_material(0)
	for fine: bool in [false, true]:
		if own != null and own == _finishes.get([fine, true]):
			return _finish(fine, false)
	return null


## How far a corner of a shape goes in the wind and on water, by the list's numbers for it: what blown() in
## plant.gdshaderinc reads in CUSTOM0. ``moves`` is the shape's row.
static func give(at: Vector3, moves: Dictionary) -> Color:
	var found := Color(0.0, 0.0, 0.0, 0.0)
	if moves.sway != null:
		var sway: Dictionary = moves.sway
		var far := at.y
		if not sway.fixed.is_empty():
			# It hangs on poles or wires that stand still, and counts from the nearest.
			far = INF
			for line: Array in sway.fixed:
				far = minf(far, at.distance_to(Geometry3D.get_closest_point_to_segment(at, Vector3(line[0], line[1], line[2]), Vector3(line[3], line[4], line[5]))))
		found.r = sway.reach * maxf(0.0, (far - sway.low) / (sway.high - sway.low)) ** 2 + sway.tips * ((at.x * at.x + at.z * at.z) / sway.out ** 2) ** 2
		found.g = absf(far - sway.low)
	if moves.afloat != null:
		var hold := clampf(minf(1.0 + at.y / moves.afloat.deep, 2.0 - at.y / moves.afloat.top), 0.0, 1.0)
		found.b = moves.afloat.drift * hold
		found.a = moves.afloat.lift * hold
	return found


static func _read(file: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FOLDER + file))


static func _build(drawn: Dictionary, file: Dictionary, colour: Dictionary, season: Dictionary, moves: Dictionary) -> ArrayMesh:
	var unit: float = file.unit
	var square: float = catalog().bark.per_metre / catalog().bark.size
	var rows: Array = catalog().bark.rows.keys()
	var paints := []
	for key: Dictionary in file["keys"]:
		var hex: Variant = season.get(key.key, colour.get(key.key, key.hex))
		paints.append(null if hex == null else [Color(str(hex)), Vector2(rows.find(key.bark), key.glow)])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray()
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
	arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array()
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	var numbers := PackedInt32Array(drawn.boxes)
	for at in range(0, numbers.size(), 8):
		var paint: Variant = paints[numbers[at + 6]]
		if paint == null:
			continue
		var low := Vector3(numbers[at], numbers[at + 1], numbers[at + 2]) * unit
		var span := Vector3(numbers[at + 3], numbers[at + 4], numbers[at + 5]) * unit - low
		var grain := grain_axis(span)
		for side in 6:
			if numbers[at + 7] & (1 << side):
				var corners: Array = SIDES[side].map(func(c: Vector3) -> Vector3: return low + c * span)
				var ways := [0, 1, 2]
				ways.erase(side / 2)
				if ways[0] == grain:
					ways.reverse()
				_face(arrays, paint, corners, OUTLOOK[side],
						corners.map(func(c: Vector3) -> Vector2: return Vector2(c[ways[0]], c[ways[1]]) * square))
	numbers = PackedInt32Array(drawn.get("leaves", []))
	for at in range(0, numbers.size(), 10):
		var paint: Variant = paints[numbers[at + 9]]
		if paint == null:
			continue
		var bare := [paint[0], Vector2(-1.0, paint[1].y)]
		var a := Vector3(numbers[at], numbers[at + 1], numbers[at + 2]) * unit
		var b := Vector3(numbers[at + 3], numbers[at + 4], numbers[at + 5]) * unit
		var c := Vector3(numbers[at + 6], numbers[at + 7], numbers[at + 8]) * unit
		var normal := (c - a).cross(b - a).normalized()
		_face(arrays, bare, [a, b, c], normal, [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
		_face(arrays, bare, [b, a, c], -normal, [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	if drawn.has("copies"):
		_put_copies(arrays, PackedInt32Array(drawn.copies), file, file.forms.map(func(form: Array) -> Dictionary:
				return _form(PackedInt32Array(form), file, paints)))
	var built := ArrayMesh.new()
	if not arrays[Mesh.ARRAY_INDEX].is_empty():
		var gives := PackedFloat32Array()
		for at: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			var one := give(at, moves)
			gives.append_array([one.r, one.g, one.b, one.a])
		arrays[Mesh.ARRAY_CUSTOM0] = gives
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return built


## A form's corners as a mesh has them, about its own origin, without what this look leaves out.
static func _form(numbers: PackedInt32Array, file: Dictionary, paints: Array) -> Dictionary:
	var made := {"places": PackedVector3Array(), "ways": PackedVector3Array(), "tones": PackedColorArray(), "glows": PackedVector2Array(), "order": PackedInt32Array(), "round": false}
	var at := 0
	while at < numbers.size():
		var count := numbers[at]
		var paint: Variant = paints[numbers[at + 1]]
		at += 2
		if paint != null:
			var first: int = made.places.size()
			for i in count:
				var n := numbers.slice(at + i * 7, at + i * 7 + 7)
				made.places.append(Vector3(n[0], n[1], n[2]) * float(file.part))
				made.ways.append(Vector3(n[3], n[4], n[5]) * float(file.turn))
				made.round = made.round or n[3] != 0 or n[4] != 0 or n[5] != 0
				made.tones.append(Color(paint[0] * (n[6] * float(file.turn)), 1.0))
				made.glows.append(Vector2(-1.0, paint[1].y))
				if i > 1:
					made.order.append_array([first, first + i - 1, first + i])
		at += count * 7
	return made


static func _put_copies(arrays: Array, numbers: PackedInt32Array, file: Dictionary, forms: Array) -> void:
	for at in range(0, numbers.size(), 17):
		var form: Dictionary = forms[numbers[at]]
		var count: int = form.places.size()
		if count == 0:
			continue
		var n := numbers.slice(at, at + 17)
		var axes := Basis(Vector3(n[4], n[5], n[6]), Vector3(n[7], n[8], n[9]), Vector3(n[10], n[11], n[12]))
		var way: Vector3 = Vector3(n[13], n[14], n[15]) * float(file.turn)
		var unit: float = file.unit
		var first: int = arrays[Mesh.ARRAY_VERTEX].size()
		arrays[Mesh.ARRAY_VERTEX].append_array(Transform3D(Basis(axes.x * unit, axes.y * unit, axes.z * unit), Vector3(n[1], n[2], n[3]) * unit) * form.places)
		var ways := PackedVector3Array()
		if form.round:
			var turned := Basis(axes.x.normalized(), axes.y.normalized(), axes.z.normalized())
			for local: Vector3 in form.ways:
				ways.append((way + turned * local).normalized())
		else:
			ways.resize(count)
			ways.fill(way.normalized())
		arrays[Mesh.ARRAY_NORMAL].append_array(ways)
		var light: float = n[16] * file.turn
		for tone: Color in form.tones:
			arrays[Mesh.ARRAY_COLOR].append(Color(tone * light, 1.0).clamp())
		var bare := PackedVector2Array()
		bare.resize(count)
		arrays[Mesh.ARRAY_TEX_UV].append_array(bare)
		arrays[Mesh.ARRAY_TEX_UV2].append_array(form.glows)
		for i: int in form.order:
			arrays[Mesh.ARRAY_INDEX].append(first + i)


## Which axis the grain of a box runs along: up, but along a box that lies.
static func grain_axis(span: Vector3) -> int:
	if maxf(span.x, span.z) <= 3.0 * span.y:
		return 1
	return 0 if span.x >= span.z else 2


static func _face(arrays: Array, paint: Array, corners: Array, normal: Vector3, places: Array) -> void:
	var first: int = arrays[Mesh.ARRAY_VERTEX].size()
	for i in corners.size():
		arrays[Mesh.ARRAY_VERTEX].append(corners[i])
		arrays[Mesh.ARRAY_NORMAL].append(normal)
		arrays[Mesh.ARRAY_COLOR].append(paint[0])
		arrays[Mesh.ARRAY_TEX_UV].append(places[i])
		arrays[Mesh.ARRAY_TEX_UV2].append(paint[1])
	for i in range(1, corners.size() - 1):
		arrays[Mesh.ARRAY_INDEX].append_array([first, first + i, first + i + 1])


## The finish of the plants with fine parts, or of the others, in the wind or in still air.
static func _finish(fine: bool, sways := true) -> ShaderMaterial:
	if not _finishes.has([fine, sways]):
		var made := ShaderMaterial.new()
		made.shader = preload("res://plants/plant_fine.gdshader") if fine else preload("res://plants/plant.gdshader")
		made.set_shader_parameter("bark", load(FOLDER + catalog().bark.file))
		made.set_shader_parameter("even", catalog().bark.even)
		if sways:
			made.set_shader_parameter("wind", 1.0)
			made.set_shader_parameter("toward", TOWARD.normalized())
		_finishes[[fine, sways]] = made
	return _finishes[[fine, sways]]
