extends RefCounted
## The protagonist's body with what it wears, drawn from the cells of worn_looks.json (tools/art/wear.py)
## and the faces of worn_piece.gd's files, skinned to the rig's skeleton with the motion meta's contract, as
## v1 drew an armoured figure (voxel_compositor.gd build_skinned_mesh @ ba6af630). The baked body is
## hidden; the face overlay stays (#138, #144).
##
## A piece is chosen only by the public appearance key of the worn item, and dye() gives it the colours of the
## item's material once that is known.
## Faces between cells of one skin segment are dropped; across segments they stay as caps.
## Body colours reuse the baked body's materials, a piece's colours the floor model's (worn_paint.gd).

const LookSurfaces := preload("res://actor/look_surfaces.gd")
const WornPaint := preload("res://actor/worn_paint.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const DATA := "res://actor/worn_looks.json"
const ARM_BONES := {"l": ["arm_l_up", "arm_l_lo", "hand_l"], "r": ["arm_r_up", "arm_r_lo", "hand_r"]}
## The numbers of a cell in a look: its place, material, region and kind (WornPiece.Kind).
const STRIDE := 6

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


## Adds a body composed at run time (character_parts.gd composed()) under `key`: `cells` as in
## worn_looks.json, `materials` its own list of names "rgb/<rrggbb>/<roughness>/<metallic>", of which
## `skin` colours the lids and `neck` the neck plug.
static func add_look(key: String, composed: Dictionary) -> void:
	var looks: Dictionary = data().looks
	looks[key] = composed.merged({"fit": looks[""].fit})


## The names the look's cells number their materials by.
static func materials(key: String) -> Array:
	return data().looks[key].get("materials", data().materials)


## The material of the lids over a composed character's face; null where the baked lids fit.
static func lids(key: String, baked: Mesh) -> Material:
	var skin: String = data().looks[key].get("skin", "")
	return _material(skin, baked) if skin != "" else null


## The cells of a body, without anything worn over it, as cell -> [material, region, kind].
static func cells(key: String) -> Dictionary:
	return unpacked(data().looks[key].cells)


static func unpacked(flat: Array) -> Dictionary:
	var out := {}
	for i in range(0, flat.size(), STRIDE):
		out[Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2]))] = [int(flat[i + 3]), int(flat[i + 4]), int(flat[i + 5])]
	return out


## Of those what is drawn under `worn` (worn_piece.gd).
static func under(key: String, worn: Array) -> Dictionary:
	return WornPiece.under(cells(key), worn, data().hair_tuck)


## The surfaces of the body `key` in `worn`, for committed(). May run beside the main thread, with the `doc` of
## data() and the look itself in place of its key.
static func surfaces(look: Dictionary, worn: Array, doc: Dictionary, contract: RefCounted, bone_index: Dictionary) -> Dictionary:
	var neck: int = look.get("materials", doc.materials).find(str(look.get("neck", "body/" + str(doc.neck_plug.color))))
	return LookSurfaces.of(unpacked(look.cells), neck, doc, contract, bone_index, worn)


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


## The skinned mesh of surfaces(), in the baked body's space: the body's by their numbers in `names`, then those
## of what is worn, whose paint dye() puts on.
static func committed(made: Dictionary, names: Array, baked: Mesh) -> ArrayMesh:
	var built := ArrayMesh.new()
	var order := made.keys()
	order.sort_custom(func(a: Variant, b: Variant) -> bool: return a < b if typeof(a) == typeof(b) else a is int)
	for key: Variant in order:
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, made[key].arrays())
		var at := built.get_surface_count() - 1
		built.surface_set_name(at, str(names[key]) if key is int else key)
		if key is int:
			built.surface_set_material(at, _material(str(names[key]), baked))
	return built


## The key of the piece a surface of a committed() mesh is of, "" for the body's own.
static func piece_of(surface: String) -> String:
	var source := surface.get_slice("/", 0)
	return "" if source in ["body", "rgb"] else source


## Gives each piece that `body` wears the colours of its material, "" for one its observer does not know, and
## the look of a broken piece where it is one: `materials` and `worn` by the pieces' keys. Every surface is
## set anew, so nothing of what was worn before stays.
static func dye(body: MeshInstance3D, materials: Dictionary, worn: Array) -> void:
	var broken := {}
	for one: Array in worn:
		broken[one[0]] = one[1]
	for surface in body.mesh.get_surface_count():
		var name := (body.mesh as ArrayMesh).surface_get_name(surface)
		var key := piece_of(name)
		body.set_surface_override_material(surface, null if key == "" else WornPaint.of(
			WornPiece.of(key).model, name.get_slice("/", 1).split(","), materials.get(key, ""), broken[key]))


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


## "body/<colour>" is the baked body's vox_<colour>; "rgb/<rrggbb>/<roughness>/<metallic>" a baked body material in that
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
	return WornPaint.named(name.get_slice("/", 1), baked)
