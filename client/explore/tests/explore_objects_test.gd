extends SceneTree
## Raw input goes through the running scene with live and scripted worlds.
## tools/offscreen/run.sh also runs these cases with --capture for visual inspection.

const WorldPort := preload("res://explore/world_port.gd")
const Driver := preload("res://explore/tests/driver.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const DrawnObjects := preload("res://explore/tests/drawn_objects.gd")
const PersonView := preload("res://explore/person_view.gd")
const Inventory := preload("res://explore/inventory/inventory.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const START := Vector2(8.5, 8.5)
const UNIT := GocchaExplore.UNITS_PER_TILE
const FOOT := Vector2i(START * UNIT)
const PERSON := FOOT + Vector2i(3, 1) * UNIT

class Sightings extends ScriptedWorld:
	var queries: Array[int] = []
	var attempts: Array[int] = []
	var answers := {71: "out_of_reach", 93: "too_heavy", 42: ""}
	var result := "no_space"
	var observations := {
		"residents": [{"name": "ミナ", "observed_id": 17, "visible": true, "position": PERSON,
			"velocity": Vector2.RIGHT, "last_seen_tick": 0}],
		"items": [
			{"name": "小石", "observed_id": 71, "visible": true, "position": FOOT + Vector2i(0, 3) * UNIT, "last_seen_tick": 0},
			{"name": "鉄の塊", "observed_id": 93, "visible": true, "position": FOOT, "last_seen_tick": 0},
			{"name": "薬草", "observed_id": 42, "visible": true, "position": FOOT, "last_seen_tick": 0},
		],
		"bag": {"items": [], "used_slots": 0, "max_slots": 32, "weight_g": 0, "max_weight_g": 800},
	}

	func object_snapshot() -> Dictionary:
		return observations.duplicate(true)

	func query_pick_up(id: int) -> String:
		queries.append(id)
		return answers[id]

	func pick_up(id: int, _x := -1, _y := -1) -> String:
		attempts.append(id)
		if result == "" and id == 42:
			observations.items.pop_back()
			# A row in the bag contract the bridge publishes (#156).
			observations.bag = {"items": [{"name": "薬草", "observed_id": id, "count": 1, "weight_g": 35,
				"slot": "", "equipped": false, "identified": true, "description": "", "appearance": "salve",
				"actions": ["move"], "x": 0, "y": 0, "width": 1, "height": 1, "rotated": false,
				"retry_tick": null}], "used_slots": 1, "max_slots": 32, "weight_g": 35, "max_weight_g": 800}
		return result


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await CaseRunner.run(self, [_empty_frontier, _generated, _controlled.bind(_empty_bag),
			_controlled.bind(_memory), _controlled.bind(_closed_prompt), _controlled.bind(_narrow_prompt), _controlled.bind(_pickup),
			_controlled.bind(_distant_and_bag)],
			func() -> void: pass, func(ran: int) -> String:
				if OS.get_cmdline_user_args().has("--capture"):
					print("GOCCHA_EXPLORE_OBJECTS_TEST_OK")
				return "explore objects: %d cases" % ran)


func _empty_frontier() -> String:
	var world := GocchaExplore.frontier(Driver.FIXTURE_SEED)
	var drive := Driver.new(self, world)
	var failure := await _empty_controls(drive, world)
	if failure == "":
		failure = _unavailable(drive.view.port, world)
	await drive.dispose()
	return failure


func _empty_bag(drive: Driver, world: Sightings) -> String:
	world.observations.items.clear()
	world.observations.residents.clear()
	drive.frame(0.0)
	var failure := await _empty_controls(drive, world)
	if failure != "":
		return failure
	world.observations.bag.max_slots = 0
	world.observations.bag.max_weight_g = 0
	drive.frame(0.0)
	return await _empty_controls(drive, world)


## The folio the exploration scene mounts.
func _folio(view: Node3D) -> Inventory:
	return view.find_child("Inventory", true, false)


## Advances the view and lets the folio read the observation and the open state. process_frame
## fires before nodes process, so the second wait is the first one after the folio's _process.
func _step(drive: Driver, dt := Driver.DT) -> void:
	drive.frame(dt)
	await process_frame
	await process_frame


func _weight_text(folio: Inventory) -> String:
	return (folio.book.find_child("WeightText", true, false) as Label).text


func _empty_controls(drive: Driver, world: Object) -> String:
	var before: Dictionary = world.snapshot()
	var objects: Dictionary = world.object_snapshot()
	var bag: Dictionary = objects.bag
	if not objects.items.is_empty() or not objects.residents.is_empty() or not bag.items.is_empty():
		return "expected an empty scene and bag"
	var view := drive.view
	var hud: Label = view.pickup
	var bag_open := false
	var folio := _folio(view)
	for key in [KEY_NONE, KEY_G, KEY_TAB, KEY_TAB]:
		if key != KEY_NONE:
			drive.tap(key)
		await _step(drive, 0.0)
		if key == KEY_TAB and (bag.max_slots != 0 or bag.max_weight_g != 0):
			bag_open = not bag_open
		if view.pickup.target or view.objects.get_child_count() or not view.port.issued.is_empty():
			return "empty scene gained a target, object or command"
		if world.snapshot() != before or world.object_snapshot() != objects or view.port.objects != objects:
			return "empty scene changed during input"
		if folio == null:
			return "the scene did not mount the folio"
		var failure := _empty_folio(folio, hud, bag, bag_open)
		if failure != "":
			return failure
	return ""


## The mounted folio shows the empty bag with its limits while open, and nothing while closed.
func _empty_folio(folio: Inventory, prompt: Label, bag: Dictionary, open: bool) -> String:
	if not open:
		if folio.book.visible or folio.loadout.visible or folio.hotbar.visible \
				or (prompt.is_visible_in_tree() and prompt.self_modulate.a != 0):
			return "unexpected prompt or bag in empty scene: book %s load %s hotbar %s prompt %s" % [
					folio.book.visible, folio.loadout.visible, folio.hotbar.visible, prompt.text]
		return ""
	if not folio.book.visible or prompt.self_modulate.a != 0:
		return "expected exactly one open bag, the folio"
	if not folio.bag.ok() or not folio.bag.rows.is_empty() or not folio._hit_nodes.is_empty():
		return "expected an empty, readable folio: %s" % [folio.bag.errors]
	if folio._backdrop.rows != maxi(1, bag.max_slots / GocchaExplore.BAG_COLUMNS) or folio._footer.text != "":
		return "folio tray lines or footer wrong: %d %s" % [folio._backdrop.rows, folio._footer.text]
	var limit := "%s / %s" % [EncumbranceView.grams(0), EncumbranceView.grams(bag.max_weight_g)]
	if _weight_text(folio) != limit:
		return "expected %s in the folio, got %s" % [limit, _weight_text(folio)]
	return ""


func _generated() -> String:
	var world := GocchaExplore.seeded(WorldPort.SEED, GocchaExplore.DEFAULT_RADIUS_M)
	var drive := Driver.new(self, world)
	drive.frame()
	var view := drive.view
	var objects := world.object_snapshot()
	var target := 0
	for item: Dictionary in objects.items:
		if item.visible and world.query_pick_up(item.observed_id) != "out_of_reach":
			target = item.observed_id
			break
	var failure := ""
	if view.port.area_size() != Vector2i.ONE * 2 * GocchaExplore.DEFAULT_RADIUS_M:
		failure = "expected the default generated region"
	elif view.objects.get_child_count() != objects.items.size() + objects.residents.size():
		failure = "generated markers differ from the bridge sightings"
	elif view.pickup.target != target or view.pickup.visible != (target != 0 or not objects.bag.items.is_empty()):
		failure = "generated pickup prompt differs from the live query or bag"
	elif not view.port.issued.is_empty():
		failure = "generated view issued a command without input"
	else:
		failure = _unavailable(view.port, world)
	await drive.dispose()
	return failure


func _unavailable(port: WorldPort, world: GocchaExplore) -> String:
	var before := world.snapshot()
	var objects := world.object_snapshot()
	if port.snapshot != before or port.objects != objects:
		return "public port differs from the live bridge"
	# Use a valid nonzero u32 outside this observer's handles, including memories.
	var known := {}
	for row: Dictionary in objects.items + objects.residents + objects.bag.items:
		known[row.observed_id] = true
	var missing := 1
	while known.has(missing):
		missing += 1
	if port.query_pick_up(missing) != "unavailable" or not port.issued.is_empty():
		return "unknown handle was offered or the query issued a command"
	if world.snapshot() != before or world.object_snapshot() != objects \
			or port.snapshot != before or port.objects != objects:
		return "pickup query changed the world or public objects"
	if port.pick_up(missing) != "unavailable" or port.issued != [["pick_up", missing, "unavailable"]]:
		return "unknown handle was not rejected and recorded exactly once"
	if world.snapshot() != before or world.object_snapshot() != objects \
			or port.snapshot != before or port.objects != objects:
		return "rejected pickup changed the world or public objects"
	return ""


func _controlled(check: Callable) -> String:
	var world := Sightings.new(ScriptedWorld.meadow(Vector2i(18, 18)), START)
	var drive := Driver.new(self, world)
	var failure: String = await check.call(drive, world)
	await drive.dispose()
	return failure


func _memory(drive: Driver, world: Sightings) -> String:
	var view := drive.view
	var revision: int = view.port.snapshot.land_revision
	var person: Node3D = view.objects._markers[17]
	if person.get_meta("kind") != "resident" or not person is PersonView \
			or view.objects.get_child_count() != 4:
		return "visible residents and loose items not drawn"
	world.observations.residents[0].position.x += UNIT / 4
	drive.frame()
	var here: Vector3 = person.position
	if here != Vector3(11.75, view.port.step_size(), 9.5) or view.port.snapshot.land_revision != revision:
		return "same-cell resident movement lost without a land delta: %s" % here
	world.queries.clear()
	for row: Dictionary in world.observations.items + world.observations.residents:
		row.visible = false
		row.name = "非公開"
	world.observations.residents[0].velocity = Vector2.LEFT
	drive.frame()
	drive.tap(KEY_G)
	drive.frame()
	if not world.queries.is_empty() or not world.attempts.is_empty() or view.pickup.visible:
		return "memory still offered or received an action"
	if view.objects.get_child_count() != 4:
		return "last sightings missing"
	for id: int in view.objects._markers:
		var marker: Node3D = view.objects._markers[id]
		if marker.get_meta("kind") != "memory" or marker.get_child_count() != 1 or not marker.has_node("Trace") \
				or not marker.find_children("*", "Label3D", true, false).is_empty():
			return "memory retained a live body or words"
		if id == 17 and marker.position != here:
			return "last sighting advanced by hidden motion"
	var failure := DrawnObjects.check(view)
	if failure != "":
		return failure
	if not await _still("memory"):
		return "could not capture memory"
	world.observations.residents[0].visible = true
	world.observations.residents[0].name = "アキ"
	world.observations.residents[0].position.y += UNIT
	drive.frame()
	var seen: Node3D = view.objects._markers[17]
	if seen.get_meta("kind") != "resident" or seen.has_node("Trace") or seen.position != here + Vector3.BACK:
		return "a new observation did not replace memory"
	world.observations.items.clear()
	world.observations.residents.clear()
	drive.frame()
	if view.objects.get_child_count():
		return "objects missing from the public snapshot still drawn"
	return ""


func _closed_prompt(drive: Driver, world: Sightings) -> String:
	var view := drive.view
	var status: Label = view.get_node("Hud").find_child("Status", true, false)
	var failure := await _check_prompt(view, "鉄の塊")
	if failure != "":
		return failure
	if not await _still("prompt"):
		return "could not capture pickup prompt"
	for key in [KEY_X, KEY_SPACE, KEY_SPACE, KEY_G]:
		drive.tap(key)
		drive.frame()
		failure = await _check_prompt(view, "薬草")
		if failure != "":
			return "cycled: %s" % failure
	if world.attempts != [42] or not status.text.contains("鞄に空きがない"):
		return "missing refusal with bag closed: " + status.text
	if not await _still("prompt_refusal"):
		return "could not capture closed-bag refusal"
	world.result = ""
	drive.tap(KEY_G)
	drive.frame()
	if world.attempts != [42, 42] or not status.text.contains("薬草を拾った"):
		return "wrong transfer or stale selection with bag closed"
	if not await _still("prompt_transfer"):
		return "could not capture closed-bag transfer"
	return await _check_prompt(view, "鉄の塊")


## The prompt beside the real status panel, in windows down to the narrowest the display gives:
## it stands clear of the panel, and the open bag takes its place.
func _narrow_prompt(drive: Driver, world: Sightings) -> String:
	world.observations["combatants"] = [{"observed_id": 0, "kind": "player", "position": FOOT, "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "", "hp": 25, "max_hp": 36}]
	world.observations.items[1].name = "アダマンタイト製の鱗鎧"
	var before := [root.size, root.content_scale_size]
	var failure := ""
	for area: Vector2i in [Vector2i(1080, 640), Vector2i(693, 733)]:
		root.size = area
		root.content_scale_size = area
		await _step(drive)
		if not drive.view.status_panel.visible:
			failure = "no status panel"
		else:
			failure = await _check_prompt(drive.view, "アダマンタイト製の鱗鎧")
		if failure == "" and not await _still("prompt_%d" % area.x):
			failure = "no capture"
		if failure == "":
			drive.tap(KEY_TAB)
			await _step(drive)
			var folio := _folio(drive.view)
			if drive.view.pickup.self_modulate.a != 0 or folio._footer.text != "":
				failure = "the open bag tells what lies at the feet: %s" % folio._footer.text
			drive.tap(KEY_TAB)
		if failure != "":
			failure = "%s: %s" % [area, failure]
			break
	root.size = before[0]
	root.content_scale_size = before[1]
	await process_frame
	return failure


## The prompt tells of the bag alone, and G would take `name`.
func _check_prompt(view: Node3D, name: String) -> String:
	await process_frame
	var failure := RenderChecks.hud(view)
	if failure != "":
		return failure
	var hud: Label = view.pickup
	if not hud.is_visible_in_tree() or hud.text != "Tab 鞄　M 地図" or hud._choices.get(hud.target) != name:
		return "%s shown %s, G takes %s of %s" % [hud.text, hud.is_visible_in_tree(), hud.target, hud._choices]
	# RenderChecks measures the control. Include the painted background as well.
	var panel: StyleBoxFlat = hud.get_theme_stylebox("normal")
	var box := hud.get_global_rect().grow_individual(panel.expand_margin_left, panel.expand_margin_top,
			panel.expand_margin_right, panel.expand_margin_bottom)
	if not root.get_visible_rect().encloses(box) or box.end.y > 100:
		return "pickup panel outside the top HUD strip: %s" % box
	var panel_box: Rect2 = view.status_panel.get_global_rect()
	if view.status_panel.visible and box.intersects(panel_box.grow(4)):
		return "pickup panel %s touches the status panel %s" % [box, panel_box]
	# Where the clock and the compass are.
	var screen := root.get_visible_rect().size
	if box.intersects(Rect2(screen.x - 200, 0, 200, 226)):
		return "pickup panel %s stands where the clock goes" % box
	for other in hud.get_parent().get_children():
		if other is Label and other != hud and other.is_visible_in_tree() and other.text != "":
			if box.intersects(other.get_global_rect().grow(other.get_theme_constant("outline_size"))):
				return "pickup panel overlaps " + other.name
	return ""


func _pickup(drive: Driver, world: Sightings) -> String:
	var view := drive.view
	var hud: Label = view.pickup
	var folio := _folio(view)
	var status: Label = view.get_node("Hud").find_child("Status", true, false)
	if not hud.visible or hud._choices.get(hud.target) != "鉄の塊":
		return "G takes %s of %s" % [hud.target, hud._choices]
	drive.tap(KEY_X)
	drive.tap(KEY_TAB)
	await _step(drive)
	if not folio.book.visible or hud.self_modulate.a != 0 or hud._choices.get(hud.target) != "薬草" \
			or not folio._hit_nodes.is_empty() or _weight_text(folio) != "0.0s / 0.8s":
		return "same-position selection or empty folio missing: %s / %s" % [hud._choices, _weight_text(folio)]
	drive.tap(KEY_SPACE)
	drive.tap(KEY_G)
	var yaw: float = view.camera.yaw
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(35, 0))
	await _step(drive)
	if not world.attempts.is_empty() or not view.port.paused or view.camera.yaw == yaw \
			or not folio._footer.text.contains("一時停止中"):
		return "pause allowed pickup or stopped the camera: " + folio._footer.text
	drive.tap(KEY_SPACE)
	var before := world.object_snapshot()
	drive.tap(KEY_G)
	await _step(drive)
	if world.attempts != [42] or world.object_snapshot() != before or not status.text.contains("鞄に空きがない"):
		return "command refusal did not override the prediction: " + status.text
	if not await _still("refusal"):
		return "could not capture refusal"
	world.result = ""
	drive.tap(KEY_G)
	drive.tap(KEY_G)
	await _step(drive)
	# The picked item's body rises to the player besides the three remaining sightings.
	if world.attempts != [42, 42] or view.objects._markers.size() != 3 or view.objects._markers.has(42) \
			or view.objects.lifting() != 1 or view.objects.get_child_count() != 4 \
			or not status.text.contains("薬草を拾った"):
		return "transfer did not remove exactly the target: " + status.text
	# The folio now holds exactly the transferred row, with the bag totals and the next target.
	var row := folio.bag.row(42)
	if not folio.bag.ok() or folio.bag.rows.size() != 1 or row == null or not folio._hit_nodes.has(42) \
			or _weight_text(folio) != "0.04s / 0.8s" or hud._choices.get(hud.target) != "鉄の塊":
		return "folio missing the transfer: %s %s" % [_weight_text(folio), hud._choices]
	var at: Vector2 = folio._hit_nodes[42].get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = at
	root.push_input(motion, true)
	OS.delay_msec(Card.ITEM_DELAY_MS + 10)
	folio.card.layout(folio.size, at)
	var card := "\n".join(folio.card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
	if not folio.card.visible or not card.contains("薬草") or not card.contains("0.04s"):
		return "transferred row not inspectable: " + card
	if view.port.issued.any(func(command: Array) -> bool: return command[0] == "move_to"):
		return "bag input ordered travel: %s" % [view.port.issued]
	if not await _still("transfer"):
		return "could not capture transfer"
	drive.tap(KEY_TAB)
	await _step(drive)
	if folio.book.visible or hud.self_modulate.a != 1:
		return "bag did not close"
	return await _check_prompt(view, "鉄の塊")


func _distant_and_bag(drive: Driver, world: Sightings) -> String:
	world.observations.items.resize(1)
	drive.frame()
	drive.tap(KEY_G)
	drive.frame()
	if not world.attempts.is_empty() or drive.view.pickup.visible:
		return "an item out of reach became a pickup target"
	# The folio lays every row out in its tray at once; nothing is paged.
	var bag: Dictionary = world.observations.bag
	for i in 9:
		bag.items.append({"name": "石%d" % i, "observed_id": i + 1, "count": 1, "weight_g": 3,
			"slot": "", "equipped": false, "identified": true, "description": "", "appearance": "",
			"actions": ["move"], "x": i % 8, "y": i / 8, "width": 1, "height": 1, "rotated": false,
			"retry_tick": null})
	bag.used_slots = 9
	bag.weight_g = 27
	drive.tap(KEY_TAB)
	await _step(drive)
	var folio := _folio(drive.view)
	if not folio.book.visible or not folio.bag.ok() or folio.bag.rows.size() != 9:
		return "folio did not read the nine rows: %s" % [folio.bag.errors]
	for i in 9:
		if not folio._hit_nodes.has(i + 1):
			return "row %d is not laid out in the tray" % (i + 1)
	if _weight_text(folio) != "%s / %s" % [EncumbranceView.grams(27), EncumbranceView.grams(800)]:
		return "folio weight wrong: %s" % _weight_text(folio)
	return ""


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK
