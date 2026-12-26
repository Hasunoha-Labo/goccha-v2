extends RefCounted
## What a skinned body is made of, for its fall (fall_body.gd): which bones carry it, and per
## bone which way it runs, where it ends, how much it weighs and the box that meets the ground.
## The bones of a voxel rig all face the same way, so none of this can be read off the bones; it
## comes from the mesh. A part that runs along the axes at rest, as most do, keeps the box the
## engine already has for each bone; one that runs aslant (a spider's leg, a wing) would get a
## box far larger than itself, so its box is made again along the way its points spread.
##
## Ported from v1 @ 97d5acbc: src/view/voxel_ragdoll_shape.gd, and the choice of bones from
## src/view/voxel_ragdoll_3d.gd. New here: a part's `girth`, for the things that stand about.

## At most this many points tell which way an aslant part runs; larger meshes are thinned evenly.
const MAX_SAMPLES := 4000
## A part's points this little correlated between axes (determinant of their correlation; 1 along
## the axes, 0 a slanted rod) run along the axes.
const ALIGNED_MIN := 0.5
## Shares of the body's height: the radius of a part with a mesh (what meets the ground is its
## box), and the radius and length of one without.
const RADIUS_MIN := 0.015
const BARE_RADIUS := 0.04
const BARE_REACH := 0.12
## A part shorter than this share of the height counts as BARE_REACH long.
const REACH_MIN := 0.03
## The end of a part lies this far along the way to the end of its mesh.
const TIP_INSET := 0.85
const MAX_CACHE := 64
## Bones that carry nothing: lids, brows and the eyes of the dead.
const COSMETIC_BONES: Array[String] = ["eye_core", "eyes_happy"]
const COSMETIC_PREFIXES: Array[String] = ["eyelid", "ko_", "brow_"]


## A stiff thing in a hand: the bone it hangs from, where it is gripped in that bone's space, and
## its box from there.
class Held:
	var bone := -1
	var place := Transform3D.IDENTITY
	var box := AABB()


class Part:
	## -1 for what is held.
	var bone := -1
	## Place of the bone's parent among the parts, or -1.
	var parent := -1
	var name := ""
	## Where the bone is at rest, in the skeleton's space.
	var rest := Transform3D.IDENTITY
	## The way it runs (unit, ZERO when it runs nowhere) and, for a part nothing hangs from, its
	## end; both in the bone's own space, as is `hull`, the eight corners of its box.
	var axis := Vector3.ZERO
	var tip := Vector3.ZERO
	var hull := PackedVector3Array()
	var radius := 0.0
	var girth := 0.0
	## Only the ratios between parts mean anything.
	var mass := 0.0


class Shape:
	var height := 0.0
	## Parents before children.
	var parts: Array[Part] = []


class Surface:
	var points := PackedVector3Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var per := 0
	## Per bind of the skin: the bone, and the way from the mesh's space into that bone's.
	var bind_bones := PackedInt32Array()
	var to_bone: Array[Transform3D] = []


static var _cache := {}


## The shape of the body as it is dressed now. It does not depend on the pose, and is kept for
## every skeleton that shows the same meshes.
static func measure(skeleton: Skeleton3D) -> Shape:
	var meshes := _skinned_meshes(skeleton)
	var key := _cache_key(skeleton, meshes)
	if _cache.has(key):
		return _cache[key]
	var order := carrying_bones(skeleton)
	var surfaces := _surfaces(skeleton, meshes)
	var clouds := _clouds(surfaces)
	var boxes := _bone_boxes(skeleton, meshes)
	var shape := Shape.new()
	shape.height = _height(skeleton, meshes)
	var slots := {}
	var far_kid := {}
	for bone in order:
		slots[bone] = slots.size()
		var parent := skeleton.get_bone_parent(bone)
		var offset := skeleton.get_bone_rest(bone).origin
		if not far_kid.has(parent) or offset.length() > (far_kid[parent] as Vector3).length():
			far_kid[parent] = offset
	var aslant := {}
	for bone in order:
		if boxes.has(bone) and clouds.has(bone):
			var axes := _aslant_axes(boxes[bone], clouds[bone])
			if axes.x != Vector3.ZERO:
				aslant[bone] = axes
	boxes.merge(_aslant_hulls(surfaces, aslant), true)
	for bone in order:
		var hull: PackedVector3Array = boxes.get(bone, PackedVector3Array())
		var part := _part(_axis(skeleton, bone, far_kid.get(bone, Vector3.ZERO), hull, shape.height), hull, shape.height)
		if far_kid.has(bone):
			part.tip = Vector3.ZERO
		part.bone = bone
		part.parent = slots.get(skeleton.get_bone_parent(bone), -1)
		part.name = skeleton.get_bone_name(bone)
		part.rest = skeleton.get_bone_global_rest(bone)
		shape.parts.append(part)
	if not key.is_empty():
		if _cache.size() >= MAX_CACHE:
			_cache.erase(_cache.keys()[0])
		_cache[key] = shape
	return shape


## The body with a thing in its hand, as one more part of it. The thing meets the ground and
## nothing that stands about, as when it is swung.
static func holding(body: Shape, held: Held) -> Shape:
	var out := Shape.new()
	out.height = body.height
	out.parts = body.parts.duplicate()
	var way := held.box.get_longest_axis()
	var far := way if held.box.end.dot(way) > -held.box.position.dot(way) else -way
	var hull := PackedVector3Array()
	for corner in 8:
		hull.append(held.box.get_endpoint(corner))
	var part := _part(far, hull, body.height)
	part.girth = -INF
	part.name = "held"
	for slot in body.parts.size():
		if body.parts[slot].bone == held.bone:
			part.parent = slot
			part.rest = body.parts[slot].rest * held.place
	if part.parent >= 0:
		out.parts.append(part)
	return out


## The bones that carry the body, parents before children.
static func carrying_bones(skeleton: Skeleton3D) -> PackedInt32Array:
	var out := PackedInt32Array()
	var queue := skeleton.get_parentless_bones()
	var head := 0
	while head < queue.size():
		var bone := queue[head]
		head += 1
		if _is_cosmetic(skeleton.get_bone_name(bone)):
			continue
		out.append(bone)
		queue.append_array(skeleton.get_bone_children(bone))
	return out


static func _is_cosmetic(bone_name: String) -> bool:
	if bone_name in COSMETIC_BONES:
		return true
	for prefix in COSMETIC_PREFIXES:
		if bone_name.begins_with(prefix):
			return true
	return false


## [] when a mesh has no skin, which is not kept.
## Keyed by every input measure() reads: skeleton bone names, parents and rest transforms, plus each
## visible skinned mesh's identity, surfaces, bounds and resolved rest binds (not Skin instance ID).
static func _cache_key(skeleton: Skeleton3D, meshes: Array[MeshInstance3D]) -> Array:
	var bone_count := skeleton.get_bone_count()
	var key: Array = [bone_count]
	for bone in bone_count:
		key.append(skeleton.get_bone_parent(bone))
		key.append(skeleton.get_bone_name(bone))
		key.append(skeleton.get_bone_rest(bone))
	key.append(meshes.size())
	for drawn in meshes:
		if drawn.skin == null:
			return []
		key.append(drawn.mesh.get_instance_id())
		key.append(drawn.mesh.get_surface_count())
		key.append(drawn.mesh.get_aabb())
		var binds := _binds(skeleton, drawn.skin)
		key.append(binds.size())
		for bind: Array in binds:
			key.append(bind[0])
			key.append(bind[1])
	return key


static func _skinned_meshes(skeleton: Skeleton3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for child in skeleton.get_children():
		var drawn := child as MeshInstance3D
		if drawn != null and drawn.visible and drawn.mesh != null:
			out.append(drawn)
	return out


static func _height(skeleton: Skeleton3D, meshes: Array[MeshInstance3D]) -> float:
	var low := INF
	var high := -INF
	for bone in skeleton.get_bone_count():
		var y := skeleton.get_bone_global_rest(bone).origin.y
		low = minf(low, y)
		high = maxf(high, y)
	for drawn in meshes:
		var box := drawn.mesh.get_aabb()
		low = minf(low, box.position.y)
		high = maxf(high, box.end.y)
	return maxf(high - low, 0.1)


static func _surfaces(skeleton: Skeleton3D, meshes: Array[MeshInstance3D]) -> Array[Surface]:
	var out: Array[Surface] = []
	for drawn in meshes:
		var bones := PackedInt32Array()
		var to_bone: Array[Transform3D] = []
		for bind in _binds(skeleton, drawn.skin):
			bones.append(bind[0])
			to_bone.append(bind[1])
		for index in drawn.mesh.get_surface_count():
			var arrays := drawn.mesh.surface_get_arrays(index)
			if arrays[Mesh.ARRAY_VERTEX] == null or arrays[Mesh.ARRAY_BONES] == null or arrays[Mesh.ARRAY_WEIGHTS] == null:
				continue
			var surface := Surface.new()
			surface.points = arrays[Mesh.ARRAY_VERTEX]
			surface.bones = arrays[Mesh.ARRAY_BONES]
			surface.weights = PackedFloat32Array(arrays[Mesh.ARRAY_WEIGHTS])
			if surface.points.is_empty():
				continue
			@warning_ignore("integer_division")
			surface.per = surface.bones.size() / surface.points.size()
			surface.bind_bones = bones
			surface.to_bone = to_bone
			out.append(surface)
	return out


## Per bind of `skin`: [its bone, the way from the mesh's space into that bone's]. A bone may have
## several: what hangs from it is moved by turning a bind of its own (parts_sway.gd), added after
## the bone's first. At rest all of them stand where the first does, so none is read in mid-swing.
static func _binds(skeleton: Skeleton3D, skin: Skin) -> Array[Array]:
	var out: Array[Array] = []
	if skin == null:
		for bone in skeleton.get_bone_count():
			out.append([bone, skeleton.get_bone_global_rest(bone).affine_inverse()])
		return out
	var still := {}
	for bind in skin.get_bind_count():
		var bone := skin.get_bind_bone(bind)
		if bone < 0:
			bone = skeleton.find_bone(skin.get_bind_name(bind))
		out.append([bone, still.get_or_add(bone, skin.get_bind_pose(bind))])
	return out


## Per bone the corners of the box about the points of all its binds, from the boxes the renderer
## keeps per bind. A mesh over another leaves the bones that one has a box for as they are.
static func _bone_boxes(skeleton: Skeleton3D, meshes: Array[MeshInstance3D]) -> Dictionary:
	var hulls := {}
	for drawn in meshes:
		var binds := _binds(skeleton, drawn.skin)
		var boxes := {}
		var to_bone := {}
		for index in drawn.mesh.get_surface_count():
			var data := RenderingServer.mesh_get_surface(drawn.mesh.get_rid(), index)
			var found: Array = data.get("bone_aabbs", [])
			for bind in mini(found.size(), binds.size()):
				var box: AABB = found[bind]
				var bone: int = binds[bind][0]
				if box.size.x < 0.0 or box.size == Vector3.ZERO or bone < 0 or hulls.has(bone):
					continue
				boxes[bone] = (boxes[bone] as AABB).merge(box) if boxes.has(bone) else box
				to_bone[bone] = binds[bind][1]
		for bone: int in boxes:
			var corners := PackedVector3Array()
			for corner in 8:
				corners.append((to_bone[bone] as Transform3D) * (boxes[bone] as AABB).get_endpoint(corner))
			hulls[bone] = corners
	return hulls


## Per bone a thinned sample of the points it weighs most on, in its own space.
static func _clouds(surfaces: Array[Surface]) -> Dictionary:
	var total := 0
	for surface in surfaces:
		total += surface.points.size()
	var stride := maxi(1, ceili(float(total) / MAX_SAMPLES))
	var clouds := {}
	for surface in surfaces:
		for vertex in range(0, surface.points.size(), stride):
			var best := -1
			var most := 0.0
			for k in surface.per:
				var weight := surface.weights[vertex * surface.per + k]
				if weight > most:
					most = weight
					best = surface.bones[vertex * surface.per + k]
			if best < 0 or best >= surface.bind_bones.size() or surface.bind_bones[best] < 0:
				continue
			var cloud: Array = clouds.get_or_add(surface.bind_bones[best], [])
			cloud.append(surface.to_bone[best] * surface.points[vertex])
	return clouds


## The boxes of the aslant parts, along their own axes, about every point they have any weight
## on: a skinned point lies between where its bones have it, so with every box above the ground
## no point is below it.
static func _aslant_hulls(surfaces: Array[Surface], aslant: Dictionary) -> Dictionary:
	var out := {}
	for bone: int in aslant:
		var axes: Basis = aslant[bone]
		var low := Vector3.INF
		var high := -Vector3.INF
		for surface in surfaces:
			var first := surface.bind_bones.find(bone)
			if first < 0:
				continue
			var along := Transform3D(axes.transposed(), Vector3.ZERO) * surface.to_bone[first]
			for entry in surface.bones.size():
				if surface.bind_bones[surface.bones[entry]] != bone or surface.weights[entry] <= 0.0:
					continue
				@warning_ignore("integer_division")
				var at := along * surface.points[entry / surface.per]
				low = low.min(at)
				high = high.max(at)
		if low.x > high.x:
			continue
		var box := AABB(low, high - low)
		var corners := PackedVector3Array()
		for corner in 8:
			corners.append(axes * box.get_endpoint(corner))
		out[bone] = corners
	return out


## The way a part runs: to its furthest child, else to the middle of its box, else on from its
## parent.
static func _axis(skeleton: Skeleton3D, bone: int, far_kid: Vector3, hull: PackedVector3Array, height: float) -> Vector3:
	var least := REACH_MIN * height
	if far_kid.length() >= least * 0.1:
		return far_kid.normalized()
	if not hull.is_empty():
		var middle := (hull[0] + hull[7]) * 0.5
		if middle.length() >= least:
			return middle.normalized()
	var rest := skeleton.get_bone_rest(bone)
	var onward := rest.basis.orthonormalized().inverse() * rest.origin
	if skeleton.get_bone_parent(bone) >= 0 and onward.length() >= least * 0.1:
		return onward.normalized()
	return Vector3.ZERO


static func _part(axis: Vector3, hull: PackedVector3Array, height: float) -> Part:
	var part := Part.new()
	part.axis = axis
	part.tip = axis * BARE_REACH * height
	part.radius = BARE_RADIUS * height
	part.girth = part.radius
	part.mass = BARE_REACH * height * part.radius * part.radius
	part.hull = hull
	if hull.is_empty():
		return part
	part.radius = RADIUS_MIN * height
	var edges := [hull[0].distance_to(hull[1]), hull[0].distance_to(hull[2]), hull[0].distance_to(hull[4])]
	part.mass = maxf(edges[0] * edges[1] * edges[2], part.mass)
	edges.sort()
	# Half as thick as it is across its two shorter sides.
	part.girth = (edges[0] + edges[1]) * 0.25
	var reach := 0.0
	for corner in hull:
		reach = maxf(reach, corner.dot(axis))
	if reach >= REACH_MIN * height:
		part.tip = axis * reach * TIP_INSET
	return part


## The axes an aslant part's points spread along, or zero axes for one that runs along its box.
static func _aslant_axes(corners: PackedVector3Array, cloud: Array) -> Basis:
	var none := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	var frame := Basis((corners[4] - corners[0]).normalized(), (corners[2] - corners[0]).normalized(),
		(corners[1] - corners[0]).normalized())
	if absf(frame.determinant()) < 0.5:
		return none
	var into := frame.inverse()
	var mean := Vector3.ZERO
	for point: Vector3 in cloud:
		mean += into * (point - corners[0]) / cloud.size()
	var own := Vector3.ZERO
	var xy := 0.0
	var xz := 0.0
	var yz := 0.0
	for point: Vector3 in cloud:
		var d := into * (point - corners[0]) - mean
		own += d * d
		xy += d.x * d.y
		xz += d.x * d.z
		yz += d.y * d.z
	var spread := Basis(Vector3(own.x, xy, xz), Vector3(xy, own.y, yz), Vector3(xz, yz, own.z))
	var apart := own.x * own.y * own.z
	if apart <= 0.0 or spread.determinant() >= ALIGNED_MIN * apart:
		return none
	return frame * _principal_axes(spread)


## Eigenvectors of a symmetric matrix as columns, by Jacobi's rotations.
static func _principal_axes(symmetric: Basis) -> Basis:
	var matrix := symmetric
	var axes := Basis.IDENTITY
	for sweep in 6:
		for third in 3:
			var p := (third + 1) % 3
			var q := (third + 2) % 3
			if absf(matrix[p][q]) < 1e-12:
				continue
			var turn := Basis(Basis.IDENTITY[third], 0.5 * atan2(2.0 * matrix[p][q], matrix[p][p] - matrix[q][q]))
			matrix = turn.transposed() * matrix * turn
			axes = axes * turn
	return axes
