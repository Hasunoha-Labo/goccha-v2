extends SceneTree
## Offscreen pictures of the bodies of tools/art/creatures (#423) on the game's own ground, in its light and
## through its camera. Those of folk.py are in what they wear and hold, posed by the human's own clips; those of
## beast.py are in the poses their file holds. They have no motions of their own yet, so nothing of the game
## shows them. folk_sheet.py and monster_sheet.py beside those files put the pictures together.
##
##   --take=near,acts,play,row,crypt,chest,masks   which to draw; all without it. Each writes PNGs and
##                 <take>.json, where each body is in its picture:
##       near      <kind>.png: from the front, the side and the back in one row, and a fourth of people without
##                 their gear
##       acts      <kind>_<pose>.png: near, in each pose of its own but the one it waits in
##       play      <kind>_{ready,runs,strikes}.png: as far off as the game opens, the hero beside it
##       row       meadow.png and crypt.png: the hero and all of them side by side, as far off as that
##       crypt     <kind>.png: beside the hero in the crypt by the start
##       chest     near.png and play.png: the game's chest and next to it all that look like one, shut;
##                 fails if any of them, put where the chest is, changes a single pixel
##       masks     <name>.png: black on white from there, of these bodies and all others of the kind, the
##                 hero, townspeople, two of the monsters the game has, two birds and a chest
##   --only=a,b                     only these bodies, in that order
##
## Bodies and models of gear are looked for in folk_local/ beside this script (not in git) too, where those of
## an earlier commit or of a branch that is not merged can be put to compare.

const Driver := preload("res://explore/tests/driver.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const Daylight := preload("res://explore/daylight.gd")
const MotionMeta := preload("res://actor/motion_meta.gd")
const CreatureFigure := preload("res://actor/creature_figure.gd")
const CharacterParts := preload("res://actor/character_parts.gd")
const Figure := preload("res://actor/protagonist_figure.gd")
const LookWork := preload("res://actor/look_work.gd")
const PersonLook := preload("res://actor/person_look.gd")
const ChestView := preload("res://explore/chest_view.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const HUMAN := "res://assets/v1/actors/actor_player_wanderer_anim.glb"
const HUMAN_META := "res://assets/v1/actors/actor_player_wanderer_motion_meta.json"
const BODIES := "res://assets/v2/actors/"
const LOCAL := "res://explore/tests/folk_local/"
const GEAR: Array[String] = [LOCAL, "res://assets/v2/props/", "res://assets/v1/props/"]
const OUT := "/out"
const PLAY := 15.5
const NEAR := 4.6
## From the front, the side and the back in its gear, and from the front without.
const TURNS: Array[float] = [25.0, 90.0, 205.0, 25.0]
## The room a row of three may take in its picture, in pixels.
const ROW := Vector2(1300, 380)
## The parts of a hand's hold that are the same for everything (rig meta, runtime_sockets).
const HANDS := {"hand_r": "weapon", "hand_l": "offhand_weapon"}
const CALLINGS: Array[String] = ["shopkeeper", "", "", "", "", ""]
const BIRDS: Array[String] = ["kite", "heron"]


## The human's clips, read off one hidden skeleton.
class Clips:
	extends Node3D
	var meta: RefCounted
	var skeleton: Skeleton3D
	var player: AnimationPlayer

	func _init() -> void:
		var model: Node = (load(HUMAN) as PackedScene).instantiate()
		add_child(model)
		visible = false
		meta = MotionMeta.open(HUMAN_META)
		skeleton = model.find_children("*", "Skeleton3D", true, false)[0]
		player = model.find_children("*", "AnimationPlayer", true, false)[0]
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL

	func seek(clip: String, share: float) -> void:
		skeleton.reset_bone_poses()
		player.play(clip, -1.0, 0.0)
		player.seek(player.get_animation(clip).length * share, true)


## One of the bodies with its gear on.
class Body:
	extends Node3D
	var told: Dictionary
	var skeleton: Skeleton3D
	var worn: Array[MeshInstance3D] = []
	## The poses each piece is seen in, all if there are none.
	var only: Array[Array] = []

	func _init(kind: String, clips: Clips) -> void:
		var folder := LOCAL if FileAccess.file_exists(LOCAL + kind + "_body.json") else BODIES
		told = JSON.parse_string(FileAccess.get_file_as_string(folder + kind + "_body.json"))
		var model := _open(folder + str(told.glb_file))
		add_child(model)
		skeleton = model.find_children("*", "Skeleton3D", true, false)[0]
		for row: Dictionary in told.gear:
			_put_on(row, clips)

	static func _open(path: String) -> Node:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var failed := doc.append_from_file(path, state)
		assert(failed == OK, path)
		return doc.generate_scene(state)

	static func mesh(model: String, material: String) -> Mesh:
		if ItemLook.has_model(model):
			return ItemLook.mesh(model, material)
		for folder in GEAR:
			if FileAccess.file_exists(folder + model + ".glb"):
				var scene := _open(folder + model + ".glb")
				var found: MeshInstance3D = scene.find_children("*", "MeshInstance3D", true, false)[0]
				# Models drawn in v2 name every surface vox_ (tools/art/export_glb.py).
				for surface in found.mesh.get_surface_count():
					var paint := found.mesh.surface_get_material(surface)
					paint.resource_name = paint.resource_name.trim_prefix("vox_")
				var shown := ItemLook._paint(found.mesh, MaterialLooks.of(material))
				scene.free()
				return shown
		return null

	## The mesh of a model that is worn as the game has it, in its own colours.
	static func as_it_is(model: String) -> Mesh:
		var scene: Node = (load("res://assets/v2/props/%s.glb" % model) as PackedScene).instantiate()
		var found: Mesh = scene.find_children("*", "MeshInstance3D", true, false)[0].mesh
		scene.free()
		return found

	func _put_on(row: Dictionary, clips: Clips) -> void:
		var shown := mesh(str(row.model), str(row.material)) if row.material != "" else as_it_is(str(row.model))
		if shown == null:
			print("no model of %s: left out" % row.model)
			return
		var holder := BoneAttachment3D.new()
		holder.bone_name = row.bone
		skeleton.add_child(holder)
		var piece := MeshInstance3D.new()
		piece.mesh = shown
		holder.add_child(piece)
		var at := Vector3(row.godot_position[0], row.godot_position[1], row.godot_position[2])
		# About x, y and z of the drawing, which are x, -z and y here.
		var turn := Basis(Vector3.UP, deg_to_rad(row.turn[2])) * Basis(Vector3.FORWARD, deg_to_rad(row.turn[1])) * Basis(Vector3.RIGHT, deg_to_rad(row.turn[0]))
		var place := Transform3D(turn, at)
		if HANDS.has(row.bone) and row.has("grip"):
			# The hand holds the piece by its grip, turned as it turns the hero's sword.
			var hold: Transform3D = clips.meta.socket_transform(clips.meta.socket(HANDS[row.bone]))
			place = Transform3D(hold.basis * turn, at) * Transform3D(Basis.IDENTITY, -Vector3(row.grip[0], row.grip[1], row.grip[2]))
		piece.transform = place
		worn.append(piece)
		only.append(row.only)

	## The poses it can be shown in, the one it waits in first.
	func poses() -> Array:
		return told.get("own_poses", told.get("poses")).keys()

	## A pose of its own: every joint as the file has it, or as it rests.
	func hold(pose: String) -> void:
		for part: MeshInstance3D in skeleton.find_children("*", "MeshInstance3D", true, false):
			part.visible = part in worn or pose not in told.hidden_in
		skeleton.reset_bone_poses()
		for joint: String in told.own_poses[pose]:
			var row: Dictionary = told.own_poses[pose][joint]
			var i := skeleton.find_bone(joint)
			skeleton.set_bone_pose_position(i, Vector3(row.at[0], row.at[1], row.at[2]))
			skeleton.set_bone_pose_rotation(i, Quaternion(row.turn[0], row.turn[1], row.turn[2], row.turn[3]).normalized())
		skeleton.force_update_all_bone_transforms()

	## Every joint is turned in the world as the human's is from its rest: v1's joints have their axes along
	## the cells of the drawing, these along the world's. The pelvis goes as far as the legs are long.
	func take(clips: Clips) -> void:
		var human := clips.skeleton
		for i in skeleton.get_bone_count():
			var from := human.find_bone(skeleton.get_bone_name(i))
			var now := human.get_bone_global_pose(from)
			var rest_at := human.get_bone_global_rest(from)
			var turned := now.basis.orthonormalized() * rest_at.basis.orthonormalized().inverse()
			var above := skeleton.get_bone_parent(i)
			var base := skeleton.get_bone_global_pose(above).basis if above >= 0 else Basis.IDENTITY
			skeleton.set_bone_pose_rotation(i, (base.inverse() * turned).get_rotation_quaternion())
			if above < 0:
				skeleton.set_bone_pose_position(i, skeleton.get_bone_rest(i).origin + (now.origin - rest_at.origin) * float(told.leg))
		skeleton.force_update_all_bone_transforms()


var drive: Driver
var view: Node3D
var clips: Clips
var _takes := PackedStringArray(["near", "acts", "play", "row", "chest", "masks", "crypt"])
var _kinds := PackedStringArray()
var _spot := Vector3.ZERO
var _failure := ""


static func _all() -> PackedStringArray:
	var out := PackedStringArray()
	for file in DirAccess.get_files_at(BODIES):
		if file.ends_with("_body.json"):
			out.append(file.trim_suffix("_body.json"))
	return out


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_kinds = _all()
	for word in OS.get_cmdline_user_args():
		match word.get_slice("=", 0):
			"--take":
				_takes = word.get_slice("=", 1).split(",")
			"--only":
				_kinds = word.get_slice("=", 1).split(",")
	RenderingServer.render_loop_enabled = false
	view = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = DirAccess.create_temp("folk").get_current_dir().path_join("journey")
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	clips = Clips.new()
	root.add_child(clips)
	var stood: Transform3D = view.player.transform
	for take in _takes:
		DirAccess.make_dir_recursive_absolute("%s/%s" % [OUT, take])
		if take == "crypt":
			continue
		_clear()
		view.daylight._apply(Daylight.look(Daylight.UNTIMED, false))
		_spot = _level()
		RenderingServer.render_loop_enabled = true
		await {"near": _near, "acts": _acts, "play": _play, "row": _row, "chest": _chest, "masks": _masks}[take].call()
		RenderingServer.render_loop_enabled = false
	if "crypt" in _takes or "row" in _takes:
		# The driver walks from where he is drawn.
		view.player.transform = stood
		var lost := _go_in()
		_failure = lost if lost != "" else _failure
		RenderingServer.render_loop_enabled = true
		if lost == "":
			await _crypt()
	RenderingServer.render_loop_enabled = true
	clips.free()
	await drive.dispose()
	if _failure != "":
		push_error(_failure)
		quit(1)
		return
	print("GOCCHA_FOLK_SHEET_OK")
	quit()


## Nothing but the ground, what grows on it and the hero.
func _clear() -> void:
	for part: Node in [view.get_node("Hud"), view.objects, view.combat]:
		part.visible = false
	view.camera.attached = false
	view.camera.near = 0.05


## The most level place near the start with nothing standing about it, nor between it and the camera.
func _level() -> Vector3:
	var start: Vector3 = view.port.player_point()
	var best := start
	var least := INF
	for dz in range(-24, 25, 2):
		for dx in range(-24, 25, 2):
			var middle := start + Vector3(dx, 0, dz)
			var low := INF
			var high := -INF
			for z in range(-3, 4):
				for x in range(-3, 4):
					var height: float = view.terrain.height(middle + Vector3(x, 0, z) * 0.6)
					low = minf(low, height if is_finite(height) else 1000.0)
					high = maxf(high, height if is_finite(height) else 2000.0)
			var crowd := 0
			for z in range(-4, 9):
				for x in range(-8, 5):
					var cell := Vector2i(floori(middle.x) + x, floori(middle.z) + z)
					crowd += int(not view.terrain.standing_in(cell).is_empty() or not view.land.standing_in(cell).is_empty())
			var off := high - low + 0.3 * crowd + 0.002 * Vector2(dx, dz).length()
			if off < least:
				least = off
				best = middle
	return best


func _on(at: Vector3) -> Vector3:
	return Vector3(at.x, view.terrain.height(at), at.z)


func _across() -> Vector3:
	return Vector3(view.camera.global_basis.x.x, 0.0, view.camera.global_basis.x.z).normalized()


func _look(at: Vector3, distance: float, pitch := 39.0, height := 0.35) -> void:
	view.camera.look = at + Vector3.UP * (height - 0.35)
	view.camera.distance = distance
	view.camera.yaw = -45.0
	view.camera.pitch = pitch
	view.camera.follow(view.camera.look, 0.0)
	view.terrain.show_around(at, view.player.position)


func _save(name: String) -> void:
	for i in 2:
		await RenderingServer.frame_post_draw
	assert(root.get_texture().get_image().save_png("%s/%s.png" % [OUT, name]) == OK, name)


func _note(name: String, rows: Dictionary) -> void:
	var file := FileAccess.open("%s/%s.json" % [OUT, name], FileAccess.WRITE)
	file.store_string(JSON.stringify(rows, " "))
	file.close()


## The box in the picture round everything of a body: [left, top, right, bottom].
func _box(body: Node3D) -> Array:
	var low := Vector2.INF
	var high := -Vector2.INF
	for point in _points(body):
		var at: Vector2 = view.camera.unproject_position(point)
		low = low.min(at)
		high = high.max(at)
	return [low.x, low.y, high.x, high.y]


## The points of a body where its bones hold them, in the world; every fourth will do for its outline.
static func _points(body: Node3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for mesh: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null or not mesh.is_visible_in_tree():
			continue
		var held: Array[Transform3D] = []
		var held_at := mesh.global_transform
		var holder := mesh.get_parent() as BoneAttachment3D
		if holder != null:
			# The holder itself follows its bone a frame late.
			var bones := holder.get_parent() as Skeleton3D
			held_at = bones.global_transform * bones.get_bone_global_pose(bones.find_bone(holder.bone_name)) * mesh.transform
		if mesh.skin != null:
			var skeleton: Skeleton3D = mesh.get_node(mesh.skeleton)
			for i in mesh.skin.get_bind_count():
				var bone := mesh.skin.get_bind_bone(i)
				if bone < 0:
					bone = skeleton.find_bone(mesh.skin.get_bind_name(i))
				held.append(skeleton.global_transform * skeleton.get_bone_global_pose(bone) * mesh.skin.get_bind_pose(i))
		for surface in mesh.mesh.get_surface_count():
			var arrays := mesh.mesh.surface_get_arrays(surface)
			var at: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for i in range(0, at.size(), 4):
				if held.is_empty():
					out.append(held_at * at[i])
					continue
				var each: int = arrays[Mesh.ARRAY_BONES].size() / at.size()
				var place := Vector3.ZERO
				for k in each:
					var weight: float = arrays[Mesh.ARRAY_WEIGHTS][i * each + k]
					if weight > 0.0:
						place += held[arrays[Mesh.ARRAY_BONES][i * each + k]] * at[i] * weight
				out.append(place)
	return out


func _new(kind: String, at: Vector3, turned: float) -> Body:
	var body := Body.new(kind, clips)
	view.add_child(body)
	body.position = _on(at)
	# 0 looks out of the picture at who sees it.
	body.rotation.y = deg_to_rad(-45.0 + turned)
	return body


func _pose(body: Body, pose: String) -> void:
	if body.told.has("own_poses"):
		body.hold(pose)
		return
	var row: Array = body.told.poses[pose]
	clips.seek(str(row[0]), float(row[1]))
	body.take(clips)
	for joint: String in row[2] if row.size() > 2 else {}:
		var i := body.skeleton.find_bone(joint)
		var on := Basis(Vector3.UP, deg_to_rad(row[2][joint][1])) * Basis(Vector3.RIGHT, deg_to_rad(row[2][joint][0]))
		var turned := on * body.skeleton.get_bone_global_pose(i).basis
		var above := body.skeleton.get_bone_global_pose(body.skeleton.get_bone_parent(i)).basis
		body.skeleton.set_bone_pose_rotation(i, (above.inverse() * turned).get_rotation_quaternion())
		body.skeleton.force_update_all_bone_transforms()
	for i in body.worn.size():
		body.worn[i].visible = body.only[i].is_empty() or pose in body.only[i]


func _near() -> void:
	var out := {}
	view.player.visible = false
	for kind in _kinds:
		var bodies: Array[Body] = []
		for i in TURNS.size():
			bodies.append(_new(kind, _spot, TURNS[i]))
			_pose(bodies[i], "ready")
		if bodies[0].told.has("own_poses"):
			bodies.pop_back().free()
		else:
			# The last shows what is under it all.
			for piece in bodies[-1].worn:
				piece.visible = false
		var off := NEAR
		_look(_spot, off, 14.0, 0.5)
		var apart := 1.0
		_line_up(bodies, apart)
		while not _clear_of_each_other(bodies):
			apart += 0.05
			_line_up(bodies, apart)
		while not _fits(bodies):
			off += 0.2
			_look(_spot, off, 14.0, 0.5)
		out[kind] = bodies.map(_box)
		await _save("near/%s" % kind)
		for body in bodies:
			body.free()
	view.player.visible = true
	_note("near/near", out)


func _acts() -> void:
	var out := {}
	view.player.visible = false
	for kind in _kinds:
		var body := _new(kind, _spot, TURNS[0])
		for pose: String in body.poses().slice(1):
			_pose(body, pose)
			# As near as all of it is in the picture, and in its middle.
			var off := NEAR
			var high := 0.5
			_look(_spot, off, 14.0, high)
			while not _fits([body]):
				var box := _box(body)
				off += 0.2
				high = clampf(high - (box[1] + box[3] - root.get_visible_rect().size.y) * 0.0004, 0.3, 1.4)
				_look(_spot, off, 14.0, high)
			out["%s_%s" % [kind, pose]] = [_box(body)]
			await _save("acts/%s_%s" % [kind, pose])
		body.free()
	view.player.visible = true
	_note("acts/acts", out)


## The game's own chest, as it stands shut.
func _real_chest() -> Node3D:
	var chests := ChestView.new()
	view.add_child(chests)
	chests._make(0)
	return chests


func _pixels() -> PackedByteArray:
	for i in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image().get_data()


## Up to a dozen places at which two pictures differ, each with both colours.
func _others(one: PackedByteArray, other: PackedByteArray) -> Array:
	var out := []
	if one == other:
		return out
	var wide := int(root.get_texture().get_size().x)
	var each := one.size() / int(wide * root.get_texture().get_size().y)
	for at in range(0, one.size(), each):
		if one.slice(at, at + 3) != other.slice(at, at + 3):
			out.append([at / each % wide, at / each / wide, Array(one.slice(at, at + 3)), Array(other.slice(at, at + 3))])
			if out.size() == 12:
				break
	return out


func _chest() -> void:
	var alike: Array[Body] = []
	for kind in _kinds:
		var body := _new(kind, _spot, 0.0)
		if "shut" in body.poses():
			_pose(body, "shut")
			alike.append(body)
		else:
			body.free()
	var real := _real_chest()
	real.rotation.y = deg_to_rad(-45.0)
	view.player.visible = false
	# What sways with the time stands still.
	Engine.time_scale = 0.0
	var out := {}
	for take: Array in [["near", 4.6, 25.0], ["play", PLAY, 39.0]]:
		_look(_spot, take[1], take[2], 0.3)
		var shots: Array[PackedByteArray] = []
		for shown: Node3D in [real] + alike + [real]:
			for other: Node3D in [real] + alike:
				other.visible = other == shown
				other.position = _on(_spot)
			shots.append(await _pixels())
		# Where the picture is another than with the chest itself there, which is taken again at the end to see
		# that nothing else changes it.
		var off := {}
		if shots[-1] != shots[0]:
			_failure = "the chest itself differs from one picture to the next in %s" % take[0]
		for i in alike.size():
			var kind := str(alike[i].told.asset_id)
			var spots := _others(shots[0], shots[i + 1])
			off[kind] = spots.size()
			if not spots.is_empty():
				_failure = "%s is told from a chest in %s: %s" % [kind, take[0], spots]
		out["%s_pixels_off" % take[0]] = off
		# The three side by side.
		var all: Array[Node3D] = [real]
		all.append_array(alike)
		for i in all.size():
			all[i].visible = true
			all[i].position = _on(_spot + _across() * (i - 0.5 * (all.size() - 1)) * 1.0)
		out[take[0]] = all.map(_box)
		await _save("chest/%s" % take[0])
	Engine.time_scale = 1.0
	for body in alike:
		body.free()
	real.free()
	view.player.visible = true
	_note("chest/chest", out)


static func _around(boxes: Array) -> Rect2:
	var out := Rect2(boxes[0][0], boxes[0][1], 0, 0)
	for box: Array in boxes:
		out = out.expand(Vector2(box[0], box[1])).expand(Vector2(box[2], box[3]))
	return out


func _line_up(bodies: Array[Body], apart: float) -> void:
	for i in bodies.size():
		bodies[i].position = _on(_spot + _across() * (i - 0.5 * (bodies.size() - 1)) * apart)


func _clear_of_each_other(bodies: Array[Body]) -> bool:
	for i in range(1, bodies.size()):
		if _box(bodies[i])[0] < _box(bodies[i - 1])[2] + 14.0:
			return false
	return true


func _fits(bodies: Array[Body]) -> bool:
	var row := _around(bodies.map(_box))
	return row.size.x <= ROW.x and row.size.y <= ROW.y and Rect2(Vector2.ZERO, root.get_visible_rect().size).grow(-12.0).encloses(row)


func _play() -> void:
	var out := {}
	_look(_spot, PLAY)
	view.player.position = _on(_spot - _across() * 0.55)
	view.player.rotation.y = deg_to_rad(-20.0)
	for kind in _kinds:
		var body := _new(kind, _spot + _across() * 0.45, 25.0)
		for pose: String in body.poses():
			_pose(body, pose)
			out["%s_%s" % [kind, pose]] = {"body": _box(body), "hero": _hero_box()}
			await _save("play/%s_%s" % [kind, pose])
		body.free()
	_note("play/play", out)


func _row() -> void:
	_look(_spot, PLAY)
	await _beside_the_hero("row/meadow", _spot - _across() * 0.5 * _kinds.size(), _across())


## He at `from`, and from him on one after the other, a metre and more apart.
func _beside_the_hero(name: String, from: Vector3, way: Vector3) -> void:
	view.player.position = _on(from)
	view.player.rotation.y = deg_to_rad(-20.0)
	var bodies: Array[Body] = []
	for i in _kinds.size():
		bodies.append(_new(_kinds[i], from + way * 1.15 * (i + 1), 25.0))
		_pose(bodies[i], "ready")
	var told := {"hero": _hero_box()}
	for i in bodies.size():
		told[_kinds[i]] = _box(bodies[i])
	_note(name, told)
	await _save(name)
	for body in bodies:
		body.free()


func _hero_box() -> Array:
	return _box(view.player)


## Black on white from where the game looks, one body to a picture.
func _masks() -> void:
	var out := {}
	_look(_spot, PLAY)
	view.player.position = _on(_spot)
	view.player.rotation.y = deg_to_rad(-20.0)
	var shown := {"hero": view.player}
	for kind in _all():
		var body := _new(kind, _spot, 25.0)
		_pose(body, "ready")
		shown[kind] = body
	for bird in BIRDS:
		var model: Node3D = (load("res://wildlife/bodies/%s.glb" % bird) as PackedScene).instantiate()
		view.add_child(model)
		model.position = _on(_spot)
		model.rotation.y = deg_to_rad(-20.0)
		shown[bird] = model
	shown["chest"] = _real_chest()
	shown["chest"].position = _on(_spot)
	shown["chest"].rotation.y = deg_to_rad(-20.0)
	for i in CALLINGS.size():
		var person := Figure.new(i + 1)
		person.auto_advance = false
		view.add_child(person)
		var look := PersonLook.of(i + 1, CALLINGS[i])
		assert(LookWork.ready(person.body(), look.parts, look.colours, true))
		person.body().show_character(CharacterParts.look_key(look.parts, look.colours))
		person.teleport(_on(_spot), deg_to_rad(-20.0))
		shown["person_%d" % i] = person
	for kind: String in ["lizard_lancer", "crypt_guardian"]:
		var other := CreatureFigure.new(kind, 0)
		view.add_child(other)
		other.present(_on(_spot), {"phase": "idle", "heading": deg_to_rad(-20.0), "phase_start_tick": 0}, 0.0, 0.0, 0.3)
		shown[kind] = other
	var white := Environment.new()
	white.background_mode = Environment.BG_COLOR
	white.background_color = Color.WHITE
	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color.BLACK
	var parts: Array[Node] = view.get_children().filter(func(node: Node) -> bool:
		return node is Node3D and node != view.camera and node not in shown.values() and (node as Node3D).visible)
	for node: Node3D in parts:
		node.visible = false
	view.camera.environment = white
	for name: String in shown:
		for other: String in shown:
			shown[other].visible = other == name
		for mesh: MeshInstance3D in shown[name].find_children("*", "MeshInstance3D", true, false):
			mesh.material_override = black
		out[name] = _box(shown[name])
		await _save("masks/%s" % name)
	for name: String in shown:
		if name == "hero":
			for mesh: MeshInstance3D in view.player.find_children("*", "MeshInstance3D", true, false):
				mesh.material_override = null
		else:
			shown[name].free()
	view.player.visible = true
	view.camera.environment = null
	for node: Node3D in parts:
		node.visible = true
	_note("masks/masks", out)


## Walks from the start of the journey down into the crypt.
func _go_in() -> String:
	view.camera.attached = true
	var port: RefCounted = view.port
	var failure := PastCreature.walk(drive, Vector2(drive.here().x, port.landmark_point().z + 4.0))
	var gate := Driver.nearest_gate(port)
	if failure == "" and not gate.is_empty():
		failure = drive.walk_to(Vector2(gate.position) / GocchaExplore.UNITS_PER_TILE, func() -> String: return "")
	if failure != "" or not port.stairs.available:
		return "no way in: " + failure
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.unicode = 62
		key.pressed = pressed
		root.push_input(key)
	for i in 30:
		drive.frame()
	return CryptByStart.go(port, CryptByStart.DOWN[0].slice(1, 2), drive.frame)


func _crypt() -> void:
	var out := {}
	for i in 30:
		drive.frame()
	_clear()
	var here: Vector3 = view.player.position
	_look(here, PLAY)
	# Down the passage from the hero, on its floor.
	var way := _across().rotated(Vector3.UP, -PI / 4)
	if "row" in _takes:
		_look(here + way * 0.5 * _kinds.size(), PLAY)
		await _beside_the_hero("row/crypt", here, way)
	if "crypt" not in _takes:
		return
	_look(here, PLAY)
	view.player.rotation.y = deg_to_rad(-20.0)
	for kind in _kinds:
		var body := _new(kind, here + way * 1.4, 25.0)
		_pose(body, "ready")
		out[kind] = {"body": _box(body), "hero": _hero_box()}
		await _save("crypt/%s" % kind)
		body.free()
	_note("crypt/crypt", out)
