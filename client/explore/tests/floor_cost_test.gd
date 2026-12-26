extends "res://explore/tests/explore_stairs_test.gd"
## Same real journey and key events as the stairs test. Measure each direction
## twice in one process. Never count headless frames as rendered samples.
## Headless, also that what the title draws beforehand has every shader file the first floor is
## drawn with. That never draws the preview, which on a real renderer leaks its pictures.

const PrepareCave := preload("res://explore/cave/prepare.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const WorldPort := preload("res://explore/world_port.gd")


func _journey() -> String:
	var draw := "--capture" in OS.get_cmdline_user_args()
	if draw:
		RenderingServer.render_loop_enabled = false
	var failure := _approach()
	if draw:
		RenderingServer.render_loop_enabled = true
	if failure != "":
		return failure
	if draw and "--warm" in OS.get_cmdline_user_args():
		await RenderingServer.frame_post_draw
		await process_frame
		var with_caves := "--caves" in OS.get_cmdline_user_args()
		var at := Time.get_ticks_usec()
		await PrepareCave.once(drive.view, with_caves)
		print("prepare_ms=", (Time.get_ticks_usec() - at) / 1000.0, " caves=", with_caves)
	var view := drive.view
	var port: RefCounted = view.port
	var known: Dictionary = port.known_land()
	var known_houses: Array = port._world.buildings(0)
	var above := _shaders(root)
	for visit in [1, 2]:
		for down in [true, false]:
			if draw:
				# Start just before the next draw, after the previous floor is on screen.
				await RenderingServer.frame_post_draw
				await process_frame
			var start := Time.get_ticks_usec()
			_stairs(62 if down else 60)
			var ready := Time.get_ticks_usec()
			var drawn := "n/a"
			if draw:
				await RenderingServer.frame_post_draw
				drawn = "%.3f" % ((Time.get_ticks_usec() - ready) / 1000.0)
			if port.is_below() != down or not port.stairs.available:
				return "stairs did not reach the other landing"
			if not draw and down and visit == 1:
				failure = _all_prepared(above)
				if failure != "":
					return failure
			if not down and port.known_land() != known:
				return "surface memory changed on return"
			if not down:
				var features := 0
				for cell: Vector2i in known:
					if not view.land.has_seen(cell):
						return "lost sight of %s" % cell
					# Trees are drawn by TerrainView and houses by HouseView, not LandView.
					if known[cell].feature not in ["", "tree", "house"]:
						features += 1
						if view.land._entries.get(cell) != known[cell]:
							return "lost a surface feature at %s" % cell
				if features == 0 or features != view.land._entries.size() or not view.land._seen.is_empty():
					return "unexpected surface snapshot after returning"
				for row: Dictionary in known_houses:
					if not view.houses._houses.has(row.at) and not view.houses._waiting.has(row.at):
						return "lost a surface house at %s" % row.at
				# Water in sight runs, and what is only remembered stands still.
				var flowing: Dictionary = view.terrain._water._in_sight
				for cell: Vector2i in known:
					if known[cell].visible != flowing.has(cell):
						return "the water took %s for %s" % [cell, "remembered" if known[cell].visible else "in sight"]
				if known.has(Vector2i.ZERO) or view.land.has_seen(Vector2i.ZERO):
					return "unseen corner of the region marked seen"
			print("floor-cost visit=%d direction=%s update_ms=%.3f after_update_ms=%s chunks=%d" % [
					visit, "down" if down else "up", (ready - start) / 1000.0, drawn, view.terrain.get_child_count()])
	return ""


## The shader files that anything under `from` is painted with.
static func _shaders(from: Node) -> Dictionary[String, bool]:
	var files: Dictionary[String, bool] = {}
	for node: Node in from.find_children("*", "", true, false):
		var paints: Array[Material] = []
		if node is CanvasItem:
			paints.append(node.material)
		elif node is GeometryInstance3D:
			paints.append_array([node.material_override, node.material_overlay])
			var mesh: Mesh = node.mesh if node is MeshInstance3D else node.multimesh.mesh if node is MultiMeshInstance3D and node.multimesh != null else null
			for i in mesh.get_surface_count() if mesh != null else 0:
				paints.append(node.get_active_material(i) if node is MeshInstance3D else mesh.surface_get_material(i))
		while not paints.is_empty():
			var paint: Material = paints.pop_back()
			if paint == null:
				continue
			paints.append(paint.next_pass)
			if paint is ShaderMaterial and paint.shader != null and paint.shader.resource_path != "":
				files[paint.shader.resource_path] = true
	return files


## Everything below that was not already drawn `above`, plus both states of start_file's
## cave_spacing_m (null vs allowed spacings) and the cave preparation shaders.
func _all_prepared(above: Dictionary[String, bool]) -> String:
	var prev_start := WorldPort.start_file
	var tmp := DirAccess.create_temp("floor_cost_caves")
	JourneyStart.at(tmp, 12, 0, 0)
	if WorldPort.has_caves():
		WorldPort.start_file = prev_start
		return "WorldPort.has_caves() was true for cave_spacing_m: null"
	for spacing: int in [40, 78, 1000]:
		JourneyStart.at(tmp, 12, 0, spacing)
		if not WorldPort.has_caves():
			WorldPort.start_file = prev_start
			return "WorldPort.has_caves() was false for cave_spacing_m: %d" % spacing
	WorldPort.start_file = prev_start

	var preview := PrepareCave.new(false)
	root.add_child(preview)
	var prepared := _shaders(preview)
	preview.free()
	var fresh := _shaders(root).keys().filter(func(file: String) -> bool: return not above.has(file))
	print("shaders first drawn below: ", fresh)
	if fresh.is_empty():
		return "no shader is first drawn below"
	var missing := fresh.filter(func(file: String) -> bool: return not prepared.has(file))
	if not missing.is_empty():
		return "drawn below, and not beforehand: %s" % [missing]

	var cave_preview := PrepareCave.new(true)
	root.add_child(cave_preview)
	var cave_prepared := _shaders(cave_preview)
	cave_preview.free()
	for req: String in fresh + [
		"res://explore/cave/daylight_shaft.gdshader",
		"res://explore/cave/cave_crossfade.gdshader",
	]:
		if not cave_prepared.has(req):
			return "cave PrepareCave(true) missing shader: %s" % req
	return ""


func _summary(ran: int) -> String:
	if "--capture" in OS.get_cmdline_user_args():
		print("GOCCHA_FLOOR_COST_TEST_OK")
	return "floor cost: %d journey, two round trips" % ran
