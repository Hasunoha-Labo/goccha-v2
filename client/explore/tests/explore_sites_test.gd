extends SceneTree
## Walks to places of two normally generated maps: on the game's own land the nearest of a kind, on
## the other one the coordinates below.
## Run with tools/offscreen/run.sh for stills. The last case isolates view replacement.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const MEMORY := preload("res://explore/memory.gdshader")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
## The places of the game's own land. A test in Rust keeps it the land this build makes.
const LAND := "res://../crates/map/land.json"

class Places extends ScriptedWorld:
	var reports := []

	func snapshot() -> Dictionary:
		var state := super.snapshot()
		state.entities = reports
		return state

var drive: Driver


func _initialize() -> void:
	Engine.max_fps = 30
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [_default_region, _other_region, _forget], _finish, func(n: int) -> String:
		if OS.get_cmdline_user_args().has("--capture"):
			print("GOCCHA_EXPLORE_SITES_TEST_OK")
		return "outdoor travel: %d cases" % n)


func _finish() -> void:
	await drive.dispose()


func _default_region() -> String:
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	var land: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(LAND)))
	var start := Vector2i(land.start[0], land.start[1])
	if view.port.area_size() != Vector2i(land.size[0], land.size[1]) or Vector2i(drive.here()) != start:
		return "expected the default seed and radius"
	var nearest := func(kind: String) -> Vector2i:
		var found := Vector2i.MAX
		for site: Dictionary in land.sites:
			var at := Vector2i(site.at[0], site.at[1])
			# Skip sites already noticed from afar at the starting gate.
			if site.kind == kind and _entry(at).is_empty() and (found == Vector2i.MAX
					or start.distance_squared_to(at) < start.distance_squared_to(found)):
				found = at
		return found
	return await _route(nearest.call("camp"), nearest.call("cairn"))


## Each is seen from the other here, so each is found from the start of a journey of its own.
func _other_region() -> String:
	for place: Array in [[Vector2i(128, 47), "camp"], [Vector2i(218, 38), "cairn"]]:
		await drive.dispose()
		drive = Driver.new(self, GocchaExplore.seeded(23, 128))
		var failure := await _visit(place[0], place[1])
		if failure != "":
			return failure
	return ""


func _route(camp: Vector2i, cairn: Vector2i) -> String:
	var failure := await _visit(camp, "camp")
	if failure != "":
		return failure
	return await _visit(cairn, "cairn")


func _entry(cell: Vector2i) -> Dictionary:
	for entry: Dictionary in drive.view.port.snapshot.entities:
		if entry.cell == cell:
			return entry
	return {}


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK


## Nothing written: the shape names the place and the memory overlay its age, so neither the
## site nor the status line carries text while it is seen, remembered or revisited.
func _textless(marker: Node) -> bool:
	var status: Label = drive.view.get_node("Hud").find_child("Status", true, false)
	return marker.find_children("*", "Label3D", true, false).is_empty() and status.text.is_empty()


func _visit(cell: Vector2i, role: String) -> String:
	var view := drive.view
	var camera: Camera3D = view.camera
	var port: RefCounted = view.port
	var start: Vector3 = port.player_point()
	var centre := Vector2(cell) + Vector2.ONE * 0.5
	var point := Vector3(centre.x, 0, centre.y)
	point.y = view.terrain.height(point) + 0.72
	var label := "%s_%d" % [role, cell.x]
	drive.tap(KEY_C)
	drive.tap(KEY_SPACE)
	drive.frame()
	var pan := (centre - drive.here()).rotated(deg_to_rad(camera.yaw))
	drive.drag(MOUSE_BUTTON_MIDDLE, -pan / (camera.distance * camera.PAN_PER_PIXEL))
	# Allow the nearest chunks to stream in while the player remains still.
	for i in 6:
		drive.frame()
	var screen := camera.unproject_position(point)
	if camera.attached or not root.get_visible_rect().has_point(screen) or not port.paused:
		return label + ": free camera did not frame the site"
	if not _entry(cell).is_empty() or not view.land.standing_in(cell).is_empty():
		return label + ": an unknown place already has a sighting or approach target"
	for node in view.land.get_children():
		if node.get_meta("cell") == cell:
			return label + ": free camera exposed a hidden drawing"
	var ground := DrawnHit.under(view.terrain, camera, screen)
	if ground.is_empty() or ground.cell == cell:
		return label + ": need a ray meeting the ground beyond the site"
	if not await _still(label + "_unknown"):
		return "could not save unknown view"
	var before: int = port.issued.size()
	drive.hold(KEY_SHIFT, true)
	drive.click(MOUSE_BUTTON_LEFT, screen)
	drive.hold(KEY_SHIFT, false)
	if port.issued.size() != before:
		return label + ": issued an order while aiming"
	drive.tap(KEY_SPACE)
	drive.click(MOUSE_BUTTON_LEFT, screen)
	drive.frame(0.0)
	var asked := Vector2(port.snapshot.player.requested_destination) / UNIT
	if asked.distance_to(Vector2(ground.point.x, ground.point.z)) > 0.01 \
			or port.snapshot.player.destination != port.snapshot.player.requested_destination:
		return "%s: hidden click or path diverted from public ground %s to %s" % [label, ground.point, asked]
	for i in 2400:
		drive.frame(0.25)
		if drive.here().distance_to(centre) < 4.0 or port.snapshot.player.destination == null:
			break
	var entry := _entry(cell)
	if entry.get("site_role") != role or not entry.visible:
		return "%s: did not discover on foot from %s at %s: %s" % [label, start, drive.here(), entry]
	var marker := view.land.get_node_or_null("Site_%d" % entry.id) as MeshInstance3D
	if not marker or not RenderChecks.renders(marker, camera) or marker.material_overlay or marker.role != role:
		return label + ": missing visible mesh"
	if not _textless(marker):
		return label + ": a seen site carries text"
	if not await _still(label + "_seen"):
		return "could not save discovery"
	var failure := _click_and_arrive(screen, cell, entry)
	if failure != "":
		return label + ": " + failure
	if not port.move_to(start):
		return label + ": could not start leaving"
	# It is noticed from afar, until something stands in between.
	for i in 400:
		drive.frame(0.25)
		if drive.here().distance_to(centre) > 14.0 and not _entry(cell).visible:
			break
	var memory := _entry(cell)
	if memory.get("visible", true) or memory.get("site_role") != role or memory.id != entry.id:
		return "%s: expected a last sighting with its role, got %s" % [label, memory]
	if not is_instance_valid(marker) or not RenderChecks.renders(marker, camera) or not marker.material_overlay \
			or marker.material_overlay.shader != MEMORY or marker.role != role:
		return label + ": memory is missing or looks current"
	if not _textless(marker):
		return label + ": a remembered site carries text"
	if not await _still(label + "_memory"):
		return "could not save memory"
	failure = _click_and_arrive(screen, cell, entry)
	if failure != "" or marker.material_overlay or not _textless(marker):
		return label + ": revisit failed " + failure
	if not await _still(label + "_return"):
		return "could not save revisit"
	print("  %s: hidden ground %s, discovered, clicked, remembered, returned at %s" % [label, asked, drive.here()])
	return ""


func _click_and_arrive(screen: Vector2, cell: Vector2i, entry: Dictionary) -> String:
	var port: RefCounted = drive.view.port
	var first: int = port.snapshot.tick
	drive.click(MOUSE_BUTTON_LEFT, screen)
	drive.frame(0.0)
	if port.snapshot.player.requested_destination == null:
		return "no order"
	var asked := Vector2(port.snapshot.player.requested_destination) / UNIT
	if Vector2i(asked.floor()) != cell or asked.distance_to(drive.here()) >= (Vector2(entry.position) / UNIT).distance_to(drive.here()):
		return "click missed near side at %s from %s" % [asked, drive.here()]
	for i in 400:
		drive.frame(0.25)
		if port.snapshot.player.destination == null:
			break
	if not _entry(cell).get("visible", false) or drive.here().distance_to(asked) > 0.1:
		return "walk ended at %s instead of %s" % [drive.here(), asked]
	for event: Dictionary in port.events:
		if event.tick > first and event.type == "arrived" and event.entity == entry.id:
			return ""
	return "no arrival for %s" % entry


## A missing report revokes the drawing and its pick target. A new view draws a place out of
## sight from the role reported with it, as a memory, and never from what an old view drew.
func _forget() -> String:
	await drive.dispose()
	var world := Places.new(ScriptedWorld.meadow(Vector2i(16, 16)), Vector2(8.5, 8.5))
	var cell := Vector2i(10, 8)
	var site := {"id": 17, "kind": "site", "visible": true, "site_role": "camp",
			"cell": cell, "position": Vector2i(Vector2(10.5, 8.5) * UNIT)}
	world.reports = [site]
	drive = Driver.new(self, world)
	if drive.view.land.standing_in(cell).is_empty():
		return "expected a reported camp"
	world.reports = []
	drive.frame()
	if drive.view.land.get_child_count() or not drive.view.land.standing_in(cell).is_empty():
		return "removed site is still drawn or pickable"
	world.reports = [site]
	drive.frame()
	await drive.dispose()
	site.visible = false
	site.erase("site_role")
	drive = Driver.new(self, world)
	if drive.view.land.get_child_count() or not drive.view.land.standing_in(cell).is_empty():
		return "a new view inherited another view's site"
	await drive.dispose()
	site.site_role = "camp"
	drive = Driver.new(self, world)
	var camp := drive.view.land.get_node_or_null("Site_17") as MeshInstance3D
	if camp == null or camp.role != "camp" or camp.material_overlay == null or camp.material_overlay.shader != MEMORY \
			or drive.view.land.standing_in(cell).is_empty():
		return "a remembered camp is not drawn as a memory by a new view"
	return ""
