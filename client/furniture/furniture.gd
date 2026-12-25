extends RefCounted
## Furniture and stairs, read from the files tools/art/furniture writes: the list in
## res://furniture/catalog.json and one geometry file a piece. The contract (axes, mounts, cells,
## colours, storeys) is that package's docstring.
##
## Nothing here runs until someone asks for a piece, and a piece reads only its own file. Do not
## preload the list or a piece from a script the game loads at start.

const FOLDER := "res://furniture/"
## v1 model_catalog.gd: faces of nothing metallic or glowing are drawn matte, as item_look.gd does.
const METAL_THRESHOLD := 0.2
const MATTE_ROUGHNESS := 0.95
## Rectangles of different sizes meet along their edges, where the ground can show through as single
## dark pixels. Each one is drawn this much wider, in metres, a twentieth of a pixel at the closest.
const LAP := 0.0002


## The faces that share one finish.
class Part:
	extends RefCounted
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var corners := PackedInt32Array()


## A piece that lies in another one, turned any way: which, where in it, and what its colours are
## multiplied by. tools/art/furniture/loose.py.
class Loose:
	extends RefCounted
	var id: String
	var place: Transform3D
	var shade: float


static var _loose := {}
static var _catalog := {}
static var _rows := {}
static var _meshes := {}
static var _materials := {}


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		_catalog = _read("catalog.json")
		for row: Dictionary in _catalog.pieces:
			_rows[row.id] = row
	return _catalog


static func ids() -> Array:
	catalog()
	return _rows.keys()


## The list's row of a piece, or an empty one for an id it does not have.
static func row(id: String) -> Dictionary:
	catalog()
	return _rows.get(id, {})


## Everything read or built so far; for the check that the game starts without furniture.
static func loaded() -> int:
	return _rows.size() + _meshes.size()


## The piece in one of its colours, its default without one, shared between callers. Null, with an
## error, for an id or a colour the list does not have.
static func mesh(id: String, colour := "") -> ArrayMesh:
	var entry := row(id)
	if entry.is_empty():
		push_error("no furniture called %s" % id)
		return null
	var paint := {}
	if entry.colour != null:
		var chosen: String = colour if colour != "" else str(entry.colour.default)
		if chosen not in entry.colour.choices:
			push_error("%s has no colour %s" % [id, chosen])
			return null
		colour = chosen
		paint = _catalog.colours[entry.colour.table][chosen]["keys"]
	elif colour != "":
		push_error("%s takes no colour" % id)
		return null
	var name := "%s|%s" % [id, colour]
	if not _meshes.has(name):
		_meshes[name] = _build(_read(entry.file), paint)
	return _meshes[name]


## What lies loose in the piece, which `mesh` leaves out: the same few meshes many times over, for the
## caller to draw together with those of the other pieces about.
static func loose(id: String) -> Array[Loose]:
	if not _loose.has(id):
		var found: Array[Loose] = []
		for line: Array in _read(row(id).file).get("loose", []):
			found.append(_lying(line))
		_loose[id] = found
	return _loose[id]


## Where the lid of a piece that opens still hangs (`shut`), or is set down before it (`off`).
static func lid(id: String, how: String) -> Loose:
	return _lying(row(id).lid[how])


static func _lying(line: Array) -> Loose:
	var one := Loose.new()
	one.id = line[0]
	one.place = Transform3D(Basis(Quaternion(line[4], line[5], line[6], line[7]).normalized()), Vector3(line[1], line[2], line[3]))
	one.shade = line[8]
	return one


## The piece's own lamp at its place, or null. The caller adds it beside the mesh.
##
## It burns steadily: how far its energy swings is `light.flicker` in the list, and the caller moves it.
## v1 also let every lamp fade with an attenuation of 1.5 and scaled its energy by the place, the hour and
## the weather (zone_view_3d.gd _make_light); this lamp has Godot's 1.0 and the list's energy.
static func light(id: String) -> OmniLight3D:
	var entry := row(id)
	if entry.is_empty() or entry.light == null:
		return null
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(entry.light.at[0], entry.light.at[1], entry.light.at[2])
	lamp.light_color = Color(str(entry.light.color))
	lamp.light_energy = entry.light.energy
	lamp.omni_range = entry.light.range
	return lamp


static func _read(file: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FOLDER + file))


## One surface for every finish, the colours on the corners; glowing faces one for every colour.
static func _build(data: Dictionary, paint: Dictionary) -> ArrayMesh:
	var origin := Vector3(data.origin[0], data.origin[1], data.origin[2])
	var unit: float = data.unit
	var swatches := []
	for key: Dictionary in data["keys"]:
		swatches.append(key.fixed if key.fixed != null else paint[key.key])
	var parts := {}
	var numbers := PackedInt32Array(data.quads)
	for at in range(0, numbers.size(), 7):
		var swatch: Array = swatches[numbers[at + 6]]
		var glow: float = swatch[3]
		var look := [swatch[1], swatch[2], glow, swatch[0] if glow > 0.0 else "", swatch[4] if swatch.size() > 4 else 1.0]
		if not parts.has(look):
			parts[look] = Part.new()
		_quad(parts[look], numbers, at, Color(str(swatch[0])), origin, unit)
	var built := ArrayMesh.new()
	for look: Array in parts:
		var part: Part = parts[look]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = part.points
		arrays[Mesh.ARRAY_NORMAL] = part.normals
		arrays[Mesh.ARRAY_COLOR] = part.colours
		arrays[Mesh.ARRAY_INDEX] = part.corners
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		built.surface_set_material(built.get_surface_count() - 1, _material(look))
	return built


static func _quad(part: Part, numbers: PackedInt32Array, at: int, colour: Color, origin: Vector3, unit: float) -> void:
	var face := numbers[at]
	var axis := face / 2
	var forward := face % 2 == 0
	var u := Vector3.ZERO
	var v := Vector3.ZERO
	var normal := Vector3.ZERO
	u[(axis + 1) % 3] = unit
	v[(axis + 2) % 3] = unit
	normal[axis] = 1.0 if forward else -1.0
	var corner := origin + u * numbers[at + 2] + v * numbers[at + 3]
	corner[axis] += numbers[at + 1] * unit
	var first := part.points.size()
	corner -= (u + v) / unit * LAP
	u *= numbers[at + 4] + 2.0 * LAP / unit
	v *= numbers[at + 5] + 2.0 * LAP / unit
	part.points.append_array([corner, corner + u, corner + u + v, corner + v])
	part.normals.append_array([normal, normal, normal, normal])
	part.colours.append_array([colour, colour, colour, colour])
	# Godot draws clockwise faces.
	var order := [0, 2, 1, 0, 3, 2] if forward else [0, 1, 2, 0, 2, 3]
	for step: int in order:
		part.corners.append(first + step)


static func _material(look: Array) -> StandardMaterial3D:
	if not _materials.has(look):
		var made := StandardMaterial3D.new()
		made.metallic = look[0]
		made.roughness = look[1]
		if look[2] > 0.0:
			made.albedo_color = Color(str(look[3]))
			made.emission_enabled = true
			made.emission = made.albedo_color
			made.emission_energy_multiplier = look[2]
		else:
			made.vertex_color_use_as_albedo = true
			made.vertex_color_is_srgb = true
			if look[0] < METAL_THRESHOLD:
				made.roughness = maxf(look[1], MATTE_ROUGHNESS)
				made.metallic_specular = 0.05
				made.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			if look[4] < 1.0:
				# Water that lies as a film: it shines, unlike all that is dry.
				made.albedo_color.a = look[4]
				made.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				made.roughness = look[1]
				made.metallic_specular = 0.35
				made.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		_materials[look] = made
	return _materials[look]
