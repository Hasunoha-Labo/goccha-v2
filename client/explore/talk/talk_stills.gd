extends SceneTree
## Stills and a film of a talk in the game's own region, with people put there who say stand-in words
## (spoken_world.gd). After `--`, the scenes to draw; all but the film by default:
##   noon, night    in the open, at 12:00 and at 1:00
##   pair           two people beside a house call at once, and one is talked to
##   house          the traveller with a house right behind
##   cave           below ground, in a hall made by hand
##   edges          the one who calls near the left and the right edge of the screen
##   bright         a white wall behind the one who calls
##   menu           what a right click on a person offers, from afar and from beside them
##   tree, wall     the view turned until a tree, on a meadow made by hand, or a house stands before
##                  the one who is spoken to
##   resized        the window made narrow in the middle of the talk
##   small          the smallest window the game lays its windows on
##   film           up to them, the call, the talk with the view turned meanwhile, and on
## Writes /out/<scene>_call.png and /out/<scene>_talk.png, or /out/film.mp4 as film.gd does, and prints
## for each how far off the view stands. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const Below := preload("res://explore/tests/below_world.gd")
const Wood := preload("res://explore/tests/wood_world.gd")
const Film := preload("res://explore/tests/film.gd")
const Cursor := preload("res://explore/shop/shop_film.gd").Cursor
const Pointer := preload("res://explore/world_pointer.gd")
const Orders := preload("res://explore/world_orders.gd")
const Spoken := preload("res://explore/talk/spoken_world.gd")

const SCENES: Array[String] = ["noon", "night", "pair", "house", "cave", "edges", "bright", "menu", "tree", "wall", "resized", "small"]
const FPS := 24
const NAME := "（試しの人）"
const SAYS := [[{"text": "ここは試しの言葉です。\n大事な所は", "strong": false}, {"text": "この色", "strong": true}, {"text": "になります。", "strong": false}],
	[{"text": "返事を選べます。", "strong": false}]]
const REPLIES := [{"id": 1, "label": "はい", "refusal": "", "then": "end"},
	{"id": 2, "label": "荷物を見る", "refusal": "", "then": "end"}, {"id": 3, "label": "立ち去る", "refusal": "", "then": "end"}]

var drive: Driver
var world: Spoken
var _folder := DirAccess.create_temp("talk")
var _film: Film
var _cursor: Cursor


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var asked := Array(OS.get_cmdline_user_args()).filter(func(argument: String) -> bool: return argument in SCENES or argument == "film")
	for scene: String in asked if not asked.is_empty() else SCENES:
		var failure: String = await _play_film() if scene == "film" else await _still(scene)
		if drive != null:
			await drive.dispose()
			drive = null
		if failure != "":
			push_error("%s: %s" % [scene, failure])
			quit(1)
			return
	print("GOCCHA_TALK_STILLS_OK")
	quit()


func _open(scene: String) -> void:
	RenderingServer.render_loop_enabled = false
	root.size = Vector2i(700, 875) if scene == "small" else Driver.game_window()
	JourneyStart.at(_folder, 1 if scene == "night" else 12, 0)
	world = Spoken.new(Below.dug(Vector2i(32, 32), [Rect2i(12, 12, 6, 5), Rect2i(18, 14, 6, 1)], Vector2(13.2, 15.6), "abandoned_mine")) \
			if scene == "cave" else Spoken.new(_meadow() if scene == "tree" else null)
	drive = Driver.new(self, world)
	for i in 30:
		drive.frame()


func _meadow() -> Wood:
	# Where the walk would end, since nobody walks on that land.
	var meadow := Wood.grown([], Vector2(17.7, 15.7))
	meadow.truth[Vector2i(16, 14)].feature = "tree"
	return meadow


func _here() -> Vector2:
	return Vector2(drive.view.port.snapshot.player.position) / Spoken.UNIT


## To the ground at `to`, as a click there leads, while nothing is drawn.
func _walk(to: Vector2) -> void:
	drive.view.port.move_to(Vector3(to.x, 0, to.y))
	for i in 1500:
		drive.frame()
		if drive.view.port.snapshot.player.destination == null:
			break
	for i in 10:
		drive.frame()


## The nearest cell a house, or whatever else is asked for, stands in whose side `out` is open for some
## cells, or MAX.
func _house(out: Vector2i, feature := "house") -> Vector2i:
	var known: Dictionary = drive.view.port.known_land()
	var best := Vector2i.MAX
	for cell: Vector2i in known:
		if known[cell].feature != feature:
			continue
		var clear := true
		for along in range(-1, 2):
			for off in range(1, 3):
				var at := cell + out * off + Vector2i(out.y, out.x) * along
				clear = clear and known.has(at) and known[at].feature == "" and known[at].ground not in ["water", "rock"]
		if clear and (best == Vector2i.MAX or Vector2(cell).distance_to(_here()) < Vector2(best).distance_to(_here())):
			best = cell
	return best


func _still(scene: String) -> String:
	_open(scene)
	if scene == "menu":
		return await _menus()
	if scene in ["tree", "wall"]:
		return await _behind(scene, "tree" if scene == "tree" else "house")
	var at := _here() + Vector2(-0.35, -1.1)
	if scene == "cave":
		at = _here() + Vector2(1.1, -0.4)
	elif scene in ["pair", "house"]:
		var out := Vector2i(0, 1)
		var cell := _house(out)
		if cell == Vector2i.MAX:
			return "no house with room before it is known"
		var wall := Vector2(cell) + Vector2(0.5, 1.45)
		if scene == "pair":
			await _walk(wall + Vector2(0.2, 1.3))
			at = wall + Vector2(-0.1, 0.1)
			world.put(NAME, wall + Vector2(0.75, 0.15), "もう一人の声", SAYS, REPLIES)
		else:
			await _walk(wall)
			at = _here() + Vector2(0.15, 1.15)
	if scene == "bright":
		_white(at + Vector2(0.7, -0.7))
	var first := world.people.size()
	world.put(NAME, at, "そこの人……", SAYS, REPLIES)
	var id: int = Spoken.FIRST + first
	var camera: Camera3D = drive.view.camera
	var sides: Array = [["left", 4.3], ["right", -3.8]] if scene == "edges" else [["", 0.0]]
	for side: Array in sides:
		if side[1] != 0.0:
			camera.attached = false
			camera.look = drive.view.player.position + camera.global_basis.x * side[1]
			if side[0] == "right":
				world.people[id].at = _here() + drive.view.camera.ground_direction(Vector2.RIGHT) * 1.1
		for i in 15:
			drive.frame()
		await _keep("%s_%scall" % [scene, side[0] + "_" if side[0] != "" else ""])
	if scene == "edges":
		return ""
	drive.view.orders.give(Orders.TALK, {"kind": Pointer.PERSON, "id": id})
	if not drive.view.talk.active():
		return "no talk began %.2f apart" % _here().distance_to(at)
	for i in 25:
		drive.frame()
	drive.view.talk.talk.go_on()
	await _keep(scene + "_words")
	drive.view.talk.talk.go_on()
	drive.view.talk.talk.go_on()
	for i in 20:
		drive.frame()
	await _keep(scene + "_talk")
	if scene == "resized":
		root.size = Vector2i(700, 875)
		for i in 40:
			drive.frame()
		await _keep("resized_narrow")
	print("%s: %.2f apart, seen from %.2f at a tilt of %.0f, the eye %.2f above the ground" % [scene, _here().distance_to(at),
			camera.distance, camera.pitch, camera.position.y - drive.view.terrain.height(camera.position)])
	return ""


func _menus() -> String:
	var way: Vector2 = drive.view.camera.ground_direction(Vector2(0.7, -0.7))
	for apart: float in [4.0, 1.2]:
		var id := world.put(NAME, _here() + way * apart, "", SAYS, REPLIES)
		for i in 15:
			drive.frame()
		drive.click(MOUSE_BUTTON_RIGHT, _pixel(id))
		drive.frame()
		await _keep("menu_%s" % ("far" if apart > 2.0 else "near"))
		drive.view.menu.close()
	return ""


func _behind(scene: String, feature: String) -> String:
	var cell := _house(Vector2i.DOWN, feature)
	if cell == Vector2i.MAX:
		return "no %s with room before it is known" % feature
	var before := Vector2(cell) + Vector2(0.5, 1.5)
	await _walk(before + Vector2(1.2, 0.2))
	world.put(NAME, before, "", SAYS, REPLIES)
	drive.frame()
	drive.view.orders.give(Orders.TALK, {"kind": Pointer.PERSON, "id": Spoken.FIRST})
	if not drive.view.talk.active():
		return "no talk began %.2f apart" % _here().distance_to(before)
	for i in 40:
		drive.frame()
	drive.face(Vector2.DOWN)
	for i in 60:
		drive.frame()
	await _keep(scene + "_before")
	return ""


func _white(at: Vector2) -> void:
	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(4.0, 2.2, 0.2)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color.WHITE
	box.material = paint
	wall.mesh = box
	wall.position = Vector3(at.x, drive.view.terrain.height(Vector3(at.x, 0, at.y)) + 1.0, at.y)
	wall.rotation.y = deg_to_rad(drive.view.camera.yaw)
	drive.view.add_child(wall)


func _keep(title: String) -> void:
	RenderingServer.render_loop_enabled = true
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s.png" % title)
	RenderingServer.render_loop_enabled = false


func _play_film() -> String:
	_open("noon")
	_film = Film.new(FPS)
	var from := _here()
	var way: Vector2 = drive.view.camera.ground_direction(Vector2(0.7, -0.7))
	var id := world.put(NAME, from + way * 4.6, "", SAYS, REPLIES)
	var layer := CanvasLayer.new()
	layer.layer = 9
	_cursor = Cursor.new()
	_cursor.position = Vector2(560, 620)
	layer.add_child(_cursor)
	drive.view.add_child(layer)
	RenderingServer.render_loop_enabled = true
	await _roll(0.6)
	world.people[id].call = "そこの人……"
	await _roll(1.2)
	await _click(_pixel(id))
	for i in FPS * 6:
		if drive.view.talk.active():
			break
		await _roll(0.0)
	if not drive.view.talk.active():
		return _film.finish("the walk ended in no talk")
	await _roll(3.4)
	await _click(Vector2(700, 690))
	await _roll(1.0)
	# The hand swings the view meanwhile, and it stays there.
	for i in FPS:
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-5.0 * sin(i / float(FPS) * PI), 0.5))
		await _roll(0.0)
	await _roll(0.6)
	var replies: Array = drive.view.talk.band.plan().replies
	await _click(replies[1].get_center())
	await _roll(1.4)
	return _film.finish()


func _pixel(id: int) -> Vector2:
	var body: Node3D = drive.view.objects.shown(id)
	return drive.view.camera.unproject_position(body.position + Vector3.UP * 0.5)


## The pointer goes there in half a second and presses.
func _click(at: Vector2) -> void:
	var from := _cursor.position
	for i in FPS / 2:
		_cursor.position = from.lerp(at, smoothstep(0.0, 1.0, (i + 1.0) / (FPS / 2)))
		var motion := InputEventMouseMotion.new()
		motion.position = _cursor.position
		root.push_input(motion, true)
		await _roll(0.0)
	drive.click(MOUSE_BUTTON_LEFT, at)
	_cursor.down = true
	_cursor.queue_redraw()
	await _roll(0.12)
	_cursor.down = false
	_cursor.queue_redraw()


func _roll(seconds: float) -> void:
	for i in maxi(roundi(seconds * FPS), 1):
		drive.frame(1.0 / FPS)
		await process_frame
		await RenderingServer.frame_post_draw
		_film.add(root.get_texture().get_image())
