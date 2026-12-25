extends SceneTree
## What a town of these buildings costs a frame, in the game's own scene. Plays the normal journey
## down the street of its town at the normal camera and window, and at the place where the most is
## drawn counts the primitives and the draw calls of
##   today      the scene as it is,
##   buildings  the one-cell houses taken out, and a building on every lot of both sides in two rows,
##   hidden     those buildings hidden and today's houses back.
## Then times the frames of each, in turns. The counts do not depend on the machine; the times only
## compare within one way of drawing (GPU or Mesa, which the log names). Where the game has no res://exterior/, `today` alone is
## measured, so a copy of this file measures main.
##
##   just exterior-load build/exterior/<name> [--frames=<number>] [--stop=<number>] [--apart]
##
## --stop measures at that stop of the walk, to compare two versions of the game at one place.
## --apart draws the meshes for looking inside, by storey, layer and side, in place of the outside.
## Prints one line of JSON a result.

const Driver := preload("res://explore/tests/driver.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const SOURCE := "res://exterior/exterior.gd"
const OUT := "/out"
const DOORSTEP := 1.5  ## From the middle of the street to a front [cells].
const GAP := 1  ## Between two buildings of a row [cells].
const LANE := 2  ## Between the two rows of a side [cells].
const STOP := 3.0  ## The game's lots are this far apart.
const LOTS := [
	["inn", [["#w#w#w#", "w.....w", "#.....#", "w.....w", "#w#d#w#"], ["#w#w#w#", "w.....w", "#.....#", "w.....w", "#w#w#w#"]]],
	["house", [["##w##", "w...w", "#...#", "#wd##"]]],
	["shop", [["#w##", "w..w", "#..#", "w..w", "#wd#"], ["#w##", "w..w", "#..#", "w..w", "#ww#"]]],
	["smithy", [["#####", "#...w", "w...#", "#d#w#"]]],
	["house", [["#w#w#", "w...w", "#...#", "#wd##"], ["#w#w#", "w...w", "#...#", "#w#w#"]]],
	["tavern", [["##w#w#", "w....w", "#....#", "w....w", "#w#d##"]]],
	["storehouse", [["##w##", "#...#", "w...w", "##d##"], ["##w##", "#...#", "w...w", "#w#w#"]]],
]

var drive: Driver
var view: Node3D
var town := Node3D.new()
var frames := 120
var apart := false
var stop := -1
var _houses: Array[Node3D] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--frames="):
			frames = argument.to_int()
		elif argument.begins_with("--stop="):
			stop = argument.to_int()
		apart = apart or argument == "--apart"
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
	var middle := Vector2.ZERO
	var lots := _lots()
	if lots.is_empty():
		return "no house in sight of the start"
	for lot in lots:
		middle += lot - start
	# The street runs along an axis, from the gate where the journey starts back through the town.
	var along := Vector2(signf(middle.x), 0) if absf(middle.x) > absf(middle.y) else Vector2(0, signf(middle.y))
	var stops: Array[Vector2] = [start]
	while stops.size() < 20:
		var next := start + along * STOP * stops.size()
		if drive.walk_to(next, func() -> String: return "") != "":
			break
		stops.append(next)
		if _lots().all(func(lot: Vector2) -> bool: return (lot - next).dot(along) < 0.5):
			break
	_houses.assign(view.land.get_children().filter(func(node: Node) -> bool: return _is_house(node)))
	print(JSON.stringify({"start": [start.x, start.y], "along": [along.x, along.y], "houses": _houses.size(), "stops": stops.size(),
			"window": [root.size.x, root.size.y], "camera": [view.camera.yaw, view.camera.pitch, view.camera.distance]}))
	var names := ["today"]
	if ResourceLoader.exists(SOURCE):
		var drawn := _build(start, along, STOP * (stops.size() - 1))
		if drawn.is_empty():
			return "a building was refused"
		print(JSON.stringify(drawn))
		names = ["today", "buildings", "hidden"]
		_show("buildings")
	# Counted on the way back, when all the land along the street is known.
	var counted: Array[Dictionary] = []
	for i in range(stops.size() - 1, -1, -1):
		var failure := drive.walk_to(stops[i], func() -> String: return "")
		if failure != "":
			return failure
		counted.push_front(await _count())
	var best := stop if stop >= 0 else _most(counted)
	for i in best + 1:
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


func _is_house(node: Node) -> bool:
	return node is MeshInstance3D and node.has_meta("cell") and view.port.land_at(node.get_meta("cell")).get("feature") == "house"


func _lots() -> Array[Vector2]:
	var found: Array[Vector2] = []
	var known: Dictionary = view.port.known_land()
	for cell: Vector2i in known:
		if known[cell].feature == "house":
			found.append(Vector2(cell) + Vector2(0.5, 0.5))
	return found


func _show(name: String) -> void:
	town.visible = name == "buildings"
	for house in _houses:
		house.visible = name != "buildings"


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


## Two rows a side, fronts to the street, over the length of the town and past both its ends.
func _build(start: Vector2, along: Vector2, length: float) -> Dictionary:
	view.add_child(town)
	var exterior: GDScript = load(SOURCE)
	var across := Vector2(-along.y, along.x)
	var began := Time.get_ticks_usec()
	var meshes := 0
	var surfaces := 0
	var triangles := 0
	var buildings := 0
	for side: float in [-1.0, 1.0]:
		for row in 2:
			var at := -6.0
			var i := buildings
			while at < length + 6.0:
				var lot: Array = LOTS[i % LOTS.size()]
				i += 1
				var wide := str(lot[1][0][0]).length()
				var deep: int = lot[1][0].size()
				var building := {"storeys": lot[1].map(func(rows: Array) -> Dictionary: return {"rows": rows}), "look": exterior.look(lot[0], i)}
				var house: Node3D
				if apart:
					house = Node3D.new()
					for mesh: ArrayMesh in exterior.meshes(building).values():
						var body := MeshInstance3D.new()
						body.mesh = mesh
						house.add_child(body)
				else:
					house = exterior.outside(building)
				if house == null:
					return {}
				town.add_child(house)
				# South of the rows is the front; it looks towards the street.
				var front := -across * side
				house.rotation.y = atan2(front.x, front.y)
				var back := DOORSTEP + deep + row * (6 + LANE)
				var centre := start + along * (at + wide / 2.0) + across * side * back
				var corner := house.basis * Vector3(-wide / 2.0, 0, 0)
				house.position = Vector3(centre.x, 0, centre.y) + corner
				house.position.y = view.terrain.height(view.player.position)
				for body: MeshInstance3D in house.get_children():
					meshes += 1
					surfaces += body.mesh.get_surface_count()
					for surface in body.mesh.get_surface_count():
						triangles += body.mesh.surface_get_array_index_len(surface) / 3
				buildings += 1
				at += wide + GAP
	return {"buildings": buildings, "meshes": meshes, "surfaces": surfaces, "triangles": triangles, "build_ms": (Time.get_ticks_usec() - began) / 1000}
