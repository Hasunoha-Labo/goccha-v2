extends SceneTree
## The v1 stairs on the real generated adventure, read from what is drawn. Started exactly as
## `just run` starts; every state change comes from game input. With --capture, close stills
## of both flights go to /out.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
## v1 stairs_down reaches 0.68 m under its frame; stairs_up 1.02 m over its floor.
const PIT_DEPTH := 0.6
const FLIGHT_HEIGHT := 1.0
const ASIDE := 1.4
const ZOOM_STEPS := 6
## Half the width between the rails or lining of both v1 flights, which run along z.
const TREAD_HALF := 0.34

var drive: Driver
var saves := DirAccess.create_temp("stairs_look")
var _gate := Vector2.INF
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	await CaseRunner.run(self, [_journey, _reloaded_mouth, _unseen_mouth_stays_shut], _finish, func(ran: int) -> String:
		if OS.get_cmdline_user_args().has("--capture"):
			print("GOCCHA_EXPLORE_STAIRS_LOOK_TEST_OK")
		return "explore stairs look: %d cases, %s" % [ran, _summary])


func _finish() -> void:
	if drive:
		await drive.dispose()


func _stairs(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


func _walk(to: Vector2) -> String:
	return drive.walk_to(to, func() -> String: return "")


func _still(name: String) -> String:
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("/out/" + name + ".png") != OK:
			return "failed to capture " + name
	return ""


## Steps off the stair to the first side that can be walked, so the flight is in full view.
func _step_aside(centre: Vector2) -> String:
	for side: Vector2 in [Vector2.DOWN, Vector2.RIGHT, Vector2.LEFT, Vector2.UP]:
		if _walk(centre + side * ASIDE) == "":
			return ""
		_walk(centre)
	return "no side of %s could be walked to" % centre


## Close stills from the default view, a quarter turn and looking down, then the camera goes
## back.
func _close_stills(name: String) -> String:
	drive.tap(KEY_C)
	drive.frame()
	for i in ZOOM_STEPS:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	drive.frame()
	var failed := await _still(name)
	if failed == "":
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-45.0 / 0.3, 0.0))
		drive.frame()
		failed = await _still(name + "_turned")
	if failed == "":
		# Looking down into the flight.
		drive.hold(KEY_R, true)
		for i in 30:
			drive.frame()
		drive.hold(KEY_R, false)
		drive.frame()
		failed = await _still(name + "_above")
	drive.tap(KEY_C)
	drive.frame()
	return failed


func _journey() -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no visible guide"
	# The same approach as the stairs journey: the cemetery road towards the light, round the
	# beetle that comes to meet the walker.
	var failed := PastCreature.walk(drive, Vector2(drive.here().x, marker.z + 4.0))
	if failed != "":
		return failed
	for e: Dictionary in port.snapshot.entities:
		if e.visible and e.kind == "dungeon_entrance":
			_gate = Vector2(e.position) / UNIT
	if not _gate.is_finite():
		return "no entrance seen"
	var cell := Vector2i(_gate.floor())
	failed = _mouth_drawn(cell)
	if failed != "":
		return failed
	# The driver stops up to ARRIVE short, which can be the tread above: aim that much further
	# on that the walker comes to the middle one wherever the last stride falls.
	failed = _walk(_gate + Vector2.UP * Driver.ARRIVE / 2)
	if failed != "" or not port.stairs.available:
		return "could not approach gate " + failed
	drive.frame()
	failed = _down_the_flight(cell)
	if failed == "":
		failed = _between_rails(Vector2(cell) + Vector2.ONE * 0.5, "gate")
	if failed != "":
		return failed
	failed = await _close_stills("stairs_down_feet")
	if failed != "":
		return failed
	failed = _step_aside(_gate)
	if failed == "":
		failed = await _close_stills("stairs_down")
	if failed == "":
		failed = _click_into_pit(cell)
	if failed == "":
		failed = _walk(_gate)
	if failed != "":
		return failed
	_stairs(62)
	if port.stairs.return_at == null:
		return "did not descend"
	var landing := Vector2(port.stairs.return_at) / UNIT
	drive.frame()
	failed = _on_return_flight()
	if failed == "":
		failed = _between_rails(landing.floor() + Vector2.ONE * 0.5, "landing")
	if failed != "":
		return failed
	if _open_cells(view) != 0:
		return "the basement keeps ground open from the surface"
	failed = await _reload()
	if failed == "":
		failed = _on_return_flight()
	if failed != "":
		return "read back below: " + failed
	view = drive.view
	port = view.port
	if _open_cells(view) != 0:
		return "the basement read back has ground open from the surface"
	failed = await _close_stills("stairs_up_feet")
	if failed == "":
		failed = _step_aside(landing)
	if failed == "":
		failed = await _close_stills("stairs_up")
	if failed == "":
		failed = _walk(landing)
	if failed != "":
		return failed
	_stairs(60)
	if drive.here() != _gate:
		return "did not return to the gate"
	drive.frame()
	failed = _mouth_drawn(cell)
	if failed == "":
		failed = _down_the_flight(cell)
	if failed == "":
		failed = await _close_stills("stairs_return")
	return failed


## The perceived entrance cell has no ground drawn over it, and its own drawing goes down a
## storey's step below the frame.
func _mouth_drawn(cell: Vector2i) -> String:
	var view := drive.view
	var entry: Dictionary = view.port.known_land().get(cell, {})
	if entry.get("feature", "") != "entrance":
		return "the entrance cell %s is not known as an entrance" % cell
	if not DrawnGround.open(view, cell):
		return "the ground is still drawn over the entrance at %s" % cell
	var node := view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D
	if node == null:
		return "the entrance at %s is not drawn" % cell
	var c: Vector4i = entry.corners
	var base: float = mini(mini(c.x, c.y), mini(c.z, c.w)) * view.land.step_metres
	var box := node.get_aabb()
	if box.position.y > base - PIT_DEPTH:
		return "the flight reaches only %.2f m under the entrance" % (base - box.position.y)
	if _summary == "":
		_summary = "pit %.2f m" % (base - box.position.y)
	return ""


## At the gate the figure has gone down onto a tread of the drawn flight.
func _down_the_flight(cell: Vector2i) -> String:
	var view := drive.view
	var feet: Vector3 = view.player.position
	if Vector2i(floori(feet.x), floori(feet.z)) != cell:
		return "the figure is not in the entrance cell"
	var drawn := DrawnGround.standing(view, feet)
	if absf(drawn - feet.y) > 0.002:
		return "at the gate the feet are at %.3f, the flight drawn there at %.3f" % [feet.y, drawn]
	var c: Vector4i = view.port.known_land()[cell].corners
	var base: float = mini(mini(c.x, c.y), mini(c.z, c.w)) * view.land.step_metres
	if feet.y > base - 0.1:
		return "the figure stands at %.3f, not down the flight from %.3f" % [feet.y, base]
	_summary += ", gate tread %.2f m down" % (base - feet.y)
	return ""


## Below, the return flight is v1's stairs_up with its textured stone, and the figure stands on
## one of its treads, not in it.
func _on_return_flight() -> String:
	var view := drive.view
	var flight := view.get_node_or_null("ReturnStair/Flight") as MeshInstance3D
	if flight == null:
		return "no return flight"
	var box := flight.get_aabb()
	if box.size.y < FLIGHT_HEIGHT or box.size.x > 1.0001 or box.size.z > 1.0001:
		return "the return flight is not v1's: %s" % box
	for surface in flight.mesh.get_surface_count():
		var material := flight.mesh.surface_get_material(surface) as StandardMaterial3D
		if material == null or (material.albedo_texture == null and material.resource_name != "void"):
			return "the return flight lost v1's stone texture on surface %d" % surface
	var feet: Vector3 = view.player.position
	var faces := DrawnGround.upward_faces(flight)
	var under := INF
	for dz in [-DrawnGround.REACH, 0.0, DrawnGround.REACH]:
		for h: float in DrawnGround.heights_under(faces, Vector2(feet.x, feet.z + dz)):
			if absf(h - feet.y) < absf(under - feet.y):
				under = h
	if absf(under - feet.y) > 0.002 or feet.y < flight.global_position.y + 0.2:
		return "below, the feet are at %.3f, the nearest tread drawn at %.3f" % [feet.y, under]
	for h: float in DrawnGround.heights_under(faces, Vector2(feet.x, feet.z)):
		if h > feet.y + 0.002 and h < feet.y + DrawnGround.HEADROOM:
			return "below, the feet at %.3f are inside the flight drawn up to %.3f" % [feet.y, h]
	_summary += ", landing tread %.2f m up" % (feet.y - flight.global_position.y)
	return ""


## A click into the open pit is an order to the entrance: the figure walks to it and the
## stairs are at hand.
func _click_into_pit(cell: Vector2i) -> String:
	var view := drive.view
	var port: RefCounted = view.port
	var c: Vector4i = port.known_land()[cell].corners
	var base: float = mini(mini(c.x, c.y), mini(c.z, c.w)) * view.land.step_metres
	var pit := Vector3(cell.x + 0.5, base - 0.3, cell.y + 0.5)
	drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(pit))
	drive.frame()
	if port.snapshot.player.destination == null:
		return "a click into the pit at %s gave no order" % cell
	for i in 600:
		if port.snapshot.player.destination == null:
			break
		drive.frame()
	for i in 6:
		drive.frame()
	var gate := Vector2(cell) + Vector2.ONE * 0.5
	if not port.stairs.available or drive.here().distance_to(gate) > 1.5:
		return "a click into the pit at %s ended at %s, stairs at hand %s" % [cell, drive.here(), port.stairs.available]
	return ""


## Both soles of the figure stand between the flight's rails, and the figure's height is set
## beside the flight's measures in the summary.
func _between_rails(centre: Vector2, where: String) -> String:
	var figure: Node3D = drive.view.player
	var meta: RefCounted = MotionMeta.open(Figure.BODY_META)
	var skeleton: Skeleton3D = figure.skeleton()
	var spread := PackedFloat32Array()
	for foot: String in ["foot_l", "foot_r"]:
		var socket: Dictionary = meta.vfx_socket(foot)
		var sole := (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(socket.bone))
				* MotionMeta.socket_transform(socket)).origin
		if absf(sole.x - centre.x) > TREAD_HALF:
			return "at the %s the %s sole is %.2f m off the flight's axis, outside its rails" % [
					where, foot, sole.x - centre.x]
		spread.append(sole.x)
	if where == "gate":
		var top := -INF
		for node: Node in figure.find_children("*", "GeometryInstance3D", true, false):
			var shape := node as GeometryInstance3D
			if shape.visible:
				top = maxf(top, (shape.global_transform * shape.get_aabb()).end.y)
		_summary += ", figure %.2f m tall, soles %.2f m apart between rails %.2f m apart" % [
				top - figure.position.y, absf(spread[0] - spread[1]), 2 * TREAD_HALF]
	return ""


## Cells of seen land with no ground drawn over them. Below ground land never seen is not drawn.
func _open_cells(view: Node3D) -> int:
	var open := 0
	for cell: Vector2i in view.port.known_land():
		if DrawnGround.chunk_over(view.terrain, cell) != null and DrawnGround.triangles(view.terrain, cell).is_empty():
			open += 1
	return open


## Saved and read back (F5, F9) at the gate, the mouth is open from the first frame and the
## figure stands down the flight.
func _reloaded_mouth() -> String:
	var failed := await _reload()
	var cell := Vector2i(_gate.floor())
	if failed == "":
		failed = _mouth_drawn(cell)
	if failed == "":
		failed = _down_the_flight(cell)
	return failed


## Writes the journey and opens it again in a fresh scene, by the keys.
func _reload() -> String:
	var old := drive.view
	drive.tap(KEY_F5)
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == null or current_scene == old:
		return "the saved journey did not open"
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	drive.frame()
	return ""


## A fresh game on the same world has not seen the entrance: its ground is drawn whole.
func _unseen_mouth_stays_shut() -> String:
	await drive.dispose()
	drive = null
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	var cell := Vector2i(_gate.floor())
	if view.port.known_land().has(cell) and view.port.known_land()[cell].feature == "entrance":
		return "a fresh game already knows the entrance"
	if DrawnGround.chunk_over(view.terrain, cell) == null:
		return "the ground at the unseen entrance %s is not drawn to check" % cell
	if DrawnGround.open(view, cell) or view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y]):
		return "the unseen entrance at %s shows through the ground" % cell
	return ""
