extends SceneTree
## Plays the exploration scene against a stand-in world the test can change, to check what the
## view draws for things it remembers and how it records commands the world refuses.

const RecordingFigure := preload("res://explore/tests/recording_figure.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const Plants := preload("res://plants/plants.gd")
const START := Vector2(6.5, 8.5)
## Where the thing a case looks at stands: the lighthouse.
const PLACE := Vector2i(8, 8)
const AWAY := Vector2(1.5, 8.5)
## It stands well over a metre above its ground.
const TOWER_HEIGHT := 1.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cases := [
		_remembered_land_shows_what_was_seen, _refusals_are_reported_and_cleared, _a_warp_is_not_walked,
		_land_is_requested_as_deltas, _beacon_tracks_sight, _arrivals_add_no_caption,
		_hidden_truth_cannot_change_the_view, _wind_follows_view_clock,
	]
	await CaseRunner.run(self, cases, func() -> void: pass, func(ran: int) -> String:
		return "explore memory: %d cases" % ran)


func _world() -> RefCounted:
	var cells := ScriptedWorld.meadow(Vector2i(24, 16))
	cells[PLACE].feature = "landmark"
	return ScriptedWorld.new(cells, START)


func _tower_drawn(drive: Driver) -> bool:
	var node: MeshInstance3D = drive.view.land.get_node_or_null("Cell_%d_%d" % [PLACE.x, PLACE.y])
	return node != null and node.get_aabb().end.y > TOWER_HEIGHT


## The tower is drawn while seen and while remembered, even after it is pulled down out of
## sight; seeing the cell again draws nothing there. Only what has to be perceived is
## remembered this way: the ground and trees are the terrain's, which is never hidden.
func _remembered_land_shows_what_was_seen() -> String:
	var world := _world()
	var drive := Driver.new(self, world)
	var failure := ""
	if not _tower_drawn(drive):
		failure = "the tower in sight is not drawn"
	if failure == "":
		failure = drive.walk_to(AWAY, func() -> String: return "")
	var node: Node = drive.view.land.get_node_or_null("Cell_%d_%d" % [PLACE.x, PLACE.y])
	if failure == "" and (node == null or node.get_meta("visible")):
		failure = "the tower is not drawn as out of sight from %s" % AWAY
	if failure == "":
		world.truth[PLACE] = {"ground": "grass", "feature": "", "corners": Vector4i(1, 1, 1, 1)}
		for i in 10:
			drive.frame()
		if not _tower_drawn(drive):
			failure = "the remembered tower vanished when it was pulled down out of sight"
	if failure == "":
		failure = drive.walk_to(START, func() -> String: return "")
	if failure == "" and _tower_drawn(drive):
		failure = "seeing the cell again still draws the tower"
	await drive.dispose()
	return failure


## A jump in the world's position puts the figure there in one frame instead of walking it
## across the land in between.
func _a_warp_is_not_walked() -> String:
	var world := _world()
	var drive := Driver.new(self, world)
	var failure := ""
	drive.hold(KEY_UP, true)
	for i in 10:
		drive.frame()
	drive.hold(KEY_UP, false)
	for i in 3:
		drive.frame()
	var target := Vector2(20.5, 4.5)
	world.warp(target)
	drive.frame()
	var at: Vector3 = drive.view.player.position
	if Vector2(at.x, at.z).distance_to(target) > 0.001:
		failure = "one frame after a warp to %s the figure is at %s" % [target, at]
	await drive.dispose()
	return failure


## A refused command is recorded until the next command is accepted, and the record of
## refusals stays bounded however many there are. The world's reason code is for the record,
## never shown to the player.
func _refusals_are_reported_and_cleared() -> String:
	var world := _world()
	var drive := Driver.new(self, world)
	var port: RefCounted = drive.view.port
	var status: Label = drive.view.get_node("Hud").find_child("Status", true, false)
	var failure := ""
	world.refuse = "not_now"
	drive.tap(KEY_SPACE)
	drive.frame()
	if port.last_refusal != "not_now" or port.paused or world.snapshot().paused:
		failure = "a refused pause shows %s, paused=%s" % [port.last_refusal, port.paused]
	elif not status.text.is_empty():
		failure = "a refused pause put %s on the HUD" % status.text
	if failure == "":
		drive.tap(KEY_SPACE)
		drive.frame()
		if port.last_refusal != "" or not port.paused:
			failure = "an accepted pause still shows the refusal %s" % port.last_refusal
	if failure == "":
		for i in 276:
			world.refuse = "older" if i < 20 else "not_now"
			drive.tap(KEY_SPACE)
		if port.refusals.size() != 256 or port.issued.size() != 256:
			failure = "expected 256 refusals and commands, kept %d and %d" % [port.refusals.size(), port.issued.size()]
		elif port.refusals.front() != "not_now" or port.issued.front()[2] != "not_now":
			failure = "kept an older refusal after the log filled"
		drive.tap(KEY_SPACE)
		if failure == "" and (port.issued.size() != 256 or port.issued.back() != ["set_paused", false, ""]):
			failure = "the log did not retain just the newest commands"
	await drive.dispose()
	return failure


class CountingWorld extends ScriptedWorld:
	var requests: Array[int] = []
	var pointed: Array[Vector2i] = []

	func land_at(cell: Vector2i) -> Dictionary:
		pointed.append(cell)
		return super.land_at(cell)

	func land(since_revision: int) -> Dictionary:
		requests.append(since_revision)
		return super.land(since_revision)


func _land_is_requested_as_deltas() -> String:
	var world := CountingWorld.new(ScriptedWorld.meadow(Vector2i(24, 16)), START)
	var drive := Driver.new(self, world)
	var expected := [0]
	for point: Vector2 in [AWAY, START, Vector2(12.5, 8.5)]:
		drive.frame()
		expected.append(world.snapshot().land_revision)
		world.warp(point)
		drive.frame()
	var cell := Vector2i(14, 8)
	var at: Vector2 = drive.view.camera.unproject_position(Vector3(14.5, drive.view.player.position.y, 8.5))
	drive.click(MOUSE_BUTTON_LEFT, at)
	var moved: bool = drive.view.port.issued.back()[0] == "move_to" and world.pointed.is_empty()
	drive.click(MOUSE_BUTTON_RIGHT, at)
	var opened: bool = drive.view.menu.is_open() and drive.view.menu.target.get("cell") == cell
	await drive.dispose()
	if not moved or not opened or world.pointed != [cell]:
		return "ground clicks moved %s, opened %s, read %s, land requests %s" % [moved, opened, world.pointed, world.requests]
	if world.requests != expected:
		return "requested land since %s, expected %s" % [world.requests, expected]
	return ""


func _beacon_tracks_sight() -> String:
	var cells := ScriptedWorld.meadow(Vector2i(24, 16))
	cells[PLACE].feature = "landmark"
	var world := ScriptedWorld.new(cells, START)
	var drive := Driver.new(self, world)
	var failure := ""
	for point: Vector2 in [START, AWAY, START]:
		world.warp(point)
		drive.frame()
		var lights: Array = drive.view.land.find_children("*", "OmniLight3D", true, false)
		if point == AWAY:
			if lights.size() != 1:
				failure = "beacon vanished in one frame"
				break
			var energy: float = lights[0].light_energy
			drive.frame(0.25)
			if not is_instance_valid(lights[0]) or not (lights[0].light_energy > 0 and lights[0].light_energy < energy):
				failure = "beacon did not dim continuously"
			drive.frame(0.3)
			if not drive.view.land.find_children("*", "OmniLight3D", true, false).is_empty():
				failure = "remembered landmark still casts light"
		elif lights.size() != 1 or not lights[0].is_visible_in_tree() or lights[0].light_energy <= 0 \
				or lights[0].global_position.distance_to(Vector3(8.5, 9.2, 8.5)) > 0.01:
			failure = "missing or misplaced light at the observed tower"
	await drive.dispose()
	return failure


class HiddenWorld extends ScriptedWorld:
	const DOOR := Vector2i(AWAY)
	const DOOR_ID := 42
	var hidden_entity := Vector2i(22, 13)
	var next_events: Array[Dictionary] = []
	var reads := 0

	func advance(usec: int) -> Array[Dictionary]:
		super.advance(usec)
		var events := next_events
		next_events = []
		return events

	func land(since_revision: int) -> Dictionary:
		reads += 1
		return super.land(since_revision)

	func snapshot() -> Dictionary:
		reads += 1
		var state := super.snapshot()
		var known := super.land(0)
		var entry: Dictionary = known[PLACE]
		if entry.feature == "landmark":
			state.entities = [{"id": 1, "kind": "landmark", "visible": entry.visible,
					"cell": PLACE, "position": Vector2i(8704, 8704)}]
		if known.has(DOOR) and known[DOOR].feature == "entrance":
			state.entities.append({"id": DOOR_ID, "kind": "dungeon_entrance", "visible": known[DOOR].visible,
					"cell": DOOR, "position": Vector2i(AWAY * GocchaExplore.UNITS_PER_TILE)})
		return state


## The frontier's tower is impassable. Exercise other arrival IDs, an observed entrance and a
## disappearing one at the observation boundary, with the same screen that handles a real walk:
## no arrival puts a caption on the HUD, and the port reads places only from the observation.
func _arrivals_add_no_caption() -> String:
	var cells := ScriptedWorld.meadow(Vector2i(24, 16))
	cells[PLACE].feature = "landmark"
	cells[HiddenWorld.DOOR].feature = "entrance"
	var world := HiddenWorld.new(cells, START)
	var drive := Driver.new(self, world, RecordingFigure.new())
	var failure := _check_arrivals(drive, world)
	await drive.dispose()
	return failure


func _check_arrivals(drive: Driver, world: HiddenWorld) -> String:
	var status: Label = drive.view.get_node("Hud").find_child("Status", true, false)
	var arrival := {"type": "arrived", "entity": HiddenWorld.DOOR_ID}
	world.warp(AWAY)
	world.next_events = [{"type": "reached", "position": Vector2i(AWAY * GocchaExplore.UNITS_PER_TILE)}]
	drive.frame()
	if not status.text.is_empty():
		return "reaching a destination put %s on the HUD" % status.text
	world.next_events = [{"type": "arrived", "entity": 1}]
	drive.frame()
	if not status.text.is_empty():
		return "arrival at the tower put %s on the HUD" % status.text
	world.next_events = [arrival]
	drive.frame()
	if not drive.view.port.arrived_at_entrance(arrival):
		return "the entrance stood at is not in the observation"
	if not status.text.is_empty():
		return "arrival at an observed entrance put %s on the HUD" % status.text
	world.truth[HiddenWorld.DOOR].feature = ""
	world.next_events = [arrival]
	drive.frame()
	if not status.text.is_empty():
		return "an entrance missing from the current observation put %s on the HUD" % status.text
	# Both places were observed before. Remove the tower too, then let the world
	# see both again without handing that newer observation to the view.
	world.truth[PLACE].feature = ""
	world.warp(START)
	drive.frame()
	world.truth[PLACE].feature = "landmark"
	world.truth[HiddenWorld.DOOR].feature = "entrance"
	world.look()
	world.warp(AWAY)
	var reads := world.reads
	var port: RefCounted = drive.view.port
	var arrived: bool = port.arrived_at_entrance(arrival)
	var landmark: Vector3 = port.landmark_point()
	if world.reads != reads:
		return "reading an observed place queried the world again"
	if arrived or landmark != Vector3.INF:
		return "port reported a place outside the current observation"
	drive.frame()
	if not port.arrived_at_entrance(arrival) or port.landmark_point() != Vector3(8.5, 0, 8.5):
		return "new observation did not restore the entrance and remembered tower"
	return ""


## Same observations until the last frame. Vary an unseen building and a hidden entity
## from spawn, then remove the landmark in one world while it is remembered. The HUD stays the
## same throughout; only the re-observed land and its light differ.
func _hidden_truth_cannot_change_the_view() -> String:
	var first := await _observations(false)
	var other := await _observations(true)
	if first.size() != 7 or other.size() != 7:
		return "missing paired observations"
	for i in 6:
		for field in first[i]:
			if first[i][field] != other[i][field]:
				return "hidden truth changed %s at sample %d" % [field, i]
	for i in first.size():
		if first[i].notice or other[i].notice:
			return "the HUD shows a caption at sample %d" % i
	if first.back().hud != other.back().hud:
		return "a remembered tower's removal changed the HUD"
	if first.back().land == other.back().land or first.back().lights == other.back().lights:
		return "re-observation must change both geometry and lighting"
	return ""


func _observations(changed: bool) -> Array:
	var cells := ScriptedWorld.meadow(Vector2i(24, 16))
	cells[PLACE].feature = "landmark"
	cells[HiddenWorld.DOOR].feature = "entrance"
	if changed:
		cells[Vector2i(21, 12)] = {"ground": "road", "feature": "entrance", "corners": Vector4i(1, 1, 1, 1)}
	var world := HiddenWorld.new(cells, START)
	if changed:
		world.hidden_entity = Vector2i(21, 12)
	var drive := Driver.new(self, world, RecordingFigure.new())
	var samples := [_sample(drive.view)]
	world.warp(AWAY)
	world.next_events = [{"type": "arrived", "entity": HiddenWorld.DOOR_ID}]
	drive.frame()
	samples.append(_sample(drive.view))
	if changed:
		cells[PLACE].feature = ""
	drive.hold(KEY_RIGHT, true)
	for i in 4:
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(8, 2))
		drive.frame()
		samples.append(_sample(drive.view))
	drive.hold(KEY_RIGHT, false)
	world.warp(START)
	drive.frame()
	samples.append(_sample(drive.view))
	await drive.dispose()
	return samples


func _sample(view: Node3D) -> Dictionary:
	var land := {}
	for node: MeshInstance3D in view.land.get_children():
		var surfaces := []
		# A cell whose thing is reported gone holds no mesh of its own while the last one leaves.
		for i in node.mesh.get_surface_count() if node.mesh else 0:
			var active := node.get_active_material(i)
			if active is ShaderMaterial:
				surfaces.append([active.shader, active.get_shader_parameter("coverage"), active.get_shader_parameter("retiring"),
						active.get_shader_parameter("roughness"), active.get_shader_parameter("beacon")])
				active = node.mesh.surface_get_material(i)
			var material := active as BaseMaterial3D
			surfaces.append([node.mesh.surface_get_arrays(i), material.albedo_color, material.transparency,
					material.emission, material.emission_energy_multiplier, material.roughness, material.cull_mode])
		var overlay := node.material_overlay as ShaderMaterial
		if overlay:
			surfaces.append([overlay.shader, overlay.get_shader_parameter("memory")])
		land[node.get_meta("cell")] = [node.global_transform, node.is_visible_in_tree(), node.layers,
				node.cast_shadow, node.transparency, surfaces]
	var lights := []
	for light: Light3D in view.find_children("*", "Light3D", true, false):
		lights.append([light.global_transform, light.light_energy, light.light_color, light.shadow_enabled,
				light.is_visible_in_tree(), light.light_cull_mask])
	var hud := []
	for item: Control in view.find_children("*", "Control", true, false):
		hud.append([item.get_global_rect(), item.is_visible_in_tree(), item.modulate, item.text if item is Label else ""])
	# Teleports carry no time. NaN would compare unequal even to itself.
	var pose: Dictionary = view.player.handed.back().duplicate()
	if pose.kind == &"teleport" and is_nan(pose.sim_time):
		pose.sim_time = null
	var status: Label = view.get_node("Hud").find_child("Status", true, false)
	return {"land": land, "lights": lights, "hud": hud, "pose": pose,
			"notice": status.is_visible_in_tree() and not status.text.is_empty(),
			"camera": [view.camera.global_transform, view.camera.fov, view.camera.near, view.camera.far],
			"commands": view.port.issued.duplicate(true)}


## Plant wind follows the view's own clock: each view starts at 0, advances with unpaused world time
## independently of frame rate and phase, holds still while paused or on non-positive delta, and wraps.
func _wind_follows_view_clock() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4451
	var first := Driver.new(self, _world(), RecordingFigure.new())
	if Plants.wind_time != 0.0:
		await first.dispose()
		return "fresh view started wind at %s" % Plants.wind_time
	for i in 8:
		first.frame(rng.randf_range(0.01, 0.2))
	var advanced := Plants.wind_time
	await first.dispose()
	if advanced <= 0.0:
		return "frames did not advance wind_time"
	for rate: int in [30, 60, 64, 144, 240]:
		for phase: float in [0.0, 0.73]:
			var drive := Driver.new(self, _world(), RecordingFigure.new())
			if Plants.wind_time != 0.0:
				await drive.dispose()
				return "new view kept prior wind_time %.6f" % Plants.wind_time
			var elapsed := 0.0
			var count := 0
			while elapsed < 0.75:
				var dt := minf(0.75 - elapsed, (phase if count == 0 and phase > 0.0 else 1.0) / rate)
				elapsed += dt
				drive.frame(dt)
				count += 1
			if Plants.wind_time != 0.75:
				var got := Plants.wind_time
				await drive.dispose()
				return "%d Hz phase %.2f ended wind_time at %.9f" % [rate, phase, got]
			drive.tap(KEY_SPACE)
			for i in 5:
				drive.frame(rng.randf_range(0.05, 3.0))
			if not drive.view.port.paused or Plants.wind_time != 0.75:
				var got := Plants.wind_time
				await drive.dispose()
				return "wind moved during pause to %.9f" % got
			drive.tap(KEY_SPACE)
			drive.frame(0.0)
			drive.frame(-0.5)
			if Plants.wind_time != 0.75:
				var got := Plants.wind_time
				await drive.dispose()
				return "non-positive dt moved wind_time to %.9f" % got
			await drive.dispose()
	var world := _world()
	var drive := Driver.new(self, world, RecordingFigure.new())
	var expected := 0.0
	for i in 40:
		var scale: Vector2i = [Vector2i(1, 4), Vector2i(1, 2), Vector2i(1, 1), Vector2i(2, 1)][rng.randi() % 4]
		world.time_scale = scale
		var dt := rng.randf_range(0.01, 0.4)
		drive.frame(dt)
		expected = fposmod(expected + dt * float(scale.x) / scale.y, Plants.WIND_ROUND)
		if absf(Plants.wind_time - expected) > 1e-6:
			var got := Plants.wind_time
			await drive.dispose()
			return "scaled wind_time %.6f diverged from %.6f" % [got, expected]
	drive.view.terrain.run_wind(Plants.WIND_ROUND)
	var wrapped := Plants.wind_time
	await drive.dispose()
	if wrapped < 0.0 or wrapped >= Plants.WIND_ROUND or absf(wrapped - expected) > 1e-5:
		return "wind_time wrap gave %.6f instead of %.6f" % [wrapped, expected]
	return ""
