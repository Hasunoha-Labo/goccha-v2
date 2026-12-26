extends SceneTree
## Offscreen pictures of plants (tools/art/plants) on the game's own ground beside the hero, today's
## pine and grass and a house, under its light and camera (v1_look/kit.gd, daylight.gd,
## free_camera.gd). Nothing here is part of the game.
##
##   just plants-sheet build/plants/<name> [<id>]... [--<option>=<value>]...
##
## Without a scene it writes <id>.png for the named plants or all: every shape beside the hero, on
## the left as the game opens, on the right close up; and <id>_looks.png with its colours and
## seasons. Options:
##   --scene=<name>,...   scenes instead: each (these portraits), garden (every plant together), wood, meadow (each once as the
##                    game draws it today and once with these plants, with what both cost; the meadow
##                    with more and more of them), field (the named crops, each on a field of its own and
##                    then side by side, with what they cost), lying (how much of what lies on the ground
##                    each low plant hides, against today's grass), switch (whether the change to the far form can be
##                    seen: every shape in every look near above and far below, as from where the game changes them, and
##                    for each the change against the one half a pixel's move of the camera makes, from the worst of
##                    sixteen sides, and from there at three other distances: below 1 where the list has the far form begin it is lost in walking. Run it by hand for new fine plants; no check asks it. The
##                    capture ends after 300 s: name some ten plants at a time), cover
##                    (the hero behind what hides them), slope, ruin, line (the named
##                    plants at the distance of play in rows, with the hero and a house, and again as
##                    black outlines), sway (frames of a film of some of every build in the wind and of
##                    a field of wheat from its edge; it needs a fixed rate, so it is run as
##                    bash tools/offscreen/run.sh <out> res://plants/tests/plants_sheet.gd --fixed-fps 30 -- --scene=sway
##                    and then tools/offscreen/frames_to_video.sh <out>/frames <film>.mp4 30 600).
##   --minute=<0..1439>   the time of day, noon without it.
##   --turn=<deg>     turns the camera from the side the game opens on.

const Daylight := preload("res://explore/daylight.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Plants := preload("res://plants/plants.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CaveLook := preload("res://explore/cave/cave_look.gd")
const Below := preload("res://explore/tests/below_world.gd")
const Stage := preload("res://plants/tests/plants_stage.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const PERSON := preload("res://actor/protagonist_figure.tscn")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const OUT := "/out"
const SCENES := ["each", "garden", "wood", "meadow", "cover", "slope", "ruin", "line", "field", "lying", "sway", "switch"]
## How the scene switch looks at each plant: how steeply and how many ways round.
const TILTS := [FreeCamera.QUARTER_PITCH, 22.0]
const ROUNDS := 8

var minute := 12 * 60
var turn := 0.0
var scene := ""
var scenes: Array = ["each"]
var wanted: Array = []
var _camera := Camera3D.new()
var _light: Daylight
var _label := Label.new()
var _failure := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var wrong := _arguments()
	if wrong != "":
		push_error(wrong)
		quit(1)
		return
	_label.add_theme_font_override("font", FONT)
	_label.add_theme_font_size_override("font_size", 22)
	_label.add_theme_constant_override("outline_size", 7)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.position = Vector2(14, 8)
	root.add_child(_label)
	# The room below ground brings its own light and camera.
	if "ruin" in scenes:
		await _ruin()
	if scenes != ["ruin"]:
		_light = Daylight.new()
		root.add_child(_light)
		root.add_child(_light.sun)
		_light._apply(Daylight.look(minute, false))
		_camera.fov = 26.0
		_camera.near = 0.3
		root.add_child(_camera)
		_camera.make_current()
		for each: String in scenes:
			scene = each
			match scene:
				"each":
					for id: String in wanted:
						await _portrait(id)
				"cover":
					await _cover()
				"slope":
					await _slope()
				"line":
					await _line()
				"garden":
					await _garden()
				"field":
					await _field()
				"lying":
					await _lying()
				"sway":
					await _sway()
				"switch":
					await _switch()
				"wood", "meadow":
					await _many()
		_light.lamp.free()
		for node: Node in [_light, _light.sun, _camera]:
			node.queue_free()
	else:
		_camera.free()
	await process_frame
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	print("GOCCHA_PLANTS_SHEET_OK")
	quit()


func _arguments() -> String:
	for argument in OS.get_cmdline_user_args():
		var value := argument.get_slice("=", 1)
		match argument.get_slice("=", 0):
			"--capture":
				pass
			"--minute":
				minute = value.to_int()
			"--turn":
				turn = value.to_float()
			"--scene":
				scenes = Array(value.split(","))
				for each: String in scenes:
					if each not in SCENES:
						return "no scene %s; there are %s" % [each, SCENES]
			_:
				if Plants.row(argument).is_empty():
					return "no plant and no option is called %s" % argument
				wanted.append(argument)
	if wanted.is_empty():
		wanted = Plants.ids()
	return ""


## Looks at `subject` from the game's angle, from `distance` away.
func look(subject: Vector3, distance: float, pitch := FreeCamera.QUARTER_PITCH, round_ := 0.0) -> void:
	_camera.basis = Basis.from_euler(Vector3(deg_to_rad(-pitch), deg_to_rad(FreeCamera.QUARTER_YAW + turn + round_), 0.0))
	_camera.position = subject + _camera.basis.z * distance


func shoot(path := "") -> Image:
	for i in 3:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if path != "" and image.save_png(OUT + path) != OK:
		_failure = "could not write %s" % path
	return image


func person(parent: Node3D, at: Vector3, heading: float) -> Node3D:
	var figure: Node3D = PERSON.instantiate()
	figure.auto_advance = false
	parent.add_child(figure)
	figure.teleport(at, heading)
	figure.advance(1.0 / 60.0)
	return figure


func put(parent: Node3D, mesh: Mesh, at: Vector3, yaw := 0.0, sways := false) -> MeshInstance3D:
	var body := MeshInstance3D.new()
	body.mesh = mesh
	body.position = at
	body.rotation.y = yaw
	# Still but in a film, so that a take can be taken again.
	if not sways:
		body.material_override = Plants.still(mesh)
	parent.add_child(body)
	return body


## Everything a plant can be, as [shape, colour, season].
static func looks(id: String) -> Array:
	var row := Plants.row(id)
	var full := Plants.shapes(id, "grown") + Plants.shapes(id, "ripe")
	var first: String = full[0] if not full.is_empty() else row.shapes[-1].id
	var all := []
	for colour: String in row.colours:
		all.append([first, colour, ""])
	for season: String in row.seasons:
		all.append([first, "", season])
	return all


func _portrait(id: String) -> void:
	var row := Plants.row(id)
	var shown := []
	for shape: String in Plants.shapes(id):
		shown.append([shape, "", ""])
	await _row_of(id, shown, "/%s.png" % id)
	if not looks(id).is_empty():
		await _row_of(id, looks(id), "/%s_looks.png" % id)


## The hero, then `shown` in a line across the picture, then today's pine; twice, side by side.
func _row_of(id: String, shown: Array, path: String) -> void:
	var row := Plants.row(id)
	var stand := Node3D.new()
	root.add_child(stand)
	var right := Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.RIGHT
	var middle := Vector3(12.0, 0.3, 12.0)
	var wall: bool = row.mount in ["wall", "ledge"]
	var widths := []
	var tall := 0.9
	for entry: Array in shown:
		var said: Dictionary = row.shapes.filter(func(s: Dictionary) -> bool: return s.id == entry[0])[0]
		widths.append(1.0 if wall else maxf(0.55, said.box.max[0] - said.box.min[0] + 0.15))
		tall = maxf(tall, said.height)
	var total := 0.6
	for width: float in widths:
		total += width
	total += 0.9
	var at := -total * 0.5 + 0.2
	stand.add_child(Stage.land(Stage.plain(24, row, total * 0.5 - 0.7 if row.mount == "water" else 1e6), _light))
	# Walls stand square to the map, so a line of them runs along x and is seen from its front.
	var along := Vector3.RIGHT if wall else right
	var facing := deg_to_rad(FreeCamera.QUARTER_YAW)
	person(stand, middle + along * at + (Vector3.BACK * 0.35 if wall else Vector3.ZERO), 0.0 if wall else facing)
	at += 0.4
	for i in shown.size():
		var entry: Array = shown[i]
		at += widths[i] * 0.5
		var spot := middle + along * at + Vector3.UP * (Stage.level(row) - middle.y)
		var mesh := Plants.mesh(id, entry[0], entry[1], entry[2])
		if wall:
			spot = Vector3(floorf(spot.x) + 0.5, 0.3, 12.0)
			Stage.wall(stand, spot, i % 2 == 1 and "house" in row.on)
			put(stand, mesh, spot + (Stage.LEDGE if row.mount == "ledge" else Vector3.ZERO))
		else:
			put(stand, mesh, spot, facing)
		at += widths[i] * 0.5
	put(stand, Kit.Vegetation.pine(0), middle + along * (at + 0.45), 0.4)
	var names := shown.map(func(e: Array) -> String: return _said(row, e))
	_label.text = "%s  %s" % [row.name_ja, " / ".join(names)]
	var centre := middle + Vector3.UP * tall * 0.42
	var turned := 45.0 if wall else 0.0
	look(middle + Vector3.UP * 0.35, FreeCamera.QUARTER_DISTANCE, FreeCamera.QUARTER_PITCH, turned)
	var far := await shoot()
	_label.text = ""
	look(centre, maxf(maxf(total * 0.62, tall * 1.15) / tan(deg_to_rad(13.0)) * 0.62, 3.2), 24.0, turned)
	var near := await shoot()
	var size := far.get_size()
	var both := Image.create(size.x * 2, size.y, false, far.get_format())
	both.blit_rect(far, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
	both.blit_rect(near, Rect2i(Vector2i.ZERO, size), Vector2i(size.x, 0))
	if both.save_png(OUT + path) != OK:
		_failure = "could not write %s" % path
	print("shown %s: %s" % [path, names])
	stand.queue_free()
	await process_frame


static func _said(row: Dictionary, entry: Array) -> String:
	if entry[1] != "":
		return row.colours[entry[1]]
	if entry[2] != "":
		return Plants.catalog().seasons[entry[2]]
	for shape: Dictionary in row.shapes:
		if shape.id == entry[0]:
			return "%s %dcm" % [shape.name_ja, roundi((shape.height if row.mount != "ledge" else shape.box.max[1] - shape.box.min[1]) * 100)]
	return ""


## A plant on `land`, standing or lying as its mount says.
func plant(parent: Node3D, land: Dictionary, cell: Vector2i, id: String, shape: String, yaw := 0.0, colour := "", season := "") -> void:
	var on: String = land.ground_names[land.ground[cell.y * land.size.x + cell.x]]
	if on not in Plants.row(id).on:
		_failure = "%s was put on %s at %s" % [id, on, cell]
	var spot := Stage.spot(land, cell)
	var body := put(parent, Plants.mesh(id, shape, colour, season), spot[0] + Vector3.UP * (Stage.level(Plants.row(id)) - Stage.STEP))
	var turned := Basis(Vector3.UP, yaw)
	body.basis = Basis(Quaternion(Vector3.UP, spot[1])) * turned if Plants.row(id).mount == "turf" else turned


## Every plant in one piece of country: a stream, a hill, a field, a garden wall and a house.
func _garden() -> void:
	var stand := Node3D.new()
	root.add_child(stand)
	var ground := func(x: int, z: int) -> Array:
		var stream := absf(x - 8.5 - 1.3 * sin(z * 0.45))
		if stream < 1.5:
			return ["water", false]
		if x >= 15 and x < 19 and z >= 15 and z < 18:
			return ["dirt", false]
		if x >= 20 and x < 23 and z >= 8 and z < 11:
			return ["dirt", false]
		return ["grass", Vector2i(x, z) in [Vector2i(13, 4), Vector2i(15, 3), Vector2i(5, 9), Vector2i(24, 14)]]
	var land := Stage.data(Vector2i(30, 30), ground, func(x: int, z: int) -> int:
		return 1 if absf(x - 8.5 - 1.3 * sin(z * 0.45)) < 2.3 else 3 if z < 7 and x > 11 else 2 if z < 8 and x > 10 else 1)
	stand.add_child(Stage.land(land, _light))
	for entry: Array in [
		["great_camphor", "elder", 16, 9], ["oak", "round", 12, 5], ["oak", "wide", 20, 5], ["oak", "tall", 18, 3], ["oak", "sapling", 13, 7],
		["oak", "round", 5, 13, "", "autumn"], ["oak", "tall", 4, 11, "", "spring"],
		["hydrangea", "round", 21, 15, "blue"], ["hydrangea", "loose", 21, 16, "rose"], ["hydrangea", "round", 21, 17, "white"], ["hydrangea", "small", 20, 14, "blue"],
		["shade_fern", "open", 12, 9], ["shade_fern", "tall", 13, 10], ["shade_fern", "open", 19, 8], ["shade_fern", "small", 14, 7],
		["cattail", "dense", 7, 13], ["cattail", "thin", 8, 12], ["cattail", "dense", 10, 15], ["cattail", "shoots", 10, 19], ["cattail", "dense", 8, 20],
		["water_lily", "raft", 9, 16], ["water_lily", "pair", 9, 18, "white"], ["water_lily", "pads", 10, 17], ["water_lily", "raft", 9, 14, "gold"],
		["column_cactus", "armed", 21, 9], ["column_cactus", "single", 22, 8], ["column_cactus", "pups", 20, 10],
	]:
		plant(stand, land, Vector2i(entry[2], entry[3]), entry[0], entry[1], entry[2] * 1.3 if entry[0] != "column_cactus" else -0.6,
				entry[4] if entry.size() > 4 else "", entry[5] if entry.size() > 5 else "")
	for x in range(15, 19):
		for z in range(15, 18):
			plant(stand, land, Vector2i(x, z), "wheat", ["ripe", "ripe", "tall", "sprout"][x - 15])
	for i in 26:
		var cell := Vector2i(11 + (i * 7) % 6, 12 + (i * 5) % 9)
		if land.ground[cell.y * 30 + cell.x] == 0:
			plant(stand, land, cell, "poppy", ["three", "pair"][i % 2], i * 1.1, ["red", "red", "apricot", "white"][i % 4])
	for i in 3:
		var at := Vector3(23.5 + i, 0.3, 18.0)
		Stage.wall(stand, at)
		put(stand, Plants.mesh("ruin_ivy", ["corner", "full", "start"][i]), at) if i != 1 else put(stand, Plants.mesh("bell_trailer", "curtain"), at + Stage.LEDGE)
	Stage.wall(stand, Vector3(24.5, 0.3, 12.0), true)
	put(stand, Plants.mesh("ruin_ivy", "corner"), Vector3(24.5, 0.3, 12.0))
	for i in 2:
		put(stand, Plants.mesh("lamp_wort", ["three", "one"][i]), Vector3(23.4 + i * 2.1, 0.3, 18.6), 0.5)
	person(stand, Vector3(13.6, 0.3, 14.2), deg_to_rad(FreeCamera.QUARTER_YAW))
	look(Vector3(15.5, 0.6, 12.5), 27.0)
	await shoot("/garden.png")
	look(Vector3(13.0, 0.65, 14.0), FreeCamera.QUARTER_DISTANCE)
	await shoot("/garden_as_the_game_opens.png")
	cost("garden")
	look(Vector3(22.5, 0.65, 15.5), 12.0, 30.0, 20.0)
	await shoot("/garden_wall.png")
	look(Vector3(8.5, 0.5, 15.5), 9.0, 30.0)
	await shoot("/garden_stream.png")
	stand.queue_free()
	await process_frame


## The same land as the game draws it today and with these plants, and what each costs to draw. A
## meadow is drawn with ever more of its plants, for what one more costs.
func _many() -> void:
	var wood := scene == "wood"
	var tree := func(x: int, z: int) -> Array:
		return ["grass", wood and (x * 7 + z * 13 + (x * z) % 5) % 3 == 0 and Vector2(x - 32, z - 32).length() > 1.6]
	var level := func(x: int, z: int) -> int: return 1 + int(sin(x * 0.21) + cos(z * 0.17) > 1.1)
	var land := Stage.data(Vector2i(66, 66), tree, level)
	var bare := Stage.data(Vector2i(66, 66), func(_x: int, _z: int) -> Array: return ["grass", false], level)
	var low := [] if wood else _low()
	var steps := [-1, 0] if wood else [-1, 1, 2, 4, 8, 16, 32].filter(func(n: int) -> bool: return n < low.size()) + [low.size()]
	for step: int in steps:
		var kind: String = "today" if step < 0 else "plants"
		var shown: bool = step in [steps[0], steps[-1]]
		var stand := Node3D.new()
		root.add_child(stand)
		for corner: Vector2i in [Vector2i(1, 1), Vector2i(33, 1), Vector2i(1, 33), Vector2i(33, 33)]:
			var bounds := Rect2i(corner, Vector2i(32, 32))
			stand.add_child(Kit.chunk(land if kind == "today" else bare, bounds))
			if kind == "plants" and wood:
				_fill(stand, land, bounds)
			elif kind == "plants":
				_drifts(stand, land, bounds, low.slice(0, step))
		var here: Vector3 = Stage.spot(land, Vector2i(32, 32))[0]
		person(stand, here, deg_to_rad(FreeCamera.QUARTER_YAW))
		look(here + Vector3.UP * 0.35, FreeCamera.QUARTER_DISTANCE)
		await shoot("/%s_%s.png" % [scene, kind] if shown else "")
		cost("%s %s" % [scene, kind if wood or step < 0 else "%d looks" % step])
		if shown:
			look(here + Vector3.UP * 0.35, 6.0, 20.0)
			await shoot("/%s_%s_near.png" % [scene, kind])
		if shown and not wood:
			# What lies there lies in the middle of its cell, as the plants stand.
			for i in LYING.size():
				var under: Array = Stage.spot(land, Vector2i(32, 32) + [Vector2i(1, -1), Vector2i(-1, 1), Vector2i(2, 0), Vector2i(0, 2), Vector2i(1, 1)][i])
				var thing := lying(LYING[i])
				thing.position = under[0]
				stand.add_child(thing)
			look(here + Vector3.UP * 0.35, FreeCamera.QUARTER_DISTANCE)
			await shoot("/%s_%s_lying.png" % [scene, kind])
		stand.queue_free()
		await process_frame


## What the view just drawn cost.
func cost(what: String) -> void:
	var told := []
	for pass_: int in [Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_TYPE_SHADOW]:
		for of: int in [Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME]:
			told.append(root.get_render_info(pass_, of))
	var paints := {}
	for node: Node in root.find_children("*", "GeometryInstance3D", true, false):
		var mesh: Mesh = node.mesh if node is MeshInstance3D else node.multimesh.mesh if node is MultiMeshInstance3D and node.multimesh else null
		for surface in mesh.get_surface_count() if mesh else 0:
			var paint: Material = node.material_override if node.material_override else mesh.surface_get_material(surface)
			if paint is ShaderMaterial and paint.shader.resource_path.begins_with("res://plants/"):
				paints[paint] = true
	print("cost %s: seen %d draws %d primitives, shadow %d draws %d primitives, %d materials of plants" % ([what] + told + [paints.size()]))


## The grown shapes of the wanted plants that stand on grass and are no trees, as [id, shape,
## colour]: first one of each plant, then its other colours, then its other shapes.
func _low() -> Array:
	var turns: Array[Array] = [[], [], []]
	for id: String in wanted:
		var row := Plants.row(id)
		if row.kind == "tree" or row.mount not in ["ground", "turf"] or "grass" not in row.on:
			continue
		var grown: Array = Plants.shapes(id, "grown")
		if grown.is_empty():
			grown = [row.shapes[-1].id]
		turns[0].append([id, grown[0], ""])
		for colour: String in row.colours:
			turns[1].append([id, grown[0], colour])
		for shape: String in grown.slice(1):
			turns[2].append([id, shape, ""])
	return turns[0] + turns[1] + turns[2]


## A meadow of `low`: plants keep to drifts, thick in the middle and mixed at the edges, with
## today's grass between.
func _drifts(stand: Node3D, land: Dictionary, bounds: Rect2i, low: Array) -> void:
	var places := {}
	for z in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var roll := hash(Vector2i(x, z)) & 0x7fffffff
			if (roll >> 11) % 5 >= 2:
				continue
			var drift := Vector2i(floori((x + (roll >> 3) % 4) / 4.0), floori((z + (roll >> 19) % 4) / 4.0))
			var one: Array = low[(hash(drift) & 0x7fffffff) % low.size()]
			var spot := Stage.spot(land, Vector2i(x, z))
			var turned := Basis(Vector3.UP, (roll % 157) * 0.04)
			if Plants.row(one[0]).mount == "turf":
				turned = Basis(Quaternion(Vector3.UP, spot[1])) * turned
			places.get_or_add(Plants.mesh(one[0], one[1], one[2]), []).append(Transform3D(turned, spot[0]))
	for mesh: Mesh in places:
		Stage.batch(stand, mesh, places[mesh])


## One batch a shape in a square of 32 cells. A wood has a tree where the land has one, of all the
## wanted trees that fit one cell of dry land, those that stand few at one place in twenty, and ferns
## between.
func _fill(stand: Node3D, land: Dictionary, bounds: Rect2i) -> void:
	var places := {}
	var trees := {"wood": [], "few": []}
	for id: String in wanted:
		var row := Plants.row(id)
		if row.kind == "tree" and row.mount == "ground" and row.shapes[0].cells == 1:
			trees[row.stand].append_array(row.shapes.map(func(e: Dictionary) -> Array: return [id, e.id]))
	if trees.wood.is_empty():
		trees.wood.append(["oak", "round"])
	for z in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			var roll := hash(Vector2i(x, z)) & 0x7fffffff
			var spot := Stage.spot(land, Vector2i(x, z))
			var pose := Transform3D(Basis(Vector3.UP, (roll % 157) * 0.04), spot[0])
			var laid := Transform3D(Basis(Quaternion(Vector3.UP, spot[1])) * pose.basis, spot[0])
			if land.natural[z * land.size.x + x] == 1:
				var of: Array = trees.few if (roll >> 17) % 20 == 0 and trees.few else trees.wood
				var one: Array = of[(roll >> 5) % of.size()]
				places.get_or_add(Plants.mesh(one[0], one[1]), []).append(pose)
			elif (roll >> 8) % 5 == 0:
				places.get_or_add(Plants.mesh("shade_fern", ["open", "tall"][roll % 2]), []).append(laid)
	for mesh: Mesh in places:
		Stage.batch(stand, mesh, places[mesh])


## A field of twelve cells by eight beside a house: of each named crop alone, then of all in strips.
func _field() -> void:
	var crops := wanted.filter(func(id: String) -> bool: return Plants.row(id).kind == "crop")
	var sown := Rect2i(11, 12, 12, 8)
	for n in crops.size() + 1:
		var strips: Array = crops if n == crops.size() else [crops[n]]
		if n == 1 and crops.size() == 1:
			break
		var of := func(cell: Vector2i) -> String:
			return strips[(cell.x - sown.position.x) * strips.size() / sown.size.x] if sown.has_point(cell) else ""
		var land := Stage.data(Vector2i(34, 34), func(x: int, z: int) -> Array:
			var id: String = of.call(Vector2i(x, z))
			return ["grass" if id == "" else Plants.row(id).on[0], false], func(_x: int, _z: int) -> int: return 1)
		var stand := Node3D.new()
		root.add_child(stand)
		stand.add_child(Stage.land(land, _light))
		put(stand, Kit.feature_mesh({"feature": "house", "corners": Vector4i.ZERO}, 0), Vector3(12, 0.3, 9))
		person(stand, Vector3(17.5, 0.3, 21.0), deg_to_rad(FreeCamera.QUARTER_YAW))
		var middle := Vector3(17.0, 0.5, 17.5)
		look(middle, FreeCamera.QUARTER_DISTANCE)
		await shoot()
		cost("field bare")
		var places := {}
		for z in range(sown.position.y, sown.end.y):
			for x in range(sown.position.x, sown.end.x):
				var id: String = of.call(Vector2i(x, z))
				# What is out of the ground again stands in no field.
				var full: Array = Plants.shapes(id, "ripe").filter(func(s: String) -> bool: return s != "pulled")
				if full.is_empty():
					full = Plants.shapes(id, "grown")
				var roll := hash(Vector2i(x, z)) & 0x7fffffff
				var turned := Basis(Vector3.UP, 0.0 if Plants.row(id).rows else (roll % 4) * PI * 0.5)
				places.get_or_add(Plants.mesh(id, full[(roll >> 6) % full.size()]), []).append(Transform3D(turned, Vector3(x + 0.5, 0.3, z + 0.5)))
		for mesh: Mesh in places:
			Stage.batch(stand, mesh, places[mesh])
		var called: String = "all" if strips.size() > 1 else strips[0]
		await shoot("/field_%s.png" % called)
		cost("field %s, %d looks" % [called, places.size()])
		stand.queue_free()
		await process_frame


func _switch() -> void:
	_label.text = ""
	var across := Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.RIGHT
	for id: String in wanted:
		if not Plants.row(id).fine:
			continue
		var middle := Vector3(30.0, Stage.level(Plants.row(id)), 30.0)
		for shape: String in Plants.shapes(id):
			var stand := Node3D.new()
			root.add_child(stand)
			stand.add_child(Stage.land(Stage.plain(60, Plants.row(id)), _light))
			var all := [["", ""]]
			for colour: String in Plants.row(id).colours:
				all.append([colour, ""])
			for season: String in Plants.row(id).seasons:
				all.append(["", season])
			var pairs := []
			var spots := []
			for i in all.size():
				# In two rows, so that the widest plant with the most looks stands within the picture.
				var spot := middle + across * (i / 2 - (all.size() - 1) / 4.0) * 4.0 + across.rotated(Vector3.UP, -PI / 2) * (i % 2 - 0.5) * 6.0
				spots.append(spot)
				pairs.append([false, true].map(func(far: bool) -> Node3D: return put(stand, Plants.mesh(id, shape, all[i][0], all[i][1], far), spot)))
			var worst := []
			# From every side where the forms change; nearer and further from the side that was worst there.
			var views := range(TILTS.size() * ROUNDS)
			for away: float in [Plants.far_from(), 32.0, 40.0, 64.0]:
				var takes := []
				var found := [0.0, "", 0]
				for view: int in views:
					# The plants turn, not the camera: so none comes to stand before another.
					var tilt: float = TILTS[view / ROUNDS]
					var facing := Basis(Vector3.UP, TAU * (view % ROUNDS) / ROUNDS)
					var seen := []
					for take: Array in [[false, 0.0], [true, 0.0], [false, 0.5]]:
						for pair: Array in pairs:
							pair[0].visible = not take[0]
							pair[1].visible = take[0]
							pair[0].basis = facing
							pair[1].basis = facing
						look(middle, away, tilt)
						_camera.position += (_camera.basis.x + _camera.basis.y) * take[1] * 2.0 * away * tan(deg_to_rad(_camera.fov * 0.5)) / root.size.y
						seen.append(await shoot())
					look(middle, away, tilt)
					for i in all.size():
						var size := Plants.mesh(id, shape, all[i][0], all[i][1]).get_aabb()
						if size.has_volume():
							var box := Rect2(_camera.unproject_position(spots[i] + facing * size.get_endpoint(0)), Vector2.ZERO)
							for k in 8:
								box = box.expand(_camera.unproject_position(spots[i] + facing * size.get_endpoint(k)))
							var near := _soft(seen[0], box)
							var moved: float = near.compute_image_metrics(_soft(seen[2], box), false).mean
							var change: float = near.compute_image_metrics(_soft(seen[1], box), false).mean / maxf(moved, 0.001)
							if change > found[0]:
								found = [change, " ".join(all[i].filter(func(name: String) -> bool: return name != "") + ["%d round, %d up" % [360 * (view % ROUNDS) / ROUNDS, tilt]]), view]
								takes = seen
				worst.append("%d m %.2f %s" % [away, found[0], found[1]])
				views = [found[2]]
				if away == Plants.far_from() and not takes.is_empty():
					var size := Vector2i(root.size.x, root.size.y / 2)
					var both := Image.create(size.x, size.y * 2, false, takes[0].get_format())
					for k in 2:
						both.blit_rect(takes[k], Rect2i(Vector2i(0, size.y / 2), size), Vector2i(0, size.y * k))
					if both.save_png("%s/switch_%s_%s.png" % [OUT, id, shape]) != OK:
						_failure = "could not write switch_%s_%s" % [id, shape]
			print("switch %s %s, the look and the side that change most: %s" % [id, shape, ", ".join(worst)])
			stand.queue_free()
			await process_frame


## A part of a picture at half its size: every four pixels as one, as an eye takes in what is this small.
static func _soft(image: Image, box: Rect2) -> Image:
	var part := image.get_region(Rect2i(Vector2i(box.position), Vector2i(box.size) / 2 * 2 + Vector2i(2, 2)))
	part.convert(Image.FORMAT_RGB8)
	part.resize(part.get_width() / 2, part.get_height() / 2, Image.INTERPOLATE_BILINEAR)
	return part


## Each stop of the film in the wind: what it shows, the ground, and [plant, shape, room in metres].
const SWAYING := [
	["花", "grass", [["poppy", "three", 0.8], ["bellflower", "three", 0.7], ["lupin", "pair", 0.8], ["lily", "three", 0.9], ["dandelion", "clock", 0.6], ["healing_herb", "full", 0.8], ["sunflower", "tall", 0.9]]],
	["草とシダ", "grass", [["silver_grass", "full", 1.2], ["sedge_tussock", "tall", 1.0], ["shade_fern", "tall", 0.9], ["tree_fern", "tall", 1.5], ["bamboo", "dense", 1.2]]],
	["蔓", "wall", [["bell_trailer", "curtain", 1.0], ["bell_trailer", "few", 1.0], ["morning_glory", "tent", 1.0], ["bean_trellis", "full", 1.0], ["wisteria", "old", 1.6]]],
	["低木と木", "grass", [["hydrangea", "round", 1.0], ["rose_bush", "full", 1.0], ["bramble", "thicket", 1.0], ["juniper", "leaning", 1.0], ["weeping_willow", "broad", 1.6]]],
	["水辺", "water", [["reed_bed", "dense", 1.0], ["cattail", "dense", 1.0], ["lotus", "full", 1.1], ["rice", "ripe", 1.0], ["water_lily", "raft", 1.0]]],
]
const STOP_FRAMES := 100


## A film of what the wind does: a line of every build beside the hero, then a field of wheat over its edge.
func _sway() -> void:
	DirAccess.make_dir_recursive_absolute(OUT + "/frames")
	var facing := deg_to_rad(FreeCamera.QUARTER_YAW)
	var right := Basis(Vector3.UP, facing) * Vector3.RIGHT
	var saved := 0
	for stop: Array in SWAYING + [["麦の畑", "dirt", []]]:
		var stand := Node3D.new()
		root.add_child(stand)
		var walled: bool = stop[1] == "wall"
		var land := Stage.data(Vector2i(32, 32), func(x: int, z: int) -> Array:
			if stop[1] == "water" and absi(x - z) < 4:
				return ["water", false]
			return ["dirt" if stop[1] == "dirt" and x >= 12 and x < 20 and z >= 10 and z < 16 else "stone" if walled else "grass", false],
			func(_x: int, _z: int) -> int: return 1)
		stand.add_child(Stage.land(land, _light))
		var middle := Vector3(16.0, 0.3, 16.0)
		var along := Vector3.RIGHT if walled else right
		var total := 0.6
		for one: Array in stop[2]:
			total += one[2]
		var at := -total * 0.5
		var figure: Node3D
		if stop[1] == "dirt":
			figure = person(stand, Vector3(16.6, 0.3, 16.9), facing)
			var places := {}
			for x in range(12, 20):
				for z in range(10, 16):
					places.get_or_add(Plants.mesh("wheat", "ripe"), []).append(Transform3D(Basis(Vector3.UP, (hash(Vector2i(x, z)) % 4) * PI * 0.5), Vector3(x + 0.5, 0.3, z + 0.5)))
			for mesh: Mesh in places:
				Stage.batch(stand, mesh, places[mesh])
			look(Vector3(16.4, 0.6, 15.2), 9.5)
		else:
			figure = person(stand, middle + along * (at + 0.2) + (Vector3.BACK * 0.4 if walled else -right.cross(Vector3.UP) * (3.0 if stop[1] == "water" else 0.0)), 0.0 if walled else facing)
			at += 0.6
			for one: Array in stop[2]:
				at += one[2] * 0.5
				var spot := middle + along * at
				var ledge: bool = Plants.row(one[0]).mount == "ledge"
				if ledge:
					Stage.wall(stand, spot)
				put(stand, Plants.mesh(one[0], one[1]), spot + (Stage.LEDGE if ledge else Vector3.ZERO), 0.0 if walled else facing, true)
				at += one[2] * 0.5
			look(middle + Vector3.UP * 0.7, 9.0, 26.0, 45.0 if walled else 0.0)
		_label.text = stop[0]
		for i in STOP_FRAMES + 3:
			Plants.set_wind_time(float(i) / 30.0)
			figure.advance(1.0 / 30.0)
			await RenderingServer.frame_post_draw
			if i >= 3:
				saved += 1
				if root.get_texture().get_image().save_png(OUT + "/frames/frame_%04d.png" % saved) != OK:
					_failure = "could not write a frame"
		stand.queue_free()
		await process_frame
	Plants.set_wind_time(0.0)
	print("video frames: %d at 30 fps" % saved)


## What an item or a small creature looks like where it lies: the bat, felled, is the smallest body.
const LYING := ["silver_ring", "salve", "leather_scrap", "sword", "cave_bat"]


static func lying(what: String) -> Node3D:
	var held := Node3D.new()
	if Bodies.ROWS.has(what):
		var row: Dictionary = Bodies.ROWS[what]
		var body: Node3D = (load(row.glb) as PackedScene).instantiate()
		body.scale = Vector3.ONE * float(row.size)
		held.add_child(body)
		var box := AABB()
		for part: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
			var at := Transform3D.IDENTITY
			var node: Node = part
			while node != held:
				at = (node as Node3D).transform * at if node is Node3D else at
				node = node.get_parent()
			box = (at * part.get_aabb()) if box.size == Vector3.ZERO else box.merge(at * part.get_aabb())
		# On its back, with its middle at the height the game lays it.
		body.position = -box.get_center()
		var over := Node3D.new()
		held.remove_child(body)
		over.add_child(body)
		over.rotation.x = PI
		over.position.y = row.lies
		held.add_child(over)
		return held
	var model := ItemLook.mesh(what, "")
	var item := MeshInstance3D.new()
	item.mesh = model
	item.transform = ItemLook.resting(model)
	held.add_child(item)
	return held


## How much of each thing lying in the middle of its cell stays in view, from the side the game
## opens on: the least and the mean of a plant's four quarter turns in the same cell, and with one in
## the cell right before it. Things are white and all else black, from so far off that every cell
## is seen at one angle. Today's grass first.
func _lying() -> void:
	var kinds := [["", 0], ["", 1], ["", 2]]
	for id: String in wanted:
		var row := Plants.row(id)
		if row.kind != "tree" and row.mount in ["ground", "turf"]:
			for shape: Dictionary in row.shapes:
				kinds.append([id, shape.id])
	_camera.environment = Environment.new()
	_camera.environment.background_mode = Environment.BG_COLOR
	_camera.environment.background_color = Color.BLACK
	var fov := _camera.fov
	_camera.fov = 3.0
	_camera.far = 400.0
	const ACROSS := 4
	const APART := 2.6
	var bright := StandardMaterial3D.new()
	bright.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bright.albedo_color = Color.WHITE
	var toward := Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.BACK
	var right := Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.RIGHT
	var before := Vector3(signf(toward.x), 0, signf(toward.z))
	_label.text = ""
	for from in range(0, kinds.size(), ACROSS):
		var shown := kinds.slice(from, from + ACROSS)
		var counts := []
		for take in 6:
			var stand := Node3D.new()
			root.add_child(stand)
			for i in shown.size() * LYING.size():
				var at := right * (i / LYING.size() - 1.5) * APART + toward * (i % LYING.size() - 2) * APART * 1.4
				var thing := lying(LYING[i % LYING.size()])
				thing.position = at
				stand.add_child(thing)
				for part: MeshInstance3D in thing.find_children("*", "MeshInstance3D", true, false):
					part.material_override = bright
				var one: Array = shown[i / LYING.size()]
				if take > 0:
					var mesh: Mesh = Kit.Vegetation.meadow(one[1]) if one[0] == "" else Plants.mesh(one[0], one[1])
					_blacken(put(stand, mesh, at + (before if take == 5 else Vector3.ZERO), take * PI * 0.5))
			look(Vector3.ZERO, 300.0)
			var image := await shoot()
			var seen := []
			for i in shown.size() * LYING.size():
				var at := right * (i / LYING.size() - 1.5) * APART + toward * (i % LYING.size() - 2) * APART * 1.4
				var middle := Vector2i(_camera.unproject_position(at))
				var half := int(_camera.unproject_position(at + right * 0.5).x - middle.x)
				var lit := 0.0
				for y in range(maxi(0, middle.y - half), mini(image.get_height(), middle.y + half)):
					for x in range(maxi(0, middle.x - half), mini(image.get_width(), middle.x + half)):
						lit += image.get_pixel(x, y).r
				seen.append(lit)
			counts.append(seen)
			stand.queue_free()
			await process_frame
		for k in shown.size():
			var told := [[], [], []]
			for i in LYING.size():
				var at: int = k * LYING.size() + i
				var whole: float = counts[0][at]
				if whole < 4.0:
					_failure = "%s is not in the picture" % LYING[i]
				var turns := range(1, 5).map(func(take: int) -> float: return 100.0 * counts[take][at] / maxf(whole, 1.0))
				told[0].append(roundi(turns.min()))
				told[1].append(roundi((turns[0] + turns[1] + turns[2] + turns[3]) * 0.25))
				told[2].append(roundi(100.0 * counts[5][at] / maxf(whole, 1.0)))
			print("in view of %s %s: least %s, mean %s, one cell behind %s" % ([shown[k][0] if shown[k][0] != "" else "todays_grass", shown[k][1]] + told))
	print("in view, in this order: %s" % [LYING])
	_camera.environment = null
	_camera.fov = fov


## The hero right behind what hides them, from the view the game opens with. Today's pine
## stands first.
func _cover() -> void:
	var tiles: Array[Image] = []
	var away := -(Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.BACK)
	var shown := [["", ""]]
	for id: String in wanted:
		for shape: Dictionary in Plants.row(id).shapes:
			if Plants.row(id).mount not in ["wall", "ledge"] and shape.height > 0.84:
				shown.append([id, shape.id])
				break
	for entry: Array in shown:
		var stand := Node3D.new()
		root.add_child(stand)
		var row := Plants.row(entry[0])
		var plain := {"mount": "ground", "on": ["grass"], "kind": "tree"} if row.is_empty() else row
		stand.add_child(Stage.land(Stage.plain(16, plain), _light))
		var at := Vector3(8.0, 0.3, 8.0)
		put(stand, Kit.Vegetation.pine(0) if row.is_empty() else Plants.mesh(entry[0], entry[1]), Vector3(at.x, Stage.level(plain), at.z))
		var gap := 0.75
		if not row.is_empty():
			gap = maxf(gap, Array(row.shapes[0].footprint).map(absf).max() + 0.6)
		person(stand, at + away * gap, deg_to_rad(FreeCamera.QUARTER_YAW))
		look(at + away * gap + Vector3.UP * 0.35, FreeCamera.QUARTER_DISTANCE)
		_label.text = ""
		var image := await shoot()
		tiles.append(image.get_region(Rect2i(image.get_size() / 2 - Vector2i(130, 170), Vector2i(260, 300))))
		stand.queue_free()
		await process_frame
	var sheet := Image.create(260 * shown.size(), 300, false, tiles[0].get_format())
	for i in tiles.size():
		sheet.blit_rect(tiles[i], Rect2i(0, 0, 260, 300), Vector2i(i * 260, 0))
	if sheet.save_png(OUT + "/cover.png") != OK:
		_failure = "could not write the cover sheet"
	print("cover, left to right: %s" % [shown])


## The first shape of each named plant as large as in play, a house and today's pine among them, and the same
## as outlines alone.
func _line() -> void:
	var right := Basis(Vector3.UP, deg_to_rad(FreeCamera.QUARTER_YAW)) * Vector3.RIGHT
	var rows := [[]]
	var wide := 2.2
	var room := 10.4
	for id: String in wanted:
		var said: Dictionary = Plants.row(id).shapes[0]
		var width := maxf(0.6, Vector2(said.box.max[0] - said.box.min[0], said.box.max[2] - said.box.min[2]).length() * 0.8 + 0.1)
		if wide + width > room:
			rows.append([])
			wide = 0.7
		rows[-1].append([id, width])
		wide += width
	var sheets: Array[Image] = []
	for n in rows.size():
		var stand := Node3D.new()
		root.add_child(stand)
		var middle := Vector3(16.0, 0.3, 16.0)
		var ground := Stage.land(Stage.plain(32, {"mount": "ground", "on": ["grass"]}), _light)
		stand.add_child(ground)
		var at := -room * 0.5
		var names := []
		if n == 0:
			var house := put(stand, Kit.feature_mesh({"feature": "house", "corners": Vector4i.ZERO}, 0), middle + right * (at + 0.55) - Vector3(0.5, 0, 0.5))
			house.name = "House"
			put(stand, Kit.Vegetation.pine(0), middle + right * (at + 1.55), 0.4)
			at += 2.0
		person(stand, middle + right * (at + 0.2), deg_to_rad(FreeCamera.QUARTER_YAW))
		at += 0.6
		for entry: Array in rows[n]:
			at += entry[1] * 0.5
			var under := Plants.row(entry[0])
			if under.mount == "water":
				var pool := MeshInstance3D.new()
				var disc := CylinderMesh.new()
				disc.top_radius = entry[1] * 0.5
				disc.bottom_radius = disc.top_radius
				disc.height = 0.02
				var paint := StandardMaterial3D.new()
				paint.albedo_color = Color("4f7f88")
				disc.material = paint
				pool.mesh = disc
				pool.position = middle + right * at
				pool.add_to_group("ground")
				stand.add_child(pool)
			put(stand, Plants.mesh(entry[0], under.shapes[0].id), middle + right * at, deg_to_rad(FreeCamera.QUARTER_YAW))
			at += entry[1] * 0.5
			names.append(under.name_ja)
		look(middle + Vector3.UP * 0.75, FreeCamera.QUARTER_DISTANCE)
		_label.text = "  ".join(names)
		var seen := await shoot()
		_label.text = ""
		ground.visible = false
		for pool: Node3D in get_nodes_in_group("ground"):
			pool.visible = false
		_blacken(stand)
		var white := Environment.new()
		white.background_mode = Environment.BG_COLOR
		white.background_color = Color.WHITE
		_camera.environment = white
		var outline := await shoot()
		_camera.environment = null
		sheets.append(seen)
		sheets.append(outline)
		stand.queue_free()
		await process_frame
	var size := sheets[0].get_size()
	var both := Image.create(size.x * 2, size.y * rows.size(), false, sheets[0].get_format())
	for i in sheets.size():
		both.blit_rect(sheets[i], Rect2i(Vector2i.ZERO, size), Vector2i(i % 2 * size.x, i / 2 * size.y))
	if both.save_png(OUT + "/line.png") != OK:
		_failure = "could not write the line"


static func _blacken(node: Node) -> void:
	if node is GeometryInstance3D:
		var black := StandardMaterial3D.new()
		black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		black.albedo_color = Color.BLACK
		# A leaf is one sheet, seen from both sides.
		black.cull_mode = BaseMaterial3D.CULL_DISABLED
		node.material_override = black
	for child in node.get_children():
		_blacken(child)


## Each kind that stands on ground or lies with it, on flat ground, one step and two steps of slope.
func _slope() -> void:
	var standing := wanted.filter(func(id: String) -> bool: return Plants.row(id).mount in ["ground", "turf"])
	for from in range(0, standing.size(), 7):
		var stand := Node3D.new()
		root.add_child(stand)
		# Each stands on ground its list allows, in a column of its own.
		var columns := {}
		var x := 2
		for id: String in standing.slice(from, from + 7):
			columns[x] = id
			x += 2
		var land := Stage.data(Vector2i(18, 18), func(at: int, _z: int) -> Array: return [Plants.row(columns[at]).on[0] if columns.has(at) else "grass", false], func(_x: int, z: int) -> int:
			return [6, 6, 6, 6, 6, 6, 4, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3, 3, 3][z])
		stand.add_child(Stage.land(land, _light))
		for column: int in columns:
			for z: int in [5, 9, 12]:
				plant(stand, land, Vector2i(column, z), columns[column], Plants.shapes(columns[column])[0], 0.4)
		person(stand, Vector3(9.5, 0.9, 13.4), 0.0)
		look(Vector3(8.0, 1.2, 9.0), 14.0, 22.0, 70.0)
		await shoot("/slope_%d.png" % (from / 7 + 1))
		print("slope %d, from the west: %s" % [from / 7 + 1, columns.values()])
		stand.queue_free()
		await process_frame


## A room of the ruins as the game draws it below ground, with what grows there.
func _ruin() -> void:
	var drive: RefCounted = Driver.new(self, Below.dug(Vector2i(24, 24), [Rect2i(9, 9, 6, 5)] as Array[Rect2i], Vector2(12.0, 11.3), "ruins"))
	var view: Node3D = drive.view
	for i in 40:
		drive.frame()
	# A cell of wall is bare between them, as someone would leave it.
	for i: int in [0, 1, 3, 4]:
		var id := "ruin_ivy" if i % 3 != 1 else "bell_trailer"
		var face := Vector3(9.5 + i, 0, 9.0 - Stage.FACE)
		var shape: String = ["full", "curtain", "", "corner", "few"][i]
		put(view, Plants.mesh(id, shape), face + (Stage.LEDGE if id == "bell_trailer" else Vector3.ZERO))
	for i in 3:
		put(view, Plants.mesh("ruin_ivy", ["corner", "full", "start"][i]), Vector3(15.0 + Stage.FACE, 0, 9.5 + i), -PI / 2)
	for entry: Array in [["lamp_wort", "three", 9.7, 10.4], ["lamp_wort", "one", 14.4, 9.6], ["lamp_wort", "bud", 10.3, 9.6], ["shade_fern", "open", 14.4, 12.2], ["shade_fern", "tall", 11.7, 9.6], ["shade_fern", "small", 13.2, 9.5]]:
		put(view, Plants.mesh(entry[0], entry[1]), Vector3(entry[2], 0, entry[3]), entry[2])
	for child in view.get_children():
		if child is CanvasLayer:
			child.visible = false
	for i in 4:
		drive.frame()
	await shoot("/ruin.png")
	for i in 5:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	drive.frame()
	await shoot("/ruin_near.png")
	await drive.dispose()
