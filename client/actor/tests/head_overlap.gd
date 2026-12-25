extends RefCounted
## How far what is drawn of a body under its head shows through the head, as the GPU draws it: every
## face near the head is posed by its skin and tried at SAMPLES x SAMPLES points against the cells of
## the head in the head's own axes. A part shows where such a point comes through a side, the front
## or the back of the head, and how far is how high up that is from the head's underside [m]: what
## pokes into the underside alone is out of sight. A back piece is not among the parts: it stands in the
## hair behind the head, which parts_together_test.gd measures.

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
## Per lattice point of a region [bones, weights, rest place], and the faces as [part, four points].
var _points: Array[Array] = []
var _faces: Array[Array] = []
var _binds := {}
var _box := AABB()


## Of the look `figure` wears now.
func _init(figure: Node3D) -> void:
	var rig: Node3D = figure.body()
	var bodies := PosedBody.new()
	var look := WornBody.cells(rig.drawn)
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


## part -> how far it shows through the head in the pose of now [m], for those that do.
func shown(figure: Node3D) -> Dictionary:
	var posed := PosedBody._skinning(figure.body_mesh().skin, figure.skeleton())
	var into := posed[_binds.head].affine_inverse()
	for i in posed.size():
		posed[i] = into * posed[i]
	var lift: float = figure.body()._contract.fitted_height(HEAD_Z) - HEAD_Z
	var pivot: Array = WornBody.data().pivot
	var places := PackedVector3Array()
	for point: Array in _points:
		var at := Vector3.ZERO
		for k in 4:
			if point[1][k] > 0.0:
				at += posed[point[0][k]] * (point[2] as Vector3) * point[1][k]
		places.append(Vector3(at.x / VOXEL + pivot[0], pivot[1] - at.z / VOXEL, at.y / VOXEL - lift))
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
	var cell := Vector3i(at.floor())
	if not _head.has(cell):
		return false
	var within := at - Vector3(cell)
	for side in SIDES:
		var deep := within[side.abs().max_axis_index()]
		if (1.0 - deep if side.x + side.y > 0 else deep) <= SKIN and not _head.has(cell + side):
			return true
	return false
