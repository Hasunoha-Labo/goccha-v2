extends SubViewport
## Makes all trees and rocks ready while the land loads, or the first of them to come into view, to be lit or to be
## seen through would stand the game still in the middle of a walk. Their meshes, far ones and forms are built, and each
## is drawn once, aside, whole and on its way to being seen through, by the code that draws it in the game: this
## renderer makes a shader only as it draws with it, and offers no way to do so earlier. A house is seen through with
## the same shaders. Reads no journey.

const Daylight := preload("res://explore/daylight.gd")
const Form := preload("res://explore/see_through/form.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Plants := preload("res://plants/plants.gd")
const Things := preload("res://explore/see_through/things.gd")
## Between one that the lamp reaches and one that it does not, which the renderer draws by two shaders [m].
const APART := 40.0

static var _drawn := false


## Once in a run of the game. Where nothing is drawn, as in a headless run, it only builds.
static func standing(parent: Node, draws := DisplayServer.window_can_draw() and RenderingServer.render_loop_enabled) -> void:
	for mesh in Kit.standing():
		Form.of(mesh).foot
		Plants.far_of(mesh)
	if _drawn or not draws:
		return
	_drawn = true
	var aside := new()
	aside.msaa_3d = parent.get_viewport().msaa_3d
	parent.add_child(aside, false, INTERNAL_MODE_BACK)
	RenderingServer.frame_post_draw.connect(aside.queue_free, CONNECT_ONE_SHOT)


func _init() -> void:
	size = Vector2i(32, 32)
	own_world_3d = true
	render_target_update_mode = UPDATE_ONCE


func _ready() -> void:
	var light := Daylight.new()
	add_child(light)
	add_child(light.sun)
	add_child(light.lamp)
	light.environment.fog_enabled = true
	light.environment.fog_mode = Environment.FOG_MODE_DEPTH
	# An evening: the sun casts shadows and the lamp is lit.
	light._apply(Daylight.look(18 * 60, false))
	for mesh in _unlike():
		for z: float in [0.0, -APART]:
			_draw_all_ways(mesh, z)
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(0.0, 1.0, 3.0)


## The trees and rocks, but one for all that are alike to the renderer: of the same materials, laid out alike.
static func _unlike() -> Array:
	var found := {}
	for mesh in Kit.standing():
		found[range(mesh.get_surface_count()).map(func(i: int) -> Array: return [mesh.surface_get_material(i), mesh.surface_get_format(i)])] = mesh
	return found.values()


## As terrain_view.gd does.
func _draw_all_ways(mesh: ArrayMesh, z: float) -> void:
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.mesh = mesh
	instances.instance_count = 1
	instances.set_instance_transform(0, Transform3D.IDENTITY)
	var whole := MultiMeshInstance3D.new()
	whole.multimesh = instances
	whole.position.z = z
	add_child(whole)
	var thing := Things.Standing.new()
	thing.whole = mesh
	thing.form = Form.of(mesh)
	thing.place = whole.transform
	thing.holder = whole
	thing.instanced = true
	thing.take_out = func(_out: bool) -> void: pass
	thing.meet = func(_mesh: Mesh) -> void: pass
	Things._draw("Thin", thing, 0.5)
