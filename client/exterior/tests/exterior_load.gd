extends SceneTree
## What the houses of a town cost a frame, in the game's own scene. Plays the normal journey from the
## gate up the high street of its town and out at the far end, at the normal camera and window, and at
## the place where the most is drawn counts the primitives and the draw calls of
##   houses   the scene as it is,
##   hidden   the same without the houses.
## Then times the frames of each, in turns. The counts do not depend on the machine; the times only
## compare within one way of drawing (GPU or Mesa, which the log names).
##
##   just exterior-load build/exterior/<name> [--frames=<number>] [--stop=<number>]
##
## --stop measures at that stop of the walk, to compare two versions of the game at one place.
## Prints one line of JSON a result.

const Driver := preload("res://explore/tests/driver.gd")
const OUT := "/out"
const STOP := 6.0  ## From one place where it is counted to the next [cells].

var drive: Driver
var view: Node3D
var frames := 120
var stop := -1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--frames="):
			frames = argument.to_int()
		elif argument.begins_with("--stop="):
			stop = argument.to_int()
	print(JSON.stringify({"godot": Engine.get_version_info().string, "constants": ClassDB.class_get_enum_constants("RenderingServer", "RenderingInfo"),
			"renderer": RenderingServer.get_video_adapter_name()}))
	root.size = Driver.game_window()
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	var failure := await _measure()
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_EXTERIOR_LOAD_OK")
	quit()


func _measure() -> String:
	var start := drive.here()
	# From the gate where the journey starts, with the back to the land.
	var facing: float = view.port.snapshot.player.facing
	var along := -Vector2(sin(facing), cos(facing)).round()
	var counted: Array[Dictionary] = []
	var stops: Array[Vector2] = [start]
	while stops.size() < 24:
		counted.append(await _count())
		var next := start + along * STOP * stops.size()
		if drive.walk_to(next, func() -> String: return "") != "":
			break
		stops.append(next)
	var told := 0
	var triangles := 0
	var draws := 0
	for house: Node3D in view.houses.get_children():
		told += 1
		for body: MeshInstance3D in house.outside.bodies:
			draws += body.mesh.get_surface_count()
			for surface in body.mesh.get_surface_count():
				triangles += body.mesh.surface_get_array_index_len(surface) / 3
	print(JSON.stringify({"start": [start.x, start.y], "along": [along.x, along.y], "stops": stops.size(), "houses": told,
			"triangles": triangles, "surfaces": draws, "window": [root.size.x, root.size.y],
			"camera": [view.camera.yaw, view.camera.pitch, view.camera.distance]}))
	if told == 0:
		return "no house along the street"
	var names := ["houses", "hidden"]
	var best := stop if stop >= 0 else _most(counted)
	for i in range(stops.size() - 1, best - 1, -1):
		drive.walk_to(stops[i], func() -> String: return "")
	print(JSON.stringify({"most at stop": best, "place": [drive.here().x, drive.here().y]}))
	for name: String in names:
		_show(name)
		print(JSON.stringify({"scene": name}.merged(await _count())))
		if root.get_texture().get_image().save_png("%s/%s.png" % [OUT, name]) != OK:
			return "could not write %s" % name
	var times := {}
	for part in 4:
		for name: String in names:
			_show(name)
			times.get_or_add(name, []).append_array(await _time(ceili(frames / 4.0)))
	for name: String in names:
		var sorted: Array = times[name]
		sorted.sort()
		print(JSON.stringify({"scene": name, "frames": sorted.size(), "median_ms": sorted[sorted.size() / 2], "worst_ms": sorted[-1]}))
	return ""


func _show(name: String) -> void:
	view.houses.visible = name == "houses"


func _most(counted: Array[Dictionary]) -> int:
	var best := 0
	for i in counted.size():
		if counted[i].primitives > counted[best].primitives:
			best = i
	return best


## Of one frame, with everything that fades or loads come to rest.
func _count() -> Dictionary:
	view.camera.reset()  # Walking turned it.
	for i in 6:
		drive.frame(0.5 if i < 4 else 0.0)
		await RenderingServer.frame_post_draw
	var viewport := root.get_viewport_rid()
	var found := {
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
	}
	for pass_: Array in [["seen", RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE], ["shadow", RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW]]:
		found[pass_[0]] = [RenderingServer.viewport_get_render_info(viewport, pass_[1], RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
				RenderingServer.viewport_get_render_info(viewport, pass_[1], RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)]
	return found


## Milliseconds from frame to frame.
func _time(count: int) -> Array[float]:
	var found: Array[float] = []
	for i in 3:
		await RenderingServer.frame_post_draw
	var before := Time.get_ticks_usec()
	for i in count:
		drive.frame(0.0)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		found.append((now - before) / 1000.0)
		before = now
	return found
