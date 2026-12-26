extends SceneTree
## Below ground the game shows only land the character has seen, played from the start with raw
## input. What is drawn is compared, chunk by chunk, with what the look kit and the cave's walls
## make of the reported land alone, rock told from it (see _told) included: were the edge of the seen land, its colours, its rock or its shadows to
## depend on what lies beyond, the two would differ. Clicks beyond that edge name the level
## point under the pointer, and walking on then tells which of them were rock and which floor.
## With --capture it also writes what each view shows to /out.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Cave := preload("res://explore/cave/cave.gd")
const PlacedView := preload("res://explore/placed_view.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const GROUNDS := ["grass", "road", "dirt", "water", "rock", "stone", "unknown"]
const SIDES: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
## Pixels between two points clicked, and the fewest clicks needed on unseen rock and floor.
const GRID := 24
const ENOUGH := 5
## Kept between the player and a creature it has seen, a little beyond where one takes notice.
const BERTH := 4.6

var drive: Driver
var saves := DirAccess.create_temp("unknown_underground")
var _landing := Vector2.INF
var _clicked := {}
var _wary := {}
var _checked := -1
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
	drive.frame(0.0)
	await CaseRunner.run(self, [_surface_shows_land_never_seen, _landing_shows_only_seen_land,
			_clicks_beyond_it_name_level_ground, _each_step_adds_what_was_seen, _known_land_is_not_rebuilt,
			_read_back, _up_and_down_again], _finish, func(ran: int) -> String:
		if _capturing():
			print("GOCCHA_UNKNOWN_UNDERGROUND_TEST_OK")
		return "unknown underground: %d cases%s" % [ran, _summary])


func _finish() -> void:
	if drive:
		await drive.dispose()


func _port() -> RefCounted:
	return drive.view.port


func _settle(frames := 12) -> void:
	for i in frames:
		drive.frame()


func _stairs(unicode: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_COMMA if unicode == 60 else KEY_PERIOD
		key.shift_pressed = true
		key.unicode = unicode
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


static func _capturing() -> bool:
	return OS.get_cmdline_user_args().has("--capture")


func _still(name: String) -> void:
	if _capturing():
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_jpg("/out/%s.jpg" % name, 0.92)


## The default view, pulled all the way out, and then turned down and slid towards the far side.
func _views(name: String) -> void:
	drive.tap(KEY_C)
	_settle()
	await _still(name + "_default")
	_pull_out()
	await _still(name + "_wide")
	for key: Key in [KEY_R, KEY_W]:
		drive.hold(key, true)
		_settle(20)
		drive.hold(key, false)
	_settle()
	await _still(name + "_slid")


func _pull_out() -> void:
	drive.tap(KEY_C)
	for i in 12:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_settle()


## What the world would report of `rect` if the land seen were all there is.
func _remembered(known: Dictionary, rect: Rect2i) -> Dictionary:
	var stride := rect.size.x + 1
	var data := {"origin": rect.position, "size": rect.size, "heights": PackedByteArray(),
		"ground": PackedByteArray(), "natural": PackedByteArray(),
		"ground_names": PackedStringArray(GROUNDS), "natural_names": PackedStringArray(["", "tree"])}
	data.heights.resize(stride * (rect.size.y + 1))
	for cell: Vector2i in known:
		var at := cell - rect.position
		for i in 4:
			var corner := at + Vector2i(i % 2, i / 2)
			if Rect2i(Vector2i.ZERO, rect.size + Vector2i.ONE).has_point(corner):
				data.heights[corner.y * stride + corner.x] = known[cell].corners[i]
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var entry: Dictionary = known.get(Vector2i(x, y), {"ground": "unknown", "feature": ""})
			data.ground.append(GROUNDS.find(entry.ground))
			data.natural.append(int(entry.feature == "tree"))
	return data


## Cells nobody saw that are drawn as rock all the same: with rock, seen or told so, on three
## sides and no floor seen about them.
static func _told(known: Dictionary) -> Dictionary:
	var found := {}
	var rock := {}
	for cell: Vector2i in known:
		if known[cell].ground == "rock":
			rock[cell] = true
	var next := rock.keys()
	for from: Vector2i in next:
		for step: Vector2i in SIDES:
			var cell := from + step
			var walls := SIDES.filter(func(side: Vector2i) -> bool: return rock.has(cell + side)).size()
			if walls < 3 or rock.has(cell) or known.has(cell) or _beside_floor(known, cell):
				continue
			rock[cell] = true
			next.append(cell)
			found[cell] = {"ground": "rock", "feature": "", "corners": Vector4i.ZERO}
	return found


static func _beside_floor(known: Dictionary, cell: Vector2i) -> bool:
	for y in range(-1, 2):
		for x in range(-1, 2):
			if known.get(cell + Vector2i(x, y), {"ground": "rock"}).ground != "rock":
				return true
	return false


## Every rock and tree the chunk draws, by cell.
static func _standing(chunk: Node3D) -> Dictionary:
	var found := {}
	var targets: Dictionary = chunk.get_meta("targets", {})
	for cell: Vector2i in targets:
		found[cell] = targets[cell].map(func(i: Array) -> Array: return [i[2], i[1]])
	return found


## What the chunk draws many times over, such as the shelves in its walls, and where.
static func _in_walls(chunk: Node3D) -> Dictionary:
	var found := {}
	for batch: MultiMeshInstance3D in chunk.find_children("*", "MultiMeshInstance3D", false, false):
		found[batch.name] = range(batch.multimesh.instance_count).map(batch.multimesh.get_instance_transform)
	return found


## "" when the terrain draws all the land seen, as the land seen alone looks, and no more.
func _shows_seen_land() -> String:
	var view := drive.view
	var known: Dictionary = _port().known_land()
	var area := Rect2i(Vector2i.ZERO, _port().area_size())
	var told := _told(known)
	var opened := _opened()
	var beyond := {}
	var missing := {}
	for chunk: Node3D in view.terrain.get_children():
		var bounds: Rect2i = chunk.get_meta("bounds")
		for y in range(bounds.position.y, bounds.end.y):
			for x in range(bounds.position.x, bounds.end.x):
				var cell := Vector2i(x, y)
				if _port().land_at(cell) != known.get(cell, {}):
					return "the pointer learned different land at %s" % cell
				var drawn := not DrawnGround.triangles(view.terrain, cell).is_empty()
				if drawn and not known.has(cell) and not told.has(cell):
					beyond[cell] = true
				elif known.has(cell) and not drawn and not opened.has(cell):
					missing[cell] = true
		for cell: Vector2i in _standing(chunk):
			if not known.has(cell):
				beyond[cell] = true
	if not beyond.is_empty():
		return "%d cells never seen are drawn, with %d cells seen: %s" % [beyond.size(), known.size(), beyond.keys().slice(0, 8)]
	if not missing.is_empty():
		return "%d cells seen are not drawn: %s" % [missing.size(), missing.keys().slice(0, 8)]
	var cave := Cave.new(area.size, _port().stairs.place)
	var found := PlacedView.new()
	found.cave = cave
	found.find(_port())
	found.free()
	cave.learn(known)
	var failed := ""
	for chunk: Node3D in view.terrain.get_children():
		if failed == "":
			failed = _is_of_seen_land(chunk, cave, known.merged(told), area)
	cave.free()
	if failed != "":
		return failed
	return _sees_creatures_only_in_sight(known)


## The cells where steps are drawn down in place of the ground.
func _opened() -> Dictionary:
	var opened := {}
	for way: RefCounted in drive.view.land.ways():
		for cell: Vector2i in way.cells:
			if way.opens(cell):
				opened[cell] = PackedVector2Array()
	return opened


func _is_of_seen_land(chunk: Node3D, cave: Cave, land: Dictionary, area: Rect2i) -> String:
	var bounds: Rect2i = chunk.get_meta("bounds")
	var made: Node3D = Kit.chunk(_remembered(land, bounds.grow(1).intersection(area)), bounds, _port().step_size(), _opened(), cave.ground)
	cave.walls.build(made, bounds, func(_cell: Vector2i) -> float: return 0.0)
	var same := _standing(chunk) == _standing(made) and _in_walls(chunk) == _in_walls(made)
	for part: String in ["Ground", "Walls", "Melting", "Shadow"]:
		var drawn := chunk.get_node_or_null(part) as MeshInstance3D
		var wanted := made.get_node_or_null(part) as MeshInstance3D
		same = same and (drawn == null) == (wanted == null) \
				and (drawn == null or drawn.mesh.surface_get_arrays(0) == wanted.mesh.surface_get_arrays(0))
	made.free()
	return "" if same else "%s is not what the land seen alone looks like" % chunk.name


## Land remembered out of sight says nothing of who is there now.
func _sees_creatures_only_in_sight(known: Dictionary) -> String:
	var shown := {}
	for row: Dictionary in _port().objects.combatants:
		if row.observed_id != 0 and row.get("visible", true):
			shown[row.observed_id] = true
			if not known.get(Vector2i((Vector2(row.position) / UNIT).floor()), {}).get("visible", false):
				return "a creature is reported at %s, out of sight" % row.position
	for id: int in drive.view.combat.creatures:
		if not shown.has(id):
			return "a creature out of sight is drawn"
	return ""


## Drawn chunks by name.
func _nodes() -> Dictionary:
	var found := {}
	for chunk: Node in drive.view.terrain.get_children():
		found[chunk.name] = chunk.get_instance_id()
	return found


## Whether every chunk drawn in `before` and still drawn is the same node, but for those that
## have opened a stair mouth seen meanwhile.
func _kept(before: Dictionary) -> bool:
	var now := _nodes()
	var mouths := {}
	var known: Dictionary = _port().known_land()
	for cell: Vector2i in known:
		if known[cell].feature == "entrance":
			var key := Vector2i((Vector2(cell) / drive.view.terrain.side).floor())
			mouths[StringName("Chunk_%d_%d" % [key.x, key.y])] = true
	return before.keys().all(func(name: StringName) -> bool:
		return mouths.has(name) or now.get(name, before[name]) == before[name])


## Above ground the distant land is drawn although it was never seen, and walking over it builds
## no drawn chunk again.
func _surface_shows_land_never_seen() -> String:
	var view := drive.view
	# The screen's ground comes first and the rest over the next updates.
	var drawn := -1
	while drawn < view.terrain.get_child_count():
		drawn = view.terrain.get_child_count()
		drive.frame(0.0)
	var known: Dictionary = _port().known_land()
	var unseen := 0
	for chunk: Node3D in view.terrain.get_children():
		var bounds: Rect2i = chunk.get_meta("bounds")
		for y in range(bounds.position.y, bounds.end.y):
			for x in range(bounds.position.x, bounds.end.x):
				unseen += int(not known.has(Vector2i(x, y)) and not DrawnGround.triangles(view.terrain, Vector2i(x, y)).is_empty())
	if unseen < 10000:
		return "only %d cells of land never seen are drawn above ground" % unseen
	await _still("surface")
	var before := _nodes()
	# The cemetery road towards the light, round the beetle that comes to meet the walker.
	var failed := PastCreature.walk(drive, Vector2(drive.here().x, _port().landmark_point().z + 4.0))
	if failed != "":
		return failed
	if _port().known_land().size() <= known.size() or not _kept(before):
		return "walking above ground built drawn land again"
	var gate := Driver.nearest_gate(_port())
	if not gate.is_empty():
		failed = drive.walk_to(Vector2(gate.position) / UNIT, func() -> String: return "")
	if failed != "":
		return failed
	_stairs(62)
	if _port().stairs.return_at == null:
		return "did not descend"
	_landing = Vector2(_port().stairs.return_at) / UNIT
	_summary += ", %d unseen cells drawn above" % unseen
	return ""


func _landing_shows_only_seen_land() -> String:
	await _views("landing")
	_summary += ", %d cells seen at the landing" % _port().known_land().size()
	return _shows_seen_land()


## Pulled all the way out, a click where nothing is drawn asks for the point of level ground
## under the pointer, whatever is there. The player first steps off the flight onto the floor:
## beyond the land's edge the pointer meets the level the player stands at.
func _clicks_beyond_it_name_level_ground() -> String:
	var step := Vector2i.MAX
	var seen: Dictionary = _port().known_land()
	for cell: Vector2i in seen:
		if cell != Vector2i(_landing.floor()) and _floor(seen, cell) and \
				(step == Vector2i.MAX or Vector2(cell).distance_to(_landing) < Vector2(step).distance_to(_landing)):
			step = cell
	var failed := drive.walk_to(Vector2(step) + Vector2(0.5, 0.5), func() -> String: return "")
	if failed != "":
		return failed
	if absf(drive.view.player.position.y) > 0.001:
		return "the player does not stand on level floor at %s" % step
	_pull_out()
	var view := drive.view
	var camera: Camera3D = view.camera
	var known: Dictionary = _port().known_land()
	var drawn := PackedVector3Array()
	for cell: Vector2i in known:
		drawn.append_array(DrawnGround.triangles(view.terrain, cell))
	for way: RefCounted in view.land.ways():
		drawn.append_array(way.place * way.mesh.get_faces())
	var things := DrawnHit.new(view)
	var screen := root.get_visible_rect()
	for y in range(GRID, int(screen.size.y), GRID):
		for x in range(GRID, int(screen.size.x), GRID):
			var at := Vector2(x, y)
			var from := camera.project_position(at, camera.near)
			var along := camera.project_ray_normal(at)
			var level := from - along * from.y / along.y
			var cell := Vector2i(floori(level.x), floori(level.z))
			if view.status_panel.get_global_rect().has_point(at) \
					or (view.compass.visible and view.compass.get_global_rect().has_point(at)) \
					or not view.terrain.covers(cell) or known.has(cell) \
					or DrawnHit.first_face(drawn, from, along).is_finite() or not things.thing(camera, at).is_empty():
				continue
			var issued: Array = _port().issued
			var before: Variant = issued[-1] if not issued.is_empty() else null
			drive.click(MOUSE_BUTTON_LEFT, at)
			if is_same(before, issued[-1]) or issued[-1][0] != "move_to" or issued[-1][2] != "":
				return "the click at %s on unseen %s was not taken: %s" % [at, cell, issued[-1]]
			var asked := Vector2(issued[-1][1]) / UNIT
			if asked.distance_to(Vector2(level.x, level.z)) > 0.01:
				return "the click at %s asked for %s, not the level point %s" % [at, asked, level]
			_clicked[cell] = true
	# Take the last order back without having walked.
	drive.hold(KEY_UP, true)
	drive.frame(0.0)
	drive.hold(KEY_UP, false)
	drive.frame(0.0)
	return "" if not _clicked.is_empty() else "no unseen land was in view to click on"


static func _floor(known: Dictionary, cell: Vector2i) -> bool:
	return known.has(cell) and not known[cell].ground in ["rock", "water"] and not known[cell].feature in ["pillar", "opening"]


## Whether a step from `from` onto `cell` comes too near a creature. One first seen from inside its berth, as
## round a corner, is still walked away from; without `from` no such cell will do.
func _avoided(cell: Vector2i, from := cell, berth := BERTH) -> bool:
	return _wary.values().any(func(foe: Vector2) -> bool:
		var away := foe.distance_to(Vector2(cell) + Vector2(0.5, 0.5))
		return away < berth and away <= foe.distance_to(Vector2(from) + Vector2(0.5, 0.5)))


## Remembered floor by fewest steps from the player, as each cell's previous cell, round
## creatures the player has seen.
func _ways(known: Dictionary, berth := BERTH) -> Dictionary:
	for row: Dictionary in _port().objects.combatants:
		if row.observed_id != 0:
			_wary[row.observed_id] = Vector2(row.position) / UNIT
	var start := Vector2i(drive.here().floor())
	# A chest fills its cell.
	var shut: Array = _port().objects.chests.map(func(row: Dictionary) -> Vector2i: return Vector2i(row.position / UNIT))
	var came := {start: start}
	var queue: Array[Vector2i] = [start]
	while not queue.is_empty():
		var at: Vector2i = queue.pop_front()
		for side in SIDES:
			var next := at + side
			if _floor(known, next) and not shut.has(next) and not came.has(next) and not _avoided(next, at, berth):
				came[next] = at
				queue.append(next)
	return came


func _go(came: Dictionary, goal: Vector2i, each_frame: Callable) -> String:
	var cells: Array[Vector2i] = [goal]
	while came[cells[0]] != cells[0]:
		cells.push_front(came[cells[0]])
	for cell in cells:
		var failed := drive.walk_to(Vector2(cell) + Vector2(0.5, 0.5), each_frame)
		if failed != "":
			return failed
	return ""


## The chests and creatures seen on this floor so far.
func _met() -> int:
	for row: Dictionary in _port().objects.combatants:
		if row.observed_id != 0:
			_wary.get_or_add(row.observed_id, Vector2(row.position) / UNIT)
	return _port().objects.chests.size() + _wary.size()


func _check_if_more_was_seen() -> String:
	var size: int = _port().known_land().size()
	if size == _checked:
		return ""
	_checked = size
	return _shows_seen_land()


## Walks to the nearest floor that borders unseen land until none is left, checking at every
## discovery. Then the clicked places are known, and both kinds were among them.
func _each_step_adds_what_was_seen() -> String:
	drive.tap(KEY_C)
	var first: int = _port().known_land().size()
	for leg in 200:
		var known: Dictionary = _port().known_land()
		var came := _ways(known)
		var edges := came.keys().filter(func(cell: Vector2i) -> bool:
			return not _avoided(cell) and SIDES.any(func(side: Vector2i) -> bool: return not known.has(cell + side)))
		if edges.is_empty():
			break
		# The way is thought over where a chest or a creature comes into sight, for it may stand on it.
		var met := _met()
		var failed := _go(came, edges[0], func() -> String:
			var wrong := _check_if_more_was_seen()
			return wrong if wrong != "" or _met() == met else "met")
		if failed != "" and failed != "met":
			return failed
	var known: Dictionary = _port().known_land()
	await _views("explored")
	var hidden := known.values().filter(func(entry: Dictionary) -> bool: return not entry.visible).size()
	var kinds := {"rock": 0, "floor": 0}
	for cell: Vector2i in _clicked:
		if known.has(cell):
			kinds["floor" if _floor(known, cell) else "rock"] += 1
	_summary += ", %d cells seen in the end, %d of them out of sight, clicked unseen %s" % [known.size(), hidden, kinds]
	if known.size() <= first or hidden == 0:
		return "saw nothing more, or left nothing behind"
	if kinds.rock < ENOUGH or kinds.floor < ENOUGH:
		return "too few clicks on unseen rock and floor: %s" % kinds
	return _shows_seen_land()


func _known_land_is_not_rebuilt() -> String:
	var before := _nodes()
	var known: Dictionary = _port().known_land()
	var size := known.size()
	var goal := Vector2i(_landing.floor())
	var came := {}
	for berth: float in [BERTH, 3.0, 1.5, 0.0]:
		came = _ways(known, berth)
		if came.has(goal):
			break
	if not came.has(goal):
		return "no known way back to %s from %s (wary %s)" % [goal, drive.here(), _wary]
	var failed := _go(came, goal, func() -> String: return "")
	if failed != "":
		return failed
	if _port().known_land().size() != size:
		return "the way back was not all known"
	return "" if _kept(before) and _nodes().size() == before.size() else "walking over known land built it again"


## Saved by F5 and opened by F9.
func _read_back() -> String:
	var known: Dictionary = _port().known_land()
	var old := drive.view
	drive.tap(KEY_F5)
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == null or current_scene == old:
		return "the saved journey did not open"
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	_settle()
	if _port().known_land().keys() != known.keys():
		return "the land remembered changed on loading"
	await _views("read_back")
	return _shows_seen_land()


func _up_and_down_again() -> String:
	var known: Dictionary = _port().known_land()
	if not _port().stairs.available:
		var failed := drive.walk_to(_landing + Vector2(0.0, 0.4), func() -> String: return "")
		if failed != "":
			return failed
	_stairs(60)
	if _port().stairs.return_at != null:
		return "did not go up"
	drive.frame()
	if drive.view.terrain.get_child_count() < 2:
		return "the land above is not drawn after coming up"
	_stairs(62)
	drive.frame()
	if _port().stairs.return_at == null or _port().known_land().keys() != known.keys():
		return "the floor was not remembered"
	return _shows_seen_land()
