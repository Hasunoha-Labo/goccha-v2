extends SceneTree
## Stills of a hand cart beside the traveller at the start of the game's own region, by day and from
## the ordinary camera: left standing, remembered, and drawn. No region has one yet (#115), so its row is
## laid over what is seen. Writes /out/left.png, /out/remembered.png and /out/pulled.png.
## Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Port := preload("res://explore/world_port.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const HEADING := 0.3


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var texts := Port.definitions()
	var begun: Dictionary = GocchaExplore.expedition(
			Port.SEED, GocchaExplore.DEFAULT_RADIUS_M, texts[0], texts[1], texts[2], texts[3], texts[4])
	if begun.has("error"):
		push_error(begun.error)
		quit(1)
		return
	begun.world.begin_at(FileAccess.get_file_as_string(Port.start_file))
	var drive := Driver.new(self, begun.world)
	var view: Node3D = drive.view
	drive.frame(0.0)
	for i in 60:
		drive.frame()
		await process_frame
	var stands: Vector2i = view.port.snapshot.player.position
	var right: Vector3 = view.camera.global_basis.x
	var beside := Vector2(right.x, right.z).normalized() * 1.5
	for still: Array in [["left", false, true, beside], ["remembered", false, false, beside],
			["pulled", true, true, Vector2(sin(HEADING), cos(HEADING)) * -0.625]]:
		view.port.objects["carts"] = [{"observed_id": 9001, "position": stands + Vector2i(still[3] * UNIT), "heading": HEADING,
				"pulled": still[1], "visible": still[2], "last_seen_tick": 0}]
		view.carts.refresh(view.port, view.terrain, 10.0)
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/%s.png" % still[0])
	print("GOCCHA_CART_STILLS_OK")
	await drive.dispose()
	quit()
