extends SceneTree
## Offscreen pictures and films of the creatures that are not enemies, on the game's own ground, in
## its light and through its camera, with the protagonist for scale. Nothing here is part of the game.
##
##   just wildlife-film build/wildlife/<name> [<kind>]... [--take=sheet|views|eyes|steps|film|walk|landing|stand|rhythm|herd|all|many|trail|blow|onward|acts]
##       [--view=play|near|slope] [--stage=adult|young] [--count=<n>] [--version=today|way] [--without=<motion>] [--split]
##
## sheet  sheet_<kind>.png: every body and coat as the game opens on it, enlarged, and close beside the hero
## views  views_<kind>.png: every body in its first coat, enlarged from the play camera, close beside the
##        hero, from its side and from the front
## eyes   eyes.png: the heads of every body and coat as large as the game shows them, enlarged eight
##        times without smoothing: from the side, and coming towards the camera
## steps  on a board marked every 10 cm: steps_<body>.png, every frame of one cycle from the side;
##        passage_<body>.png, ten pictures a second of rest, move, a turn and rest; and of what flies
##        takeoff_<body>.png and landing_<body>.png, every frame
## film   <kind>/frame_*.png, numbered on: each body rests, moves, stops and turns, first as the
##        game opens on it, then close. The passage from one motion to the other is Godot's plain
##        crossfade, a stand-in: what the game shows creatures with has its own. A run is stopped after
##        300 seconds, which one body in one --view fits in; tools/offscreen/frames_to_video.sh joins
##        the frames of a folder into a film.
## walk   the same without the flight
## landing  nothing but how what flies comes down; with --without=settle as those do that have no such motion
## stand  <kind>/frame_*.png: <count> of each body about the hero as the game opens on them, each in the order turns.gd
##        gives it; then one close by, standing for twelve seconds
## rhythm <kind>/frame_*.png: flying, standing, or walking and stopping, by the trials in turns.gd and rhythm.gd where
##        its list has what they need, first as the game opens on it
## herd   herd/frame_*.png: the same for all the named kinds at once, side by side and without the flight.
##        For what stays about; what flies far is seen better alone.
## all    all.png and all_near.png: the named kinds together by a house and trees
## many   many.png and cost.tsv: what <count> of each body add to a frame
## trail  <kind>_today/ and <kind>_way/frame_*.png: a line of parts on a winding way, as it is and as the
##        trial in trail.gd has it; over a hill as steep as any way in the game with --view=slope
## blow   <kind>/frame_*.png: what strikes, and how long it may take until then; more at the head of blow_film.gd
## onward <kind>/frame_*.png: what runs, eats and looks about, by the trial in onward.gd, on the course written for it in onward_film.gd
## acts   the same for what it does besides: eats and lifts its head, or stalks and bites as it runs
##
## With --split onward, acts and blow put every view into a folder of its own, <kind>_near/ and <kind>_play/.
##
## What swims is shown in a tank of clear water, which the game does not have: its water is painted on
## the ground, and hides what is under it.

const Driver := preload("res://explore/tests/driver.gd")
const Daylight := preload("res://explore/daylight.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Wildlife := preload("res://wildlife/wildlife.gd")
const Turns := preload("res://wildlife/turns.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const OUT := "/out"
const FPS := 30
const FADE := 0.25
const TILE := 400
const PLAY := 15.5
## How long a body takes to turn as fast as it may, and to climb [s].
const EASE := 0.3
const STEP_TILE := 270
## How long a row of the picture of all is [m].
const ROW := 5.6
const DEPTH := 0.45
const TITLES := {"rest": "休む", "move": "進む", "fly": "飛ぶ", "alight": "降り立つ", "settle": "足を付く"}
## How long what flies takes to come to a stand [s], and how far it comes down for every metre it goes on.
const BRAKE := 0.8
const SLOPE := 0.3

var _views := ["play", "near"]
var _split := false
var _stage := ""
var _without := ""
var _versions := ["today", "way"]


## A body somewhere, with what it plays now and what it is leaving.
class Actor:
	extends RefCounted
	var row: Dictionary
	var node: Node3D
	var player: AnimationPlayer
	var clip := ""
	var speed := 0.0
	var from := 0.0
	var faded := FADE
	var heading := 0.0
	var at := Vector3.ZERO
	var lift := 0.0
	var turning := 0.0
	var climb := 0.0
	## How high it was as it began to brake, and how long ago.
	var high := 0.0
	var braked := 0.0

	func _init(id: String, one: Dictionary, coat := "") -> void:
		row = one
		node = Wildlife.body(id, one.stage, coat)
		player = node.find_children("*", "AnimationPlayer", true, false)[0]
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		for name: String in row.motions:
			player.get_animation(name).loop_mode = Animation.LOOP_NONE if row.motions[name].get("once", false) else Animation.LOOP_LINEAR
		play("rest", 0.0)

	func play(name: String, fade := FADE) -> void:
		# What sets its feet down goes on braking, and ends as it rests.
		if name != "settle":
			from = pace()
			high = lift
			braked = 0.0
		if clip == "settle" and name == "rest":
			fade = 0.0
		clip = name
		faded = 0.0 if fade > 0.0 else FADE
		player.play(name, fade)

	## It goes as fast as its motion says as soon as that is all that is seen of it; what comes to hover slows down for longer.
	func pace() -> float:
		if clip == "":
			return 0.0
		return lerpf(from, float(row.motions[clip].speed_mps), minf(braked / BRAKE if clip in ["alight", "settle"] else faded / FADE, 1.0))

	## Turns to one side (-1 or 1) as fast as the list lets it, or not at all, and climbs by metres a second. What
	## comes down in ``alight`` loses its height as it loses its speed: it is on the ground as it comes to a stand.
	func advance(delta: float, side := 0.0, up := 0.0) -> void:
		var most := deg_to_rad(float(row.turn_dps[clip])) if side != 0.0 else 0.0
		turning = move_toward(turning, side * most, maxf(most, absf(turning)) * delta / EASE)
		climb = move_toward(climb, up, delta / EASE)
		lift = maxf(0.0, lift + climb * delta)
		heading += turning * delta
		at += Vector3(sin(heading), 0.0, cos(heading)) * pace() * delta
		faded += delta
		braked += delta
		if clip in ["alight", "settle"] and up < 0.0:
			lift = high * pow(1.0 - minf(braked / BRAKE, 1.0), 2.0)
		player.advance(delta)


var drive: Driver
var view: Node3D
var _title: Label
var _take := "sheet"
var _count := 12
var _ticks := []
var _wanted: Array[String] = []
var _failure := ""
var _tank: MeshInstance3D
## Where the ground is most level, with room all round.
var _spot := Vector3.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for word in OS.get_cmdline_user_args():
		match word.get_slice("=", 0):
			"--take":
				_take = word.get_slice("=", 1)
			"--view":
				_views = [word.get_slice("=", 1)]
			"--split":
				_split = true
			"--stage":
				_stage = word.get_slice("=", 1)
			"--without":
				_without = word.get_slice("=", 1)
			"--version":
				_versions = [word.get_slice("=", 1)]
			"--ticks":
				_ticks = Array(word.get_slice("=", 1).split(",")).map(func(one: String) -> int: return int(one))
			"--count":
				_count = int(word.get_slice("=", 1))
			"--capture":
				pass
			_:
				if Wildlife.kind(word).is_empty():
					_failure = "no creature called %s; there are %s" % [word, Wildlife.ids()]
				_wanted.append(word)
	if _wanted.is_empty():
		_wanted.assign(Wildlife.ids())
	if _failure == "":
		# The way to the first picture is not drawn.
		RenderingServer.render_loop_enabled = false
		_open()
		RenderingServer.render_loop_enabled = true
		match _take:
			"sheet":
				for id in _wanted:
					await _sheet(id)
			"views":
				for id in _wanted:
					await _views_of(id)
			"eyes":
				await _eyes()
			"steps":
				for id in _wanted:
					for row: Dictionary in Wildlife.kind(id).bodies:
						if _stage == "" or row.stage == _stage:
							await _steps(id, row)
			"film", "walk", "landing":
				for id in _wanted:
					await _film(id)
			"stand":
				for id in _wanted:
					await _stand(id)
			"herd":
				await _herd()
			"all":
				await _together()
			"many":
				await _many()
			"rhythm":
				await preload("res://wildlife/tests/rhythm_film.gd").new().film(self, _wanted, _views)
			"blow":
				await preload("res://wildlife/tests/blow_film.gd").new().film(self, _wanted, _views, _ticks)
			"onward":
				await preload("res://wildlife/tests/onward_film.gd").new().film(self, _wanted, _views)
			"acts":
				await preload("res://wildlife/tests/onward_film.gd").new().film_acts(self, _wanted, _views)
			"trail":
				await preload("res://wildlife/tests/trail_film.gd").new().film(self, _wanted, _views, _versions)
			_:
				_failure = "no take %s" % _take
		await drive.dispose()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	print("GOCCHA_WILDLIFE_FILM_OK")
	quit()


## The game as it starts, cleared of all but the ground, what grows on it and the hero.
func _open() -> void:
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	for part: Node in [view.get_node("Hud"), view.objects, view.combat]:
		part.visible = false
	view.daylight._apply(Daylight.look(Daylight.UNTIMED, false))
	view.camera.attached = false
	view.camera.near = 0.05
	var layer := CanvasLayer.new()
	view.add_child(layer)
	_title = Label.new()
	_title.add_theme_font_override("font", FONT)
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_outline_color", Color.BLACK)
	_title.add_theme_constant_override("outline_size", 8)
	_title.position = Vector2(24, 18)
	layer.add_child(_title)
	_spot = _level()
	view.player.position = _on(_spot)
	_tank = MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(4.4, DEPTH, 2.6)
	_tank.mesh = box
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.35, 0.62, 0.68, 0.22)
	paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	paint.roughness = 1.0
	_tank.material_override = paint
	_tank.visible = false
	view.add_child(_tank)


func _on(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


## The most level place near the start with nothing standing about it, nor between it and the camera.
func _level() -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-24, 25, 2):
		for dx in range(-24, 25, 2):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for z in range(-3, 4):
				for x in range(-3, 4):
					var height: float = view.terrain.height(middle + Vector3(x, 0, z) * 0.6)
					low = minf(low, height if is_finite(height) else 1000.0)
					high = maxf(high, height if is_finite(height) else 2000.0)
			var crowd := 0
			for z in range(-4, 9):
				for x in range(-8, 5):
					var cell := Vector2i(floori(middle.x) + x, floori(middle.z) + z)
					crowd += int(not view.terrain.standing_in(cell).is_empty() or not view.land.standing_in(cell).is_empty())
			var off := high - low + 0.3 * crowd + 0.002 * Vector2(dx, dz).length()
			if off < least:
				least = off
				best = middle
	print("ground: %s, %.3f from level and free" % [best, least])
	return best


func _across() -> Vector3:
	return Vector3(view.camera.global_basis.x.x, 0.0, view.camera.global_basis.x.z).normalized()


func _look(at: Vector3, distance: float, yaw := -45.0, pitch := 39.0, height := 0.35) -> void:
	view.camera.look = at + Vector3.UP * (height - 0.35)
	view.camera.distance = distance
	view.camera.yaw = yaw
	view.camera.pitch = pitch
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(at, view.player.position)


func _add(id: String, row: Dictionary, coat := "") -> Actor:
	var actor := Actor.new(id, row, coat)
	view.add_child(actor.node)
	actor.advance(0.0)
	return actor


func _on_water(id: String) -> bool:
	return Wildlife.catalog().ways[Wildlife.kind(id).way].on == "water"


## Stands it on the ground, or in the tank with its y = 0 at the water's surface.
func _place(id: String, actor: Actor) -> void:
	var ground := _on(actor.at)
	if _on_water(id):
		ground.y = _tank.position.y + DEPTH / 2.0
	actor.node.position = ground + Vector3.UP * actor.lift
	actor.node.rotation.y = actor.heading


func _fill_tank(at: Vector3) -> void:
	_tank.visible = true
	_tank.position = _on(at) + Vector3.UP * (DEPTH / 2.0 + 0.02)


func _picture() -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _save(image: Image, name: String) -> void:
	if image.save_png("%s/%s" % [OUT, name]) != OK:
		_failure = "could not write %s" % name


# --- pictures


## A row for each body and coat: as the game opens on it, that enlarged, close beside the hero, and
## from two sides while it moves.
func _sheet(id: String) -> void:
	var rows := []
	for row: Dictionary in Wildlife.kind(id).bodies:
		for coat: String in row.coats:
			rows.append([row, coat])
	var sheet := Image.create(5 * TILE, rows.size() * TILE, false, Image.FORMAT_RGB8)
	_title.text = ""
	if _on_water(id):
		_fill_tank(_spot)
	for i in rows.size():
		var actor := _add(id, rows[i][0], rows[i][1])
		var size: Array = actor.row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var middle: float = (float(actor.row.low_m[1]) + float(actor.row.high_m[1])) / 2.0
		actor.at = _spot
		actor.heading = PI / 2.0 - deg_to_rad(20.0)
		_place(id, actor)
		_look(_spot, PLAY)
		view.player.visible = true
		view.player.position = _on(_spot - _across() * (0.5 + length / 2.0))
		var play := await _picture()
		_blit(sheet, play, Vector2i(0, i), 1.0)
		_blit(sheet, play, Vector2i(1, i), 3.0)
		_look(_spot - _across() * 0.2, maxf(3.0, 5.2 * length))
		_blit(sheet, await _picture(), Vector2i(2, i), 2.05)
		view.player.visible = false
		actor.play("move", 0.0)
		for part in 2:
			actor.advance(float(actor.row.motions.move.seconds) * (0.08 + 0.3 * part))
			actor.at = _spot
			_place(id, actor)
			_look(actor.node.position, 3.6 * length, -45.0 + 65.0 * part, 14.0 + 22.0 * part, middle)
			_blit(sheet, await _picture(), Vector2i(3 + part, i), 2.05)
		actor.node.free()
	_tank.visible = false
	_save(sheet, "sheet_%s.png" % id)


## The middle of a picture into a tile, enlarged without smoothing when `zoom` is over the tile's own scale.
func _blit(sheet: Image, picture: Image, tile: Vector2i, zoom: float) -> void:
	var side := roundi(TILE / zoom) if zoom != 2.05 else picture.get_height()
	var part := picture.get_region(Rect2i((picture.get_size() - Vector2i(side, side)) / 2, Vector2i(side, side)))
	part.convert(Image.FORMAT_RGB8)
	part.resize(TILE, TILE, Image.INTERPOLATE_NEAREST if zoom > 2.5 else Image.INTERPOLATE_LANCZOS)
	sheet.blit_rect(part, Rect2i(0, 0, TILE, TILE), tile * TILE)


## A row for each body in its first coat: the play camera enlarged, close beside the hero, side, front.
func _views_of(id: String) -> void:
	var bodies: Array = Wildlife.kind(id).bodies
	var sheet := Image.create(4 * TILE, bodies.size() * TILE, false, Image.FORMAT_RGB8)
	_title.text = ""
	for i in bodies.size():
		var actor := _add(id, bodies[i])
		var size: Array = actor.row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var middle: float = (float(actor.row.low_m[1]) + float(actor.row.high_m[1])) / 2.0
		_look(_spot, PLAY)
		view.player.visible = true
		view.player.position = _on(_spot - _across() * (0.5 + length / 2.0))
		actor.at = _spot
		actor.heading = PI / 2.0 - deg_to_rad(20.0)
		_place(id, actor)
		_blit(sheet, await _picture(), Vector2i(0, i), 3.0)
		_look(_spot - _across() * 0.2, maxf(3.0, 5.2 * length))
		_blit(sheet, await _picture(), Vector2i(1, i), 2.05)
		view.player.visible = false
		var right := atan2(_across().x, _across().z)
		for part in 2:
			actor.heading = right - PI / 2.0 * part
			_place(id, actor)
			_look(actor.node.position, 3.4 * length, -45.0, 12.0, middle)
			_blit(sheet, await _picture(), Vector2i(2 + part, i), 2.05)
		actor.node.free()
	_save(sheet, "views_%s.png" % id)


## Two tiles for each body and coat, five bodies a row: the head from the side and from before it.
func _eyes() -> void:
	const SIDE := 24
	const TIMES := 8
	const WIDE := 10
	view.player.visible = false
	_title.text = ""
	var tiles: Array[Image] = []
	for id in _wanted:
		_tank.visible = false
		if _on_water(id):
			_fill_tank(_spot)
		for row: Dictionary in Wildlife.kind(id).bodies:
			for coat: String in row.coats:
				var actor := _add(id, row, coat)
				var eye := _eye(actor.node)
				if eye == Vector3.INF:
					actor.node.free()
					continue
				for heading: float in [PI / 2.0 - deg_to_rad(20.0), PI / 4.0 - deg_to_rad(75.0)]:
					actor.at = _spot
					actor.heading = heading
					_place(id, actor)
					_look(_spot, PLAY)
					var at: Vector2 = view.camera.unproject_position(actor.node.to_global(Vector3(0, eye.y, eye.z)))
					var picture := (await _picture()).get_region(Rect2i(Vector2i(at) - Vector2i(SIDE, SIDE) / 2, Vector2i(SIDE, SIDE)))
					picture.convert(Image.FORMAT_RGB8)
					picture.resize(SIDE * TIMES, SIDE * TIMES, Image.INTERPOLATE_NEAREST)
					tiles.append(picture)
				print("eyes: %d %s %s %s" % [tiles.size() / 2, id, row.stage, coat])
				actor.node.free()
	var cell := SIDE * TIMES + 4
	var sheet := Image.create(WIDE * cell, ceili(tiles.size() / float(WIDE)) * cell, false, Image.FORMAT_RGB8)
	for i in tiles.size():
		sheet.blit_rect(tiles[i], Rect2i(0, 0, cell - 4, cell - 4), Vector2i(i % WIDE, i / WIDE) * cell)
	_save(sheet, "eyes.png")


## The middle of the eyes of a body at rest.
static func _eye(node: Node3D) -> Vector3:
	var mesh: Mesh = (node.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
	for surface in mesh.get_surface_count():
		if mesh.surface_get_material(surface).resource_name == "vox_eye":
			var box := AABB()
			var points: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			box.position = points[0]
			for point in points:
				box = box.expand(point)
			return box.get_center()
	return Vector3.INF


## Pictures of one body in a row, from a camera that stands still, on a board with a line every 10 cm.
func _steps(id: String, row: Dictionary) -> void:
	var called: String = row.file.get_file().get_basename()
	view.player.visible = false
	_title.add_theme_font_size_override("font_size", 44)
	_look(_spot, PLAY)
	var board := _board(_across())
	view.add_child(board)
	var cycle := float(row.motions.move.seconds) / float(row.motions.move.cycles)
	await _strip("steps_%s.png" % called, id, row, [["move", cycle + 1.0 / FPS, 0.0, 0.0]], 1, board.position, 12.0)
	var turn := clampf(60.0 / float(row.turn_dps.move), 1.6, 2.6)
	await _strip("passage_%s.png" % called, id, row, [["rest", 0.6, 0.0, 0.0], ["move", 1.2, 0.0, 0.0], ["move", turn, -1.0, 0.0], ["rest", 0.9, 0.0, 0.0]], 3, board.position, 32.0)
	if row.motions.has("fly"):
		await _strip("takeoff_%s.png" % called, id, row, [["rest", 0.2, 0.0, 0.0], ["alight", 0.4, 0.0, 0.9], ["fly", 0.6, 0.0, 0.5]], 1, board.position, 14.0)
		await _strip("landing_%s.png" % called, id, row, _landing(row) + [["rest", 0.6, 0.0, 0.0]], 1, board.position, 14.0, _brakes(row) + 0.15 + 0.5 * EASE * pow(SLOPE * float(row.motions.fly.speed_mps), 2.0))
	board.free()


## Goes through the parts twice: once to see where they lead, so that all of it is in the picture, and
## once to take every so manieth frame. What flies goes too far for that: the camera goes along with it,
## and the board half a metre at a time, so that its lines are still where they would be.
func _strip(name: String, id: String, row: Dictionary, parts: Array, every: int, board: Vector3, pitch: float, lift := 0.0) -> void:
	var size: Array = row.size_m
	var length := maxf(size[0], maxf(size[1], size[2]))
	var trod := AABB()
	var along := parts.any(func(part: Array) -> bool: return part[0] == "fly")
	var pictures: Array[Image] = []
	for shown: bool in [false, true]:
		var actor := _add(id, row)
		actor.heading = atan2(_across().x, _across().z)
		actor.play(parts[0][0], 0.0)
		actor.advance(0.0)
		actor.lift = lift
		if shown:
			if along:
				trod.size *= Vector3(0, 1, 0)
			else:
				actor.at = -trod.get_center() * Vector3(1, 0, 1)
		var frame := 0
		for part: Array in parts:
			if actor.clip != part[0]:
				actor.play(part[0])
			for i in _long(part, actor):
				if frame > 0:
					actor.advance(1.0 / FPS, part[2], part[3])
				if not shown:
					trod = trod.expand(actor.at + Vector3.UP * actor.lift)
				elif frame % every == 0:
					var at := actor.at
					if along:
						at -= _across() * roundf(at.dot(_across()) / 0.5) * 0.5
					actor.node.position = board + at + Vector3.UP * actor.lift
					_look(board + (at if along else Vector3.ZERO), 3.0 * length + 1.6 * trod.size.length(), -45.0, pitch,
						trod.size.y / 2.0 + (float(row.low_m[1]) + float(row.high_m[1])) / 2.0)
					actor.node.rotation.y = actor.heading
					_title.position = Vector2((root.size.x - root.size.y) / 2.0 + 16, 10)
					_title.text = "%.2f %s%s" % [float(frame) / FPS, TITLES[actor.clip], "・曲がる" if part[2] != 0.0 else ""]
					var picture := await _picture()
					var side := picture.get_height()
					picture = picture.get_region(Rect2i((picture.get_width() - side) / 2, 0, side, side))
					picture.convert(Image.FORMAT_RGB8)
					picture.resize(STEP_TILE, STEP_TILE, Image.INTERPOLATE_LANCZOS)
					pictures.append(picture)
				frame += 1
		actor.node.free()
	var wide := 6 if pictures.size() <= 30 else 8
	var cell := STEP_TILE + 4
	var sheet := Image.create(wide * cell, ceili(pictures.size() / float(wide)) * cell, false, Image.FORMAT_RGB8)
	for i in pictures.size():
		sheet.blit_rect(pictures[i], Rect2i(0, 0, STEP_TILE, STEP_TILE), Vector2i(i % wide, i / wide) * cell)
	_save(sheet, name)


## How many frames a part lasts: one that lets it down and says no time, until it is to brake.
static func _long(part: Array, actor: Actor) -> int:
	if part[1] > 0.0:
		return roundi(float(part[1]) * FPS)
	# While it gets under way it comes down half as far.
	return maxi(ceili(((actor.lift - _brakes(actor.row)) / -float(part[3]) - 0.5 * float(part[3]) * EASE) * FPS), 1)


## How high what flies begins to brake [m], so that it goes on along its slope to the ground.
static func _brakes(row: Dictionary) -> float:
	return SLOPE * float(row.motions.fly.speed_mps) * BRAKE / 2.0


## Down along its slope at the speed it flies, then braking to a stand on the ground.
static func _landing(row: Dictionary) -> Array:
	var down := [["fly", 0.0, 0.0, -SLOPE * float(row.motions.fly.speed_mps)]]
	if not row.motions.has("settle"):
		return down + [["alight", BRAKE, 0.0, -1.0]]
	# Its feet reach the ground as it comes to a stand there.
	var settle: Dictionary = row.motions.settle
	var before := float(settle.contacts[0].start) * float(settle.seconds)
	return down + [["alight", BRAKE - before, 0.0, -1.0], ["settle", float(settle.seconds), 0.0, -1.0]]


## A level board above the grass, a line every 10 cm both ways and a red one every half metre across the way.
func _board(right: Vector3) -> Node3D:
	var out := Node3D.new()
	var high := -INF
	for z in range(-8, 9):
		for x in range(-8, 9):
			high = maxf(high, view.terrain.height(_spot + Vector3(x, 0, z) * 0.3))
	var add := func(size: Vector3, at: Vector3, colour: Color) -> void:
		var mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		mesh.mesh = box
		var paint := StandardMaterial3D.new()
		paint.albedo_color = colour
		paint.roughness = 1.0
		mesh.material_override = paint
		mesh.position = at
		out.add_child(mesh)
	add.call(Vector3(4.4, 0.4, 3.0), Vector3(0, -0.2, 0), Color("8f8b80"))
	for i in range(-21, 22):
		add.call(Vector3(0.008, 0.002, 3.0), Vector3(0.1 * i, 0, 0), Color("a03c2c") if i % 5 == 0 else Color("4c4a45"))
	for i in range(-14, 15):
		add.call(Vector3(4.4, 0.002, 0.004), Vector3(0, 0, 0.1 * i), Color("6d6a62"))
	out.position = Vector3(_spot.x, high + 0.3, _spot.z)
	out.rotation.y = atan2(-right.z, right.x)
	return out


func _together() -> void:
	_title.text = ""
	_look(_spot, PLAY)
	var right := _across()
	var back := Vector3(right.z, 0, -right.x)
	# The game's own house and pines, behind.
	var cell := (_spot + back * 3.6 - right * 1.4).floor()
	for i in 3:
		var bay := MeshInstance3D.new()
		bay.mesh = Kit.feature_mesh({"feature": "house", "corners": Vector4i.ZERO}, [1, 2, 3][i])
		bay.position = _on(cell + Vector3(i, 0, 0))
		view.add_child(bay)
	for i in 3:
		var pine := MeshInstance3D.new()
		pine.mesh = Kit.Vegetation.pine(i)
		pine.position = _on(_spot + back * (2.6 - 0.8 * i) + right * (2.6 + 0.9 * i))
		view.add_child(pine)
	# In rows, each as long as the near picture is wide, the hero in the first; what swims is last.
	var line := [["", {"size_m": [0.5, 0.84, 0.5]}]]
	var last := []
	for id in _wanted:
		for row: Dictionary in Wildlife.kind(id).bodies:
			(last if _on_water(id) else line).append([id, row])
	line.append_array(last)
	var rows := [[]]
	var wide := 0.0
	for one: Array in line:
		var room := (1.5 if one[0] != "" and _on_water(one[0]) else maxf(one[1].size_m[0], one[1].size_m[2])) + 0.3
		if wide + room > ROW:
			rows.append([])
			wide = 0.0
		rows[-1].append([one[0], one[1], wide + room / 2.0])
		wide += room
	for k in rows.size():
		var place: Array = rows[k]
		var half: float = (place[0][2] + place[-1][2]) / 2.0
		for one: Array in place:
			var at: Vector3 = _spot + right * (float(one[2]) - half) - back * (1.3 * (k - (rows.size() - 1) / 2.0))
			if one[0] == "":
				view.player.position = _on(at)
				continue
			var actor := _add(one[0], one[1])
			actor.at = at
			actor.heading = atan2(right.x, right.z) - 0.5
			if _on_water(one[0]):
				# Room for the tank, which is wide.
				at -= back * 0.6
				_fill_tank(at)
				_tank.scale = Vector3(0.36, 1.0, 0.44)
			actor.advance(0.37 * float(one[2]))
			actor.at = at
			_place(one[0], actor)
	_look(_spot, PLAY)
	_save(await _picture(), "all.png")
	_look(_spot, maxf(8.0, 3.2 * rows.size()))
	_save(await _picture(), "all_near.png")


# --- films


func _film(id: String) -> void:
	var folder := "%s/%s" % [OUT, id]
	DirAccess.make_dir_recursive_absolute(folder)
	var frame := 0
	if _on_water(id):
		_fill_tank(_spot)
	for row: Dictionary in Wildlife.kind(id).bodies:
		# The young of a bird that lands may only walk.
		if _stage != "" and row.stage != _stage or _take == "landing" and not row.motions.has("fly"):
			continue
		row.motions.erase(_without)
		var size: Array = row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		for shot: String in _views:
			var near := shot == "near"
			# Close by, the tint and the walls of the tank would hide how it swims.
			_tank.visible = _on_water(id) and not near
			var actor := _add(id, row)
			_look(_spot, PLAY)
			# Across the picture and a little towards the camera, so the legs are seen from the side.
			actor.heading = atan2(_across().x, _across().z) - deg_to_rad(12.0)
			var way := Vector3(sin(actor.heading), 0.0, cos(actor.heading))
			actor.at = _spot - way * minf(1.1, float(row.motions.move.speed_mps) * 1.4)
			if _take == "landing":
				actor.lift = _brakes(row) + 0.3 * SLOPE * float(row.motions.fly.speed_mps)
				actor.at = _spot - way * (actor.lift + _brakes(row)) / SLOPE
				actor.play("fly", 0.0)
			view.player.position = _on(_spot + Vector3(way.z, 0, -way.x) * (0.55 + length / 2.0) - way * 0.2)
			view.player.visible = true
			var eye := actor.at
			var middle_of_way := _middle(id, row, actor)
			for part: Array in _script(id, row):
				if actor.clip != part[0]:
					actor.play(part[0])
				for i in _long(part, actor):
					actor.advance(1.0 / FPS, part[2], part[3])
					_place(id, actor)
					# Softly after it, but never so far behind that what is quick leaves the picture.
					eye = actor.at + (eye.lerp(actor.at, 0.12) - actor.at).limit_length(length * 0.3)
					var middle: float = actor.lift + (float(row.low_m[1]) + float(row.high_m[1])) / 2.0
					_look(eye if near else middle_of_way, maxf(1.1, 4.6 * length) if near else PLAY, -45.0, 24.0 if near else 39.0, middle if near else 0.35)
					_title.text = "%s%s　%s%s" % [Wildlife.kind(id).name_ja, "（子）" if row.stage == "young" else "",
						TITLES[actor.clip] + ("・曲がる" if part[2] != 0.0 else ""), "　試験用の透ける水" if _tank.visible else "　水は省いて写す" if _on_water(id) else ""]
					frame += 1
					view.terrain.run_wind(1.0 / FPS)
					await RenderingServer.frame_post_draw
					_save(root.get_texture().get_image(), "%s/frame_%04d.png" % [id, frame])
			actor.node.free()
	_tank.visible = false
	if frame == 0:
		_failure = "%s has no body to film so" % id
	print("video frames: %s %d at %d fps" % [id, frame, FPS])


## What it does while it stands: one close by, then many as the game shows them.
func _stand(id: String) -> void:
	const NEAR := 12.0
	const PLAYED := 8.0
	DirAccess.make_dir_recursive_absolute("%s/%s" % [OUT, id])
	var right := _across()
	var back := Vector3(right.z, 0, -right.x)
	var frame := 0
	for row: Dictionary in Wildlife.kind(id).bodies:
		if row.stage != (_stage if _stage != "" else "adult"):
			continue
		var size: Array = row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var middle := (float(row.low_m[1]) + float(row.high_m[1])) / 2.0
		for shot: String in _views:
			var near := shot == "near"
			var actors: Array[Actor] = []
			var many := 1 if near else _count
			for k in many:
				var actor := _add(id, row, "" if near else row.coats[k % row.coats.size()])
				actor.heading = atan2(right.x, right.z) - deg_to_rad(35.0) if near else 2.4 * k
				# Round the hero, no two in a line.
				var far := 0.0 if near else (0.9 + 0.8 * length) * sqrt(k + 1.0)
				actor.at = _spot + (right * cos(2.4 * k) + back * sin(2.4 * k)) * far
				_place(id, actor)
				actors.append(actor)
			view.player.position = _on(_spot + back * (0.6 + length / 2.0) - right * 0.3 if near else _spot)
			_look(_spot, maxf(1.1, 3.6 * length) if near else PLAY, -45.0, 24.0 if near else 39.0, middle if near else 0.35)
			_title.text = Wildlife.kind(id).name_ja
			for i in roundi((NEAR if near else PLAYED) * FPS):
				for k in many:
					# What has no doings of its own order only begins elsewhere in its loop.
					var said: Dictionary = row.motions.rest
					var at := fposmod(i / float(FPS) + 0.7 * k, float(said.seconds)) if near or not said.has("cuts") else Turns.at(said, k, Turns.stood(k) + i / float(FPS))
					actors[k].player.seek(at, true)
				frame += 1
				view.terrain.run_wind(1.0 / FPS)
				await RenderingServer.frame_post_draw
				_save(root.get_texture().get_image(), "%s/frame_%04d.png" % [id, frame])
			for actor in actors:
				actor.node.free()
	print("video frames: %s %d at %d fps" % [id, frame, FPS])


## Where the play camera looks so that the hero and the whole way of a body, in the air too, are in the picture.
func _middle(id: String, row: Dictionary, start: Actor) -> Vector3:
	var ghost := Actor.new(id, row)
	ghost.at = start.at
	ghost.heading = start.heading
	ghost.lift = start.lift
	var way: Array[Vector3] = [view.player.position]
	for part: Array in _script(id, row):
		if ghost.clip != part[0]:
			ghost.play(part[0])
		for i in _long(part, ghost):
			ghost.advance(1.0 / FPS, part[2], part[3])
			way.append(_on(ghost.at) + Vector3.UP * ghost.lift)
	ghost.node.free()
	var right := _across()
	var away := Vector3(right.z, 0, -right.x)
	var look := _spot
	# What is near is drawn larger, so the middle of the picture is found by looking, a few times over.
	for i in 8:
		_look(look, PLAY)
		var box := Rect2(view.camera.unproject_position(way[0]), Vector2.ZERO)
		for at in way:
			box = box.expand(view.camera.unproject_position(at))
		var here: Vector2 = view.camera.unproject_position(look)
		var metre := Vector2(view.camera.unproject_position(look + right).x - here.x, view.camera.unproject_position(look + away).y - here.y)
		var off := (box.get_center() - Vector2(root.size) / 2.0) / metre
		look = _on(look + right * off.x + away * off.y)
	return look


## Each body in a place of its own, its way across the picture; in rows, the hero before the first.
func _herd() -> void:
	const WIDE := 4.2
	const DEEP := 1.5
	DirAccess.make_dir_recursive_absolute(OUT + "/herd")
	var right := _across()
	var back := Vector3(right.z, 0, -right.x)
	var rows := [[]]
	var wide := 0.0
	for id in _wanted:
		for row: Dictionary in Wildlife.kind(id).bodies:
			if _stage != "" and row.stage != _stage:
				continue
			var way := minf(1.4, float(row.motions.move.speed_mps) * float(_script(id, row, false)[1][1]))
			var room: float = way + maxf(row.size_m[0], row.size_m[2]) + 0.25
			if wide + room > WIDE and wide > 0.0:
				rows.append([])
				wide = 0.0
			rows[-1].append([id, row, wide + (room - way) / 2.0])
			wide += room
	var layer: CanvasLayer = _title.get_parent()
	var frame := 0
	for shot: String in _views:
		var herd := []
		var last := 0
		for k in rows.size():
			for one: Array in rows[k]:
				var actor := _add(one[0], one[1])
				actor.at = _spot + right * (float(one[2]) - WIDE / 2.0) - back * (DEEP * (k - (rows.size() - 1) / 2.0) - 0.3)
				actor.heading = atan2(right.x, right.z)
				# What it does in every frame, one after another.
				var does := []
				for part: Array in _script(one[0], one[1], false):
					for i in _long(part, actor):
						does.append(part)
				last = maxi(last, does.size())
				var name: Label = _title.duplicate()
				name.text = "%s%s" % [Wildlife.kind(one[0]).name_ja, "（子）" if one[1].stage == "young" else ""]
				name.add_theme_font_size_override("font_size", 20)
				layer.add_child(name)
				herd.append([one[0], actor, does, name])
		_title.text = ""
		view.player.visible = true
		view.player.position = _on(_spot - right * (WIDE / 2.0 + 0.4) + back * (DEEP * (rows.size() - 1) / 2.0 + 0.3))
		# Nearer the camera than the middle of the rows, for they turn that way.
		_look(_spot - back * 0.8, maxf(7.0, 5.2 + 1.5 * rows.size()) if shot == "near" else PLAY)
		for i in last:
			for one: Array in herd:
				var actor: Actor = one[1]
				var part: Array = one[2][i] if i < one[2].size() else ["rest", 0.0, 0.0, 0.0]
				if actor.clip != part[0]:
					actor.play(part[0])
				actor.advance(1.0 / FPS, part[2], 0.0)
				_place(one[0], actor)
				var above: Vector2 = view.camera.unproject_position(actor.node.position + Vector3.UP * (float(actor.row.high_m[1]) + 0.12))
				one[3].position = above - Vector2(one[3].size.x / 2.0, one[3].size.y)
			frame += 1
			view.terrain.run_wind(1.0 / FPS)
			await RenderingServer.frame_post_draw
			_save(root.get_texture().get_image(), "herd/frame_%04d.png" % frame)
		for one: Array in herd:
			one[1].node.free()
			one[3].free()
	print("video frames: herd %d at %d fps" % [frame, FPS])


## What it does, as [motion, seconds, which side it turns to, metres a second upward].
func _script(id: String, row: Dictionary, flies := true) -> Array:
	if _take == "landing":
		return _landing(row) + [["rest", 1.2 if row.motions.has("settle") else 3.0, 0.0, 0.0]]
	var quick := float(row.motions.move.speed_mps)
	# As long as it takes to cross the picture's middle, and to come a quarter round, within reason.
	var long := clampf(1.3 / maxf(quick, 0.01), 2.4, 5.0)
	var out := [["rest", 2.4, 0.0, 0.0], ["move", long, 0.0, 0.0], ["rest", 1.6, 0.0, 0.0], ["move", clampf(90.0 / float(row.turn_dps.move), 2.4, 4.5), -1.0, 0.0], ["rest", 1.8, 0.0, 0.0]]
	if flies and _take != "walk" and row.motions.has("fly"):
		out += _flight(row)
	return out


static func _flight(row: Dictionary) -> Array:
	return [["alight", 0.5, 0.0, 0.9], ["fly", 1.1, 0.0, 0.6], ["fly", 2.6, 1.0, 0.0]] + _landing(row) + [["rest", 1.6, 0.0, 0.0]]


# --- cost


func _many() -> void:
	view.player.visible = false
	var log := FileAccess.open(OUT + "/cost.tsv", FileAccess.WRITE)
	log.store_line("body\tcount\tdraw_calls_added\tprimitives_added\tdraw_calls_each\tprimitives_each")
	var picture := Image.create(4 * TILE, ceili(_wanted.size() / 4.0) * TILE, false, Image.FORMAT_RGB8)
	_title.text = ""
	for i in _wanted.size():
		var id := _wanted[i]
		for row: Dictionary in Wildlife.kind(id).bodies:
			_look(_spot, PLAY)
			var before := await _drawn()
			var actors := []
			var side := ceili(sqrt(_count))
			for k in _count:
				var actor := _add(id, row, row.coats[k % row.coats.size()])
				actor.at = _spot + (_across() * (k % side - (side - 1) / 2.0) + _across().cross(Vector3.UP) * (k / side - (side - 1) / 2.0)) * 0.8
				actor.heading = 1.7 * k
				actor.advance(0.31 * k)
				_place(id, actor)
				if _on_water(id):
					actor.node.position = _on(actor.at) + Vector3.UP * 0.4
				actors.append(actor)
			var after := await _drawn()
			var added := after - before
			log.store_line("%s\t%d\t%d\t%d\t%.1f\t%.0f" % [row.file.get_file(), _count, added.x, added.y, float(added.x) / _count, float(added.y) / _count])
			_blit(picture, await _picture(), Vector2i(i % 4, i / 4), 1.6)
			for actor: Actor in actors:
				actor.node.free()
	_save(picture, "many.png")


## Draw calls and primitives of a frame, shadows included.
func _drawn() -> Vector2i:
	for i in 3:
		await RenderingServer.frame_post_draw
	return Vector2i(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
