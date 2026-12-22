extends "res://explore/tests/world_target_test.gd"
## The orders a click or the menu gives on a target, on the same scripted world: walked up to,
## carried out once on the very thing chosen, and given up when it changes or the player does
## something else. Scripts of their own, since a run ends after 120 frames: world_input_test.gd
## extends this one with the pause, the fall, the stairs and the ground, and order_table_test.gd
## holds every order against everything the player can do meanwhile.


func _cases() -> Array:
	return [_a_click_strikes_once, _the_chosen_item_is_taken, _lost_targets_end_the_order]


## Walking up to a foe that moves and striking it exactly once, by a click and by the menu; a
## nearer one is not struck in its place, and the order is not repeated.
func _a_click_strikes_once() -> String:
	for by_menu: bool in [false, true]:
		await _open(func() -> void: field.foes = {FOE: _foe(Vector2(17.5, 15.5)), BODY: _foe(Vector2(16.0, 19.5))})
		var at := _pixel(Vector2(17.5, 15.5), Pointer.FOE, FOE)
		if by_menu:
			var failure := await _choose(Vector2(17.5, 15.5), Pointer.FOE, FOE, "近づいて攻撃する")
			if failure != "":
				return failure
		else:
			drive.click(MOUSE_BUTTON_LEFT, at)
		for i in 20:
			field.foes[FOE].at += Vector2(0.06, 0)
			drive.frame()
		if not _until(func() -> bool: return not _sent("attack").is_empty()):
			return "never struck: %s" % [field.log]
		for i in 90:
			drive.frame()
		if _sent("attack") != [["attack", FOE, ""]]:
			return "ordered one blow (menu %s), sent %s" % [by_menu, _sent("attack")]
		if field._distance(field.foes[FOE].at) < 1.0:
			return "ran into the foe"
	# Held keys keep walking; the click is remembered for half a second like J.
	await _open(func() -> void: field.foes = {FOE: _foe(Vector2(16.5, 18.4))})
	drive.hold(KEY_UP, true)
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(16.5, 18.4), Pointer.FOE, FOE))
	drive.hold(KEY_UP, false)
	return "" if _sent("move_to").is_empty() and drive.view._attack_target == FOE or _sent("attack").size() == 1 \
			else "a click while walking sent %s" % [field.log]


## The item chosen is the one taken, also from a pile and past a nearer one.
func _the_chosen_item_is_taken() -> String:
	await _open(func() -> void: field.things = {SWORD: _thing("剣", Vector2(16.8, 20.2), "iron_sword"),
		HERB: _thing("薬草", Vector2(19.5, 17.5)), ARMOR: _thing("鱗鎧", Vector2(19.5, 17.5), "scale_armor")})
	var failure := await _choose(Vector2(19.5, 17.5), Pointer.ITEM, HERB, "鱗鎧")
	# The name opens the submenu beside it and keeps the menu.
	if failure != "鱗鎧 did not close the menu":
		return "the pile: " + failure
	await process_frame
	failure = await _press("近づいて拾う")
	if failure != "":
		return failure
	if not _until(func() -> bool: return not _sent("pick_up").is_empty()) or _sent("pick_up") != [["pick_up", ARMOR, ""]]:
		return "chose the armour of a pile, sent %s" % [field.log]
	drive.frame()
	if not drive.view._status.text.contains("鱗鎧を拾った") or drive.view.port.snapshot.player.destination != null:
		return "told '%s', still walking to %s" % [drive.view._status.text, drive.view.port.snapshot.player.destination]
	field.log.clear()
	# The character stands in front of the herb and hides it; it is clicked from back where it began.
	field._position = START
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(19.5, 17.5), Pointer.ITEM, HERB))
	if not _until(func() -> bool: return not _sent("pick_up").is_empty()) or _sent("pick_up") != [["pick_up", HERB, ""]]:
		return "clicked the herb, sent %s" % [field.log]
	# What the bag has no room for is tried once on arrival and told, and not tried again.
	await _open(func() -> void:
		field.things = {ARMOR: _thing("鱗鎧", Vector2(18.5, 18.0), "scale_armor")}
		field.answers = {ARMOR: "no_space"})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(18.5, 18.0), Pointer.ITEM, ARMOR))
	if not _until(func() -> bool: return not drive.view.orders.active()):
		return "a refused pickup never ended"
	for i in 30:
		drive.frame()
	if _sent("pick_up") != [["pick_up", ARMOR, "no_space"]] or not drive.view._status.text.contains("鞄に空きがない"):
		return "no space: sent %s, told '%s'" % [_sent("pick_up"), drive.view._status.text]
	return ""


## A target that leaves sight, falls or is gone ends the order and the walk; an open menu closes.
func _lost_targets_end_the_order() -> String:
	var losses := {
		"hidden": func() -> void: field.foes[FOE].seen = false,
		"fallen": func() -> void: field.foes[FOE].phase = "fallen",
		"gone": func() -> void: field.foes.erase(FOE),
	}
	for loss: String in losses:
		for opened: bool in [false, true]:
			await _open(func() -> void: field.foes = {FOE: _foe(Vector2(17.5, 15.5)), BODY: _foe(Vector2(18.5, 16.0))})
			var at := _pixel(Vector2(17.5, 15.5), Pointer.FOE, FOE)
			drive.click(MOUSE_BUTTON_RIGHT if opened else MOUSE_BUTTON_LEFT, at)
			drive.frame()
			losses[loss].call()
			for i in 5:
				drive.frame()
			if _menu().is_open() or drive.view.orders.active():
				return "%s: the menu or the order outlived its target" % loss
			var stood := field._position
			for i in 60:
				drive.frame()
			if not _sent("attack").is_empty() or field._position.distance_to(stood) > 0.01:
				return "%s: walked on by %.2f, sent %s" % [loss, field._position.distance_to(stood), field.log]
	# A person only seen, whom no query answers for: the walk to her ends once she is out of sight.
	await _open(func() -> void: field.people = {PERSON: Vector2(19.5, 15.5)})
	var failure := await _choose(Vector2(19.5, 15.5), Pointer.PERSON, PERSON, "近づく")
	if failure != "":
		return failure
	drive.frame()
	field.unseen_people[PERSON] = true
	drive.frame()
	var stood := field._position
	for i in 40:
		drive.frame()
	if drive.view.orders.active() or field._position.distance_to(stood) > 0.01:
		return "walked on by %.2f to a person out of sight" % field._position.distance_to(stood)
	await _open(func() -> void: field.things = {HERB: _thing("薬草", Vector2(19.5, 17.5)), SWORD: _thing("剣", Vector2(19.6, 17.6))})
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(19.5, 17.5), Pointer.ITEM, HERB))
	drive.frame()
	field.things[HERB].visible = false
	for i in 120:
		drive.frame()
	return "" if _sent("pick_up").is_empty() else "a hidden herb: sent %s" % [_sent("pick_up")]


## While paused an order waits with its walk. The fallen open no menu and give no order.
func _pause_holds_and_the_fall_forbids() -> String:
	await _open(func() -> void: field.things = {HERB: _thing("薬草", Vector2(17.2, 20.7))})
	drive.tap(KEY_SPACE)
	drive.frame()
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(17.2, 20.7), Pointer.ITEM, HERB))
	for i in 10:
		drive.frame()
	if not _sent("pick_up").is_empty() or not drive.view.orders.active():
		return "paused, the order did not wait: %s" % [field.log]
	drive.tap(KEY_SPACE)
	drive.frame()
	if _sent("pick_up") != [["pick_up", HERB, ""]]:
		return "running again, sent %s" % [field.log]
	await _open(func() -> void:
		field.things = {HERB: _thing("薬草", Vector2(19.5, 17.5))}
		field.hp = 1)
	var at := _pixel(Vector2(19.5, 17.5), Pointer.ITEM, HERB)
	drive.click(MOUSE_BUTTON_RIGHT, at)
	if not _menu().is_open():
		return "no menu before the fall"
	field.hp = 0
	drive.frame()
	if _menu().is_open():
		return "the menu outlived the player"
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		drive.click(button, at)
	drive.frame()
	return "" if field.log.is_empty() and not _menu().is_open() else "the fallen sent %s" % [field.log]


func _stairs_and_ground() -> String:
	await _open(func() -> void:
		field.truth[Vector2i(18, 17)].feature = "entrance"
		field.entrance = Vector2(18.5, 17.5))
	var at := _pixel(Vector2(18.5, 17.5), Pointer.STAIRS)
	drive.click(MOUSE_BUTTON_RIGHT, at)
	if _labels() != ["近づいて迷宮へ下りる", "近づく"]:
		return "the far entrance offers %s" % [_labels()]
	await process_frame
	var failure := await _press("近づいて迷宮へ下りる")
	if failure != "":
		return failure
	if not _until(func() -> bool: return not _sent("use_stairs").is_empty()) or _sent("use_stairs").size() != 1:
		return "sent %s" % [field.log]
	# A left click on the stairs only walks there.
	await _open(func() -> void:
		field.truth[Vector2i(18, 17)].feature = "entrance"
		field.entrance = Vector2(18.5, 17.5))
	_click_on(MOUSE_BUTTON_LEFT, _pixel(Vector2(18.5, 17.5), Pointer.STAIRS))
	for i in 120:
		drive.frame()
	if _sent("move_to").size() != 1 or not _sent("use_stairs").is_empty():
		return "a left click on the stairs sent %s" % [field.log]
	field.log.clear()
	var ground := _pixel(Vector2(20.5, 19.5), Pointer.GROUND)
	var place: Vector3 = drive.view.pointer.ground(ground)
	failure = await _choose(Vector2(20.5, 19.5), Pointer.GROUND, 0, "ここへ移動")
	if failure != "" or field.log.size() != 1 or Vector2(field.log[0][1]).distance_to(Vector2(place.x, place.z) * UNIT) > 1.5:
		return "the ground: %s, sent %s for %s" % [failure, field.log, place]
	# Land the character has not seen offers nothing.
	for cell: Vector2i in [Vector2i(22, 12), Vector2i(10, 12)]:
		var unseen: Vector2 = drive.view.camera.unproject_position(Vector3(cell.x + 0.5, 0.3, cell.y + 0.5))
		if field.land(0).has(cell):
			return "%s is known" % cell
		drive.click(MOUSE_BUTTON_RIGHT, unseen)
		if _menu().is_open():
			return "unseen land opened %s" % [_labels()]
	return ""
