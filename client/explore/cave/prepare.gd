extends SubViewport
## Exercise the cave's shader passes once in an isolated viewport. No map,
## journey, actors or hidden observations are read.
const Cave := preload("res://explore/cave/cave.gd")
const Daylight := preload("res://explore/daylight.gd")
const Stair := preload("res://explore/stair_view.gd")


static var _prepared := false


## Draws it once in this run of the game, for the title to do while its loading notice is up: on a
## real GPU the first descent otherwise stands still for about a second. Where nothing is drawn,
## as in a headless run, it does nothing, and it never waits for a drawing that may not come.
static func once(parent: Node) -> void:
	if _prepared or not DisplayServer.window_can_draw() or not RenderingServer.render_loop_enabled:
		return
	_prepared = true
	var preview := new()
	preview.msaa_3d = parent.get_viewport().msaa_3d
	parent.add_child(preview)
	# A frame is drawn after its process_frame, so by the second one it is.
	var tree := parent.get_tree()
	await tree.process_frame
	await tree.process_frame
	preview.queue_free()


func _init() -> void:
	size = Vector2i(32, 32)
	own_world_3d = true
	render_target_update_mode = UPDATE_ONCE


func _ready() -> void:
	var light := Daylight.new()
	add_child(light)
	add_child(light.sun)
	add_child(light.lamp)
	light.lamp.position += Vector3(1, 0, 1)
	light.below = true
	light.environment.fog_enabled = true
	light.environment.fog_mode = Environment.FOG_MODE_DEPTH
	light._apply(Daylight.look(0, true))
	var cave := Cave.new(Vector2i(3, 3), "crypt")
	add_child(cave)
	cave.field.learn({Vector2i(1, 1): {"ground": "rock", "visible": true}})
	var chunk := Node3D.new()
	add_child(chunk)
	cave.walls.build(chunk, Rect2i(0, 0, 3, 3), func(_cell: Vector2i) -> float: return 0.0)
	var ground := MeshInstance3D.new()
	ground.mesh = PlaneMesh.new()
	ground.material_override = cave.ground
	ground.position = Vector3(1.5, 0, 1.5)
	add_child(ground)
	# The paints of what stays on a floor, solid and see-through, without reading any furniture.
	for see_through: bool in [false, true]:
		var own := StandardMaterial3D.new()
		if see_through:
			own.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.mesh = BoxMesh.new()
		batch.mesh.material = cave._paint(own)
		batch.instance_count = 1
		batch.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.3), Vector3(1.2 if see_through else 1.8, 0.2, 1.8)))
		batch.set_instance_color(0, Color.WHITE)
		var lying := MultiMeshInstance3D.new()
		lying.multimesh = batch
		add_child(lying)
	var stairs := Stair.create(Vector3(1.5, 0, 2.3))
	add_child(stairs)
	cave.advance(0.0, [Vector2(1.5, 1.0)], 0.0)
	cave.shade([stairs], [])
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(1.5, 3.5, 4.0)
	camera.rotation_degrees.x = -45.0
