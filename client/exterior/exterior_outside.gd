extends Node3D
## A building seen from outside. Every face of it looks along an axis, so its faces are parted by the
## way they look, and before each frame those that all look away from the camera are left out: about
## half of them, and what is seen stays the same to the pixel. The shadow is cast by a plainer shape.

## Which axis, and which way, the faces of each body look: 0 +x, 1 -x, 2 +y, 3 -y, 4 +z, 5 -z.
var bodies: Array[MeshInstance3D] = []
var shade := MeshInstance3D.new()
var _bounds: Array[AABB] = []


func _init(meshes: Array[ArrayMesh], shape: ArrayMesh) -> void:
	for mesh in meshes:
		var body := MeshInstance3D.new()
		body.mesh = mesh
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bodies.append(body)
		_bounds.append(mesh.get_aabb())
		add_child(body)
	shade.mesh = shape
	shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	add_child(shade)


func _enter_tree() -> void:
	RenderingServer.frame_pre_draw.connect(turn_to_camera)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(turn_to_camera)


func turn_to_camera() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_visible_in_tree():
		return
	var eye := to_local(camera.global_position)
	for face in 6:
		var axis := face / 2
		# The face furthest back is seen from anywhere before it.
		bodies[face].visible = eye[axis] > _bounds[face].position[axis] if face % 2 == 0 else eye[axis] < _bounds[face].end[axis]
