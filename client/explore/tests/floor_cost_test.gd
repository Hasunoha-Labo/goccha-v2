extends "res://explore/tests/explore_stairs_test.gd"
## Same real journey and key events as the stairs test. Measure each direction
## twice in one process. Never count headless frames as rendered samples.
## Headless, also that what the title draws beforehand has every shader file the first floor is
## drawn with. That never draws the preview, which on a real renderer leaks its pictures.

const PrepareCave := preload("res://explore/cave/prepare.gd")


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
		var at := Time.get_ticks_usec()
		await PrepareCave.once(drive.view)
		print("prepare_ms=", (Time.get_ticks_usec() - at) / 1000.0)
	var view := drive.view
	var port: RefCounted = view.port
	var known: Dictionary = port.known_land()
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
					if known[cell].feature not in ["", "tree"]:
						features += 1
						if view.land._entries.get(cell) != known[cell]:
							return "lost a surface feature at %s" % cell
				if features == 0 or features != view.land._entries.size() or not view.land._seen.is_empty():
					return "unexpected surface snapshot after returning"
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


## Everything below that was not already drawn `above`.
func _all_prepared(above: Dictionary[String, bool]) -> String:
	var preview := PrepareCave.new()
	root.add_child(preview)
	var prepared := _shaders(preview)
	preview.free()
	var fresh := _shaders(root).keys().filter(func(file: String) -> bool: return not above.has(file))
	print("shaders first drawn below: ", fresh)
	if fresh.is_empty():
		return "no shader is first drawn below"
	var missing := fresh.filter(func(file: String) -> bool: return not prepared.has(file))
	return "" if missing.is_empty() else "drawn below, and not beforehand: %s" % [missing]


func _summary(ran: int) -> String:
	if "--capture" in OS.get_cmdline_user_args():
		print("GOCCHA_FLOOR_COST_TEST_OK")
	return "floor cost: %d journey, two round trips" % ran
