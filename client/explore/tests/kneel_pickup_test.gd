extends "res://explore/tests/world_target_test.gd"
## The kneel that shows a pickup (#136), on the scripted world with the real figure: it starts
## when the world has taken the thing and the body stands, by every way a thing on the ground is
## taken; a refusal shows nothing; and a step, a blow or another world mid-way hands the thing
## back to the plain rise once, with no pose left behind. The world decides the pickup before any
## of this, so each case also counts the commands sent.

const Taking := preload("res://explore/loot/taking.gd")

const CLIP := "Interact_Stow"
## Longer than the rise of a thing that nobody carries.
const RISE_FRAMES := 14
## From how near the hand takes a thing [tiles], as content/ui/taking.json has it.
const ARM := 0.25
## Where a thing lies at arm's length of the start, so G takes it without a step.
const NEAR := Vector2(0.17, -0.11)
const STONE := 15

## How high the hips are over the feet as the body stands [m], read as each world opens.
var standing := 0.0


## A world that also tells the traveller's own phase, and can let the stairs be taken.
class Brawl extends Field:
	var phase := "idle"
	var since := 0
	var stairs := "no_stairs"

	func object_snapshot() -> Dictionary:
		var state := super()
		if hp > 0:
			state.combatants[0].phase = phase
			state.combatants[0].phase_start_tick = since
			state.combatants[0].phase_end_tick = since + 24
		return state

	func use_stairs() -> String:
		log.append(["use_stairs"])
		return stairs


func _cases() -> Array:
	return [_g_at_hand_kneels_and_stows, _the_walk_ends_before_the_kneel, _a_way_that_ends_sooner,
			_the_short_walk_is_an_order, _g_in_the_frame_of_a_key, _g_under_the_window, _a_take_nobody_saw,
			_a_refusal_shows_nothing, _the_window_at_the_feet, _the_game_reads_its_table,
			_a_body_gives_nothing_to_kneel_for, _a_step_hands_it_back, _a_blow_owns_the_body,
			_another_world_ends_the_carry, _too_high_or_busy]


func _open(setup: Callable, real_figure := true) -> void:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	field = Brawl.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	setup.call()
	drive = Driver.new(self, field, null if real_figure else Dummy.new())
	# The distance the game takes a thing from, as its table has it.
	drive.view.pickup.take_within = drive.view._taking.take_within_percent / 100.0
	drive.view.orders.take_within = drive.view.pickup.take_within
	drive.frame(0.0)
	drive.frame(0.6)
	field.log.clear()
	if real_figure:
		standing = _hips()


## One frame of the game: the scene, then the bodies in the air, which the engine moves on
## by itself where frames pass on their own.
func _step() -> void:
	drive.frame()
	_objects().advance(Driver.DT)


func _hero() -> Node3D:
	return drive.view.player


func _objects() -> Node3D:
	return drive.view.objects


func _picking() -> bool:
	return _hero().observe().picking


func _kneeling() -> bool:
	return _hero().observe().clip == CLIP


## The bodies on their way to the player, as the scene holds them.
func _rising() -> Array:
	return _objects().get_children().filter(func(node: Node) -> bool: return node.get_meta("kind", "") == "lift")


func _bone(name: String) -> Vector3:
	var skeleton: Skeleton3D = _hero().skeleton()
	return (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(name))).origin


func _hips() -> float:
	return _bone("pelvis").y - _hero().global_position.y


func _middle(marker: Node3D) -> Vector3:
	var model := marker.get_node_or_null("Body/Model") as MeshInstance3D
	if model == null or model.mesh == null:
		return marker.global_position
	return model.global_transform * model.mesh.get_aabb().get_center()


## Plays on until nothing is being picked up and nothing rises, at most `limit` frames, and
## notes what a person sees of `marker`: how long the body knelt, how low the hips went, how
## far the hand was from the thing when it first left the ground, whether the scene counted it
## all the while, and where it was last seen.
func _follow(marker: Node3D, other: Node3D = null, limit := 90) -> Dictionary:
	var lay := marker.global_transform
	var seen := {"frames": 0, "knelt": 0, "stood": standing, "lowest": INF, "gap": INF, "walked": false,
		"uncounted": 0, "last": _middle(marker), "hidden": false, "left_at": -1, "turned": INF, "nearest": INF}
	var away := lay.origin - _hero().global_position
	var lying := _middle(marker)
	# A freed body compares equal to null, so whether there was one is asked once, here.
	var two := other != null
	for i in limit:
		if not _picking() and _rising().is_empty():
			break
		_step()
		seen.frames += 1
		if two and not seen.has("other_gone") and not is_instance_valid(other):
			seen.other_gone = seen.frames
		if not _picking():
			continue
		if _objects().lifting() != (2 if two and is_instance_valid(other) else 1) \
				or (is_instance_valid(marker) and not _rising().has(marker)):
			seen.uncounted += 1
		if not _kneeling():
			continue
		seen.knelt += 1
		seen.lowest = minf(seen.lowest, _hips())
		seen.walked = seen.walked or _hero().observe().moving
		seen.nearest = minf(seen.nearest, _bone("hand_r").distance_to(lying))
		if not is_instance_valid(marker):
			continue
		if seen.left_at < 0 and not marker.global_transform.is_equal_approx(lay):
			seen.left_at = seen.knelt
			seen.gap = _bone("hand_r").distance_to(seen.last)
			seen.turned = angle_difference(_hero().observe().heading, atan2(away.x, away.z))
		seen.hidden = not marker.visible
		if marker.visible:
			seen.last = _middle(marker)
	seen.freed = not is_instance_valid(marker)
	return seen


## What is left of a pickup once it is over: nothing.
func _over() -> String:
	if _picking() or _kneeling() or _objects().lifting() != 0 or not _rising().is_empty():
		return "picking %s, clip %s, lifting %d, bodies %s" % [_picking(), _hero().observe().clip, _objects().lifting(), _rising()]
	return ""


## A whole kneel as it should be: the thing lay until the hand was down, went to the breast
## and out of sight, and was counted until then. `within` is how near the wrist has to come to
## where the thing lay [m]. The arm is shorter than the kneeling shoulder is high, so even a
## thing at the feet comes the last stretch to the hand itself; one farther off comes farther,
## and only a thing at the feet is held to a distance.
func _whole(seen: Dictionary, what: String, within := INF) -> String:
	var breast := _bone("chest")
	print("%s: knelt %d frames of %d, hips %.3f to %.3f m, the wrist came to %.3f m from where the thing lay and was %.3f m away as it left the ground (frame %d), the thing %.1f deg to the hand's side, last seen %.3f m from the chest" % [
			what, seen.knelt, seen.frames, seen.stood, seen.lowest, seen.nearest, seen.gap, seen.left_at, rad_to_deg(seen.turned),
			seen.last.distance_to(breast)])
	if seen.knelt < 28 or seen.knelt > 42:
		return "%s: knelt for %d frames" % [what, seen.knelt]
	if seen.lowest > seen.stood * 0.7:
		return "%s: the hips only went from %.3f to %.3f" % [what, seen.stood, seen.lowest]
	if seen.left_at < 10 or seen.nearest > within:
		return "%s: the thing left the ground on frame %d, and the wrist came to %.3f m from it" % [what, seen.left_at, seen.nearest]
	# The body turns until the thing lies to the side of the hand that takes it.
	if absf(seen.turned - deg_to_rad(_hero().PICK_ASIDE)) > deg_to_rad(6.0):
		return "%s: the thing lay %.1f degrees to the hand's side of where the body faced" % [what, rad_to_deg(seen.turned)]
	if seen.walked:
		return "%s: knelt while walking" % what
	if seen.uncounted != 0:
		return "%s: the scene lost count of the carried thing for %d frames" % [what, seen.uncounted]
	if not seen.hidden or not seen.freed or seen.last.distance_to(breast) > 0.22:
		return "%s: hidden %s, freed %s, last seen %.3f m from the chest" % [what, seen.hidden, seen.freed, seen.last.distance_to(breast)]
	return _over()


## G on a thing at arm's length: the world takes it once, the body kneels a frame later, and
## the thing is the scene's rising body until the hand has put it away. One the world would
## give from where the body stands, but farther off than the hand goes down to, is walked up
## to first: nothing shows on the way, and it is taken once, from arm's length.
func _g_at_hand_kneels_and_stows() -> String:
	for row: Array in [["", NEAR], ["iron_sword", Vector2(-0.2, 0.3)], ["scale_armor", Vector2(0.55, -0.35)],
			["", Vector2(-0.9, 0.2)]]:
		var look: String = row[0]
		var at: Vector2 = START + row[1]
		await _open(func() -> void: field.things = {HERB: _thing("品", at, look)})
		var marker: Node3D = _objects().shown(HERB)
		drive.tap(KEY_G)
		var walked := 0
		var early := false
		for i in WAIT:
			if not _sent("pick_up").is_empty():
				break
			_step()
			walked += 1
			early = early or _picking() or _kneeling() or _objects().lifting() != 0
		var off := (Vector2(_hero().position.x, _hero().position.z) - at).length()
		print("G on '%s' %.2f tiles away: taken from %.2f tiles after %d frames" % [look, row[1].length(), off, walked])
		if _sent("pick_up") != [["pick_up", HERB, ""]] or early or off > ARM + 0.01 or (walked == 0) != (row[1].length() <= ARM):
			return "G on '%s' %.2f tiles away: sent %s after %d frames from %.2f tiles, something showed on the way: %s" % [
					look, row[1].length(), _sent("pick_up"), walked, off, early]
		_step()
		if not _picking() or _objects().lifting() != 1 or _rising() != [marker]:
			return "G on '%s': picking %s, lifting %d" % [look, _picking(), _objects().lifting()]
		var failure := _whole(_follow(marker), "G on '%s' %.2f tiles away" % [look, row[1].length()], 0.12)
		if failure != "":
			return failure
		if _sent("pick_up").size() != 1 or not drive.view._status.text.contains("品を拾った"):
			return "after the kneel: sent %s, told '%s'" % [_sent("pick_up"), drive.view._status.text]
	return ""


## G and a click on a thing out of reach walk up first. Nothing shows on the way; the kneel
## starts once the world has taken the thing and the body stands.
func _the_walk_ends_before_the_kneel() -> String:
	for by: String in ["G", "a click", "the menu"]:
		var at := START + Vector2(2.1, -1.2)
		await _open(func() -> void: field.things = {SWORD: _thing("剣", at, "iron_sword")})
		var marker: Node3D = _objects().shown(SWORD)
		match by:
			"G":
				drive.tap(KEY_G)
			"a click":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(at, Pointer.ITEM, SWORD))
			"the menu":
				var failure := await _choose(at, Pointer.ITEM, SWORD, "近づいて拾う")
				if failure != "":
					return failure
		var early := false
		var walked := 0
		for i in WAIT:
			if not _sent("pick_up").is_empty():
				break
			_step()
			walked += 1
			early = early or _picking() or _kneeling() or _objects().lifting() != 0
		if _sent("pick_up") != [["pick_up", SWORD, ""]] or walked < 5 or early:
			return "%s: sent %s after %d frames, something showed on the way: %s" % [by, _sent("pick_up"), walked, early]
		# The world would have given it from a tile away; the walk went on to arm's length.
		var off := (Vector2(_hero().position.x, _hero().position.z) - at).length()
		print("%s: the thing was taken from %.2f tiles away after %d frames" % [by, off, walked])
		if off > ARM + 0.01 or off < 0.08:
			return "%s: the thing was taken from %.2f tiles away" % [by, off]
		_step()
		if not _picking() or _rising() != [marker]:
			return "%s: at the end of the walk picking %s, bodies %s" % [by, _picking(), _rising()]
		var failure := _whole(_follow(marker), "walked up by %s" % by, 0.12)
		if failure != "":
			return failure
		if _sent("pick_up").size() != 1:
			return "%s: sent %s" % [by, _sent("pick_up")]
	return ""


## What the world refuses is not picked up, so nothing kneels and nothing rises: at hand, and
## at the end of the walk an order made.
func _a_refusal_shows_nothing() -> String:
	for reason: String in ["too_heavy", "no_space"]:
		for far: bool in [false, true]:
			var at := START + (Vector2(2.1, -1.2) if far else Vector2(0.55, -0.35))
			await _open(func() -> void:
				field.things = {ARMOR: _thing("鱗鎧", at, "scale_armor")}
				field.lifted = {ARMOR: reason})
			if far:
				_click_on(MOUSE_BUTTON_LEFT, _pixel(at, Pointer.ITEM, ARMOR))
			else:
				drive.tap(KEY_G)
			var showed := false
			for i in WAIT:
				if not _sent("pick_up").is_empty():
					break
				_step()
				showed = showed or _picking() or _kneeling() or _objects().lifting() != 0
			for i in 40:
				_step()
				showed = showed or _picking() or _kneeling() or _objects().lifting() != 0
			if _sent("pick_up") != [["pick_up", ARMOR, reason]] or showed or _objects().shown(ARMOR) == null:
				return "%s (far %s): sent %s, something showed: %s, still lying: %s" % [reason, far, _sent("pick_up"), showed,
						_objects().shown(ARMOR) != null]
	return ""


## The window over the ground at the feet takes things as it always did: neither a click on
## one nor R for all that is left sends the body anywhere or down on a knee. They rise to it.
func _the_window_at_the_feet() -> String:
	await _open(func() -> void:
		field.things = {HERB: _thing("薬草", START + Vector2(-0.5, 0.5)), STONE: _thing("石", START + Vector2(0.55, 0.45)),
			SWORD: _thing("剣", START + Vector2(0.1, -0.7), "iron_sword")})
	var failure := await _choose(field.things[HERB].at, Pointer.ITEM, HERB, "周囲の品を見る")
	if failure != "":
		return failure
	_step()
	await process_frame
	await process_frame
	var panel: Control = drive.view.loot
	if not panel.visible or panel.source_id != panel.GROUND:
		return "the window over the ground did not open"
	var stood := Vector2(_hero().position.x, _hero().position.z)
	var marker: Node3D = _objects().shown(STONE)
	drive.click(MOUSE_BUTTON_LEFT, panel.find_child("Loot%d" % STONE, true, false).get_global_rect().get_center())
	_step()
	if _sent("pick_up") != [["pick_up", STONE, ""]] or _rising() != [marker]:
		return "a click in the window: sent %s, bodies %s" % [_sent("pick_up"), _rising()]
	var showed := _picking() or _kneeling()
	for i in RISE_FRAMES + 2:
		_step()
		showed = showed or _picking() or _kneeling() or _hero().observe().moving
	if showed or is_instance_valid(marker) or _over() != "":
		return "a click in the window: the body knelt or walked: %s, the thing is still there: %s, %s" % [
				showed, is_instance_valid(marker), _over()]
	drive.tap(KEY_R)
	_step()
	var taken := _sent("pick_up").slice(1)
	if taken != [["pick_up", HERB, ""], ["pick_up", SWORD, ""]] or _objects().lifting() != 2:
		return "R in the window: sent %s, lifting %d" % [taken, _objects().lifting()]
	for i in RISE_FRAMES + 2:
		_step()
		showed = showed or _picking() or _kneeling() or _hero().observe().moving
	var moved := (Vector2(_hero().position.x, _hero().position.z) - stood).length()
	if showed or moved > 0.01 or _over() != "" or _sent("pick_up").size() != 3:
		return "R in the window: the body knelt or walked: %s, moved %.2f tiles, %s, sent %s" % [showed, moved, _over(), _sent("pick_up")]
	return ""


## What is taken off a fallen body never lay on the ground: nothing kneels and nothing rises.
func _a_body_gives_nothing_to_kneel_for() -> String:
	var near := START + Vector2(0.6, -0.5)
	await _open(func() -> void:
		field.foes = {BODY: _foe(near, "fallen")}
		field.loot = {BODY: [LootRows.good_row(41, {"name": "牙", "weight_g": 200, "slot": "", "identified": true,
			"description": "素材", "appearance": "", "actions": ["take"], "width": 1, "height": 1})]})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(near, Pointer.BODY, BODY))
	_step()
	await process_frame
	await process_frame
	var panel: Control = drive.view.loot
	if not panel.visible:
		return "the body was not opened"
	drive.click(MOUSE_BUTTON_LEFT, panel.find_child("Loot41", true, false).get_global_rect().get_center())
	var showed := false
	for i in 30:
		_step()
		showed = showed or _picking() or _kneeling() or _objects().lifting() != 0
	if _sent("loot_action") != [["loot_action", BODY, 41, "take"]] or showed:
		return "taken off a body: sent %s, something showed: %s" % [_sent("loot_action"), showed]
	return ""


## Where the way to the thing ends sooner than at arm's length, it is taken from there, since
## the world gives it: the walk does not go on, and what was asked is not dropped.
func _a_way_that_ends_sooner() -> String:
	var at := START + Vector2(-0.9, 0.2)
	await _open(func() -> void:
		field.things = {HERB: _thing("薬草", at)}
		field.blocker = at)
	var marker: Node3D = _objects().shown(HERB)
	drive.tap(KEY_G)
	var walked := 0
	for i in WAIT:
		if not _sent("pick_up").is_empty():
			break
		_step()
		walked += 1
	var off := (Vector2(_hero().position.x, _hero().position.z) - at).length()
	print("a way that ends sooner: taken from %.2f tiles after %d frames, the walk stopped at %s" % [off, walked, field.stopped])
	if _sent("pick_up") != [["pick_up", HERB, ""]] or field.stopped.size() != 1 or off <= ARM or _sent("move_to").size() != 1:
		return "a way that ends sooner: sent %s and %s from %.2f tiles, stopped at %s" % [
				_sent("pick_up"), _sent("move_to"), off, field.stopped]
	_step()
	if not _picking() or _rising() != [marker]:
		return "a way that ends sooner: picking %s, bodies %s" % [_picking(), _rising()]
	var seen := _follow(marker)
	if not seen.freed or seen.walked or _over() != "" or _sent("pick_up").size() != 1 or _sent("move_to").size() != 1:
		return "a way that ends sooner: %s, %s, sent %s and %s" % [seen, _over(), _sent("pick_up"), _sent("move_to")]
	return ""


## The short walk G begins is an order like any other: a key that steers, a click on the
## ground and the bag's key each end it. The thing stays where it lay and nothing kneels.
func _the_short_walk_is_an_order() -> String:
	for by: String in ["a step", "a click", "the bag"]:
		var at := START + Vector2(-0.9, 0.2)
		await _open(func() -> void: field.things = {HERB: _thing("薬草", at)})
		var marker: Node3D = _objects().shown(HERB)
		drive.tap(KEY_G)
		_step()
		_step()
		if not _sent("pick_up").is_empty() or _sent("move_to").size() != 1 or drive.view.port.snapshot.player.destination == null:
			return "%s: no walk under way: sent %s and %s" % [by, _sent("pick_up"), _sent("move_to")]
		match by:
			"a step":
				drive.hold(KEY_RIGHT, true)
				_step()
				drive.hold(KEY_RIGHT, false)
			"a click":
				_click_on(MOUSE_BUTTON_LEFT, _pixel(START + Vector2(2.0, 1.5), Pointer.GROUND))
			"the bag":
				drive.tap(KEY_TAB)
		var showed := false
		for i in 45:
			_step()
			showed = showed or _picking() or _kneeling() or _objects().lifting() != 0
		var off := (Vector2(_hero().position.x, _hero().position.z) - at).length()
		print("%s on the short walk: the body ended %.2f tiles from the thing" % [by, off])
		if not _sent("pick_up").is_empty() or showed or not is_instance_valid(marker) or _objects().shown(HERB) != marker \
				or (by != "a click" and off <= ARM):
			return "%s on the short walk: sent %s, something showed: %s, %.2f tiles from the thing" % [by, _sent("pick_up"), showed, off]
	return ""


## The game built as it builds itself, without the driver: the hand's distance is the one in
## content/ui/taking.json, here and for an order. A table without that number is refused by
## the field's name, which is what the game shows in place of its start.
func _the_game_reads_its_table() -> String:
	if drive != null and is_instance_valid(drive.view):
		await drive.dispose()
	var shipped: String = Taking.file
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(shipped))
	var within: float = table.take_within_percent / 100.0
	var scene: Node3D = load(Driver.SCENE).instantiate()
	scene.world = Brawl.new(ScriptedWorld.meadow(Vector2i(34, 34)), START)
	root.add_child(scene)
	scene.set_process(false)
	var read := [scene.pickup.take_within, scene.orders.take_within]
	await scene.close()
	scene.free()
	if not is_equal_approx(read[0], within) or not is_equal_approx(read[1], within) or not is_equal_approx(within, ARM):
		return "the table says %.2f tiles, G takes from %.2f and an order from %.2f, this test expects %.2f" % [
				within, read[0], read[1], ARM]
	var text := FileAccess.get_file_as_string(shipped)
	var without := RegEx.create_from_string(",\\s*\"take_within_percent\":\\s*\\d+").sub(text, "")
	if without == text:
		return "the table's text has no distance to leave out"
	Taking.file = "user://taking_without.json"
	FileAccess.open(Taking.file, FileAccess.WRITE).store_string(without)
	var error: String = Taking.read().error
	Taking.file = shipped
	if not error.contains("content/ui/taking.json") or not error.contains("take_within_percent"):
		return "a table without the distance reads: '%s'" % error
	return Taking.read().error


## G in the very frame a movement key goes down, before any observation shows the move, and G
## under two keys that cancel each other: the thing in the world's reach is taken at once, as
## it always was. Nothing walks up to it and nothing kneels.
func _g_in_the_frame_of_a_key() -> String:
	for keys: Array in [[KEY_RIGHT], [KEY_LEFT, KEY_RIGHT]]:
		var at := START + Vector2(0.0, 0.8)
		await _open(func() -> void: field.things = {HERB: _thing("薬草", at)})
		var marker: Node3D = _objects().shown(HERB)
		for key: Key in keys:
			drive.hold(key, true)
		drive.tap(KEY_G)
		var showed := false
		for i in RISE_FRAMES + 4:
			_step()
			showed = showed or _picking() or _kneeling()
		for key: Key in keys:
			drive.hold(key, false)
		_step()
		if _sent("pick_up") != [["pick_up", HERB, ""]] or not _sent("move_to").is_empty() or showed \
				or is_instance_valid(marker) or _over() != "":
			return "G in the frame of %d keys: sent %s and %s, knelt %s, %s" % [
					keys.size(), _sent("pick_up"), _sent("move_to"), showed, _over()]
	return ""


## G under the window over the ground takes as the window does, however far off the thing
## lies: the window stays, so R still takes the rest, and nothing walks or kneels.
func _g_under_the_window() -> String:
	await _open(func() -> void:
		field.things = {HERB: _thing("薬草", START + Vector2(0.8, 0.0)), STONE: _thing("石", START + Vector2(0.7, 0.3))})
	var failure := await _choose(field.things[HERB].at, Pointer.ITEM, HERB, "周囲の品を見る")
	if failure != "":
		return failure
	_step()
	await process_frame
	await process_frame
	var panel: Control = drive.view.loot
	if not panel.visible or panel.source_id != panel.GROUND:
		return "the window over the ground did not open"
	var stood := Vector2(_hero().position.x, _hero().position.z)
	drive.tap(KEY_G)
	var open: bool = panel.visible
	drive.tap(KEY_R)
	var showed := false
	for i in RISE_FRAMES + 4:
		_step()
		showed = showed or _picking() or _kneeling() or _hero().observe().moving
	var taken := _sent("pick_up").map(func(entry: Array) -> int: return entry[1])
	taken.sort()
	var moved := (Vector2(_hero().position.x, _hero().position.z) - stood).length()
	if not open or taken != [HERB, STONE] or not _sent("move_to").is_empty() or showed or moved > 0.01 or _over() != "":
		return "G and R under the window: open %s, took %s, sent %s, knelt or walked %s, moved %.2f, %s" % [
				open, taken, _sent("move_to"), showed, moved, _over()]
	return ""


## The hand's own pickup of a thing the scene draws no body for (one under another in a pile)
## leaves nothing behind: lying there again and taken through the window, it only rises.
func _a_take_nobody_saw() -> String:
	await _open(func() -> void:
		field.things = {HERB: _thing("薬草", START + NEAR), SWORD: _thing("剣", START + NEAR, "iron_sword")})
	# X moves on to the other of the pile, and G in the same frame takes it before it is drawn.
	var first: int = drive.view.pickup.target
	drive.tap(KEY_X)
	var hidden: int = drive.view.pickup.target
	drive.tap(KEY_G)
	if hidden == first or _sent("pick_up") != [["pick_up", hidden, ""]]:
		return "X and G on a pile: first %d, then %d, sent %s" % [first, hidden, _sent("pick_up")]
	var lay: Dictionary = field.things[hidden] if field.things.has(hidden) else _thing("剣", START + NEAR, "iron_sword")
	for i in RISE_FRAMES + 40:
		_step()
	if _over() != "":
		return "after the take nobody saw: %s" % _over()
	# It lies there again under the same id, as a thing put down from the bag does.
	field.things = {hidden: _thing(lay.name, START + Vector2(0.5, 0.4), lay.look), STONE: _thing("石", START + Vector2(0.55, -0.45))}
	_step()
	_step()
	var failure := await _choose(field.things[hidden].at, Pointer.ITEM, hidden, "周囲の品を見る")
	if failure != "":
		return failure
	_step()
	await process_frame
	await process_frame
	var panel: Control = drive.view.loot
	if not panel.visible:
		return "the window over the ground did not open"
	var marker: Node3D = _objects().shown(hidden)
	drive.tap(KEY_R)
	_step()
	if _sent("pick_up").size() != 3 or _rising().size() != 2 or not _rising().has(marker):
		return "R on what lay there again: sent %s, bodies %s" % [_sent("pick_up"), _rising()]
	var showed := false
	for i in RISE_FRAMES + 4:
		_step()
		showed = showed or _picking() or _kneeling()
	return "the window's take knelt for what the hand took before" if showed else _over()


## A body that is being moved does not kneel, nor does G send it anywhere: the thing rises to
## it from the world's reach as before. A step in the
## middle of the kneel ends it at once and the thing rises from where the hand left it, once;
## after it went out of sight at the breast it is simply put away.
func _a_step_hands_it_back() -> String:
	await _open(func() -> void: field.things = {HERB: _thing("薬草", START + Vector2(0.9, 0.0))})
	var marker: Node3D = _objects().shown(HERB)
	drive.hold(KEY_RIGHT, true)
	_step()
	_step()
	drive.tap(KEY_G)
	var knelt := false
	var rose := 0
	for i in RISE_FRAMES + 4:
		_step()
		knelt = knelt or _picking() or _kneeling()
		rose = maxi(rose, _objects().lifting())
	drive.hold(KEY_RIGHT, false)
	if _sent("pick_up") != [["pick_up", HERB, ""]] or knelt or rose != 1 or is_instance_valid(marker) or _over() != "":
		return "taken on the run: sent %s, knelt %s, rose %d, %s" % [_sent("pick_up"), knelt, rose, _over()]
	for hidden: bool in [false, true]:
		await _open(func() -> void: field.things = {HERB: _thing("薬草", START + NEAR)})
		marker = _objects().shown(HERB)
		var lay := marker.global_transform
		drive.tap(KEY_G)
		var reached := false
		for i in 60:
			_step()
			reached = not marker.visible if hidden else (_kneeling() and marker.global_position.y > lay.origin.y + 0.12)
			if reached:
				break
		if not reached or not _picking():
			return "never came to the %s" % ("breast" if hidden else "hand")
		var left := marker.global_position
		drive.hold(KEY_RIGHT, true)
		_step()
		_step()
		var failure := ""
		if _picking() or _kneeling():
			failure = "a step left the body kneeling"
		elif hidden and (is_instance_valid(marker) or _objects().lifting() != 0):
			failure = "a thing already put away came back"
		elif not hidden and (_rising() != [marker] or not marker.visible or marker.global_position.distance_to(left) > 0.35):
			failure = "the thing did not rise from the hand: bodies %s, %s to %s" % [_rising(), left,
					marker.global_position if is_instance_valid(marker) else Vector3.INF]
		for i in RISE_FRAMES:
			_step()
		drive.hold(KEY_RIGHT, false)
		_step()
		if failure == "":
			failure = _over()
		if failure != "" or is_instance_valid(marker) or _sent("pick_up").size() != 1:
			return "a step (hidden %s): %s, sent %s" % [hidden, failure, _sent("pick_up")]
	return ""


## Every bone of the body and where it faces.
func _pose() -> Array:
	var skeleton: Skeleton3D = _hero().skeleton()
	var pose := [Transform3D(Basis.from_euler(Vector3(0, _hero().observe().heading, 0)), _hero().position)]
	for bone in skeleton.get_bone_count():
		pose.append(skeleton.get_bone_pose(bone))
	return pose


## The frames of a windup and a blow taken, begun in the middle of a kneel or standing, or `after`
## so many frames.
func _fight(kneel: bool, after := 18) -> Dictionary:
	await _open(func() -> void: field.things = {HERB: _thing("薬草", START + NEAR)})
	var world := field as Brawl
	var marker: Node3D = _objects().shown(HERB)
	if kneel:
		drive.tap(KEY_G)
	for i in after:
		_step()
	var told := {"carried": kneel and _kneeling() and _rising() == [marker] and marker.global_position.y > 0.2, "poses": [],
		"marker": marker, "tick": world._tick, "before": _pose(), "carried_clip": _hero().observe().clip}
	for phase: String in ["windup", "hurt"]:
		world.phase = phase
		world.since = world._tick
		for i in 5:
			_step()
			told.poses.append(_pose())
			if kneel and (_picking() or _kneeling()):
				told.stale = "%s frame %d: picking %s, clip %s" % [phase, i, _picking(), _hero().observe().clip]
		if phase == "windup":
			told.clip = _hero().observe().clip
			told.rising = kneel and _rising() == [marker] and _objects().lifting() == 1
	world.phase = "idle"
	return told


## A windup or a blow in the middle of the kneel: the fight owns the whole body from its first
## frame, bone for bone as on a body that never knelt, and the thing rises once from the hand.
func _a_blow_owns_the_body() -> String:
	var plain := await _fight(false)
	var knelt := await _fight(true)
	if not knelt.carried or knelt.tick != plain.tick or knelt.has("stale") or not knelt.get("rising", false):
		return "carried %s, ticks %d and %d, %s, rising in the windup %s" % [knelt.carried, knelt.tick, plain.tick,
				knelt.get("stale", "no stale clip"), knelt.get("rising", false)]
	if plain.clip == knelt.carried_clip or plain.clip != knelt.clip or plain.poses[0] == knelt.before:
		return "no windup was shown: %s standing, %s from the kneel" % [plain.clip, knelt.clip]
	var furthest := _furthest(plain.poses, knelt.poses)
	print("a windup (%s) and a blow from the middle of a kneel: %d frames, %d bones, furthest from the body that never knelt %.6f" % [
			knelt.clip, plain.poses.size(), plain.poses[0].size() - 1, furthest])
	if furthest > 0.0001:
		return "the kneel left its pose in the fight: %.5f" % furthest
	for i in RISE_FRAMES:
		_step()
	if is_instance_valid(knelt.marker) or _sent("pick_up").size() != 1:
		return "the thing never rose, or was taken again: %s" % [_sent("pick_up")]
	var failure := _over()
	if failure != "":
		return failure
	# Nor does it as it goes down, as it gets up, and later, when it still faces the thing, which the
	# world never had it do.
	for after: int in [1, 4, 12, 30, 37, 38, 39, 40, 60]:
		plain = await _fight(false, after)
		knelt = await _fight(true, after)
		var faced := absf(angle_difference(plain.before[0].basis.get_euler().y, knelt.before[0].basis.get_euler().y))
		furthest = _furthest(plain.poses, knelt.poses)
		print("%d frames after G, %.2f round to the thing: %.6f" % [after, faced, furthest])
		if furthest > 0.0001 or knelt.has("stale"):
			return "%d frames after G the kneel left its pose in the fight: %.5f, %s" % [after, furthest, knelt.get("stale", "no stale clip")]
		if after == 60 and faced < 0.5:
			return "it only turned by %.2f to the thing" % faced
	return ""


## How far any bone is in one of two rows of poses from where it is in the other.
static func _furthest(these: Array, those: Array) -> float:
	var furthest := 0.0
	for frame in these.size():
		for bone in these[frame].size():
			var a: Transform3D = these[frame][bone]
			var b: Transform3D = those[frame][bone]
			furthest = maxf(furthest, maxf(a.origin.distance_to(b.origin), maxf(a.basis.x.distance_to(b.basis.x),
					maxf(a.basis.y.distance_to(b.basis.y), a.basis.z.distance_to(b.basis.z)))))
	return furthest


## Stairs taken while the thing is in the hand: the scene frees every rising body, this one
## too, and the hand goes on empty without calling anyone.
func _another_world_ends_the_carry() -> String:
	await _open(func() -> void: field.things = {HERB: _thing("薬草", START + NEAR)})
	var world := field as Brawl
	var marker: Node3D = _objects().shown(HERB)
	drive.tap(KEY_G)
	for i in 18:
		_step()
	if not _kneeling() or _rising() != [marker] or _objects().lifting() != 1:
		return "not carried: kneeling %s, lifting %d" % [_kneeling(), _objects().lifting()]
	world.stairs = ""
	if not drive.view.port.use_stairs():
		return "the stairs were refused"
	_step()
	if is_instance_valid(marker) or _objects().lifting() != 0 or not _rising().is_empty():
		return "the stairs left the body: lifting %d, bodies %s" % [_objects().lifting(), _rising()]
	for i in 60:
		_step()
	return _over()


## The figure by itself: what lies above knee height is left to the rise, a paused body does
## not start, and a warp tells the caller once that the hand let go.
func _too_high_or_busy() -> String:
	await _open(func() -> void: pass)
	var hero := _hero()
	var skeleton: Skeleton3D = hero.skeleton()
	var shoulder: float = skeleton.get_bone_global_rest(skeleton.find_bone("arm_r_up")).origin.y
	var thing := Node3D.new()
	_objects().add_child(thing)
	var calls := []
	var ended := func(taken: bool) -> void: calls.append(taken)
	for row: Array in [[shoulder * 0.5, false], [shoulder * 0.3, true]]:
		thing.global_position = hero.global_position + Vector3(0.3, row[0], 0.2)
		var before := thing.global_transform
		if hero.pick(thing, ended) != row[1] or _picking() != row[1] or thing.global_transform != before:
			return "a thing %.2f of the shoulder's height up: picking %s" % [row[0] / shoulder, _picking()]
	hero.teleport(hero.position, 0.0)
	if calls != [false] or _picking():
		return "a warp told the caller %s" % [calls]
	hero.paused = true
	if hero.pick(thing, ended) or _picking():
		return "a paused body started to kneel"
	hero.paused = false
	if not hero.pick(thing, ended) or hero.pick(thing, ended):
		return "a second pickup started beside the first"
	hero.teleport(hero.position, 0.0)
	thing.free()
	return "" if calls == [false, false] else "the callers heard %s" % [calls]
