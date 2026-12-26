extends RefCounted
## Films the trial of trail.gd (#265) for wildlife_film.gd: the same orders once to the body as it is, which
## turns as one stiff piece no faster than the list lets it, and once to the body on the way of its head.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Trail := preload("res://wildlife/tests/trail.gd")
const Course := preload("res://wildlife/tests/trail_course.gd")
const FPS := 30
const FADE := 0.25
const PLAY := 15.5
## By the way of living: a winding way with a turn right round, a halt, and one about on the spot.
const ORDERS := {
	"slither": [["stand", 0.5], ["turn", 60.0], ["turn", -120.0], ["turn", 120.0], ["turn", -60.0], ["go", 0.3], ["turn", -180.0], ["go", 0.4], ["stand", 0.9], ["face", 180.0], ["stand", 0.5], ["go", 2.2], ["stand", 1.0]],
	"file": [["stand", 0.5], ["turn", 60.0], ["turn", -120.0], ["turn", 60.0], ["stand", 0.8], ["face", 180.0], ["stand", 0.4], ["go", 7.0], ["stand", 0.6]],
}
## Over a hill of one step of the ground a metre, up, along and down, as steep as any way in the game: the
## ground about the start has none. How long each of the three is, by the way of living [m].
const HILL := {"slither": 1.0, "file": 0.3}
const UPHILL := {
	"slither": [["stand", 0.4], ["go", 1.1], ["turn", 25.0], ["turn", -50.0], ["turn", 25.0], ["go", 3.6], ["stand", 0.6]],
	"file": [["stand", 0.4], ["go", 12.5], ["stand", 0.4]],
}
const SAID := {"stand": "止まる", "go": "進む", "turn": "進みながら曲がる", "face": ""}


func film(stage: SceneTree, ids: Array[String], views: Array, versions: Array) -> void:
	# What the game's own ground takes to say how high it is, of which a body asks three times a frame as it goes.
	var began := Time.get_ticks_usec()
	for i in 10000:
		stage.view.terrain.height(stage._spot + Vector3(0.0001 * i, 0, 0))
	print("the ground's height: %.2f us" % ((Time.get_ticks_usec() - began) / 10000.0))
	for id in ids:
		var way: String = Wildlife.kind(id).way
		if not ORDERS.has(way):
			continue
		for version: String in versions:
			DirAccess.make_dir_recursive_absolute("%s/%s_%s" % [stage.OUT, id, version])
			var frame := 0
			for view: String in views:
				frame = await _shot(stage, id, version, view, frame)
			print("video frames: %s_%s %d at %d fps" % [id, version, frame, FPS])


func _shot(stage: SceneTree, id: String, version: String, view: String, frame: int) -> int:
	var row := Wildlife.row(id)
	var way: String = Wildlife.kind(id).way
	var uphill := view == "slope"
	var orders: Array = (UPHILL if uphill else ORDERS)[way]
	var across: Vector3 = stage._across()
	var spot: Vector3 = stage._spot
	var heading := atan2(across.x, across.z)
	var height := func(at: Vector3) -> float: return stage.view.terrain.height(at)
	var hill: Node3D = null
	if uphill:
		var long: float = HILL[way]
		var foot: Vector3 = stage._on(spot - across * 1.5 * long) + Vector3.UP * 0.02
		height = func(at: Vector3) -> float:
			var along: float = (at - foot).dot(across) / long
			return foot.y + 0.3 * long * (clampf(along, 0.0, 1.0) - clampf(along - 2.0, 0.0, 1.0))
		hill = _hill(across, long)
		hill.position = foot
		stage.view.add_child(hill)
	var length: float = row.size_m[2]
	# Where it goes, so that all of it is in the picture.
	var ghost := Course.new(row, orders)
	ghost.heading = heading
	var middle := AABB(Vector3.ZERO, Vector3.ZERO)
	while not ghost.is_done():
		ghost.advance(1.0 / FPS)
		middle = middle.expand(ghost.at)
	var mover := Course.new(row, orders)
	mover.heading = heading
	mover.at = spot - middle.get_center()
	var start := mover.at
	var node := Wildlife.body(id)
	stage.view.add_child(node)
	var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for name: String in row.motions:
		player.get_animation(name).loop_mode = Animation.LOOP_LINEAR
	player.play("rest")
	player.advance(0.0)
	var skeleton: Skeleton3D = node.find_children("*", "Skeleton3D", true, false)[0]
	var trail := Trail.new(node, row, mover.radius, height)
	# Today's stands with its middle where the other has it: as far behind the head.
	var at := start - Vector3(sin(heading), 0, cos(heading)) * trail.before()
	var turning := 0.0
	var pace := 0.0
	var clip := "rest"
	var turns := 0.0
	stage._look(spot, PLAY)
	stage.view.player.visible = not uphill
	stage.view.player.position = stage._on(spot + Vector3(across.z, 0, -across.x) * 1.1 - across * 0.9)
	trail.lay(mover.at, mover.heading)
	var eye := at
	var most := deg_to_rad(float(row.turn_dps.move))
	while not mover.is_done():
		var order := mover.order()
		var next := mover.heading
		mover.advance(1.0 / FPS)
		var wanted := "move" if mover.goes or (version == "way" and trail.at.distance_to(mover.at * Vector3(1, 0, 1) + trail.at * Vector3(0, 1, 0)) > 0.05) else "rest"
		if wanted != clip:
			player.play(wanted, FADE)
			clip = wanted
		if version == "way":
			var far := trail.go_after(mover.at, mover.heading, mover.pace, mover.speed, 1.0 / FPS) if turns != 0.0 or absf(angle_difference(next, mover.heading)) > 0.5 else trail.go(mover.at, mover.heading)
			if absf(angle_difference(next, mover.heading)) > 0.5:
				turns = 1.0
			player.advance((clampf(far * FPS / mover.speed, 0.1, 2.0) if clip == "move" else 1.0) / FPS)
			node.transform = Transform3D(Basis(Vector3.UP, trail.heading), Vector3(trail.at.x, height.call(trail.at), trail.at.z))
			trail.pose(1.0 / FPS)
		else:
			if absf(angle_difference(next, mover.heading)) > 0.5:
				turns = 1.0
			player.advance(1.0 / FPS)
			var side := signf(angle_difference(next, mover.heading)) if order == "turn" else turns if mover.goes else 0.0
			pace = move_toward(pace, mover.speed if mover.goes else 0.0, mover.speed / FADE / FPS)
			turning = move_toward(turning, side * most, most / FADE / FPS)
			heading += turning * pace / mover.speed / FPS
			at += Vector3(sin(heading), 0, cos(heading)) * pace / FPS
			node.transform = Transform3D(Basis(Vector3.UP, heading), Vector3(at.x, height.call(at), at.z))
		# The middle of the body as it lies.
		var body: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(_middle(skeleton, row)).origin
		eye = body if frame == 0 else eye.lerp(body, 0.1)
		if view == "play":
			stage._look(stage._on(spot), PLAY)
		elif uphill:
			stage._look(stage._on(spot), 4.9 if way == "slither" else 2.2, -45.0, 16.0, 0.12)
		else:
			stage._look(stage._on(eye), 2.1 * length + 0.4, -45.0, 38.0, 0.1)
		stage._title.text = "%s　%s　%s" % [Wildlife.kind(id).name_ja, "今の動き" if version == "today" else "頭の道をたどる（試作）",
			"その場で後ろを向き、引き返す" if turns != 0.0 and order != "stand" else "坂を越える" if uphill else SAID.get(order, "")]
		frame += 1
		stage.view.terrain.run_wind(1.0 / FPS)
		await RenderingServer.frame_post_draw
		stage._save(stage.root.get_texture().get_image(), "%s_%s/frame_%04d.png" % [id, version, frame])
	node.free()
	if hill:
		hill.free()
	return frame


static func _middle(skeleton: Skeleton3D, row: Dictionary) -> int:
	if row.loose.is_empty():
		return skeleton.find_bone(row.trunk[row.trunk.size() / 2])
	return skeleton.get_bone_parent(skeleton.find_bone(row.motions.move.contacts[row.motions.move.contacts.size() / 2].joint))


## Up, along and down, each so long, and wide enough to turn on: in flat shades of the grass.
static func _hill(across: Vector3, long: float) -> Node3D:
	var out := MeshInstance3D.new()
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := Vector3.UP.cross(across) * 0.9 * maxf(long, 0.5)
	var spots := [-across * long, Vector3.ZERO, across * long + Vector3.UP * 0.3 * long, across * 2.0 * long + Vector3.UP * 0.3 * long, across * 3.0 * long, across * 4.0 * long]
	for i in spots.size() - 1:
		mesh.set_color(Color("5d7048") if i % 2 == 0 else Color("6b7d50"))
		for corner: Vector3 in [spots[i] - side, spots[i + 1] + side, spots[i + 1] - side, spots[i] - side, spots[i] + side, spots[i + 1] + side]:
			mesh.add_vertex(corner)
	mesh.generate_normals()
	out.mesh = mesh.commit()
	var paint := StandardMaterial3D.new()
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.roughness = 1.0
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	out.material_override = paint
	return out
