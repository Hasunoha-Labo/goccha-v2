extends SceneTree
## Offscreen pictures of buildings (tools/art/exterior) beside the protagonist, under the game's own
## light, sky and camera (daylight.gd, free_camera.gd). Nothing here is part of the game.
##
##   just exterior-sheet build/exterior/<name> [--<option>=<value>]...
##
##   --scene=street     every trade once, each on a footprint of its own, with furniture out in front.
##   --scene=details    one footprint again and again, each time with other details.
##   --scene=trades     one footprint with the default look of every trade and seeds 0 to 3.
##   --scene=field --field=<name>   one footprint with each choice of a field, close by. This is also what
##                      the small pictures of the choices may look like.
##                      --with='{"form": "hip"}' chooses other fields for all of them.
##   --scene=signs      every sign as the game shows it: its normal camera and window, cut out and not resized.
##   --scene=outlines   awkward footprints: one cell, L, T, U, ring, steps, touching corners, 16 by 16.
##   --scene=inside     a two-storey inn cut open at each storey, with furniture and the stairs.
##   --scene=given --given='[["name", {"storeys": [...], "look": {...}}, distance, [x, y, z], yaw, pitch]]'
##                      any buildings, each to a file of its own, looked at in cells from the middle of its south side.
##                      Without a pitch it is the game's.
##   --black            the buildings in black, to compare their outlines.
##   --apart            the meshes for looking inside, in place of those for the outside, to compare them.
##   --minute=<0..1439> time of day, noon without it.
##   --turn=<deg>       turns the camera about the subject.

const Daylight := preload("res://explore/daylight.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Exterior := preload("res://exterior/exterior.gd")
const Plan := preload("res://exterior/exterior_plan.gd")
const Furniture := preload("res://furniture/furniture.gd")
const PERSON := preload("res://actor/protagonist_figure.tscn")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const OUT := "/out"
const NOON := 12 * 60
const GRASS := Color("55693f")
const PATH := Color("a08d6a")
const PLASTER := Color("cdb68b")

const L_INN := [["#w#wd#w##", "w.......w", "#.......#", "w...#w###", "#...#____", "#w#w#____"], ["#w#w##w##", "w.......w", "#.......#", "w...#w###", "#...#____", "#w#w#____"]]
## The street: use, seed, storeys from the ground up, what stands before it [piece, x, z] from its middle.
const STREET := [
	["inn", 5, [["#w#w#w###", "w.......w", "#.......#", "w.......#", "###w#d#w#", "#...#____", "w...w____", "#w#w#____"], ["#w#w#w###", "w.......w", "#.......#", "w.......#", "#w#w##w##", "#...#____", "w...w____", "#w#w#____"]], [["potted_plant", 3.4, -2.2]]],
	["smithy", 1, [["#######", "#.....w", "#.....#", "w.....#", "#d##w.#", "____#w#"]], [["anvil", -0.6, 0.3], ["quench_trough", 0.6, 0.3]]],
	["chapel", 3, [["##w##", "w...w", "#...#", "w...w", "#...#", "w...w", "##.##", "_#.#_", "_#d#_"], ["_____", "_____", "_____", "_____", "_____", "_____", "_###_", "_w.w_", "_#w#_"], ["_____", "_____", "_____", "_____", "_____", "_____", "_#w#_", "_w.w_", "_#w#_"]], []],
	["house", 12, [["##w##", "w...w", "#...#", "#wd##"]], [["long_bench", 1.4, 0.5]]],
	["storehouse", 2, [["##w###", "#....#", "w....w", "#....#", "w....w", "##d###"], ["##w###", "#....#", "w....w", "#....#", "w....w", "#w##w#"]], [["oak_barrel", 1.3, 0.4], ["cargo_stack", 2.2, 0.4]]],
	["shop", 4, [["#w##", "w..w", "#..#", "w..w", "#wd#"], ["#w##", "w..w", "#..#", "w..w", "#ww#"], ["#w##", "#..#", "w..w", "#..#", "#ww#"]], [["cargo_stack", -1.6, 0.6]]],
	["tavern", 6, [["##w#w##", "w.....w", "#.....#", "w.....w", "#w#d#w#"]], [["oak_barrel", 1.6, 0.5], ["long_bench", -2.0, 0.6]]],
	["guildhall", 2, [["#w#ww#w#", "w......w", "#......#", "w......w", "#......#", "#w#wd#w#"], ["#w#ww#w#", "w......w", "#......#", "w......w", "#......#", "#w#ww#w#"], ["________", "_#w##w#_", "_w....w_", "_#....#_", "_#w##w#_", "________"]], []],
]
const ONE := [["#w##w#", "w....w", "#....#", "w....w", "#wd#w#"], ["#w##w#", "w....w", "#....#", "w....w", "#w#ww#"]]
## One building, twelve ways. Laid over the defaults of fields.py.
const DETAILS := [
	{"stacks": 1, "sill": "flowers", "shutters": "louvre"},
	{"cover": "scale", "roof_colour": "cobalt", "ridge_colour": "cobalt", "ridge": "fins", "walls": ["ashlar"], "wall_colour": ["pale_stone"], "corner": "quoins", "windows": ["lancet"], "frame": "blocks", "frame_colour": "pale_stone", "panes": "stained", "door": "sunburst", "door_colour": "cobalt", "door_frame": "blocks", "door_frame_colour": "pale_stone", "stacks": 2, "stack": "quoined", "stack_top": "dome", "stack_colour": "white", "attic": "round", "barge": "wave", "trim_colour": "white", "band": "ledge", "shutter_colour": "cobalt", "posts": "none", "eaves": "cornice"},
	{"cover": "thatch", "roof_colour": "straw", "ridge_colour": "old_straw", "slope": "steep", "ridge": "bundle", "apex": "dragon", "walls": ["cobbles", "crosses"], "wall_colour": ["stone", "rose"], "timber_colour": "dark", "windows": ["round", "square"], "frame": "thick", "frame_colour": "dark", "sill": "trailing", "flower_colour": "sunflower", "door": "arched", "door_colour": "leaf", "door_frame": "thick", "door_frame_colour": "dark", "stacks": 1, "stack": "fieldstone", "stack_top": "nest", "stack_colour": "stone", "barge": null, "gable": "studs", "straw_colour": "straw", "foot": "boulders"},
	{"cover": "shingle", "roof_colour": "moss", "ridge_colour": "moss", "form": "half_hip", "walls": ["boards", "laps"], "wall_colour": ["tan", "mist"], "timber_colour": "white", "corner": "post", "windows": ["wide", "tall"], "frame": "hooded", "frame_colour": "white", "panes": "grid", "shutters": "heart", "shutter_colour": "brick_red", "door": "glazed", "door_colour": "brick_red", "door_frame_colour": "white", "porch": "awning", "cloth_colour": "emerald", "stacks": 1, "stack": "square", "stack_top": "pots", "eaves": "rafters", "dormer": "shed", "trim_colour": "white"},
	{"cover": "seam", "roof_colour": "soot", "ridge_colour": "brick_red", "slope": "gambrel", "walls": ["chevrons", "laps"], "wall_colour": ["brick_red"], "timber_colour": "white", "gable": "boards", "attic": "hoist", "windows": ["small", "square"], "frame_colour": "white", "panes": "bars", "sill": null, "door": "crossed", "door_colour": "brick_red", "door_frame_colour": "white", "foot": "bricks", "foot_colour": "brick", "crest": "pike", "trim_colour": "white", "posts": "none", "band": "plain"},
	{"form": "hip", "slope": "bell", "roof_colour": "sea", "ridge_colour": "sunflower", "cover": "tile", "walls": ["smooth", "studs"], "wall_colour": ["sand", "cream"], "timber_colour": "redwood", "corner": "quoins", "windows": ["tall"], "frame": "hooded", "frame_colour": "redwood", "shutters": "planks", "shutter_colour": "turquoise", "door": "panel", "door_colour": "turquoise", "porch": "gabled", "band": "carved", "eaves": "dentils", "trim_colour": "redwood", "stacks": 2, "stack": "wide", "stack_top": "slab", "crest": "ball", "lantern": "box", "glass": "lamplight"},
	{"cover": "pantile", "roof_colour": "violet", "ridge_colour": "honey", "slope": "mid", "form": "half_hip", "walls": ["smooth"], "wall_colour": ["sage"], "timber_colour": "grey_wood", "corner": "plain", "posts": "none", "windows": ["round", "arched"], "frame": "carved", "frame_colour": "honey", "panes": "cross", "sill": "pots", "door": "porthole", "door_colour": "violet", "door_frame": "thick", "door_frame_colour": "honey", "porch": "arbour", "band": "plain", "stacks": 1, "stack": "twisted", "stack_top": "cone", "stack_colour": "pale_stone", "barge": null, "lantern": "paper", "dormer": "eyebrow", "flower_colour": "sunflower"},
	{"cover": "bands", "roof_colour": "scarlet", "ridge_colour": "white", "ridge_way": "deep", "slope": "low", "walls": ["tiled", "stripes"], "wall_colour": ["white"], "timber_colour": "scarlet", "gable": "stripes", "attic": "doves", "windows": ["wide", "square"], "frame_colour": "scarlet", "panes": "grid", "shutters": "planks", "shutter_colour": "scarlet", "door": "glazed", "door_colour": "scarlet", "door_frame_colour": "white", "porch": "tent", "cloth_colour": "scarlet", "sill": "draped", "flower_colour": "white", "stacks": 1, "stack": "striped", "stack_top": "cone", "stack_colour": "white", "barge": "teeth", "trim_colour": "scarlet", "sign": "purse", "sign_colour": "brick_red", "ridge": "balls"},
	{"cover": "turf", "roof_colour": "moss", "ridge_colour": "honey", "form": "gable", "ridge": "garden", "walls": ["cobbles"], "wall_colour": ["sand_stone"], "timber_colour": "grey_wood", "corner": "quoins", "posts": "none", "windows": ["small", "tall"], "frame": "plain", "frame_colour": "grey_wood", "panes": "lattice", "shutters": "fitted", "shutter_colour": "emerald", "door": "plank", "door_colour": "emerald", "door_frame_colour": "grey_wood", "sill": "sill", "stacks": 2, "stack": "pipe", "stack_top": "pots", "stack_colour": "brick", "foot": "grasses", "doorstep": "slab", "gable": "stones", "foot_colour": "sand_stone", "apex": "horns"},
	{"cover": "board", "roof_colour": "ash", "ridge_colour": "teal", "slope": "steep", "form": "gable", "walls": ["boards"], "wall_colour": ["tar"], "timber_colour": "honey", "corner": "post", "windows": ["square"], "frame": "blocks", "frame_colour": "honey", "panes": "bars", "glass": "lamplight", "shutters": null, "sill": null, "door": "double", "door_colour": "honey", "door_frame_colour": "honey", "dormer": "gabled", "dormer_every": "two", "stacks": 1, "stack": "wide", "stack_top": "hat", "stack_colour": "soot", "crest": "arrow", "trim_colour": "honey", "sign": "anvil", "lantern": "box", "band": "beam", "gable": "boards", "apex": "crossed"},
	{"cover": "diamond", "roof_colour": "emerald", "ridge_colour": "sunflower", "ridge": "cap", "slope": "gambrel", "form": "gable", "walls": ["panels", "quatrefoils"], "wall_colour": ["cream", "sand"], "timber_colour": "dark", "windows": ["arched", "square"], "frame": "plain", "frame_colour": "dark", "panes": "lattice", "glass": "leaded", "shutters": "louvre", "shutter_colour": "sunflower", "door": "panel", "door_colour": "brick_red", "door_frame": "hooded", "door_frame_colour": "dark", "porch": "barrel", "stacks": 2, "stack": "cluster", "stack_top": "pots", "apex": "sun", "gable": "smooth", "attic": "balcony", "band": "carved", "sign": "mug", "sign_hang": "bracket"},
	{"cover": "tiers", "roof_colour": "old_straw", "ridge_colour": "old_straw", "form": "gable", "slope": "mid", "walls": ["wattle", "painted"], "wall_colour": ["mist", "white"], "timber_colour": "blue", "corner": "quoins", "foot": "bricks", "foot_colour": "slate", "windows": ["wide", "arched"], "frame": "vine", "frame_colour": "white", "panes": "curtain", "shutters": "planks", "shutter_colour": "blue", "door": "fanlight", "door_colour": "white", "door_frame": "blocks", "door_frame_colour": "slate", "porch": "temple", "sill": "flowers", "flower_colour": "violet", "dormer": null, "stacks": 1, "stack": "round", "stack_top": "slab", "stack_colour": "slate", "trim_colour": "white", "barge": "wave", "apex": "pendant", "eaves": "rafters", "band": "swags", "straw_colour": "old_straw", "lantern": "string", "ridge": "planks"},
]
const OUTLINES := [
	["#"], ["d#"], ["##w", "#__", "d__"], ["#w#w#", "__#__", "__d__"], ["#_w_#", "#___#", "##d##"], ["#w##", "#__w", "w__#", "##d#"],
	["#____", "##___", "_##__", "__##d"], ["##__", "#w__", "__w#", "__d#"], ["################", "w..............w", "#..............#", "w..............w", "#..............#", "w..............w", "#..............#", "w..............w", "#..............#", "w..............w", "#..............#", "w..............w", "#..............#", "w..............w", "#..............#", "#w#w#w#d#w#w#w##"],
]

var minute := NOON
var scene := "street"
var field := ""
var with := {}
var given := []
var turn := 0.0
var black := false
var apart := false
var _camera := Camera3D.new()
var _light: Daylight
var _failure := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		var value := argument.get_slice("=", 1)
		match argument.get_slice("=", 0):
			"--capture":
				pass
			"--scene":
				scene = value
			"--field":
				field = value
			"--with":
				with = JSON.parse_string(argument.substr(7))
			"--given":
				given = JSON.parse_string(argument.substr(8))
			"--minute":
				minute = value.to_int()
			"--turn":
				turn = value.to_float()
			"--apart":
				apart = true
			"--black":
				black = true
			_:
				_failure = "no option %s" % argument
	var scenes := {"street": _street, "details": _details, "trades": _trades, "field": _field, "signs": _signs, "outlines": _outlines, "inside": _inside, "given": _given}
	if not scenes.has(scene):
		_failure = "no scene %s; there are %s" % [scene, scenes.keys()]
	if _failure == "":
		_light = Daylight.new()
		root.add_child(_light)
		root.add_child(_light.sun)
		_light._apply(Daylight.look(minute, false))
		_camera.fov = 26.0
		_camera.near = 0.3
		_camera.far = 200.0
		root.add_child(_camera)
		await scenes[scene].call()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	_light.lamp.free()
	for node: Node in [_light, _light.sun, _camera]:
		node.queue_free()
	await process_frame
	print("GOCCHA_EXTERIOR_SHEET_OK")
	quit()


func _ground(stage: Node3D, low: Vector2, high: Vector2, colour: Color, y := 0.0) -> void:
	_box(stage, Vector3(low.x, y - 0.2, low.y), Vector3(high.x, y, high.y), colour)


func _box(stage: Node3D, low: Vector3, high: Vector3, colour: Color) -> void:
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
	stage.add_child(body)


static func _made(storeys: Array, look: Dictionary) -> Dictionary:
	return {"storeys": storeys.map(func(rows: Array) -> Dictionary: return {"rows": rows}), "look": look}


## `hide` says which [storey, layer, side] is left out.
func _building(stage: Node3D, building: Dictionary, at: Vector3, hide := Callable()) -> void:
	if not hide.is_valid() and not black and not apart:
		var stand := Exterior.outside(building)
		if stand == null:
			_failure = "a building was refused"
			return
		stand.position = at
		stage.add_child(stand)
		return
	var meshes: Dictionary = Exterior.meshes(building)
	if meshes.is_empty():
		_failure = "a building was refused"
	for group: Array in meshes:
		if hide.is_valid() and hide.call(group):
			continue
		var body := MeshInstance3D.new()
		body.mesh = meshes[group]
		body.position = at
		if black:
			var paint := StandardMaterial3D.new()
			paint.albedo_color = Color.BLACK
			paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			body.material_override = paint
		stage.add_child(body)


func _person(stage: Node3D, at: Vector3, heading: float) -> void:
	var figure: Node3D = PERSON.instantiate()
	figure.auto_advance = false
	stage.add_child(figure)
	figure.teleport(at, heading)
	figure.advance(1.0 / 60.0)


func _put(stage: Node3D, id: String, at: Vector3, quarters := 0) -> void:
	var body := MeshInstance3D.new()
	body.mesh = Furniture.mesh(id)
	body.position = at
	body.rotation.y = quarters * PI / 2.0
	if Furniture.row(id).mount == "wall":
		body.position += Vector3(0, 0, -0.5).rotated(Vector3.UP, body.rotation.y)
	stage.add_child(body)


func _shoot(name: String, subject: Vector3, distance: float, yaw := 0.0, pitch := FreeCamera.QUARTER_PITCH) -> Image:
	_camera.basis = Basis.from_euler(Vector3(deg_to_rad(-pitch), deg_to_rad(yaw + turn), 0.0))
	_camera.position = subject + _camera.basis.z * distance
	for i in 3:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if name != "" and image.save_png("%s/%s.png" % [OUT, name]) != OK:
		_failure = "could not write %s" % name
	return image


func _street() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	_ground(stage, Vector2(-30, -30), Vector2(110, 30), GRASS, -0.01)
	_ground(stage, Vector2(-30, 0.35), Vector2(110, 3.2), PATH)
	var x := 0.0
	var views := []
	for entry: Array in STREET:
		var rows: Array = entry[2][0]
		var wide := str(rows[0]).length()
		_building(stage, _made(entry[2], Exterior.look(entry[0], entry[1])), Vector3(x, 0, -rows.size()))
		for thing: Array in entry[3]:
			_put(stage, thing[0], Vector3(x + wide / 2.0 + thing[1], 0, thing[2]))
		_person(stage, Vector3(x + wide / 2.0 + 0.2, 0, 1.5), 0.3)
		views.append([entry[0], Vector3(x + wide / 2.0, 0.5, 0.4)])
		x += wide + 1.6
	if not black:
		for view: Array in views:
			await _shoot(view[0] + "_play", view[1], FreeCamera.QUARTER_DISTANCE, 45.0)
			await _shoot(view[0] + "_front", view[1] + Vector3(0, 0.6, -1.5), 26.0, 20.0)
	# The street in two halves, one above the other.
	var sheet: Image
	for i in 2:
		var image := await _shoot("", Vector3(x * (0.24 + 0.51 * i), 1.6, -2), x * 0.70 + 6.0, 0.0, 30.0)
		var size := image.get_size()
		var half := Rect2i(0, size.y * 2 / 10, size.x, size.y / 2)
		if sheet == null:
			sheet = Image.create(half.size.x, half.size.y * 2, false, image.get_format())
		sheet.blit_rect(image, half, Vector2i(0, half.size.y * i))
	if sheet.save_png("%s/street.png" % OUT) != OK:
		_failure = "could not write the street"


## Each building alone, in tiles with a label.
func _tiles(name: String, shown: Array, across: int, tile: Vector2i, distance: float, subject: Vector3, yaw := 28.0) -> void:
	var label := Label.new()
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", 34)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 10)
	label.position = Vector2(20, 10)
	root.add_child(label)
	var sheet: Image
	for i in shown.size():
		var stage := Node3D.new()
		root.add_child(stage)
		_ground(stage, Vector2(-40, -40), Vector2(40, 40), GRASS)
		var rows: Array = shown[i][1].storeys[0].rows
		var wide := str(rows[0]).length()
		_building(stage, shown[i][1], Vector3(-wide / 2.0, 0, -rows.size()))
		_person(stage, Vector3(1.6, 0, 1.1), 0.3)
		label.text = shown[i][0]
		var image := await _shoot("", subject + Vector3(0, 0, -rows.size() / 2.0), distance * shown[i][2], yaw)
		var size := image.get_size()
		var cut := Vector2i(mini(size.x, size.y * tile.x / tile.y), mini(size.y, size.x * tile.y / tile.x))
		label.position = Vector2(size - cut) / 2.0 + Vector2(16, 8)
		if i == 0:
			image = await _shoot("", subject + Vector3(0, 0, -rows.size() / 2.0), distance * shown[i][2], yaw)
		image = image.get_region(Rect2i((size - cut) / 2, cut))
		image.resize(tile.x, tile.y, Image.INTERPOLATE_LANCZOS)
		if sheet == null:
			sheet = Image.create(tile.x * across, tile.y * ceili(float(shown.size()) / across), false, image.get_format())
		sheet.blit_rect(image, Rect2i(Vector2i.ZERO, tile), Vector2i(i % across, i / across) * tile)
		stage.queue_free()
	label.queue_free()
	if sheet.save_png("%s/%s.png" % [OUT, name]) != OK:
		_failure = "could not write %s" % name


func _details() -> void:
	var shown := []
	for i in DETAILS.size():
		shown.append(["", _made(ONE, DETAILS[i]), 1.0])
	await _tiles("details", shown, 4, Vector2i(640, 600), 18.0, Vector3(0, 1.9, 0))
	await _tiles("details_close", shown, 4, Vector2i(640, 480), 9.0, Vector3(-0.2, 1.1, 2.6), 14.0)


func _trades() -> void:
	var shown := []
	for use: String in Exterior.catalog().trades:
		for seed in 4:
			shown.append(["%s %d" % [Exterior.catalog().trades[use].name_ja, seed], _made(ONE, Exterior.look(use, seed)), 1.0])
	await _tiles("trades", shown, 4, Vector2i(480, 450), 17.0, Vector3(0, 1.5, 0))


func _field() -> void:
	var about: Dictionary = Exterior.catalog().look.get(field, {})
	if about.is_empty():
		_failure = "no field %s" % field
		return
	var choices: Variant = about.choices
	if choices is String:
		choices = Exterior.catalog().colours if choices == "colours" else Exterior.catalog().choices[choices]
	var shown := []
	var base := {"stacks": 1, "form": "gable", "porch": null, "shutters": "louvre", "sill": "sill"}
	if field == "attic" or field == "apex":
		base["slope"] = "steep"
	base.merge(with, true)
	for name: Variant in (choices if choices is Array else choices.keys()) + ([null] if about.optional else []):
		var look := base.duplicate()
		look[field] = [name] if about.storeys else name
		var word := "なし" if name == null else str(name)
		if choices is Dictionary and name != null:
			word = str(choices[name].name_ja) if choices[name] is Dictionary else str(choices[name])
		shown.append([word, _made(ONE, look), 1.0])
	var frames := {
		"whole": [17.0, Vector3(0, 1.5, 0), 28.0], "roof": [10.0, Vector3(0, 2.8, 1), 28.0], "gable": [8.0, Vector3(3, 2.9, 0), 70.0],
		"eave": [6.0, Vector3(2.2, 2.4, 2.6), 28.0], "wall": [8.0, Vector3(-1, 0.8, 2.6), 20.0], "foot": [6.0, Vector3(-1.5, 0.3, 2.6), 20.0],
		"window": [4.2, Vector3(-1.5, 0.7, 2.6), 20.0], "door": [6.0, Vector3(0, 0.6, 2.8), 20.0], "chimney": [7.0, Vector3(0, 4.0, 0), 28.0],
		"sign": [7.0, Vector3(-0.5, 1.4, 2.8), 30.0], "colour": [15.0, Vector3(0, 1.5, 0), 28.0],
	}
	var frame: Array = frames[about.picture]
	if about.picture == "chimney":
		for placement: Array in Plan.assemble(shown[0][1], Exterior.catalog()):
			if str(placement[0]).begins_with("stack_"):
				frame[1] = Vector3(placement[1]) / 32.0 + Vector3(-3, 0.2, -2.5)  # The tiles count from the middle of the outline.
	await _tiles(field, shown, 4, Vector2i(480, 450), frame[0], frame[1], frame[2])


func _given() -> void:
	for entry: Array in given:
		var stage := Node3D.new()
		root.add_child(stage)
		_ground(stage, Vector2(-40, -40), Vector2(40, 40), GRASS)
		var rows: Array = entry[1].storeys[0].rows
		_building(stage, entry[1], Vector3(-str(rows[0]).length() / 2.0, 0, -rows.size()))
		_person(stage, Vector3(1.6, 0, 1.1), 0.3)
		await _shoot(entry[0], Vector3(entry[3][0], entry[3][1], entry[3][2]), entry[2], entry[4], entry[5] if entry.size() > 5 else FreeCamera.QUARTER_PITCH)
		stage.queue_free()


## Every sign on a hut of one cell, on two houses and on a hall, with porches. On the second
## the door is on a side that the camera does not show.
func _signs() -> void:
	var places := [[["d"]], [["#wd#", "w..w", "####"]], [["##w##", "w...w", "#...#", "#wd##"], ["##w##", "w...w", "#...#", "#w#w#"]], [["#w#w#w#", "w.....w", "#.....#", "w.....w", "#w#d#w#"], ["#w#w#w#", "w.....w", "#.....#", "w.....w", "#w#w#w#"]]]
	var looks := [{"porch": "awning", "slope": "steep"}, {"cover": "thatch", "roof_colour": "straw"}, {"porch": "gabled", "cover": "shingle", "roof_colour": "moss"}, {"form": "hip", "roof_colour": "slate", "ridge_colour": "slate", "porch": "hood"}]
	var tile := Vector2i(420, 380)
	var names: Array = Exterior.catalog().choices.signs.keys()
	var sheet := Image.create(tile.x * 4, tile.y * names.size(), false, Image.FORMAT_RGBA8)
	for i in names.size():
		for k in places.size():
			var stage := Node3D.new()
			root.add_child(stage)
			_ground(stage, Vector2(-40, -40), Vector2(40, 40), GRASS)
			var rows: Array = places[k][0]
			_building(stage, _made(places[k], looks[k].merged({"sign": names[i]}).merged(with)), Vector3(-str(rows[0]).length() / 2.0, 0, -rows.size()))
			_person(stage, Vector3(-0.6, 0, 1.0), 0.3)
			var image := await _shoot("", Vector3(0, 0.35, 0), FreeCamera.QUARTER_DISTANCE, FreeCamera.QUARTER_YAW)
			image.convert(Image.FORMAT_RGBA8)
			sheet.blit_rect(image, Rect2i(image.get_size() / 2 - Vector2i(tile.x / 2, tile.y * 6 / 10), tile), Vector2i(k, i) * tile)
			stage.queue_free()
	if sheet.save_png("%s/signs.png" % OUT) != OK:
		_failure = "could not write the signs"


func _outlines() -> void:
	var shown := []
	for i in OUTLINES.size():
		var uses: Array = Exterior.catalog().trades.keys()
		var rows: Array = OUTLINES[i]
		var size := maxf(rows.size(), str(rows[0]).length())
		shown.append(["%d x %d" % [str(rows[0]).length(), rows.size()], _made([rows], Exterior.look(uses[i % uses.size()], i)), maxf(0.6, size / 6.0)])
	await _tiles("outlines", shown, 3, Vector2i(640, 600), 17.0, Vector3(0, 0.6, 0))


## Two storeys, the stairs of the furniture between them, and what a map would put inside.
const INN := [["#w#w#w###", "w.......w", "#.......#", "w.......#", "###w#d#w#"], ["#w#w#w###", "w.......w", "#.......#", "w.......#", "#w#w##w##"]]
const THINGS := [
	[["hearth", 2, 1, 0], ["settle", 1, 2, 1], ["tavern_counter", 6, 1, 0], ["keg_rack", 7, 1, 0], ["tavern_table", 3, 3, 0], ["wood_stool", 2, 3, 0]],
	[["bed", 1, 1, 0], ["nightstand", 2, 1, 0], ["bed", 7, 1, 0], ["nightstand", 6, 1, 0], ["washstand", 7, 3, 2]],
]


func _inside() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	_ground(stage, Vector2(-30, -30), Vector2(40, 30), GRASS, -0.01)
	var building := _made(INN, Exterior.look("inn", 5))
	var height: float = Furniture.catalog().storey.height
	var facts: Dictionary = Furniture.row("stairs_wood").storey
	for inside in 3:
		var room := Node3D.new()
		stage.add_child(room)
		# Seen from the south-east: the south and east walls of the storey at hand are left out.
		_building(room, building, Vector3.ZERO, func(group: Array) -> bool:
			if inside == 2:
				return false
			return group[0] > inside or (group[0] == inside and (group[2] < 0 or group[2] in [0, 1])))
		for storey in mini(inside + 1, 2):
			for z in 5:
				for x in 9:
					var step := Vector2i(x - 5, z - 3)
					if storey == 1 and [float(step.x), float(step.y)] in facts.opening:
						continue
					_put(room, "upper_floor_wood", Vector3(x + 0.5, storey * height, z + 0.5))
			for thing: Array in THINGS[storey]:
				_put(room, thing[0], Vector3(thing[1] + 0.5, storey * height, thing[2] + 0.5), thing[3])
			# The thickness of a wall is not decided (#235); one cell stands in for it here.
			for x in 9:
				_box(room, Vector3(x, storey * height, 0.12), Vector3(x + 1, (storey + 1) * height - 0.002, 1.0), PLASTER)
			for z in 5:
				_box(room, Vector3(0.12, storey * height, z), Vector3(1.0, (storey + 1) * height - 0.002, z + 0.88 if z == 4 else z + 1.0), PLASTER.darkened(0.08))
		_put(room, "stairs_wood", Vector3(5.5, 0, 3.5))
		if inside == 1:
			for rail: Dictionary in facts.rails:
				_put(room, rail.id, Vector3(5.5 + rail.cell[0], height, 3.5 + rail.cell[1]), int(rail.turns))
		if inside < 2:
			_person(room, Vector3(4.5, inside * height, 2.5), 0.6)
		else:
			_person(room, Vector3(5.5, 0, 6.4), 0.4)
		await _shoot(["inside_ground", "inside_upper", "outside"][inside], Vector3(4.5, 0.6 + 0.6 * inside, 2.5), 19.0, 35.0)
		room.queue_free()
		await process_frame
