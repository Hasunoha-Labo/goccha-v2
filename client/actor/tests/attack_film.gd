extends SceneTree
## Offscreen film of the hero's blows for the owner (#136): every move of what one hand holds and of what
## both do, and an axe's, each above as it was and below as it is now; at full speed and at a quarter, near
## and as large as the game shows them. The edge has a stripe at a quarter, to be judged by. As it was is
## v1's clip, or what a record of poses says. To be deleted once the owner has chosen.
##   bash tools/offscreen/run.sh <new dir> res://actor/tests/attack_film.gd --fixed-fps 60 [-- <record>]
## A record is a Dictionary by weapon, stored with store_var, of rows [move, phase, progress, every bone's global
## pose, the weapon's transform] in the order of a fight.

const ClipBlow := preload("res://actor/tests/clip_blow.gd")
const Daylight := preload("res://explore/daylight.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const Film := preload("res://explore/tests/film.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Parts := preload("res://actor/weapon_parts.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const FPS := 60
const TPS := 64.0
## What each column shows: the weapon, its name, and from where each of its first blows is seen: round from ahead
## and up [degrees].
const LEVEL := Vector2(28.0, 34.0)
const DOWN := Vector2(-50.0, 14.0)
const UP := Vector2(62.0, 14.0)
const COLUMNS := [["great_sword", "大剣", [LEVEL, LEVEL, DOWN, UP]], ["battle_axe", "戦斧", [DOWN, UP]], ["sword", "剣", [LEVEL, LEVEL, UP]]]
const MOVES := {"right": "右から払う", "left": "左から払う", "down": "切り下げ", "up": "切り上げ", "thrust": "突き"}
const TITLE := 84
## The near picture takes so much of the width of a column, the far one the rest.
const NEARS := 0.58
## What the near picture shows from top to bottom [m].
const NEAR_TALL := 2.3
const APART := 8.0
const REST := 6
const STRIPE := Color("ff5a1f")

var film := Film.new(FPS)
var record := {}
var near_size := Vector2i.ZERO
var far_size := Vector2i.ZERO
var figures: Array[Node3D] = []
var near: Array[Camera3D] = []
var far: Array[Camera3D] = []
var over: Array[Label] = []
var caption: Label


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var given := OS.get_cmdline_user_args()
	if not given.is_empty() and FileAccess.file_exists(given[-1]):
		record = FileAccess.open(given[-1], FileAccess.READ).get_var()
	var light := Daylight.new()
	root.add_child(light)
	root.add_child(light.sun)
	light._apply(Daylight.look(12 * 60, false))
	_screen()
	for i in COLUMNS.size() * 2:
		var figure: Node3D = Figure.new()
		figure.auto_advance = false
		root.add_child(figure)
		figures.append(figure)
		figure.wear({"hand": COLUMNS[i / 2][0], "body": ""})
		var at := Vector3(i * APART, 0.0, 0.0)
		_box(at + Vector3.DOWN * 0.05, Vector3(APART, 0.1, APART), Color("6d7a4f") if i % 2 == 0 else Color("737f55"))
		figure.teleport(at, 0.0)
		for j in 30:
			figure.advance(1.0 / FPS)
	await _play("実際の速さ", 1.0)
	for figure in figures:
		_stripe(figure)
	await _play("4 分の 1 の速さ（橙の筋は刃）", 0.25)
	var failure := film.finish()
	light.lamp.free()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("attack film: %d frames, %.1f s" % [film.frames, float(film.frames) / FPS])
	print("GOCCHA_ATTACK_FILM_OK")
	quit()


## A thin stripe on each edge that the weapon tells of.
func _stripe(figure: Node3D) -> void:
	for part: Parts.Part in figure._gear.parts:
		if part.kind != "edge":
			continue
		var body := _box(part.middle() + part.looks * 0.004, Vector3(0.008, part.start.distance_to(part.stop), 0.024), STRIPE)
		body.reparent(figure.weapon(), false)


func _play(told: String, speed: float) -> void:
	caption.text = told
	var most := 0.0
	for column: Array in COLUMNS:
		var ticks: Array = EnemyRecord.wielded(column[0])
		most = maxf(most, column[2].size() * (ticks[0] + ticks[1] + ticks[2] + REST) + REST)
	for figure in figures:
		figure.present_combat({"phase": "idle", "heading": 0.0}, 0.0, true)
	for frame in int(most / speed / TPS * FPS):
		for i in figures.size():
			_show(i, frame * speed * TPS / FPS)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())


func _show(place: int, tick: float) -> void:
	var figure := figures[place]
	var column: Array = COLUMNS[place / 2]
	var ticks: Array = EnemyRecord.wielded(column[0])
	var whole: int = ticks[0] + ticks[1] + ticks[2] + REST
	var turn := mini(int(tick) / whole, column[2].size() - 1)
	var at := tick - turn * whole
	var phase := 0
	while phase < 2 and at >= ticks[phase]:
		at -= ticks[phase]
		phase += 1
	var progress := minf(at / ticks[phase], 1.0)
	var state := {"phase": ["windup", "strike", "recover"][phase], "heading": 0.0, "phase_start_tick": turn * 1000 + phase}
	figure.present_combat(state, progress, false)
	if place % 2 == 0 and record.is_empty():
		ClipBlow.pose(figure, state.phase, progress)
	elif place % 2 == 0:
		_as_it_was(figure, column[0], turn, state.phase, progress)
	over[place].text = "%s　%s" % [("v1" if record.is_empty() else "前") if place % 2 == 0 else "今", MOVES[figure._last_move]]
	var middle := figure.position + Vector3(0.0, 0.4, 0.2)
	var from: Vector2 = column[2][turn]
	_look(near[place], middle, from.y, from.x, 6.0, NEAR_TALL)
	_look(far[place], figure.position + Vector3(0.0, FreeCamera.TARGET_HEIGHT, 0.0), FreeCamera.QUARTER_PITCH, from.x,
			FreeCamera.QUARTER_DISTANCE, 2.0 * FreeCamera.QUARTER_DISTANCE * tan(deg_to_rad(13.0)) * far_size.y / root.size.y)


## Puts the body as the record has it at the same moment of the same blow.
func _as_it_was(figure: Node3D, key: String, turn: int, phase: String, progress: float) -> void:
	var rows: Array = record[key]
	var begins := 0
	for i in turn:
		while rows[begins][1] != "recover":
			begins += 1
		while rows[begins][1] == "recover":
			begins += 1
	while rows[begins][1] != phase:
		begins += 1
	while begins + 1 < rows.size() and rows[begins + 1][1] == phase and rows[begins + 1][2] <= progress:
		begins += 1
	var sk: Skeleton3D = figure.skeleton()
	for bone in sk.get_bone_count():
		sk.set_bone_global_pose(bone, rows[begins][3][bone])
	# The neck has grown since.
	var head := sk.find_bone("head")
	sk.set_bone_pose_position(head, sk.get_bone_rest(head).origin)
	figure.weapon().transform = rows[begins][4]
	figure._rig.sync_attachments()


## `tall` metres fill the picture's height at the point looked at.
func _look(camera: Camera3D, at: Vector3, pitch: float, yaw: float, distance: float, tall: float) -> void:
	camera.fov = rad_to_deg(2.0 * atan(tall / 2.0 / distance))
	camera.basis = Basis.from_euler(Vector3(deg_to_rad(-pitch), deg_to_rad(yaw), 0.0))
	camera.position = at + camera.basis.z * distance


func _screen() -> void:
	var cell := Vector2i(root.size.x / COLUMNS.size(), (root.size.y - TITLE) / 2)
	near_size = Vector2i(int(cell.x * NEARS), cell.y)
	far_size = Vector2i(cell.x - near_size.x, cell.y)
	var back := ColorRect.new()
	back.color = Color("1d2126")
	back.size = root.size
	root.add_child(back)
	for i in COLUMNS.size() * 2:
		var at := Vector2i(i / 2 * cell.x, TITLE + i % 2 * cell.y)
		near.append(_view(Rect2i(at, near_size)))
		far.append(_view(Rect2i(at + Vector2i(near_size.x, 0), far_size)))
		if i % 2 == 0:
			_label(COLUMNS[i / 2][1], Vector2(at.x + 12, 42), 26)
		over.append(_label("", Vector2(at) + Vector2(12, 4), 24))
	_label("遊ぶ距離", Vector2(near_size.x + 12, TITLE + 4), 20)
	caption = _label("", Vector2(12, 4), 24)


func _view(place: Rect2i) -> Camera3D:
	var holder := SubViewportContainer.new()
	holder.position = place.position
	root.add_child(holder)
	var view := SubViewport.new()
	view.size = place.size - Vector2i(2, 2)
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	holder.add_child(view)
	var camera := Camera3D.new()
	view.add_child(camera)
	camera.current = true
	return camera


func _label(text: String, at: Vector2, size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.position = at
	label.add_theme_font_override("font", FONT)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.z_index = 1
	root.add_child(label)
	return label


func _box(at: Vector3, size: Vector3, colour: Color) -> MeshInstance3D:
	var body := MeshInstance3D.new()
	var shape := BoxMesh.new()
	shape.size = size
	body.mesh = shape
	var paint := StandardMaterial3D.new()
	paint.albedo_color = colour
	paint.roughness = 1.0
	body.material_override = paint
	root.add_child(body)
	body.position = at
	return body
