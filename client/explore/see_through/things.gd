extends RefCounted
## Draws what stands before a body see-through and lets it come back: a tree, a house, whatever
## else stands free. A thing has one value however far it reaches, and goes by the cell it is rooted
## in. Its foot stays solid, the shadow stays that of the whole, and the pointer meets what is drawn.
## What a thing is made of or called plays no part: form.gd parts its mesh.

const Form := preload("res://explore/see_through/form.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
## Between a thing's own passes when things on their way are sorted by how far off they are [m].
const APART := 0.002
## How far a thing may reach beyond the cells it is found in, as a tree does with its boughs and a
## house with its eaves [m].
const OVERHANG := 0.6


## A thing as whoever draws it keeps it. `place` puts its mesh in the world.
class Standing:
	## The one it goes by, however many it stands in.
	var cell: Vector2i
	var whole: Mesh
	var form: Form
	var place: Transform3D
	## What the see-through parts hang from.
	var holder: Node3D
	## Whether the whole is drawn as a MultiMeshInstance3D: Foot and Shadow then use a 1-instance
	## MultiMeshInstance3D too, sharing the instanced shader variant already compiled when loaded.
	var instanced := false
	## Takes the whole out of what is drawn, or puts it back.
	var take_out: Callable
	## Tells which mesh the pointer meets.
	var meet: Callable
	## How much of it is only remembered, and what is laid over it for that.
	var memory := 0.0
	var overlay: Material


	## Whether it hides some of a body `half` as wide standing at `point` from `eye`. Decided by its
	## boxes: one that reaches into the band between the two hides the body if it is higher than the
	## lowest line of sight where that enters it.
	func hides(point: Vector3, eye: Vector3, half: float) -> bool:
		var back := place.affine_inverse()
		var foot := back * point
		var to := back * eye
		var flat := Vector2(to.x - foot.x, to.z - foot.z)
		var far := flat.length()
		var way := flat / far
		for box in form.boxes:
			var enters := _enters(box, Vector2(foot.x, foot.z), way, half)
			if enters < far and box.end.y > foot.y + (to.y - foot.y) / far * maxf(enters, 0.0):
				return true
		return false

	## How far along the band the box begins, or INF where it stands beside or behind.
	static func _enters(box: AABB, from: Vector2, way: Vector2, half: float) -> float:
		var corners: Array[Vector2] = []
		for corner: Vector2 in [Vector2(box.position.x, box.position.z), Vector2(box.end.x, box.position.z),
				Vector2(box.end.x, box.end.z), Vector2(box.position.x, box.end.z)]:
			corners.append(Vector2((corner - from).dot(way), way.cross(corner - from)))
		var first := INF
		var last := -INF
		for i in 4:
			var a := corners[i]
			var b := corners[(i + 1) % 4]
			if absf(a.y) < half:
				first = minf(first, a.x)
				last = maxf(last, a.x)
			for side: float in [-half, half]:
				if (a.y < side) != (b.y < side):
					var x := lerpf(a.x, b.x, (side - a.y) / (b.y - a.y))
					first = minf(first, x)
					last = maxf(last, x)
		return first if last > 0.0 else INF


## How far each thing has gone, from 0, whole, to 1, and how fast it goes on [1/s], by its cell.
var _gone: Dictionary[Vector2i, Vector2] = {}
var _settled := false


## Thins the things in `cells` and brings all others back. The first call shows the end state at
## once. `find` gives what stands in a cell as a Standing, or null.
func advance(cells: Dictionary, find: Callable, delta: float) -> void:
	for cell: Vector2i in cells:
		if not _gone.has(cell):
			_gone[cell] = Vector2.ZERO
	for cell: Vector2i in _gone.keys():
		var goal := 1.0 if cells.has(cell) else 0.0
		var next := SeeThrough.follow(_gone[cell].x - goal, _gone[cell].y, maxf(delta, 0.0))
		if not _settled or SeeThrough.arrived(next.x, next.y):
			next = Vector2.ZERO
		_gone[cell] = Vector2(goal + next.x, next.y)
		var thing: Standing = find.call(cell)
		if thing != null:
			_draw("Thin_%d_%d" % [cell.x, cell.y], thing, _gone[cell].x)
		if thing == null or (goal == 0.0 and next == Vector2.ZERO):
			_gone.erase(cell)
	_settled = true


## What is drawn anew gets its see-through parts again here.
static func _draw(title: String, thing: Standing, gone: float) -> void:
	var drawn := thing.holder.get_node_or_null(title) as Node3D
	# Where less than half shows, the pointer passes.
	thing.meet.call(thing.whole if SeeThrough.shown(gone) >= 0.5 else thing.form.foot)
	if gone <= 0.0:
		thing.take_out.call(false)
		if drawn != null:
			drawn.free()
		return
	if drawn == null:
		thing.take_out.call(true)
		drawn = _build(thing)
		drawn.name = title
		drawn.transform = thing.holder.global_transform.affine_inverse() * thing.place
		thing.holder.add_child(drawn)
	drawn.get_node("Foot").material_overlay = thing.overlay
	for part: String in ["Foot", "Shadow"]:
		OwnLook.calm(drawn.get_node(part), thing.memory, part == "Foot")
	for part: String in ["LeavingClaim", "Leaving", "LeavingDim", "Keep"]:
		drawn.get_node(part).visible = gone < 1.0 and (part != "LeavingDim" or thing.memory > 0.0)
	drawn.get_node("StayingDim").visible = thing.memory > 0.0
	for part: String in ["LeavingClaim", "Leaving", "LeavingDim", "Staying", "StayingDim", "Keep"]:
		var node: MeshInstance3D = drawn.get_node(part)
		node.set_instance_shader_parameter("gone", gone)
		node.set_instance_shader_parameter("memory", thing.memory)


static func _build(thing: Standing) -> Node3D:
	var form := thing.form
	var drawn := Node3D.new()
	for part: Array in [["Foot", form.foot, "", 0.0], ["LeavingClaim", form.rest, "claim", -APART],
			["LeavingDim", form.rest, "leaving_dim", 0.0], ["Leaving", form.rest, "leaving", APART],
			["StayingDim", form.rest, "staying_dim", 0.0], ["Staying", form.rest, "staying", 0.0], ["Keep", form.rest, "keep", 0.0],
			["Shadow", thing.whole, "", 0.0]]:
		var node: GeometryInstance3D
		if thing.instanced and part[2] == "":
			var batch := MultiMeshInstance3D.new()
			var instances := MultiMesh.new()
			instances.transform_format = MultiMesh.TRANSFORM_3D
			instances.mesh = part[1]
			instances.instance_count = 1
			instances.set_instance_transform(0, Transform3D.IDENTITY)
			batch.multimesh = instances
			node = batch
		else:
			var single := MeshInstance3D.new()
			single.mesh = part[1]
			if part[2] != "":
				for i in form.materials.size():
					single.set_surface_override_material(i, form.materials[i][part[2]])
			node = single
		node.name = part[0]
		node.sorting_offset = part[3]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if part[0] == "Shadow" \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		drawn.add_child(node)
	return drawn
