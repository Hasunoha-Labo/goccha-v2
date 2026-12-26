extends "res://explore/tests/glass_shot.gd"
## Holds what the water really shows, pixel by pixel: through a pine or a tower at rest before it
## the water still shows, and through a pine every kind of body on it, from all four quarters. Half
## gone they let less of it through, and a wall nothing; by day and by night what is out of sight
## stands still while the water in sight runs, and what the traveller does not know leaves the
## picture as it is to the last pixel. Through tools/offscreen/run.sh.
## After `--`, `--only sight`, `--only landmark` or `--only 0`, a quarter, checks a part.
## just pixels:

const Wood := preload("res://explore/tests/wood_world.gd")
const ROOT := Vector2i(16, 16)
const RUNS := 2.0


func _check() -> void:
	var args := OS.get_cmdline_user_args()
	var only := args[args.find("--only") + 1] if args.has("--only") else ""
	for quarter in 4:
		if only in ["", str(quarter)]:
			await _behind("tree", quarter)
	if only in ["", "landmark"]:
		await _behind("landmark", 0)
	if only in ["", "sight"]:
		for hour: int in [12, 0]:
			await _what_is_out_of_sight_stands(hour)


## Water everywhere but on the cells of `dry`, and `feature` on ROOT.
static func _flooded(feature: String, dry: Rect2i, at: Vector2) -> Wood:
	var world: Wood = Wood.grown([], at)
	if feature != "":
		world.truth[ROOT].feature = feature
	for cell: Vector2i in world.truth:
		if not dry.has_point(cell) and Rect2i(2, 2, 28, 28).has_point(cell):
			world.truth[cell].ground = "water"
	world._known.clear()
	world.look()
	return world


func _show(view: Node3D, shown: bool) -> void:
	for holder: Node3D in view.terrain.get_children() + view.land.get_children():
		for node in holder.get_children():
			if node.name.begins_with("Thin_"):
				# On its way it is drawn in these too.
				for part: String in ["LeavingClaim", "Leaving", "LeavingDim", "Staying", "StayingDim", "Keep"]:
					var form := node.get_node(part) as MeshInstance3D
					form.layers = int(shown)


## As thin_glass_shot.gd has them.
func _places(kind: String, at: Vector2, away: Vector2) -> Array[Vector2]:
	match kind:
		"ring", "dust", "remembered chest":
			return [at + away * 0.1, at + away * 0.9]
		"ring from low down":
			return [at + away * 1.2, at + away * 2.6]
	return [at, at + away.orthogonal() * 2.0]


func _faces(view: Node3D, shown: bool) -> void:
	for chunk: Node3D in view.terrain.get_children():
		var face := chunk.get_node_or_null("Water/Face") as Node3D
		if face != null:
			face.visible = shown


func _behind(feature: String, quarter: int) -> void:
	var name := "water_%s_%d" % [feature, quarter]
	var middle := Vector2(ROOT) + Vector2(0.5, 0.5)
	# How far behind its middle there is water to see: a tower fills more of its tile.
	var behind := 0.9 if feature == "tree" else 1.15
	var world := _flooded(feature, Rect2i(ROOT, Vector2i.ONE), middle + Vector2(1.0, 0.0))
	var drive := _drive(world, quarter)
	var eye: Vector3 = drive.view.camera.global_position - drive.view.player.position
	var away := -Vector2(eye.x, eye.z).normalized()
	# How bodies show through a tower is thin_glass_shot.gd's; dust there is held against what lies
	# under it, which water changes.
	if feature == "tree":
		await _bodies_show(name, world, drive, middle + away * (behind - 0.05), away)
	# The water itself: what its face changes with the pine before it and without.
	world.warp(middle + away * 2.4)
	for i in 90:
		drive.frame()
	var beside := middle + away * behind
	var at: Vector2 = drive.view.camera.unproject_position(Vector3(beside.x, 0.2, beside.y))
	# Under a sky this bright the face tells itself from the bed below it.
	for patch: RefCounted in drive.view.terrain._water._patches:
		for sky: String in ["sky_low", "sky_high"]:
			patch.face.set_shader_parameter(sky, Vector3.ONE * 3.0)
	var with := await _through(drive.view, at)
	_faces(drive.view, false)
	var without := await _through(drive.view, at)
	_faces(drive.view, true)
	with[0].save_png("/out/%s_itself.png" % name)
	_judge(name + "_itself", "water", with, without)
	await _half_gone(drive, name, drive.view.terrain if feature == "tree" else drive.view.land, at)
	await _behind_a_wall(drive, name, middle + away * behind, away)
	await drive.dispose()


## Half gone it lets less of the water through than at rest, but some.
func _half_gone(drive: Driver, name: String, owner: Node3D, at: Vector2) -> void:
	owner.thin({}, 60.0)
	for i in 14:
		owner.thin({ROOT: true}, 1.0 / 60.0)
	var gone: float = owner._things._gone[ROOT].x
	if gone < 0.3 or gone > 0.8:
		failures.append("%s is %.2f gone, not half" % [name, gone])
	var with := await _through(drive.view, at)
	_faces(drive.view, false)
	var without := await _through(drive.view, at)
	_faces(drive.view, true)
	with[0].save_png("/out/%s_half.png" % name)
	var share := _share(with, without)
	print("%s_half: %.2f gone, %.2f of the water comes through" % [name, gone, share])
	var wanted := 1.0 - SeeThrough.shown(gone)
	if absf(share - wanted) > 0.12:
		failures.append("%s_half: %.2f of the water comes through, not %.2f" % [name, share, wanted])


## Of what the face changes, how much comes through where the pine is.
static func _share(with: Array[Image], without: Array[Image]) -> float:
	var data: Array[PackedByteArray] = []
	for picture: Image in with + without:
		picture.convert(Image.FORMAT_RGB8)
		data.append(picture.get_data())
	var came := 0.0
	var wanted := 0.0
	for i in data[0].size():
		var bare := absi(data[1][i] - data[3][i])
		if bare >= TOLD and absi(data[2][i] - data[3][i]) >= TOLD:
			came += absi(data[0][i] - data[2][i])
			wanted += bare
	return came / maxf(wanted, 1.0)


## A wall that stands before the water hides it wholly.
func _behind_a_wall(drive: Driver, name: String, at: Vector2, away: Vector2) -> void:
	var wall := MeshInstance3D.new()
	wall.mesh = BoxMesh.new()
	wall.mesh.size = Vector3(1.6, 1.6, 0.2)
	drive.view.add_child(wall)
	wall.position = Vector3(at.x, 0.9, at.y) - Vector3(away.x, 0.0, away.y) * 0.4
	wall.rotation.y = atan2(away.x, away.y)
	var middle := Vector2i(drive.view.camera.unproject_position(wall.position))
	var about := Rect2i(middle - Vector2i(20, 20), Vector2i(40, 40))
	var with := (await _shot()).get_region(about)
	_faces(drive.view, false)
	var without := (await _shot()).get_region(about)
	_faces(drive.view, true)
	wall.visible = false
	var open := (await _shot()).get_region(about)
	_faces(drive.view, false)
	var bare := (await _shot()).get_region(about)
	_faces(drive.view, true)
	wall.free()
	var hidden := _differ(with, without, 1)
	var shown := _differ(open, bare, 1)
	print("%s_wall: %d bytes of water before the wall, %d without it" % [name, hidden, shown])
	if hidden > 0 or shown < 200:
		failures.append("%s_wall: %d bytes of water show before a wall, %d without it" % [name, hidden, shown])


func _what_is_out_of_sight_stands(hour: int) -> void:
	var pictures: Array[Image] = []
	for unknown: bool in [false, true]:
		var world := _flooded("", Rect2i(14, 2, 3, 28), Vector2(15.5, 10.5))
		if unknown:
			world.truth[Vector2i(19, 19)].feature = "stones"
		world.clock.hour = hour
		var drive := _drive(world, 0)
		# Known from the first stand, and no longer in sight from the second.
		world.warp(Vector2(15.5, 17.5))
		for i in 90:
			drive.frame()
		pictures.append(await _shot())
		if not unknown:
			var camera: Camera3D = drive.view.camera
			var first := pictures[0]
			var held: float = drive.view.player.position.y
			# The figure breathes: what is compared lies well off it.
			for i in roundi(RUNS * 30.0):
				drive.frame()
			var later := await _shot()
			for spot: Array in [["in sight", Vector2(18.5, 16.0), true], ["remembered", Vector2(18.5, 9.5), false],
					["never seen", Vector2(24.5, 17.5), false]]:
				var to := Vector2i(camera.unproject_position(Vector3(spot[1].x, held - 0.14, spot[1].y)))
				var about := Rect2i(to - Vector2i(20, 14), Vector2i(40, 28))
				if not Rect2i(Vector2i.ZERO, first.get_size()).encloses(about):
					failures.append("water %s is not in the picture" % spot[0])
					continue
				var differ := _differ(first.get_region(about), later.get_region(about))
				print("%d:00 water %s: %d bytes differ after %.0f s" % [hour, spot[0], differ, RUNS])
				if (differ > 0) != spot[2]:
					failures.append("%d:00 water %s: %d bytes differ after %.0f s" % [hour, spot[0], differ, RUNS])
			first.save_png("/out/water_sight_%d.png" % hour)
		await drive.dispose()
	var differ := _differ(pictures[0], pictures[1])
	print("%d:00 unknown stones: %d bytes differ" % [hour, differ])
	if differ > 0:
		failures.append("stones nobody has seen change %d bytes of the picture" % differ)
