extends SceneTree
## Tails and ears that sway beside the same ones held stiff (#229): figures side by side stand, walk,
## run, turn about, stop and are pushed from before and from behind, near and then at the
## game's own distance.
##
##   bash tools/offscreen/run.sh build/parts/<name> res://actor/tests/parts_sway_film.gd \
##       [-- <part>+<part>.. ..] [--stiff=<part>:<file>]
##
## Each word is one figure's parts, drawn stiff and then swaying; with a leading "=" only swaying.
## The stiff ones are as before #229: no hair parts over their tail.
## --stiff draws a part of the stiff figures from another part file, such as the one main has.
## Writes /out/film.mp4.

const Figure := preload("res://actor/protagonist_figure.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Creature := preload("res://actor/creature_figure.gd")
const CombatView := preload("res://explore/combat_view.gd")
const Daylight := preload("res://explore/daylight.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const TPS := 64
## A frame is a whole number of the world's ticks.
const FPS := 32
const HURT_TICKS := 10
const DRESS := {"hair": "hair_bob", "outfit": "outfit_villager"}
const CAST := ["accessory_tail_cat+accessory_ears_cat", "accessory_tail_squirrel+accessory_ears_rabbit",
	"accessory_tail_horse+accessory_ears_lop", "=accessory_tail_fox+accessory_ears_fox+accessory_back_backpack"]
## [what is seen, seconds, metres a second, heading in turns, turns from behind it is pushed at or -1]
const NEAR_SHOT := [["立つ", 1.0, 0.0, 0.0, -1.0], ["歩く", 2.2, 0.9, 0.0, -1.0], ["走る", 2.2, 2.4, 0.0, -1.0],
	["急に折り返す", 1.8, 2.4, 0.5, -1.0], ["止まる", 1.6, 0.0, 0.5, -1.0], ["前から押される", 1.6, 0.0, 0.5, 0.5],
	["後ろから押される", 1.6, 0.0, 0.5, 0.0]]
const GAME_SHOT := [["走る", 1.6, 2.4, 0.0, -1.0], ["急に折り返す", 1.6, 2.4, 0.5, -1.0],
	["止まる", 1.4, 0.0, 0.5, -1.0], ["前から押される", 1.6, 0.0, 0.5, 0.5]]
const SPACING := 0.95

var film: Film
var camera: Camera3D
var players: Array[Node3D] = []
var places: Array[Vector3] = []
var labels: Array[Label] = []
var title: Label
var heading := 0.0
var blow: Blow
var across: Vector3


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var cast: Array = []
	for word in OS.get_cmdline_user_args():
		if word.begins_with("--stiff="):
			_replace(word.trim_prefix("--stiff="))
		elif not word.begins_with("--"):
			cast.append(word)
	root.size = Driver.game_window()
	_light()
	camera = FreeCamera.new()
	camera.set_process(false)
	camera.set_process_unhandled_input(false)
	root.add_child(camera)
	camera.current = true
	across = Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW))
	var layer := CanvasLayer.new()
	root.add_child(layer)
	title = _label(layer, 30)
	title.position = Vector2(24, 16)
	for word: String in (cast if not cast.is_empty() else CAST):
		for sways: bool in ([true] if word.begins_with("=") else [false, true]):
			_add(Array(word.trim_prefix("=").split("+")), sways, layer)
	for i in players.size():
		places.append(across * (i - (players.size() - 1) / 2.0) * SPACING)
		players[i].teleport(places[i], 0.0)
	var striker: Node3D = Creature.new("cave_bat", 0)
	root.add_child(striker)
	blow = Blow.landed(striker.own_blow(), Transform3D.IDENTITY, Vector3.BACK, CombatView.HERO_GIRTH, CombatView.HERO_LOW, CombatView.HERO_CHEST)
	striker.free()
	film = Film.new(FPS)
	await _shot(NEAR_SHOT, players.size() * SPACING * 1.32, 24.0, "近く")
	for i in players.size():
		players[i].struck = null
	await _shot(GAME_SHOT, FreeCamera.QUARTER_DISTANCE, FreeCamera.QUARTER_PITCH, "遊ぶときの距離")
	var failure := film.finish()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("film: %d frames, %.1f s" % [film.frames, float(film.frames) / FPS])
	print("GOCCHA_PARTS_SWAY_FILM_OK")
	quit()


## Has the stiff figures draw `<part>:<file>` in place of the part of the list.
func _replace(given: String) -> void:
	var id := given.get_slice(":", 0)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(given.substr(id.length() + 1)))
	CharacterParts.part(id)
	var row: Dictionary = CharacterParts.rows()[id].duplicate()
	row.id = "stiff_" + id
	CharacterParts._rows[row.id] = row
	CharacterParts._parts[row.id] = CharacterParts._shape(doc, doc, row, 0)


func _add(ids: Array, sways: bool, layer: CanvasLayer) -> void:
	var worn: Array = [CharacterParts.catalog().body]
	for slot: String in DRESS:
		if not ids.any(func(id: String) -> bool: return CharacterParts.rows()[id].slot == slot):
			worn.append(DRESS[slot])
	for id: String in ids:
		if not sways and CharacterParts.rows()[id].slot == "tail":
			if not CharacterParts.rows().has("stiff_" + id):
				_replace("%s:res://actor/parts/%s" % [id, CharacterParts.rows()[id].file])
			id = "stiff_" + id
		worn.append(id)
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	figure.actor_id = 1
	root.add_child(figure)
	figure.body().sway.auto_advance = false
	var parting: Dictionary = CharacterParts.catalog().hair_parted
	var rows: Variant = parting.rows
	if not sways:
		parting.rows = -1
	figure.body().show_character(CharacterParts.look(worn, {"hair": CharacterParts.catalog().channels[1].choices[(players.size() / 2) % 5].id}))
	parting.rows = rows
	figure.set_meta("sways", sways)
	players.append(figure)
	var label := _label(layer, 18)
	label.text = "新しい" if sways else "いま"
	label.add_theme_color_override("font_color", Color("ffe9a0") if sways else Color.WHITE)
	labels.append(label)


func _label(layer: CanvasLayer, size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	layer.add_child(label)
	return label


func _shot(acts: Array, distance: float, pitch: float, name: String) -> void:
	for act: Array in acts:
		title.text = "%s　%s" % [name, act[0]]
		var facing := (0.12 + float(act[3])) * TAU
		var struck: Array = []
		for figure in players:
			var sway: StruckSway = null
			if act[4] >= 0.0:
				sway = StruckSway.new()
				sway.take(0, blow.turned(facing + float(act[4]) * TAU), 1.0)
				sway.stop(0, CombatView.HOLDS.hurt * TPS)
				figure.struck = sway
			struck.append(sway)
		for i in roundi(float(act[1]) * FPS):
			for sub in 2:
				var tick := i * 2 + sub
				for n in players.size():
					_step(n, facing, float(act[2]), tick, struck[n])
			_aim(distance, pitch)
			await RenderingServer.frame_post_draw
			film.add(root.get_texture().get_image())


func _step(n: int, facing: float, pace: float, tick: int, struck: StruckSway) -> void:
	var figure := players[n]
	places[n] += Vector3.BACK.rotated(Vector3.UP, facing) * pace / TPS
	figure.place(places[n], facing)
	var alone := true
	if struck != null:
		var row := {"observed_id": 0, "heading": facing, "phase": "hurt" if tick < HURT_TICKS else "idle", "phase_start_tick": 0}
		struck.look(row, tick, TPS)
		alone = not figure.present_combat(row, float(tick) / HURT_TICKS, tick == 0)
	if alone:
		figure.advance(1.0 / TPS)
	if figure.get_meta("sways"):
		figure.body().sway.advance(1.0 / TPS)


func _aim(distance: float, pitch: float) -> void:
	var middle := Vector3.ZERO
	for at in places:
		middle += at / places.size()
	middle += Vector3.UP * 0.5
	var back := Vector3.BACK.rotated(Vector3.RIGHT, -deg_to_rad(pitch)).rotated(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW))
	camera.position = middle + back * distance
	camera.look_at(middle)
	for i in labels.size():
		var over := camera.unproject_position(players[i].position + Vector3.UP * 1.25)
		labels[i].position = over - Vector2(labels[i].size.x * 0.5, labels[i].size.y)


func _light() -> void:
	var look: Dictionary = Daylight.LOOKS.noon
	var world := WorldEnvironment.new()
	var set_up := Environment.new()
	set_up.background_mode = Environment.BG_COLOR
	set_up.background_color = Color("8fa38a")
	set_up.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	set_up.ambient_light_color = look.ambient
	set_up.ambient_light_energy = look.ambient_energy
	set_up.tonemap_mode = Environment.TONE_MAPPER_AGX
	set_up.tonemap_exposure = look.exposure
	world.environment = set_up
	root.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.light_color = look.sun
	sun.light_energy = look.sun_energy * 1.6
	sun.shadow_enabled = true
	sun.rotation_degrees = Vector3(-47, -10, 0)
	root.add_child(sun)
	# Tiles of a metre, so that the way covered is seen.
	for x in range(-24, 24):
		for z in range(-24, 24):
			var tile := MeshInstance3D.new()
			tile.mesh = _tiles((x + z) & 1)
			tile.position = Vector3(x, -0.05, z)
			root.add_child(tile)


var _meshes := {}


func _tiles(kind: int) -> Mesh:
	if not _meshes.has(kind):
		var mesh := BoxMesh.new()
		mesh.size = Vector3(1, 0.1, 1)
		var paint := StandardMaterial3D.new()
		paint.albedo_color = [Color("6f8f5a"), Color("678653")][kind]
		mesh.material = paint
		_meshes[kind] = mesh
	return _meshes[kind]
