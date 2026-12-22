extends "res://explore/tests/glass_shot.gd"
## Holds what the trees that are seen through really show, pixel by pixel: behind one at rest every
## kind of body, a ring on the ground, dust and a blow's flash still show, from all four quarters
## and through each kind of pine; no picture of one on its way, alone or with another before or
## behind it, jumps from the one before; and what is not in sight leaves the picture as it is to
## the last pixel. Through tools/offscreen/run.sh.
## After `--`, `--only bodies` or `--only steps` checks a part.

const Wood := preload("res://explore/tests/wood_world.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const MIDDLE := Vector2i(16, 16)
## The largest share of all that changes on a tree's way that one sixtieth of a second may bring.
## The spring brings a twentieth at its fastest.
const STEP := 0.08
const FRAMES := 42
## The largest share of it that taking a tree out of its batch may bring.
const CHANGE := 0.05
## What of the picture is compared about the two trees [px].
const ABOUT := Vector2i(240, 260)


func _check() -> void:
	var args := OS.get_cmdline_user_args()
	var only := args[args.find("--only") + 1] if args.has("--only") else ""
	if only != "steps":
		for quarter in 4:
			await _bodies_behind(quarter)
		await _nothing_unseen_shows()
	if only != "bodies":
		await _no_step_jumps()


## The cell nearest to the middle where the kit grows this kind of pine.
static func _cell_of(kind: int) -> Vector2i:
	for ring in 6:
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				var cell := MIDDLE + Vector2i(x, y)
				if ((hash(cell) & 0x7fffffff) >> 5) % Vegetation.HEIGHTS.size() == kind:
					return cell
	return MIDDLE


func _bodies_behind(quarter: int) -> void:
	var tree := _cell_of(quarter)
	var middle := Vector2(tree) + Vector2(0.5, 0.5)
	var world: Wood = Wood.grown([tree], middle + Vector2(1.0, 0.0))
	var drive := _drive(world, quarter)
	var eye: Vector3 = drive.view.camera.global_position - drive.view.player.position
	var away := -Vector2(eye.x, eye.z).normalized()
	await _bodies_show("pine_%d" % quarter, world, drive, middle + away * 0.85, away)
	await drive.dispose()


func _show(view: Node3D, shown: bool) -> void:
	for chunk: Node3D in view.terrain.get_children():
		for node in chunk.get_children():
			if node.name.begins_with("Thin_"):
				node.get_node("Staying").visible = shown


## Flat things near enough behind the tree to be covered by it. For those the tree thins for the
## player, who stands further back on the same line.
func _places(kind: String, at: Vector2, away: Vector2) -> Array[Vector2]:
	match kind:
		"ring", "dust", "remembered chest":
			return [at + away * 0.1, at + away * 0.9]
		"ring from low down":
			return [at + away * 1.2, at + away * 2.6]
	return [at, at + away.orthogonal() * 2.0]


## Two trees one behind the other, from low down, so that the near one covers most of the far one.
## Each thins and comes back while the other is whole, at rest or on its way too.
func _no_step_jumps() -> void:
	var near := Vector2i(14, 18)
	var far := Vector2i(16, 16)
	# The camera looks at the player, who stands on their line, or they would hardly overlap.
	var world: Wood = Wood.grown([near, far], Vector2(18.5, 14.5))
	var drive := _drive(world, 0)
	drive.view.camera.pitch = 12.0
	for i in 5:
		drive.frame()
	var terrain: Node3D = drive.view.terrain
	var none := {}
	var one := {near: true}
	var other := {far: true}
	var both := {near: true, far: true}
	var middle := Vector2i(drive.view.camera.unproject_position(Vector3(15.5, 0.9, 17.5)))
	var about := Rect2i(middle - ABOUT / 2, ABOUT)
	terrain.thin(none, 60.0)
	var first := await _shot()
	first.save_png("/out/steps_whole.png")
	for way: Array in [["one alone", none, one], ["the one behind it", one, both], ["the one behind it back", both, one],
			["both back", both, none], ["the one before it", other, both], ["both", none, both]]:
		terrain.thin(way[1], 60.0)
		var before := (await _shot()).get_region(about)
		var start := before
		var steps: Array[float] = []
		for i in FRAMES:
			terrain.thin(way[2], 1.0 / 60.0)
			await RenderingServer.frame_post_draw
			var now := root.get_texture().get_image().get_region(about)
			steps.append(_apart(before, now))
			before = now
		var whole := _apart(start, before)
		var worst: float = steps.max() / maxf(whole, 1.0)
		print("steps, %s: the largest is %.3f of the way" % [way[0], worst])
		if whole < 2.0e4:
			failures.append("steps, %s: nothing changes" % way[0])
		if worst > STEP:
			failures.append("steps, %s: one step brings %.2f of the way at once" % [way[0], worst])
		before.save_png("/out/steps_%s.png" % way[0].replace(" ", "_"))
	terrain.thin(none, 60.0)
	var differ := _differ(first, await _shot())
	print("steps: back whole, %d bytes differ" % differ)
	if differ > 0:
		failures.append("steps: a tree that came back changes %d bytes of the picture" % differ)
	await _change_of_form_shows_nowhere(drive)
	await drive.dispose()


## How far apart two pictures are in all. A single level in a channel is rounding.
static func _apart(a: Image, b: Image) -> float:
	var one := a.get_data()
	var other := b.get_data()
	var sum := 0
	for i in one.size():
		var by := absi(one[i] - other[i])
		sum += by if by > 1 else 0
	return float(sum)


## A tree that has only just begun to go looks as it did, from near and far, low and high.
func _change_of_form_shows_nowhere(drive: Driver) -> void:
	var tree := Vector2i(16, 16)
	var camera: Camera3D = drive.view.camera
	for view: Array in [[8.0, 6.0], [39.0, 15.5], [39.0, 40.0], [10.0, 40.0], [80.0, 15.5]]:
		camera.pitch = view[0]
		camera.distance = view[1]
		drive.frame(0.0)
		var pictures: Array[Image] = []
		for step: Array in [[{}, 60.0], [{tree: true}, 0.001], [{tree: true}, 60.0]]:
			drive.view.terrain.thin(step[0], step[1])
			pictures.append(await _shot())
		var jump := _apart(pictures[0], pictures[1]) / maxf(_apart(pictures[0], pictures[2]), 1.0)
		print("steps, from %.0f m at %.0f degrees: the change of form is %.3f of the way" % [view[1], view[0], jump])
		if jump > CHANGE:
			failures.append("steps, from %.0f m at %.0f degrees: a tree changes by %.3f of the way as it begins to go" % [view[1], view[0], jump])


## The same wood twice, and once with an opponent behind a tree who is told of but out of sight.
func _nothing_unseen_shows() -> void:
	var pictures: Array[Image] = []
	for other: bool in [false, true, false]:
		var world: Wood = Wood.grown([Vector2i(14, 18), Vector2i(12, 14)], Vector2(15.0, 17.9))
		if other:
			world.rows = [{"observed_id": 31, "kind": "iron_beetle", "position": Vector2i(Vector2(13.1, 13.9) * UNIT), "heading": 0.0,
				"visible": false, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}]
		var drive := _drive(world, 0)
		pictures.append(await _shot())
		await drive.dispose()
	pictures[1].save_png("/out/unseen.png")
	for i: int in [2, 1]:
		var differ := _differ(pictures[0], pictures[i])
		print("%s differs in %d bytes" % ["the same wood" if i == 2 else "what is not in sight", differ])
		if differ > 0:
			failures.append("%s changes %d bytes of the picture" % ["a second take" if i == 2 else "what is not in sight", differ])
