extends SceneTree
## Walls and sight below ground as the view shows them: the figure and opponents read past the
## walls, walking moves only walls near a body, nothing unseen changes what is drawn, bodies
## take the dark of the floor, the pointer meets the drawn shape, and each kind of place has
## its own walls. drawn_cave.gd reads what is drawn; thin_test.gd holds the same for what
## stands above ground.

const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Below := preload("res://explore/tests/below_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const DrawnCave := preload("res://explore/tests/drawn_cave.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Field := preload("res://explore/cave/cave_field.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const LandView := preload("res://explore/land_view.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const AREA := Vector2i(32, 32)
const HOME := Vector2i(16, 16)
const START := Vector2(16.5, 16.5)
## How close to a wall a body stands up against it.
const CLOSE := 0.25
## The share of what whole walls hide that their feet may still hide, and how much of a body
## whole walls must hide to prove it.
const LEFT := 1.0 / 3.0
const BURIED := 0.15
## Walls further than this from a body cannot stand in front of it [m].
const AROUND := 5.0
## A body lowers walls whose middle lies less than so far from it on both axes: ahead of it
## towards the camera, and behind it.
const AHEAD := 4.5
const BEHIND := 0.74

var world: Below
var drive: Driver
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_hero_reads_from_every_side, _opponent_reads, _walking_moves_only_walls_near,
			_walls_go_by_where_exactly_a_body_stands, _out_of_sight_nothing_moves_a_wall, _nothing_unseen_changes_the_picture, _new_land_builds_only_its_own_pieces, _arrival_and_pause,
			_pointer_meets_what_is_drawn, _pointer_passes_a_wall_at_rest, _no_wall_is_left_before_a_body_from_near, _walls_seen_through_come_after_bodies,
			_bodies_take_the_dark, _each_place_has_its_walls,
			_leaves_the_rest_alone], _close, func(count: int) -> String:
				return "cave: %d cases%s" % [count, _summary])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _enter(rooms: Array[Rect2i], at := START, place := "crypt") -> void:
	# The way up stands in a room of its own, out of sight.
	var dug: Array[Rect2i] = [Rect2i(2, 2, 1, 1)]
	await _open(Below.dug(AREA, dug + rooms, at, place))


func _open(below: Below) -> void:
	await _close()
	world = below
	drive = Driver.new(self, world)
	_settle()


func _settle() -> void:
	for i in 60:
		drive.frame()


func _turn(degrees: float) -> void:
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-degrees / Driver.DEGREES_PER_PIXEL, 0.0))
	_settle()


func _field() -> Field:
	return drive.view.terrain.cave.field


func _foe(at: Vector2, heading := 0.0) -> Dictionary:
	return {"observed_id": 7, "kind": "iron_beetle", "position": Vector2i(at * UNIT), "heading": heading,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}


## "" when the walls drawn hide little of `body` of what whole walls would.
func _reads(body: PackedVector3Array, title: String) -> String:
	var camera: Camera3D = drive.view.camera
	var near := body[0]
	var around := func(whole: bool) -> PackedVector3Array:
		var walls := DrawnCave.faces(drive.view, whole)
		for cell: Vector2i in walls.keys():
			if (Vector2(cell) - Vector2(near.x, near.z)).length() > AROUND:
				walls.erase(cell)
		return DrawnCave.joined(walls)
	var before: float = Cover.hidden(body, around.call(true), camera).share
	var after: float = Cover.hidden(body, around.call(false), camera).share
	if before < BURIED:
		return "%s proves nothing: whole walls hide only %.2f" % [title, before]
	if after > before * LEFT:
		return "%s: walls hide %.2f, %.2f when whole" % [title, after, before]
	_summary += ", %s %.2f of %.2f" % [title, after, before]
	return ""


## Close up against the walls on the camera's side, at the default view and every quarter turn.
func _hero_reads_from_every_side() -> String:
	for place: String in ["crypt", "abandoned_mine"]:
		await _enter([Rect2i(HOME, Vector2i.ONE)], START, place)
		for turn in 4:
			var eye: Vector3 = drive.view.camera.global_position
			world.warp(START + Vector2(signf(eye.x - START.x), signf(eye.z - START.y)) * (0.5 - CLOSE))
			_settle()
			var failed := _reads(Cover.figure(drive.view.player.position), "%s view %d" % [place, turn])
			if failed != "":
				return failed
			_turn(90.0)
	return ""


## An opponent in sight is read past the walls before it; one that is not seen, or is malformed,
## moves none, and they come back once it is gone.
func _opponent_reads() -> String:
	await _enter([Rect2i(HOME, Vector2i(4, 1))])
	var alone := _picture()
	var low := DrawnCave.low_cells(drive.view)
	for turn in 4:
		# Up against the wall on the camera's side.
		world.rows = [_foe(Vector2(19.3, 16.5 + signf(drive.view.camera.global_position.z - 16.5) * (0.5 - CLOSE)), -PI / 2)]
		_settle()
		var foe: Node3D = drive.view.combat.creatures.get(7)
		if foe == null:
			return "no opponent is drawn"
		var failed := _reads(Cover.drawn(foe, Probe.triangles(foe.skeleton)), "opponent view %d" % turn)
		if failed != "":
			return failed
		if turn == 0 and DrawnCave.low_cells(drive.view) == low:
			return "the opponent lowered no wall"
		_turn(90.0)
	var hidden := _foe(Vector2(19.3, 16.5))
	hidden.visible = false
	for rows: Array in [[hidden], [{"observed_id": 7, "kind": "unknown"}], []]:
		world.rows.assign(rows)
		_settle()
		if _picture() != alone:
			return "with %s the low walls are %s, %s alone" % [rows, DrawnCave.low_cells(drive.view), low]
	return ""


## All that the shaders and the pointer read of walls and light.
func _picture() -> PackedByteArray:
	return _field()._image.get_data()


## Walking without turning the view: what known walls are to do changes only near the camera's
## side of where the figure is or was, or where floor behind them has just been seen.
func _walking_moves_only_walls_near() -> String:
	await _enter([Rect2i(6, 14, 20, 5), Rect2i(12, 8, 1, 6), Rect2i(20, 19, 1, 6)], Vector2(7.5, 16.5))
	var moved := 0
	var there := true
	for goal: Vector2 in [Vector2(24.5, 14.5), Vector2(7.5, 18.4)]:
		var from := world._position
		for i in 90:
			var before := {}
			for cell in _walls():
				before[cell] = _goal(cell)
			var known := world._known.keys()
			var was := _stand()
			world.warp(from.lerp(goal, (i + 1) / 90.0))
			drive.frame()
			var here := _stand()
			var eye: Vector3 = drive.view.camera.global_position
			var side := Vector2(signf(eye.x - here.x), signf(eye.z - here.y))
			var fresh := {}
			for cell: Vector2i in world._known:
				if world._known.size() != known.size() and not known.has(cell):
					fresh[cell] = true
			for cell: Vector2i in before:
				if _goal(cell) == before[cell]:
					continue
				moved += 1
				var near: bool = [was, here].any(func(body: Vector2) -> bool:
					var ahead := (Vector2(cell) + Vector2(0.5, 0.5) - body) * side
					return maxf(ahead.x, ahead.y) < AHEAD and minf(ahead.x, ahead.y) > -BEHIND)
				var told: bool = Field.AROUND.any(func(side: Vector2i) -> bool: return fresh.has(cell + side))
				if not near and not told:
					return "walking to %s changed the wall at %s" % [here, cell]
				if not there and not near:
					return "walking back over known land changed the wall at %s" % cell
		there = false
	if moved == 0:
		return "no wall changed on the way"
	_summary += ", %d changes on 35 m" % moved
	return ""


## Where the figure is drawn, a tick behind the world.
func _stand() -> Vector2:
	return Vector2(drive.view.player.position.x, drive.view.player.position.z)


func _goal(cell: Vector2i) -> float:
	return _field()._goal[cell.y * AREA.x + cell.x]


## Of every kind of body: a third of a cell nearer, within the same cell, more of a wall is gone.
## The rest of the scene is out of its reach, so the difference is its own.
func _walls_go_by_where_exactly_a_body_stands() -> String:
	var room: Array[Rect2i] = [Rect2i(10, 10, 9, 9)]
	for kind: String in ["figure", "opponent", "chest", "sack"]:
		await _enter(room, Vector2(14.5, 14.5))
		var eye: Vector3 = drive.view.camera.global_position
		var way := Vector2(signf(eye.x - 14.5), signf(eye.z - 14.5))
		var corner := Vector2(14.5, 14.5) + way * 4.0
		world.warp(corner)
		_settle()
		if kind != "figure":
			world.warp(Vector2(14.5, 14.5) - way * 4.0)
		_settle()
		var gone: Array[PackedByteArray] = []
		for nearer: float in [-0.17, 0.17]:
			_put(kind, corner + way * nearer)
			_settle()
			gone.append(_picture())
		var more := 0
		for i in range(1, gone[0].size(), 4):
			# A wall that has just come into view tells nothing.
			if gone[0][i + 1] == 0:
				continue
			if gone[1][i] < gone[0][i]:
				return "%s: nearer to it a wall came back" % kind
			more += int(gone[1][i] > gone[0][i])
		if more == 0:
			return "%s: where in its cell it stands is all the same" % kind
	return ""


## Puts the only body of its kind at `at`.
func _put(kind: String, at: Vector2, visible := true) -> void:
	var row := {"observed_id": 31, "position": Vector2i(at * UNIT), "visible": visible, "last_seen_tick": 0}
	match kind:
		"figure":
			world.warp(at)
		"opponent":
			world.rows = [_foe(at).merged({"visible": visible})]
		"chest":
			world.chests = [row.merged({"heading": 0.0, "opened": false, "blocks": true})]
		"sack":
			world.sacks = [row]


## Seen it lowers walls, unseen it leaves all as if it were not there.
func _out_of_sight_nothing_moves_a_wall() -> String:
	for kind: String in ["opponent", "chest", "sack"]:
		await _enter([Rect2i(10, 10, 9, 9)], Vector2(14.5, 14.5))
		var eye: Vector3 = drive.view.camera.global_position
		var way := Vector2(signf(eye.x - 14.5), signf(eye.z - 14.5))
		world.warp(Vector2(14.5, 14.5) + way * 4.0)
		_settle()
		world.warp(Vector2(14.5, 14.5) - way * 4.0)
		_settle()
		var alone := _picture()
		for visible: bool in [false, true, false]:
			_put(kind, Vector2(14.5, 14.5) + way * 4.0, visible)
			_settle()
			if (_picture() == alone) == visible:
				return "%s %s sight %s" % [kind, "in" if visible else "out of", "lowers no wall" if visible else "moves a wall"]
	return ""


func _walls() -> Array:
	var found := []
	for y in AREA.y:
		for x in AREA.x:
			if _field().is_wall(Vector2i(x, y)):
				found.append(Vector2i(x, y))
	return found


## Two worlds alike in all that was seen, unlike in all that was not, are drawn alike to the
## last triangle and texel, rock told from the walls about it included.
func _nothing_unseen_changes_the_picture() -> String:
	var pictures := []
	# What is seen from two places along a passage leaves unseen rock with walls on three sides.
	var dug: Array[Rect2i] = [Rect2i(2, 2, 1, 1), Rect2i(6, 16, 12, 1)]
	for other in 2:
		var below := Below.dug(AREA, dug, Vector2(8.5, 16.5))
		below.warp(Vector2(14.5, 16.5))
		if other == 1:
			for cell: Vector2i in below.truth:
				if not below._known.has(cell):
					var entry: Dictionary = below.truth[cell]
					entry.ground = "stone" if entry.ground == "rock" else "rock"
					entry.feature = "tree"
		await _open(below)
		var told := 0
		for cell in _walls():
			told += int(_field().kind(cell) == Field.ENCLOSED)
		if told == 0:
			return "no rock is told of along the passage"
		pictures.append([_field()._image.get_data(), _drawn(), _pointed()])
	for i in 3:
		if pictures[0][i] != pictures[1][i]:
			return "what was not seen shows in the %s" % ["texture", "meshes", "pointer"][i]
	return ""


func _drawn() -> Dictionary:
	var found := {}
	for chunk: Node3D in drive.view.terrain.get_children():
		for part: Node in chunk.get_children():
			found["%s/%s" % [chunk.name, part.name]] = part.mesh.surface_get_arrays(0) if part is MeshInstance3D else part.multimesh.instance_count
	return found


func _pointed() -> Array[Vector3]:
	var found: Array[Vector3] = []
	var screen := root.get_visible_rect().size
	for y in range(20, int(screen.y), 60):
		for x in range(20, int(screen.x), 60):
			found.append(drive.view.pointer.ground(Vector2(x, y)))
	return found


## New land builds again only pieces that hold or border it, each once a frame, and known land
## none.
func _new_land_builds_only_its_own_pieces() -> String:
	await _enter([Rect2i(6, 14, 20, 5)], Vector2(7.5, 16.5))
	var most := 0
	var built := 0
	var frames := 0
	for goal: float in [24.5, 7.5]:
		var from := world._position.x
		for i in 120:
			var before := _pieces()
			var known := world._known.duplicate()
			world.warp(Vector2(lerpf(from, goal, (i + 1) / 120.0), 16.5))
			drive.frame()
			var near := {}
			for cell: Vector2i in world._known:
				if not known.has(cell):
					# Rock told from a new cell lies beside it, and its own neighbours change.
					for y in range(-2, 3):
						for x in range(-2, 3):
							near[drive.view.terrain._key(cell + Vector2i(x, y))] = true
			var again := 0
			var now := _pieces()
			for key: Vector2i in now:
				if now[key] != before.get(key):
					again += 1
					if not near.has(key):
						return "the piece %s was built again with nothing new in it" % key
			most = maxi(most, again)
			built += again
			frames += int(again > 0)
	if built == 0:
		return "nothing was built"
	_summary += ", %d pieces built in %d of 240 frames, at most %d at once" % [built, frames, most]
	return ""


func _pieces() -> Dictionary:
	var found := {}
	for key: Vector2i in drive.view.terrain._chunks:
		found[key] = drive.view.terrain._chunks[key].get_instance_id()
	return found


## On arrival every wall and light is as it will be; a turn of the view moves walls also while
## the world is paused, over several frames; a piece built again shows the same at once.
func _arrival_and_pause() -> String:
	await _open(Below.hall("crypt"))
	await drive.dispose()
	drive = Driver.new(self, world)
	drive.frame(0.0)
	var arrived := _field()._image.get_data()
	_settle()
	if _field()._image.get_data() != arrived:
		return "on arrival walls or light are still on their way"
	drive.tap(KEY_SPACE)
	var tick: int = drive.view.port.snapshot.tick
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	drive.frame()
	var passing := _walls().filter(func(cell: Vector2i) -> bool: return _field().gone(cell) > 0.0 and _field().gone(cell) < 1.0).size()
	if passing < 10:
		return "only %d walls were on their way after a half turn" % passing
	_settle()
	if drive.view.port.snapshot.tick != tick:
		return "the world moved on while paused"
	var low := DrawnCave.low_cells(drive.view)
	var before := _drawn()
	drive.view.terrain.open_ground(HOME, true)
	drive.view.terrain.open_ground(HOME, false)
	drive.frame()
	if DrawnCave.low_cells(drive.view) != low or _drawn() != before:
		return "a piece built again is drawn otherwise"
	drive.tap(KEY_SPACE)
	return ""


## Wherever a click falls, it names the wall or the ground that is drawn there: with the walls
## at rest, and while they are on their way. What the menu is told is the same place, and rock
## for a wall.
func _pointer_meets_what_is_drawn() -> String:
	var kinds := {"wall": 0, "foot": 0, "ground": 0}
	for place: String in ["abandoned_mine", "rock_cave", "crypt"]:
		await _open(Below.hall(place))
		for passing in 2:
			_turn(90.0)
			if passing == 1:
				drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-90.0 / Driver.DEGREES_PER_PIXEL, 0.0))
				for i in 3:
					drive.frame()
			var camera: Camera3D = drive.view.camera
			var hits := DrawnHit.new(drive.view)
			var middle := camera.unproject_position(drive.view.player.position)
			for y in range(-240, 241, 24):
				for x in range(-240, 241, 24):
					var at := middle + Vector2(x, y)
					if not root.get_visible_rect().has_point(at):
						continue
					var floor_hit := DrawnHit.under(drive.view.terrain, camera, at)
					var thing := hits.thing(camera, at)
					# Land not seen is not drawn, and is level to the pointer: it covers the part of a
					# wall below the ground.
					if floor_hit.is_empty() and not thing.is_empty() and thing.point.y < 0.0:
						var ray := camera.project_ray_normal(at)
						floor_hit = {"point": thing.point - ray * (thing.point.y / ray.y), "along": thing.along - thing.point.y / ray.y}
					var gap: float = thing.get("along", INF) - floor_hit.get("along", INF)
					if hits.unsure or (thing.is_empty() and floor_hit.is_empty()) or absf(gap) < 0.005:
						continue
					var named: Vector3 = drive.view.pointer.ground(at)
					# A body in front of the land is named instead of it.
					var told: Dictionary = drive.view.pointer.at(at)
					if told.get("kind") == Pointer.GROUND and (told.point != named or told.cell != Vector2i(floori(named.x), floori(named.z))):
						return "%s: the click at %s leads to %s, but the menu is told %s" % [place, at, named, told]
					if gap < 0.0:
						if Vector2i(floori(named.x), floori(named.z)) != thing.cell:
							return "%s: the click at %s on the wall in %s named %s" % [place, at, thing.cell, named]
						if told.get("kind") == Pointer.GROUND:
							if drive.view.port.land_at(told.cell).get("ground") != "rock":
								return "%s: the wall in %s at %s is told as %s" % [place, thing.cell, at, drive.view.port.land_at(told.cell)]
						kinds["foot" if _field().gone(thing.cell) > 0.5 else "wall"] += 1
					elif not _in_stair(floor_hit.point):
						if Vector2(named.x, named.z).distance_to(Vector2(floor_hit.point.x, floor_hit.point.z)) > 0.02:
							return "%s: the click at %s on the ground at %s named %s" % [place, at, floor_hit.point, named]
						kinds.ground += 1
	for kind: String in kinds:
		if kinds[kind] < 20:
			return "too few clicks of a kind: %s" % kinds
	_summary += ", clicks %s" % kinds
	return ""


## From every quarter a click on the floor close behind a wall that is all the way down leads
## there, though the wall's upper part still shows in front of it.
func _pointer_passes_a_wall_at_rest() -> String:
	for place: String in ["crypt", "abandoned_mine", "rock_cave"]:
		await _enter([Rect2i(HOME, Vector2i.ONE)], START, place)
		for turn in 4:
			var camera: Camera3D = drive.view.camera
			var side := Vector2i(signi(roundi(camera.global_position.x - START.x)), signi(roundi(camera.global_position.z - START.y)))
			for cell: Vector2i in [HOME + side, HOME + Vector2i(side.x, 0), HOME + Vector2i(0, side.y)]:
				if _field().gone(cell) != 1.0:
					return "%s view %d: the wall at %s is not all the way down" % [place, turn, cell]
			var spot := Vector3(START.x + side.x * 0.1, 0.0, START.y + side.y * 0.1)
			var up := camera.global_position - spot
			# Where the sight line leaves the cell, it goes into the wall beside it.
			var rise := up.y / maxf(absf(up.x), absf(up.z)) * 0.4
			if rise < CaveLook.HEIGHT * CaveLook.LOW or rise > CaveLook.HEIGHT:
				return "%s view %d proves nothing: the sight line meets the wall %.2f up" % [place, turn, rise]
			var named: Vector3 = drive.view.pointer.ground(camera.unproject_position(spot))
			if named.distance_to(spot) > 0.02:
				return "%s view %d: the click on the floor at %s behind a wall named %s" % [place, turn, spot, named]
			_turn(90.0)
	return ""


## As near as a talk brings the view every wall between the eye and a body is all the way down, also
## one that stands or is on its way while people play, and nothing is left of its upper part.
func _no_wall_is_left_before_a_body_from_near() -> String:
	await _enter([Rect2i(12, 12, 6, 5)], Vector2(13.2, 15.6), "abandoned_mine")
	world.rows = [_foe(Vector2(14.3, 15.2))]
	var camera: Camera3D = drive.view.camera
	var met := 0
	var others := 0
	for far: float in [1.8, 2.75, 4.0, 4.9, FreeCamera.DISTANCE_RANGE.x]:
		for turn in 12:
			camera.yaw = turn * 30.0 + 10.0
			camera.pitch = 15.0
			camera.distance = far
			# How the time is cut into frames makes no difference to a wall.
			for i in 4:
				drive.frame(0.5)
			var veil := DrawnCave.veil_of(drive.view)
			for body: Vector3 in [Vector3(13.2, 0.0, 15.6), Vector3(14.3, 0.0, 15.2)]:
				for point: Vector3 in [body + Vector3.UP * 0.1, body + Vector3.UP * 0.8]:
					for i in 60:
						var at := point.lerp(camera.global_position, i / 60.0)
						var cell := Vector2i(floori(at.x), floori(at.z))
						if at.y > CaveLook.HEIGHT or not _field().is_wall(cell):
							continue
						var down := DrawnCave.shows(veil, cell, at) < SeeThrough.REST + 0.001
						if far == FreeCamera.DISTANCE_RANGE.x:
							others += int(not down)
							continue
						met += 1
						if not down or SeeThrough.rest != 0.0:
							return "from %.2f m, turned %d, the wall at %s shows before the body at %s" % [far, turn * 30, cell, body]
	if met < 100 or others < 10:
		return "proves nothing: %d places in walls from near, %d not down from where people play" % [met, others]
	return ""


## What is laid over a body is drawn before the walls that are seen through, and all else that
## is seen through after them: a remembered body stays dim behind such a wall, and a ring shows.
## cave_glass_shot.gd holds the picture itself.
func _walls_seen_through_come_after_bodies() -> String:
	await _enter([Rect2i(HOME, Vector2i.ONE)])
	var cave: Node = drive.view.terrain.cave
	var order: Array[int] = []
	var step: Material = cave.walls._materials.Melting
	while step != null:
		order.append(step.render_priority)
		if step.get_shader_parameter("darkness") != cave._darkness.get_texture():
			return "the walls' step at %d is not told how dark it is" % step.render_priority
		step = step.next_pass
	for i in range(1, order.size()):
		if order[i] <= order[i - 1]:
			return "the walls' steps are drawn in the order %s" % [order]
	for laid: Material in [cave._body, cave._foe, LandView._filter(1.0), LandView._filter(0.5)]:
		if laid.render_priority >= order[0]:
			return "what is laid over a body is drawn at %d, the walls from %d on" % [laid.render_priority, order[0]]
	if order.size() != 4 or order[2] >= 0 or order[3] <= 0:
		return "the walls are drawn at %s, all else at 0" % [order]
	return ""


func _in_stair(point: Vector3) -> bool:
	return Vector2(point.x, point.z).distance_to(world.stair) < 1.5


## The dark of the floor lies over an opponent and a thing near the edge of sight, not over the
## figure, a ring that marks the thing or a body with only seen land about it; it goes when the
## body comes out, and a blow's flash keeps its place.
func _bodies_take_the_dark() -> String:
	await _enter([Rect2i(6, 14, 20, 5)], Vector2(12.5, 16.5))
	var laid: ShaderMaterial = drive.view.terrain.cave._body
	var kept: ShaderMaterial = drive.view.terrain.cave._foe
	# An opponent in sight keeps light enough to be read, though less than all of it.
	if kept.get_shader_parameter("kept") < 0.5 or kept.get_shader_parameter("kept") > 0.8 or laid.get_shader_parameter("kept") != null:
		return "an opponent keeps %s of its light, a thing %s" % [kept.get_shader_parameter("kept"), laid.get_shader_parameter("kept")]
	var thing := {"observed_id": 9, "name": "x", "position": Vector2i(Vector2(16.3, 16.5) * UNIT), "visible": true}
	world.items = [thing]
	world.rows = [_foe(Vector2(16.3, 15.5))]
	drive.frame()
	var foe: Node3D = drive.view.combat.creatures.get(7)
	var item: Node3D = drive.view.objects.shown(9)
	if foe == null or item == null:
		return "the opponent or the thing is not drawn"
	for body: Node3D in [foe, item]:
		for part: MeshInstance3D in _parts(body):
			if (part.material_overlay == (kept if body == foe else laid)) == (part.name == "Ring"):
				return "at the edge of sight the dark is wrong on %s" % part.get_path()
	for part: MeshInstance3D in _parts(drive.view.player):
		if part.material_overlay in [laid, kept]:
			return "the dark lies over the figure"
	var flash := StandardMaterial3D.new()
	var struck: MeshInstance3D = _parts(foe)[0]
	struck.material_overlay = flash
	drive.frame()
	if struck.material_overlay != flash:
		return "the dark took a flash's place"
	struck.material_overlay = null
	world.rows = [_foe(Vector2(12.5, 16.2))]
	drive.frame()
	for part: MeshInstance3D in _parts(foe):
		if part.material_overlay != null:
			return "the dark stays on an opponent beside the figure"
	return ""


static func _parts(body: Node3D) -> Array:
	return body.find_children("*", "MeshInstance3D", true, false)


## Every defined place gets the wall picture, stonework and tints from its definition,
## and an undefined place is refused rather than silently taking another place's colours.
func _each_place_has_its_walls() -> String:
	var places := CaveLook.places()
	if places.is_empty():
		return "no places defined"
	for place: String in places:
		var defined: Dictionary = places[place]
		await _open(Below.hall(place))
		var solid: ShaderMaterial = drive.view.terrain.cave.walls._materials.Walls
		var side: Texture2D = solid.get_shader_parameter("side_picture")
		var expected_side := CaveLook.PICTURES % [defined.face.folder, defined.face.picture]
		if side.resource_path != expected_side:
			return "\"%s\" is walled with %s, expected %s" % [place, side.resource_path, expected_side]
		if solid.get_shader_parameter("rock") != (defined.stone != CaveLook.BUILT):
			return "\"%s\" has the other shape" % place
		if solid.get_shader_parameter("picked") != (defined.stone == CaveLook.CUT):
			return "\"%s\" tells wrongly whether people dug it" % place
		if solid.get_shader_parameter("side_tint") != defined.side_tint \
				or solid.get_shader_parameter("top_tint") != defined.top_tint \
				or solid.get_shader_parameter("grey") != defined.grey:
			return "\"%s\" tints or grey do not match definition" % place
	if not CaveLook.look_for("cellar").is_empty():
		return "undefined place 'cellar' fell back instead of being refused"
	return ""


## Every wall casts the shadow of its full height whatever is drawn, the camera stays where it
## was put, no order is sent and the way to a wall does not depend on its height.
func _leaves_the_rest_alone() -> String:
	await _open(Below.hall("crypt"))
	var camera: Camera3D = drive.view.camera
	if camera.yaw != camera.QUARTER_YAW or camera.pitch != camera.QUARTER_PITCH or not camera.attached:
		return "the camera was moved"
	if not drive.view.port.issued.is_empty():
		return "commands were sent: %s" % [drive.view.port.issued]
	for chunk: Node3D in drive.view.terrain.get_children():
		var walls := chunk.get_node_or_null("Walls") as MeshInstance3D
		if walls == null:
			continue
		var shadow: MeshInstance3D = chunk.get_node("Shadow")
		if shadow.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or shadow.mesh != walls.mesh \
				or walls.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			return "%s casts another shadow than its walls at full height" % chunk.name
	var approach := {}
	for cell in _walls():
		approach[cell] = drive.view.land.standing_in(cell)
		if approach[cell].is_empty():
			return "nothing says how to walk up to the wall at %s" % cell
	_turn(180.0)
	for cell: Vector2i in approach:
		if drive.view.land.standing_in(cell) != approach[cell]:
			return "the way to the wall at %s changed with its height" % cell
	return ""
