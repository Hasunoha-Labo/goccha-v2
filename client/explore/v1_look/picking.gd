extends RefCounted
## Use the visible surfaces for pointing. The boxes below describe where to approach
## the whole thing once selected; they do not decide which pixels it covers.
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const Shaft := preload("res://explore/v1_look/shaft.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const Buildings := preload("res://explore/v1_look/buildings.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")


## One native intersection tree per shared mesh for the lifetime of this view.
var _surfaces: Dictionary[Mesh, Surface] = {}


class Surface:
	var tree: TriangleMesh
	var faces: PackedVector3Array
	var sheets: bool

	func _init(mesh: Mesh) -> void:
		tree = mesh.generate_triangle_mesh()
		faces = tree.get_faces()
		sheets = mesh.get_surface_count() > 0 and OwnLook.is_of_sheets(mesh.surface_get_material(0))

	func _front(i: int, along: Vector3) -> bool:
		var a := faces[i]
		return (faces[i + 1] - a).cross(faces[i + 2] - a).dot(along) > 0.0

	func distance(from: Vector3, along: Vector3) -> float:
		var hit := tree.intersect_ray(from, along)
		if hit.is_empty():
			return INF
		if sheets or _front(3 * hit.face_index, along):
			return from.distance_to(hit.position)
		# The native query is two-sided. If the near plane clips a branch
		# its back face is invisible, but another branch may still be drawn.
		var nearest := INF
		for i in range(0, faces.size(), 3):
			if _front(i, along):
				var front: Variant = Geometry3D.ray_intersects_triangle(from, along, faces[i], faces[i + 1], faces[i + 2])
				if front != null:
					nearest = minf(nearest, from.distance_to(front))
		return nearest


## All placements are rigid. A ray in model space retains its world distance.
func distance(mesh: Mesh, placement: Transform3D, origin: Vector3, direction: Vector3) -> float:
	var from := origin * placement
	var along := direction * placement.basis
	var bounds := mesh.get_aabb()
	if not bounds.has_point(from) and bounds.intersects_ray(from, along) == null:
		return INF
	if not _surfaces.has(mesh):
		_surfaces[mesh] = Surface.new(mesh)
	return _surfaces[mesh].distance(from, along)


## Collect the roof's voxels in the same units as the other targets, without building a mesh.
class RoofTargets extends Blocks:
	var boxes: Array[AABB] = []

	func voxel(a: Vector3, d: Vector3, _color: Color) -> void:
		boxes.append(AABB(a, d - a))


static func natural(data: Dictionary, cell: Vector2i, step: float) -> Array[AABB]:
	var result: Array[AABB] = []
	if data.is_empty() or not Rect2i(data.origin, data.size).has_point(cell):
		return result
	var p: Vector2i = cell - data.origin
	var stride: int = data.size.x + 1
	var i := p.y * stride + p.x
	var tile: int = p.y * data.size.x + p.x
	var y: float = (data.heights[i] * step + data.heights[i + stride + 1] * step) * 0.5
	var at := Vector3(cell.x + 0.5, y, cell.y + 0.5)
	if data.ground_names[data.ground[tile]] == "rock":
		result.append(AABB(at + Vector3(-0.34, 0, -0.34), Vector3(0.68, 0.23, 0.68)))
		result.append(AABB(at + Vector3(-0.23, 0.23, -0.2), Vector3(0.46, 0.43, 0.4)))
	if data.natural_names[data.natural[tile]] == "tree":
		var variant := ((hash(cell) & 0x7fffffff) >> 5) % 4
		var bottom: float = Vegetation.LOWEST[variant] / 32.0
		var tip: float = Vegetation.HEIGHTS[variant] / 32.0
		result.append(AABB(at + Vector3(-0.06, 0, -0.06), Vector3(0.12, bottom, 0.12)))
		result.append(AABB(at + Vector3(-0.21, bottom, -0.21), Vector3(0.42, tip - bottom - 0.35, 0.42)))
		result.append(AABB(at + Vector3(-0.09, tip - 0.35, -0.09), Vector3(0.18, 0.25, 0.18)))
	return result


static func feature(entry: Dictionary, variant: int, step: float) -> Array[AABB]:
	var boxes: Array[AABB] = []
	var c: Vector4i = entry.corners
	var base := Vector3.UP * mini(mini(c.x, c.y), mini(c.z, c.w)) * step
	match entry.feature:
		"house":
			boxes.append(AABB(Vector3(1, 0, 3), Vector3(30, 51, 26)))
			var roof := RoofTargets.new()
			Buildings.roof(roof, variant)
			boxes.append_array(roof.boxes)
		"fence":
			boxes.append(AABB(Vector3(13, 0, 13), Vector3(6, 28 + variant, 6)))
			for y in [8, 19]:
				boxes.append(AABB(Vector3(0, y, 15), Vector3(32, 4, 3)))
				boxes.append(AABB(Vector3(15, y, 0), Vector3(3, 4, 32)))
		"stones":
			var shift := variant % 3 - 1
			boxes.append(AABB(Vector3(7 + shift, 0, 5), Vector3(10, 4, 6)))
			boxes.append(AABB(Vector3(15 - shift, 0, 18), Vector3(10, 4, 7)))
		"landmark":
			boxes.append(AABB(Vector3(2, 0, 2), Vector3(28, 230, 28)))
			boxes.append(AABB(Vector3(10, 233, 10), Vector3(12, 23, 12)))
			boxes.append(AABB(Vector3(6, 256, 6), Vector3(20, 12, 20)))
		"entrance":
			for x in [0, 29]:
				boxes.append(AABB(Vector3(x, 0, 1), Vector3(3, 64, 7)))
			boxes.append(AABB(Vector3(0, 64, 1), Vector3(32, 4, 7)))
			boxes.append(AABB(Vector3(2, 0, 2), Vector3(28, 1, 28)))
		"shaft":
			boxes.append_array(Shaft.boxes())
		"cave_mouth":
			boxes.append_array(CaveMouth.boxes(variant))
	for i in boxes.size():
		boxes[i] = AABB(base + boxes[i].position / 32.0, boxes[i].size / 32.0)
	return boxes
