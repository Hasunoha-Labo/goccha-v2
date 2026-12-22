extends "loot_journey.gd"
## Things scattered with no body among them, on the game's own start: each is let go out of the
## folio onto the world, a walk apart. Holding Alt shows them all, gold what the hand reaches and
## pale what lies farther off; a click takes the one it is on and leaves the rest. The window over
## the ground opens on what is at hand when it is asked for.
## With --capture it also draws both for inspection.

## [thing, how far from the start along the road, how far beside it], in tiles.
const PLACES := [["鉄製の槍", 0.0, 0.0], ["鉄製の剣", 0.4, 0.9], ["鉄製の鱗鎧", 5.0, 0.0], ["未鑑定の剣", 7.1, 0.7],
	["石材", 7.9, 0.6], ["鑑定の巻物", 8.0, -0.6]]
## Where the traveller stands in the end, with three of them around.
const LAST := 7.5
const AT_HAND := ["未鑑定の剣", "石材", "鑑定の巻物"]


func _cases() -> Array:
	return [_scattered]


func _scattered() -> String:
	await _open("scattered")
	var stuck := drive.gather()
	if stuck != "":
		return stuck
	var start := drive.here()
	var along := -_toward_foe().normalized()
	for place: Array in PLACES:
		var failure := drive.walk_to(start + along * place[1] + Vector2(-along.y, along.x) * place[2], func() -> String: return "")
		if failure == "":
			failure = await _put_down(place[0])
		if failure != "":
			return failure
	var last := drive.walk_to(start + along * LAST, func() -> String: return "")
	if last != "":
		return last
	# Looking back the way they lie.
	drive.face(-along)
	await _settle()
	if _loot().visible:
		return "the window over the ground opened by itself"
	var failure := await _found_with_alt()
	if failure == "":
		failure = await _listed()
	for thing: String in ["鉄製の鱗鎧", "鉄製の槍"]:
		if failure == "":
			failure = await _taken_alone(thing)
	# tools/offscreen/run.sh keeps the captures only with this script's own marker.
	if failure == "" and OS.get_cmdline_user_args().has("--capture"):
		print("GOCCHA_LOOT_SCATTERED_TEST_OK")
	return failure


## Drags the thing out of the folio onto the world beside it.
func _put_down(thing: String) -> String:
	drive.tap(KEY_TAB)
	await _settle()
	var folio: Inventory = drive.view.inventory
	for row: Variant in folio.bag.rows:
		if row.name == thing:
			var from: Vector2 = folio.find_child("Item%d" % row.id, true, false).get_global_rect().get_center()
			var to := folio.free_room().get_center()
			for step: Array in [[from, true], [from.lerp(to, 0.5), null], [to, null], [to, false]]:
				_motion(step[0])
				if step[1] != null:
					var event := InputEventMouseButton.new()
					event.button_index = MOUSE_BUTTON_LEFT
					event.position = step[0]
					event.pressed = step[1]
					root.push_input(event, true)
			drive.tap(KEY_TAB)
			await _settle()
			return "" if _lying().has(thing) else "%s was let go over the world and does not lie there: %s" % [thing, _lying()]
	return "no %s in the bag" % thing


## What is seen lying, by name: [its number, how far off, what a hand would find].
func _lying() -> Dictionary:
	var port: RefCounted = drive.view.port
	var found := {}
	for item: Dictionary in port.objects.items:
		if item.visible:
			var at: Vector3 = port.point(item.position, 0) - port.player_point()
			found[item.name] = [item.observed_id, Vector2(at.x, at.z).length(), port.query_pick_up(item.observed_id)]
	return found


func _found_with_alt() -> String:
	var lying := _lying()
	var near: Array = lying.keys().filter(func(thing: String) -> bool: return lying[thing][2] == "")
	near.sort()
	var expected := AT_HAND.duplicate()
	expected.sort()
	if near != expected or lying["鉄製の鱗鎧"][1] > 3.0 or lying["鉄製の槍"][1] < 6.0:
		return "the things lie elsewhere: %s" % [lying]
	drive.hold(KEY_ALT, true)
	drive.frame(0.0)
	var pale: Array = drive.view.objects.rimmed(true)
	var gold: Array = drive.view.objects.rimmed().filter(func(id: int) -> bool: return not id in pale)
	var shot := await _still("alt_scattered")
	drive.hold(KEY_ALT, false)
	drive.frame(0.0)
	for thing: String in lying:
		if not lying[thing][0] in (gold if thing in AT_HAND else pale):
			return "%s has no rim or the wrong one: gold %s, pale %s, lying %s" % [thing, gold, pale, lying]
	return "" if shot else "could not save the capture"


## The menu on a thing at hand opens the window over all that is at hand.
func _listed() -> String:
	drive.click(MOUSE_BUTTON_RIGHT, _pixel(Pointer.ITEM, _lying()["鑑定の巻物"][0]))
	await _settle()
	for button: Button in drive.view.menu.menu.find_children("*", "Button", true, false):
		if button.text == "周囲の品を見る" and button.is_visible_in_tree():
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
	await _settle()
	var listed: Array = _loot().loot.rows.map(func(row: Variant) -> String: return row.name)
	listed.sort()
	var expected := AT_HAND.duplicate()
	expected.sort()
	if not _loot().visible or _loot().source_id != LootPanel.GROUND or listed != expected:
		return "the window over the scattered things: open %s, lists %s" % [_loot().visible, listed]
	var shot := await _still("ground_scattered")
	drive.tap(KEY_ESCAPE)
	await _settle()
	return "" if shot and not _loot().visible else "Esc left it open, or no capture"


## Alt held, a click on the thing walks to it and takes it, and nothing else.
func _taken_alone(thing: String) -> String:
	var id: int = _lying()[thing][0]
	var asked: int = drive.view.port.issued.size()
	drive.hold(KEY_ALT, true)
	drive.frame(0.0)
	var at := _pixel(Pointer.ITEM, id)
	if not at.is_finite():
		return "%s is not on screen" % thing
	drive.click(MOUSE_BUTTON_LEFT, at)
	drive.hold(KEY_ALT, false)
	for i in 900:
		if not drive.view.orders.active():
			break
		drive.frame(TICK)
	await _settle()
	var took: Array = drive.view.port.issued.slice(asked).filter(func(entry: Array) -> bool: return entry[0] == "pick_up")
	return "" if took == [["pick_up", id, ""]] and not _lying().has(thing) else "a click on %s took %s" % [thing, took]


func _still(tag: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % tag) == OK
