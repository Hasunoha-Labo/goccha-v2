extends SceneTree
## Rock in front of the player or an opponent in sight is drawn low, and only that rock: read
## from the nodes drawn, at the camera's default view and turned. Nothing unseen changes it,
## and the world, the orders, the pointer and the camera stay as they were.

const Driver := preload("res://explore/tests/driver.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const DrawnRock := preload("res://explore/tests/drawn_rock.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Foreground := preload("res://explore/foreground.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const HOME := Vector2i(16, 16)
const START := Vector2(16.5, 16.5)
## How far from the rock a body stands that is close up against it. From the middle of a cell
## the default view looks over the next rock's top.
const CLOSE := 0.25
## The near corner, at the default view, of a room three cells wide about HOME.
const CORNER := Vector2(15.0 + CLOSE, 18.0 - CLOSE)
## The share of what whole rock hides that its foot may still hide, and how much of a body
## whole rock must hide to prove it.
const LEFT := 1.0 / 3.0
const BURIED := 0.15


## Rock all round HOME but for a room three cells wide, with opponents as rows.
class Cave extends World:
	var rows: Array[Dictionary] = []

	func object_snapshot() -> Dictionary:
		var objects := super.object_snapshot()
		objects.combatants = rows.duplicate(true)
		return objects


var world: Cave
var drive: Driver
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_hero_reads_from_every_side, _only_rock_in_front, _opponent_and_horn_read,
			_unseen_changes_nothing, _sinks_and_rises, _pointer_meets_what_is_drawn, _survives_a_rebuilt_chunk,
			_leaves_the_rest_alone], _close, func(count: int) -> String:
				return "foreground: %d cases%s" % [count, _summary])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


## A room of floor cells in solid rock, the player at `at`.
func _cave(rooms: Array[Rect2i], at := START) -> void:
	await _close()
	var cells := World.meadow(Vector2i(32, 32))
	for cell: Vector2i in cells:
		cells[cell].ground = "rock"
		for room in rooms:
			if room.has_point(cell):
				cells[cell].ground = "stone"
	world = Cave.new(cells, at)
	drive = Driver.new(self, world)
	_settle()


func _settle() -> void:
	for i in 12:
		drive.frame()


func _foe(at: Vector2, heading: float, phase := "idle") -> Dictionary:
	return {"observed_id": 7, "kind": "iron_beetle", "position": Vector2i(at * UNIT), "heading": heading,
		"phase": phase, "phase_start_tick": 0, "phase_end_tick": 640 if phase != "idle" else 0,
		"weapon": "", "armor": "scale_armor"}


func _turn(degrees: float) -> void:
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-degrees / Driver.DEGREES_PER_PIXEL, 0.0))
	_settle()


func _low() -> Array:
	return DrawnRock.low_cells(drive.view.terrain)


func _hidden(body: PackedVector3Array) -> float:
	return Cover.hidden(body, DrawnRock.around(drive.view, drive.view.player.position), drive.view.camera).share


## What the same rock hides with none of it lowered.
func _buried(body: PackedVector3Array) -> float:
	drive.view.terrain.sink({}, 10.0)
	var share := _hidden(body)
	_settle()
	return share


## Close up against the rock on the camera's side, the figure reads at the default view and at
## every quarter turn.
func _hero_reads_from_every_side() -> String:
	await _cave([Rect2i(HOME, Vector2i.ONE)])
	var worst := 0.0
	for turn in 4:
		var eye: Vector3 = drive.view.camera.global_position
		world.warp(START + Vector2(signf(eye.x - START.x), signf(eye.z - START.y)) * (0.5 - CLOSE))
		_settle()
		var body := DrawnRock.figure(drive.view.player.position)
		var before := _buried(body)
		var after := _hidden(body)
		worst = maxf(worst, after)
		if before < BURIED:
			return "view %d proves nothing: whole rock hides only %.2f" % [turn, before]
		if after > before * LEFT:
			return "view %d: rock still hides %.2f of the figure, %.2f when whole" % [turn, after, before]
		_turn(90.0)
	_summary += ", the figure at most %.2f hidden" % worst
	return ""


## Rock behind the figure, beside it or further off keeps its height, at any turn and tilt.
func _only_rock_in_front() -> String:
	await _cave([Rect2i(HOME, Vector2i.ONE)])
	for turn in 8:
		var camera: Camera3D = drive.view.camera
		var eye := Vector2(camera.global_position.x, camera.global_position.z) - START
		if _low().is_empty():
			return "no rock sank at turn %d" % turn
		for cell: Vector2i in _low():
			var away := Vector2(cell) + Vector2.ONE * 0.5 - START
			if away.dot(eye.normalized()) <= 0.0:
				return "the rock at %s behind the figure sank at turn %d" % [cell, turn]
			if away.length() > 4.0:
				return "the rock at %s, %.1f m off, sank" % [cell, away.length()]
		_turn(45.0)
	drive.hold(KEY_R, true)
	for i in 60:
		drive.frame()
	drive.hold(KEY_R, false)
	_settle()
	if not _low().is_empty():
		return "looking down, with nothing in the way, %s stayed low" % [_low()]
	return ""


## An opponent in sight reads past the rock before it, a windup lowers no rock of its own, and
## the rock rises again once the opponent is gone from sight.
func _opponent_and_horn_read() -> String:
	await _cave([Rect2i(HOME, Vector2i(4, 1))])
	var alone := _low()
	world.rows = [_foe(Vector2(19.3, 17.0 - CLOSE), -PI / 2, "windup")]
	_settle()
	var foe: Node3D = drive.view.combat.creatures.get(7)
	if foe == null:
		return "no opponent is drawn"
	for body: Array in [["opponent", Cover.drawn(foe, Probe.triangles(foe.skeleton))]]:
		var before := _buried(body[1])
		var after := _hidden(body[1])
		if before < BURIED or after > before * LEFT:
			return "rock hides %.2f of the %s, %.2f when whole" % [after, body[0], before]
		_summary += ", the %s %.2f hidden" % [body[0], after]
	# Facing away, its horn stops short of the far end of the room: the rock there stays up,
	# and a windup, which draws nothing ahead of the body, does not lower it either.
	var far_rock := Vector2i(19, 17)
	for phase: String in ["idle", "windup"]:
		world.rows = [_foe(Vector2(17.6, 17.0 - CLOSE), PI / 2, phase)]
		_settle()
		if _low().has(far_rock):
			return "while the opponent is in %s, %s is low" % [phase, _low()]
	world.rows = []
	_settle()
	if _low() != alone:
		return "after the opponent left, %s is low instead of %s" % [_low(), alone]
	return ""


## An opponent out of sight, a malformed one, and rock never seen change nothing.
func _unseen_changes_nothing() -> String:
	await _cave([Rect2i(HOME, Vector2i(8, 1))])
	var alone := _low()
	var hidden := _foe(Vector2(19.3, 16.5), 0.0, "windup")
	hidden.visible = false
	for row: Dictionary in [hidden, {"observed_id": 7, "kind": "unknown"}]:
		world.rows = [row]
		_settle()
		if _low() != alone:
			return "an opponent that is not seen moved the rock: %s, %s alone" % [_low(), alone]
	# Seen at the edge of sight, with the rock before it beyond that edge.
	world.rows = [_foe(Vector2(20.4, 16.5), 0.0)]
	_settle()
	var known := world.land(0)
	var unseen := 0
	var everyone := Everyone.new()
	var in_front: Dictionary = Foreground.cells(drive.view.camera.global_position,
			[Vector3(20.4, 0.3, 16.5)] as Array[Vector3], drive.view.terrain, everyone)
	everyone.free()
	for cell: Vector2i in in_front:
		unseen += int(not known.has(cell))
	if unseen == 0:
		return "the fixture has no unseen rock in front of the opponent"
	for cell: Vector2i in _low():
		if not known.has(cell):
			return "the rock at %s sank though it was never seen" % cell
	return ""


class Everyone extends Node3D:
	func has_seen(_cell: Vector2i) -> bool:
		return true


## Rock fades over its foot rather than jumping, both ways, also while the world is paused;
## on entering a place it is already as it will be.
func _sinks_and_rises() -> String:
	await _cave([Rect2i(HOME, Vector2i.ONE)])
	await drive.dispose()
	drive = Driver.new(self, world)
	drive.frame(0.0)
	for node: Node3D in DrawnRock.low_nodes(drive.view.terrain).values():
		if node.get_node("Leaving").visible:
			return "on arrival the rock is still sinking"
	if _low().is_empty():
		return "on arrival no rock is low"
	drive.tap(KEY_SPACE)
	var tick: int = drive.view.port.snapshot.tick
	var first := _low()
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	drive.frame()
	var passing := 0
	for node: Node3D in DrawnRock.low_nodes(drive.view.terrain).values():
		var leaving: MeshInstance3D = node.get_node("Leaving")
		var level: float = leaving.get_surface_override_material(0).get_shader_parameter("coverage")
		passing += int(leaving.visible and level > 0.0 and level < 1.0)
	if passing < first.size() + 1:
		return "only %d rocks were passing between whole and low" % passing
	_settle()
	for cell: Vector2i in first:
		if _low().has(cell):
			return "the rock at %s did not rise again behind the figure" % cell
	if drive.view.port.snapshot.tick != tick:
		return "the world moved on while paused"
	drive.tap(KEY_SPACE)
	return ""


## Over the foot of a lowered rock a click names the ground that shows there; on the foot it
## names that rock, as before.
func _pointer_meets_what_is_drawn() -> String:
	await _cave([Rect2i(HOME - Vector2i.ONE, Vector2i.ONE * 3)], CORNER)
	var camera: Camera3D = drive.view.camera
	var ground := 0
	var feet := 0
	for cell: Vector2i in DrawnRock.low_nodes(drive.view.terrain):
		var node: Node3D = DrawnRock.low_nodes(drive.view.terrain)[cell]
		var foot: MeshInstance3D = node.get_node("Foot")
		var whole: MeshInstance3D = node.get_node("Shadow")
		for height: float in [whole.mesh.get_aabb().end.y - 0.08, foot.mesh.get_aabb().end.y - 0.04]:
			var at := camera.unproject_position(node.global_position + Vector3(-0.1, height, -0.1))
			var from := camera.project_position(at, camera.near)
			var along := camera.project_ray_normal(at)
			var rock := DrawnHit.first_face(DrawnRock.around(drive.view, node.global_position), from, along)
			var floor_hit := DrawnHit.under(drive.view.terrain, camera, at)
			var on_rock: bool = from.distance_to(rock) < floor_hit.along
			var named: Vector3 = drive.view.pointer.ground(at)
			if on_rock:
				# The nearest rock in front names its own cell, at its near side.
				var owner := Vector2i(floori(named.x), floori(named.z))
				if world.truth[owner].ground != "rock":
					return "a click on the rock at %s named open ground %s" % [rock, named]
				feet += 1
			else:
				if Vector2(named.x, named.z).distance_to(Vector2(floor_hit.point.x, floor_hit.point.z)) > 0.02:
					return "a click on the bared ground %s named %s" % [floor_hit.point, named]
				ground += 1
	if ground == 0 or feet == 0:
		return "the clicks met only one kind of thing: %d on ground, %d on rock" % [ground, feet]
	return ""


## A chunk built again, as when an entrance opens in it, shows the low rock from the same frame.
func _survives_a_rebuilt_chunk() -> String:
	await _cave([Rect2i(HOME - Vector2i.ONE, Vector2i.ONE * 3)], CORNER)
	var before := _low()
	drive.view.terrain.open_ground(HOME + Vector2i(1, -1), true)
	drive.frame()
	if _low() != before:
		return "after the chunk was built again %s is low, %s before" % [_low(), before]
	drive.view.terrain.open_ground(HOME + Vector2i(1, -1), false)
	drive.frame()
	for node: Node3D in DrawnRock.low_nodes(drive.view.terrain).values():
		if node.get_node("Leaving").visible:
			return "the rock sank again after the chunk was built again"
	return ""


## The rock's shadow stays whole, the camera is where the player put it, no order is sent and
## lowered rock still stops the player.
func _leaves_the_rest_alone() -> String:
	await _cave([Rect2i(HOME, Vector2i.ONE)])
	var camera: Camera3D = drive.view.camera
	if camera.yaw != camera.QUARTER_YAW or camera.pitch != camera.QUARTER_PITCH or camera.distance != camera.QUARTER_DISTANCE \
			or not camera.attached:
		return "the camera was moved"
	if not drive.view.port.issued.is_empty():
		return "commands were sent: %s" % [drive.view.port.issued]
	for node: Node3D in DrawnRock.low_nodes(drive.view.terrain).values():
		var shadow: MeshInstance3D = node.get_node("Shadow")
		if shadow.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY \
				or shadow.mesh.get_aabb().size.y < node.get_node("Foot").mesh.get_aabb().size.y * 2.0:
			return "a lowered rock lost the shadow of its full height"
	var cell: Vector2i = _low()[0]
	var boxes: Array[AABB] = drive.view.land.standing_in(cell)
	drive.view.terrain.sink({}, 10.0)
	if boxes != drive.view.land.standing_in(cell):
		return "the approach to the rock at %s changed with its height" % cell
	return ""
