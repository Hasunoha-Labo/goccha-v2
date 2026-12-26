extends RefCounted
## The shared look of an item, chosen only by what an observation's row tells of it: its public
## appearance key (#156) and, once its observer knows it, its material (#138). Never pass a name
## or anything else. An empty or unlisted key has no model; callers draw their anonymous form.
##
## Ground items rest the way v1 laid them (floor_items.gd at 97d5acbc): the thinnest side up,
## on the ground. They keep the model's own size and proportions; v1's common footprint, which
## blew small items up and shrank long ones, is not applied. mesh() is already at its
## human-relative size (#138, HumanScale), so other views (bag, held gear) take it with their
## own placement and never scale it again.

const BrokenLook := preload("res://explore/broken_look.gd")
const BrokenShape := preload("res://explore/broken_shape.gd")
const HumanScale := preload("res://explore/human_scale.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")

## Public appearance key -> v1 model, copied byte for byte (provenance/p1/manifest.json).
const MODELS: Dictionary[String, String] = {
	# The hand-held weapons are drawn in v2 (tools/art/weapons.py).
	"sword": "res://assets/v2/props/sword.glb",
	"spear": "res://assets/v2/props/spear.glb",
	"dagger": "res://assets/v2/props/dagger.glb",
	"great_sword": "res://assets/v2/props/great_sword.glb",
	"hatchet": "res://assets/v2/props/hatchet.glb",
	"battle_axe": "res://assets/v2/props/battle_axe.glb",
	"mace": "res://assets/v2/props/mace.glb",
	"war_hammer": "res://assets/v2/props/war_hammer.glb",
	"halberd": "res://assets/v2/props/halberd.glb",
	"scale_armor": "res://assets/v1/props/item_scale_armor.glb",
	"silver_ring": "res://assets/v1/props/item_silver_ring.glb",
	"stone_chunk": "res://assets/v1/props/item_stone_chunk.glb",
	# A scrap of any material is a cut sheet of it, coloured as that material (SCRAP_MODELS).
	"chitin_scrap": "res://assets/v1/props/item_leather_hide.glb",
	"leather_scrap": "res://assets/v1/props/item_leather_hide.glb",
	"salve": "res://assets/v1/props/item_herb_salve.glb",
	"travel_ration": "res://assets/v1/props/item_travel_ration.glb",
	"repair_kit": "res://assets/v2/props/repair_kit.glb",
	"scroll_identify": "res://assets/v1/props/item_scroll_identify.glb",
	# v2's chest guard has no v1 item; v1's plate cuirass (板金の胸甲) is the same kind of piece.
	"vest": "res://assets/v1/props/item_plate_cuirass.glb",
}
## Keys whose carried item v1 never had, built here in v1's voxel style. v1's prop_grindstone is
## a workshop wheel and its stone_chunk is building stone, so neither stands for a whetstone.
const FORMS: Array[String] = ["whetstone", "raw_meat"]
## v1 painted mat_* surfaces in a material's colour and finish. A piece whose material its
## observer has not been told is drawn as this one: every weapon and armour as iron, so that none
## gives itself away (#138), and anything else as v1 drew it.
const BASE: Dictionary[String, String] = {
	"sword": "iron",
	"spear": "iron",
	"dagger": "iron",
	"great_sword": "iron",
	"hatchet": "iron",
	"battle_axe": "iron",
	"mace": "iron",
	"war_hammer": "iron",
	"halberd": "iron",
	"scale_armor": "iron",
	"vest": "iron",
	"silver_ring": "silver",
	"stone_chunk": "stone",
	"chitin_scrap": "chitin",
	"leather_scrap": "leather",
	"scroll_identify": "paper",
	"whetstone": "stone",
}
## The greys of v1's mat_primary_d, mat_primary and mat_primary_l, which take a look's three
## colours, and how much brighter v1 made its accents.
const DARK := 0.6637
const MIDDLE := 0.8635
const BRIGHT := 0.9804
const TRIM := 1.07
## v1 model_catalog.gd: non-metal voxel faces are drawn matte.
const METAL_THRESHOLD := 0.2
const MATTE_ROUGHNESS := 0.95
## v1's voxel pitch (1/32 tile) and its untinted mat_* greys, linear as v1's GLBs store them.
const PITCH := 1.0 / 32.0
const GREYS: Dictionary[String, float] = {
	"mat_primary_matte_l": 0.87, "mat_primary_matte": 0.72, "mat_primary_matte_d": 0.4,
	"mat_secondary_matte": 0.49, "mat_secondary_matte_d": 0.26,
}

static var _shapes: Dictionary[String, Mesh] = {}
static var _meshes: Dictionary[String, Mesh] = {}


## The modelled key of an observation row, or "" when the row has no appearance, a value that
## is not a String, or a key without a model. Nothing else in the row is read.
static func public_key(row: Dictionary) -> String:
	var look: Variant = row.get("appearance")
	return look if look is String and has_model(look) else ""


## The material an observation row tells of, or "" where its observer does not know it. A row
## that says it is unidentified tells of none, whatever else it carries.
static func public_material(row: Dictionary) -> String:
	var material: Variant = row.get("material")
	return material if material is String and row.get("identified", true) == true else ""


static func has_model(appearance: String) -> bool:
	return MODELS.has(appearance) or FORMS.has(appearance)


## Whether an observation row tells of a broken piece, under the same rule.
static func public_broken(row: Dictionary) -> bool:
	var left: Variant = row.get("durability")
	return left is Dictionary and left.get("condition") == "broken" and row.get("identified", true) == true


## The painted mesh for a key and what public_material() and public_broken() tell of the same row,
## shared between callers, or null when the key has no model.
static func mesh(appearance: String, material: String, broken := false) -> Mesh:
	if not has_model(appearance):
		return null
	var paint: String = material if MaterialLooks.of(material) != null else BASE.get(appearance, "")
	var key := appearance + "/" + paint + ("/broken" if broken else "")
	if not _meshes.has(key):
		var painted := _paint(_shape(appearance, broken), MaterialLooks.of(paint))
		if broken:
			for surface in painted.get_surface_count():
				painted.surface_set_material(surface, BrokenLook.of(painted.surface_get_material(surface)))
		_meshes[key] = painted
	return _meshes[key]


## The model in its own greys at its human-relative size (#138), or what is left of it at the same
## scale. The one place that is applied.
static func _shape(appearance: String, broken: bool) -> Mesh:
	var key := appearance + ("/broken" if broken else "")
	if not _shapes.has(key):
		var source: Mesh = _load(MODELS[appearance]) if MODELS.has(appearance) \
				else ([_whetstone, _raw_meat][FORMS.find(appearance)] as Callable).call()
		var by := HumanScale.factor(appearance, source.get_aabb().size) if HumanScale.has(appearance) else 1.0
		if broken:
			source = BrokenShape.cut(source, cell(appearance))
		_shapes[key] = source if by == 1.0 else _scaled(source, by)
	return _shapes[key]


## The cells a piece of gear is made of, in metres. v1's have edges on half its voxels; what v2 draws
## for the hand is as fine as the owner settled (tools/art/weapons.py PITCH).
static func cell(appearance: String) -> float:
	return 1.0 / 128.0 if MODELS[appearance].begins_with("res://assets/v2/") else PITCH / 2.0


## A mesh instance's transform that lays the model on the ground at its own size: v1's lean,
## centred over the origin with its lowest point at y = 0.
static func resting(model: Mesh) -> Transform3D:
	var box := model.get_aabb()
	var lean := orientation(box.size)
	var leaned := Transform3D(lean, Vector3.ZERO) * box
	var centre := leaned.get_center()
	return Transform3D(lean, Vector3(-centre.x, -leaned.position.y, -centre.z))


## v1 floor_items.gd orientation(): the thinnest side up, the longer flat side across.
static func orientation(size: Vector3) -> Basis:
	var lean := Basis.IDENTITY
	if size.z <= minf(size.x, size.y):
		lean = Basis(Vector3.RIGHT, -PI * 0.5)
	elif size.x < size.y:
		lean = Basis(Vector3.BACK, PI * 0.5)
	var flat := (Transform3D(lean, Vector3.ZERO) * AABB(Vector3.ZERO, size)).size
	if flat.z > flat.x:
		lean = Basis(Vector3.UP, PI * 0.5) * lean
	return lean


static func _load(path: String) -> Mesh:
	var scene: Node = (load(path) as PackedScene).instantiate()
	var found: Mesh = null
	for node: Node in [scene] + scene.find_children("*", "MeshInstance3D", true, false):
		if node is MeshInstance3D:
			found = (node as MeshInstance3D).mesh
			break
	scene.free()
	return found


## A copy of `source` uniformly scaled about its own origin, so pivots, surfaces and
## materials stay as modelled. The source resource is not touched.
static func _scaled(source: Mesh, by: float) -> ArrayMesh:
	var scaled := ArrayMesh.new()
	for surface: int in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for index: int in points.size():
			points[index] *= by
		arrays[Mesh.ARRAY_VERTEX] = points
		scaled.add_surface_from_arrays(source.surface_get_primitive_type(surface), arrays)
		scaled.surface_set_material(surface, source.surface_get_material(surface))
		if source is ArrayMesh:
			scaled.surface_set_name(surface, (source as ArrayMesh).surface_get_name(surface))
	return scaled


static func _paint(source: Mesh, look: MaterialLooks.Look) -> Mesh:
	var painted: Mesh = source.duplicate()
	for surface: int in painted.get_surface_count():
		var original := painted.surface_get_material(surface) as StandardMaterial3D
		if original == null:
			continue
		var paint: StandardMaterial3D = original.duplicate()
		# Models drawn in v2 name every surface vox_ (export_glb.py).
		paint.resource_name = paint.resource_name.trim_prefix("vox_")
		if look != null and paint.resource_name.begins_with("mat_"):
			_dye(paint, look)
		if paint.metallic < METAL_THRESHOLD and not paint.emission_enabled:
			paint.roughness = maxf(paint.roughness, MATTE_ROUGHNESS)
			paint.metallic_specular = 0.05
			paint.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		painted.surface_set_material(surface, paint)
	return painted


## As v1 model_catalog.gd tint_voxel_material(), but with the look's own shadow and light in
## place of one colour times the grey.
static func _dye(paint: StandardMaterial3D, look: MaterialLooks.Look) -> void:
	var grey := paint.albedo_color.r
	if paint.resource_name.begins_with("mat_accent"):
		paint.albedo_color = _shade(look, grey * TRIM)
		return
	paint.albedo_color = _shade(look, grey)
	paint.metallic = look.metallic
	paint.roughness = look.roughness
	if look.glow > 0.0:
		paint.emission_enabled = true
		paint.emission = paint.albedo_color
		paint.emission_energy_multiplier = look.glow


static func _shade(look: MaterialLooks.Look, grey: float) -> Color:
	if grey <= DARK:
		return Color(look.shadow * (grey / DARK), 1.0)
	if grey <= MIDDLE:
		return look.shadow.lerp(look.base, (grey - DARK) / (MIDDLE - DARK))
	return look.base.lerp(look.light, minf((grey - MIDDLE) / (BRIGHT - MIDDLE), 1.0))


## A two-grit sharpening stone, 10 x 3 x 4 voxels: a coarse darker base and a fine pale face
## with its edges and ends chamfered by one voxel, worn in the middle of the face.
static func _whetstone() -> Mesh:
	var cells := {}
	for x in 10:
		for z in 4:
			cells[Vector3i(x, 0, z)] = "mat_secondary_matte_d"
			cells[Vector3i(x, 1, z)] = "mat_secondary_matte"
			if x > 0 and x < 9:
				var edge := z == 0 or z == 3
				if not (edge and (x == 1 or x == 8)) and not (not edge and x in [4, 5]):
					cells[Vector3i(x, 2, z)] = "mat_primary_matte_d" if edge else "mat_primary_matte_l"
	# The worn hollow is one step lower, so the fine grit shows there too.
	for x in [4, 5]:
		for z in [1, 2]:
			cells[Vector3i(x, 1, z)] = "mat_primary_matte"
	var paints := {}
	for name: String in GREYS:
		paints[name] = StandardMaterial3D.new()
		paints[name].resource_name = name
		paints[name].albedo_color = Color(GREYS[name], GREYS[name], GREYS[name]).linear_to_srgb()
	return voxels(cells, Vector3(5, 0, 2), PITCH, paints)


## A bone-in cut of raw red meat, 8 x 4 x 6 voxels: lean crimson slab with a cream fat edge
## and an ivory bone stub at one side, keeping natural non-mat_* colours matte.
static func _raw_meat() -> Mesh:
	var cells := {}
	for x in 8:
		for y in 4:
			for z in 6:
				# Chamfer outer corners so the slab reads as an organic cut, keeping 8 x 4 x 6 bounds.
				var corner := (x == 0 or x == 7) and (z == 0 or z == 5)
				var top_edge := (y == 0 or y == 3) and (x == 0 or x == 7 or z == 0 or z == 5)
				if corner or (top_edge and ((x in [0, 7] and z in [1, 4]) or (z in [0, 5] and x in [1, 6]))):
					continue
				if x >= 6 and z in [2, 3] and y in [1, 2]:
					cells[Vector3i(x, y, z)] = "meat_bone"
				elif z == 0 or (x <= 1 and z == 1) or (x == 3 and z == 2 and y == 3):
					cells[Vector3i(x, y, z)] = "meat_fat"
				elif y == 0 or x == 0 or z == 5:
					cells[Vector3i(x, y, z)] = "meat_deep"
				else:
					cells[Vector3i(x, y, z)] = "meat_lean"
	const COLOURS := {
		"meat_lean": Color(0.68, 0.21, 0.20),
		"meat_deep": Color(0.50, 0.14, 0.14),
		"meat_fat": Color(0.90, 0.84, 0.76),
		"meat_bone": Color(0.88, 0.85, 0.78),
	}
	var paints := {}
	for name: String in COLOURS:
		paints[name] = StandardMaterial3D.new()
		paints[name].resource_name = name
		paints[name].albedo_color = COLOURS[name]
	return voxels(cells, Vector3(4, 0, 3), PITCH, paints)


## An ArrayMesh of cubes `pitch` wide, one surface for each of `paints` the cells name, only faces
## between a filled cell and an empty one. `centre` (in cells) becomes the origin.
static func voxels(cells: Dictionary, centre: Vector3, pitch: float, paints: Dictionary) -> ArrayMesh:
	const SIDES := [Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD]
	var tools := {}
	for cell: Vector3i in cells:
		var name: Variant = cells[cell]
		if not tools.has(name):
			var tool := SurfaceTool.new()
			tool.begin(Mesh.PRIMITIVE_TRIANGLES)
			tool.set_material(paints[name])
			tools[name] = tool
		for side: Vector3i in SIDES:
			if cells.has(cell + side):
				continue
			var normal := Vector3(side)
			var u := Vector3.UP if side.y == 0 else Vector3.RIGHT
			var v := normal.cross(u)
			var middle := (Vector3(cell) + Vector3.ONE * 0.5 + normal * 0.5 - centre) * pitch
			var a := middle + (-u - v) * 0.5 * pitch
			var b := middle + (u - v) * 0.5 * pitch
			var c := middle + (u + v) * 0.5 * pitch
			var d := middle + (-u + v) * 0.5 * pitch
			var surface: SurfaceTool = tools[name]
			surface.set_normal(normal)
			# Clockwise seen from outside, Godot's front face.
			for corner: Vector3 in [a, c, b, a, d, c]:
				surface.add_vertex(corner)
	var built := ArrayMesh.new()
	for name: Variant in tools:
		(tools[name] as SurfaceTool).commit(built)
	return built
