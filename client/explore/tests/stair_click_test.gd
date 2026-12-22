extends SceneTree
## Clicks on the return stair below ground, through the real game and real input. What a pixel
## shows is read from the drawn triangles of the flight, the ground and the rock, sharing
## nothing with the pointer: a click on any visible part of the flight leads onto it, with the
## way home at hand, and a click beside it, through it or on what stands before it does not.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
## Places about the stair from which a click on its top tread led behind it, in cells.
const STANDS: Array[Vector2] = [Vector2(0, 1.8), Vector2(1.8, 0), Vector2(-1.8, 1.0)]
## Pixels between two points compared, and how far round the flight on the screen.
const GRID := 13
const MARGIN := 40.0
## v1's treads, from its floor [m], and half the width between its rails.
const TOP_TREAD := 0.77
const LOW_TREAD := 0.33
const TREAD_HALF := 0.34
## Fewest points to compare of each kind. A wall before the flight is low, as floor is known
## behind it, so one covers the flight only from a low view and before it has gone.
const ENOUGH := 20
const ENOUGH_IN_FRONT := 10

var drive: Driver
var saves := DirAccess.create_temp("stair_click")
var _gate := Vector2.INF
var _landing := Vector2.INF
var _ground := PackedVector3Array()
## Points compared, by what the screen shows there.
var _compared := {"top": 0, "rail": 0, "middle": 0, "low": 0, "gap": 0, "ground": 0, "in front": 0}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# The window the game opens in: a headless run's own is narrow, and its status panel covers
	# what these clicks aim at.
	root.size = Driver.game_window()
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	await CaseRunner.run(self, [_descend, _each_part_leads_onto_the_flight, _pixels_name_what_they_show,
			_read_back, _home_again], _finish, func(ran: int) -> String:
		return "stair click: %d cases, %s" % [ran, _compared])


func _finish() -> void:
	if drive:
		await drive.dispose()


func _walk(to: Vector2) -> String:
	return drive.walk_to(to, func() -> String: return "")


func _stairs(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


func _descend() -> String:
	var port: RefCounted = drive.view.port
	# The road towards the light, round the beetle that comes to meet the walker.
	var failed := PastCreature.walk(drive, Vector2(drive.here().x, port.landmark_point().z + 4.0))
	if failed != "":
		return failed
	for e: Dictionary in port.snapshot.entities:
		if e.visible and e.kind == "dungeon_entrance":
			_gate = Vector2(e.position) / UNIT
	if not _gate.is_finite():
		return "no entrance seen"
	failed = _walk(_gate)
	if failed != "":
		return failed
	_stairs(62)
	if port.stairs.return_at == null:
		return "did not descend"
	_landing = Vector2(port.stairs.return_at) / UNIT
	drive.frame()
	return _read_ground()


## The ground triangles drawn now; the floor grows as more of it is seen.
func _read_ground() -> String:
	_ground.clear()
	var size: Vector2i = drive.view.port.area_size()
	for y in size.y:
		for x in size.x:
			_ground.append_array(DrawnGround.triangles(drive.view.terrain, Vector2i(x, y)))
	return "the basement's ground is not drawn" if _ground.is_empty() else ""


func _flight() -> MeshInstance3D:
	return drive.view.get_node("ReturnStair/Flight")


## {what: "flight" | "ground" | "thing" | "", point, cell} for the nearest drawn surface.
func _shown(at: Vector2, flight: PackedVector3Array, things: DrawnHit) -> Dictionary:
	var camera: Camera3D = drive.view.camera
	var from := camera.project_position(at, camera.near)
	var along := camera.project_ray_normal(at)
	var on_flight := DrawnHit.first_face(flight, from, along)
	var on_ground := DrawnHit.first_face(_ground, from, along)
	var thing := things.thing(camera, at)
	var depths := {"flight": from.distance_to(on_flight), "ground": from.distance_to(on_ground),
		"thing": thing.get("along", INF)}
	var first := ""
	for what: String in depths:
		if is_finite(depths[what]) and (first == "" or depths[what] < depths[first]):
			first = what
	for what: String in depths:
		# Where two surfaces meet neither is clearly nearer.
		if first != "" and what != first and absf(depths[what] - depths[first]) < 0.002:
			first = ""
	return {"what": first, "point": {"flight": on_flight, "ground": on_ground, "thing": thing.get("point"), "": null}[first],
		"cell": thing.get("cell"), "flight_behind": is_finite(depths.flight) and first != "flight"}


## Where a fresh click asks to go, or INF.
func _asked(at: Vector2) -> Vector2:
	var issued: Array = drive.view.port.issued
	var before: Variant = issued[-1] if not issued.is_empty() else null
	drive.click(MOUSE_BUTTON_LEFT, at)
	if issued.is_empty() or is_same(before, issued[-1]) or issued[-1][0] != "move_to":
		return Vector2.INF
	return Vector2(issued[-1][1]) / UNIT


## Clicks on the middle of the top, middle and lowest tread and on the top of a rail, then
## walks the order out: the figure stands on the flight between its rails with the way home at
## hand, and has not taken it.
func _each_part_leads_onto_the_flight() -> String:
	var failures: Array[String] = []
	for stand in STANDS:
		for part: Array in [["top tread", [Vector2(0.01, -0.25)]], ["middle tread", [Vector2(0.01, 0.0)]],
				["lowest tread", [Vector2(0.01, 0.35)]], ["rail", [Vector2(0.4, -0.3), Vector2(-0.4, -0.3)]]]:
			var failed := _walk(_landing + stand)
			if failed != "":
				return failed
			if drive.view.port.stairs.available:
				return "the stairs are at hand from %s already" % stand
			failed = _click_and_follow(part[1])
			if failed != "":
				failures.append("from %s, the %s: %s" % [stand, part[0], failed])
	return "\n".join(failures)


func _click_and_follow(spots: Array) -> String:
	drive.tap(KEY_C)
	for i in 12:
		drive.frame()
	var port: RefCounted = drive.view.port
	var node := _flight()
	var faces := node.global_transform * node.mesh.get_faces()
	var things := DrawnHit.new(drive.view)
	var at := Vector2.INF
	for spot: Vector2 in spots:
		var height: float = DrawnGround.heights_under(DrawnGround.upward_faces(node), _landing + spot).max()
		var pixel: Vector2 = drive.view.camera.unproject_position(Vector3(_landing.x + spot.x, height, _landing.y + spot.y))
		if _shown(pixel, faces, things).what == "flight":
			at = pixel
	if not at.is_finite():
		return "it is not in view"
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.frame()
	for i in 600:
		if port.snapshot.player.destination == null:
			break
		drive.frame()
	for i in 12:
		drive.frame()
	var feet: Vector3 = drive.view.player.position
	var off := drive.here() - _landing
	if port.stairs.return_at == null:
		return "the click alone took the stairs"
	if not port.stairs.available:
		return "the figure ended %.2f m off at %s with no stairs at hand" % [off.length(), off]
	if absf(off.x) > TREAD_HALF or absf(off.y) > 0.5:
		return "the figure ended at %s, off the treads" % off
	if absf(feet.y - DrawnGround.heights_under(DrawnGround.upward_faces(node), Vector2(feet.x, feet.z)).max()) > 0.16:
		return "the feet are at %.2f m, not on a tread" % feet.y
	return ""


## Over and round the flight, from each place and with the camera turned and low, every click
## names what its pixel shows.
func _pixels_name_what_they_show() -> String:
	for stand in STANDS:
		var failed := _walk(_landing + stand)
		if failed == "":
			failed = _compare("from %s" % stand, 0.0, 0.0)
		if failed != "":
			return failed
	for turn: float in [0.0, 90.0, 180.0, 270.0]:
		for tilt: float in [0.0, 28.0]:
			var failed := _compare("turned %d, %d lower" % [turn, tilt], turn, tilt)
			if failed != "":
				return failed
	for turn: float in [90.0, 180.0, 270.0]:
		var failed := _compare("just turned %d" % turn, turn, 28.0, false)
		if failed != "":
			return failed
	for what: String in _compared:
		if _compared[what] < (ENOUGH_IN_FRONT if what == "in front" else ENOUGH):
			return "too few pixels showed the %s: %s" % [what, _compared]
	return ""


## Without `settled`, the walls that stood before the turn still do.
func _compare(name: String, turn: float, tilt: float, settled := true) -> String:
	var camera: Camera3D = drive.view.camera
	drive.tap(KEY_C)
	for i in 1 if settled else 60:
		drive.frame()
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-turn, -tilt) / Driver.DEGREES_PER_PIXEL)
	drive.frame(0.0)
	for i in 12 if settled else 0:
		drive.frame()
	var node := _flight()
	var faces := node.global_transform * node.mesh.get_faces()
	var floor_height: float = node.global_position.y
	var things := DrawnHit.new(drive.view)
	var box := node.global_transform * node.mesh.get_aabb()
	var failed := _read_ground()
	if failed != "":
		return failed
	var area := Rect2(camera.unproject_position(box.get_center()), Vector2.ZERO)
	for i in 8:
		area = area.expand(camera.unproject_position(box.get_endpoint(i)))
	area = area.grow(MARGIN).intersection(root.get_visible_rect())
	var home := Vector2i(_landing.floor())
	for y in range(ceili(area.position.y), floori(area.end.y), GRID):
		for x in range(ceili(area.position.x), floori(area.end.x), GRID):
			var at := Vector2(x, y)
			var shown := _shown(at, faces, things)
			if shown.what == "":
				continue
			var asked := _asked(at)
			if not asked.is_finite():
				# Nothing but the figure's own place can be named without an order.
				return "%s, the click at %s on the %s gave no order" % [name, at, shown.what]
			var kind := ""
			var wrong := ""
			match shown.what:
				"flight":
					var up: float = shown.point.y - floor_height
					var side := absf(shown.point.x - _landing.x)
					kind = "rail" if side > TREAD_HALF else "top" if up > TOP_TREAD - 0.02 else "low" if up < LOW_TREAD else "middle"
					if asked.distance_to(_landing) > 0.6 or absf(asked.x - _landing.x) > TREAD_HALF:
						wrong = "asked for %s, not a tread" % (asked - _landing)
				"ground":
					kind = "gap" if Vector2i(floori(shown.point.x), floori(shown.point.z)) == home or box.grow(0.3).has_point(shown.point) else "ground"
					if asked.distance_to(Vector2(shown.point.x, shown.point.z)) > 0.01:
						wrong = "asked for %s" % (asked - _landing)
				"thing":
					kind = "in front" if shown.flight_behind else ""
					if Vector2i(asked.floor()) != shown.cell:
						wrong = "asked for %s, not the thing in %s" % [asked, shown.cell]
			if wrong != "":
				return "%s, the pixel %s shows the %s at %s about the stair, but the click %s" % [
						name, at, shown.what, shown.point - Vector3(_landing.x, floor_height, _landing.y), wrong]
			if kind != "":
				_compared[kind] += 1
	return ""


## The same in a scene opened by F9 from a record written by F5 beside the stair.
func _read_back() -> String:
	var failed := _walk(_landing + STANDS[0])
	if failed != "":
		return failed
	var old := drive.view
	drive.tap(KEY_F5)
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == null or current_scene == old:
		return "the saved journey did not open"
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	failed = _compare("read back", 0.0, 0.0)
	if failed == "":
		failed = _walk(_landing + STANDS[0])
	if failed == "":
		failed = _click_and_follow([Vector2(0.01, -0.25)])
	return failed


## From where the click led, the key goes home. No flight is left to point at above ground, and
## a click on the gate leads back to it.
func _home_again() -> String:
	var port: RefCounted = drive.view.port
	var place := Vector3(_landing.x, 0.0, _landing.y)
	_stairs(60)
	if port.stairs.return_at != null or drive.here() != _gate:
		return "the stairs did not lead home, but to %s" % drive.here()
	drive.frame()
	var land: Node3D = drive.view.land
	var cell := Vector2i(_landing.floor())
	if not land.standing_in(cell).is_empty() or not land.pointed_in(cell, place + Vector3.UP * 60.0, Vector3.DOWN, INF).is_empty():
		return "the flight can still be pointed at above ground, at %s" % cell
	var failed := _walk(_gate + Vector2(0.0, 2.0))
	if failed != "":
		return failed
	drive.tap(KEY_C)
	for i in 12:
		drive.frame()
	var gate := land.get_node("Cell_%d_%d" % [floori(_gate.x), floori(_gate.y)]) as MeshInstance3D
	var pixel: Vector2 = drive.view.camera.unproject_position(
			Vector3(_gate.x, gate.get_aabb().end.y - 0.05, _gate.y - 0.3))
	var asked := _asked(pixel)
	if Vector2i(asked.floor()) != Vector2i(_gate.floor()):
		return "a click on the gate's arch asked for %s, not the gate at %s" % [asked, _gate]
	return ""
