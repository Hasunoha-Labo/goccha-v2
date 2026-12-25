extends SceneTree
## Holds the walls the shaders really draw below ground against drawn_cave.gd, which the
## headless tests and, through them, the pointer rest on. Both are drawn flat white on black
## from the same view, and the pixels that differ are counted: walls that stand and feet of
## those that do not, at five turns of the camera and in every shape. Through
## tools/offscreen/run.sh.
## After `--`, --whole reads every wall at its full height instead: the count must then fail.
## just pixels:

const Driver := preload("res://explore/tests/driver.gd")
const Below := preload("res://explore/tests/below_world.gd")
const DrawnCave := preload("res://explore/tests/drawn_cave.gd")
## Share of the drawn pixels that may differ, for smoothed edges.
const ALLOWED := 0.005


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var worst := 0.0
	for place: String in ["abandoned_mine", "rock_cave", "watchtower"]:
		var drive := Driver.new(self, Below.hall(place))
		for i in 30:
			drive.frame()
		for turn in 5:
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-37.0 / Driver.DEGREES_PER_PIXEL, 0.0))
			for i in 60:
				drive.frame()
			worst = maxf(worst, await _differ(drive.view, "%s_%d" % [place, turn]))
		await drive.dispose()
	print("cave shape: at most %.4f of the drawn pixels differ" % worst)
	if worst > ALLOWED:
		push_error("the walls drawn are not the ones the tests read")
		quit(1)
		return
	print("GOCCHA_CAVE_SHAPE_SHOT_OK")
	quit()


func _differ(view: Node3D, title: String) -> float:
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for child in view.get_children():
		if child is Node3D and child != view.terrain and not child is Camera3D:
			child.visible = false
		elif child is CanvasLayer:
			child.visible = false
	var solid: ShaderMaterial = view.terrain.cave.walls._materials.Walls
	var flat := Shader.new()
	flat.code = "shader_type spatial;\nrender_mode unshaded;\n#include \"res://explore/cave/wall.gdshaderinc\"\nvoid fragment() { ALBEDO = vec3(1.0); }\n"
	var lit: Shader = solid.shader
	solid.shader = flat
	for chunk: Node3D in view.terrain.get_children():
		for part in chunk.get_children():
			part.visible = part.name == "Walls"
	view.daylight.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	view.daylight.environment.glow_enabled = false
	view.daylight.environment.background_color = Color.BLACK
	var shown := await _shot()
	for chunk: Node3D in view.terrain.get_children():
		chunk.visible = false
	var copy := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = DrawnCave.joined(DrawnCave.read(view, OS.get_cmdline_user_args().has("--whole")).solid)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	copy.mesh = mesh
	copy.material_override = white
	view.add_child(copy)
	var wanted := await _shot()
	copy.free()
	solid.shader = lit
	for chunk: Node3D in view.terrain.get_children():
		chunk.visible = true
		for part in chunk.get_children():
			part.visible = true
	var drawn := 0
	var differ := 0
	for y in shown.get_height():
		for x in shown.get_width():
			var a := shown.get_pixel(x, y).r
			var b := wanted.get_pixel(x, y).r
			drawn += int(b > 0.5)
			differ += int(absf(a - b) > 0.5)
	shown.save_png("/out/%s_drawn.png" % title)
	wanted.save_png("/out/%s_read.png" % title)
	print("%s: %d pixels drawn, %d differ" % [title, drawn, differ])
	return 1.0 if drawn == 0 else float(differ) / drawn


func _shot() -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()
