extends RefCounted
## How much of one drawn thing another hides from a camera: both shapes are projected whole
## onto the camera's pixels, and at every pixel of the thing's silhouette the nearer surface
## wins. Shapes are world triangles, three points each, so a posed skinned body is measured
## by the triangles it is drawn with. Needs no renderer, so it reads the same headless.

## The protagonist's drawn height and the width of its trunk and legs [m].
const FIGURE := Vector3(0.36, 0.84, 0.3)


## A block the size of the figure's trunk and legs, standing at `feet`.
static func figure(feet: Vector3) -> PackedVector3Array:
	var block := BoxMesh.new()
	block.size = FIGURE
	return Transform3D(Basis.IDENTITY, feet + Vector3.UP * FIGURE.y * 0.5) * block.get_faces()


## The world triangles of every mesh shown under `node`, itself included. Mesh data holds
## only the rest pose of a skinned mesh: pass the posed triangles of those as `posed`
## (actor/tests/body_probe.gd `triangles(skeleton)` reads them).
static func drawn(node: Node3D, posed := PackedVector3Array()) -> PackedVector3Array:
	var out := posed.duplicate()
	for part: Node in [node] + node.find_children("*", "MeshInstance3D", true, false):
		if not part is MeshInstance3D or part.mesh == null or not part.is_visible_in_tree():
			continue
		if part.skin == null:
			out.append_array(part.global_transform * part.mesh.get_faces())
		elif posed.is_empty():
			push_error("%s is skinned: its posed triangles are needed" % part.get_path())
	return out


## {share, hidden, pixels}: of the `pixels` whose centre `item` covers as if nothing stood in
## the way, how many `body` is nearer at. Parts off the screen's edge count like the rest.
## What cannot be judged is an error and counts as hidden.
static func hidden(item: PackedVector3Array, body: PackedVector3Array, camera: Camera3D) -> Dictionary:
	var shape := _project(item, camera)
	var area := Rect2i()
	for i in shape.size():
		var pixel := Rect2i(Vector2i(floori(shape[i].x), floori(shape[i].y)), Vector2i.ONE)
		area = pixel if i == 0 else area.merge(pixel)
	var own := _nearest(shape, area)
	var other := _nearest(_project(body, camera), area)
	var pixels := 0
	var lost := 0
	for i in own.size():
		if own[i] < INF:
			pixels += 1
			if other[i] < own[i]:
				lost += 1
	if pixels == 0:
		push_error("the item covers no pixel")
		return {"share": 1.0, "hidden": 0, "pixels": 0}
	return {"share": float(lost) / pixels, "hidden": lost, "pixels": pixels}


## Screen pixels, with the depth the depth buffer interpolates (nearer is smaller) as z.
static func _project(triangles: PackedVector3Array, camera: Camera3D) -> PackedVector3Array:
	var size := camera.get_viewport().get_visible_rect().size
	var to_clip := camera.get_camera_projection() * Projection(camera.get_camera_transform().affine_inverse())
	var out := PackedVector3Array()
	for t in range(0, triangles.size(), 3):
		var corners := PackedVector3Array()
		for i in 3:
			var point := triangles[t + i]
			var clip := to_clip * Vector4(point.x, point.y, point.z, 1.0)
			if clip.z < -clip.w:
				continue
			corners.append(Vector3((clip.x / clip.w + 1.0) * 0.5 * size.x,
					(1.0 - clip.y / clip.w) * 0.5 * size.y, clip.z / clip.w))
		if corners.size() == 3:
			out.append_array(corners)
		elif not corners.is_empty():
			push_error("a triangle crosses the camera's near plane")
	return out


## The nearest depth at each pixel centre of `area`, row by row; INF where nothing is.
static func _nearest(corners: PackedVector3Array, area: Rect2i) -> PackedFloat64Array:
	var depth := PackedFloat64Array()
	depth.resize(area.get_area())
	depth.fill(INF)
	for t in range(0, corners.size(), 3):
		var a := corners[t]
		var b := corners[t + 1]
		var c := corners[t + 2]
		var twice := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
		if twice == 0.0:
			continue
		var left := maxi(area.position.x, floori(minf(a.x, minf(b.x, c.x))))
		var right := mini(area.end.x, ceili(maxf(a.x, maxf(b.x, c.x))))
		var top := maxi(area.position.y, floori(minf(a.y, minf(b.y, c.y))))
		var bottom := mini(area.end.y, ceili(maxf(a.y, maxf(b.y, c.y))))
		for y in range(top, bottom):
			for x in range(left, right):
				var px := x + 0.5
				var py := y + 0.5
				var of_b := ((px - a.x) * (c.y - a.y) - (py - a.y) * (c.x - a.x)) / twice
				var of_c := ((b.x - a.x) * (py - a.y) - (b.y - a.y) * (px - a.x)) / twice
				if of_b < 0.0 or of_c < 0.0 or of_b + of_c > 1.0:
					continue
				var i := (y - area.position.y) * area.size.x + x - area.position.x
				depth[i] = minf(depth[i], a.z + of_b * (b.z - a.z) + of_c * (c.z - a.z))
	return depth
