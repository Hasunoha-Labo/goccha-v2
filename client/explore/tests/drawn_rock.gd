extends RefCounted
## The rock a view draws, as world triangles: the look kit's own ridges for the terrain, less
## those the view has taken out of their batches for a low form, plus those low forms as the
## nodes draw them. Independent of which rock the view meant to lower.

const Kit := preload("res://explore/v1_look/kit.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
## Rock further from the place looked at than this cannot stand in front of it [cells].
const AROUND := 4
## The protagonist's drawn height and the width of its trunk and legs [m].
const FIGURE := Vector3(0.36, 0.84, 0.3)


static func around(view: Node3D, at: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var centre := Vector2i(floori(at.x), floori(at.z))
	var area := Rect2i(centre, Vector2i.ONE).grow(AROUND).intersection(Rect2i(Vector2i.ZERO, view.port.area_size()))
	var lowered := low_nodes(view.terrain)
	var batches := {}
	Kit.Grid.new(view.port.terrain(area.grow(1)), view.port.step_size()).build(area, batches)
	for mesh: Mesh in batches:
		if not Kit.Grid._ridges.values().has(mesh):
			continue
		for local: Transform3D in batches[mesh]:
			var pose := Transform3D(Basis.IDENTITY, Vector3(area.position.x, 0, area.position.y)) * local
			if not lowered.has(Vector2i(floori(pose.origin.x), floori(pose.origin.z))):
				out.append_array(pose * mesh.get_faces())
	for cell: Vector2i in lowered:
		if area.has_point(cell):
			for part: MeshInstance3D in lowered[cell].get_children():
				if part.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY and part.visible:
					out.append_array(part.global_transform * part.mesh.get_faces())
	return out


## The nodes drawing rock low, by cell.
static func low_nodes(terrain: Node3D) -> Dictionary:
	var found := {}
	for chunk: Node3D in terrain.get_children():
		for node: Node in chunk.get_children():
			if node.name.begins_with("Low_"):
				found[Vector2i(floori(node.global_position.x), floori(node.global_position.z))] = node
	return found


static func low_cells(terrain: Node3D) -> Array:
	var cells := low_nodes(terrain).keys()
	cells.sort()
	return cells


## A block the size of the figure's trunk and legs, standing at `feet`.
static func figure(feet: Vector3) -> PackedVector3Array:
	var block := BoxMesh.new()
	block.size = FIGURE
	return Transform3D(Basis.IDENTITY, feet + Vector3.UP * FIGURE.y * 0.5) * block.get_faces()
