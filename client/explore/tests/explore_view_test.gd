extends SceneTree
## Plays the exploration scene with raw key and mouse events and checks what the view did:
## the commands it issued, the nodes it drew and the state the world reported.

const Kit := preload("res://explore/v1_look/kit.gd")
const CaveMouth := preload("res://explore/v1_look/cave_mouth.gd")
const LandView := preload("res://explore/land_view.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const DrawnObjects := preload("res://explore/tests/drawn_objects.gd")
const DrawnOldGround := preload("res://explore/tests/drawn_old_ground.gd")
const DrawnCombatants := preload("res://explore/tests/drawn_combatants.gd")
const ObjectCases := preload("res://explore/tests/explore_objects_test.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const EPSILON := 0.01
## What the look kit draws standing on the terrain: nothing, or a tree. Water is the one
## ground it draws without a tile of its own.
const KIT_NATURAL := ["", "tree"]
## The figure stands level, so on the steepest walkable slope a standing sole sits a few
## centimetres off the incline.
const SOLE_TOLERANCE := 0.05
## The figure trails the newest observation by at most one tick; at any walking pace that is
## well under this.
const FIGURE_LAG := 0.1
## Frame rates the figure's path is replayed at, as frame lengths in seconds; the last is irregular.
const RATES := {
	"30 Hz": [1.0 / 30.0], "60 Hz": [1.0 / 60.0], "64 Hz": [1.0 / 64.0], "144 Hz": [1.0 / 144.0],
	"irregular": [1.0 / 30.0, 1.0 / 144.0, 1.0 / 60.0, 1.0 / 45.0, 1.0 / 120.0, 1.0 / 24.0, 0.002],
}
## An order ends within this many tiles of the clicked point.
const ARRIVE_BY_ORDER := 0.1
## Open ground where every direction is walkable for a few metres.
const OPEN_GROUND := Vector2(28.5, 35.5)
## The four ways the camera looks at a thing whose every part is clicked.
const SIDES: Array[Vector2] = [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT]
## Points clicked along each side of a roof.
const ROOF_GRID := 9
## Where the player stands from the camera once it is zoomed all the way in (6 m) and tilted
## all the way down (8 degrees), over the ground, at the starting yaw.
const CLOSE_LOW_CAMERA := Vector2(4.2014, -4.2014)
## Low hills beside the road, reached along it, and a place on a slope there that a low,
## close camera sees at a grazing angle from the south.
const HILLSIDE: Array[Vector2] = [Vector2(43.5, 34.5), Vector2(43.5, 30.5)]
const GRAZED_SLOPE := Vector3(41.90051, 0.57703, 27.07657)
## Screen points tried in each view, across and down, and how many of all of them must have
## shown drawn land for the comparison to mean anything.
const POINTER_GRID := Vector2i(9, 6)
const POINTER_COMPARED := 150
## A tree within sight of the open ground.
const NEAR_TREE := Vector2i(25, 37)
## Directions of travel for the facing check: east, south, west, north and an oblique one.
const TRAVEL: Array[Vector2] = [Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1), Vector2(2, -1)]
## What leaves the ground of its cell open.
const OPEN := ["entrance", "cave_mouth", "shaft"]
## An entrance is drawn as a stair mouth on the ground under an arch at least this tall.
const ENTRANCE_ARCH := 1.5
## Its flight goes at least this far down under the lowest corner of its cell.
const ENTRANCE_DEPTH := 0.5
## Centres of the corner tiles of a walkable route from the start to the entrance
## (the shortest route the sim tests found on the frontier fixture).
const ROUTE: Array[Vector2] = [
	Vector2(4.5, 34.5), Vector2(43.5, 34.5), Vector2(43.5, 18.5), Vector2(16.5, 18.5),
	Vector2(16.5, 6.5), Vector2(11.5, 6.5), Vector2(11.5, 5.5), Vector2(8.5, 5.5),
]
## Every binding the input map must carry, as the events a keyboard and mouse send.
const BINDINGS := {
	"explore_move_forward": [KEY_UP],
	"explore_move_back": [KEY_DOWN],
	"explore_move_left": [KEY_LEFT],
	"explore_move_right": [KEY_RIGHT],
	"explore_camera_forward": [KEY_W],
	"explore_camera_back": [KEY_S],
	"explore_camera_left": [KEY_A],
	"explore_camera_right": [KEY_D],
	"explore_turn_left": [KEY_Q],
	"explore_turn_right": [KEY_E],
	"explore_tilt_up": [KEY_R],
	"explore_tilt_down": [KEY_F],
	"explore_zoom_in": [MOUSE_BUTTON_WHEEL_UP, KEY_EQUAL],
	"explore_zoom_out": [MOUSE_BUTTON_WHEEL_DOWN, KEY_MINUS],
	"explore_orbit": [MOUSE_BUTTON_RIGHT],
	"explore_pan": [MOUSE_BUTTON_MIDDLE],
	"explore_camera_reset": [KEY_C, KEY_HOME],
	"explore_travel": [MOUSE_BUTTON_LEFT],
	"explore_pause": [KEY_SPACE, KEY_P],
	"explore_crouch": [KEY_V],
	"explore_aim": [KEY_SHIFT],
}

var drive: Driver
var structural_checks := 0
## Nodes the drawn check left out because they render into a World3D of their own.
var isolated_skips := 0
## Chunk nodes already compared with the world's terrain, by instance.
var _terrain_chunks := {}
var sloped_ground_checks := 0
var sloped_stance_checks := 0


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	var cases := [
		_clicks_on_the_drawn_roof,
		_orders_and_keys_agree_on_the_held_move, _a_click_on_a_thing_names_its_nearest_point,
		_open_fixture_scene,
		_title_is_main, _bindings_reach_actions, _view_reaches_world_only_through_port,
		_starts_at_quarter_view_on_observed_ground, _drawn_check_leaves_out_only_isolated_worlds,
		_drag_ends_when_the_button_is_up,
		_camera_controls_each_change_one_thing, _keys_move_relative_to_camera, _player_faces_its_travel,
		_click_walks_to_the_pointed_ground, _click_on_a_thing_walks_up_to_it,
		_release_while_paused_stops_the_walk,
		_pause_holds_world_and_keeps_camera, _aim_leaves_time_alone,
		_footsteps_at_each_rate,
		_commands_issued_and_none_refused, _a_click_names_what_the_screen_shows, _walk_draws_only_known_land, _runs_on_the_real_process_loop,
		_the_game_starts_on_the_seeded_region, _low_it_shows_how_far_its_steps_go,
		_structural_coverage,
		_public_sightings,
	]
	await CaseRunner.run(self, cases, _finish, func(ran: int) -> String:
		return "explore view: %d cases, %d structural checks, %d on sloped ground, %d stances on slopes" % [
			ran, structural_checks, sloped_ground_checks, sloped_stance_checks])


## The view sends a move only when it differs from the one the world holds, so it has to know
## what an order did to that move. On a world that can refuse: a refused order leaves the
## held move, and the key let go with the click still stops it; an order taken drops the
## move, so nothing more is sent while no key is down, and a key pressed again in the click's
## frame is sent anew and takes the walk back.
func _orders_and_keys_agree_on_the_held_move() -> String:
	var world := ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(12, 12)), Vector2(6.5, 6.5))
	var own := Driver.new(self, world)
	var port: RefCounted = own.view.port
	var failure := ""
	# [answer to the order, whether the key goes down again with the click].
	for case: Array in [["unreachable", false], ["", false], ["", true], ["unreachable", true]]:
		own.hold(KEY_UP, true)
		own.frame()
		var held: Vector2 = world.snapshot().player.move
		own.hold(KEY_UP, false)
		world.refuse = case[0]
		var sent: int = port.issued.size()
		own.click(MOUSE_BUTTON_LEFT, own.view.camera.unproject_position(own.view.player.position + Vector3(2, 0, 0)))
		if case[1]:
			own.hold(KEY_UP, true)
		own.frame()
		var after: Array = port.issued.slice(sent)
		var state: Dictionary = world.snapshot().player
		var expected := held if case[1] else Vector2.ZERO
		if held == Vector2.ZERO or after.is_empty() or after[0][0] != "move_to" or after[0][2] != case[0]:
			failure = "the click sent %s while the world held %s" % [after, held]
		elif state.move != expected:
			failure = "after an order answered '%s' the world holds %s, not %s (sent %s)" % [case[0], state.move, expected, after]
		elif (state.destination != null) != (case[0] == "" and not case[1]):
			failure = "after an order answered '%s' the destination is %s (sent %s)" % [case[0], state.destination, after]
		own.hold(KEY_UP, false)
		own.frame()
		if failure != "":
			break
	await own.dispose()
	return failure


## A ray through the far eave of the actual mesh can leave the cell before reaching the
## wall. Neither the point on screen nor the expected order uses the picking boxes.
func _clicks_on_the_drawn_roof() -> String:
	# Four consecutive cells exercise all four facades, including the chimney.
	var cells := ScriptedWorld.meadow(Vector2i(18, 18))
	for x in range(8, 12):
		cells[Vector2i(x, 8)].feature = "house"
	var own := Driver.new(self, ScriptedWorld.new(cells, Vector2(8.75, 10.5)))
	var failure := _check_roof_views(own)
	await own.dispose()
	return failure


func _check_roof_views(own: Driver) -> String:
	# Both slopes at 75, 60 and 39 degrees. A low view can show a higher course
	# in front of the eave; the order must still name the same house.
	for tilt: int in [120, 70, 0]:
		for side: Vector2 in [Vector2.UP, Vector2.DOWN]:
			own.tap(KEY_C)
			own.face(side)
			own.drag(MOUSE_BUTTON_RIGHT, Vector2(0, tilt))
			own.frame()
			if own.view.land.get_child_count() != 4:
				return "expected four visible houses"
			for house: MeshInstance3D in own.view.land.get_children():
				var z := 0.04 if side == Vector2.UP else 0.96
				var failure := _check_eave(own, house, z, tilt == 120)
				if failure != "":
					return failure
	return ""


func _check_eave(own: Driver, house: MeshInstance3D, z: float, expect_eave: bool) -> String:
	var camera: Camera3D = own.view.camera
	var screen := camera.get_viewport().get_visible_rect()
	var base := house.global_position + Vector3.UP * house.get_aabb().position.y
	var eave := base + Vector3(0.75, 57.0 / 32.0, z)
	var at := camera.unproject_position(eave)
	if not screen.has_point(at):
		return "the eave at %s is off screen" % eave
	var faces := house.global_transform * house.mesh.get_faces()
	var shown := DrawnHit.first_face(faces, camera.project_position(at, camera.near), camera.project_ray_normal(at))
	if not shown.is_finite() or (expect_eave and shown.distance_to(eave) > 0.001):
		return "expected to see the roof at %s, saw %s" % [eave, shown]
	# The full-width eaves reach all four edges. Stay 5 cm inside the lot.
	var near := Vector2(maxf(base.x + 0.05, own.here().x), base.z + 0.95)
	var asked := _click_asks(own, at)
	if asked.distance_to(near) > EPSILON:
		return "the visible roof at %s asked for %s instead of the near side %s" % [shown, asked, near]
	# Above the far eave but below the ridge: filling the whole roof's
	# bounding box would intercept a click on clear ground here.
	at = camera.unproject_position(base + Vector3(0.75, 2.12, z))
	var ground := DrawnHit.under(own.view.terrain, camera, at)
	shown = DrawnHit.first_face(faces, camera.project_position(at, camera.near), camera.project_ray_normal(at))
	if shown.is_finite() or ground.is_empty() or not screen.has_point(at):
		return "expected clear ground beyond the eave at %s" % eave
	asked = _click_asks(own, at)
	if asked.distance_to(Vector2(ground.point.x, ground.point.z)) > EPSILON:
		return "above the eave at %s asked for %s instead of the ground %s" % [eave, asked, ground.point]
	return ""


## A click on something standing on the ground names the ground at that thing's point
## nearest the player: on a stone to step on, the stone itself; on a tree, a place in the
## tree's cell on the player's side; anywhere on a roof, the house under it, also where the
## pointer only clips the corner of the house's cell. What the near plane cuts away is not in
## the pointer's way, whether the eye sits inside the thing or just before it.
func _a_click_on_a_thing_names_its_nearest_point() -> String:
	var cells := ScriptedWorld.meadow(Vector2i(12, 12))
	var stones := Vector2i(8, 5)
	var tree := Vector2i(5, 4)
	# The middle of this cell is where the camera comes to rest once it is zoomed all the way
	# in and tilted all the way down. The tree there stands a step up, which puts the eye
	# inside its crown whichever pine the kit picks.
	var behind := Vector2i(2, 10)
	var house := Vector2i(8, 8)
	cells[stones] = {"ground": "water", "feature": "stones", "corners": Vector4i(1, 1, 1, 1)}
	cells[house] = {"ground": "road", "feature": "house", "corners": Vector4i(1, 1, 1, 1)}
	for cell: Vector2i in [tree, behind]:
		cells[cell] = {"ground": "grass", "feature": "tree", "corners": Vector4i(1, 1, 1, 1)}
	ScriptedWorld.mound(cells, behind, 1)
	var world := ScriptedWorld.new(cells, Vector2(behind) + Vector2(0.5, 0.5) + CLOSE_LOW_CAMERA)
	var own := Driver.new(self, world)
	own.frame()
	var view: Node3D = own.view
	var failure := ""
	# Whichever part of a thing is clicked, and from whichever side, the walk is to the thing:
	# a window on the far side of a house does not lead round the house. From some sides
	# another thing stands in front of a part; the click then names what the screen shows.
	var drawn := DrawnHit.new(view)
	var home := Vector2(-view.camera.global_basis.z.x, -view.camera.global_basis.z.z)
	for cell: Vector2i in [house, tree, stones]:
		var parts: Array[AABB] = view.land.standing_in(cell)
		var shown_as_itself := {}
		for side: Vector2 in SIDES:
			own.face(side)
			own.frame()
			for i in parts.size():
				var at: Vector2 = view.camera.unproject_position(parts[i].get_center())
				var shown := drawn.thing(view.camera, at)
				if shown.is_empty():
					failure = "no mesh at %s in %s" % [at, cell]
					break
				var nearest := _beside_from(view.land.standing_in(shown.cell), own.here())
				var asked := _click_asks(own, at)
				if shown.cell == cell:
					shown_as_itself[i] = true
				if failure == "" and asked.distance_to(nearest) > 0.01:
					failure = "looking along %s, a click on %s in %s showed %s and asked for %s, not the nearest point %s of the thing it is a part of" % [
							side, parts[i], cell, shown.point, asked, nearest]
		if failure == "" and shown_as_itself.size() < maxi(parts.size(), 1):
			failure = "only %d of the %d parts of the %s in %s were clicked" % [
					shown_as_itself.size(), parts.size(), cells[cell].feature, cell]
	own.face(home)
	own.frame()
	if failure == "":
		# All over the roof, corners included: a pointer that meets the roof beside a corner
		# is inside the house's cell for less than one step of the ray.
		var building: MeshInstance3D = view.land.get_node("Cell_%d_%d" % [house.x, house.y])
		var faces := building.global_transform * building.mesh.get_faces()
		var nearest := Vector2(house) + Vector2(0.05, 0.05)
		for i in ROOF_GRID * ROOF_GRID:
			var share := Vector2(i % ROOF_GRID, i / ROOF_GRID) / (ROOF_GRID - 1.0)
			var above := building.global_position + Vector3(0.01 + share.x * 0.98, 4.0, 0.01 + share.y * 0.98)
			var on_roof := DrawnHit.first_face(faces, above, Vector3.DOWN)
			if not on_roof.is_finite():
				failure = "no roof under %s" % above
				break
			var asked := _click_asks(own, view.camera.unproject_position(on_roof))
			if asked.distance_to(nearest) > 0.01:
				failure = "a click on the roof at %s asked for %s, not the house's nearest point %s" % [on_roof, asked, nearest]
				break
	if failure == "":
		for i in 8:
			own.wheel(MOUSE_BUTTON_WHEEL_UP)
		own.hold(KEY_F, true)
		for i in 40:
			own.frame()
		own.hold(KEY_F, false)
		own.frame()
		var crowns: Array[AABB] = view.land.standing_in(behind)
		var eye: Vector3 = view.camera.global_position
		if not crowns.any(func(box: AABB) -> bool: return box.has_point(eye)):
			failure = "the camera at %s is not inside the tree at %s" % [eye, behind]
		else:
			var ahead: Vector3 = view.player.position + Vector3(2.0, 0.0, 0.0)
			var asked := _click_asks(own, view.camera.unproject_position(ahead))
			if asked.distance_to(Vector2(ahead.x, ahead.z)) > 0.05:
				failure = "from inside the tree a click on %s asked for %s" % [ahead, asked]
	# Back up through the crown until we meet both near-plane cases: a branch clipped between eye
	# and near plane with nothing visible beyond it (click passes to the ground), and one with a
	# second branch still visible beyond the near plane (click must catch the tree).
	var saw_clear := false
	var saw_caught := false
	for step in 80:
		if failure != "" or (saw_clear and saw_caught):
			break
		own.hold(KEY_S, true)
		own.frame(0.01)
		own.hold(KEY_S, false)
		own.frame(0.0)
		var ahead: Vector3 = view.player.position + Vector3(2.0, 0.0, 0.0)
		var at: Vector2 = view.camera.unproject_position(ahead)
		var eye: Vector3 = view.camera.global_position
		var near: Vector3 = view.camera.project_position(at, view.camera.near)
		var clipped := drawn.thing(view.camera, at, true)
		if clipped.get("cell") != behind or clipped.along >= eye.distance_to(near):
			continue
		var visible := drawn.thing(view.camera, at)
		if visible.is_empty() and not saw_clear:
			saw_clear = true
			var asked := _click_asks(own, at)
			if asked.distance_to(Vector2(ahead.x, ahead.z)) > 0.01:
				failure = "through a clipped crown at %s asked for %s instead of %s" % [near, asked, Vector2(ahead.x, ahead.z)]
		elif visible.get("cell") == behind and not saw_caught:
			saw_caught = true
			var wanted := _beside_from(view.land.standing_in(behind), own.here())
			var asked := _click_asks(own, at)
			if asked.distance_to(wanted) > 0.01:
				failure = "through a clipped crown at %s asked for %s instead of %s" % [near, asked, wanted]
	if failure == "" and (not saw_clear or not saw_caught):
		failure = "backing out of %s missed near-plane cases (clear=%s, caught=%s)" % [behind, saw_clear, saw_caught]
	await own.dispose()
	return failure


## Clicks the screen at `at` and returns the place that very click asked to travel to; INF
## when it sent no order. The port keeps only its latest commands, so a new one shows as a new
## last entry: a click that is ignored cannot pass for the one before it.
func _click_asks(own: Driver, at: Vector2) -> Vector2:
	var issued: Array = own.view.port.issued
	var before: Variant = issued[-1] if not issued.is_empty() else null
	own.click(MOUSE_BUTTON_LEFT, at)
	return Vector2.INF if issued.is_empty() or is_same(issued[-1], before) else _asked(own.view.port)


## The place the last command asked to travel to, in tiles, or INF when it was not an order.
func _asked(port: RefCounted) -> Vector2:
	var sent: Array = port.issued[-1] if not port.issued.is_empty() else []
	return Vector2(sent[1]) / GocchaExplore.UNITS_PER_TILE if not sent.is_empty() and sent[0] == "move_to" else Vector2.INF


## Where a walk to a thing made of `parts` ends for a player at `here`: the point of the thing
## nearest the player, each part kept 0.05 inside the cell it stands in.
func _beside_from(parts: Array[AABB], here: Vector2) -> Vector2:
	var nearest := Vector2.INF
	for part: AABB in parts:
		var centre := part.get_center()
		var inside := Vector2(floorf(centre.x), floorf(centre.z)) + Vector2.ONE * 0.05
		var at := here.clamp(Vector2(part.position.x, part.position.z).max(inside),
				Vector2(part.end.x, part.end.z).min(inside + Vector2.ONE * 0.9))
		if here.distance_to(at) < here.distance_to(nearest):
			nearest = at
	return nearest


## Opens the scene the remaining cases share, on the tests' frontier fixture.
func _open_fixture_scene() -> String:
	drive = Driver.new(self)
	return ""


func _finish() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _port() -> RefCounted:
	return drive.view.port


func _last(command: String) -> Array:
	for i in range(_port().issued.size() - 1, -1, -1):
		if _port().issued[i][0] == command:
			return _port().issued[i]
	return []


## Godot, just run and just capture all start the game from the title, which leads here.
func _title_is_main() -> String:
	if ProjectSettings.get_setting("application/run/main_scene") != "res://title/title.tscn":
		return "the title is no longer the main scene"
	return ""


func _bindings_reach_actions() -> String:
	for action: String in BINDINGS:
		for code: int in BINDINGS[action]:
			var event: InputEvent
			if code < 16:
				event = InputEventMouseButton.new()
				event.button_index = code
			else:
				event = InputEventKey.new()
				event.physical_keycode = code
			event.pressed = true
			if not InputMap.event_is_action(event, action):
				return "%s does not trigger %s" % [code, action]
	return ""


## Only world_port.gd names the bridge class; the stand-in is gone.
func _view_reaches_world_only_through_port() -> String:
	if DirAccess.dir_exists_absolute("res://explore/stand_in"):
		return "the stand-in world still exists"
	var port_names_bridge := false
	for file in DirAccess.get_files_at("res://explore/"):
		if not file.ends_with(".gd"):
			continue
		var names_bridge := FileAccess.get_file_as_string("res://explore/" + file).contains("GocchaExplore")
		if file == "world_port.gd":
			port_names_bridge = names_bridge
		elif names_bridge:
			return "%s reaches the world past the port" % file
	return "" if port_names_bridge else "world_port.gd does not use GocchaExplore"


func _starts_at_quarter_view_on_observed_ground() -> String:
	var camera: Camera3D = drive.view.camera
	var forward := -camera.global_basis.z
	var pitch := rad_to_deg(asin(-forward.y))
	if absf(pitch - 39.0) > 0.1 or absf(absf(forward.x) - absf(forward.z)) > 0.01:
		return "the camera does not start at quarter view (pitch %.2f, forward %s)" % [pitch, forward]
	var landmark := _entity("landmark")
	if landmark.is_empty() or not landmark.visible:
		return "the landmark is not reported from the start"
	if not drive.view.land.has_node("Cell_%d_%d" % [landmark.cell.x, landmark.cell.y]):
		return "the landmark's cell is not drawn"
	if not _entity("dungeon_entrance").is_empty():
		return "the entrance is reported before it was perceived"
	return _check_drawn()


## V goes low and stands up again. The floor shows how far the steps go as long as it is low and they
## go further than the ground under the body.
func _low_it_shows_how_far_its_steps_go() -> String:
	for low: bool in [true, false]:
		drive.tap(KEY_V)
		for i in 60:
			drive.frame()
		var shows: bool = _port().own_reach().get("reach", 0.0) > drive.view.own_reach.covered
		if _port().snapshot.player.crouched != low or drive.view.own_reach.visible != shows:
			return "after V it is%s low, and how far it is heard is%s shown" % [
				"" if _port().snapshot.player.crouched else " not", "" if drive.view.own_reach.visible else " not"]
		var failure := _covers_known_land(drive.view.own_reach, _port().known_land())
		if failure != "":
			return failure
	return ""


## The drawn check leaves out only what renders into a World3D of its own. The mounted bag's
## tray and icons are left out and pass; a stray mesh in the scene, directly or through a
## SubViewport that shares the scene's world, still fails.
func _drawn_check_leaves_out_only_isolated_worlds() -> String:
	var view: Node3D = drive.view
	var ui: Control = view.find_child("Inventory", true, false)
	if ui == null:
		return "no inventory in the scene"
	ui._process(0.0)
	if not ui.bag.ok():
		return "the mounted bag did not read the observed bag: %s" % [ui.bag.errors]
	isolated_skips = 0
	var failure := _check_drawn()
	if failure != "":
		return "mounted bag: " + failure
	if isolated_skips == 0:
		return "the mounted bag drew nothing in a world of its own"
	var stray := MeshInstance3D.new()
	stray.name = "StrayMesh"
	stray.mesh = BoxMesh.new()
	view.add_child(stray)
	failure = _check_drawn()
	view.remove_child(stray)
	if not failure.contains("StrayMesh is drawn outside"):
		stray.free()
		return "a stray mesh in the scene passed: %s" % failure
	var shared := SubViewport.new()
	shared.name = "SharedWorld"
	view.add_child(shared)
	shared.add_child(stray)
	failure = _check_drawn()
	shared.free()
	if not failure.contains("StrayMesh is drawn outside"):
		return "a mesh in a SubViewport sharing the scene's world passed: %s" % failure
	return _check_drawn()


## A drag whose release never arrived ends as soon as motion reports the button up, and a
## lost window focus ends any drag.
func _drag_ends_when_the_button_is_up() -> String:
	var camera: Camera3D = drive.view.camera
	if camera.yaw != -45.0:
		return "unexpected initial yaw %s" % camera.yaw
	var start := camera.global_transform
	for button in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		for ending in ["motion without the button", "focus lost"]:
			var press := InputEventMouseButton.new()
			press.button_index = button
			press.pressed = true
			drive._mouse(press)
			if ending == "focus lost":
				camera.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			else:
				var loose := InputEventMouseMotion.new()
				loose.relative = Vector2(100, 0)
				drive._mouse(loose)
			drive.frame(0.0)
			var stopped := camera.global_transform
			var later := InputEventMouseMotion.new()
			later.relative = Vector2(100, 0)
			later.button_mask = 1 << (button - 1)
			drive._mouse(later)
			drive.frame(0.0)
			if not start.is_equal_approx(stopped) or not start.is_equal_approx(camera.global_transform):
				return "after %s the camera still responds to button %d" % [ending, button]
	return ""


## Where the camera looks from, read off its transform: the point on the screen-centre ray
## nearest the player's vertical axis, how far that point is, the view's compass angle and
## pitch, and how far the ray passes from the axis.
func _camera_aim() -> Dictionary:
	var camera: Camera3D = drive.view.camera
	var eye := camera.global_position
	var ray := -camera.global_basis.z
	var axis: Vector3 = drive.view.player.position
	var flat := Vector2(ray.x, ray.z)
	var along := (Vector2(axis.x, axis.z) - Vector2(eye.x, eye.z)).dot(flat) / flat.length_squared()
	var point := eye + ray * along
	return {
		"distance": eye.distance_to(point),
		"compass": rad_to_deg(atan2(ray.x, ray.z)),
		"pitch": rad_to_deg(asin(-ray.y)),
		"height": point.y - axis.y,
		"miss": Vector2(point.x - axis.x, point.z - axis.z).length(),
	}


## Orbit turns only the compass angle, pan only moves the look point, zoom only changes the
## distance, and reset brings back the starting view. W A S D slide the look point over the
## ground along the view and send the world nothing; a view slid away stays put while the
## player walks, until reset joins it to the player again.
func _camera_controls_each_change_one_thing() -> String:
	drive.tap(KEY_C)
	drive.frame()
	var before := _camera_aim()
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(100, 0))
	drive.frame()
	var orbited := _camera_aim()
	var turned := wrapf(orbited.compass - before.compass, -180.0, 180.0)
	if absf(absf(turned) - 100 * Driver.DEGREES_PER_PIXEL) > 0.5 or not _same(orbited, before, ["distance", "pitch", "height", "miss"]):
		return "orbit changed %s into %s" % [before, orbited]
	drive.drag(MOUSE_BUTTON_MIDDLE, Vector2(-80, 40))
	drive.frame()
	var panned := _camera_aim()
	if panned.miss < 0.2 or not _same(panned, orbited, ["compass", "pitch"]):
		return "pan changed %s into %s" % [orbited, panned]
	drive.tap(KEY_C)
	drive.frame()
	var player_before: Vector3 = drive.view.player.position
	var issued_before: int = _port().issued.size()
	for slide in [[KEY_W, Vector2(0, -1)], [KEY_D, Vector2(1, 0)], [KEY_S, Vector2(0, 1)], [KEY_A, Vector2(-1, 0)]]:
		drive.tap(KEY_C)
		drive.frame()
		var centred := _camera_aim()
		var eye: Vector3 = drive.view.camera.global_position
		drive.hold(slide[0], true)
		for i in 15:
			drive.frame()
		drive.hold(slide[0], false)
		drive.frame()
		var slid := _camera_aim()
		var basis: Basis = drive.view.camera.global_basis
		var forward := Vector2(-basis.z.x, -basis.z.z).normalized()
		var right := Vector2(basis.x.x, basis.x.z).normalized()
		var expected: Vector2 = right * slide[1].x - forward * slide[1].y
		var moved: Vector3 = drive.view.camera.global_position - eye
		var key := OS.get_keycode_string(slide[0])
		if not _same(slid, centred, ["compass", "pitch"]):
			return "%s changed %s into %s" % [key, centred, slid]
		var across := Vector2(moved.x, moved.z)
		if absf(moved.y) > 0.01 or across.length() < 1.0 or across.normalized().dot(expected) < 0.99:
			return "%s slid the camera by %s, not along %s" % [key, moved, expected]
	if drive.view.player.position != player_before or _port().issued.size() != issued_before:
		return "sliding the camera moved the player or reached the world: %s" % [_port().issued.slice(issued_before)]
	drive.hold(KEY_D, true)
	drive.frame()
	drive.hold(KEY_D, false)
	drive.frame()
	var parked: Vector3 = drive.view.camera.global_position
	drive.hold(KEY_UP, true)
	for i in 10:
		drive.frame()
	drive.hold(KEY_UP, false)
	drive.frame()
	if drive.view.player.position.distance_to(player_before) < 0.3:
		return "the player did not walk under a view slid away"
	if not drive.view.camera.global_position.is_equal_approx(parked):
		return "a view slid away still travelled with the player"
	drive.tap(KEY_C)
	drive.frame()
	if _camera_aim().miss > 0.01:
		return "reset did not join the view to the player again"
	drive.hold(KEY_DOWN, true)
	for i in 10:
		drive.frame()
	drive.hold(KEY_DOWN, false)
	drive.frame()
	if _camera_aim().miss > 0.01:
		return "a joined view did not travel with the player"
	drive.tap(KEY_C)
	drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.frame()
	var zoomed := _camera_aim()
	if absf(zoomed.distance / before.distance - 1.15) > 0.01 or not _same(zoomed, before, ["compass", "pitch", "height", "miss"]):
		return "zoom changed %s into %s" % [before, zoomed]
	drive.tap(KEY_C)
	drive.frame()
	# The player has walked since the start, so the view is compared around the player.
	if not _same(_camera_aim(), before, ["distance", "compass", "pitch", "height", "miss"]):
		return "reset did not bring back the starting view"
	return ""


func _same(a: Dictionary, b: Dictionary, keys: Array) -> bool:
	for key: String in keys:
		if absf(a[key] - b[key]) > 0.01:
			return false
	return true


## Letting go of the key while paused stops the walk: nothing moves once time runs again.
func _release_while_paused_stops_the_walk() -> String:
	drive.hold(KEY_UP, true)
	drive.frame()
	drive.tap(KEY_SPACE)
	drive.frame()
	drive.hold(KEY_UP, false)
	drive.frame()
	if not _port().snapshot.paused or _last("set_move") != ["set_move", Vector2.ZERO, ""]:
		return "the release did not reach the world before resuming"
	drive.tap(KEY_SPACE)
	drive.frame()
	var resumed: Vector2i = _port().snapshot.player.position
	for i in 10:
		drive.frame()
	if _port().snapshot.paused or _port().snapshot.player.position != resumed:
		return "after a release while paused the player went on from %s to %s" % [resumed, _port().snapshot.player.position]
	if _last("set_move") != ["set_move", Vector2.ZERO, ""]:
		return "the release while paused was not sent: %s" % [_last("set_move")]
	return _check_drawn()


func _keys_move_relative_to_camera() -> String:
	for step in [[KEY_UP, Vector2(0, -1)], [KEY_RIGHT, Vector2(1, 0)]]:
		drive.rest()
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(150, 0))
		var start := drive.here()
		drive.hold(step[0], true)
		for i in 10:
			drive.frame()
		drive.hold(step[0], false)
		drive.frame()
		var basis: Basis = drive.view.camera.global_basis
		var forward := Vector2(-basis.z.x, -basis.z.z).normalized()
		var right := Vector2(basis.x.x, basis.x.z).normalized()
		var expected: Vector2 = right * step[1].x - forward * step[1].y
		var sent: Array = _port().issued[_port().issued.size() - 2]
		if sent[0] != "set_move" or sent[1].distance_to(expected) > 0.001:
			return "%s sent %s, not the camera direction %s" % [OS.get_keycode_string(step[0]), sent, expected]
		if _last("set_move")[1] != Vector2.ZERO:
			return "releasing %s did not stop the move" % OS.get_keycode_string(step[0])
		var walked := drive.here() - start
		if walked.length() < 0.3 or walked.normalized().dot(expected) < 0.99:
			return "%s walked %s instead of along %s" % [OS.get_keycode_string(step[0]), walked, expected]
	return _check_drawn()


## The rendered body turns to the direction it walks, whatever the world calls that direction.
func _player_faces_its_travel() -> String:
	var failure := drive.walk_to(OPEN_GROUND, func() -> String: return "")
	if failure != "":
		return failure
	for travel in TRAVEL:
		drive.face(travel)
		var start := drive.here()
		drive.hold(KEY_UP, true)
		for i in 12:
			drive.frame()
		drive.hold(KEY_UP, false)
		for i in 3:
			drive.frame()
		var walked := drive.here() - start
		var forward: Vector3 = drive.view.player.body().global_basis.z
		var shown := Vector2(forward.x, forward.z)
		if walked.length() < 0.3 or walked.normalized().dot(travel.normalized()) < 0.99:
			return "walking along %s went %s" % [travel, walked]
		if rad_to_deg(absf(shown.angle_to(walked))) > 3.0:
			return "walking %s the body faces %s" % [walked, shown]
		failure = drive.walk_to(start, func() -> String: return "")
		if failure != "":
			return failure
	return _check_drawn()


## A left click orders travel to the ground under the pointer: the view sends that point, rings
## it while the order stands, and the walk ends there. A held key takes the walk back, and
## no click is an order while a movement key or the aim key is down, judged by the keys as
## they are at the click: a key pressed or let go in the same frame counts.
func _click_walks_to_the_pointed_ground() -> String:
	var failure := drive.walk_to(OPEN_GROUND, func() -> String: return "")
	if failure != "":
		return failure
	var view: Node3D = drive.view
	var mark: Control = view.get_node("Hud").find_child("Destination", true, false)
	if mark.visible:
		return "a destination is ringed before any order"
	for target: Vector2 in [OPEN_GROUND + Vector2(2.6, -1.3), OPEN_GROUND]:
		var ground := Vector3(target.x, 0.0, target.y)
		ground.y = DrawnGround.height(view.terrain, ground)
		drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(ground))
		var sent := _last("move_to")
		var asked := Vector2(sent[1]) / GocchaExplore.UNITS_PER_TILE if not sent.is_empty() else Vector2.INF
		if sent.is_empty() or sent[2] != "" or asked.distance_to(target) > 0.05:
			return "a click on %s sent %s" % [target, sent]
		drive.frame()
		if not mark.visible or mark.position.distance_to(view.camera.unproject_position(ground)) > 2.0:
			return "the destination %s is not ringed where it lies" % target
		if not view.player.observe().moving:
			return "the figure does not walk under an order"
		for i in 120:
			if _port().snapshot.player.destination == null:
				break
			drive.frame()
		# The figure is shown up to one tick behind the world.
		for i in 6:
			drive.frame()
		if mark.visible or drive.here().distance_to(target) > ARRIVE_BY_ORDER:
			return "the order to %s ended at %s with the ring %s" % [target, drive.here(), mark.visible]
	var away := Vector3(OPEN_GROUND.x + 3.0, 0.0, OPEN_GROUND.y)
	away.y = DrawnGround.height(view.terrain, away)
	drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(away))
	drive.frame()
	drive.hold(KEY_UP, true)
	drive.frame()
	drive.hold(KEY_UP, false)
	drive.frame()
	if _port().snapshot.player.destination != null or mark.visible:
		return "a held key did not take the walk back from the order"
	# [keys down a frame before the click, keys pressed with the click, keys let go with the
	# click, whether the click is an order]. Nothing runs between the keys and the click.
	var held_cases := [
		[[KEY_UP], [], [], false], [[KEY_SHIFT], [], [], false],
		[[], [KEY_UP], [], false], [[], [KEY_SHIFT], [], false],
		[[KEY_UP], [], [KEY_UP], true], [[KEY_SHIFT], [], [KEY_SHIFT], true],
		[[KEY_UP, KEY_DOWN], [], [], false], [[KEY_LEFT, KEY_RIGHT], [], [], false],
		[[KEY_UP, KEY_DOWN], [], [KEY_UP], false],
	]
	for case: Array in held_cases:
		failure = drive.walk_to(OPEN_GROUND, func() -> String: return "")
		if failure != "":
			return failure
		var orders: int = _port().issued.filter(func(c: Array) -> bool: return c[0] == "move_to").size()
		for key: Key in case[0]:
			drive.hold(key, true)
		drive.frame()
		for key: Key in case[1]:
			drive.hold(key, true)
		for key: Key in case[2]:
			drive.hold(key, false)
		drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(view.player.position + Vector3(2, 0, 0)))
		drive.frame()
		var ordered: bool = _port().issued.filter(func(c: Array) -> bool: return c[0] == "move_to").size() > orders
		var stands: bool = _port().snapshot.player.destination != null
		for key: Key in [KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_SHIFT]:
			drive.hold(key, false)
		drive.frame()
		# A key takes the walk back, so no order outlives its case.
		drive.hold(KEY_DOWN, true)
		drive.frame()
		drive.hold(KEY_DOWN, false)
		drive.frame()
		if _port().snapshot.player.destination != null:
			return "an order outlived a movement key"
		if ordered != case[3] or stands != case[3]:
			return "with %s down, %s pressed and %s let go at the click, an order was %s and its destination %s" % [
					case[0], case[1], case[2], "sent" if ordered else "not sent", "stands" if stands else "is gone"]
	failure = drive.walk_to(OPEN_GROUND, func() -> String: return "")
	if failure != "":
		return failure
	# Walking by key, then in one frame: key up, click, key down again. The key keeps the walk.
	drive.tap(KEY_C)
	drive.hold(KEY_UP, true)
	drive.frame()
	drive.frame()
	var orders_before: int = _port().issued.filter(func(c: Array) -> bool: return c[0] == "move_to").size()
	drive.hold(KEY_UP, false)
	drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(view.player.position + Vector3(2, 0, 0)))
	drive.hold(KEY_UP, true)
	var from := drive.here()
	for i in 8:
		drive.frame()
	var basis: Basis = view.camera.global_basis
	var forward := Vector2(-basis.z.x, -basis.z.z).normalized()
	var walked := drive.here() - from
	var taken: bool = _port().issued.filter(func(c: Array) -> bool: return c[0] == "move_to").size() == orders_before + 1
	var standing: bool = _port().snapshot.player.destination != null
	drive.hold(KEY_UP, false)
	drive.frame()
	if not taken or standing or walked.length() < 0.3 or walked.normalized().dot(forward) < 0.99:
		return "a key pressed again with the click did not keep the walk: order taken %s, destination stands %s, walked %s, forward %s" % [
				taken, standing, walked, forward]
	failure = drive.walk_to(OPEN_GROUND, func() -> String: return "")
	return _check_drawn() if failure == "" else failure


## What stands on the ground is in the pointer's way: a click on a tree's crown names the
## tree, and the walk ends beside it on the player's side, not on the ground the crown hides.
## A pointer that passes over the tree still names the ground beyond it.
func _click_on_a_thing_walks_up_to_it() -> String:
	var failure := drive.walk_to(OPEN_GROUND, func() -> String: return "")
	if failure != "":
		return failure
	var view: Node3D = drive.view
	drive.tap(KEY_C)
	drive.frame()
	var tree: Dictionary = _port().known_land().get(NEAR_TREE, {})
	if tree.get("feature") != "tree" or not tree.visible:
		return "no tree is seen at %s from the open ground" % NEAR_TREE
	var foot := Vector3(NEAR_TREE.x + 0.5, 0.0, NEAR_TREE.y + 0.5)
	foot.y = DrawnGround.height(view.terrain, Vector3(NEAR_TREE.x + 0.05, 0.0, NEAR_TREE.y + 0.05))
	var centre := Vector2(foot.x, foot.z)
	# The second box of a tree is its crown.
	var crown: Vector2 = view.camera.unproject_position(view.land.standing_in(NEAR_TREE)[1].get_center())
	if not view.get_viewport().get_visible_rect().has_point(crown):
		return "the tree's crown is off the screen at %s" % crown
	drive.click(MOUSE_BUTTON_LEFT, crown)
	var sent := _last("move_to")
	var asked := Vector2(sent[1]) / GocchaExplore.UNITS_PER_TILE if not sent.is_empty() else Vector2.INF
	if sent.is_empty() or sent[2] != "" or Vector2i(asked.floor()) != NEAR_TREE:
		return "a click on the tree's crown sent %s" % [sent]
	drive.frame()
	var goal: Vector3 = _port().destination_point()
	var stop := Vector2(goal.x, goal.z)
	if not goal.is_finite() or stop.distance_to(centre) > 1.5 or stop.distance_to(drive.here()) >= centre.distance_to(drive.here()):
		return "the walk to the tree ends at %s, not beside it on the side of %s" % [stop, drive.here()]
	# Along the camera's forward the ray drops about 0.8 m per metre: 4 m beyond the tree it
	# passes over the crown.
	var beyond: Vector2 = centre + view.camera.ground_direction(Vector2.UP) * 4.0
	var ground := Vector3(beyond.x, 0.0, beyond.y)
	ground.y = DrawnGround.height(view.terrain, ground)
	drive.click(MOUSE_BUTTON_LEFT, view.camera.unproject_position(ground))
	sent = _last("move_to")
	asked = Vector2(sent[1]) / GocchaExplore.UNITS_PER_TILE
	if sent[2] != "" or asked.distance_to(beyond) > 0.05:
		return "a click over the tree on %s sent %s" % [beyond, sent]
	drive.frame()
	# A key takes the walk back, so the order does not outlive the case.
	drive.hold(KEY_DOWN, true)
	drive.frame()
	drive.hold(KEY_DOWN, false)
	drive.frame()
	if _port().snapshot.player.destination != null:
		return "the order outlived a movement key"
	return ""


## Whatever the camera is doing, a click names the cell whose drawn surface the screen shows
## under the pointer, and on plain ground the very point: checked against the meshes for a
## grid of screen points in views reached with the controls, among them a low close view
## that grazes a slope, where a pointer followed in steps went over the slope.
## Runs after the check that no command was refused: some of these clicks name places the
## world knows it cannot reach. The next case opens a scene of its own.
func _a_click_names_what_the_screen_shows() -> String:
	for point: Vector2 in HILLSIDE:
		var failure := drive.walk_to(point, func() -> String: return "")
		if failure != "":
			return failure
	var view: Node3D = drive.view
	var compared := 0
	# Each view is reached from the reset one: [yaw the camera faces along, right-drag, wheel
	# steps (up is positive), camera key held and for how many frames].
	var views := [
		[Vector2(0, -1), Vector2(0, -150), 8, KEY_NONE, 0],
		[Vector2(1, -1), Vector2.ZERO, 0, KEY_NONE, 0],
		[Vector2(-1, 0), Vector2(0, 120), -4, KEY_NONE, 0],
		[Vector2(1, 1), Vector2(0, -60), 3, KEY_W, 12],
		[Vector2(0, 1), Vector2(0, 40), -8, KEY_D, 20],
	]
	for pose: Array in views:
		drive.tap(KEY_C)
		drive.frame()
		drive.face(pose[0])
		if pose[1] != Vector2.ZERO:
			drive.drag(MOUSE_BUTTON_RIGHT, pose[1])
		for i in absi(pose[2]):
			drive.wheel(MOUSE_BUTTON_WHEEL_UP if pose[2] > 0 else MOUSE_BUTTON_WHEEL_DOWN)
		if pose[4] > 0:
			drive.hold(pose[3], true)
			for i: int in pose[4]:
				drive.frame()
			drive.hold(pose[3], false)
		# Land that has just come into sight finishes appearing.
		for i in 20:
			drive.frame()
		# The walk to the last click has gone on meanwhile and may have found things.
		var drawn := DrawnHit.new(view)
		var size: Vector2 = view.get_viewport().get_visible_rect().size
		var points: Array[Vector2] = []
		for i in POINTER_GRID.x * POINTER_GRID.y:
			var share := Vector2(i % POINTER_GRID.x, i / POINTER_GRID.x) / Vector2(POINTER_GRID - Vector2i.ONE)
			points.append(Vector2(lerpf(0.05, 0.95, share.x), lerpf(0.08, 0.8, share.y)) * size)
		if pose == views[0]:
			var grazed: Vector2 = view.camera.unproject_position(GRAZED_SLOPE)
			var shown := DrawnHit.under(view.terrain, view.camera, grazed)
			if shown.is_empty() or shown.point.distance_to(GRAZED_SLOPE) > 0.05:
				return "the low view does not show the slope at %s but %s" % [GRAZED_SLOPE, shown]
			for i in 16:
				points.append(grazed + Vector2(i, 0))
		for at: Vector2 in points:
			var shown := DrawnHit.under(view.terrain, view.camera, at)
			var thing := drawn.thing(view.camera, at)
			var asked := _click_asks(drive, at)
			# The compass keeps its clicks from the land behind it; compass_clock_test.gd has its edge.
			if view.compass.visible and view.compass._has_point(at - view.compass.global_position):
				if asked != Vector2.INF:
					return "a click on the compass at %s asked for %s" % [at, asked]
				continue
			# Past the edge of the land nothing is drawn.
			if shown.is_empty() and thing.is_empty():
				continue
			var ground := INF if shown.is_empty() else float(shown.along)
			var standing := INF if thing.is_empty() else float(thing.along)
			# A model can meet the ground exactly; neither surface is then clearly nearer.
			if absf(ground - standing) < 0.001:
				continue
			compared += 1
			var wanted := Vector2(shown.point.x, shown.point.z) if ground < standing else _beside_from(view.land.standing_in(thing.cell), drive.here())
			if asked.distance_to(wanted) > 0.01:
				return "facing %s the screen at %s shows %s, and the click asked for %s, not %s" % [
					pose[0], at, shown.point if ground < standing else thing.point, asked, wanted]
	drive.tap(KEY_C)
	drive.frame()
	# A key takes the walk back, so no order outlives the case.
	drive.hold(KEY_DOWN, true)
	drive.frame()
	drive.hold(KEY_DOWN, false)
	drive.frame()
	if compared < POINTER_COMPARED:
		return "only %d clicks could be compared with the drawn land" % compared
	return ""


func _pause_holds_world_and_keeps_camera() -> String:
	var sounds: Node = drive.view.sounds
	var figure: Node3D = drive.view.player
	drive.hold(KEY_UP, true)
	var steps_before: int = sounds.observe().steps
	for i in 20:
		drive.frame()
	if sounds.observe().steps <= steps_before:
		return "walking made no footsteps"
	drive.tap(KEY_SPACE)
	drive.frame()
	if _last("set_paused") != ["set_paused", true, ""] or not _port().snapshot.paused:
		return "Space did not pause the world"
	var frozen: Dictionary = _port().snapshot.duplicate(true)
	var pose: Dictionary = figure.observe()
	var steps_frozen: int = sounds.observe().steps
	var camera_before: Transform3D = drive.view.camera.global_transform
	drive.hold(KEY_E, true)
	for i in 60:
		drive.frame()
	drive.hold(KEY_E, false)
	var held: Dictionary = _port().snapshot
	if held.tick != frozen.tick or held.player.position != frozen.player.position:
		return "the world advanced while paused"
	if held.player.move == Vector2.ZERO:
		return "a move given while paused was not held"
	if figure.observe() != pose:
		return "the figure moved while paused: %s then %s" % [pose, figure.observe()]
	if sounds.observe().steps != steps_frozen:
		return "footsteps sounded while paused"
	if drive.view.camera.global_transform.is_equal_approx(camera_before):
		return "the camera did not turn while paused"
	drive.tap(KEY_SPACE)
	for i in 20:
		drive.frame()
	var resumed: Dictionary = _port().snapshot
	drive.hold(KEY_UP, false)
	drive.frame()
	if _last("set_paused") != ["set_paused", false, ""] or resumed.paused:
		return "Space did not resume the world"
	if resumed.tick <= frozen.tick or resumed.player.position == frozen.player.position:
		return "the held move did not run after resuming"
	if sounds.observe().steps <= steps_frozen:
		return "footsteps did not resume with the world"
	return _check_drawn()


## Fixed frontier walk with the current protagonist clip. Allow 0.1 m/s for
## start-up and integer steps. Each run should cross five footfall markers.
func _footsteps_at_each_rate() -> String:
	var failure := drive.walk_to(OPEN_GROUND, func() -> String: return "")
	if failure != "":
		return failure
	var figure: Node3D = drive.view.player
	var sounds: Node = drive.view.sounds
	var east := true
	for rate: String in RATES:
		var lengths: Array = RATES[rate]
		drive.face(Vector2(1, 0) if east else Vector2(-1, 0))
		east = not east
		# At its walking speed by then. The count begins with a step just heard, and ends between two.
		drive.hold(KEY_UP, true)
		for i in 30:
			drive.frame()
		var steps: int = sounds.observe().steps
		while sounds.observe().steps == steps:
			drive.frame()
		steps += 1
		var tick: int = _port().snapshot.tick
		var speed := 0.0
		var frames := 0
		var spent := 0.0
		while spent < 1.1:
			var dt: float = lengths[frames % lengths.size()]
			drive.frame(dt)
			spent += dt
			frames += 1
			speed += figure.observe().ground_speed
		drive.hold(KEY_UP, false)
		print("  %s: figure %.2f m/s on average, %d footsteps in %.2f s of world time" % [rate, speed / frames,
				sounds.observe().steps - steps, (_port().snapshot.tick - tick) / 64.0])
		var average := speed / frames
		var steps_taken: int = sounds.observe().steps - steps
		if not is_finite(average) or absf(average - 2.4) > 0.1 or steps_taken != 5:
			return "%s: expected 2.4 m/s and 5 steps, got %.3f and %d" % [rate, average, steps_taken]
		drive.rest()
	return _check_drawn()


## #15: aiming does not slow time. Over equal active frames the world runs as many ticks with
## Shift held as without, and aiming sends the world no command at all. 15 frames are exactly
## 32 ticks, so the fraction carried between frames is the same at both ends.
func _aim_leaves_time_alone() -> String:
	var issued_before: int = _port().issued.size()
	var tick: int = _port().snapshot.tick
	for i in 15:
		drive.frame()
	var plain: int = _port().snapshot.tick - tick
	drive.hold(KEY_SHIFT, true)
	tick = _port().snapshot.tick
	for i in 15:
		drive.frame()
	var aimed: int = _port().snapshot.tick - tick
	var aiming: bool = drive.view.aiming
	drive.hold(KEY_SHIFT, false)
	drive.frame()
	if not aiming or drive.view.aiming:
		return "Shift does not hold aim"
	if aimed != plain:
		return "aiming changed time: %d ticks aimed, %d plain" % [aimed, plain]
	if _port().issued.size() != issued_before:
		return "aiming issued %s" % [_port().issued.slice(issued_before)]
	return ""


func _walk_draws_only_known_land() -> String:
	await _finish()
	drive = Driver.new(self)
	var first_nodes := {}
	for node: Node in drive.view.land.get_children():
		first_nodes[node.get_meta("cell")] = [node.get_instance_id(), node.get_meta("visible")]
	var status: Label = drive.view.get_node("Hud").find_child("Status", true, false)
	var revision: Array = [_port().snapshot.land_revision]
	var frames: Array = [0]
	var each_frame := func() -> String:
		frames[0] += 1
		# On this walk the status line only offers the stairs, while they are at hand; the
		# entrance arrival checked below adds no caption of its own.
		var shown := status.is_visible_in_tree() and not status.text.is_empty()
		if shown != _port().stairs.available:
			return "status %s did not track the stairs at hand at frame %d" % [status.text, frames[0]]
		if _port().snapshot.land_revision != revision[0] or frames[0] % 10 == 0:
			revision[0] = _port().snapshot.land_revision
			return _check_drawn()
		return ""
	for index in ROUTE.size():
		var failure := drive.walk_to(ROUTE[index], each_frame)
		if failure != "":
			return failure
		failure = _stands_on_drawn_ground()
		if failure != "":
			return failure
		if index == 3:
			failure = _camera_moves_change_nothing_drawn()
			if failure != "":
				return failure
	var entrance := _entity("dungeon_entrance")
	if entrance.is_empty() or not entrance.visible:
		return "the entrance was not perceived at the end of the route"
	var arrivals: Array = _port().events.filter(func(e: Dictionary) -> bool: return e.type == "arrived")
	if arrivals.size() != 1 or arrivals[0].entity != entrance.id:
		return "expected one arrival at the entrance, got %s" % [arrivals]
	var node: Node = drive.view.land.get_node_or_null("Cell_%d_%d" % [entrance.cell.x, entrance.cell.y])
	if node == null or _port().known_land()[entrance.cell].feature != "entrance":
		return "the entrance cell is not drawn as an entrance"
	var shape := _drawn_as_entrance(node, _port().known_land()[entrance.cell])
	if shape != "":
		return shape
	var turned := 0
	for cell: Vector2i in first_nodes:
		var now: Node = drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y])
		if now == null or now.get_instance_id() != first_nodes[cell][0]:
			return "the node drawing %s was replaced when its visibility changed" % cell
		if now.get_meta("visible") != first_nodes[cell][1]:
			turned += 1
	if turned == 0:
		return "no cell seen at the start changed visibility on the walk"
	if sloped_ground_checks == 0 or sloped_stance_checks == 0:
		return "the walk never checked the player against sloped ground"
	var commands := _commands_issued_and_none_refused()
	return _memory_filter_matches_sight() if commands == "" else commands


## An arch rises over the cell, a dark stair mouth lies on its ground, and its flight goes
## down into the land: the ground is open there and the darkest faces lie a storey's step
## below it.
func _drawn_as_entrance(node: MeshInstance3D, entry: Dictionary) -> String:
	var c: Vector4i = entry.corners
	var step := float(GocchaExplore.MILLIMETRES_PER_HEIGHT_STEP) / GocchaExplore.MILLIMETRES_PER_TILE
	var base := mini(mini(c.x, c.y), mini(c.z, c.w)) * step
	var top := maxi(maxi(c.x, c.y), maxi(c.z, c.w)) * step
	if node.get_aabb().end.y < base + ENTRANCE_ARCH:
		return "the entrance has no arch: it reaches %.2f over ground at %.2f" % [node.get_aabb().end.y, base]
	var cell := Vector2i(floori(node.position.x), floori(node.position.z))
	if not DrawnGround.open(drive.view, cell):
		return "the ground is drawn over the entrance at %s, hiding its flight" % cell
	var mouth := false
	var deepest := INF
	for surface in node.mesh.get_surface_count():
		var arrays := node.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		for i in vertices.size():
			var y := node.position.y + vertices[i].y
			if colors.size() > i and colors[i].get_luminance() < 0.2:
				mouth = mouth or (y <= top + 0.1 and y >= base)
				deepest = minf(deepest, y)
	if not mouth:
		return "the entrance has no dark stair mouth on its ground"
	if deepest > base - ENTRANCE_DEPTH:
		return "the entrance's flight reaches only %.2f below its ground" % (base - deepest)
	return ""


func _commands_issued_and_none_refused() -> String:
	var accepted: Array = _port().issued.filter(func(c: Array) -> bool: return c[2] == "")
	if accepted.size() < 10:
		return "too few commands were issued: %s" % [_port().issued]
	if not _port().refusals.is_empty():
		return "the world refused %s" % [_port().refusals]
	return ""


## Enter the game through SceneTree, without a driver switching processing back on.
## process_frame fires just before _process, so compare the following snapshot to that
## frame's engine delta. Wall time includes unrelated stalls and skipped frames.
func _runs_on_the_real_process_loop() -> String:
	var speeds := []
	var failure := ""
	for fps in [30, 144]:
		Engine.max_fps = fps
		await _finish()
		# The fixture again, now left to the engine's own loop: the walk needs open ground.
		var scene: Node3D = load(Driver.SCENE).instantiate()
		scene.world = GocchaExplore.frontier(Driver.FIXTURE_SEED)
		root.add_child(scene)
		current_scene = scene
		drive = Driver.new(self, null, null, scene)
		await process_frame
		var keys := [KEY_UP, KEY_RIGHT]
		var tick: int = _port().snapshot.tick
		var start: Vector2i = _port().snapshot.player.position
		var body: Vector3 = current_scene.player.body().global_position
		var eye: Vector3 = current_scene.camera.global_position
		var expected := 0.0
		for key: Key in keys:
			drive.hold(key, true)
		for frame in 16:
			expected += minf(root.get_process_delta_time() * 64.0, 16.0)
			await process_frame
			var elapsed: int = _port().snapshot.tick - tick
			if absf(elapsed - expected) > 1.01:
				failure = "at %d fps frame %d ran %d ticks, expected %.2f" % [fps, frame, elapsed, expected]
				break
		for key: Key in keys:
			drive.hold(key, false)
		if failure != "":
			break
		var ticks: int = _port().snapshot.tick - tick
		var travel := Vector2(_port().snapshot.player.position - start) / 1024.0
		if ticks <= 0 or travel.is_zero_approx():
			failure = "at %d fps the world stood still for 16 frames" % fps
			break
		for movement: Vector3 in [current_scene.player.body().global_position - body, current_scene.camera.global_position - eye]:
			if Vector2(movement.x, movement.z).distance_to(travel) > 0.04 or movement.length() < 0.01:
				failure = "at %d fps body or camera moved %s while the world moved %s" % [fps, movement, travel]
				break
		if failure != "":
			break
		# Setting out it gains the same speed in every tick.
		var walked := 0.0
		for i in ticks:
			walked += minf((i + 1) * _port().acceleration() / 64.0, 2.4) / 64.0
		speeds.append(travel.length() / walked)
	Engine.max_fps = 60
	if failure != "":
		return failure
	if speeds.any(func(share: float) -> bool: return absf(share - 1.0) > 0.02):
		return "of the way its ticks lead the walk covered %.4f at 30 fps and %.4f at 144 fps" % speeds
	return _check_drawn()


## The scene file as a player starts it: nobody hands it a world, and it plays on the region
## grown from the seed, not on the tests' fixture. Whatever that land is, time runs, the
## player can leave the start, and only known land is drawn.
func _the_game_starts_on_the_seeded_region() -> String:
	await _finish()
	var began := Time.get_ticks_msec()
	if change_scene_to_file(Driver.SCENE) != OK:
		return "could not start the exploration scene"
	await scene_changed
	print("the game scene started in %d ms" % (Time.get_ticks_msec() - began))
	drive = Driver.new(self, null, null, current_scene)
	await process_frame
	var region := Vector2i.ONE * 2 * GocchaExplore.DEFAULT_RADIUS_M
	if _port().area_size() != region:
		return "the game started on land of %s tiles, not on the region of %s" % [_port().area_size(), region]
	var tick: int = _port().snapshot.tick
	var start: Vector2i = _port().snapshot.player.position
	var farthest := 0.0
	for key: Key in [KEY_UP, KEY_RIGHT, KEY_DOWN, KEY_LEFT]:
		drive.hold(key, true)
		for frame in 8:
			await process_frame
		drive.hold(key, false)
		await process_frame
		farthest = maxf(farthest, Vector2(_port().snapshot.player.position - start).length() / GocchaExplore.UNITS_PER_TILE)
		if farthest >= 0.1:
			break
	if _port().snapshot.tick <= tick:
		return "time stood still on the seeded region"
	if farthest < 0.1:
		return "the player could not leave the start of the seeded region in any direction"
	return _check_drawn()


func _camera_moves_change_nothing_drawn() -> String:
	var before := _drawn_paths()
	var camera_before: Transform3D = drive.view.camera.global_transform
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(300, -40))
	drive.drag(MOUSE_BUTTON_MIDDLE, Vector2(-120, 60))
	for i in 4:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.tap(KEY_SPACE)
	drive.frame()
	var moved: bool = not drive.view.camera.global_transform.is_equal_approx(camera_before)
	var same: bool = _drawn_paths() == before
	drive.tap(KEY_C)
	drive.tap(KEY_SPACE)
	drive.frame()
	if not moved:
		return "mouse orbit, pan and zoom did not move the camera"
	if not same:
		return "moving the camera changed what is drawn"
	return _check_drawn()


## The same mesh serves a thing in sight and a remembered one. Check the actual filter on
## every settled thing. The 0.8 darkening bound is measured on pixels in fog.gd.
func _memory_filter_matches_sight() -> String:
	drive.tap(KEY_SPACE)
	drive.frame(0.6)
	var known: Dictionary = _port().known_land()
	var states := {}
	for node: MeshInstance3D in drive.view.land.get_children():
		var entry: Dictionary = known[node.get_meta("cell")]
		states[entry.visible] = true
		if entry.visible and node.material_overlay != null:
			return "the %s in sight at %s is still filtered" % [entry.feature, node.get_meta("cell")]
		if not entry.visible:
			var overlay := node.material_overlay as ShaderMaterial
			if not overlay or overlay.shader != preload("res://explore/memory.gdshader"):
				return "the remembered %s at %s is missing its filter" % [entry.feature, node.get_meta("cell")]
			if overlay.get_shader_parameter("memory") != 1.0:
				return "the remembered %s at %s did not finish fading" % [entry.feature, node.get_meta("cell")]
	if states.size() != 2:
		return "need a thing in sight and a remembered one, got %s" % [states.keys()]
	return ""


## Also exercise the structural checks when the generated start has no sightings.
func _public_sightings() -> String:
	await _finish()
	var world := ObjectCases.Sightings.new(ScriptedWorld.meadow(Vector2i(18, 18)), ObjectCases.START)
	drive = Driver.new(self, world)
	var failure := DrawnObjects.check(drive.view)
	if failure != "":
		return failure
	var first: int = drive.view.pickup.target
	var feet: Vector2i = _port().snapshot.player.position
	var at_feet := []
	for item: Dictionary in _port().objects.items:
		if item.visible and item.position == feet:
			at_feet.append(item.observed_id)
	if _port().objects.residents.is_empty() or at_feet.size() < 2 or first not in at_feet:
		return "expected a resident and a pile at the player's feet"
	drive.tap(KEY_X)
	drive.frame()
	if drive.view.pickup.target not in at_feet or drive.view.pickup.target == first:
		return "did not switch the front item of the pile"
	failure = DrawnObjects.check(drive.view)
	if failure != "":
		return failure
	for row: Dictionary in world.observations.residents + world.observations.items:
		row.visible = false
		row.name = "非公開"
	drive.frame()
	failure = DrawnObjects.check(drive.view)
	if failure != "":
		return failure
	# Prove that words on a memory, even hidden ones, cannot pass the check.
	var memory: Node3D = drive.view.objects.get_child(0)
	var label := Label3D.new()
	label.text = "非公開"
	label.visible = false
	memory.add_child(label)
	var rejected := DrawnObjects.check(drive.view)
	label.free()
	if rejected == "":
		return "the marker check accepted words on a memory"
	return DrawnObjects.check(drive.view)


## Every visual node is the player's, part of a terrain chunk, a perceived thing or the shadow
## of old ground in sight. A chunk holds exactly what the look kit makes of the world's
## terrain, which is the same for land the character has not been to. A thing stands in a known
## cell that the world reports it in, stays inside the cell and shows its visibility; every
## known thing has geometry that can actually render; the figure's geometry stays with the
## player. Known land is read fresh from the world. Only individually checked object visuals
## can pass as sightings.
func _check_drawn() -> String:
	structural_checks += 1
	var known: Dictionary = _port().known_land()
	var drawn := {}
	var view: Node3D = drive.view
	for check: Callable in [RenderChecks.framing, RenderChecks.lighting, RenderChecks.body, RenderChecks.hud]:
		var problem: String = check.call(view)
		if problem != "":
			return problem
	var checked := {}
	var problem := DrawnObjects.check(view, checked)
	if problem != "":
		return problem
	problem = DrawnCombatants.check(view, checked)
	if problem != "":
		return problem
	var player_renders := false
	for node: Node in view.find_children("*", "VisualInstance3D", true, false):
		if node == view.get_node("Sun") or checked.has(node):
			continue
		# Panels with a World3D of their own (the bag tray, item icons) are not in the scene.
		if (node as VisualInstance3D).get_world_3d() != view.get_world_3d():
			isolated_skips += 1
			continue
		if node == view.old_ground:
			var failure := DrawnOldGround.check(view)
			if failure != "":
				return failure
			continue
		if node == view.holder_ring:
			if node.visible != (view.pickup.holder != 0):
				return "a ring lies around nothing, or none around what G would look into"
			continue
		if node == view.own_reach:
			var failure := _covers_known_land(node, known)
			if failure != "":
				return failure
			continue
		if node == view.player or view.player.is_ancestor_of(node):
			var failure := _stays_with_player(node, known)
			if failure != "":
				return failure
			player_renders = player_renders or RenderChecks.renders(node, view.camera)
			continue
		var holder: Node = node
		while holder != null and holder.get_parent() != view.land and holder.get_parent() != view.terrain:
			holder = holder.get_parent()
		if holder == null:
			return "%s is drawn outside the terrain, the perceived things and the player" % node.get_path()
		if holder.get_parent() == view.terrain:
			var failure := _made_of_terrain(holder)
			if failure == "":
				failure = _seen_through_is_known(holder, known)
			if failure != "":
				return failure
			continue
		var cell: Vector2i = holder.get_meta("cell")
		if not known.has(cell):
			return "%s is drawn but not known" % cell
		if Kit.feature_mesh(known[cell], 0) == null and not _leaving(holder, node):
			return "a thing is drawn in %s, where the world reports %s" % [cell, known[cell]]
		if holder.get_meta("visible") != known[cell].visible:
			return "%s is drawn with the wrong visibility" % cell
		var box := AABB(node.global_position, Vector3.ZERO)
		if node is MeshInstance3D:
			box = node.global_transform * node.get_aabb()
		if box.position.x < cell.x - EPSILON or box.end.x > cell.x + 1 + EPSILON \
				or box.position.z < cell.y - EPSILON or box.end.z > cell.y + 1 + EPSILON:
			return "%s reaches outside cell %s" % [node.get_path(), cell]
		if RenderChecks.renders(node, view.camera):
			drawn[cell] = true
	if not player_renders:
		return "nothing of the player can render"
	for cell: Vector2i in known:
		if Kit.feature_mesh(known[cell], 0) != null and not drawn.has(cell):
			return "the %s known at %s has nothing that renders" % [known[cell].feature, cell]
	return _player_on_drawn_ground(known)


## Whether `node` is the last mesh of a thing reported gone, dissolving out of a cell node
## that holds nothing else.
func _leaving(holder: MeshInstance3D, node: Node) -> bool:
	if holder.mesh != null or not node is MeshInstance3D or node.get_parent() != holder:
		return false
	for surface in node.mesh.get_surface_count():
		var active := node.get_active_material(surface) as ShaderMaterial
		if active == null or active.shader != preload("res://explore/reveal.gdshader") \
				or active.get_shader_parameter("retiring") != true:
			return false
	return true


## A chunk is inside the land and equal, node for node, to the one the look kit makes of the
## world's terrain for the same cells, and that terrain names only ground and natural things
## the kit draws. Checked once per chunk node.
func _made_of_terrain(chunk: Node3D) -> String:
	if _terrain_chunks.has(chunk.get_instance_id()):
		return ""
	var bounds: Rect2i = chunk.get_meta("bounds")
	if not bounds.has_area() or not Rect2i(Vector2i.ZERO, _port().area_size()).encloses(bounds):
		return "%s covers %s, outside the land" % [chunk.name, bounds]
	var terrain: Dictionary = _port().terrain(bounds.grow(Kit.HALO))
	# The kit draws a ground it has no tile for as grass and leaves out a natural thing it has
	# no model for, without a word; a name it does not know has to fail here instead.
	for ground: String in terrain.ground_names:
		if not Kit.TILES.has(ground) and ground not in ["water", Kit.UNKNOWN]:
			return "the terrain of %s names the ground \"%s\", which the look kit would draw as grass" % [bounds, ground]
	for natural: String in terrain.natural_names:
		if natural not in KIT_NATURAL:
			return "the terrain of %s names \"%s\" standing on it, which the look kit does not draw" % [bounds, natural]
	# A perceived entrance is a stair mouth: its ground is left open for the flight. Read from
	# the world's known land, not from the view. While it dissolves in, that ground is its lid.
	var mouths := {}
	var known: Dictionary = _port().known_land()
	var lid := chunk.name.begins_with("Lid_")
	if lid and (bounds.size != Vector2i.ONE or known.get(bounds.position, {}).get("feature", "") not in OPEN):
		return "%s lies where no entrance or shaft is known" % chunk.name
	for cell: Vector2i in known:
		if known[cell].feature in OPEN and not lid:
			mouths[cell] = CaveMouth.turf(LandView.variant(cell)) if known[cell].feature == "cave_mouth" else PackedVector2Array()
	var made: Node3D = Kit.chunk(terrain, bounds, _port().step_size(), mouths)
	var failure := ""
	var standing := chunk.get_children().filter(func(node: Node) -> bool: return not node.name.begins_with("Thin_") and node.name != &"Water")
	if made.get_child_count() != standing.size() or not made.transform.is_equal_approx(chunk.transform):
		failure = "%s is not laid out as the terrain of %s is" % [chunk.name, bounds]
	for i in made.get_child_count() if failure == "" else 0:
		var drawn: Node = standing[i]
		var wanted: Node = made.get_child(i)
		if drawn.get_class() != wanted.get_class():
			failure = "%s is a %s where the terrain makes a %s" % [drawn.get_path(), drawn.get_class(), wanted.get_class()]
		elif drawn is MeshInstance3D:
			if drawn.mesh.surface_get_arrays(0) != wanted.mesh.surface_get_arrays(0):
				failure = "%s is not the ground of the terrain of %s" % [drawn.get_path(), bounds]
		elif drawn is MultiMeshInstance3D:
			if drawn.multimesh.mesh != wanted.multimesh.mesh or drawn.multimesh.buffer != wanted.multimesh.buffer:
				failure = "%s does not hold what stands on the terrain of %s" % [drawn.get_path(), bounds]
		else:
			failure = "%s is not something the terrain is drawn with" % drawn.get_path()
	made.free()
	if failure == "":
		_terrain_chunks[chunk.get_instance_id()] = true
	return failure


## What a chunk draws beside the kit's terrain is trees and rock seen through in front of the player
## or an opponent: only those, and only where the character has been shown them.
func _seen_through_is_known(chunk: Node3D, known: Dictionary) -> String:
	for node: Node3D in chunk.get_children():
		if not node.name.begins_with("Thin_"):
			continue
		var cell := Vector2i(floori(node.global_position.x), floori(node.global_position.z))
		if not known.has(cell):
			return "what stands at %s is seen through but not known" % cell
		if known[cell].feature != "tree" and known[cell].ground != "rock":
			return "something at %s is seen through where %s on %s is known" % [cell, known[cell].feature, known[cell].ground]
	return ""


## How far the steps are heard is told of seen land alone, of all that the world names and no more.
func _covers_known_land(node: MeshInstance3D, known: Dictionary) -> String:
	if not node.visible:
		return ""
	var named := {}
	for cell: Vector2 in _port().own_reach().get("cells", []):
		named[Vector2i(cell)] = true
	var covered := {}
	var faces := node.mesh.get_faces()
	for i in range(0, faces.size(), 3):
		var middle := (faces[i] + faces[i + 1] + faces[i + 2]) / 3.0
		covered[Vector2i(floori(middle.x), floori(middle.z))] = true
	for cell: Vector2i in covered:
		if not known.has(cell):
			return "how far a step is heard is drawn at %s, which was never seen" % cell
	if not named.has_all(covered.keys()) or not covered.has_all(named.keys()) or covered.is_empty():
		return "how far a step is heard covers %d cells, not the %d named" % [covered.size(), named.size()]
	return ""


## The player's geometry hangs at the observed position, within a body's reach.
func _stays_with_player(node: Node, known: Dictionary) -> String:
	var at: Vector3 = drive.view.player.global_position
	var box := AABB(node.global_position, Vector3.ZERO)
	if node is GeometryInstance3D:
		box = node.global_transform * node.get_aabb()
	var centre := box.get_center()
	if Vector2(centre.x - at.x, centre.z - at.z).length() > 1.0 or box.size.length() > 3.0:
		return "%s is drawn as the player's but sits at %s, the player is at %s" % [node.get_path(), box, at]
	var under := Vector2i(floori(at.x), floori(at.z))
	if not known.has(under) or not known[under].visible:
		return "the player is drawn on land that is not visible"
	return ""


## The observed position lies on the ground drawn there, and the figure trails it on that
## ground by less than a step. Elevation is read from the world, independently of the view.
func _player_on_drawn_ground(known: Dictionary) -> String:
	var state: Dictionary = _port().snapshot
	var unit := float(GocchaExplore.UNITS_PER_TILE)
	var position: Vector2i = state.player.position
	var observed := Vector3(position.x / unit, float(state.player.elevation) * GocchaExplore.MILLIMETRES_PER_HEIGHT_STEP
			/ GocchaExplore.ELEVATION_UNITS_PER_STEP / GocchaExplore.MILLIMETRES_PER_TILE, position.y / unit)
	var cell := Vector2i(floori(observed.x), floori(observed.z))
	# The world's elevation is the land's; over a stair mouth the feet go down the flight
	# drawn there instead, which the next check reads.
	if not DrawnGround.open(drive.view, cell):
		var ground := DrawnGround.height(drive.view.terrain, observed)
		if ground == INF:
			return "nothing is drawn under the observed position %s" % observed
		if absf(ground - observed.y) > 0.001:
			return "the observed position is at height %.4f but the ground drawn there is at %.4f" % [observed.y, ground]
	elif known[cell].feature not in ["entrance", "cave_mouth"]:
		return "the ground of %s is open, but no stair mouth is known there" % cell
	var feet: Vector3 = drive.view.player.position
	if Vector2(feet.x - observed.x, feet.z - observed.z).length() > FIGURE_LAG:
		return "the figure stands at %s, the world puts the player at %s" % [feet, observed]
	var under := DrawnGround.standing(drive.view, feet)
	if under == INF or absf(under - feet.y) > 0.01:
		return "the figure's feet are at %.4f but the ground drawn under them is at %.4f" % [feet.y, under]
	var corners: Vector4i = known[cell].corners
	if not (corners.x == corners.y and corners.y == corners.z and corners.z == corners.w):
		sloped_ground_checks += 1
	return ""


## Standing still, the figure's root is exactly on the drawn ground and both soles touch it.
func _stands_on_drawn_ground() -> String:
	for i in 15:
		drive.frame()
	var figure: Node3D = drive.view.player
	var root := DrawnGround.standing(drive.view, figure.position)
	if absf(root - figure.position.y) > 0.001:
		return "standing, the figure is at %.4f over ground drawn at %.4f" % [figure.position.y, root]
	var meta: RefCounted = MotionMeta.open(Figure.BODY_META)
	var skeleton: Skeleton3D = figure.skeleton()
	var cell := Vector2i(floori(figure.position.x), floori(figure.position.z))
	var carried := not DrawnGround.open(drive.view, cell)
	for foot: String in ["foot_l", "foot_r"]:
		var socket: Dictionary = meta.vfx_socket(foot)
		var sole := (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(socket.bone))
				* MotionMeta.socket_transform(socket)).origin
		var ground := DrawnGround.standing(drive.view, sole, 0.0)
		if DrawnGround.open(drive.view, cell):
			# On a flight both soles cannot meet treads a riser apart: none may sink into the
			# steps, and one carries the body.
			if sole.y - ground < -SOLE_TOLERANCE:
				return "the %s sole sinks %.3f m into the flight drawn at %s" % [foot, ground - sole.y, cell]
			carried = carried or absf(sole.y - ground) <= SOLE_TOLERANCE
		elif absf(sole.y - ground) > SOLE_TOLERANCE:
			return "the %s sole is %.3f m off the ground drawn at %s" % [foot, sole.y - ground, cell]
	if not carried:
		return "neither sole rests on the flight drawn at %s" % cell
	var corners: Vector4i = _port().known_land()[cell].corners
	if not (corners.x == corners.y and corners.y == corners.z and corners.z == corners.w):
		sloped_stance_checks += 1
	return ""


func _drawn_paths() -> Array:
	var paths := []
	for node: Node in drive.view.find_children("*", "VisualInstance3D", true, false):
		paths.append(node.get_path())
	return paths


func _entity(kind: String) -> Dictionary:
	for entity: Dictionary in _port().snapshot.entities:
		if entity.kind == kind:
			return entity
	return {}


## The fixed frontier replay, controls and running game together covered 238
## snapshots before the route was isolated. Don't silently lose any coverage.
func _structural_coverage() -> String:
	if structural_checks < 238:
		return "only %d of at least 238 structural checks ran" % structural_checks
	return ""
