extends RefCounted
## How far what is drawn of a body under its head shows through the head, as the GPU draws it: every
## face near the head is posed by its skin and tried at SAMPLES x SAMPLES points against the cells of
## the head in the head's own axes. A part shows where such a point comes through a side, the front
## or the back of the head, and how far is how high up that is from the head's underside [m]: what
## pokes into the underside alone is out of sight. A back piece is not among the parts: it stands in the
## hair behind the head, which parts_together_test.gd measures. What is worn counts by its own faces, whatever
## its lattice: on the trunk as a part, on the head as more of the head.

const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const WornBody := preload("res://actor/worn_body.gd")
const VOXEL := PosedBody.VOXEL
## The lowest row of a head.
const HEAD_Z := 13
const SAMPLES := 7
## A point this far under a face of the head has come through that face [cells]: the samples are as
## far apart.
const SKIN := 0.17
const PARTS := {SkinContract.REGION_CAPE: "cape", SkinContract.REGION_ARM_L: "shoulder", SkinContract.REGION_ARM_R: "shoulder",
	SkinContract.REGION_CAP_L: "shoulder", SkinContract.REGION_CAP_R: "shoulder", SkinContract.REGION_TORSO: "collar"}
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0)]

var _head := {}
## The upright sides of what is worn on the head, as [axis, way, plane, low and high corner] in cells.
var _worn_sides: Array[Array] = []
## Per lattice point of a region [bones, weights, rest place], and the faces as [part, four points].
var _points: Array[Array] = []
var _faces: Array[Array] = []
var _binds := {}
var _box := AABB()


## Of the look `figure` wears now.
func _init(figure: Node3D) -> void:
	var rig: Node3D = figure.body()
	var bodies := PosedBody.new()
	var look := WornBody.under(rig.drawn, rig.worn)
	_binds = WornBody.binds(figure.body_mesh().skin, figure.skeleton())
	var known := {}
	for cell: Vector3i in look:
		var region: int = look[cell][1]
		if region == SkinContract.REGION_HEAD:
			if cell.z >= HEAD_Z:
				_head[cell] = true
				_box = AABB(cell, Vector3.ONE) if _head.size() == 1 else _box.merge(AABB(cell, Vector3.ONE))
			continue
		if not PARTS.has(region) or cell.z < HEAD_Z - 4:
			continue
		for axis in 3:
			for step: int in [0, 1]:
				var beside := cell
				beside[axis] += 1 if step == 1 else -1
				if look.has(beside) and rig._contract.same_skin_segment(cell, region, beside, look[beside][1]):
					continue
				var corners := PackedInt32Array()
				for way: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
					var at := cell
					at[axis] += step
					at[(axis + 1) % 3] += way.x
					at[(axis + 2) % 3] += way.y
					var key := [at, region, cell.z <= rig._contract.arm_fist_z_max]
					if not known.has(key):
						var skin: Array = rig._contract.vertex_skin(Vector3(at), cell.z, region, _binds)
						known[key] = _points.size()
						_points.append([skin[0], skin[1], bodies._rest_point(Vector3(at), region)])
					corners.append(known[key])
				_faces.append([PARTS[region], corners])
	for face in bodies.worn_faces(figure):
		if face.region == SkinContract.REGION_HEAD:
			_wear_on_head(face, rig._contract)
		elif PARTS.has(face.region) and maxf(face.at[0].y, face.at[2].y) > rig._contract.fitted_height(HEAD_Z - 4) * VOXEL:
			_add_worn(face)


## A side of a helmet stands for a side of the head.
func _wear_on_head(face: PosedBody.Face, contract: RefCounted) -> void:
	var lift: float = contract.fitted_height(HEAD_Z) - HEAD_Z
	var a := _cells(face.at[0], lift)
	var b := _cells(face.at[2], lift)
	_box = _box.expand(a).expand(b)
	if absf(face.normal.y) < 0.5:
		var way := _cells(face.normal * VOXEL, 0.0) - _cells(Vector3.ZERO, 0.0)
		_worn_sides.append([way.abs().max_axis_index(), signf(way.x + way.y), a[way.abs().max_axis_index()], a.min(b), a.max(b)])


## In pieces of a cell of the body, so that the points tried on it are as close as on the body.
func _add_worn(face: PosedBody.Face) -> void:
	var wide := maxi(1, ceili(face.at[0].distance_to(face.at[1]) / VOXEL - 0.01))
	var high := maxi(1, ceili(face.at[0].distance_to(face.at[3]) / VOXEL - 0.01))
	for i in wide:
		for j in high:
			var corners := PackedInt32Array()
			for way: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var point := face.point(float(i + way.x) / wide, float(j + way.y) / high)
				corners.append(_points.size())
				_points.append([point[1].keys(), point[1].values(), point[0]])
			_faces.append([PARTS[face.region], corners])


## A place in the head's space in cells of the head.
static func _cells(at: Vector3, lift: float) -> Vector3:
	var pivot: Array = WornBody.data().pivot
	return Vector3(at.x / VOXEL + pivot[0], pivot[1] - at.z / VOXEL, at.y / VOXEL - lift)


## part -> how far it shows through the head in the pose of now [m], for those that do.
func shown(figure: Node3D) -> Dictionary:
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	var into := posed[_binds.head].affine_inverse()
	for i in posed.size():
		posed[i] = into * posed[i]
	var lift: float = figure.body()._contract.fitted_height(HEAD_Z) - HEAD_Z
	var places := PackedVector3Array()
	for point: Array in _points:
		var at := Vector3.ZERO
		for k: int in point[0].size():
			if point[1][k] > 0.0:
				at += posed[point[0][k]] * (point[2] as Vector3) * point[1][k]
		places.append(_cells(at, lift))
	var out := {}
	for face: Array in _faces:
		var a := places[face[1][0]]
		var b := places[face[1][1]]
		var c := places[face[1][2]]
		var d := places[face[1][3]]
		if maxf(maxf(a.z, b.z), maxf(c.z, d.z)) <= HEAD_Z or not AABB(a, Vector3.ZERO).expand(b).expand(c).expand(d).intersects(_box):
			continue
		for u in SAMPLES:
			for v in SAMPLES:
				var share := float(u) / (SAMPLES - 1)
				var at := a.lerp(b, share).lerp(d.lerp(c, share), float(v) / (SAMPLES - 1))
				var high := (at.z - HEAD_Z) * VOXEL
				if high > out.get(face[0], 0.0) and _comes_through(at):
					out[face[0]] = high
	return out


func _comes_through(at: Vector3) -> bool:
	for side in _worn_sides:
		var deep: float = (side[2] - at[side[0]]) * side[1]
		var along: int = 1 - side[0]
		if deep >= 0.0 and deep <= SKIN and at[along] >= side[3][along] and at[along] <= side[4][along] and at.z >= side[3].z and at.z <= side[4].z:
			return true
	var cell := Vector3i(at.floor())
	if not _head.has(cell):
		return false
	var within := at - Vector3(cell)
	for side in SIDES:
		var deep := within[side.abs().max_axis_index()]
		if (1.0 - deep if side.x + side.y > 0 else deep) <= SKIN and not _head.has(cell + side):
			return true
	return false
