extends MeshInstance3D
## The ring on the ground around what G would look into: the chest, the body, or whatever else holds
## goods. It is the ring that ObjectView lays around an item, as strong and as thick, only as wide
## as the thing drawn needs, and it follows the ground, which such a width does not find level.

const ObjectView := preload("res://explore/object_view.gd")
## Between the outermost point of the thing and the ring [m].
const ROOM := 0.05
## The edges of the item's ring fade over this much of its width [m].
const SOFT := 0.02
const STEPS := 72

## What the ring now drawn was laid for: middle, radius and ground.
var _laid: Array = []
## For each [mesh, skin] that bones bend: what each bind of the skin moves, as a box in the space of
## its bone.
static var _moved: Dictionary[Array, Array] = {}


func _init() -> void:
	name = "HolderRing"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	material_override = paint


## Lies around `parts`, what is drawn of one thing in this frame, or nowhere when there are none.
func refresh(parts: Array[MeshInstance3D], terrain: Node3D) -> void:
	visible = not parts.is_empty()
	if not visible:
		return
	var points := footprint(parts)
	var box := Rect2(points[0], Vector2.ZERO)
	for point in points:
		box = box.expand(point)
	var middle := box.get_center()
	var radius := 0.0
	for point in points:
		radius = maxf(radius, middle.distance_to(point))
	radius = maxf(radius + ROOM, ObjectView.RING_RADIUS)
	var due := [middle.snappedf(0.002), snappedf(radius, 0.002), terrain.get_instance_id()]
	if due != _laid:
		_laid = due
		mesh = _lay(middle, radius, terrain)


## Points of the ground that `parts` reach out to.
static func footprint(parts: Array[MeshInstance3D]) -> PackedVector2Array:
	var points := PackedVector2Array()
	for part in parts:
		var skeleton := part.get_node_or_null(part.skeleton) as Skeleton3D if part.skin != null else null
		if skeleton == null:
			_reach(points, part.global_transform, part.mesh.get_aabb())
			continue
		# The box of a mesh that bones bend is that of the body as it was made, standing.
		var moved := _boxes(part)
		for bind in moved.size():
			if moved[bind] != null:
				var bone := part.skin.get_bind_bone(bind)
				if bone < 0:
					bone = skeleton.find_bone(part.skin.get_bind_name(bind))
				_reach(points, skeleton.global_transform * skeleton.get_bone_global_pose(bone), moved[bind])
	return points


static func _reach(points: PackedVector2Array, place: Transform3D, box: AABB) -> void:
	for corner in 8:
		var at := place * box.get_endpoint(corner)
		points.append(Vector2(at.x, at.z))


## An AABB for each bind of the part's skin, or null for one that moves nothing.
static func _boxes(part: MeshInstance3D) -> Array:
	var key := [part.mesh, part.skin]
	if _moved.has(key):
		return _moved[key]
	var boxes := []
	boxes.resize(part.skin.get_bind_count())
	for surface in part.mesh.get_surface_count():
		var arrays := part.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var each := weights.size() / points.size()
		for i in weights.size():
			if weights[i] > 0.0:
				var at := part.skin.get_bind_pose(bones[i]) * points[i / each]
				boxes[bones[i]] = AABB(at, Vector3.ZERO) if boxes[bones[i]] == null else boxes[bones[i]].expand(at)
	_moved[key] = boxes
	return boxes


static func _lay(middle: Vector2, radius: float, terrain: Node3D) -> Mesh:
	var gold := Color(ObjectView.GOLD, 0.75)
	var edges := [[-SOFT, 0.0], [0.0, gold.a], [ObjectView.RING_WIDTH - SOFT, gold.a], [ObjectView.RING_WIDTH, 0.0]]
	var level: float = terrain.height(Vector3(middle.x, 0.0, middle.y))
	var points := PackedVector3Array()
	var colours := PackedColorArray()
	var corners := PackedInt32Array()
	for step in STEPS:
		var out := Vector2.from_angle(TAU * step / STEPS)
		for edge: Array in edges:
			var at: Vector2 = middle + out * (radius + edge[0])
			var ground: float = terrain.height(Vector3(at.x, 0.0, at.y))
			points.append(Vector3(at.x, (ground if is_finite(ground) else level) + ObjectView.RING_LIFT, at.y))
			colours.append(Color(gold, edge[1]))
		for band in edges.size() - 1:
			var here := step * edges.size() + band
			var next := (step + 1) % STEPS * edges.size() + band
			corners.append_array([here, next, here + 1, here + 1, next, next + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = corners
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return made
