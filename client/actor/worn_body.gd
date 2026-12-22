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
const SkinContract := preload("res://actor/skin_contract.gd")
const DATA := "res://actor/worn_looks.json"
const CORNERS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]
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


## Adds a look composed at run time (character_parts.gd) under `key`: cell -> [material name,
## region], the materials named "rgb/<rrggbb>/<roughness>/<metallic>". `skin` colours the lids,
## `neck` the neck plug. The arms stay where the bare body has them.
static func add_look(key: String, composed: Dictionary, skin: String, neck: String) -> void:
	var doc := data()
	var names: Array = doc.materials
	var flat := []
	for cell: Vector3i in composed:
		var material: String = composed[cell][0]
		if not names.has(material):
			names.append(material)
		flat.append_array([cell.x, cell.y, cell.z, names.find(material), composed[cell][1]])
	if not names.has(neck):
		names.append(neck)
	doc.looks[key] = {"cells": flat, "room": [0, 0], "fit": doc.looks[""].fit, "skin": skin, "neck": neck}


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
	var flat: Array = data().looks[key].cells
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
	var scale := float(doc.voxel_size)
	var pivot := Vector2(float(doc.pivot[0]), float(doc.pivot[1]))
	var names: Array = doc.materials
	var tools := {}
	var look := broken_cells(key) if broken else cells(key)
	for cell: Vector3i in look:
		var region: int = look[cell][1]
		for axis in 3:
			for sign_value: int in [1, -1]:
				var step := Vector3i.ZERO
				step[axis] = sign_value
				var neighbour := cell + step
				if look.has(neighbour) and contract.same_skin_segment(cell, region, neighbour, look[neighbour][1]):
					continue
				var corners: Array[Vector3] = []
				for offset: Vector2i in CORNERS:
					var lattice := Vector3(cell)
					lattice[axis] += 1 if sign_value > 0 else 0
					lattice[(axis + 1) % 3] += offset.x
					lattice[(axis + 2) % 3] += offset.y
					corners.append(lattice)
				var tool := _tool(tools, look[cell][0], names, baked)
				_quad(tool, corners, axis, sign_value, cell.z, region, contract, bone_index, scale, pivot)
	var plug: Dictionary = doc.neck_plug
	var low := Vector3(plug.min[0], plug.min[1], plug.min[2])
	var high := Vector3(plug.max[0], plug.max[1], plug.max[2])
	var skin_s := _tool(tools, names.find(str(doc.looks[key].get("neck", "body/" + str(plug.color)))), names, baked)
	for axis in 3:
		for sign_value: int in [1, -1]:
			var corners: Array[Vector3] = []
			for offset: Vector2i in CORNERS:
				var lattice := Vector3.ZERO
				lattice[axis] = high[axis] if sign_value > 0 else low[axis]
				lattice[(axis + 1) % 3] = high[(axis + 1) % 3] if offset.x else low[(axis + 1) % 3]
				lattice[(axis + 2) % 3] = high[(axis + 2) % 3] if offset.y else low[(axis + 2) % 3]
				corners.append(lattice)
			# The neck core is held by the chest alone (NECK_PLUG_BOX weights).
			_quad(skin_s, corners, axis, sign_value, 13, SkinContract.REGION_PACK, contract, bone_index, scale, pivot)
	var built := ArrayMesh.new()
	var keys := tools.keys()
	keys.sort()
	for material: int in keys:
		(tools[material] as SurfaceTool).commit(built)
		built.surface_set_name(built.get_surface_count() - 1, str(doc.materials[material]))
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


static func _tool(tools: Dictionary, material: int, names: Array, baked: Mesh) -> SurfaceTool:
	if not tools.has(material):
		var tool := SurfaceTool.new()
		tool.set_skin_weight_count(SurfaceTool.SKIN_4_WEIGHTS)
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_material(_material(str(names[material]), baked))
		tools[material] = tool
	return tools[material]


## One face: corners counter-clockwise seen from +axis, so a +axis face is wound in reverse
## (Godot's front faces are clockwise).
static func _quad(
	tool: SurfaceTool, corners: Array[Vector3], axis: int, sign_value: int, cell_z: int, region: int,
	contract: RefCounted, bone_index: Dictionary, scale: float, pivot: Vector2
) -> void:
	var normal := Vector3.ZERO
	normal[axis] = sign_value
	normal = _to_godot(normal)
	var order := [0, 2, 1, 0, 3, 2] if sign_value > 0 else [0, 1, 2, 0, 2, 3]
	for index: int in order:
		var lattice := corners[index]
		var skinned: Array = contract.vertex_skin(lattice, cell_z, region, bone_index)
		var at := Vector3(lattice.x - pivot.x, lattice.y - pivot.y, contract.fitted_height(lattice.z, region)) * scale
		tool.set_normal(normal)
		tool.set_uv(BrokenLook.uv(at, axis))
		tool.set_bones(skinned[0])
		tool.set_weights(skinned[1])
		tool.add_vertex(_to_godot(at))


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


## Blender (x right, y back, z up) to Godot (x right, y up, z forward is -y).
static func _to_godot(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)
