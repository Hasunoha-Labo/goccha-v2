extends RefCounted
## Draws the trees that stand before a body see-through and lets them come back. A tree has one
## value however many cells it reaches over, and goes by the cell it is rooted in. Its foot stays
## solid, the shadow stays that of the whole tree, and the pointer meets what is drawn.
##
## A tree is what Kit.thin() knows: its foot and the rest of it as two meshes, how far it reaches,
## and the materials of the rest. Another kind of plant needs an entry there and nothing here.

const Kit := preload("res://explore/v1_look/kit.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
## Between a tree's own two passes when trees on their way are sorted by how far off they are [m].
const APART := 0.002

## How far each tree has gone, from 0, whole, to 1, and how fast it goes on [1/s], by its cell.
var _gone: Dictionary[Vector2i, Vector2] = {}
var _settled := false


## Thins the trees in `cells` and brings all others back. The first call shows the end state at
## once. `find` gives the record of a cell's tree as Kit.chunk() keeps it, or an empty one.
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
		var tree: Array = find.call(cell)
		if not tree.is_empty():
			_draw(cell, tree, _gone[cell].x)
		if tree.is_empty() or (goal == 0.0 and next == Vector2.ZERO):
			_gone.erase(cell)
	_settled = true


## A chunk drawn anew gets its thinned trees again here.
static func _draw(cell: Vector2i, tree: Array, gone: float) -> void:
	var form := Kit.thin(tree[2])
	var batch: MultiMeshInstance3D = tree[3]
	var chunk := batch.get_parent() as Node3D
	var title := "Thin_%d_%d" % [cell.x, cell.y]
	var drawn := chunk.get_node_or_null(title) as Node3D
	# What the pointer meets: where less than half shows, it passes.
	tree[0] = tree[2] if SeeThrough.shown(gone) >= 0.5 else form.foot
	if gone <= 0.0:
		if drawn != null:
			batch.multimesh.set_instance_transform(tree[4], drawn.transform)
			drawn.free()
		return
	if drawn == null:
		var place: Transform3D = chunk.transform.affine_inverse() * tree[1]
		batch.multimesh.set_instance_transform(tree[4], Transform3D(Basis.from_scale(Vector3.ZERO), place.origin))
		drawn = _build(form, tree[2])
		drawn.name = title
		drawn.transform = place
		chunk.add_child(drawn)
	for part: String in ["LeavingClaim", "Leaving"]:
		drawn.get_node(part).visible = gone < 1.0
	for part: String in ["Leaving", "Staying"]:
		(drawn.get_node(part) as MeshInstance3D).set_instance_shader_parameter("gone", gone)


static func _build(form: Dictionary, whole: Mesh) -> Node3D:
	var drawn := Node3D.new()
	for part: Array in [["Foot", form.foot, null, 0.0], ["LeavingClaim", form.rest, form.claim, -APART],
			["Leaving", form.rest, form.leaving, 0.0], ["Staying", form.rest, form.staying, 0.0], ["Shadow", whole, null, 0.0]]:
		var node := MeshInstance3D.new()
		node.name = part[0]
		node.mesh = part[1]
		node.material_override = part[2]
		node.sorting_offset = part[3]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if part[0] == "Shadow" \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		drawn.add_child(node)
	return drawn


## The materials of a kind of tree whose faces `claim`, are drawn and `give_back` with these
## shaders; `fill` sets each one's own uniforms. They take `gone`, `leaving` and `rest` as
## tree.gdshaderinc and tree_faces.gdshader do.
static func materials(claim: Shader, faces: Shader, give_back: Shader, fill := func(_made: ShaderMaterial) -> void: pass) -> Dictionary:
	var first := ShaderMaterial.new()
	first.shader = claim
	var leaving := ShaderMaterial.new()
	leaving.shader = faces
	leaving.set_shader_parameter("leaving", true)
	for made: ShaderMaterial in [first, leaving]:
		made.set_shader_parameter("rest", SeeThrough.REST)
		made.render_priority = SeeThrough.LEAVING_PRIORITY
		fill.call(made)
	return {"claim": first, "leaving": leaving, "staying": SeeThrough.passes(claim, faces, give_back, fill)}
