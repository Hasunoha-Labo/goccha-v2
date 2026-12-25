extends "res://explore/tests/world_target_test.gd"
## Chests on the scripted world with the real figure: what is drawn of one, and opening it by
## click and by menu. The world opens it before any of the motion, so each case also counts the
## commands sent: one opening however the motion ends, and never one that was not asked for.

const ChestView := preload("res://explore/chest_view.gd")
const PosedBody := preload("res://actor/tests/posed_body.gd")
const SkinContract := preload("res://actor/skin_contract.gd")
const CLIP := "Interact_Reach"
const CHEST := 31
const OTHER := 32
const ORE := 41


## A world with chests: {at, heading, opened, visible}. What an open one holds is in `loot`.
class Vault extends Field:
	var chests := {}
	## The refusal the next opening meets though the question found none.
	var stuck := ""
	## What the character has in its hand and on its body.
	var weapon := ""
	var armor := ""

	func object_snapshot() -> Dictionary:
		var rows := super()
		rows.combatants[0].weapon = weapon
		rows.combatants[0].armor = armor
		return rows.merged({"chests": chests.keys().map(func(id: int) -> Dictionary:
			return {"observed_id": id, "position": Vector2i(chests[id].at * UNIT), "heading": chests[id].heading,
				"opened": chests[id].opened, "blocks": true, "visible": chests[id].visible, "last_seen_tick": 0})})

	func query_open_chest(id: Variant) -> String:
		if hp == 0:
			return "fallen"
		if not chests.has(id) or not chests[id].visible or chests[id].opened:
			return "unavailable"
		return "" if _distance(chests[id].at) <= 1.42 else "out_of_reach"

	func open_chest(id: Variant) -> String:
		var answer := query_open_chest(id)
		if answer == "":
			answer = stuck
		log.append(["open_chest", id, answer])
		if answer == "":
			chests[id].opened = true
		return answer

	func query_loot(id: Variant) -> Dictionary:
		if not chests.has(id):
			return super(id)
		var reason := ""
		if not chests[id].visible:
			reason = "unavailable"
		elif _distance(chests[id].at) > 1.42:
			reason = "out_of_reach"
		elif not chests[id].opened:
			reason = "closed"
		if reason != "":
			return {"reason": reason, "items": []}
		return {"reason": "", "items": loot.get(id, []).duplicate(true), "take_all_blocked": ""}


func _cases() -> Array:
	return [_drawn_as_it_was_last_seen, _the_first_face_is_the_chest, _a_click_walks_up_and_opens, _a_weapon_stays_clear, _the_menu_tells_what_it_knows,
			_a_pause_holds_it, _a_step_leaves_the_lid_to_rise, _a_key_keeps_the_window_shut, _another_world_ends_it,
			_a_refusal_moves_nothing, _a_remembered_chest_is_walked_to, _beside_the_open_bag]


func _open_vault(at: Vector2, heading := 0.0, changes := {}) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	field = Vault.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	field.chests = {CHEST: {"at": at, "heading": heading, "opened": false, "visible": true}.merged(changes, true)}
	field.loot = {CHEST: [LootRows.good_row(ORE, {"name": "薬草", "weight_g": 100, "slot": "", "identified": true,
			"description": "", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]}
	drive = Driver.new(self, field)
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()


func _chests() -> ChestView:
	return drive.view.chests


## Whether a thing in the world sounds now, and whether one ever did in this scene.
func _sounds() -> bool:
	return drive.view.sounds._world_voice.playing


func _sounded() -> bool:
	return drive.view.sounds._world_voice.has_meta("cue")


func _reaching() -> bool:
	return drive.view.player.observe().clip == CLIP


func _parts(id: int) -> Array:
	return _chests().shown(id).find_children("*", "MeshInstance3D", true, false)


func _drawn_as_it_was_last_seen() -> String:
	await _open_vault(START + Vector2(0.0, -3.0))
	field.chests[OTHER] = {"at": START + Vector2(2.0, -3.0), "heading": 0.0, "opened": true, "visible": false}
	drive.frame(0.0)
	var risen: Array[int] = []
	_chests().lifted.connect(func(id: int) -> void: risen.append(id))
	if _chests().raised(CHEST) != 0.0 or absf(_chests().raised(OTHER) - 1.0) > 0.001:
		return "at first sight the lids stand at %s and %s" % [_chests().raised(CHEST), _chests().raised(OTHER)]
	if _parts(CHEST).any(func(part: MeshInstance3D) -> bool: return part.material_overlay != null) \
			or _parts(OTHER).any(func(part: MeshInstance3D) -> bool: return part.material_overlay == null):
		return "memory does not tell the chest in sight from the one that is not"
	# Out of sight nothing is known to change; back in sight it is as the world says, at once.
	field.chests[CHEST].visible = false
	for i in 30:
		drive.frame()
	if _parts(CHEST).any(func(part: MeshInstance3D) -> bool: return part.material_overlay == null):
		return "a chest out of sight looks as one in sight"
	field.chests[CHEST].visible = true
	field.chests[CHEST].opened = true
	drive.frame()
	if absf(_chests().raised(CHEST) - 1.0) > 0.001:
		return "a chest found open has its lid at %s" % _chests().raised(CHEST)
	field.chests.erase(OTHER)
	for i in 30:
		drive.frame()
	if _chests().shown(OTHER) != null or not risen.is_empty() or _sounded() or not field.log.is_empty():
		return "forgotten one still drawn %s, risen %s, heard %s, sent %s" % [_chests().shown(OTHER), risen, _sounded(), field.log]
	return ""


## Every pixel around a shut chest and an open one names what is drawn there, lid and all.
func _the_first_face_is_the_chest() -> String:
	await _open_vault(START + Vector2(-0.8, -2.4), 0.4)
	field.chests[OTHER] = {"at": START + Vector2(0.8, -2.4), "heading": -0.5, "opened": true, "visible": true}
	drive.frame(0.0)
	for i in 6:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	drive.frame(0.0)
	var camera: Camera3D = drive.view.camera
	var met := {}
	for id: int in [CHEST, OTHER]:
		var faces := _faces(_chests().shown(id))
		var centre := camera.unproject_position(_chests().shown(id).position + Vector3(0, 0.25, 0)).round()
		for x in range(-70, 71, 7):
			for y in range(-70, 71, 7):
				var at := centre + Vector2(x, y) + Vector2(0.37, 0.41)
				var drawn := DrawnHit.first_face(faces, camera.project_position(at, camera.near), camera.project_ray_normal(at)).is_finite()
				var found: Dictionary = drive.view.pointer.at(at)
				var named: bool = found.get("kind") == Pointer.CHEST and found.id == id
				if drawn != named:
					return "at %s chest %d is drawn: %s, and the pointer names %s" % [at, id, drawn, found]
				met[id] = met.get(id, 0) + int(named)
	print("pixels that name the shut and the open chest: %s" % [met])
	return "" if met[CHEST] > 20 and met[OTHER] > 20 else "too little of the chests is met: %s" % [met]


## One frame at a time from the click: the walk to the front, one opening, the hand on the lid,
## the lid up, and only then the window on what is inside.
func _a_click_walks_up_and_opens() -> String:
	for heading: float in [0.0, PI / 2]:
		await _open_vault(START + Vector2(1.5, -3.0), heading)
		_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
		var walked := 0
		while _sent("open_chest").is_empty() and walked < WAIT:
			if _reaching() or _chests().raised(CHEST) != 0.0 or drive.view.loot.visible:
				return "something showed before the chest was opened"
			drive.frame()
			walked += 1
		var front: Vector2 = field.chests[CHEST].at + Vector2(sin(heading), cos(heading)) * 0.83
		if _sent("open_chest") != [["open_chest", CHEST, ""]] or field._position.distance_to(front) > 0.031:
			return "sent %s from %s, not %s" % [field.log, field._position, front]
		var failure := _opens("heading %.1f" % heading)
		if failure != "":
			return failure
	return ""


## From the wrist of the hand that opens to the edge it takes the lid by [m].
func _wrist_to_edge() -> float:
	var skeleton: Skeleton3D = drive.view.player.skeleton()
	var wrist := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone("hand_l")).origin
	return wrist.distance_to(_chests().shown(CHEST).get_node("Lid").global_transform * ChestView.EDGE)


## Plays an opening the world has taken to its end and holds it to what a person sees.
func _opens(what: String) -> String:
	var view: Node3D = drive.view
	var reached := -1
	var moved := -1
	var up := -1
	var gap := INF
	for i in 90:
		if moved < 0:
			gap = _wrist_to_edge()
		drive.frame()
		if _reaching() and reached < 0:
			reached = i
		if _chests().raised(CHEST) > 0.0 and moved < 0:
			moved = i
			if not _sounds():
				return "%s: the lid moved without its sound" % what
		if view.loot.visible:
			up = i
			break
	print("%s: reaching from frame %d, the lid moves on frame %d with the wrist %.3f m from its edge, the window on frame %d" % [
			what, reached, moved, gap, up])
	if reached < 0 or moved - reached < 8 or up - moved < 10 or up > 45 or absf(_chests().raised(CHEST) - 1.0) > 0.001:
		return "%s: the order of things is wrong, the lid stands at %s" % [what, _chests().raised(CHEST)]
	# The hand goes on from the wrist for about a tenth of a metre.
	if gap > 0.17:
		return "%s: the wrist was still %.3f m from the edge as the lid went up" % [what, gap]
	if view.loot.source_id != CHEST or view.loot._name() != "宝箱" or view.loot.find_child("Loot%d" % ORE, true, false) == null:
		return "%s: the window is on %s, called %s" % [what, view.loot.source_id, view.loot._name()]
	if _sent("open_chest").size() != 1 or not _sent("loot_action").is_empty():
		return "%s: sent %s" % [what, field.log]
	for i in 60:
		drive.frame()
	return "" if not _reaching() and absf(_chests().raised(CHEST) - 1.0) < 0.001 else "%s: it did not come to rest" % what


## Leaning in with a sword or a spear in the other hand, it goes neither through the chest nor
## through the body that holds it. The first tenth of a second is still the arm's swing of the walk.
func _a_weapon_stays_clear() -> String:
	var bodies := PosedBody.new()
	for worn: Array in [["sword", ""], ["sword", "scale_armor"], ["spear", ""], ["spear", "scale_armor"]]:
		var weapon: String = worn[0]
		await _open_vault(START + Vector2(1.5, -3.0))
		field.weapon = weapon
		field.armor = worn[1]
		_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
		for i in WAIT:
			drive.frame()
			if _reaching():
				break
		var frames := 0
		while _reaching():
			frames += 1
			drive.frame()
			if frames < 4 or frames % 2 != 0:
				continue
			var figure: Node3D = drive.view.player
			var points := bodies.weapon(figure)
			if points.is_empty():
				return "no %s in the hand" % weapon
			for part: MeshInstance3D in _parts(CHEST):
				var box := part.get_aabb()
				var into: Transform3D = part.global_transform.affine_inverse() * figure.skeleton().global_transform
				if points.any(func(at: Vector3) -> bool: return box.has_point(into * at)):
					return "the %s is in the chest %d frames into the reach" % [weapon, frames]
			var others := {}
			for cell: Array in bodies.cells(figure):
				if cell[0] not in [SkinContract.REGION_ARM_R, SkinContract.REGION_CAP_R]:
					PosedBody.bucket(others, cell[2])
			if points.any(func(at: Vector3) -> bool: return PosedBody.near(others, at) > 0):
				return "the %s is in the body in '%s' %d frames into the reach" % [weapon, worn[1], frames]
		if frames < 30:
			return "the reach with a %s took %d frames" % [weapon, frames]
	return ""


func _the_menu_tells_what_it_knows() -> String:
	var near := START + Vector2(0.0, -0.9)
	var far := START + Vector2(1.5, -3.0)
	for row: Array in [[near, {}, ["開ける"]], [far, {}, ["近づいて開ける", "近づく"]],
			[far, {"visible": false}, ["近づいて開ける", "近づく"]], [far, {"opened": true}, ["近づいて中を見る", "近づく"]],
			[near, {"opened": true}, ["中を見る"]]]:
		await _open_vault(row[0], 0.0, row[1])
		drive.click(MOUSE_BUTTON_RIGHT, _pixel(row[0], Pointer.CHEST, CHEST))
		if _labels() != row[2] or _menu()._title(_menu().target) != "宝箱":
			return "%s offers %s under '%s'" % [row, _labels(), _menu()._title(_menu().target)]
		await _still("menu_%s" % "_".join(row[2]))
	# One that was emptied says so, and only from beside it.
	drive.tap(KEY_ESCAPE)
	field.loot[CHEST] = []
	drive.click(MOUSE_BUTTON_RIGHT, _pixel(near, Pointer.CHEST, CHEST))
	var notes: Array = _menu().menu.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	if not _labels().is_empty() or not notes.has("空っぽだ"):
		return "an empty chest offers %s and says %s" % [_labels(), notes]
	if not field.log.is_empty():
		return "the menus sent %s" % [field.log]
	await _open_vault(near)
	var failure := await _choose(near, Pointer.CHEST, CHEST, "開ける")
	if failure != "" or not _until(func() -> bool: return not _sent("open_chest").is_empty()):
		return "by the menu: %s, sent %s" % [failure, field.log]
	return _opens("by the menu")


func _a_pause_holds_it() -> String:
	await _open_vault(START + Vector2(0.0, -0.9))
	drive.tap(KEY_SPACE)
	drive.frame()
	if not drive.view.port.paused:
		return "the world did not pause"
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	for i in 30:
		drive.frame()
	if not field.log.filter(func(entry: Array) -> bool: return entry[0] == "open_chest").is_empty():
		return "a chest was opened while paused"
	drive.tap(KEY_SPACE)
	if not _until(func() -> bool: return _chests().raised(CHEST) > 0.2):
		return "the order did not outlast the pause: %s" % [field.log]
	drive.tap(KEY_SPACE)
	drive.frame()
	var held := _chests().raised(CHEST)
	for i in 30:
		drive.frame()
	if _chests().raised(CHEST) != held or drive.view.loot.visible:
		return "the lid went from %s to %s while paused" % [held, _chests().raised(CHEST)]
	drive.tap(KEY_SPACE)
	for i in 60:
		drive.frame()
	if absf(_chests().raised(CHEST) - 1.0) > 0.001 or _sent("open_chest").size() != 1:
		return "after the pause the lid stands at %s, sent %s" % [_chests().raised(CHEST), field.log]
	# What is in an open chest can be looked at while the world stands.
	drive.view.loot.close()
	drive.tap(KEY_SPACE)
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	drive.frame()
	drive.frame()
	return "" if drive.view.port.paused and drive.view.loot.visible and drive.view.loot.source_id == CHEST \
			else "an open chest shows nothing while paused"


## A step before the hand is there takes the body away, and the lid, which the world has
## already opened, goes up on its own, heard once. The window stays shut.
func _a_step_leaves_the_lid_to_rise() -> String:
	await _open_vault(START + Vector2(0.0, -0.9))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	if not _until(_reaching) or _chests().raised(CHEST) != 0.0:
		return "the hand never went out"
	drive.hold(KEY_DOWN, true)
	drive.frame()
	drive.frame()
	var failure := "the lid waits for a hand that has gone" if _chests().raised(CHEST) <= 0.0 or not _sounds() else ""
	for i in 30:
		drive.frame()
	drive.hold(KEY_DOWN, false)
	drive.frame()
	if failure == "" and (_reaching() or drive.view.loot.visible or absf(_chests().raised(CHEST) - 1.0) > 0.001):
		failure = "after the step: reaching %s, the window %s, the lid %s" % [_reaching(), drive.view.loot.visible, _chests().raised(CHEST)]
	return failure if failure != "" or _sent("open_chest").size() == 1 else "sent %s" % [field.log]


## The next thing the player does while the lid goes up is not covered by a window.
func _a_key_keeps_the_window_shut() -> String:
	await _open_vault(START + Vector2(0.0, -0.9))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	if not _until(func() -> bool: return _chests().raised(CHEST) > 0.0):
		return "the lid never moved"
	_click_on(MOUSE_BUTTON_LEFT, drive.view.camera.unproject_position(drive.view.pointer.on_ground(Vector3(START.x + 1.5, 0, START.y + 1.0))))
	for i in 60:
		drive.frame()
	return "" if not drive.view.loot.visible and absf(_chests().raised(CHEST) - 1.0) < 0.001 \
			else "the window came over the walk, or the lid stopped at %s" % _chests().raised(CHEST)


## A record read back mid-way shows that moment: the chest shut again, nothing moving or heard.
func _another_world_ends_it() -> String:
	await _open_vault(START + Vector2(0.0, -0.9))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	if not _until(_reaching):
		return "the hand never went out"
	drive.view.player.teleport(drive.view.player.position, 0.0)
	_chests().interrupt()
	field.chests[CHEST].opened = false
	drive.view.end_intent()
	for i in 40:
		drive.frame()
	return "" if _chests().raised(CHEST) == 0.0 and not drive.view.loot.visible and _sent("open_chest").size() == 1 \
			else "the lid of the earlier moment stands at %s" % _chests().raised(CHEST)


func _a_refusal_moves_nothing() -> String:
	await _open_vault(START + Vector2(0.0, -0.9))
	field.stuck = "busy"
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	for i in 40:
		drive.frame()
		if _reaching() or _chests().raised(CHEST) != 0.0:
			return "a refused opening showed"
	return "" if _sent("open_chest") == [["open_chest", CHEST, "busy"]] and drive.view._status.text.contains("今は開けられない") \
			else "sent %s, told '%s'" % [field.log, drive.view._status.text]


## A chest does not move, so one out of sight is still a place to go, and it opens once seen.
func _a_remembered_chest_is_walked_to() -> String:
	await _open_vault(START + Vector2(1.0, -3.4), 0.0, {"visible": false})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST))
	for i in 12:
		drive.frame()
	if not drive.view.orders.active() or field._position == START or not _sent("open_chest").is_empty():
		return "the order on a remembered chest: active %s, sent %s" % [drive.view.orders.active(), field.log]
	field.chests[CHEST].visible = true
	if not _until(func() -> bool: return not _sent("open_chest").is_empty()):
		return "it was never opened: %s" % [field.log]
	return _opens("a remembered chest")


## With the bag open the chest is still clicked, and its window comes beside the bag.
func _beside_the_open_bag() -> String:
	await _open_vault(START + Vector2(3.8, -0.3), 0.0)
	drive.tap(KEY_TAB)
	drive.frame()
	await process_frame
	if not drive.view.pickup.is_bag_open():
		return "the bag did not open"
	var at := _pixel(field.chests[CHEST].at, Pointer.CHEST, CHEST)
	var book: Rect2 = drive.view.inventory.book.get_global_rect()
	if book.has_point(at):
		return "the chest at %s lies under the bag at %s" % [at, book]
	_click_on(MOUSE_BUTTON_LEFT, at)
	if not _until(func() -> bool: return drive.view.loot.visible):
		return "the chest did not open beside the bag: %s" % [field.log]
	await process_frame
	return "" if drive.view.pickup.is_bag_open() and drive.view.loot.source_id == CHEST else "the bag closed"
