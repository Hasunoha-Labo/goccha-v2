extends RefCounted
## Small rigid pieces in metres, facing +Z like the wanderer.

static func box(parent: Node3D, at: Vector3, size: Vector3, tint: Color, lit := false) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	if lit:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.emission_enabled = true
		material.emission = tint
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	parent.add_child(part)
	return part
