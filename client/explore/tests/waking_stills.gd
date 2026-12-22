extends SceneTree
## Stills of a fall and of the waking in many regions, and how much of the traveller shows there
## as the camera starts. Arguments after `--`:
##   seeds=<n>,<n>...   the regions, each grown from its seed; the game's own by default
##   kit                everything at the start goes into the bag first, and the result is drawn too
##   goods=few|row|many the same with only what lies nearest, with a sword and a vest worn so that
##                      the rest fills the row, or from a camp with more gear than ships
## Writes /out/waking_<seed>.png, with `kit` also result_<seed>.png and looking_<seed>.png, with
## `goods` also pointed_<seed>.png, where the pointer is on the piece that is not identified, and
## prints a line for each region: whose door it is, how far the view turned for it, the share of the
## drawn body that nothing covers, what covers the rest, and how much the ground rises within two
## tiles. Without a display only the lines.
## Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Port := preload("res://explore/world_port.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
## What the camp of `goods=many` offers besides what ships. A shop pays less for the silver spear than
## for the iron armor, which is of a lower tier.
const MORE := [
	{"gear": {"item": "spear", "material": "silver", "worn_points": 0, "labelled": true}},
	{"supply": {"item": "scroll_identify", "count": 4}}, {"supply": {"item": "whetstone", "count": 1}},
]
## Between two points of the body that are looked at [px].
const STEP := 7

var _blind := DisplayServer.get_name() == "headless"
var _kit := false
var _goods := ""
var _saves := DirAccess.create_temp("stills")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var seeds: Array = [Port.SEED]
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("seeds="):
			seeds = Array(argument.trim_prefix("seeds=").split(",")).map(func(text: String) -> int: return text.to_int())
		_goods = argument.trim_prefix("goods=") if argument.begins_with("goods=") else _goods
		_kit = _kit or argument == "kit" or _goods != ""
	if _goods == "many":
		var more := MORE.map(func(good: Dictionary) -> String: return JSON.stringify(good))
		var failure := EditedContent.put(_saves.get_current_dir().path_join("definitions"), {
			"departure/departure": ['"goods": [', '"goods": [%s,' % ",".join(more)]})
		if failure != "":
			push_error(failure)
			quit(1)
			return
	for grown: int in seeds:
		var failure := await _region(grown)
		if failure != "":
			push_error("region %d: %s" % [grown, failure])
			quit(1)
			return
	print("GOCCHA_WAKING_STILLS_OK")
	quit()


func _region(grown: int) -> String:
	var texts := Port.definitions()
	var begun: Dictionary = GocchaExplore.expedition(
			grown, GocchaExplore.DEFAULT_RADIUS_M, texts[0], texts[1], texts[2], texts[3], texts[4])
	if begun.has("error"):
		return begun.error
	begun.world.begin_at(FileAccess.get_file_as_string(Port.start_file))
	var drive := Driver.new(self, begun.world)
	var view: Node3D = drive.view
	view.get_node("JourneySave").path = _saves.get_current_dir().path_join("journey")
	# Only the scene that is played saves.
	current_scene = view
	var fight := RealFight.new(drive)
	drive.frame(0.0)
	var failure := drive.gather(7 if _goods == "few" else 0) if _kit else ""
	if _goods == "row":
		for worn: String in ["鉄製の剣", "鉄製の胸当て"]:
			await _wait(drive, 1)
			await _wait(drive, 1)
			for row: Dictionary in view.port.objects.bag.items:
				if row.name == worn:
					drive.tap(KEY_1 + view.inventory.hotbar.bound.find(row.observed_id))
		await _wait(drive, 2)
		var worn_now: Array = view.port.objects.bag.items.filter(func(row: Dictionary) -> bool: return row.equipped)
		failure = "" if worn_now.size() == 2 else "%d pieces are worn" % worn_now.size()
	if failure == "":
		drive.tap(KEY_F5)
		failure = fight.find()
	for i in 40:
		if failure != "" or fight.me().phase == "fallen":
			break
		failure = await fight.stand()
	if fight.me().phase != "fallen":
		return "still standing: " + failure
	await _wait(drive, 150)
	if _kit:
		while view.defeat.shade() < 1.0:
			await _wait(drive, 1)
		drive.frame()
		if _goods == "row" and view.defeat._goods.get_child_count() != 8 or (_goods == "many") != view.defeat._goods.has_node("Rest") and _goods != "":
			return "%d places and the rest told: %s" % [view.defeat._goods.get_child_count(), view.defeat._goods.has_node("Rest")]
		await _draw("result_%d" % grown)
		for row: Dictionary in view.port.objects.bag.items:
			var slot: Control = view.defeat._goods.get_node_or_null("Left%d" % row.observed_id)
			if _goods != "" and slot != null and not row.identified:
				await _point(drive, slot)
				await _draw("pointed_%d" % grown)
				await _point(drive, view.defeat._panel)
				break
		drive.click(MOUSE_BUTTON_LEFT, view.defeat._inspect.get_global_rect().get_center())
		await _wait(drive, 10)
		await _draw("looking_%d" % grown)
	var yaw: float = view.camera.yaw
	view.defeat.wake.emit()
	await _wait(drive, 150)
	if fight.me().phase == "fallen":
		return "nobody woke"
	await _draw("waking_%d" % grown)
	print("WAKING %d before the %s, turned by %.0f, %s" % [grown, _door(view), view.camera.yaw - yaw, _shown(view)])
	await drive.dispose()
	return ""


## Until the card has come, which takes real time.
func _point(drive: Driver, at: Control) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at.get_global_rect().get_center()
	motion.global_position = motion.position
	root.push_input(motion, true)
	await create_timer(0.3).timeout
	await _wait(drive, 2)


func _wait(drive: Driver, frames: int) -> void:
	for i in frames:
		drive.frame()
	await process_frame


func _draw(called: String) -> void:
	if _blind:
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % called)


## The role of the building behind the traveller.
func _door(view: Node3D) -> String:
	var way: float = view.port.snapshot.player.facing
	var behind := Vector2i(view.port.snapshot.player.cell) - Vector2i(Vector2(sin(way), cos(way)).round())
	for entity: Dictionary in view.port.snapshot.entities:
		if entity.cell == behind and entity.has("building_role"):
			return entity.building_role
	return "?"


## Of the points of the screen where the body is drawn, those that show it.
func _shown(view: Node3D) -> String:
	var pointer: Pointer = view.pointer
	var camera: Camera3D = view.camera
	var middle := camera.unproject_position(view.player.global_position + Vector3.UP * 0.42)
	var body := 0
	var covered := {}
	for y in range(-91, 92, STEP):
		for x in range(-63, 64, STEP):
			var at := middle + Vector2(x, y)
			var from := camera.project_position(at, camera.near)
			var along := camera.project_ray_normal(at)
			if pointer._parts(view.player).all(func(part: MeshInstance3D) -> bool: return pointer._met(part, from, along) == INF):
				continue
			body += 1
			var found := pointer.at(at)
			if found.get("kind") != Pointer.SELF:
				var what := "%s" % [found.get("known", {}).get("feature", found.get("kind"))]
				covered[what] = covered.get(what, 0) + 1
	var heights: Array = []
	for z in range(-2, 3):
		for x in range(-2, 3):
			heights.append(view.terrain.height(view.player.global_position + Vector3(x, 0, z)))
	var hidden: int = covered.values().reduce(func(a: int, b: int) -> int: return a + b, 0)
	return "shows %d of %d points, covered by %s, ground rises %.2f" % [body - hidden, body, covered, heights.max() - heights.min()]
