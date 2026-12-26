extends "save_stage.gd"
## A camp seen on the walk and left behind stays drawn as remembered, also in a journey that is
## loaded, where no drawing of it was ever made. With --capture it writes both views to /out.

const MEMORY := preload("res://explore/memory.gdshader")
## A camp of the game's own land, by the road out of the town.
const CAMP := Vector2i(727, 807)


func _cases() -> Array:
	return [_a_camp_outlasts_the_load]


func _a_camp_outlasts_the_load() -> String:
	await _open("camp")
	var port: RefCounted = drive.view.port
	var start: Vector3 = port.player_point()
	port.move_to(Vector3(CAMP.x + 0.5, 0, CAMP.y + 0.5))
	if not _walk_until(func() -> bool: return _camp().get("visible", false)):
		return "never saw the camp"
	port.move_to(start)
	if not _walk_until(func() -> bool: return not _camp().visible):
		return "never lost sight of the camp"
	_look_at_the_camp()
	var seen := _camp()
	await _still("saved")
	var failure := _remembered("before saving")
	if failure == "":
		failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "":
		return failure
	drive.frame(0.0)
	await _still("loaded")
	if _camp() != seen:
		return "saved %s, loaded %s" % [seen, _camp()]
	failure = _remembered("after loading")
	if failure != "":
		return failure
	port = drive.view.port
	port.move_to(Vector3(CAMP.x + 0.5, 0, CAMP.y + 0.5))
	if not _walk_until(func() -> bool: return _camp().visible):
		return "never saw the camp again"
	var again := _drawings()
	if again.size() != 1 or again[0].material_overlay != null:
		return "seen again it is drawn as %s" % [again]
	if OS.get_cmdline_user_args().has("--capture"):
		print("GOCCHA_REMEMBERED_SITE_SAVE_TEST_OK")
	return ""


func _walk_until(done: Callable) -> bool:
	for i in 1200:
		drive.frame(0.25)
		if done.call():
			return true
	return false


func _camp() -> Dictionary:
	for entry: Dictionary in drive.view.port.snapshot.entities:
		if entry.cell == CAMP:
			return entry
	return {}


func _drawings() -> Array:
	return drive.view.land.get_children().filter(func(node: Node) -> bool:
		return node.name.begins_with("Site_") and node.role == "camp" and node.get_meta("cell") == CAMP)


## Drawn once, as a last sighting, and met by the pointer.
func _remembered(when: String) -> String:
	var drawn := _drawings()
	if drawn.size() != 1 or drawn[0].get_meta("cell") != CAMP:
		return "%s %d camps are drawn" % [when, drawn.size()]
	if drawn[0].material_overlay == null or drawn[0].material_overlay.shader != MEMORY:
		return when + " the camp looks as if it were in sight"
	return "" if not drive.view.land.standing_in(CAMP).is_empty() else when + " the pointer passes through the camp"


## The free camera, which a journey keeps, so both views are of the same ground.
func _look_at_the_camp() -> void:
	var camera: Camera3D = drive.view.camera
	var way := Vector2(CAMP) + Vector2.ONE * 0.5 - drive.here()
	drive.drag(MOUSE_BUTTON_MIDDLE, -way.rotated(deg_to_rad(camera.yaw)) / (camera.distance * camera.PAN_PER_PIXEL))
	for i in 12:
		drive.frame(0.25)


func _still(called: String) -> void:
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/%s.png" % called)
