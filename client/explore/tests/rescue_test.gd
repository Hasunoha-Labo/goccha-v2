extends "save_stage.gd"
## A fall in ordinary play and the two ways on from it: waking in the town in the same world, and
## going back to the last record.

const DefeatWindow := preload("res://explore/ui/defeat_window.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Port := preload("res://explore/world_port.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Rest := preload("res://explore/tests/fall_rest.gd")
const KIT := ["鉄製の剣", "鉄製の胸当て"]


func _cases() -> Array:
	return [_woken, _loaded, _read, _covered, _dark, _inspected, _turned, _named_buildings, _elsewhere]


func _window() -> DefeatWindow:
	return drive.view.defeat


func _down() -> bool:
	return drive.view.port.objects.combatants[0].phase == "fallen"


## Takes everything at the start, puts the known blade and vest (`worn`) on by their quick slots, saves, and stands before the
## creature until it falls. The window waits until the body has come to lie.
func _fall(slot: String, worn := KIT) -> String:
	await _open(slot)
	var failure := await _take(KIT)
	if failure == "":
		failure = drive.gather()
	if failure != "":
		return failure
	await _settle()
	for name: String in worn:
		drive.tap(KEY_1 + _bound().find(_named(name)))
		await _settle()
		if not _row(_named(name)).equipped:
			return "%s is not worn" % name
	failure = _save()
	return failure if failure != "" else await _go_down()


## Stands before the creature until it falls and the window has come.
func _go_down() -> String:
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	if not _until_windup(240):
		return "no opponent"
	drive.hold(KEY_UP, false)
	for i in 2000:
		drive.frame(TICK)
		if _down():
			break
	if not _down() or _window().visible:
		return "down: %s, told at once: %s" % [_down(), _window().visible]
	var fell: int = drive.view.port.snapshot.tick
	for i in 200:
		drive.frame(TICK)
	if not _window().visible or drive.view.port.snapshot.tick != fell + Rest.TICKS:
		return "told: %s, %d ticks after the fall" % [_window().visible, drive.view.port.snapshot.tick - fell]
	await _settle()
	return ""


func _press(button: Button) -> void:
	drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())


func _point(at: Control) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at.get_global_rect().get_center()
	motion.global_position = motion.position
	root.push_input(motion, true)


## The hours pass once the screen is dark: true when the traveller is up. The dark has not lifted yet.
func _wakes() -> bool:
	for i in 60:
		if not _down():
			return true
		drive.frame(TICK)
	return false


func _packed() -> Array:
	return drive.view.port.objects.bag.items.filter(func(row: Dictionary) -> bool: return not row.equipped)


## Every building of a town that somebody can wake before is called by its name. One that has none
## is not guessed at: the sentence leaves it out.
func _named_buildings() -> String:
	var said := {
		"general_store": "街の雑貨屋のそばで", "tavern_inn": "街の宿屋のそばで", "town_hall": "街の役場のそばで",
		"chapel": "街の礼拝堂のそばで", "workshop": "街の工房のそばで", "house": "街の民家のそばで", "lighthouse": "街で"}
	for building: String in said:
		for paid: Array in [[0, ""], [1234, "所持金から1,234を礼拝堂に納めた。"]]:
			var text := DefeatWindow.waking_text({"minutes": 120, "left": [], "refuge_building": building, "paid_money": paid[0]})
			if text != "2時間後、%s目を覚ました。%s" % [said[building], paid[1]]:
				return "before the %s: %s" % [building, text]
	return ""


## In region 2 a creature guards the chapel's door, so the traveller wakes before the inn and is
## told so.
func _elsewhere() -> String:
	await current_scene.close()
	current_scene.free()
	var texts := Port.definitions()
	var begun: Dictionary = GocchaExplore.expedition(
			2, GocchaExplore.DEFAULT_RADIUS_M, texts[0], texts[1], texts[2], texts[3], texts[4])
	if begun.has("error"):
		return begun.error
	begun.world.begin_at(FileAccess.get_file_as_string(Port.start_file))
	drive = Driver.new(self, begun.world)
	current_scene = drive.view
	drive.view.get_node("JourneySave").path = dir.get_current_dir().path_join("elsewhere")
	var fight := RealFight.new(drive)
	drive.frame(0.0)
	var failure := fight.find()
	for i in 40:
		if failure != "" or _down():
			break
		failure = await fight.stand()
	if not _down():
		return "still standing: " + failure
	for i in 200:
		drive.frame(TICK)
	await _settle()
	_press(_window()._wake)
	if not _wakes():
		return "not awake"
	var player: Dictionary = drive.view.port.snapshot.player
	var behind := Vector2i(player.cell) - Vector2i(Vector2(sin(player.facing), cos(player.facing)).round())
	var houses: Array = drive.view.port.snapshot.entities.filter(func(known: Dictionary) -> bool: return known.cell == behind)
	var said: String = drive.view.get_node("JourneySave").notice.text
	if houses.is_empty() or houses[0].get("building_role") != "tavern_inn" or not said.contains("街の宿屋のそばで目を覚ました"):
		return "behind it stands %s, said %s" % [houses, said]
	return ""


## Whichever way a door looks, the view ends a quarter to one side of that way, by the shorter turn.
func _turned() -> String:
	var camera := FreeCamera.new()
	var failure := ""
	# [facing east and south, yaw before, yaw after]
	for turn: Array in [[Vector2(0, 1), -45.0, -45.0], [Vector2(-1, 0), -45.0, -45.0], [Vector2(0, -1), -45.0, -135.0],
			[Vector2(1, 0), -45.0, 45.0], [Vector2(0, 1), 10.0, 45.0], [Vector2(0, 1), 700.0, 675.0], [Vector2(0, -1), 170.0, 135.0]]:
		camera.yaw = turn[1]
		camera.pitch = 12.0
		camera.distance = 9.0
		camera.turn_to_front(atan2(turn[0].x, turn[0].y))
		if not is_equal_approx(camera.yaw, turn[2]) or camera.pitch != FreeCamera.QUARTER_PITCH or camera.distance != 9.0:
			failure = "%s: yaw %f, pitch %f, distance %f" % [turn, camera.yaw, camera.pitch, camera.distance]
	camera.pitch = 60.0
	camera.turn_to_front(0.0)
	if camera.pitch != 60.0:
		failure = "a view from above came down to %f" % camera.pitch
	camera.free()
	return failure


## What is wrong with the view of somebody who has just woken before a door, or "".
func _viewed() -> String:
	var camera: FreeCamera = drive.view.camera
	var aside := wrapf(camera.yaw - rad_to_deg(drive.view.port.snapshot.player.facing), -180.0, 180.0)
	if not is_equal_approx(absf(aside), 45.0) or camera.pitch < FreeCamera.QUARTER_PITCH:
		return "woke seen from %f degrees beside the door's way, at %f" % [aside, camera.pitch]
	return ""


func _woken() -> String:
	var failure := await _fall("woken")
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	var place: String = current_scene.get_node("JourneySave").path
	var record := FileAccess.get_file_as_bytes(place)
	var worn: Array = port.objects.bag.items.filter(func(row: Dictionary) -> bool: return row.equipped)
	var packed := _packed()
	if worn.size() != 2 or packed.size() < 5:
		return "too little to lose: %d worn, %d in the bag" % [worn.size(), packed.size()]
	var told := _window()
	if told._cause.text != "鉄甲虫の攻撃" or not told._place.text.begins_with("街の") or told._place.text.contains("迷宮"):
		return "told of %s, %s" % [told._cause.text, told._place.text]
	var pieces: int = packed.reduce(func(sum: int, row: Dictionary) -> int: return sum + row.count, 0)
	if told._goods.get_child_count() != packed.size() or told._goods.has_node("Rest") or told._left.text != "現地に%d点" % pieces:
		return "of %d rows it tells %s and shows %d" % [packed.size(), told._left.text, told._goods.get_child_count()]
	# The finest is first, under the same picture as in the bag, and pointing at it names it.
	var first: Control = told._goods.get_child(0)
	var finest: Dictionary = _row(_named("鉄製の鱗鎧"))
	var picture: Texture2D = first.get_child(0).texture
	var look := ItemLook.public_key(finest)
	if told._thanks.is_visible_in_tree():
		return "with no money it tells of thanks"
	if first.name != "Left%d" % finest.observed_id or picture == null or picture != _ui().previews.texture(look, finest.material, finest.slot):
		return "first is %s, not the scale armor %d" % [first.name, finest.observed_id]
	_point(first)
	await create_timer(0.2).timeout
	drive.frame(0.0)
	if not told.card.visible or told.card._body.get_child(0).text != finest.name:
		return "pointing at the scale armor does not name it"
	_point(told._wake)
	await _settle()
	if told.card.visible:
		return "the card stays"
	var minutes: int = (port.snapshot.tick - Rest.TICKS) / 384
	if minutes < 1 or told._journeyed.text != "0時間 %02d分" % minutes:
		return "after %d minutes it tells %s" % [minutes, told._journeyed.text]
	if not get_root().get_visible_rect().encloses(told._panel.get_global_rect()):
		return "the window does not fit: %s" % told._panel.get_global_rect()
	# What is behind it is out of reach, and a save changes nothing.
	drive.tap(KEY_F5)
	drive.tap(KEY_F5)
	drive.click(MOUSE_BUTTON_LEFT, Vector2(8, 300))
	if FileAccess.get_file_as_bytes(current_scene.get_node("JourneySave").path) != record:
		return "the record changed after the fall"
	var fell: Dictionary = port.snapshot
	_press(told._wake)
	var woke := _wakes()
	var here: Dictionary = port.snapshot
	if told.visible or not woke or here.tick != fell.tick - Rest.TICKS + 120 * 384 or port.stairs.return_at != null:
		return "not awake: tick %d after %d" % [here.tick, fell.tick]
	failure = _viewed()
	if failure != "":
		return failure
	if port.objects.bag.items != worn or drive.view.combat.creatures.size() > 0:
		return "awake with %s" % [port.objects.bag.items]
	var said: String = current_scene.get_node("JourneySave").notice.text
	if not said.contains("2時間後、街の礼拝堂のそばで目を覚ました") or not said.contains("鞄の荷物は街の") or said.contains("納めた"):
		return "said " + said
	# What was in the bag lies in one sack where it fell, remembered, and tells nothing from here.
	var sacks: Array = port.objects.sacks
	if sacks.size() != 1 or sacks[0].position != fell.player.position or drive.view.sacks.shown(sacks[0].observed_id) == null \
			or port.query_loot(sacks[0].observed_id).get("items") != []:
		return "left behind: %s" % [sacks]
	await _settle()
	# Quick slots of supplies wait for the next piece; the worn blade keeps its own.
	var bar: Node = _ui().hotbar
	var waiting := range(bar.SIZE).filter(func(i: int) -> bool: return bar.waiting(i) != "")
	if waiting.is_empty() or not worn.all(func(row: Dictionary) -> bool: return row.observed_id in _bound()):
		return "quick slots: %s, waiting %s" % [_bound(), waiting]
	# The journey goes on: it walks, is saved and comes back the same.
	drive.hold(KEY_UP, true)
	for i in 64:
		drive.frame(TICK)
	drive.hold(KEY_UP, false)
	drive.frame(TICK)
	if port.snapshot.player.position == here.player.position:
		return "awake but cannot walk"
	failure = _save()
	if failure != "":
		return failure
	if current_scene.get_node("JourneySave").path != place or FileAccess.get_file_as_bytes(place) == record:
		return "rescued, and recorded as " + current_scene.get_node("JourneySave").path.get_file()
	var saved := [_seen(), drive.view.camera.state()]
	failure = await _load()
	if failure != "":
		return failure
	return "" if [_seen(), drive.view.camera.state()] == saved else "the rescued journey came back different"


## The other way: the record from before, unchanged, asked for twice as F9 does.
func _loaded() -> String:
	var failure := await _fall("loaded")
	if failure != "":
		return failure
	var path: String = current_scene.get_node("JourneySave").path
	var record := FileAccess.get_file_as_bytes(path)
	var old := current_scene
	_press(_window()._load)
	if current_scene != old or not current_scene.get_node("JourneySave").notice.text.contains("もう一度"):
		return "loaded without asking"
	for view: Vector2i in [Vector2i(640, 520), root.size]:
		root.size = view
		await _settle()
		# The line follows where the window came to lie.
		drive.frame(0.0)
		failure = _question_shows()
		if failure != "":
			return "%s: %s" % [view, failure]
	_press(_window()._inspect)
	await _settle()
	if (current_scene.get_node("JourneySave/JourneyNotice") as CanvasLayer).layer != 1:
		return "the line stays before the folio's layer without the result"
	_press(_window()._back)
	_press(_window()._load)
	if not current_scene.get_node("JourneySave").notice.text.contains("もう一度"):
		return "not asked again: " + current_scene.get_node("JourneySave").notice.text
	_press(_window()._load)
	await scene_changed
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	drive.frame(0.0)
	if _down() or _window().visible or _packed().is_empty() or FileAccess.get_file_as_bytes(path) != record:
		return "not the moment of the record"
	if current_scene.get_node("JourneySave").path != path or not current_scene.get_node("JourneySave").is_own():
		return "after F9 it is in another slot"
	# A record under other rules of rescue is refused by their name, and kept.
	var shipped := Port.content_root
	failure = EditedContent.put(path.get_base_dir().path_join("definitions"), {"rescue/rescue": ['"asleep_minutes": 120', '"asleep_minutes": 60']})
	for i in 2:
		drive.tap(KEY_F9)
	Port.content_root = shipped
	var said: String = current_scene.get_node("JourneySave").notice.text
	if failure == "" and (not said.contains("救助") or FileAccess.get_file_as_bytes(path) != record):
		failure = "refused with: " + said
	return failure


## The question is drawn before the result and clear of it, whole on the screen.
func _question_shows() -> String:
	var line: Label = current_scene.get_node("JourneySave").notice
	var hud := _window().get_canvas_layer_node()
	var box := line.get_global_rect()
	var result := _window()._panel.get_global_rect()
	if not line.is_visible_in_tree() or line.get_canvas_layer_node().layer <= hud.layer:
		return "the question is behind the result"
	return "" if not box.intersects(result) and root.get_visible_rect().encloses(box) \
			else "the question at %s, the result at %s in %s" % [box, result, root.get_visible_rect()]


## A key of the result does nothing while the bag lies over it, with or without the bag's own menu,
## and neither does the button pressed last. F9 stays the journey's own key: the bag shows what it asks.
func _covered() -> String:
	var failure := await _fall("covered", [])
	if failure != "":
		return failure
	var told := _window()
	var journey: Node = current_scene.get_node("JourneySave")
	for looking: bool in [false, true]:
		_press(told._inspect if looking else told._load)
		await _settle()
		drive.tap(KEY_TAB)
		for step: String in ["at once", "open", "with its menu"]:
			if step == "with its menu":
				drive.click(MOUSE_BUTTON_RIGHT, _ui()._hit_nodes[_packed()[0].observed_id].get_global_rect().get_center())
				await _settle()
				if not _ui().menu.visible:
					return "no menu in the bag"
			for key: Key in [KEY_ENTER, KEY_KP_ENTER]:
				drive.tap(key)
				if not _down() or drive.view.curtain.blocks() or not told.visible or told.inspecting() != looking or current_scene.get_node("JourneySave") != journey:
					return "looking %s, bag %s: %s reached the result" % [looking, step, OS.get_keycode_string(key)]
			await _settle()
		_ui().menu.close()
		drive.tap(KEY_F9)
		await _settle()
		if not _ui()._footer.text.contains("もう一度読み込む"):
			return "looking %s: the bag does not show what F9 asks: %s" % [looking, _ui()._footer.text]
		drive.tap(KEY_ENTER)
		if journey._pending != "" or not _down():
			return "looking %s: Enter answered F9" % looking
		drive.tap(KEY_TAB)
		await _settle()
	drive.tap(KEY_ENTER)
	return "" if _wakes() else "Enter does not wake once the bag is closed"


## Every way a hand has of asking for something: none may come through the dark, or after it.
func _fidget() -> void:
	for key: Key in [KEY_ENTER, KEY_F5, KEY_F9, KEY_F9, KEY_TAB, KEY_ESCAPE, KEY_SPACE, KEY_G, KEY_J, KEY_1, KEY_C]:
		drive.tap(key)
	for button: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_UP]:
		drive.click(button, root.get_visible_rect().get_center() + Vector2(90, 40))
	drive.click(MOUSE_BUTTON_LEFT, _window()._load.get_global_rect().get_center())
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(80, 0))


func _untouched(before: Dictionary, asked: int) -> String:
	var view: Node3D = drive.view
	var journey: Node = current_scene.get_node("JourneySave")
	var sent: Array = view.port.issued.slice(asked).filter(func(row: Array) -> bool: return row[0] != "rescue")
	if not sent.is_empty() or view.port.paused or view.pickup.is_bag_open() or view.menu.is_open() \
			or view.defeat.inspecting() or journey._pending != "":
		return "sent %s, paused %s, bag %s, pending '%s'" % [sent, view.port.paused, view.pickup.is_bag_open(), journey._pending]
	var now: Dictionary = view.camera.state()
	return "" if now.distance == before.distance else "the view moved: %s, %s" % [before, now]


## What shows between the button and the town: the place of the fall until all is dark, the dark
## alone for the frame before the hours pass and the frame they pass in, and then the town. Hands do
## nothing until it lifts. When nobody can be woken, the same picture comes back.
func _dark() -> String:
	var failure := await _fall("dark", [])
	if failure != "":
		return failure
	var view: Node3D = drive.view
	var curtain: CanvasLayer = view.curtain
	var fell: Node3D = view.terrain
	var before: Dictionary = view.camera.state()
	drive.tap(KEY_ENTER)
	var asked: int = view.port.issued.size()
	drive.hold(KEY_UP, true)
	drive.hold(KEY_Q, true)
	var shown := []
	for i in 60:
		_fidget()
		drive.frame(TICK)
		if (view.terrain == fell) != _down() or _window().visible != _down():
			return "the place and the window are not of the same moment"
		shown.append([curtain.darkness(), _down()])
		if not _down():
			break
		if view.camera.state() != before:
			return "the view moved behind the dark: %s, %s" % [before, view.camera.state()]
	# Pressed while the hours passed: it comes before the next frame.
	_fidget()
	failure = _untouched(before, asked)
	drive.hold(KEY_UP, false)
	drive.hold(KEY_Q, false)
	var awake: Dictionary = view.camera.state()
	if failure != "":
		return failure
	if _down() or shown[-1] != [1.0, false] or shown[-2] != [1.0, true] or shown[-3][0] == 1.0 or shown[0][0] == 0.0:
		return "it went dark as %s" % [shown]
	var over := root.find_children("*", "CanvasLayer", true, false).filter(func(other: CanvasLayer) -> bool:
		return other != curtain and other.layer >= curtain.layer)
	if not over.is_empty():
		return "over the dark lies %s" % [over]
	# However long the hours took, the town comes up over several frames, and the hands are free again.
	drive.frame(1.5)
	if curtain.darkness() == 1.0 or curtain.darkness() < 0.8 or curtain.blocks():
		return "it lifts by %f at once" % (1.0 - curtain.darkness())
	for i in 40:
		drive.frame(TICK)
	failure = _untouched(before, asked)
	if failure != "" or curtain.visible or view.camera.state() != awake or view.port.snapshot.player.velocity != Vector2.ZERO:
		return "after the dark: %s, dark %f, view %s, %s" % [failure, curtain.darkness(), awake, view.camera.state()]
	# A key held on through the dark walks once it has lifted.
	view.defeat.wake.emit()
	drive.hold(KEY_UP, true)
	var here: Dictionary = view.port.snapshot.player
	var town: Node3D = view.terrain
	var dark := 0
	for i in 60:
		drive.frame(TICK)
		dark += int(curtain.darkness() == 1.0)
		if curtain.blocks() and view.port.snapshot.player.position != here.position:
			return "walks in the dark"
	drive.hold(KEY_UP, false)
	drive.frame(TICK)
	if dark != 2 or curtain.visible or view.terrain != town or view.port.issued.filter(func(row: Array) -> bool: return row[0] == "rescue").back()[2] != "not_fallen":
		return "refused, it is dark for %d frames and then %f" % [dark, curtain.darkness()]
	return "" if view.port.snapshot.player.position != here.position else "the held key is lost"


## Looking at the world: the pointer and the camera reach it, nothing can be ordered, and Esc
## comes back to the same result, after closing the bag if that is open. Waking works from there.
func _inspected() -> String:
	var failure := await _fall("inspected")
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	var told := _window()
	_press(told._inspect)
	await _settle()
	if not told.inspecting() or told._wake.is_visible_in_tree() or not told._back.is_visible_in_tree():
		return "the result did not make way"
	if not get_root().get_visible_rect().encloses(told._bar.get_global_rect()):
		return "the bar does not fit: %s" % told._bar.get_global_rect()
	var before: Dictionary = port.snapshot
	var yaw: float = drive.view.camera.yaw
	drive.hold(KEY_Q, true)
	for i in 10:
		drive.frame()
	drive.hold(KEY_Q, false)
	drive.click(MOUSE_BUTTON_LEFT, get_root().get_visible_rect().get_center() + Vector2(120, 60))
	drive.tap(KEY_G)
	for i in 10:
		drive.frame()
	if drive.view.camera.yaw == yaw:
		return "the camera does not turn"
	if port.snapshot.tick != before.tick or port.snapshot.player != before.player:
		return "the fallen took an order"
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await _settle()
	drive.tap(KEY_ESCAPE)
	drive.frame(0.0)
	await _settle()
	if drive.view.pickup.is_bag_open() or not told.inspecting():
		return "Esc did not close the bag first"
	drive.tap(KEY_ESCAPE)
	drive.frame(0.0)
	await _settle()
	if told.inspecting() or not told._wake.is_visible_in_tree():
		return "Esc does not come back"
	_press(told._inspect)
	await _settle()
	drive.view.camera.pitch = 10.0
	var away: float = drive.view.camera.distance
	# A right press on the place of the fall, let go when the town is there: a click on neither.
	var held := InputEventMouseButton.new()
	held.button_index = MOUSE_BUTTON_RIGHT
	held.position = get_root().get_visible_rect().get_center() + Vector2(120, 60)
	held.pressed = true
	root.push_input(held, true)
	_press(told._bar.find_child("Wake", true, false))
	if not _wakes() or told.visible:
		return "the bar does not wake"
	var let_go := held.duplicate()
	let_go.pressed = false
	root.push_input(let_go, true)
	drive.frame(TICK)
	if drive.view.menu.is_open():
		return "a press from before the dark opened a menu in the town"
	return _viewed() if drive.view.camera.distance == away else "waking zooms"


## The bag still opens over it. Enter wakes, and with no record there is nothing to load, which the
## button says. A window too narrow for all of it keeps both ways on in sight.
func _read() -> String:
	var failure := await _fall("read", [])
	if failure != "":
		return failure
	drive.tap(KEY_TAB)
	drive.frame(0.0)
	await _settle()
	if not drive.view.pickup.is_bag_open() or not _ui().book.visible:
		return "a fallen traveller cannot look into the bag"
	drive.tap(KEY_TAB)
	DirAccess.remove_absolute(current_scene.get_node("JourneySave").path)
	_window().hide()
	root.size = Vector2i(520, 550)
	drive.frame(0.0)
	await _settle()
	var seen := root.get_visible_rect()
	# With nothing worn there is more than the row has room for, and its last place counts the rest.
	var goods: Control = _window()._goods
	var pieces: int = _packed().reduce(func(sum: int, row: Dictionary) -> int: return sum + row.count, 0)
	var shown := 0
	for slot in goods.get_children().slice(0, -1):
		shown += int(slot.get_node("Count").text.trim_prefix("×")) if slot.has_node("Count") else 1
	if goods.get_child_count() != 8 or not goods.has_node("Rest") or goods.get_node("Rest").text != "ほか%d" % (pieces - shown) \
			or not seen.encloses(goods.get_global_rect()):
		return "of %d pieces %d are shown in the small window" % [pieces, shown]
	for button: Button in [_window()._wake, _window()._inspect, _window()._load]:
		if not button.is_visible_in_tree() or not seen.encloses(button.get_global_rect()):
			return "%s is out of the small window: %s" % [button.name, button.get_global_rect()]
	if not _window()._load.disabled or _window()._wake.disabled:
		return "offers a record that is not there"
	# Its hint is a window of its own, and must not stay over the dark.
	_point(_window()._load)
	await create_timer(0.8).timeout
	var hints := func() -> Array:
		return root.find_children("*", "Popup", true, false).filter(func(hint: Popup) -> bool: return hint.visible)
	if hints.call().size() != 1:
		return "no hint on the button without a record: %s" % [hints.call()]
	drive.tap(KEY_ENTER)
	await process_frame
	if not hints.call().is_empty() or not _down():
		return "the hint lies over the dark"
	root.size = Driver.game_window()
	return "" if _wakes() else "Enter does not wake"
