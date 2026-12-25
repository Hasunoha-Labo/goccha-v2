extends TextureRect
## The picture of the map of known land: a small model of it in a tray, lit like a thing on a table.
## It has a world of its own, which is drawn once whenever something in it has changed. The ground
## is one fixed grid that the graphics card lays out from the layers of chart_land.gd.

const Land := preload("res://explore/chart/chart_land.gd")
const Tray := preload("res://explore/chart/chart_tray.gd")
const Marks := preload("res://explore/chart/chart_marks.gd")
const Models := preload("res://explore/chart/chart_models.gd")
const Woods := preload("res://explore/chart/chart_woods.gd")
const FigureSlot := preload("res://explore/figure_slot.gd")
const GROUND := preload("res://explore/chart/chart_ground.gdshader")
## Blocks of the ground in a piece of it, each way.
const PIECE := 16
## Time a frame may spend on trees that were not on the map before [µs].
const WOOD_USEC := 2000
## The character's own piece is as large in every view.
const HERO := 9.5
const POINTER := 13.5
const HERO_WIDE := 4.3
## How low a house is made right beside it, and how far away none is any more.
const LOW := 0.3
const CLEARING := 9.0
## Of the trees so many are drawn in the widest view, and larger for it.
const FEW := 0.34

static var _piece: ArrayMesh

var tray := Tray.new()
var hero := Vector2.INF
## Counts how often it was drawn.
var drawings := 0
var _facing := 0.0
var _view := SubViewport.new()
var _camera := Camera3D.new()
var _sky := WorldEnvironment.new()
var _sun := DirectionalLight3D.new()
var _case := MeshInstance3D.new()
var _ground := MultiMeshInstance3D.new()
var _paint := ShaderMaterial.new()
var _woods := Woods.new()
var _stands := Node3D.new()
var _piece_of_hero := Node3D.new()
var _holder := Node3D.new()
var _figure: Node3D
var _pointer := MeshInstance3D.new()
## What the grid was last laid for, and the land its layers were last taken from.
var _grid := Vector2i.ZERO
var _shown := []
var _more := false


func _init() -> void:
	name = "Land"
	mouse_filter = MOUSE_FILTER_IGNORE
	expand_mode = EXPAND_IGNORE_SIZE
	_view.name = "Tray"
	_view.own_world_3d = true
	_view.transparent_bg = true
	_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_view)
	_camera.fov = Tray.FOV
	_camera.rotation_degrees.x = -Tray.TILT
	var air := Environment.new()
	air.background_mode = Environment.BG_CLEAR_COLOR
	air.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	air.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_sky.environment = air
	_sun.light_color = Color("fff0d2")
	_sun.light_energy = 0.86
	# From the west and a little from the south, so that the sides that face the eye are not in the dark.
	_sun.rotation_degrees = Vector3(-44.0, -72.0, 0.0)
	_sun.shadow_enabled = true
	_sun.shadow_opacity = 0.85
	_sun.shadow_bias = 0.25
	_sun.shadow_normal_bias = 3.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	_paint.shader = GROUND
	_ground.multimesh = MultiMesh.new()
	_ground.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_ground.multimesh.mesh = _grid_piece()
	_ground.material_override = _paint
	_pointer.mesh = Models.hero_pointer()
	_pointer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pointer.position.y = POINTER
	var foot := MeshInstance3D.new()
	foot.mesh = Models.hero_foot()
	_holder.scale = Vector3.ONE * HERO
	for part: Node3D in [foot, _holder, _pointer]:
		_piece_of_hero.add_child(part)
	for part: Node in [_camera, _sky, _sun, _case, _ground, _woods, _stands, _piece_of_hero]:
		_view.add_child(part)


func _ready() -> void:
	texture = _view.get_texture()
	_view.msaa_3d = maxi(get_viewport().msaa_3d, Viewport.MSAA_4X) as Viewport.MSAA


func _process(_delta: float) -> void:
	if _more and is_visible_in_tree():
		_plant()


## Fills the window it lies in, as sharp as the screen is.
func lay(pixels: Vector2) -> void:
	var drawn := Vector2i((pixels * get_viewport().get_stretch_transform().get_scale()).round()).max(Vector2i.ONE)
	if pixels == tray.picture and drawn == _view.size:
		return
	size = pixels
	_view.size = drawn
	tray.lay(pixels)
	_camera.position = _camera.basis.z * tray.away()
	var far := tray.room.size.length() * 0.5 + 40.0
	_camera.near = maxf(tray.away() - far, 1.0)
	_camera.far = tray.away() + far
	_sun.directional_shadow_max_distance = _camera.far
	_case.mesh = Models.tray(tray.room, Tray.DEEP, Tray.RIM, Tray.FOOT)
	for ink: ShaderMaterial in [_paint, _woods.paint]:
		ink.set_shader_parameter("room", Vector4(tray.room.position.x, tray.room.position.y, tray.room.end.x, tray.room.end.y))
		ink.set_shader_parameter("deep", Tray.DEEP)
		ink.set_shader_parameter("ceiling", tray.ceiling)
		ink.set_shader_parameter("clearing", CLEARING)
	_shown = []


## Puts on the character's piece what they wear, or nothing without a port. Until the map is opened there is no figure on it.
func dress(port: RefCounted) -> void:
	if _figure == null:
		_figure = FigureSlot.create()
		_holder.add_child(_figure)
		_figure.teleport(Vector3.ZERO, _facing)
		_figure.advance(0.01)
		_figure.paused = true
	if port != null:
		FigureSlot.dress(_figure, port)
	_figure.advance(0.0)
	draw_again()


## Shows `land` round the cell `middle`, a cell `cell_size` units large, with the character on `at` or, on
## another floor than theirs, nowhere.
func show_land(land: Land, middle: Vector2, cell_size: float, at: Vector2, facing: float) -> void:
	var now := [land, land.version, middle, cell_size, at, facing]
	if now == _shown:
		return
	if _shown.is_empty() or _shown[0] != land or _shown[1] != land.version:
		_woods.turn_to(land)
		for ink: ShaderMaterial in [_paint, _woods.paint]:
			for numbers: Dictionary in [land.textures, land.legend]:
				for parameter: StringName in numbers:
					ink.set_shader_parameter(parameter, numbers[parameter])
			ink.set_shader_parameter("below", land.below)
	_shown = now
	tray.turn_to(land, middle, cell_size)
	hero = at
	_facing = facing
	_sky.environment.ambient_light_color = Color("9ba4c8") if land.below else Color("aebbe0")
	_sky.environment.ambient_light_energy = 0.42 if land.below else 0.52
	var foot := tray.foot(hero) if hero.is_finite() else Vector3.INF
	var stands := hero.is_finite() and tray.inside(foot) > HERO_WIDE * 0.5
	_piece_of_hero.visible = stands
	if stands:
		# On the highest ground under its foot, which would else be half in a slope.
		for around in 8:
			foot.y = maxf(foot.y, tray.foot(hero + Vector2.from_angle(around * TAU / 8.0) * HERO_WIDE / cell_size).y)
		_piece_of_hero.position = foot
		if _figure != null:
			_figure.teleport(Vector3.ZERO, facing)
	for ink: ShaderMaterial in [_paint, _woods.paint]:
		ink.set_shader_parameter("middle", middle - tray.room.get_center() / cell_size)
		ink.set_shader_parameter("size", cell_size)
		ink.set_shader_parameter("stride", tray.stride())
		ink.set_shader_parameter("rise", tray.rise())
		ink.set_shader_parameter("level", tray.level)
		ink.set_shader_parameter("tread", tray.tread())
		ink.set_shader_parameter("bed", Tray.BED)
		ink.set_shader_parameter("wall", tray.wall())
		ink.set_shader_parameter("hero", Vector2(foot.x, foot.z) if stands else Vector2(1e6, 1e6))
	_lay_grid()
	_woods.paint.set_shader_parameter("tall", pow(cell_size, 0.8) if cell_size >= 1.0 else 0.95)
	_plant()


## Puts up the models of `marks`.
func stand(marks: Array[Marks.Mark]) -> void:
	var spare := _stands.get_children()
	for mark in marks:
		if mark.size <= 0.0:
			continue
		var node: MeshInstance3D = spare.pop_back() if not spare.is_empty() else null
		if node == null:
			node = MeshInstance3D.new()
			_stands.add_child(node)
		node.show()
		var run := mark.place.run
		node.position = mark.foot
		node.rotation = Vector3.ZERO
		node.scale = Vector3.ONE * mark.size
		if run.is_empty():
			node.mesh = Models.of(mark.place.kind)
			if mark.place.home != "" and _piece_of_hero.visible:
				var off := Vector2(mark.foot.x, mark.foot.z).distance_to(Vector2(_piece_of_hero.position.x, _piece_of_hero.position.z))
				node.scale.y *= lerpf(LOW, 1.0, smoothstep(CLEARING * 0.6, CLEARING, off))
		else:
			node.mesh = Models.flight(run.size(), mark.place.kind == "up")
			node.rotation.y = -Vector2(Vector2(run[0]) + Vector2(0.5, 0.5) - mark.place.at).angle()
	for node: Node3D in spare:
		node.hide()
	draw_again()


## The part of the picture the character's piece takes, or nothing.
func hero_rect() -> Rect2:
	if not _piece_of_hero.visible:
		return Rect2()
	var foot := _piece_of_hero.position
	var rect := Rect2(tray.point(foot + Vector3(-HERO_WIDE, 0.0, HERO_WIDE)), Vector2.ZERO)
	return rect.expand(tray.point(foot + Vector3(5.0, POINTER + 7.5, 0.0))).expand(tray.point(foot + Vector3(-5.0, POINTER + 7.5, 0.0))).expand(tray.point(foot + Vector3(HERO_WIDE, 0.0, HERO_WIDE)))


func draw_again() -> void:
	drawings += 1
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _plant() -> void:
	var view := tray.view()
	_more = not tray.below and not _woods.grow(view, Time.get_ticks_usec() + WOOD_USEC)
	var box := AABB(Vector3(tray.room.position.x, Tray.DEEP - 3.0, tray.room.position.y), Vector3(tray.room.size.x, 120.0, tray.room.size.y))
	_woods.visible = not tray.below
	_woods.show_only(view, 1.0 if tray.stride() == 1 else FEW, box)
	draw_again()


## Enough pieces to cover the room wherever the first block lies.
func _lay_grid() -> void:
	var side := tray.size * tray.stride()
	var corner := tray.view().position
	var first := Vector2i((corner / tray.stride()).floor()) * tray.stride()
	_paint.set_shader_parameter("first", first)
	var pieces := Vector2i(((tray.room.size / side + Vector2.ONE) / PIECE).ceil())
	_ground.custom_aabb = AABB(Vector3(tray.room.position.x, Tray.DEEP - 3.0, tray.room.position.y), Vector3(tray.room.size.x, 120.0, tray.room.size.y))
	if pieces == _grid:
		return
	_grid = pieces
	_ground.multimesh.instance_count = pieces.x * pieces.y
	for i in pieces.x * pieces.y:
		_ground.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(i % pieces.x, 0.0, i / pieces.x) * PIECE))


## Blocks with a top and the three sides the eye can see, each of which knows its place by its UV.
static func _grid_piece() -> ArrayMesh:
	if _piece != null:
		return _piece
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := [
		[Vector3.UP, [Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)]],
		[Vector3.BACK, [Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 0, 1), Vector3(0, 0, 1)]],
		[Vector3.LEFT, [Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(0, 0, 1), Vector3(0, 0, 0)]],
		[Vector3.RIGHT, [Vector3(1, 1, 1), Vector3(1, 1, 0), Vector3(1, 0, 0), Vector3(1, 0, 1)]],
	]
	for i in PIECE * PIECE:
		for f in faces.size():
			for corner: Vector3 in faces[f][1]:
				tool.set_normal(faces[f][0])
				tool.set_uv(Vector2(i % PIECE, i / PIECE))
				tool.add_vertex(corner)
			var at := (i * faces.size() + f) * 4
			for n: int in [0, 1, 2, 0, 2, 3]:
				tool.add_index(at + n)
	_piece = tool.commit()
	return _piece


## Frees what is kept between maps, for a run that ends.
static func forget() -> void:
	_piece = null
	Models.forget()
