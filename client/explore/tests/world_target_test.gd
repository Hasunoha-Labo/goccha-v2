extends SceneTree
## Pointing at things in the world, the menu a short right click opens on them and the orders
## they take, through real mouse and key events on a scripted world that answers each reach and
## records each command. What a pixel shows is judged by a walk over every drawn triangle that
## shares nothing with the pointer's own search.
## Run offscreen with --capture for the menus as a person sees them.
## just pixels:

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const WorldPort := preload("res://explore/world_port.gd")
const LootRows := preload("res://explore/loot/loot_rows_test.gd")

const START := Vector2(16.5, 20.5)
const FOE := 3
const BODY := 4
const SWORD := 11
const HERB := 12
const ARMOR := 13
## A second armour of the same name and look, light enough to carry.
const LIGHT := 14
const PERSON := 21
const KEEPER := 22
const NEAR_KEEPER := 23
const UNIT := GocchaExplore.UNITS_PER_TILE
const WAIT := 400


## Walks its orders in a straight line and answers by distance, as the world does: a blow
## within 1.4 tiles, a hand within 1.
class Field extends ScriptedWorld:
	var foes := {}
	var things := {}
	var people := {}
	## People out of sight, still listed as last seen.
	var unseen_people := {}
	## Those of `people` who keep a shop.
	var traders := []
	## How fast those of `people` who are on their way walk [tiles per tick].
	var strides := {}
	var answers := {}
	## Refusals that only lifting a thing meets. The real world answers a question and the lifting
	## alike; the orders must hold even when the two differ.
	var lifted := {}
	var recovering := 0
	var hp := 36
	var log: Array = []
	var carried: Array = []
	## What each fallen body still carries, as query_loot answers it.
	var loot := {}
	var entrance := Vector2(INF, INF)
	## A body in the way: a walk ends this far before it [tiles], as the world reports.
	var blocker := Vector2(INF, INF)
	var stopped := []

	func _distance(to: Vector2) -> float:
		return _position.distance_to(to)

	func move_to(to: Vector2i) -> String:
		log.append(["move_to", to])
		return super(to)

	func stop() -> String:
		log.append(["stop"])
		return super()

	func set_move(direction: Vector2) -> String:
		if direction != Vector2.ZERO:
			log.append(["set_move", direction])
		return super(direction)

	func advance(usec: int) -> Array[Dictionary]:
		var before := _tick
		var events := super(usec)
		for i in _tick - before:
			recovering = maxi(recovering - 1, 0)
			for id: int in strides:
				people[id] += strides[id]
			if _destination == null:
				continue
			var goal := Vector2(_destination) / UNIT
			var next := _position.move_toward(goal, SPEED * GocchaExplore.TICK_USEC / 1_000_000.0)
			if next.distance_to(blocker) < 0.64:
				_destination = null
				events.append({"type": "unreachable", "tick": _tick - (_tick - before) + i + 1})
				stopped.append(_position)
				continue
			_position = next
			if _position.is_equal_approx(goal):
				_destination = null
		look()
		return events

	func query_attack(id: int) -> String:
		if not foes.has(id) or foes[id].phase == "fallen":
			return "unavailable"
		if recovering > 0:
			return "busy"
		return "" if _distance(foes[id].at) <= 1.4 else "out_of_reach"

	func attack(id: int) -> String:
		var answer := query_attack(id)
		log.append(["attack", id, answer])
		if answer == "":
			recovering = 44
			_destination = null
		return answer

	## One in `answers` as "looks_heavy" is refused here and still lifted.
	func query_pick_up(id: int) -> String:
		if answers.get(id) == "looks_heavy" and _distance(things[id].at) <= 1.0:
			return "too_heavy"
		return _judge(id)

	func _judge(id: int) -> String:
		if hp == 0:
			return "fallen"
		if not things.has(id) or not things[id].visible:
			return "unavailable"
		return "out_of_reach" if _distance(things[id].at) > 1.0 else answers.get(id, "").trim_prefix("looks_heavy")

	func pick_up(id: int, _x := -1, _y := -1) -> String:
		var answer := _judge(id)
		if answer == "":
			answer = lifted.get(id, "")
		log.append(["pick_up", id, answer])
		if answer == "":
			carried.append(things[id])
			things.erase(id)
		return answer

	func query_ground() -> Dictionary:
		var near := things.keys().filter(func(id: int) -> bool:
			return things[id].visible and _distance(things[id].at) <= 1.0)
		return {"reason": "fallen" if hp == 0 else "", "take_all_blocked": "", "items": near.map(func(id: int) -> Dictionary:
			return LootRows.good_row(id, {"name": things[id].name, "weight_g": 100, "slot": "", "identified": true,
				"description": "", "appearance": things[id].look, "actions": ["take"], "width": 1, "height": 1}))}

	func bag_action(id: Variant, action: Variant, _x: Variant, _y: Variant) -> String:
		log.append(["bag_action", id, action])
		return ""

	func query_loot(id: Variant) -> Dictionary:
		var reason := ""
		if hp == 0:
			reason = "fallen"
		elif not foes.has(id) or foes[id].phase != "fallen" or not foes[id].get("seen", true):
			reason = "unavailable"
		elif _distance(foes[id].at) > 1.0:
			reason = "out_of_reach"
		if reason != "":
			return {"reason": reason, "items": []}
		return {"reason": "", "items": loot.get(id, []).duplicate(true), "take_all_blocked": ""}

	func query_trade(id: Variant) -> Dictionary:
		var answer := super(id)
		if hp == 0:
			answer.reason = "fallen"
		elif people.has(id) and _distance(people[id]) > near:
			pass
		elif id in traders and people.has(id) and not unseen_people.has(id):
			answer.reason = "" if _distance(people[id]) <= 1.5 else "out_of_reach"
		return answer

	func loot_action(id: Variant, item: Variant, action: Variant, _x := -1, _y := -1) -> String:
		log.append(["loot_action", id, item, action])
		var left: Array = loot[id].filter(func(row: Dictionary) -> bool: return action != "take_all" and row.observed_id != item)
		if left.size() == loot[id].size():
			return "unavailable"
		loot[id] = left
		return ""

	func stairs_snapshot() -> Dictionary:
		return {"available": _distance(entrance) <= 1.0, "return_at": null, "place": "", "ways": []}

	func use_stairs() -> String:
		log.append(["use_stairs"])
		return "no_stairs"

	func snapshot() -> Dictionary:
		var state := super()
		if entrance.is_finite():
			state.entities = [{"id": 1, "kind": "dungeon_entrance", "cell": Vector2i(entrance.floor()),
				"position": Vector2i(entrance * UNIT), "visible": true, "last_seen_tick": _tick}]
		return state

	func object_snapshot() -> Dictionary:
		var combatants := [{"observed_id": 0, "kind": "player", "position": Vector2i(_position * UNIT), "heading": 0.0,
			"phase": "fallen" if hp == 0 else "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "",
			"armor": "", "hp": hp, "max_hp": 36}]
		for id: int in foes:
			var foe: Dictionary = foes[id]
			if foe.get("seen", true):
				combatants.append({"observed_id": id, "kind": "iron_beetle", "position": Vector2i(foe.at * UNIT),
					"heading": 0.6, "phase": foe.phase, "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "",
					"armor": "scale_armor" if foe.phase != "fallen" else ""})
		var bag: Array = []
		for thing: Dictionary in carried:
			bag.append({"name": thing.name, "observed_id": 100 + bag.size(), "count": 1, "weight_g": 100, "slot": "",
				"equipped": false, "identified": true, "description": "", "appearance": thing.look, "actions": ["move", "drop"],
				"x": bag.size(), "y": 0, "width": 1, "height": 1, "rotated": false})
		return {"combatants": combatants, "items": things.keys().map(func(id: int) -> Dictionary:
				return {"name": things[id].name if _distance(things[id].at) <= near else "", "observed_id": id, "appearance": things[id].look,
					"visible": things[id].visible, "position": Vector2i(things[id].at * UNIT), "last_seen_tick": 0}),
			"residents": people.keys().map(func(id: int) -> Dictionary: return {"name": "ミナ" if _distance(people[id]) <= near else "", "observed_id": id,
				"visible": not unseen_people.has(id), "position": Vector2i(people[id] * UNIT), "velocity": strides.get(id, Vector2.ZERO), "last_seen_tick": 0}),
			"bag": {"items": bag, "used_slots": bag.size(), "max_slots": 32, "weight_g": 100 * bag.size(), "max_weight_g": 29000}}


## A box as tall as a person stands in for the figure, so every triangle of it is known.
class Dummy extends "res://explore/tests/recording_figure.gd":
	func _init() -> void:
		var body := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.4, 1.0, 0.3)
		body.mesh = box
		body.position.y = 0.5
		add_child(body)


var drive: Driver
var field: Field
var judged := {}


func _initialize() -> void:
	if DisplayServer.get_name() != "headless":
		Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	# The marker tells tools/offscreen/run.sh to keep the captures, so only a passing run prints it.
	await CaseRunner.run(self, _cases(), _finish, func(n: int) -> String:
		print("GOCCHA_%s_OK" % get_script().resource_path.get_file().get_basename().to_upper())
		return "%s: %d cases %s" % [get_script().resource_path.get_file(), n, judged])


func _cases() -> Array:
	return [_the_first_face_names_the_target, _a_bent_body_is_met_where_it_stands, _a_short_click_is_no_drag,
			_the_menu_keeps_its_clicks, _menus_list_what_can_be_done, _enemy_names_come_from_definitions,
			_who_it_is_is_told_only_near, _menus_fit_every_window]


func _finish() -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()


func _open(setup: Callable, real_figure := false) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	var cells := ScriptedWorld.meadow(Vector2i(34, 34))
	field = Field.new(cells, START)
	setup.call()
	drive = Driver.new(self, field, null if real_figure else Dummy.new())
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()


func _thing(name: String, at: Vector2, look := "") -> Dictionary:
	return {"name": name, "at": at, "look": look, "visible": true}


func _foe(at: Vector2, phase := "idle") -> Dictionary:
	return {"at": at, "phase": phase}


## Two creatures side by side, one of them fallen, things beside and under them, a person, the
## player and a tower in front: at every pixel of a grid the pointer names what is drawn there.
func _the_first_face_names_the_target() -> String:
	await _open(func() -> void:
		field.truth[Vector2i(13, 20)].feature = "landmark"
		field.look()
		field.foes = {FOE: _foe(Vector2(16.2, 18.6)), BODY: _foe(Vector2(16.8, 18.5), "fallen")}
		field.things = {SWORD: _thing("剣", Vector2(15.9, 19.3), "iron_sword"), HERB: _thing("包み", Vector2(16.55, 19.0)),
			ARMOR: _thing("鱗鎧", Vector2(12.6, 19.4), "scale_armor")}
		field.people = {PERSON: Vector2(12.4, 19.0)})
	var seen := {}
	for look: Array in [[0.0, 0.0], [45.0, -20.0], [-90.0, -25.0], [150.0, 10.0]]:
		drive.tap(KEY_C)
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(look[0], look[1]) / Driver.DEGREES_PER_PIXEL)
		for i in 4:
			drive.wheel(MOUSE_BUTTON_WHEEL_UP)
		drive.frame(0.0)
		var failure := _judge(Vector3(16.5, 0.5, 18.9), 130, seen)
		if failure == "":
			failure = _judge(Vector3(12.6, 0.5, 19.2), 90, seen)
		if failure == "":
			failure = _judge(Vector3(16.5, 0.5, 20.5), 60, seen)
		if failure != "":
			return "view %s: %s" % [look, failure]
	judged = seen
	for wanted in ["foe 3", "body 4", "item 11", "item 12", "item 13", "person 21", "self", "ground"]:
		if seen.get(wanted, 0) < 8:
			return "the views show too little of %s: %s" % [wanted, seen]
	return ""


func _judge(around: Vector3, half: int, seen: Dictionary) -> String:
	var camera: Camera3D = drive.view.camera
	var centre := camera.unproject_position(around).round()
	var faces := {}
	for id: int in field.foes:
		faces["%s %d" % ["body" if field.foes[id].phase == "fallen" else "foe", id]] = _faces(drive.view.combat.creatures[id])
	for id: int in field.things:
		faces["item %d" % id] = _faces(drive.view.objects._markers[id].get_node("Body"))
	for id: int in field.people:
		faces["person %d" % id] = _faces(drive.view.objects._markers[id])
	faces["self"] = _faces(drive.view.player)
	var models := DrawnHit.new(drive.view)
	for x in range(-half, half + 1, 10):
		for y in range(-half, half + 1, 10):
			var screen := centre + Vector2(x, y) + Vector2(0.37, 0.41)
			var from := camera.project_position(screen, camera.near)
			var along := camera.project_ray_normal(screen)
			var first := "nothing"
			var nearest := INF
			for drawn: Dictionary in [DrawnHit.under(drive.view.terrain, camera, screen), models.thing(camera, screen)]:
				if not drawn.is_empty() and drawn.along < nearest:
					nearest = drawn.along
					first = "ground"
			for label: String in faces:
				var distance := from.distance_to(DrawnHit.first_face(faces[label], from, along))
				# Faces that coincide to a millimetre have no front one.
				if absf(distance - nearest) < 0.006:
					first = "either"
				elif distance < nearest:
					nearest = distance
					first = label
			if first == "either":
				continue
			var found: Dictionary = drive.view.pointer.at(screen)
			var got: String = found.get("kind", "nothing") + (" %d" % found.id if found.has("id") else "")
			if got != first:
				return "at %s the pointer names %s where %s is drawn" % [screen, got, first]
			seen[first] = seen.get(first, 0) + 1
	return ""


## The real figure, bent by its bones in mid-stride: every joint is covered by the body and the
## air beside it is not. Where the engine really draws, its own baked pose judges every pixel.
func _a_bent_body_is_met_where_it_stands() -> String:
	await _open(func() -> void: pass, true)
	drive.hold(KEY_RIGHT, true)
	for i in 10:
		drive.frame()
	var skeleton: Skeleton3D = drive.view.player.skeleton()
	var camera: Camera3D = drive.view.camera
	for i in 6:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	drive.frame(0.0)
	var failure := ""
	for bone in ["head", "chest", "hand_l", "hand_r", "shin_l", "shin_r"]:
		var joint := skeleton.find_bone(bone)
		if joint < 0:
			failure = "no bone %s" % bone
			break
		var at := camera.unproject_position((skeleton.global_transform * skeleton.get_bone_global_pose(joint)).origin)
		if drive.view.pointer.at(at).get("kind") != Pointer.SELF:
			failure = "the pointer misses the %s at %s" % [bone, at]
		if drive.view.pointer.at(at + Vector2(140, 0)).get("kind") == Pointer.SELF:
			failure = "the pointer meets the body beside the %s" % bone
	if failure == "" and DisplayServer.get_name() != "headless":
		failure = _judge(drive.view.player.position + Vector3(0, 0.5, 0), 110, judged)
	drive.hold(KEY_RIGHT, false)
	return failure


func _faces(body: Node3D) -> PackedVector3Array:
	var faces := PackedVector3Array()
	for part: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
		if part.name != "Ring" and part.is_visible_in_tree():
			faces.append_array(part.global_transform * (part.mesh.get_faces() if part.skin == null else _posed(part)))
	return faces


## The triangles of a part bent by its bones, as it stands now. Where the engine really draws
## it bakes them itself, from the pose it would draw next: the bones reach the renderer only
## at the skeleton's deferred update, and no engine frame passes between the driver's frames.
## Headless it keeps no skeleton to bake from, so the bones are applied here: each corner by
## its weights, through the bone's pose and the skin's bind.
func _posed(part: MeshInstance3D) -> PackedVector3Array:
	var skeleton := part.get_node(part.skeleton) as Skeleton3D
	if DisplayServer.get_name() != "headless":
		skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
		return part.bake_mesh_from_current_skeleton_pose().get_faces()
	var binds: Array[Transform3D] = []
	for bind in part.skin.get_bind_count():
		var bone := part.skin.get_bind_bone(bind)
		if bone < 0:
			bone = skeleton.find_bone(part.skin.get_bind_name(bind))
		binds.append(skeleton.get_bone_global_pose(bone) * part.skin.get_bind_pose(bind))
	var faces := PackedVector3Array()
	for surface in part.mesh.get_surface_count():
		var arrays := part.mesh.surface_get_arrays(surface)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var each := bones.size() / points.size()
		var bent := PackedVector3Array()
		bent.resize(points.size())
		for i in points.size():
			for k in each:
				if weights[i * each + k] > 0.0:
					bent[i] += binds[bones[i * each + k]] * points[i] * weights[i * each + k]
		var corners: Variant = arrays[Mesh.ARRAY_INDEX]
		for corner: int in (corners if corners != null else range(bent.size())):
			faces.append(bent[corner])
	return faces


## A pixel on which `kind` (and `id`) is what the pointer names.
func _pixel(around: Vector2, kind: String, id := 0) -> Vector2:
	var camera: Camera3D = drive.view.camera
	var centre := camera.unproject_position(drive.view.pointer.on_ground(Vector3(around.x, 0, around.y)))
	var seen := {}
	for ring in range(0, 120, 3):
		for step in 12:
			var at := centre + Vector2.from_angle(step * TAU / 12) * ring
			var found: Dictionary = drive.view.pointer.at(at)
			if found.get("kind") == kind and found.get("id", 0) == id:
				return at
			var named := "%s %s" % [found.get("kind", "nothing"), found.get("id", "")]
			seen[named] = seen.get(named, 0) + 1
	push_error("%s %d is not drawn around %s (%s, shown %s): the pointer meets %s" % [kind, id, around, centre,
			drive.view.objects.shown(id) != null if kind == Pointer.ITEM else "-", seen])
	return Vector2.INF


func _click_on(button: MouseButton, at: Vector2) -> void:
	if not at.is_finite():
		push_error("the target of the click is not on screen")
	drive.click(button, at)


func _menu() -> Control:
	return drive.view.menu


func _button(event: MouseButton, at: Vector2, pressed: bool) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = event
	click.position = at
	click.pressed = pressed
	drive._mouse(click)


func _move(at: Vector2, by: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.relative = by
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	drive._mouse(motion)


func _labels() -> Array:
	if not _menu().is_open():
		return []
	return _menu().menu._main_box.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)


## Opens the menu on `kind` by a right click and presses the entry called `label`.
func _choose(around: Vector2, kind: String, id: int, label: String) -> String:
	var at := _pixel(around, kind, id)
	if not at.is_finite():
		return "%s %d is not on screen" % [kind, id]
	var before := field.log.size()
	drive.click(MOUSE_BUTTON_RIGHT, at)
	if field.log.size() != before:
		return "opening the menu sent %s" % [field.log.slice(before)]
	await process_frame
	return await _press(label)


func _press(label: String) -> String:
	for button: Button in _menu().menu.find_children("*", "Button", true, false):
		if button.text == label and button.is_visible_in_tree() and not button.disabled:
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
			return "" if not _menu().is_open() else "%s did not close the menu" % label
	return "no entry %s in %s" % [label, _labels()]


func _sent(command: String) -> Array:
	return field.log.filter(func(entry: Array) -> bool: return entry[0] == command)


## Runs until `done`, at most WAIT frames.
func _until(done: Callable) -> bool:
	for i in WAIT:
		if done.call():
			return true
		drive.frame()
	return false


func _a_short_click_is_no_drag() -> String:
	await _open(func() -> void: field.foes = {FOE: _foe(Vector2(16.5, 17.0))})
	var at := _pixel(Vector2(16.5, 17.0), Pointer.FOE, FOE)
	var yaw: float = drive.view.camera.yaw
	for moves: Array in [[], [Vector2(3, 2)], [Vector2(5, 0), Vector2(-4, 1)]]:
		_button(MOUSE_BUTTON_RIGHT, at, true)
		if _menu().is_open():
			return "the menu opened on the press"
		for by: Vector2 in moves:
			_move(at + by, by)
		_button(MOUSE_BUTTON_RIGHT, at, false)
		if not _menu().is_open() or drive.view.camera.yaw != yaw:
			return "a click that moved %s opened %s and turned to %s" % [moves, _menu().is_open(), drive.view.camera.yaw]
		drive.tap(KEY_ESCAPE)
		if _menu().is_open():
			return "Esc left the menu open"
	# Past the slop the view turns by the whole way the hand went, and no menu opens, wherever
	# the button is let go.
	for moves: Array in [[Vector2(4, 0), Vector2(4, 0)], [Vector2(30, 0), Vector2(-30, 0)]]:
		yaw = drive.view.camera.yaw
		_button(MOUSE_BUTTON_RIGHT, at, true)
		var total := Vector2.ZERO
		for by: Vector2 in moves:
			total += by
			_move(at + total, by)
		_button(MOUSE_BUTTON_RIGHT, at + total, false)
		if _menu().is_open() or absf(drive.view.camera.yaw - yaw + total.x * Driver.DEGREES_PER_PIXEL) > 0.001:
			return "a drag over %s opened %s, yaw %s to %s" % [moves, _menu().is_open(), yaw, drive.view.camera.yaw]
	# A press whose release was lost, or that outlived the focus, is no click.
	for lost in ["motion", "focus"]:
		_button(MOUSE_BUTTON_RIGHT, at, true)
		if lost == "focus":
			drive.view.camera.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
		else:
			var loose := InputEventMouseMotion.new()
			loose.relative = Vector2(1, 0)
			drive._mouse(loose)
		_button(MOUSE_BUTTON_RIGHT, at, false)
		if _menu().is_open():
			return "a press lost to %s opened the menu" % lost
	drive.click(MOUSE_BUTTON_RIGHT, at)
	_menu().notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	if _menu().is_open() or not field.log.is_empty():
		return "the menu outlived the focus, or sent %s" % [field.log]
	# Aiming and the open bag have no menu.
	drive.hold(KEY_SHIFT, true)
	drive.frame()
	drive.click(MOUSE_BUTTON_RIGHT, at)
	drive.hold(KEY_SHIFT, false)
	drive.frame()
	if _menu().is_open():
		return "the menu opened while aiming"
	# Shift changes between press and release, before the next tick.
	for aiming in [true, false]:
		_button(MOUSE_BUTTON_RIGHT, at, true)
		drive.hold(KEY_SHIFT, aiming)
		_button(MOUSE_BUTTON_RIGHT, at, false)
		if _menu().is_open() == aiming:
			drive.hold(KEY_SHIFT, false)
			return "the menu followed the previous frame when aiming changed to %s" % aiming
		drive.frame()
	drive.tap(KEY_ESCAPE)
	return ""


## Clicks on the menu and beside it never reach the world; a right press beside it opens the next.
func _the_menu_keeps_its_clicks() -> String:
	await _open(func() -> void:
		field.foes = {FOE: _foe(Vector2(16.5, 17.0))}
		field.things = {HERB: _thing("薬草", Vector2(18.5, 19.5))})
	var foe := _pixel(Vector2(16.5, 17.0), Pointer.FOE, FOE)
	var herb := _pixel(Vector2(18.5, 19.5), Pointer.ITEM, HERB)
	drive.click(MOUSE_BUTTON_RIGHT, foe)
	await process_frame
	var panel: Rect2 = _menu().menu.panel_rect()
	var yaw: float = drive.view.camera.yaw
	_button(MOUSE_BUTTON_RIGHT, panel.position + Vector2(12, 10), true)
	_move(panel.position + Vector2(60, 10), Vector2(48, 0))
	_button(MOUSE_BUTTON_RIGHT, panel.position + Vector2(60, 10), false)
	if not _menu().is_open() or drive.view.camera.yaw != yaw or not root.get_visible_rect().encloses(panel):
		return "a right drag on the menu reached the view, or it left the screen: %s" % panel
	drive.click(MOUSE_BUTTON_LEFT, panel.position + Vector2(12, 10))
	if not _menu().is_open():
		return "a click on the title closed the menu"
	drive.click(MOUSE_BUTTON_RIGHT, herb)
	if not _menu().is_open() or _menu().target.get("id") != HERB:
		return "a right click beside the menu did not open the next one: %s" % _menu().target
	drive.click(MOUSE_BUTTON_LEFT, foe)
	drive.frame()
	if _menu().is_open() or not field.log.is_empty():
		return "a left click beside the menu: open %s, sent %s" % [_menu().is_open(), field.log]
	# The hotbar is no ground: nothing opens through it.
	field.carried = [_thing("石", Vector2.ZERO, "salve")]
	drive.frame()
	await process_frame
	var bar: Control = drive.view.inventory.hotbar
	if not bar.is_visible_in_tree():
		return "no hotbar to click"
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		drive.click(button, bar.get_global_rect().get_center())
	drive.frame()
	if not field.log.is_empty() or _menu().is_open():
		return "a click on the hotbar reached the world: %s" % [field.log]
	return ""


## From further off than what is near a person and a thing are no more than that, and what a shopkeeper
## offers is not told. An order given near by goes on after them though they walk away.
func _who_it_is_is_told_only_near() -> String:
	var spot := Vector2(19.5, 18.0)
	var lying := Vector2(14.0, 18.0)
	for near: float in [2.0, 6.0]:
		await _open(func() -> void:
			field.near = near
			field.people = {KEEPER: spot}
			field.traders = [KEEPER]
			field.things = {HERB: _thing("薬草", lying)})
		var told := near > 5.0
		for row: Array in [[spot, Pointer.PERSON, KEEPER, "ミナ" if told else "人", ["近づいて取引する", "近づく"] if told else ["近づく"]],
				[lying, Pointer.ITEM, HERB, "薬草" if told else "落ちている品", null]]:
			var at := _pixel(row[0], row[1], row[2])
			if not at.is_finite():
				return "%s is not on screen" % [row]
			drive.click(MOUSE_BUTTON_RIGHT, at)
			if _menu()._title(_menu().target) != row[3] or (row[4] != null and _labels() != row[4]):
				return "with %.0f m near, '%s' offers %s, not %s" % [near, _menu()._title(_menu().target), _labels(), row]
			drive.tap(KEY_ESCAPE)
	var failure := await _choose(spot, Pointer.PERSON, KEEPER, "近づいて取引する")
	if failure != "":
		return failure
	field.near = 1.0
	drive.frame()
	if not drive.view.orders.active():
		return "the order ended once its shopkeeper was no longer near"
	return "" if _until(func() -> bool: return not drive.view.orders.active()) else "the order never ended"


func _menus_list_what_can_be_done() -> String:
	await _open(func() -> void:
		field.foes = {FOE: _foe(Vector2(16.5, 19.4)), BODY: _foe(Vector2(19.5, 17.5), "fallen")}
		field.things = {HERB: _thing("薬草", Vector2(18.6, 20.6)), SWORD: _thing("剣", Vector2(18.6, 20.6), "iron_sword"),
			ARMOR: _thing("鱗鎧", Vector2(16.0, 21.1), "scale_armor"), LIGHT: _thing("鱗鎧", Vector2(17.1, 21.1), "scale_armor")}
		field.people = {PERSON: Vector2(20.0, 20.0), KEEPER: Vector2(14.0, 18.5), NEAR_KEEPER: Vector2(15.3, 20.3)}
		field.traders = [KEEPER, NEAR_KEEPER]
		field.answers = {ARMOR: "too_heavy"})
	var wanted := [
		[Vector2(16.5, 19.4), Pointer.FOE, FOE, ["攻撃する"]],
		[Vector2(19.5, 17.5), Pointer.BODY, BODY, ["近づいて漁る", "近づく"]],
		[Vector2(20.0, 20.0), Pointer.PERSON, PERSON, ["近づく"]],
		[Vector2(14.0, 18.5), Pointer.PERSON, KEEPER, ["近づいて取引する", "近づく"]],
		[Vector2(15.3, 20.3), Pointer.PERSON, NEAR_KEEPER, ["取引する"]],
		[Vector2(18.6, 20.6), Pointer.ITEM, HERB, ["薬草", "剣"]],
		[Vector2(16.0, 21.1), Pointer.ITEM, ARMOR, ["拾う", "情報を見る", "周囲の品を見る"]],
	]
	for row: Array in wanted:
		var at := _pixel(row[0], row[1], row[2])
		if not at.is_finite():
			return "%s is not on screen" % [row]
		drive.click(MOUSE_BUTTON_RIGHT, at)
		if _labels() != row[3]:
			return "%s %d offers %s, not %s" % [row[1], row[2], _labels(), row[3]]
		await _still("%s_%d" % [row[1], row[2]])
		drive.tap(KEY_ESCAPE)
	# Two armours of one name and look, one of them too heavy to carry: before a hand tries, the menu and the card say the same of both, and nothing
	# the world did not publish. The card closes with the next key.
	var heavy := await _before(ARMOR, "card")
	var light := await _before(LIGHT, "card_light")
	if heavy != light or heavy.slice(0, 3) != ["", true, [["拾う", false], ["情報を見る", false], ["周囲の品を見る", false]]] \
			or not heavy[3].has("鱗鎧") or not heavy[3].has("手が届く") or "".join(heavy[3]).contains("重すぎる"):
		return "before a hand tries the heavy armour shows %s and the light one %s" % [heavy, light]
	if not field.log.is_empty():
		return "the menus and cards sent %s" % [field.log]
	# The order lifts it once all the same, and only that tells them apart.
	var failure := await _choose(field.things[ARMOR].at, Pointer.ITEM, ARMOR, "拾う")
	if failure != "" or not _until(func() -> bool: return not drive.view.orders.active()):
		return "the heavy armour: %s, the order never ended" % failure
	drive.frame()
	if not drive.view._status.text.contains("拾えなかった　重すぎる") or not field.things.has(ARMOR) or _sent("pick_up") != [["pick_up", ARMOR, "too_heavy"]]:
		return "the heavy armour: told '%s', sent %s" % [drive.view._status.text, field.log]
	failure = await _choose(field.things[LIGHT].at, Pointer.ITEM, LIGHT, "拾う")
	if failure != "" or not _until(func() -> bool: return _sent("pick_up").size() == 2):
		return "the light armour: %s, never picked up: %s" % [failure, field.log]
	drive.frame()
	if _sent("pick_up")[1] != ["pick_up", LIGHT, ""] or not drive.view._status.text.contains("鱗鎧を拾った"):
		return "the light armour: told '%s', sent %s" % [drive.view._status.text, field.log]
	return ""


## What the menu and the card say of thing `id` on the ground before a hand tries: whether the
## entry and the card opened and closed, each entry with whether it is greyed, each line of the
## card.
func _before(id: int, label: String) -> Array:
	drive.click(MOUSE_BUTTON_RIGHT, _pixel(field.things[id].at, Pointer.ITEM, id))
	var entries: Array = _menu().menu._main_box.find_children("*", "Button", true, false).map(
			func(b: Button) -> Array: return [b.text, b.disabled])
	await process_frame
	var failure := await _press("情報を見る")
	drive.frame(0.0)
	OS.delay_msec(130)
	drive.frame(0.0)
	var card: Control = _menu().card
	var told: Array = card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	var shown: bool = card.visible
	await _still(label)
	drive.tap(KEY_ESCAPE)
	return [failure, shown and not card.visible, entries, told]


## In the smallest and the widest window the menu, the second one beside it and the card stay
## whole on the screen, and the entries answer where they are drawn.
func _menus_fit_every_window() -> String:
	for window: Vector2i in [Vector2i(520, 550), Vector2i(1080, 640), Vector2i(2560, 1080)]:
		root.size = window
		await _open(func() -> void:
			field.things = {HERB: _thing("薬草", Vector2(18.6, 20.6)), SWORD: _thing("未鑑定の古びた両手剣", Vector2(18.6, 20.6), "iron_sword")})
		var failure := await _choose(Vector2(18.6, 20.6), Pointer.ITEM, HERB, "未鑑定の古びた両手剣")
		if not failure.ends_with("did not close the menu"):
			return "%s: %s" % [window, failure]
		await process_frame
		var screen := root.get_visible_rect()
		for panel: Control in [_menu().menu._main_panel, _menu().menu._sub_panel]:
			if not panel.visible or not screen.encloses(panel.get_global_rect()):
				return "%s: a menu at %s leaves %s" % [window, panel.get_global_rect(), screen]
		# The second menu keeps the right button as the first does: nothing closes, and nothing
		# behind it turns or opens.
		var beside: Vector2 = _menu().menu._sub_panel.get_global_rect().get_center()
		var yaw: float = drive.view.camera.yaw
		_button(MOUSE_BUTTON_RIGHT, beside, true)
		_move(beside + Vector2(6, 0), Vector2(48, 0))
		_button(MOUSE_BUTTON_RIGHT, beside + Vector2(6, 0), false)
		drive.frame(0.0)
		if not _menu().menu._sub_panel.visible or _menu().target.get("id") != HERB or drive.view.camera.yaw != yaw \
				or not field.log.is_empty():
			return "%s: a right drag on the second menu went through it: open %s on %s, yaw %s to %s, sent %s" % [
					window, _menu().is_open(), _menu().target, yaw, drive.view.camera.yaw, field.log]
		await _still("window_%d_menu" % window.x)
		failure = await _press("情報を見る")
		if failure != "":
			return "%s: %s" % [window, failure]
		drive.frame(0.0)
		OS.delay_msec(130)
		drive.frame(0.0)
		var card: Control = _menu().card
		if not card.visible or not screen.encloses(card.get_global_rect()):
			return "%s: the card at %s leaves %s" % [window, card.get_global_rect(), screen]
		await _still("window_%d_card" % window.x)
	root.size = Driver.game_window()
	return ""


## Every enemy defined in enemies.json (living and remains) takes its name from its definition,
## generated enemy definitions work without code changes, and invalid or unknown kinds fall back.
func _enemy_names_come_from_definitions() -> String:
	await _open(func() -> void:
		field.foes = {FOE: _foe(Vector2(16.5, 19.4)), BODY: _foe(Vector2(19.5, 17.5), "fallen")})
	var enemies_path := WorldPort.content_root.path_join("content/enemies/enemies.json")
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(enemies_path))
	if doc.get("records", []).is_empty():
		return "enemies.json has no records"
	for row: Dictionary in doc.records:
		var living: String = _menu()._title({"kind": Pointer.FOE, "kind_key": row.id})
		var remains: String = _menu()._title({"kind": Pointer.BODY, "kind_key": row.id})
		if living != row.name or remains != "%sの亡骸" % row.name:
			return "%s gave (%s, %s), expected (%s, %sの亡骸)" % [row.id, living, remains, row.name, row.name]
	for pair: Array in [
		[Vector2(16.5, 19.4), Pointer.FOE, FOE, WorldPort.enemy_name("iron_beetle")],
		[Vector2(19.5, 17.5), Pointer.BODY, BODY, "%sの亡骸" % WorldPort.enemy_name("iron_beetle")],
	]:
		var at := _pixel(pair[0], pair[1], pair[2])
		drive.click(MOUSE_BUTTON_RIGHT, at)
		if _menu()._title(_menu().target) != pair[3]:
			return "clicked %s gave '%s', expected '%s'" % [pair[1], _menu()._title(_menu().target), pair[3]]
		drive.tap(KEY_ESCAPE)
	if _menu()._title({"kind": Pointer.FOE, "kind_key": "absent"}) != "敵" \
			or _menu()._title({"kind": Pointer.BODY, "kind_key": "absent"}) != "敵の亡骸":
		return "unknown enemy kind did not fall back to 敵"
	var tmp_root := ProjectSettings.globalize_path("user://test_enemy_names")
	var tmp_dir := tmp_root.path_join("content/enemies")
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var tmp_file := tmp_dir.path_join("enemies.json")
	var raw := FileAccess.get_file_as_string(enemies_path)
	var gen_raw := raw.replace('"id": "iron_beetle"', '"id": "moss_hound"').replace('"name": "鉄甲虫"', '"name": "苔犬"')
	var f := FileAccess.open(tmp_file, FileAccess.WRITE)
	f.store_string(gen_raw)
	f.close()
	var prev_root := WorldPort.content_root
	WorldPort.content_root = tmp_root
	var err := ""
	if _menu()._title({"kind": Pointer.FOE, "kind_key": "moss_hound"}) != "苔犬" \
			or _menu()._title({"kind": Pointer.BODY, "kind_key": "moss_hound"}) != "苔犬の亡骸":
		err = "generated enemy moss_hound was not named from definition"
	if err == "":
		f = FileAccess.open(tmp_file, FileAccess.WRITE)
		f.store_string(gen_raw.replace('"name": "苔犬",', ""))
		f.close()
		if WorldPort.enemy_name("moss_hound") != "":
			err = "enemy definition lacking name was not refused"
	WorldPort.content_root = prev_root
	DirAccess.remove_absolute(tmp_file)
	DirAccess.remove_absolute(tmp_dir)
	DirAccess.remove_absolute(tmp_root.path_join("content"))
	DirAccess.remove_absolute(tmp_root)
	return err


func _still(label: String) -> void:
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/%s.png" % label)
