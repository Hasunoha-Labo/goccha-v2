extends RefCounted
## Creatures that are not enemies, read from the files tools/art/wildlife writes: the list in
## res://wildlife/catalog.json and one body with its motions a file. The contract (axes, joints,
## colours, motions) is that package's docstring.
##
## This gives a body in one of its coats and nothing more. What it plays, when, and how it passes
## from one motion to another is for whoever shows creatures. Nothing here runs until someone asks,
## and a body reads only its own file.

const FOLDER := "res://wildlife/"

static var _catalog := {}
static var _kinds := {}
static var _paints := {}


static func catalog() -> Dictionary:
	if _catalog.is_empty():
		_catalog = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + "catalog.json"))
		for row: Dictionary in _catalog.kinds:
			_kinds[row.id] = row
	return _catalog


static func ids() -> Array:
	catalog()
	return _kinds.keys()


## The list's row of a kind, or an empty one for an id it does not have.
static func kind(id: String) -> Dictionary:
	catalog()
	return _kinds.get(id, {})


## What the list says of one body of a kind, or an empty one: its size, files, motions and cost.
static func row(id: String, stage := "adult") -> Dictionary:
	for one: Dictionary in kind(id).get("bodies", []):
		if one.stage == stage:
			return one
	return {}


## A new body in one of its kind's coats, the first of its own (`coats` in its row) without one, standing as its file rests. Bodies of a
## coat share their meshes and paints. Null, with an error, for what the list does not have.
static func body(id: String, stage := "adult", coat := "") -> Node3D:
	var entry := row(id, stage)
	if entry.is_empty():
		push_error("no creature called %s, %s" % [id, stage])
		return null
	var coats: Dictionary = kind(id).coats
	if coat != "" and not coats.has(coat):
		push_error("%s has no coat %s" % [id, coat])
		return null
	var made: Node3D = (load(FOLDER + str(entry.file)) as PackedScene).instantiate()
	if coat != "" and coat != entry.coats[0]:
		for mesh: MeshInstance3D in made.find_children("*", "MeshInstance3D", true, false):
			for surface in mesh.mesh.get_surface_count():
				mesh.set_surface_override_material(surface, _paint(mesh.mesh.surface_get_material(surface), coats[coat].colours))
	return made


## The surface's own paint in the coat's colour for it: everything but the colour stays the body's.
static func _paint(own: BaseMaterial3D, colours: Dictionary) -> BaseMaterial3D:
	var colour := Color(str(colours[own.resource_name.trim_prefix("vox_")]))
	var look := [own.get_rid(), colour]
	if not _paints.has(look):
		var made: BaseMaterial3D = own.duplicate()
		made.albedo_color = colour
		if made.emission_enabled:
			made.emission = colour
		_paints[look] = made
	return _paints[look]
