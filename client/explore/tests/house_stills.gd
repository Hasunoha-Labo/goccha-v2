extends SceneTree
## Stills of the houses of the towns as the game shows them: seen through as a whole,
## by day and by night and with remembered things beside it, and whole with the chimney over the
## hearth. Writes /out/<title>.png. Through tools/offscreen/run.sh; `-- --only <text>` draws the
## titles that hold it. `town` is thirty of them in rows from as far off as one can go, and tells what
## they cost a frame to draw; no town is laid out like that.

const Driver := preload("res://explore/tests/driver.gd")
const Town := preload("res://explore/tests/town_world.gd")
const CORNER := Vector2i(14, 14)
const NOON := 12
const NIGHT := 0
const BEHIND := Vector2(3.0, -0.6)
## Title -> [kind, which of them, where the character stands from the corner of its rows, hour, turn of
## the view in degrees, how many steps farther than the game's own distance].
const VIEWS := {
	"house_noon": ["house", 6, BEHIND, NOON, 0.0, 0],
	"house_evening": ["house", 6, BEHIND, 18, 0.0, 2],
	"house_night": ["house", 6, BEHIND, NIGHT, 0.0, 0],
	"memory_noon": ["house", 6, BEHIND, NOON, 0.0, 3],
	"memory_night": ["house", 6, BEHIND, NIGHT, 0.0, 3],
	"inn_noon": ["tavern_inn", 0, Vector2(8.0, -0.6), NOON, 0.0, 3],
	"inn_front": ["tavern_inn", 0, Vector2(1.0, 9.5), NOON, 0.0, 7],
	"hall_front": ["town_hall", 0, Vector2(0.0, 9.5), NOON, 0.0, 7],
	"hall_back": ["town_hall", 0, Vector2(9.0, -1.5), NOON, 180.0, 7],
	"shop_front": ["general_store", 0, Vector2(1.0, 9.0), NOON, 0.0, 3],
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var only := args[args.find("--only") + 1] if args.has("--only") else ""
	root.size = Driver.game_window()
	for title: String in VIEWS:
		if only == "" or only in title:
			await _still(title, VIEWS[title])
	for title: String in ["town_in_sight", "town_remembered"]:
		if only == "" or only in title:
			await _town(title)
	print("GOCCHA_HOUSE_STILLS_OK")
	quit()


func _still(title: String, view: Array) -> void:
	RenderingServer.render_loop_enabled = false
	var world: Town = load("res://explore/tests/town_world.gd").new(Town.meadow(Vector2i(48, 48)), Vector2(CORNER) + view[2])
	world.clock.hour = view[3]
	world.build(Town.houses(view[0])[view[1]], CORNER)
	var way: Array[Vector2] = [Vector2(-5.0, -4.0), Vector2(5.0, -4.0), Vector2(14.0, -3.0), Vector2(14.0, 11.0), Vector2(-4.0, 11.0)]
	if title.begins_with("memory"):
		world.build(Town.houses("house")[2], CORNER + Vector2i(1, -11))
		for cell: Vector2i in [Vector2i(9, -3), Vector2i(11, -1), Vector2i(-5, 4), Vector2i(-6, 7)]:
			world.stand(CORNER + cell, "tree" if cell.x % 2 else "rock")
	var drive := Driver.new(self, world)
	# Past everything once, so that it is known and most of it no longer in sight.
	for at: Vector2 in way + [view[2]]:
		world.warp(Vector2(CORNER) + at)
		for i in 3:
			drive.frame(0.5)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-view[4] / Driver.DEGREES_PER_PIXEL, 0.0))
	for i: int in view[5]:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	for i in 8:
		drive.frame(0.5)
	RenderingServer.render_loop_enabled = true
	for i in 3:
		await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % title)
	print("%s: fires %s, form %s" % [title, world.standing[CORNER].fires, world.standing[CORNER].look.form])
	await drive.dispose()


func _town(title: String) -> void:
	RenderingServer.render_loop_enabled = false
	var hero := Vector2(38.0, 26.5)
	var world: Town = load("res://explore/tests/town_world.gd").new(Town.meadow(Vector2i(80, 60)), hero)
	world.clock.hour = NOON
	world.house_sight = 100.0 if title == "town_in_sight" else 1.0
	var houses := Town.houses("house")
	for kind: String in ["general_store", "tavern_inn", "town_hall", "chapel", "smithy", "storehouse"]:
		houses.append_array(Town.houses(kind).slice(0, 2) + Town.houses(kind).slice(0, 1 if kind in ["smithy", "storehouse"] else 0))
	houses = houses.slice(0, 30)
	for i in houses.size():
		world.build(houses[i], Vector2i(10 + i % 6 * 11, 3 + i / 6 * 11))
	var drive := Driver.new(self, world)
	while drive.view.houses._houses.size() < houses.size():
		drive.frame(0.5)
		OS.delay_msec(5)
	for steps: int in [0, 14]:
		for i in steps:
			drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
		for i in 4:
			drive.frame(0.5)
		RenderingServer.render_loop_enabled = true
		var counts := []
		for with: bool in [false, true]:
			drive.view.houses.visible = with
			for i in 3:
				await RenderingServer.frame_post_draw
			for pass_: int in [RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW]:
				for what: int in [RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME]:
					counts.append(RenderingServer.viewport_get_render_info(root.get_viewport_rid(), pass_, what))
		print("%s from %.1f m: %d of %d houses in the picture; draw calls and triangles seen, then for the shadow, without them %s, with them %s" % [
				title, drive.view.camera.distance, _pictured(drive), houses.size(), counts.slice(0, 4), counts.slice(4)])
	root.get_texture().get_image().save_png("/out/%s.png" % title)
	await drive.dispose()


## How many houses are in the picture, by the boxes of what is drawn of them.
static func _pictured(drive: Driver) -> int:
	var sides: Array[Plane] = drive.view.camera.get_frustum()
	var count := 0
	for house: Node3D in drive.view.houses._houses.values():
		var box: AABB = house.outside.shade.global_transform * house.outside.shade.get_aabb()
		count += int(sides.all(func(side: Plane) -> bool: return side.distance_to(box.get_support(-side.normal)) < 0.0))
	return count
