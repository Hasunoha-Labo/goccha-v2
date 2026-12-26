extends RefCounted
## The faces of a body and of what it wears (worn_body.gd cells(), worn_piece.gd) in one material, skinned
## to the rig's skeleton. Touches no node, material or mesh, so a look may be built beside the main thread.
##
## The body's cells are of 1/32 m; what is worn is of rectangles on a finer lattice, and bends as the body's
## faces do: a point between points of the body's lattice shares the bones of those about it evenly.
## Several colours that shine alike lie in one surface, each a row of the picture that worn_paint.gd paints:
## the UVs of a face lie in the row of its colour, and in it as the cracks of a broken piece run.
##
## A lattice point is shared by up to six faces, and finding the bones that carry it is most of
## the work, so each is worked out once.

const BrokenLook := preload("res://explore/broken_look.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const CORNERS: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]
const FRONT: PackedInt32Array = [0, 2, 1, 0, 3, 2]
const BACK: PackedInt32Array = [0, 1, 2, 0, 2, 3]
## Lattice height of the neck core, above every hand.
const NECK_Z := 13
## The row of a colour is so many tiles of the cracks wide and high. A face lies in the middle two, so that
## a point just outside it, where the edge of a face is smoothed, still has its colour.
const ROW_TILES := 4

var _vertices := PackedVector3Array()
var _normals := PackedVector3Array()
var _uvs := PackedVector2Array()
var _bones := PackedInt32Array()
var _weights := PackedFloat32Array()
var _indices := PackedInt32Array()


## The faces of the body `bare` in what it wears (`worn`, see worn_piece.gd) as material number or, of a piece,
## "<key>/<colour>,<colour>..." -> an instance of this script, with the neck core in the material `neck`. `doc`
## is worn_looks.json, whose looks are left alone; bones are numbered by `bone_index`.
static func of(bare: Dictionary, neck: int, doc: Dictionary, contract: RefCounted, bone_index: Dictionary, worn: Array = []) -> Dictionary:
	var out := {}
	var look := WornPiece.under(bare, worn, doc.hair_tuck)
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
	var out_by := WornPiece.room(worn)
	for one: Array in worn:
		_add_piece(out, corners, one[0], one[1], out_by)
	return out


## The faces of a piece, those of an arm as far out as the arms are.
static func _add_piece(out: Dictionary, corners: Corners, key: String, broken: bool, out_by: Vector2i) -> void:
	var piece := WornPiece.of(key)
	var further := WornPiece.further(piece, out_by) * piece.ratio
	# Of each colour's number its surface, its row there and the rows there are.
	var colours: Array[Array] = []
	for names: Array in piece.surfaces:
		for row in names.size():
			colours.append(["%s/%s" % [key, ",".join(PackedStringArray(names))], row, names.size()])
	var faces := piece.shape(broken).faces
	for i in range(0, faces.size(), 8):
		var colour := colours[faces[i + 6]]
		var aside := 0
		if faces[i + 7] in [SkinContract.REGION_ARM_L, SkinContract.REGION_CAP_L]:
			aside = -further.x
		elif faces[i + 7] in [SkinContract.REGION_ARM_R, SkinContract.REGION_CAP_R]:
			aside = further.y
		_surface(out, colour[0])._add_rectangle(corners, faces, i, piece.ratio, aside, colour[1], colour[2])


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


static func _surface(out: Dictionary, material: Variant) -> RefCounted:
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
	for index: int in (FRONT if sign_value > 0 else BACK):
		_indices.append(first + index)


## One face of a piece, eight numbers from `i` on in `faces` (tools/art/worn.py), in the colour of row `row` of
## `rows`. `ratio` of its cells are one of the body's.
func _add_rectangle(corners: Corners, faces: PackedInt32Array, i: int, ratio: int, aside: int, row: int, rows: int) -> void:
	var sign_value := -1 if faces[i] & 1 else 1
	var axis := faces[i] >> 1
	var region := faces[i + 7]
	var normal := Vector3.ZERO
	normal[axis] = sign_value
	normal = _to_godot(normal)
	# The row of the body's cells that the face's own cells are in, which tells a fist from a forearm.
	var cell_z := floori(float(faces[i + 1] - (1 if sign_value > 0 else 0) if axis == 2 else faces[i + 3] if axis == 0 else faces[i + 2]) / ratio)
	var first := _vertices.size()
	var tiles := PackedVector2Array()
	for offset in CORNERS:
		var at := Vector3i.ZERO
		at[axis] = faces[i + 1]
		at[(axis + 1) % 3] = faces[i + 2] + offset.x * faces[i + 4]
		at[(axis + 2) % 3] = faces[i + 3] + offset.y * faces[i + 5]
		var corner := corners.between(at, ratio, cell_z, region)
		var place: Vector3 = corner[0] + Vector3(aside * corners.scale / ratio, 0.0, 0.0)
		_vertices.append(_to_godot(place))
		_normals.append(normal)
		tiles.append(BrokenLook.uv(place, axis))
		_bones.append_array(corner[1])
		_weights.append_array(corner[2])
	var from := tiles[0].min(tiles[2]).floor()
	for tile in tiles:
		var into := (tile - from + Vector2.ONE) / ROW_TILES
		_uvs.append(Vector2(into.x, (row + into.y) / rows))
	for index: int in (FRONT if sign_value > 0 else BACK):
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
	var _between := {}

	## [place in the baked body's space, still in Blender's axes; bones; weights].
	func at(lattice: Vector3, cell_z: int, region: int) -> Array:
		# A fist follows the hand alone, so its points at the wrist are not the forearm's.
		var points: Dictionary = _found.get_or_add(Vector2i(region, int(cell_z <= contract.arm_fist_z_max)), {})
		if not points.has(lattice):
			var place := Vector3(lattice.x - pivot.x, lattice.y - pivot.y, contract.fitted_height(lattice.z, region)) * scale
			points[lattice] = [place] + contract.vertex_skin(lattice, cell_z, region, bone_index)
		return points[lattice]

	## The same for a point of a lattice `ratio` times as fine, as the faces of the body about it have it: by
	## the shares of the body's lattice points it lies between.
	func between(at: Vector3i, ratio: int, cell_z: int, region: int) -> Array:
		var low := Vector3(at) / ratio
		if ratio == 1:
			return self.at(low, cell_z, region)
		# The bones change upwards everywhere, along an arm with the depth and in a leg every way.
		var limb := region in [SkinContract.REGION_LEG_L, SkinContract.REGION_LEG_R, SkinContract.REGION_ROBE_L, SkinContract.REGION_ROBE_R]
		var arm := region in [SkinContract.REGION_ARM_L, SkinContract.REGION_ARM_R]
		var where := Vector3(low.x if limb else 0.0, low.y if limb or arm else 0.0, low.z)
		var points: Dictionary = _between.get_or_add(Vector2i(region, int(cell_z <= contract.arm_fist_z_max)), {})
		if not points.has(where):
			points[where] = _shared(where, cell_z, region)
		var found: Array = points[where]
		return [Vector3((low.x - pivot.x) * scale, (low.y - pivot.y) * scale, found[0]), found[1], found[2]]


	## [height, bones, weights].
	func _shared(where: Vector3, cell_z: int, region: int) -> Array:
		var low := where.floor()
		var part := where - low
		var height := 0.0
		var held := {}
		for i in 8:
			var step := Vector3(i & 1, i >> 1 & 1, i >> 2)
			var share := absf(1.0 - step.x - part.x) * absf(1.0 - step.y - part.y) * absf(1.0 - step.z - part.z)
			if share == 0.0:
				continue
			var point := at(low + step, cell_z, region)
			height += point[0].z * share
			for k in 4:
				if point[2][k] > 0.0:
					held[point[1][k]] = held.get(point[1][k], 0.0) + point[2][k] * share
		var order := held.keys()
		order.sort_custom(func(a: int, b: int) -> bool: return held[a] > held[b] or held[a] == held[b] and a < b)
		var bones := PackedInt32Array([0, 0, 0, 0])
		var weights := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
		var sum := 0.0
		for k in mini(4, order.size()):
			bones[k] = order[k]
			weights[k] = held[order[k]]
			sum += weights[k]
		for k in 4:
			weights[k] /= sum
		return [height, bones, weights]
