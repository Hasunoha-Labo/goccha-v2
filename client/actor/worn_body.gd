extends RefCounted
## The protagonist's body with what it wears, drawn from the composed cells of
## worn_looks.json (tools/art/wear.py) and skinned to the rig's skeleton with the motion
## meta's contract, as v1 drew an armoured figure (voxel_compositor.gd build_skinned_mesh
## @ ba6af630). The baked body is hidden; the face overlay stays (#138, #144).
##
## A look is chosen only by the public appearance key of the worn body item ("" for none), and
## dye() gives it the colours of the item's material once that is known.
## Faces between cells of one skin segment are dropped; across segments they stay as caps.
## Body colours reuse the baked body's materials, armour colours the floor model's materials
## (ItemLook.mesh), so one item looks the same on the floor and on the body.

const BrokenLook := preload("res://explore/broken_look.gd")
const BrokenShape := preload("res://explore/broken_shape.gd")
const ItemLook := preload("res://explore/item_look.gd")
const LookSurfaces := preload("res://actor/look_surfaces.gd")
const DATA := "res://actor/worn_looks.json"
const ARM_BONES := {"l": ["arm_l_up", "arm_l_lo", "hand_l"], "r": ["arm_r_up", "arm_r_lo", "hand_r"]}

## The materials of composed characters by name, so every mesh of one colour shares one.
static var _mixed: Dictionary = {}
static var _data: Dictionary = {}


static func data() -> Dictionary:
	if _data.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA))
		assert(parsed is Dictionary, "%s is not a JSON object" % DATA)
		_data = parsed
	return _data


static func has_look(key: String) -> bool:
	return (data().looks as Dictionary).has(key)


## Adds a look composed at run time (character_parts.gd composed()) under `key`: `cells` as in
## worn_looks.json, `materials` its own list of names "rgb/<rrggbb>/<roughness>/<metallic>", of which
## `skin` colours the lids and `neck` the neck plug. The arms stay where the bare body has them.
static func add_look(key: String, composed: Dictionary) -> void:
	var looks: Dictionary = data().looks
	looks[key] = composed.merged({"room": [0, 0], "fit": looks[""].fit})


## The names the look's cells number their materials by.
static func materials(key: String) -> Array:
	return data().looks[key].get("materials", data().materials)


## The material of the lids over a composed character's face; null where the baked lids fit.
static func lids(key: String, baked: Mesh) -> Material:
	var skin: String = data().looks[key].get("skin", "")
	return _material(skin, baked) if skin != "" else null


## Cells each arm moved out ([left, right]), which the arm bones follow.
static func room(key: String) -> Vector2i:
	var pair: Array = data().looks[key].room
	return Vector2i(int(pair[0]), int(pair[1]))


## The look's cells as cell -> [material, region].
static func cells(key: String) -> Dictionary:
	return unpacked(data().looks[key].cells)


static func unpacked(flat: Array) -> Dictionary:
	var out := {}
	for i in range(0, flat.size(), 5):
		out[Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2]))] = [int(flat[i + 3]), int(flat[i + 4])]
	return out


## The same without what breaks off the armour. Where the armour stood in place of the clothes, they
## are back, so that nothing opens the body.
static func broken_cells(key: String) -> Dictionary:
	var left := cells(key)
	var bare := cells("")
	var names: Array = data().materials
	var armour := left.keys().filter(func(cell: Vector3i) -> bool: return str(names[left[cell][0]]).get_slice("/", 0) == key)
	# As the floor model stands: up is y, the front is z.
	var stood := func(cell: Vector3i) -> Vector3: return Vector3(cell.x, cell.z, -cell.y - 1)
	var box := AABB(stood.call(armour[0]), Vector3.ONE)
	for cell: Vector3i in armour:
		box = box.merge(AABB(stood.call(cell), Vector3.ONE))
	for cell: Vector3i in armour:
		if not BrokenShape.lost(stood.call(cell) + Vector3.ONE * 0.5, box):
			continue
		if bare.has(cell):
			left[cell] = bare[cell]
		else:
			left.erase(cell)
	return left


## Bone name -> bind index of `skin`. A skinned mesh's bone numbers index the skin's binds,
## which follow the GLB's joints, not the skeleton's bone order.
static func binds(skin: Skin, skeleton: Skeleton3D) -> Dictionary:
	var out := {}
	for index in skin.get_bind_count():
		var bone := skin.get_bind_name(index)
		if bone == &"" and skin.get_bind_bone(index) >= 0:
			bone = skeleton.get_bone_name(skin.get_bind_bone(index))
		out[String(bone)] = index
	return out


## The skinned mesh of a look, in the baked body's space, numbering bones by `bone_index`
## (binds() of the skin it is drawn with), with what is left of the armour if it is broken.
static func mesh(key: String, broken: bool, contract: RefCounted, bone_index: Dictionary, baked: Mesh) -> ArrayMesh:
	var doc := data()
	var names := materials(key)
	var neck := names.find(str(doc.looks[key].get("neck", "body/" + str(doc.neck_plug.color))))
	var surfaces := LookSurfaces.of(broken_cells(key) if broken else cells(key), neck, doc, contract, bone_index)
	return committed(surfaces, names, baked)


## The mesh of surfaces built by look_surfaces.gd, their materials numbered by `names`.
static func committed(surfaces: Dictionary, names: Array, baked: Mesh) -> ArrayMesh:
	var built := ArrayMesh.new()
	var order := surfaces.keys()
	order.sort()
	for material: int in order:
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surfaces[material].arrays())
		var at := built.get_surface_count() - 1
		built.surface_set_name(at, str(names[material]))
		built.surface_set_material(at, _material(str(names[material]), baked))
	return built


## Gives the armour of the look `key` on `body` the colours of `material`, "" for one its observer
## does not know, and the look of a broken piece where it is one. Every surface is set anew, so
## nothing of what was worn before stays.
static func dye(body: MeshInstance3D, key: String, material: String, broken: bool) -> void:
	for surface in body.mesh.get_surface_count():
		var name := (body.mesh as ArrayMesh).surface_get_name(surface)
		var dyed := (material != "" or broken) and name.get_slice("/", 0) == key
		var paint := _named(name, ItemLook.mesh(key, material)) if dyed else null
		body.set_surface_override_material(surface, BrokenLook.on_body(paint) if broken and dyed else paint)


## The baked body's skin with the arm bones bound where the arms were moved out, so the moved
## cells sit on their bones once the rig moves the bones by the same room.
static func skin(baked: Skin, skeleton: Skeleton3D, arm_room: Vector2i) -> Skin:
	var fitted: Skin = baked.duplicate()
	var unit := float(data().voxel_size)
	for index in fitted.get_bind_count():
		var bone := fitted.get_bind_name(index)
		if bone == &"" and fitted.get_bind_bone(index) >= 0:
			bone = skeleton.get_bone_name(fitted.get_bind_bone(index))
		var shift := 0
		if String(bone) in ARM_BONES.l:
			shift = arm_room.x
		elif String(bone) in ARM_BONES.r:
			shift = -arm_room.y
		if shift != 0:
			fitted.set_bind_pose(index, fitted.get_bind_pose(index).translated_local(Vector3.RIGHT * shift * unit))
	return fitted


## "body/<colour>" is the baked body's vox_<colour>; "<key>/<colour>" the floor model's, of a
## material nobody has told; "rgb/<rrggbb>/<roughness>/<metallic>" a baked body material in that
## colour.
static func _material(name: String, baked: Mesh) -> Material:
	var source := name.get_slice("/", 0)
	if source == "rgb":
		if not _mixed.has(name):
			var mixed: StandardMaterial3D = baked.surface_get_material(0).duplicate()
			mixed.resource_name = name
			mixed.albedo_color = Color(name.get_slice("/", 1))
			mixed.roughness = float(name.get_slice("/", 2))
			mixed.metallic = float(name.get_slice("/", 3))
			_mixed[name] = mixed
		return _mixed[name]
	return _named(name, baked if source == "body" else ItemLook.mesh(source, ""))


static func _named(name: String, from: Mesh) -> Material:
	var colour := name.get_slice("/", 1)
	for surface in from.get_surface_count():
		var material := from.surface_get_material(surface)
		if material != null and material.resource_name in [colour, "vox_" + colour]:
			return material
	push_error("WornBody: no material %s" % name)
	return null
