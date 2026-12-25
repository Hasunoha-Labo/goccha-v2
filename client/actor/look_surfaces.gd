extends RefCounted
## The faces of a worn look (worn_body.gd cells()) in one material, skinned to the rig's skeleton.
## Touches no node, material or mesh, so a look may be built beside the main thread.
##
## A lattice point is shared by up to six faces, and finding the bones that carry it is most of
## the work, so each is worked out once.

const BrokenLook := preload("res://explore/broken_look.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const CORNERS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]
## Lattice height of the neck core, above every hand.
const NECK_Z := 13

var _vertices := PackedVector3Array()
var _normals := PackedVector3Array()
var _uvs := PackedVector2Array()
var _bones := PackedInt32Array()
var _weights := PackedFloat32Array()
var _indices := PackedInt32Array()


## The faces of `look` as material number -> an instance of this script, with the neck core in the
## material `neck`. `doc` is worn_looks.json, whose looks are left alone; bones are numbered by
## `bone_index`.
static func of(look: Dictionary, neck: int, doc: Dictionary, contract: RefCounted, bone_index: Dictionary) -> Dictionary:
	var out := {}
	var corners := Corners.new()
	corners.contract = contract
	corners.bone_index = bone_index
	corners.scale = float(doc.voxel_size)
	corners.pivot = Vector2(float(doc.pivot[0]), float(doc.pivot[1]))
	var segments := {}
	for cell: Vector3i in look:
		segments[cell] = contract.segment(cell, look[cell][1])
	for cell: Vector3i in look:
		var entry: Array = look[cell]
		var segment: int = segments[cell]
		var low := Vector3(cell)
		for axis in 3:
			for sign_value: int in [1, -1]:
				var step := Vector3i.ZERO
				step[axis] = sign_value
				if segments.get(cell + step) != segment:
					_surface(out, entry[0])._add_face(corners, low, low + Vector3.ONE, axis, sign_value, cell.z, entry[1])
	var plug: Dictionary = doc.neck_plug
	var low := Vector3(plug.min[0], plug.min[1], plug.min[2])
	var high := Vector3(plug.max[0], plug.max[1], plug.max[2])
	for axis in 3:
		for sign_value: int in [1, -1]:
			# The neck core is held by the chest alone (NECK_PLUG_BOX weights).
			_surface(out, neck)._add_face(corners, low, high, axis, sign_value, NECK_Z, SkinContract.REGION_PACK)
	return out


func arrays() -> Array:
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = _vertices
	out[Mesh.ARRAY_NORMAL] = _normals
	out[Mesh.ARRAY_TEX_UV] = _uvs
	out[Mesh.ARRAY_BONES] = _bones
	out[Mesh.ARRAY_WEIGHTS] = _weights
	out[Mesh.ARRAY_INDEX] = _indices
	return out


static func _surface(out: Dictionary, material: int) -> RefCounted:
	if not out.has(material):
		out[material] = new()
	return out[material]


## One face of the box from `low` to `high`: corners counter-clockwise seen from +axis, so a
## +axis face is wound in reverse (Godot's front faces are clockwise).
func _add_face(corners: Corners, low: Vector3, high: Vector3, axis: int, sign_value: int, cell_z: int, region: int) -> void:
	var normal := Vector3.ZERO
	normal[axis] = sign_value
	normal = _to_godot(normal)
	var first := _vertices.size()
	for offset: Vector2i in CORNERS:
		var lattice := low
		lattice[axis] = high[axis] if sign_value > 0 else low[axis]
		lattice[(axis + 1) % 3] = high[(axis + 1) % 3] if offset.x else low[(axis + 1) % 3]
		lattice[(axis + 2) % 3] = high[(axis + 2) % 3] if offset.y else low[(axis + 2) % 3]
		var corner := corners.at(lattice, cell_z, region)
		_vertices.append(_to_godot(corner[0]))
		_normals.append(normal)
		_uvs.append(BrokenLook.uv(corner[0], axis))
		_bones.append_array(corner[1])
		_weights.append_array(corner[2])
	for index: int in ([0, 2, 1, 0, 3, 2] if sign_value > 0 else [0, 1, 2, 0, 2, 3]):
		_indices.append(first + index)


## Blender (x right, y back, z up) to Godot (x right, y up, z forward is -y).
static func _to_godot(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, -v.y)


## Where the lattice points of one look stand, and the bones that carry them.
class Corners:
	var contract: RefCounted
	var bone_index: Dictionary
	var scale: float
	var pivot: Vector2
	var _found := {}

	## [place in the baked body's space, still in Blender's axes; bones; weights].
	func at(lattice: Vector3, cell_z: int, region: int) -> Array:
		# A fist follows the hand alone, so its points at the wrist are not the forearm's.
		var points: Dictionary = _found.get_or_add(Vector2i(region, int(cell_z <= contract.arm_fist_z_max)), {})
		if not points.has(lattice):
			var place := Vector3(lattice.x - pivot.x, lattice.y - pivot.y, contract.fitted_height(lattice.z, region)) * scale
			points[lattice] = [place] + contract.vertex_skin(lattice, cell_z, region, bone_index)
		return points[lattice]
