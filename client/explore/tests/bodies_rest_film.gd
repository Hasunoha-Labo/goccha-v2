extends SceneTree
## Offscreen films and two-sided corpse stills for #423 dead-body repair and chest_mimic motions.
##
##   bash tools/offscreen/run.sh build/bodies-rest-raw res://explore/tests/bodies_rest_film.gd -- \
##       chest_check six_dying mimic:near mimic:play stills faces slash open

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const Daylight := preload("res://explore/daylight.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Rig := preload("res://actor/rig.gd")
const Ground := preload("res://actor/fall_ground.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const ChestView := preload("res://explore/chest_view.gd")

const TPS := 64.0
const FPS := 30
const PLAY := 15.5
const NEAR := 4.8
const RIGHT := PI / 4.0
const HELD := 4

const SIX: Array[String] = [
	"cave_spider", "dune_scorpion", "reef_crab",
	"frost_golem", "thorn_spriggan", "steppe_harpy",
]
const ALL_SEVEN: Array[String] = [
	"cave_spider", "dune_scorpion", "reef_crab",
	"frost_golem", "thorn_spriggan", "steppe_harpy", "chest_mimic",
]
## Bodies of main made by the same library, whose eyes go out with those of the seven.
const OTHERS: Array[String] = ["goblin", "orc_berserker", "skeleton_knight", "crypt_guardian"]

## A dead body that shows less of its crosses than this from anywhere lies on them [pixels].
const FACE_DOWN := 400

var drive: Driver
var view: Node3D
var _spot := Vector3.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	for part: Node in [view.get_node("Hud"), view.objects, view.combat]:
		part.visible = false
	view.daylight._apply(Daylight.look(Daylight.UNTIMED, false))
	view.camera.attached = false
	view.camera.near = 0.05
	_spot = _level()
	RenderingServer.render_loop_enabled = true
	var failure := ""
	for arg: String in OS.get_cmdline_user_args():
		if failure != "":
			break
		if arg == "six_dying":
			failure = await _film_six_dying()
		elif arg == "mimic:near":
			failure = await _film_mimic("near")
		elif arg == "mimic:play":
			failure = await _film_mimic("play")
		elif arg == "stills":
			failure = await _shoot_stills()
		elif arg == "faces":
			failure = await _shoot_faces()
		elif arg == "slash":
			failure = await _shoot_slash()
		elif arg == "open":
			failure = await _shoot_open()
		elif arg == "chest_check":
			failure = await _check_chest_identity()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	await drive.dispose()
	print("GOCCHA_BODIES_REST_FILM_OK")
	quit()


func _level() -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-24, 25, 2):
		for dx in range(-24, 25, 2):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for z in range(-4, 5):
				for x in range(-4, 5):
					var height: float = view.terrain.height(middle + Vector3(x, 0, z) * 0.8)
					low = minf(low, height if is_finite(height) else 1000.0)
					high = maxf(high, height if is_finite(height) else 2000.0)
			var crowd := 0
			for z in range(-5, 10):
				for x in range(-9, 6):
					var cell := Vector2i(floori(middle.x) + x, floori(middle.z) + z)
					crowd += int(not view.terrain.standing_in(cell).is_empty() or not view.land.standing_in(cell).is_empty())
			var off := high - low + 0.3 * crowd + 0.002 * Vector2(dx, dz).length()
			if off < least:
				least = off
				best = middle
	return best


func _on(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


func _look(at: Vector3, distance: float, pitch: float, height: float, yaw := -45.0) -> void:
	view.camera.look = at + Vector3.UP * (height - 0.35)
	view.camera.distance = distance
	view.camera.yaw = yaw
	view.camera.pitch = pitch
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(at, view.player.position)


func _real_chest() -> Node3D:
	var chest := Node3D.new()
	var lid := Node3D.new()
	lid.position = ChestView.HINGE
	chest.add_child(ChestView.BODY.instantiate())
	lid.add_child(ChestView.LID.instantiate())
	chest.add_child(lid)
	view.add_child(chest)
	return chest


func _blow(turn: float) -> Blow:
	var blow := Blow.new()
	blow.toward = Vector3.BACK.rotated(Vector3.UP, turn)
	blow.motion = (blow.toward * 0.6 + blow.toward.cross(Vector3.UP) * 0.7 + Vector3.DOWN * 0.4).normalized()
	blow.at = Vector3.UP * 0.4 - blow.toward * 0.2
	blow.force = 1.1
	return blow


func _ticks(body: Node3D, script: Array, from: Vector3, heading: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var at := from
	for part: Array in script:
		var ticks: int = part[1]
		if part[0] == "open" and body._row.has("open"):
			ticks = roundi(body._window(body._row.open).y * TPS)
		elif part[0] == "notice" and body._row.has("notice"):
			ticks = roundi(body._window(body._row.notice).y * TPS)
		var start := out.size()
		for i in ticks:
			if part[0] == "move":
				at += Vector3(sin(heading), 0.0, cos(heading)) * float(part[2]) / TPS
			out.append({"phase": part[0], "start": start, "ticks": ticks, "at": at, "heading": heading})
	return out


func _show(body: Node3D, rows: Array[Dictionary], clock: float, sway: StruckSway) -> void:
	var tick := mini(floori(clock + 0.0001), rows.size() - 1)
	var row := rows[tick]
	var timed: bool = not row.phase in ["still", "idle", "move"]
	var span: float = body.fall_seconds if row.phase == "fallen" else row.ticks / TPS
	var held := HELD / TPS if row.phase == "hurt" else 0.0
	var into: float = (clock - row.start) / TPS
	if sway != null:
		sway.look({"phase": row.phase, "phase_start_tick": row.start, "phase_end_tick": row.start + row.ticks}, clock, TPS)
	body.struck = sway
	body.present(_on(row.at), {"phase": row.phase, "heading": row.heading, "phase_start_tick": row.start,
			"phase_end_tick": row.start + row.ticks if timed and row.phase != "fallen" else 0},
			clampf((into - held) / (span - held), 0.0, 1.0) if timed else 0.0, span if timed else 0.0, clock / TPS,
			{"push": Vector3(-0.8, 0.0, -0.3).normalized()})


func _film_six_dying() -> String:
	var across := Vector3(sin(RIGHT), 0.0, cos(RIGHT))
	var toward := Vector3(sin(RIGHT - PI * 0.5), 0.0, cos(RIGHT - PI * 0.5))
	var heading := RIGHT - 0.55
	# 288 ticks = 4.50 s (<= 5 s): 0.25 s stand, 0.09 s struck, ~1.8 s fall, >2.3 s resting flat.
	var script := [["idle", 16], ["hurt", 6], ["fallen", 266]]
	var bodies: Array[Node3D] = []
	var rows := []
	var sways: Array[StruckSway] = []
	for i in SIX.size():
		var body: Node3D = Creature.new(SIX[i], 10 + i)
		view.add_child(body)
		bodies.append(body)
		var col := (i % 3) - 1
		var back_row := i >= 3
		var pos := _spot + across * (col * (2.05 if back_row else 1.85)) + toward * (-1.15 if back_row else 1.05)
		var r := _ticks(body, script, pos, heading)
		rows.append(r)
		var sway := StruckSway.new()
		for t in r.size():
			if r[t].phase == "hurt" and r[t].start == t:
				sway.take(t, _blow(heading + PI * 0.9), 1.0)
				sway.stop(t, HELD)
		sways.append(sway)
	view.player.visible = false
	var ticks: int = rows[0].size()
	var total_frames := floori(ticks * FPS / TPS)
	for view_name: String in ["near", "play"]:
		var film := Film.new(FPS, false, "/out/six_dying_%s.mp4" % view_name)
		for frame in total_frames:
			var clock := frame * TPS / FPS
			for i in bodies.size():
				_show(bodies[i], rows[i], clock, sways[i])
			_look(_spot, 8.2 if view_name == "near" else PLAY, 31.0 if view_name == "near" else 39.0, 0.50)
			view.terrain.run_wind(1.0 / FPS)
			await RenderingServer.frame_post_draw
			film.add(root.get_texture().get_image())
		var err := film.finish()
		if err != "":
			for b in bodies:
				b.free()
			return err
	for b in bodies:
		b.free()
	return ""


func _film_mimic(how: String) -> String:
	var across := Vector3(sin(RIGHT), 0.0, cos(RIGHT))
	var toward := Vector3(sin(RIGHT - PI * 0.5), 0.0, cos(RIGHT - PI * 0.5))
	var heading := RIGHT - 0.52
	var way := Vector3(sin(heading), 0.0, cos(heading))
	var start := _spot - way * 0.45
	var mimic: Node3D = Creature.new("chest_mimic", 42)
	view.add_child(mimic)
	var real := _real_chest()
	real.position = _on(start - across * 1.15 - toward * 0.20)
	real.rotation.y = heading
	# Under 7 s: still beside a real chest, open, a short walk, the slash twice, struck, and dead till it rests.
	var script := [
		["still", 20],
		["open", 0],
		["move", 30, 0.85],
		["windup", 46],
		["strike", 6],
		["recover", 36],
		["windup", 46],
		["strike", 6],
		["recover", 26],
		["hurt", 10],
		["fallen", 122],
	]
	var rows := _ticks(mimic, script, start, heading)
	var sway := StruckSway.new()
	for t in rows.size():
		if rows[t].phase == "hurt" and rows[t].start == t:
			sway.take(t, _blow(heading + PI * 0.9), 1.0)
			sway.stop(t, HELD)
	var last_at: Vector3 = rows[-1].at
	view.player.visible = true
	view.player.position = _on(last_at + way * 1.10)
	view.player.rotation.y = heading + PI
	var film := Film.new(FPS, false, "/out/chest_mimic_%s.mp4" % how)
	var seen := Vector3.INF
	for frame in floori(rows.size() * FPS / TPS):
		var clock := frame * TPS / FPS
		_show(mimic, rows, clock, sway)
		var focus := _spot
		if how == "near":
			var tgt := mimic.position.lerp(real.position, 0.25 if clock < 100.0 else 0.0)
			seen = tgt if not seen.is_finite() else seen.lerp(tgt, 0.09)
			focus = seen
		_look(focus, NEAR if how == "near" else PLAY, 31.0 if how == "near" else 39.0, 0.40)
		view.terrain.run_wind(1.0 / FPS)
		await RenderingServer.frame_post_draw
		film.add(root.get_texture().get_image())
	mimic.free()
	real.free()
	return film.finish()


func _corpse_bounds(body: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for p in Probe.points(body.skeleton):
		box = AABB(p, Vector3.ZERO) if first else box.expand(p)
		first = false
	for attach: BoneAttachment3D in body.skeleton.find_children("*", "BoneAttachment3D", false, false):
		for mesh: MeshInstance3D in attach.find_children("*", "MeshInstance3D", true, false):
			var mb := mesh.global_transform * mesh.get_aabb()
			box = mb if first else box.merge(mb)
			first = false
	return box


func _shoot_stills() -> String:
	DirAccess.make_dir_recursive_absolute("/out/stills")
	view.player.visible = false
	var heading := RIGHT - 0.45
	for kind in ALL_SEVEN:
		var body: Node3D = Creature.new(kind, 77)
		view.add_child(body)
		body.present(_on(_spot), {"phase": "idle", "heading": heading, "phase_start_tick": 0}, 0.0, 0.0, 0.0)
		body.present(_on(_spot), {"phase": "fallen", "heading": heading, "phase_start_tick": 1},
				1.0, body.fall_seconds, body.fall_seconds, {"push": Vector3(-0.8, 0.0, -0.3).normalized()})
		var box := _corpse_bounds(body)
		var center := Vector3(box.get_center().x, _on(_spot).y, box.get_center().z)
		var span := maxf(box.size.x, maxf(box.size.z, box.size.y))
		var dist := clampf(span * 2.1, 2.8, 4.4)
		for side: Array in [["a", -45.0], ["b", 135.0]]:
			_look(center, dist, 22.0, box.size.y * 0.45, side[1])
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			if img.save_png("/out/stills/%s_%s.png" % [kind, side[0]]) != OK:
				body.free()
				return "failed to save still for %s_%s" % [kind, side[0]]
		body.free()
	return ""


static func _open(_cell: Vector2i) -> Dictionary:
	return {"corners": Vector4.ZERO, "solid": false, "boxes": [] as Array[AABB]}


## The model alone, standing with its eyes out: of one no creature of the game wears yet, or that dies on its face.
func _bare(kind: String) -> Node3D:
	var path := "res://assets/v2/actors/%s_body.glb" % kind
	var body: Node3D = (load(Creature.Bodies.ROWS[kind].glb if Creature.Bodies.ROWS.has(kind) else path) as PackedScene).instantiate()
	view.add_child(body)
	body.position = _on(_spot)
	var bones: Skeleton3D = body.find_children("*", "Skeleton3D", true, false)[0]
	for bone: String in [Rig.KO_EYES_BONE] + Rig.LIDS_SHUT.keys():
		if bones.find_bone(bone) >= 0:
			bones.set_bone_pose_scale(bones.find_bone(bone), Rig.LIDS_SHUT.get(bone, Vector3.ONE))
	return body


## A body lying dead at the spot, whichever way its kind falls.
func _dead(kind: String, heading: float) -> Node3D:
	var body: Node3D = Creature.new(kind, 1)
	view.add_child(body)
	var at := _on(_spot)
	body.present(at, EnemyRecord.told({"phase": "idle", "heading": heading}, kind), 0.0, 1.0, 0.0)
	var end: float = body.fall_seconds
	var hurt := {"push": Vector3(sin(heading), 0.0, cos(heading)) * -1.0}
	if body.falls_limp():
		var blow := _blow(heading + PI)
		blow.at = Vector3.UP * body.chest - blow.toward * 0.15
		var run: Variant = body.fall_by(blow, Ground.new(Vector3.ZERO, _open), at, heading)
		run.pose_at(end)
		hurt = {"fall": {"run": run, "seconds": end}}
	body.present(at, EnemyRecord.told({"phase": "fallen", "heading": heading}, kind), 1.0, end, end, hurt)
	return body


## The dead faces, from where most of the crosses is to be seen, enlarged, and as large as in play.
func _shoot_faces() -> String:
	DirAccess.make_dir_recursive_absolute("/out/faces")
	view.player.visible = false
	Engine.time_scale = 0.0
	var kinds := ALL_SEVEN + OTHERS
	var upright: Array[String] = []
	for kind: String in kinds:
		if not Creature.Bodies.ROWS.has(kind):
			upright.append(kind)
	for i in kinds.size() * 2:
		var kind := kinds[i % kinds.size()]
		if (i >= kinds.size()) != (kind in upright):
			continue
		var body := _bare(kind) if kind in upright else _dead(kind, 0.0)
		var bones: Skeleton3D = body.find_children("*", "Skeleton3D", true, false)[0]
		var eyes := bones.find_bone(Rig.KO_EYES_BONE)
		var at := (bones.global_transform * bones.get_bone_global_pose(eyes)).origin
		var best := [0, 0.0, 0.0]
		for pitch: float in [12.0, 35.0, 60.0]:
			for step in 12:
				var seen := await _crosses_seen(bones, eyes, at, 30.0 * step, pitch)
				if seen > best[0]:
					best = [seen, 30.0 * step, pitch]
		print("face of %s: %d pixels of its crosses seen from %d degrees round and %d up" % [kind, best[0], best[1], best[2]])
		for how: Array in [["near", 1.9, best[2]], ["play", PLAY, 39.0]]:
			_look(at, how[1], how[2], 0.0, best[1])
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if root.get_texture().get_image().save_png("/out/faces/%s_%s%s.png" % [kind, "upright_" if kind in upright else "", how[0]]) != OK:
				return "failed to save the face of %s" % kind
		body.free()
		if best[0] < FACE_DOWN:
			upright.append(kind)
	Engine.time_scale = 1.0
	return ""


## How many pixels change as the crosses are taken away.
func _crosses_seen(bones: Skeleton3D, eyes: int, at: Vector3, yaw: float, pitch: float) -> int:
	_look(at, 1.9, pitch, 0.0, yaw)
	var shots: Array[PackedByteArray] = []
	for size: Vector3 in [Vector3.ONE, Vector3.ONE * 0.001]:
		bones.set_bone_pose_scale(eyes, size)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		image = image.get_region(Rect2i(image.get_width() / 3, image.get_height() / 4, image.get_width() / 3, image.get_height() / 2))
		image.convert(Image.FORMAT_L8)
		shots.append(image.get_data())
	bones.set_bone_pose_scale(eyes, Vector3.ONE)
	var out := 0
	for i in range(0, shots[0].size(), 2):
		out += int(absi(shots[0][i] - shots[1][i]) > 24)
	return out


## The mimic with its claws up, about to come down, and in the cut.
func _shoot_slash() -> String:
	DirAccess.make_dir_recursive_absolute("/out/slash")
	view.player.visible = false
	var mimic: Node3D = Creature.new("chest_mimic", 42)
	view.add_child(mimic)
	var rows := _ticks(mimic, [["idle", 40], ["windup", 46], ["strike", 6], ["recover", 36]], _spot, RIGHT - 0.52)
	for shot: Array in [["top", 69.0], ["falling", 82.0], ["cut", 86.0], ["through", 90.0]]:
		for tick in range(0, int(shot[1]) + 1):
			_show(mimic, rows, tick, null)
		for how: Array in [["near", 3.4, 24.0], ["play", PLAY, 39.0]]:
			_look(_spot, how[1], how[2], 0.45)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			if root.get_texture().get_image().save_png("/out/slash/%s_%s.png" % [shot[0], how[0]]) != OK:
				return "failed to save the slash"
	mimic.free()
	return ""


## The mimic as it stands open, close by and from where the game's camera opens, and its lid from inside and outside.
func _shoot_open() -> String:
	DirAccess.make_dir_recursive_absolute("/out/open")
	view.player.visible = true
	view.player.position = _on(_spot + Vector3(sin(RIGHT), 0.0, cos(RIGHT)) * 1.3)
	var toward := RIGHT - PI * 0.5
	view.player.rotation.y = toward
	var mimic: Node3D = Creature.new("chest_mimic", 42)
	view.add_child(mimic)
	var rows := _ticks(mimic, [["idle", 60]], _spot, toward + 0.35)
	for tick in rows.size():
		_show(mimic, rows, tick, null)
	for shot: Array in [["near", 2.6, 24.0, 0.42, -45.0], ["play", PLAY, 39.0, 0.45, -45.0], ["lid_inside", 1.7, 4.0, 0.62, -20.0],
			["lid_outside", 1.9, 30.0, 0.55, 150.0]]:
		view.player.visible = shot[0] == "play"
		_look(_spot, shot[1], shot[2], shot[3], shot[4])
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if root.get_texture().get_image().save_png("/out/open/%s.png" % shot[0]) != OK:
			return "failed to save the open mimic"
	mimic.free()
	return ""


func _check_chest_identity() -> String:
	var heading := deg_to_rad(-45.0)
	var real := _real_chest()
	real.position = _on(_spot)
	real.rotation.y = heading
	var mimic: Node3D = Creature.new("chest_mimic", 99)
	view.add_child(mimic)
	mimic.present(_on(_spot), {"phase": "still", "heading": heading, "phase_start_tick": 0}, 0.0, 0.0, 0.0)
	view.player.visible = false
	Engine.time_scale = 0.0
	for take: Array in [["near", 4.6, 25.0], ["play", PLAY, 39.0]]:
		_look(_spot, take[1], take[2], 0.30)
		var shots: Array[PackedByteArray] = []
		for shown: Node3D in [real, mimic, real]:
			real.visible = shown == real
			mimic.visible = shown == mimic
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			img.convert(Image.FORMAT_RGB8)
			shots.append(img.get_data())
		if shots[0] != shots[2]:
			Engine.time_scale = 1.0
			real.free(); mimic.free()
			return "real chest pixels varied between frames in %s" % take[0]
		var diff := 0
		for i in range(0, shots[0].size(), 3):
			if shots[0][i] != shots[1][i] or shots[0][i + 1] != shots[1][i + 1] or shots[0][i + 2] != shots[1][i + 2]:
				diff += 1
		print("chest_identity %s: %d pixels differ" % [take[0], diff])
		if diff > 0:
			Engine.time_scale = 1.0
			real.free(); mimic.free()
			return "shut chest_mimic differs from real chest by %d pixels in %s" % [diff, take[0]]
	Engine.time_scale = 1.0
	real.free()
	mimic.free()
	return ""
