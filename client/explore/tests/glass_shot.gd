extends SceneTree
## What cave_glass_shot.gd and thin_glass_shot.gd share: how much of each kind of body, of a ring
## on the ground, of dust and of a blow's flash comes through what is drawn see-through before it,
## pixel by pixel.
## just pixels runs what extends this, not this file.

const Driver := preload("res://explore/tests/driver.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const KINDS: Array[String] = ["figure", "opponent", "chest", "sack", "remembered chest", "ring", "ring from low down", "dust", "flash"]
## What is drawn after the things seen through and shows through them in full, or nearly.
const IN_FULL: Array[String] = ["ring", "ring from low down", "dust", "flash"]
## Half the side of the square about a body that is compared [px].
const NEAR := 110
## A channel changed by less than this is the renderer's rounding.
const TOLD := 6
## Of what a body changes in the picture with nothing before it, the least that must come through,
## a tenth less than is let through. A body, unlike a ring or dust, which are drawn afterwards,
## shows a tenth more at most: a memory that shows more would look as if in sight.
## And how many pixels of it at least must be covered for that to count.
const THROUGH := 0.9 * (1.0 - SeeThrough.REST)
const FULL := 0.9
const COVERED := 60
## How low the camera is tilted to look along the ground [degrees], near the least it takes.
const LOW_VIEW := 11.0

var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await _check()
	for failure in failures:
		push_error(failure)
	if failures.is_empty():
		print("GOCCHA_%s_OK" % (get_script() as Script).resource_path.get_file().get_basename().to_upper())
	quit(int(not failures.is_empty()))


func _check() -> void:
	failures.append("nothing is checked")


## What is seen through, shown or taken away; its solid part stays.
func _show(_view: Node3D, _shown: bool) -> void:
	pass


## Where to put what lies flat for a kind, and where the player stands meanwhile, for a body whose
## place is `at`. `away` points from what stands before it to it, straight away from the camera.
func _places(_kind: String, at: Vector2, away: Vector2) -> Array[Vector2]:
	return [at + away * 0.5, at + away * 2.4]


## A driven view of `world` turned by `quarter`, with nothing over the picture.
func _drive(world: Object, quarter: int) -> Driver:
	var drive := Driver.new(self, world)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-90.0 * quarter / Driver.DEGREES_PER_PIXEL, 0.0))
	var environment: Environment = drive.view.daylight.environment
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.glow_enabled = false
	for child in drive.view.get_children():
		if child is CanvasLayer:
			child.visible = false
	for i in 90:
		drive.frame()
	return drive


## Puts each kind of body at `at` and judges how it comes through.
func _bodies_show(name: String, world: Object, drive: Driver, at: Vector2, away: Vector2) -> void:
	# It darkens edges by the depth of whatever was drawn last, not by what comes through.
	drive.view.daylight.environment.ssao_enabled = false
	for kind in KINDS:
		var places := _places(kind, at, away)
		var flat := places[0]
		world.warp(at if kind == "figure" else places[1])
		world.rows.clear()
		world.chests.clear()
		world.sacks.clear()
		var row := {"observed_id": 31, "position": Vector2i(at * UNIT), "visible": not kind.begins_with("remembered"), "last_seen_tick": 0}
		match kind:
			"opponent", "flash":
				world.rows.append({"observed_id": 31, "kind": "iron_beetle", "position": row.position, "heading": 0.0,
					"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"})
			"chest", "remembered chest":
				world.chests.append(row.merged({"heading": 0.0, "opened": false, "blocks": true}))
			"sack":
				world.sacks.append(row)
		var pitch: float = drive.view.camera.pitch
		if kind == "ring from low down":
			drive.view.camera.pitch = LOW_VIEW
		for i in 90:
			drive.frame()
		var body: Node3D
		var middle: Vector2 = drive.view.camera.unproject_position(Vector3(at.x, 0.3, at.y))
		match kind:
			"figure":
				body = drive.view.player
			"opponent", "flash":
				body = drive.view.combat.creatures[31]
			"chest", "remembered chest":
				body = drive.view.chests.shown(31)
			"sack":
				body = drive.view.sacks.shown(31)
			"ring", "ring from low down":
				body = drive.view.objects._ring()
				drive.view.add_child(body)
				var ground: float = drive.view.terrain.height(Vector3(flat.x, 0.0, flat.y))
				body.position = Vector3(flat.x, ground + drive.view.objects.RING_LIFT, flat.y)
				middle = drive.view.camera.unproject_position(body.position)
				body.visible = true
			"dust":
				var effects: Node3D = drive.view.combat.effects
				effects.land(Vector3(flat.x, drive.view.terrain.height(Vector3(flat.x, 0.0, flat.y)), flat.y), 0.5, 0.0)
				effects.update(5.0, 60.0)
				body = effects._effects[-1].node
		var title := "%s_%s" % [name, kind.replace(" ", "_")]
		if kind == "flash":
			drive.view.combat.effects._paint(body, Color(1, 1, 1, 0.9))
		var with := await _through(drive.view, middle)
		var parts := body.find_children("*", "MeshInstance3D", true, false) + ([body] if body is MeshInstance3D else [])
		if kind == "flash":
			drive.view.combat.effects._paint(body, Color(1, 1, 1, 0))
		else:
			for part: MeshInstance3D in parts:
				part.layers = 0
		var without := await _through(drive.view, middle)
		for part: MeshInstance3D in parts:
			part.layers = 1
		_judge(title, kind, with, without)
		with[0].save_png("/out/%s.png" % title)
		if kind.begins_with("ring"):
			body.free()
		drive.view.camera.pitch = pitch


## The square about `middle` with what is seen through, and without it.
func _through(view: Node3D, middle: Vector2) -> Array[Image]:
	var found: Array[Image] = []
	for shown: bool in [true, false]:
		_show(view, shown)
		var whole := await _shot()
		found.append(whole.get_region(Rect2i(Vector2i(middle) - Vector2i.ONE * NEAR, Vector2i.ONE * NEAR * 2).intersection(Rect2i(Vector2i.ZERO, whole.get_size()))))
	_show(view, true)
	return found


## Where something stands before the body, what the body changes is held against what it changes
## with that away.
func _judge(title: String, kind: String, with: Array[Image], without: Array[Image]) -> void:
	var data: Array[PackedByteArray] = []
	for picture: Image in with + without:
		picture.convert(Image.FORMAT_RGB8)
		data.append(picture.get_data())
	var covered := 0
	var came := 0.0
	var wanted := 0.0
	for i in range(0, data[0].size(), 3):
		var bare := 0
		var seen := 0
		var before := 0
		for c in 3:
			bare += absi(data[1][i + c] - data[3][i + c])
			seen += absi(data[0][i + c] - data[2][i + c])
			before += absi(data[2][i + c] - data[3][i + c])
		if bare < TOLD * 4 or before < TOLD:
			continue
		covered += 1
		came += seen
		wanted += bare
	var share := came / maxf(wanted, 1.0)
	print("%s: %d pixels covered, %.2f of it comes through" % [title, covered, share])
	if covered < COVERED:
		failures.append("%s: only %d pixels are covered" % [title, covered])
	elif share < (FULL if kind in IN_FULL else THROUGH):
		failures.append("%s: only %.2f of it comes through" % [title, share])
	elif kind not in IN_FULL and share > 1.1 * (1.0 - SeeThrough.REST):
		failures.append("%s: %.2f of it shows, more than is let through" % [title, share])


## How many bytes of two pictures differ by more than `rounding`.
static func _differ(a: Image, b: Image, rounding := 0) -> int:
	var one := a.get_data()
	var other := b.get_data()
	var count := 0
	for i in one.size():
		count += int(absi(one[i] - other[i]) > rounding)
	return count


func _shot() -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()
