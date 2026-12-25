extends SceneTree
## Offscreen pictures of furniture (tools/art/furniture) beside the protagonist, under the game's
## own light, sky and camera (daylight.gd, free_camera.gd). Nothing here is part of the game.
##
##   just furniture-sheet build/furniture/<name> [<id> | <kind>]... [--<option>=<value>]...
##
## Without a scene it writes sheet_NN.png: the named pieces, or all, each on its own floor with the
## protagonist to its left. A piece that hangs on a wall gets one. A piece that hangs from the ceiling
## hangs from the real upper floor, seen from below it, with the free height for its size. Options:
##   --scene=<name>   one picture of a room or a stair instead: climb_wood, climb_stone, inn, chapel,
##                    smithy. See SCENES.
##   --minute=<0..1439>   the time of day, noon without it; night lights the pieces' own lamps.
##   --colours        every colour of the named pieces instead of the default one.
##   --across=<n>     pieces to a row (6).
##   --turn=<deg>     turns the camera about the subject from the side the game opens on.
##   --pitch=<deg>    how far the camera looks down, 39 as the game opens, 8 to 80.
##   --tread=<n>      climb scenes: the tread the figure is held on (5), with a block on its head that
##                    ends where the tallest hat does.
##   --near           scenes: the closest the wheel goes, instead of a view that holds the scene.

const Daylight := preload("res://explore/daylight.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Furniture := preload("res://furniture/furniture.gd")
const Stage := preload("res://furniture/tests/stage.gd")
const PERSON := preload("res://actor/protagonist_figure.tscn")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const OUT := "/out"
const TILE := Vector2i(300, 300)
const WARM := Color("8f7a5e")
const PLASTER := Color("cdb68b")
const STONEWORK := Color("a9a39a")
const GRASS := Color("6d7a4f")
const OAK := Color("634027")
const PANE := Color("9cb1ac")
const NOON := 12 * 60
## Metres a second along the flight, a walk.
const CLIMB := 1.2
const HEAD := 0.84375
const TALLEST_HEAD := 0.9375

var minute := NOON
var across := 6
var turn := 0.0
var pitch := FreeCamera.QUARTER_PITCH
var near := false
var tread := 0
var every_colour := false
var scene := ""
var wanted: Array[String] = []
var _camera := Camera3D.new()
var _light: Daylight
var _failure := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var wrong := _arguments()
	if wrong != "":
		push_error(wrong)
		quit(1)
		return
	_light = Daylight.new()
	root.add_child(_light)
	root.add_child(_light.sun)
	_light._apply(Daylight.look(minute, false))
	_camera.fov = 26.0
	root.add_child(_camera)
	if scene != "":
		await _scene()
	else:
		await _sheet()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	await _clear()
	print("GOCCHA_FURNITURE_SHEET_OK")
	quit()


## Frees the stage, the light's lamp included, which no scene owns here.
func _clear() -> void:
	_light.lamp.free()
	for node: Node in [_light, _light.sun, _camera]:
		node.queue_free()
	await process_frame


func _arguments() -> String:
	for argument in OS.get_cmdline_user_args():
		var value := argument.get_slice("=", 1)
		match argument.get_slice("=", 0):
			"--capture":
				pass
			"--minute":
				minute = value.to_int()
			"--across":
				across = value.to_int()
			"--turn":
				turn = value.to_float()
			"--pitch":
				pitch = clampf(value.to_float(), FreeCamera.PITCH_RANGE.x, FreeCamera.PITCH_RANGE.y)
			"--tread":
				tread = value.to_int()
			"--near":
				near = true
			"--colours":
				every_colour = true
			"--scene":
				scene = value
				if not SCENES.has(scene):
					return "no scene %s; there are %s" % [scene, SCENES.keys()]
			_:
				if argument.begins_with("--"):
					return "no option %s" % argument
				var named: Array = [argument] if not Furniture.row(argument).is_empty() else Furniture.ids().filter(
					func(id: String) -> bool: return Furniture.row(id).kind == argument)
				if named.is_empty():
					return "no piece and no kind is called %s" % argument
				wanted.append_array(named)
	if wanted.is_empty():
		wanted.assign(Furniture.ids())
	return ""


## Looks at `subject` from the game's angle, from `distance` away.
func _look(subject: Vector3, distance: float) -> void:
	var from := Basis.from_euler(Vector3(deg_to_rad(-pitch), deg_to_rad(FreeCamera.QUARTER_YAW + turn + 90.0), 0.0))
	_camera.basis = from
	_camera.position = subject + from.z * distance


func _box(parent: Node3D, low: Vector3, high: Vector3, colour: Color) -> void:
	var body := MeshInstance3D.new()
	var shape := BoxMesh.new()
	shape.size = high - low
	body.mesh = shape
	body.position = (low + high) * 0.5
	var paint := StandardMaterial3D.new()
	paint.albedo_color = colour
	paint.roughness = 1.0
	paint.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	body.material_override = paint
	parent.add_child(body)


## The matte finish, darker or paler.
func _shaded(shade: float) -> StandardMaterial3D:
	var paint := (Furniture.mesh("skull").surface_get_material(0) as StandardMaterial3D).duplicate() as StandardMaterial3D
	paint.albedo_color = Color(shade, shade, shade)
	return paint


## A piece with its origin at `at`, turned by quarter turns.
func _put(parent: Node3D, id: String, at: Vector3, quarters := 0, colour := "", lit := true) -> Node3D:
	var body := MeshInstance3D.new()
	body.mesh = Furniture.mesh(id, colour)
	body.position = at
	body.rotation.y = quarters * PI / 2.0
	parent.add_child(body)
	for one in Furniture.loose(id):
		var lying := MeshInstance3D.new()
		lying.mesh = Furniture.mesh(one.id)
		lying.transform = one.place
		lying.material_override = _shaded(one.shade)
		body.add_child(lying)
	if lit and minute != NOON:
		var lamp := Furniture.light(id)
		if lamp != null:
			body.add_child(lamp)
	return body


## Everything of a stage (stage.gd): its boxes in these colours, its pieces in the plan's.
func _build(parent: Node3D, stage: Dictionary, paints: Dictionary, colours := {}, chosen := "") -> void:
	for box: Array in stage.boxes:
		_box(parent, box[1], box[2], paints[box[0]])
	for piece: Array in stage.pieces:
		var tint: Variant = Furniture.row(piece[0]).colour
		var colour := chosen if piece[3] == "piece" else ""
		# The floors keep their own colour in every room.
		if tint != null and piece[3] == "piece" and colours.has(tint.slot):
			colour = str(colours[tint.slot])
		_put(parent, piece[0], piece[1], piece[2], colour)


## The protagonist standing at `at`, facing `heading`.
func _person(parent: Node3D, at: Vector3, heading: float) -> Node3D:
	var figure: Node3D = PERSON.instantiate()
	figure.auto_advance = false
	parent.add_child(figure)
	figure.teleport(at, heading)
	figure.advance(1.0 / 60.0)
	return figure


func _shoot(path: String) -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if path != "" and image.save_png(OUT + path) != OK:
		_failure = "could not write %s" % path
	return image


func _sheet() -> void:
	var shown := []
	for id in wanted:
		var row := Furniture.row(id)
		if every_colour and row.colour != null:
			for colour: String in row.colour.choices:
				shown.append([id, colour])
		else:
			shown.append([id, ""])
	var tiles: Array[Image] = []
	var label := Label.new()
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", 17)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	label.size.x = TILE.x
	root.add_child(label)
	var view := root.get_texture().get_size()
	var frame := Rect2i(Vector2i(view - Vector2(700, 700)) / 2, Vector2i(700, 700))
	for entry: Array in shown:
		var stand := Node3D.new()
		root.add_child(stand)
		var row := Furniture.row(entry[0])
		_build(stand, Stage.alone(entry[0]), {"ground": WARM, "back": PLASTER}, {}, entry[1])
		var tall := float(row.height)
		if row.mount == "ceiling":
			tall = float(Furniture.catalog().storey.clear) + float(row.box.min[1])
		var wide: float = -row.box.min[0]
		_person(stand, Vector3(-maxf(wide, 0.2) - 0.36, 0, minf(float(row.box.max[2]), 0.5) - 0.2), 0.0)
		var middle := Vector3((float(row.box.max[0]) + float(row.box.min[0]) - 0.5) * 0.5, 0.38, (float(row.box.max[2]) + float(row.box.min[2])) * 0.25)
		var size := maxf(1.0, maxf(row.box.max[0] - row.box.min[0], (row.box.max[2] - row.box.min[2]) * 0.8))
		var held := pitch
		if row.mount == "ceiling":
			pitch = -4.0
			middle.y = 0.7
		_look(middle, 5.0 * size)
		pitch = held
		label.text = "%s\n%s%s  %d mm" % [entry[0], row.name_ja, "" if entry[1] == "" else " " + entry[1], roundi(tall * 1000)]
		label.position = Vector2(frame.position) + Vector2(10, 6)
		label.scale = Vector2.ONE * (700.0 / TILE.x) * 0.9
		var image := (await _shoot("")).get_region(frame)
		image.resize(TILE.x, TILE.y, Image.INTERPOLATE_LANCZOS)
		tiles.append(image)
		stand.queue_free()
	var per_page := across * 5
	for page in ceili(float(tiles.size()) / per_page):
		var some := tiles.slice(page * per_page, (page + 1) * per_page)
		var sheet := Image.create(TILE.x * mini(across, some.size()), TILE.y * ceili(float(some.size()) / across), false, some[0].get_format())
		for i in some.size():
			sheet.blit_rect(some[i], Rect2i(Vector2i.ZERO, TILE), Vector2i(i % across, i / across) * TILE)
		if sheet.save_png("%s/sheet_%02d.png" % [OUT, page + 1]) != OK:
			_failure = "could not write a sheet"
	print("pieces shown: %d" % shown.size())


## Rooms and stairs. stage.gd says what a plan holds. The tests read these, and find what carries
## each thing in them (tools/art/furniture/scenes.py).
const SCENES := {
	"climb_wood": {
		"floor": "wood", "corner": [-1, -3], "size": [4, 6], "centre": [0.0, 0.85, -0.6], "from": 9.6,
		"upper": [[-1, -3, 1, 2]], "tread": 5,
		"pieces": [["stairs_wood", 0, 0, 0], ["hearth", 1, -3, 0], ["bookshelf", 2, -3, 0]],
		"above": [["nightstand", -1, -2, 0]], "tops": [],
		"people": [[0.0, 0.0, 1.0, 180.0], [0.0, 1.25, -2.0, 0.0], [1.0, 0.0, -2.2, 45.0]],
	},
	"climb_stone": {
		"floor": "stone", "corner": [-1, -3], "size": [4, 6], "centre": [0.0, 0.85, -0.6], "from": 9.6,
		"upper": [[-1, -3, 1, 2]], "tread": 5,
		"pieces": [["stairs_stone", 0, 0, 0], ["hearth", 1, -3, 0], ["bookshelf", 2, -3, 0]],
		"above": [["nightstand", -1, -2, 0]], "tops": [],
		"people": [[0.0, 0.0, 1.0, 180.0], [0.0, 1.25, -2.0, 0.0], [1.0, 0.0, -2.2, 45.0]],
	},
	"inn": {
		"floor": "wood", "size": [6, 4], "centre": [2.4, 0.3, 1.5], "from": 13.5,
		"colours": {"timber": "leather", "masonry": "stone", "cloth": "clay"},
		"pieces": [
			["hearth", 1, 0, 0], ["firewood_stack", 0, 0, 0], ["settle", 0, 1, 1], ["hide_rug", 1, 1, 0],
			["keg_rack", 3, 0, 0], ["wine_rack", 4, 0, 0], ["washstand", 5, 0, 0], ["wall_lantern", 2, 0, 0],
			["tavern_counter", 4, 1, 0], ["tavern_counter", 5, 1, 0], ["long_table", 2, 2, 0],
			["long_bench", 2, 3, 0], ["long_bench", 3, 3, 0], ["wood_stool", 5, 2, 0], ["oak_barrel", 0, 3, 0],
			["bucket_broom", 0, 2, 1],
		],
		"tops": [["clutter_meal", "long_table", [2, 2], -0.09375, 0.0], ["clutter_tankards", "long_table", [2, 2], 0.5, 0.0625],
			["clutter_candle", "long_table", [2, 2], 1.09375, 0.0], ["clutter_bottles", "tavern_counter", [5, 1], 0.0, -0.09375]],
		"people": [[1.0, 0.0, 2.0, 160.0], [4.0, 0.0, 2.35, 180.0]],
	},
	"chapel": {
		"floor": "stone", "size": [5, 4], "centre": [2.0, 0.3, 1.5], "from": 12.5,
		"colours": {"timber": "bone", "masonry": "stone", "cloth": "salt"},
		"pieces": [
			["altar", 2, 0, 0], ["shrine_statue", 1, 0, 0], ["shrine_statue", 3, 0, 0], ["tapestry", 2, 0, 0],
			["candelabra", 0, 0, 0], ["brazier", 4, 0, 0], ["gul_rug", 2, 1, 0], ["gul_rug", 2, 2, 0],
			["long_bench", 1, 2, 0], ["long_bench", 3, 2, 0], ["long_bench", 1, 3, 0], ["long_bench", 3, 3, 0],
			["lectern", 3, 1, 0], ["potted_plant", 0, 2, 0],
		],
		"tops": [], "people": [[2.0, 0.03125, 1.75, 180.0]],
	},
	"smithy": {
		"floor": "stone", "size": [5, 4], "centre": [2.0, 0.3, 1.5], "from": 12.5,
		"colours": {"timber": "leather", "masonry": "iron", "cloth": "clay"},
		"pieces": [
			["forge", 1, 0, 0], ["coal_bin", 0, 0, 0], ["tool_rack", 2, 0, 0], ["weapon_rack", 3, 0, 0],
			["workbench", 4, 1, 3], ["anvil", 1, 1, 0], ["quench_trough", 0, 1, 1], ["grindstone", 3, 1, 0],
			["ingot_stack", 0, 2, 0], ["armor_stand", 4, 3, 0], ["weapon_barrel", 4, 0, 0],
			["shop_counter", 2, 3, 2], ["shop_counter", 1, 3, 2], ["hide_rug", 3, 3, 0],
		],
		"tops": [["clutter_tools", "workbench", [4, 1], 0.0, 0.0], ["clutter_coins", "shop_counter", [1, 3], 0.0, 0.09375]],
		"people": [[1.0, 0.0, 1.62, 180.0]],
	},
}


func _scene() -> void:
	var plan: Dictionary = SCENES[scene]
	if tread > 0:
		plan = plan.merged({"tread": tread}, true)
	var stage := Node3D.new()
	root.add_child(stage)
	_room(stage, plan)
	var centre := Vector3(plan.centre[0], plan.centre[1], plan.centre[2])
	_look(centre, FreeCamera.DISTANCE_RANGE.x if near else float(plan.from))
	await _shoot("/%s.png" % scene)
	_look(centre, FreeCamera.QUARTER_DISTANCE)
	await _shoot("/%s_as_the_game_opens.png" % scene)
	if plan.has("upper"):
		# The upper floor hides the flight from above, so once more from the height of a face.
		pitch = FreeCamera.PITCH_RANGE.x
		_look(Vector3(0, 0.6, -0.6), float(plan.from))
		await _shoot("/%s_from_the_room.png" % scene)
	stage.queue_free()


## A plan with its people, all of it where stage.gd puts it.
func _room(stage: Node3D, plan: Dictionary) -> void:
	var wall := PLASTER if plan.floor == "wood" else STONEWORK
	_build(stage, Stage.of(plan), {"ground": GRASS, "back": wall, "left": wall.darkened(0.1), "frame": OAK, "pane": PANE},
		plan.get("colours", {}))
	for at: Array in plan.people:
		# Whoever is measured on a tread has the flight to themselves.
		if tread == 0 or at[2] != 1.0:
			_person(stage, Vector3(at[0], at[1], at[2]), deg_to_rad(at[3]))
	if plan.has("tread"):
		_climb(stage, plan)


## One figure walks from the entry up to a tread and is held there in mid-step, over the middle of it.
func _climb(stage: Node3D, plan: Dictionary) -> void:
	var facts: Dictionary = Furniture.row(plan.pieces[0][0]).storey
	var at := Vector3(plan.pieces[0][1], 0, plan.pieces[0][2] + 1.0)
	var foot := at.z - 0.5
	var last := foot - (float(plan.tread) - 0.5) * float(facts.going)
	var climber := _person(stage, at, PI)
	while at.z > last:
		at.z = maxf(at.z - CLIMB / 60.0, last)
		at.y = clampf(ceilf((foot - at.z) / float(facts.going)), 0.0, float(facts.risers)) * float(facts.riser)
		climber.place(at, PI, true)
		climber.advance(1.0 / 60.0)
	if tread > 0:
		_box(stage, at + Vector3(-0.27, HEAD, -0.27), at + Vector3(0.27, TALLEST_HEAD, 0.27), Color("4a78b8"))
