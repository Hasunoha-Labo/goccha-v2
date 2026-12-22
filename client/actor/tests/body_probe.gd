extends RefCounted
## Reads a posed skinned body for tests. Vertices are placed the way the GPU skins them:
## skeleton global transform * bone global pose * bind pose * vertex, so contact checks
## read the drawn surface instead of trusting bone origins.

## How closely two surfaces must share height and side to be held in line [m].
const CELL := 0.06


## Every vertex as {point, rest, bone}: where it is drawn, where it sits in the rest mesh,
## and the name of the bone that weighs most on it.
static func posed(skeleton: Skeleton3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var to_world := skeleton.global_transform
	for mesh_instance in _drawn(skeleton):
		var skin := mesh_instance.skin
		var binds: Array[Transform3D] = []
		var names: Array[String] = []
		for i in skin.get_bind_count():
			var bone := skin.get_bind_bone(i)
			if bone < 0:
				bone = skeleton.find_bone(skin.get_bind_name(i))
			names.append(skeleton.get_bone_name(bone))
			binds.append(skeleton.get_bone_global_pose(bone) * skin.get_bind_pose(i))
		var mesh := mesh_instance.mesh
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var per := bones.size() / vertices.size()
			for v in vertices.size():
				var point := Vector3.ZERO
				var heaviest := 0
				var most := -1.0
				for k in per:
					var weight := weights[v * per + k]
					if weight <= 0.0:
						continue
					var bind := bones[v * per + k]
					point += (binds[bind] * vertices[v]) * weight
					if weight > most:
						most = weight
						heaviest = bind
				out.append({"point": to_world * point, "rest": vertices[v], "bone": names[heaviest]})
	return out


## The skinned meshes are the skeleton's own children; what hangs from bones is rigid. One
## that is hidden, such as the hero's baked body under the worn one, is no surface to touch.
static func _drawn(skeleton: Skeleton3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for mesh_instance: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", false, false):
		if mesh_instance.visible:
			out.append(mesh_instance)
	return out


## Every vertex where it is drawn.
static func points(skeleton: Skeleton3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for vertex in posed(skeleton):
		out.append(vertex.point)
	return out


## The drawn triangles, three points each; with `only`, those it accepts the bone of.
static func triangles(skeleton: Skeleton3D, only := Callable()) -> PackedVector3Array:
	var vertices := posed(skeleton)
	var out := PackedVector3Array()
	var base := 0
	for mesh_instance in _drawn(skeleton):
		for surface in mesh_instance.mesh.get_surface_count():
			var arrays := mesh_instance.mesh.surface_get_arrays(surface)
			var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			var order: PackedInt32Array = PackedInt32Array(range(count)) if arrays[Mesh.ARRAY_INDEX] == null else arrays[Mesh.ARRAY_INDEX]
			for i in range(0, order.size(), 3):
				if not only.is_valid() or only.call(vertices[base + order[i]].bone):
					for corner in 3:
						out.append(vertices[base + order[i + corner]].point)
			base += count
	return out


## The distance still open along `along` between two drawn surfaces, where they share height
## and side to within `CELL`; negative once one is inside the other, INF when nothing of
## `struck` is in line. Only what stands higher than `above` counts, so feet do not touch.
static func gap(striker: PackedVector3Array, struck: PackedVector3Array, along: Vector3, above: float) -> float:
	var side := Vector3.UP.cross(along)
	var front := {}
	for point in striker:
		if point.y > above:
			var cell := Vector2i(roundi(side.dot(point) / CELL), roundi(point.y / CELL))
			front[cell] = maxf(front.get(cell, -INF), along.dot(point))
	var least := INF
	for point in struck:
		var cell := Vector2i(roundi(side.dot(point) / CELL), roundi(point.y / CELL))
		if front.has(cell):
			least = minf(least, along.dot(point) - float(front[cell]))
	return least


## Points all over `triangles`, no further apart than `step`.
static func spread(triangles: PackedVector3Array, step: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for t in range(0, triangles.size(), 3):
		var a := triangles[t]
		var along := triangles[t + 1] - a
		var across := triangles[t + 2] - a
		var parts := maxi(1, ceili(maxf(along.length(), maxf(across.length(), along.distance_to(across))) / step))
		for i in parts + 1:
			for k in parts + 1 - i:
				out.append(a + along * i / parts + across * k / parts)
	return out


## The least distance between two surfaces given by their points, or `far` when there is none
## shorter.
static func nearest(one: PackedVector3Array, other: PackedVector3Array, far: float) -> float:
	var around := _bounds(one).grow(far)
	var close := PackedVector3Array()
	for point in other:
		if around.has_point(point):
			close.append(point)
	if close.is_empty():
		return far
	around = _bounds(close).grow(far)
	var least := far * far
	for point in one:
		if around.has_point(point):
			for facing in close:
				least = minf(least, point.distance_squared_to(facing))
	return sqrt(least)


static func _bounds(points: PackedVector3Array) -> AABB:
	var box := AABB(points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(point)
	return box


## Lowest height above `ground` of the whole body ("all") and of each named bone's vertices.
static func lowest(skeleton: Skeleton3D, ground: float, bones: Array) -> Dictionary:
	var result := {"all": INF}
	for bone: String in bones:
		result[bone] = INF
	for vertex in posed(skeleton):
		var height: float = vertex.point.y - ground
		result.all = minf(result.all, height)
		if result.has(vertex.bone):
			result[vertex.bone] = minf(result[vertex.bone], height)
	return result


## The sole of each named bone, in world space: the middle of its vertices within half a
## centimetre of its lowest one, so a flat voxel face does not jump between its corners.
static func soles(skeleton: Skeleton3D, bones: Array) -> Dictionary:
	var points := {}
	for vertex in posed(skeleton):
		if vertex.bone in bones:
			(points.get_or_add(vertex.bone, []) as Array).append(vertex.point)
	var result := {}
	for bone: String in points:
		var low := INF
		for point: Vector3 in points[bone]:
			low = minf(low, point.y)
		var sum := Vector3.ZERO
		var count := 0
		for point: Vector3 in points[bone]:
			if point.y < low + 0.005:
				sum += point
				count += 1
		result[bone] = sum / count
	return result


## Every bone's global pose, to compare two frames.
static func bones(skeleton: Skeleton3D) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for i in skeleton.get_bone_count():
		out.append(skeleton.get_bone_global_pose(i))
	return out


## Where a bone's rest "up" now points, in world space.
static func up(skeleton: Skeleton3D, bone: String) -> Vector3:
	var index := skeleton.find_bone(bone)
	var now: Basis = skeleton.global_basis * skeleton.get_bone_global_pose(index).basis
	var rest: Basis = skeleton.global_basis * skeleton.get_bone_global_rest(index).basis
	return (now * rest.inverse() * Vector3.UP).normalized()


## How far a bone's rest "up" now points along world up: -1 is upside down.
static func upright(skeleton: Skeleton3D, bone: String) -> float:
	return up(skeleton, bone).y


## Stance slip the way v1 measured it (tools/art/voxel/anim/core.py @ ba6af630,
## measure_foot_skate): a bone stands while its lowest vertex is within `contact` of the
## ground; its sole is the middle of the vertices in the lowest 1.5 cm of it at rest;
## touchdown and lift-off are trimmed from both ends of each stance (3 frames at 30 fps
## from a stance of 16 or more, 2 from one of 7 or more), and the slip is how far the sole
## drifts from where the trimmed stance began. Call once per frame with the same `state`,
## then `slip` for the largest drift. v1 joined stances across the loop; a stance still open
## when the run stops is a touchdown cut short, counted only when `open` asks for it.
static func track(skeleton: Skeleton3D, bones: Array, ground: float, contact: float, seconds: float, state: Dictionary) -> void:
	var vertices := posed(skeleton)
	if not state.has("soles"):
		var soles := {}
		for bone: String in bones:
			var low := INF
			for vertex in vertices:
				if vertex.bone == bone:
					low = minf(low, vertex.rest.y)
			var chosen: Array[int] = []
			for i in vertices.size():
				if vertices[i].bone == bone and vertices[i].rest.y <= low + 0.015:
					chosen.append(i)
			soles[bone] = chosen
		state.soles = soles
	for bone: String in bones:
		var low := INF
		for vertex in vertices:
			if vertex.bone == bone:
				low = minf(low, vertex.point.y - ground)
		var stance: Array = state.get(bone, [])
		if low > contact:
			if not stance.is_empty():
				_close(state, bone)
				state.erase(bone)
			continue
		var middle := Vector3.ZERO
		for i: int in state.soles[bone]:
			middle += vertices[i].point
		stance.append([seconds, middle / (state.soles[bone] as Array).size()])
		state[bone] = stance


static func slip(state: Dictionary, open := false) -> float:
	for key: Variant in state.keys():
		if key != "soles" and state[key] is Array:
			if open:
				_close(state, key)
			state.erase(key)
	return state.get("worst", 0.0)


## The bones `track` has measured a slip of: each stood through a stance that ended, long enough
## to have moved in it.
static func judged(state: Dictionary) -> Array:
	return (state.get("measured", {}) as Dictionary).keys()


static func _close(state: Dictionary, bone: String) -> void:
	var path: Array = state[bone]
	var length: float = path[-1][0] - path[0][0]
	var trim := 3.0 / 30.0 if length >= 15.5 / 30.0 else (2.0 / 30.0 if length >= 6.5 / 30.0 else 0.0)
	var core := path.filter(func(entry: Array) -> bool:
		return entry[0] >= path[0][0] + trim - 0.0001 and entry[0] <= path[-1][0] - trim + 0.0001)
	# Untrimmed, over every stance, for moves too quick for v1's trimming to judge.
	var raw: float = state.get("raw", 0.0)
	for entry: Array in path:
		raw = maxf(raw, Vector2(entry[1].x - path[0][1].x, entry[1].z - path[0][1].z).length())
	state.raw = raw
	if core.size() > 1:
		(state.get_or_add("measured", {}) as Dictionary)[bone] = true
	var worst: float = state.get("worst", 0.0)
	for entry: Array in core:
		var drift := Vector2(entry[1].x - core[0][1].x, entry[1].z - core[0][1].z).length()
		worst = maxf(worst, drift)
	state.worst = worst
