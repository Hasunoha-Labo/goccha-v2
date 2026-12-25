extends "res://explore/talk/talk_test.gd"
## Who takes each key: every action of the list is pressed in every place it can meet, held for a
## moment and let go, and what came of it is held to key_order.tsv.

const Actions := preload("res://explore/ui/actions.gd")
const BagTest := preload("res://explore/inventory/bag_rows_test.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const HELD := 2
const ROW := 51
const SALVE := 52
const CHARGE := 31

## Where Alt shows nothing that can be taken, and no key does one thing with it and another without.
const FREE_OF_ALT := ["bag", "item menu", "status page", "body's menu", "talk", "talk, answering", "map", "pause menu", "fallen", "fallen, looking", "fallen, bag"]

## A line for each key, a column for each place, and in each field what came of it; "-" is nothing.
const TABLE := "res://explore/ui/key_order.tsv"


class Everything extends Speaking:
	var rows: Array = []

	func object_snapshot() -> Dictionary:
		var objects := super()
		objects.bag = BagTest.good_bag(rows)
		return objects

	func query_rescue() -> Dictionary:
		return {"reason": "", "at_rest": hp == 0, "left": [], "cause": "hunger", "by": "", "place": Vector2i.ZERO, "refuge": Vector2i.ZERO,
			"underground": false, "journeyed": 10, "minutes": 60, "paid_money": 0, "refuge_building": ""}

	func rescue() -> Dictionary:
		log.append(["rescue"])
		return query_rescue().merged({"reason": "no_refuge"}, true)

	func save_journey_view(_to: String, _view: Dictionary) -> String:
		log.append(["save"])
		return "io"


var _first := {}
var _first_camera := {}
var _slots: Variant
var _made := 0


func _cases() -> Array:
	return [_the_list_says_where, _every_window_is_asked, _nothing_passes_a_new_window, _a_repeat_goes_where_its_press_went,
			_generated_press_sequences, _map_pad_close, _alt_is_no_matter, _every_key_everywhere]


func _run() -> void:
	JourneySlots.folder = DirAccess.create_temp("journeys", true).get_current_dir()
	Engine.max_fps = 0
	await super()


func _places() -> Dictionary:
	return {
		"walk": func() -> void: pass,
		"stopped": func() -> void: drive.view.port.set_paused(true),
		"bag": func() -> void: drive.view.pickup.turn_bag(drive.view.port),
		"bag, pointing": func() -> void: await _point(),
		"item menu": func() -> void:
			await _point()
			drive.click(MOUSE_BUTTON_RIGHT, _on_salve()),
		"status page": func() -> void:
			drive.view.pickup.turn_bag(drive.view.port)
			drive.view.inventory._turn_to("stats"),
		"body": func() -> void: drive.view._search(BODY),
		"body's menu": func() -> void:
			drive.view._search(BODY)
			await _pass(3)
			drive.click(MOUSE_BUTTON_RIGHT, _in_middle("Loot%d" % CHARGE)),
		"body and bag": func() -> void:
			drive.view._search(BODY)
			drive.view.pickup.turn_bag(drive.view.port),
		"ground": func() -> void: drive.view._search(drive.view.LootPanel.GROUND),
		"shop": func() -> void: drive.view._trade(KEEPER),
		"shop alone": func() -> void:
			drive.view._trade(KEEPER)
			drive.view.pickup.turn_bag(drive.view.port),
		"map": func() -> void: drive.view._turn_chart(),
		"talk": func() -> void: drive.view._talk(SPEAKER),
		"talk, answering": func() -> void:
			drive.view._talk(SPEAKER)
			for i in 9:
				if not drive.view.talk.talk.can_answer():
					drive.view.talk.talk.go_on(),
		"world menu": func() -> void: drive.view._open_menu(_ground()),
		"pause menu": func() -> void: drive.view.get_node("PauseDesk")._open(),
		"settings": func() -> void: _open_settings(),
		"settings, volume": func() -> void:
			drive.view.graphics.choose("volume", 50)
			_open_settings().find_child("Volume", true, false).grab_focus(),
		"settings, size": func() -> void: _open_settings().find_child("DisplaySize", true, false).grab_focus(),
		"settings, sizes": func() -> void:
			var sizes: OptionButton = _open_settings().find_child("DisplaySize", true, false)
			sizes.grab_focus()
			sizes.show_popup(),
		"fallen": func() -> void: field.hp = 0,
		"fallen, looking": func() -> void:
			field.hp = 0
			await _pass(3)
			drive.view.defeat.inspect(),
		"fallen, bag": func() -> void:
			field.hp = 0
			await _pass(3)
			drive.view.pickup.turn_bag(drive.view.port),
		"dark": func() -> void: drive.view.curtain.fall(func() -> void: pass),
	}


func _ground() -> Vector2:
	return drive.view.camera.unproject_position(Vector3(18.6, 0.5, 22.0))


func _on_salve() -> Vector2:
	return _in_middle("Item%d" % SALVE)


func _in_middle(called: String) -> Vector2:
	return drive.view.find_child(called, true, false).get_global_rect().get_center()


## The settings, opened from the pause menu.
func _open_settings() -> Control:
	var desk: Node = drive.view.get_node("PauseDesk")
	desk._open()
	desk._settings()
	return desk.settings


func _point() -> void:
	drive.view.pickup.turn_bag(drive.view.port)
	await _pass(3)
	var move := InputEventMouseMotion.new()
	move.position = _on_salve()
	root.push_input(move, true)


func _pass(frames: int) -> void:
	for i in frames:
		# The game stands still behind its menu.
		if not paused:
			drive.frame()
		await process_frame


## The same scene again, put back by hand and looked over, or a new one where that is not enough.
func _start() -> void:
	if not _first.is_empty():
		_tidy()
		await _pass(1)
		if _look() == _first:
			return
	paused = false
	await _open(func() -> void:
		field = Everything.new(field.truth, START)
		_furnish())
	root.remove_child(drive.view)
	root.add_child(drive.view)
	current_scene = drive.view
	await _pass(3)
	_first_camera = drive.view.camera.state()
	_first = _look()
	_slots = drive.view.inventory.hotbar_state()
	_made += 1


func _furnish() -> void:
	field._position = START
	field._destination = null
	field.recovering = 0
	field.hp = 36
	field.people = {SPEAKER: AT, KEEPER: Vector2(16.5, 21.6)}
	field.calls = {SPEAKER: "（呼ぶ声）"}
	field.traders = [KEEPER]
	field.entrance = Vector2(16.0, 20.0)
	field.foes = {FOE: _foe(Vector2(15.6, 20.2)), BODY: _foe(Vector2(16.9, 20.9), "fallen")}
	field.loot = {BODY: [LootRows.good_row(CHARGE, {"weight_g": 200, "width": 1, "height": 1})]}
	field.things = {SWORD: _thing("剣", Vector2(16.3, 20.8), "iron_sword"), HERB: _thing("包み", Vector2(16.7, 20.2))}
	field.carried = []
	field.rows = [BagTest.good_row(ROW), BagTest.good_row(SALVE).merged({"name": "軟膏", "slot": "", "identified": true,
			"appearance": "salve", "actions": ["use", "equip", "rotate", "move"], "x": 4, "width": 1, "height": 1}, true)]


func _tidy() -> void:
	var view: Node3D = drive.view
	var desk: Node = view.get_node("PauseDesk")
	desk.settings._size_options.get_popup().hide()
	desk.settings.close()
	desk._rest()
	view.chart.close()
	view.menu.close()
	view._put_away()
	view.end_intent()
	if view.pickup.is_bag_open():
		view.pickup.turn_bag(view.port)
	view.port.set_paused(false)
	view.port.set_crouched(false)
	view.port.stop()
	view.graphics.reset()
	view.get_node("JourneySave")._clear()
	view.inventory.restore_hotbar(_slots)
	_furnish()
	view.pickup.target = _first["next thing"]
	view.camera.reset()


## What can come of a key, each by a word or its present value.
func _look() -> Dictionary:
	var view: Node3D = drive.view
	var desk: Node = view.get_node("PauseDesk")
	var camera: Dictionary = view.camera.state()
	var focus := root.gui_get_focus_owner()
	var sizes: PopupMenu = desk.settings._size_options.get_popup()
	var chosen: Dictionary = view.graphics.choices.duplicate()
	chosen.erase("metrics")
	return chosen.merged({
		"turn": snappedf(camera.yaw, 0.01), "tilt": snappedf(camera.pitch, 0.01), "zoom": snappedf(camera.distance, 0.01), "slide": camera.look,
		"bag": view.pickup.is_bag_open(), "status": view.pickup.is_bag_open() and view.inventory.page == "stats", "item menu": view.inventory.menu.is_open(), "goods": view.loot.visible, "shop": view.shop.visible,
		"talk": view.talk.active(), "reply": view.talk.talk.chosen, "words": view.talk.talk.page,
		"world menu": view.menu.is_open(), "pause menu": desk.menu.visible, "settings": desk.settings.visible, "line": desk._at,
		"result": view.defeat.visible and not view.defeat.inspecting(), "stopped": view.port.paused, "crouched": view.port.snapshot.player.crouched, "meter": view.graphics.choices.metrics,
		"next thing": view.pickup.target, "slots": str(view.inventory.hotbar.bound), "aim": view.aiming,
		"rims": view.objects.rimmed().size() > 0, "notice": view.get_node("JourneySave").notice.text, "dark": view.curtain.blocks(),
		"map": view.chart.visible, "goods menu": view.loot.menu.is_open(), "focus": str(focus.name) if focus != null else "",
		"sizes": sizes.visible, "size pointed at": sizes.get_focused_item() if sizes.visible else -1,
	})


## One press of every key and button an action starts on, by its name.
func _keys() -> Dictionary:
	var keys := {}
	for action: StringName in Actions.TABLE:
		var event: InputEvent = InputMap.action_get_events(action)[0].duplicate()
		event.device = (InputEventKey.new() if event is InputEventKey else InputEventMouseButton.new()).device
		if event is InputEventKey:
			# What a keyboard sends of a key.
			event.physical_keycode = event.physical_keycode if event.physical_keycode else event.keycode
			event.keycode = event.physical_keycode
		else:
			event.position = _ground()
		keys.get_or_add(_names(action)[0] if event is InputEventKey else KeyNames.name_of(event), event)
	return keys


func _give_key(event: InputEvent) -> String:
	var before := _look()
	field.log.clear()
	var said := {}
	for pressed: bool in [true, false]:
		event.pressed = pressed
		Input.parse_input_event(event.duplicate())
		Input.flush_buffered_events()
		for i in HELD if pressed else 1:
			await _pass(1)
			var now := _look()
			for what: String in before:
				if now[what] != before[what]:
					said[what if not now[what] is bool else what + (" on" if now[what] else " off")] = true
	for sent: Array in field.log:
		said["%s %s" % [sent[0], sent[2]] if sent[0] in ["bag_action", "loot_action"] and sent.size() > 2 else str(sent[0])] = true
	var told := said.keys()
	told.sort()
	return ", ".join(told) if told else "-"


static func _names(action: StringName) -> Array:
	return Array(KeyNames.all(action)).map(func(name: String) -> String: return name.replace("Option", "Alt"))


func _every_key_everywhere() -> String:
	return await _press_all(false)


func _press_all(with_alt: bool) -> String:
	var wrong := PackedStringArray()
	var places := _places()
	var table := _read()
	await _start()
	if table.keys() != places.keys():
		return "the table has the places %s" % [table.keys()]
	var pressed := 0
	for place: String in places:
		if table[place].keys() != _keys().keys():
			return "the table has the keys %s" % [table[place].keys()]
		var fresh := false
		for key: String in table[place]:
			if with_alt and place not in FREE_OF_ALT and (key != "Esc" or place == "settings, sizes"):
				continue
			if not fresh:
				await _start()
				await places[place].call()
				await _pass(2)
			var event: InputEvent = _keys()[key]
			var wanted: String = table[place][key]
			if with_alt and event is InputEventKey:
				event.alt_pressed = true
				if not Actions.TABLE.keys().any(func(action: StringName) -> bool: return key in _names(action) and drive.view.presses.with_alt(action)):
					wanted = "-"
			var did := await _give_key(event)
			pressed += 1
			# What moved nothing but the view leaves the place as it was.
			fresh = place != "dark" and did in ["-", "turn", "tilt", "zoom", "slide", "aim on", "rims on"]
			if fresh:
				drive.view.camera.restore(_first_camera)
			if did != wanted:
				wrong.append("%s, %s%s: %s instead of %s" % [place, "Alt and " if with_alt else "", key, did, wanted])
	paused = false
	judged["with Alt" if with_alt else "keys pressed"] = pressed
	judged["scenes made"] = _made
	return "\n".join(wrong)


## Place -> key -> what came of it.
func _read() -> Dictionary:
	var lines := FileAccess.get_file_as_string(TABLE).strip_edges().split("\n")
	var places := lines[0].split("\t").slice(1)
	var table := {}
	for line in lines.slice(1):
		var fields := line.split("\t")
		for i in places.size():
			table.get_or_add(places[i], {})[fields[0]] = fields[i + 1]
	return table


## The list (actions.gd) names every place where the table has a key do something, or a key put
## there would not be told of the other. What an open menu takes, it takes before all of them.
func _the_list_says_where() -> String:
	var table := _read()
	var called := {"walk": "walk", "bag": "bag", "body": "loot", "shop": "shop", "talk, answering": "talk", "pause menu": "pause"}
	for place: String in called:
		for key: String in table[place]:
			var on := Actions.TABLE.keys().filter(func(action: StringName) -> bool:
				return action in Actions.FIXED or called[place] in Actions.places(action))
			if table[place][key] != "-" and not on.any(func(action: StringName) -> bool: return key in _names(action)):
				return "%s does %s in %s, and the list has nothing on it there" % [key, table[place][key], place]
	return ""


## Every window that can lie over the world is asked for its keys (_open_windows): whatever says it keeps
## them, and whatever is opened and closed, unless it lies in one that is asked.
func _every_window_is_asked() -> String:
	await _start()
	var view := drive.view
	var asked: Array = view.presses.windows.call()
	view.shop.visible = not view.shop.visible
	asked += view.presses.windows.call()
	view.shop.visible = not view.shop.visible
	for window: Object in asked:
		var unknown: Array = window.passing.filter(func(action: StringName) -> bool: return not Actions.TABLE.has(action))
		if unknown:
			return "%s lets through %s, which is no action" % [window.name, unknown]
	for node in view.find_children("*", "", true, false):
		if not node.has_method("keeps_keys") and not (node is CanvasItem and node.has_method("close")):
			continue
		var over := node
		while over != view and over not in asked:
			over = over.get_parent()
		if over == view:
			return "%s is not in _open_windows (explore.gd), so keys go on past it to the world" % node.get_path()
	return ""


## An open window that says nothing of what goes on past it.
class Bare:
	var passing := []

	func keeps_keys() -> bool:
		return true

	func use(_given: Array) -> bool:
		return false


## No key does anything past a window that names nothing, whatever is open below it, nor once that
## window has closed while the key is still down.
func _nothing_passes_a_new_window() -> String:
	var places := _places()
	for place: String in ["walk", "bag", "body and bag"]:
		await _start()
		await places[place].call()
		await _pass(2)
		var order: Node = drive.view.presses
		var below: Callable = order.windows
		for key: String in _keys():
			var event: InputEvent = _keys()[key]
			if not event is InputEventKey:
				continue
			order.windows = func() -> Array: return [Bare.new()]
			var before := _look()
			field.log.clear()
			for pressed: bool in [true, false]:
				event.pressed = pressed
				Input.parse_input_event(event.duplicate())
				Input.flush_buffered_events()
				await _pass(1)
				order.windows = below
				await _pass(1)
				if _look() != before or not field.log.is_empty():
					return "%s went past it in %s: %s" % [key, place, field.log]
	return ""


## Whatever repeats while it is held goes on with what its press did, and does nothing to a menu that
## has opened since. (A press does close that menu, which the table holds.)
func _a_repeat_goes_where_its_press_went() -> String:
	var places := _places()
	for action: StringName in drive.view.presses.REPEATS:
		var event := _key_of(action)
		for opened: bool in [false, true]:
			await _start()
			_send(event, true)
			await _pass(2)
			if opened:
				await places["world menu"].call()
				await _pass(2)
			var before := _look()
			_send(event, true, true)
			await _pass(2)
			var now := _look()
			var moved := before.keys().filter(func(what: String) -> bool: return now[what] != before[what] and what != "slide")
			_send(event, false)
			if moved != (["zoom"] if action.begins_with("explore_zoom") else []):
				return "%s, repeated with the menu %s, changed %s" % [action, "open" if opened else "shut", moved]
	await _start()
	await places["talk, answering"].call()
	await _pass(2)
	var down := _key_of(&"ui_down")
	var replies := []
	for repeated: bool in [false, true]:
		_send(down, true, repeated)
		await _pass(1)
		replies.append(drive.view.talk.talk.chosen)
	_send(down, false)
	return "" if replies[0] != replies[1] else "a repeat chose no other reply: %s" % [replies]


## Over generated sequences of presses, echoes, releases in any order, modifiers and windows opening
## or closing: each repeating key keeps its own receiver (unless paused or Cmd/Ctrl is held), and
## each held key reaches the world iff its last press passed every open window and it stays down.
func _generated_press_sequences() -> String:
	var failure := await _generated_repeat_sequences()
	if failure != "":
		return failure
	return await _generated_held_sequences()


func _generated_repeat_sequences() -> String:
	var places := _places()
	var rng := RandomNumberGenerator.new()
	rng.seed = 284
	var modifiers: Array[Array] = [
		["shift", KEY_SHIFT], ["alt", KEY_ALT], ["ctrl", KEY_CTRL], ["cmd", KEY_META],
	]
	var others: Array[Key] = [KEY_W, KEY_Q, KEY_SPACE, KEY_F3, KEY_Z]
	var scenarios := [
		["walk", &"explore_zoom_in", &"explore_zoom_out"],
		["walk", &"explore_zoom_out", &"explore_zoom_in"],
		["talk, answering", &"ui_down", &"ui_up"],
		["talk, answering", &"ui_up", &"ui_down"],
		["pause menu", &"ui_down", &"ui_up"],
		["pause menu", &"ui_up", &"ui_down"],
	]
	var checked := 0
	for trial in 30:
		var pick: Array = scenarios[trial % scenarios.size()]
		var place: String = pick[0]
		var action: StringName = pick[1]
		var opposite: StringName = pick[2]
		await _start()
		await places[place].call()
		await _pass(2)
		var desk: Node = drive.view.get_node("PauseDesk")
		if place == "pause menu" and action == &"ui_up":
			desk._mark(desk._buttons.size() - 1)
		var main_ev := _key_of(action)
		var opp_ev := _key_of(opposite)
		_send(main_ev, true)
		await _pass(1)
		var held_mods := {"shift": false, "alt": false, "ctrl": false, "cmd": false}
		var held_extra: Array[InputEventKey] = []
		var world_menu_open := false
		var pause_over := false
		for step in 7:
			var roll := rng.randf()
			if roll < 0.45:
				var m: Array = modifiers[rng.randi() % modifiers.size()]
				var name_m: String = m[0]
				var next_down: bool = not held_mods[name_m]
				held_mods[name_m] = next_down
				_send(_with_mods(_plain_key(m[1]), held_mods), next_down)
			elif roll < 0.72:
				if not held_extra.is_empty() and rng.randf() < 0.5:
					var idx := rng.randi() % held_extra.size()
					var rel: InputEventKey = held_extra.pop_at(idx)
					_send(_with_mods(rel, held_mods), false)
				else:
					var candidate := opp_ev if rng.randf() < 0.35 else _plain_key(others[rng.randi() % others.size()])
					# Space in talk/pause would close the dialog/menu under test; pick Z instead.
					if place != "walk" and candidate.physical_keycode == KEY_SPACE:
						candidate = _plain_key(KEY_Z)
					if not held_extra.any(func(k: InputEventKey) -> bool: return k.physical_keycode == candidate.physical_keycode):
						held_extra.append(candidate)
						_send(_with_mods(candidate, held_mods), true)
			elif place == "walk" and roll < 0.86:
				if not world_menu_open and not pause_over:
					await places["world menu"].call()
					world_menu_open = drive.view.menu.is_open()
				elif world_menu_open:
					drive.view.menu.close()
					world_menu_open = false
			elif place != "pause menu":
				if not pause_over:
					desk._open()
					pause_over = true
				else:
					desk._rest()
					pause_over = false
			await _pass(1)
			# Keep room for one step so clamping does not mask a working repeat.
			if place == "walk":
				drive.view.camera.distance = 15.5
			elif place == "pause menu":
				desk._mark(0 if action == &"ui_down" else desk._buttons.size() - 1)
			var before_dist: float = drive.view.camera.distance
			var before_reply: int = drive.view.talk.talk.chosen
			var before_line: int = desk._at
			var menu_before: bool = drive.view.menu.is_open()
			world_menu_open = menu_before
			var echo_ev := _with_mods(main_ev, held_mods)
			var blocked_by_cmd := echo_ev.is_command_or_control_pressed()
			_send(echo_ev, true, true)
			await _pass(1)
			var expect_act := not blocked_by_cmd and not pause_over
			if place == "walk":
				var zoomed: bool = (drive.view.camera.distance < before_dist if action == &"explore_zoom_in"
						else drive.view.camera.distance > before_dist)
				if zoomed != expect_act:
					return "trial %d step %d (%s, %s, mods %s, pause %s): zoomed=%s expected %s" % [
							trial, step, place, action, held_mods, pause_over, zoomed, expect_act]
				if menu_before and not drive.view.menu.is_open():
					return "trial %d step %d: repeat closed world menu" % [trial, step]
			elif place == "talk, answering":
				var moved_reply: bool = drive.view.talk.talk.chosen != before_reply
				if moved_reply != expect_act:
					return "trial %d step %d (%s, %s, mods %s, pause %s): reply moved=%s expected %s" % [
							trial, step, place, action, held_mods, pause_over, moved_reply, expect_act]
			else:
				var moved_line: bool = desk._at != before_line
				if moved_line != expect_act:
					return "trial %d step %d (%s, %s, mods %s): line moved=%s expected %s" % [
							trial, step, place, action, held_mods, moved_line, expect_act]
			checked += 1
		# Release all held keys in a shuffled order, then verify a stray echo does nothing.
		var to_release: Array = [main_ev] + held_extra
		for m: Array in modifiers:
			if held_mods[m[0]]:
				to_release.append(_plain_key(m[1]))
		while not to_release.is_empty():
			var idx := rng.randi() % to_release.size()
			var ev: InputEventKey = to_release.pop_at(idx)
			_send(ev, false)
		if pause_over:
			desk._rest()
		await _pass(1)
		var dist_after: float = drive.view.camera.distance
		var reply_after: int = drive.view.talk.talk.chosen
		var line_after: int = desk._at
		_send(main_ev, true, true)
		await _pass(1)
		_send(main_ev, false)
		if place == "walk" and drive.view.camera.distance != dist_after \
				or place == "talk, answering" and drive.view.talk.talk.chosen != reply_after \
				or place == "pause menu" and desk._at != line_after:
			return "trial %d (%s): echo still acted after %s was released" % [trial, place, action]
	judged["repeat steps"] = checked
	return ""


func _generated_held_sequences() -> String:
	const PressOrder := preload("res://explore/ui/press_order.gd")
	var rng := RandomNumberGenerator.new()
	rng.seed = 285
	var pool: Array[StringName] = [
		&"explore_move_forward", &"explore_move_back", &"explore_camera_forward",
		&"explore_turn_right", &"explore_tilt_up", &"explore_aim", &"show_takeable",
	]
	await _start()
	var view := drive.view
	var order: Node = view.presses
	var below: Callable = order.windows
	var bare := Bare.new()
	var bare_open := false
	order.windows = func() -> Array: return ([bare] + below.call()) if bare_open else below.call()
	var down := {}
	var blocked := {}
	for a: StringName in pool:
		down[a] = false
		blocked[a] = false
	var steps := 240
	for step in steps:
		var roll := rng.randf()
		if roll < 0.35:
			var a: StringName = pool[rng.randi() % pool.size()]
			if not down[a]:
				var open_wins: Array = order.windows.call()
				var stopped := open_wins.any(func(w: Object) -> bool: return w.keeps_keys() and a not in w.passing)
				_send(_key_of(a), true)
				down[a] = true
				blocked[a] = stopped
			else:
				_send(_key_of(a), false)
				down[a] = false
				blocked[a] = false
		elif roll < 0.65:
			var held_now := pool.filter(func(a: StringName) -> bool: return down[a])
			if not held_now.is_empty():
				var a: StringName = held_now[rng.randi() % held_now.size()]
				if rng.randf() < 0.6:
					_send(_key_of(a), false)
					down[a] = false
					blocked[a] = false
				else:
					_send(_key_of(a), true, true)
		else:
			var which := rng.randi() % 4
			if which == 0:
				bare_open = not bare_open
			elif which == 1:
				if view.chart.visible:
					view.chart.close()
				else:
					view.chart.open()
			elif which == 2:
				view.pickup.turn_bag(view.port)
			else:
				if view.talk.active():
					view.talk.leave()
				else:
					view._talk(SPEAKER)
		await _pass(1)
		for a: StringName in pool:
			var want: bool = down[a] and not blocked[a]
			var got: bool = PressOrder.pressed(a)
			if got != want:
				order.windows = below
				for k: StringName in pool:
					if down[k]:
						_send(_key_of(k), false)
				return "held step %d, %s: pressed=%s expected %s (down=%s blocked=%s bare=%s map=%s bag=%s talk=%s)" % [
						step, a, got, want, down[a], blocked[a], bare_open, view.chart.visible, view.pickup.is_bag_open(), view.talk.active()]
	order.windows = below
	for a: StringName in pool:
		if down[a]:
			_send(_key_of(a), false)
	await _pass(1)
	for a: StringName in pool:
		if PressOrder.pressed(a):
			return "%s stayed pressed after all keys were released" % a
	judged["held steps"] = steps
	return ""


## Pad B closes the map (and clears pending save confirmation) as on main, stays ignored behind the
## pause menu, and changes no other window.
func _map_pad_close() -> String:
	var places := _places()
	var pad_b := InputEventJoypadButton.new()
	pad_b.button_index = JOY_BUTTON_B
	await _start()
	drive.view.get_node("JourneySave")._pending = "load"
	drive.view.get_node("JourneySave").notice.text = "pending"
	drive.view._turn_chart()
	await _pass(2)
	await _tap_pad(pad_b)
	if drive.view.chart.visible or drive.view.get_node("JourneySave")._pending != "" or drive.view.get_node("JourneySave").notice.text != "":
		return "Pad B over map: visible=%s pending=%s notice=%s" % [drive.view.chart.visible,
				drive.view.get_node("JourneySave")._pending, drive.view.get_node("JourneySave").notice.text]
	await _start()
	drive.view._turn_chart()
	await _pass(2)
	drive.view.get_node("PauseDesk")._open()
	await _pass(2)
	await _tap_pad(pad_b)
	if not drive.view.chart.visible or not drive.view.get_node("PauseDesk").menu.visible:
		return "Pad B over paused map changed map=%s pause=%s" % [drive.view.chart.visible, drive.view.get_node("PauseDesk").menu.visible]
	for place: String in ["bag", "body", "shop", "talk, answering", "world menu", "pause menu", "settings", "fallen, looking"]:
		await _start()
		await places[place].call()
		await _pass(2)
		var before := _look()
		await _tap_pad(pad_b)
		if _look() != before:
			return "Pad B in %s changed state" % place
	return ""


func _tap_pad(event: InputEventJoypadButton) -> void:
	for pressed: bool in [true, false]:
		var dup: InputEventJoypadButton = event.duplicate()
		dup.pressed = pressed
		Input.parse_input_event(dup)
		Input.flush_buffered_events()
		await _pass(1)


static func _plain_key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.physical_keycode = code
	key.keycode = code
	return key


static func _with_mods(event: InputEventKey, mods: Dictionary) -> InputEventKey:
	var dup: InputEventKey = event.duplicate()
	dup.shift_pressed = mods.get("shift", false)
	dup.alt_pressed = mods.get("alt", false)
	dup.ctrl_pressed = mods.get("ctrl", false)
	dup.meta_pressed = mods.get("cmd", false)
	return dup


## With Alt held a key does what it does without, or nothing where every action on it needs Alt let go.
## Esc leads out of everywhere but an open list, which is the engine's own.
func _alt_is_no_matter() -> String:
	return await _press_all(true)


func _key_of(action: StringName) -> InputEventKey:
	var on := InputMap.action_get_events(action).filter(func(event: InputEvent) -> bool: return event is InputEventKey)
	var key: InputEventKey = on[0].duplicate()
	key.device = InputEventKey.new().device
	key.physical_keycode = key.physical_keycode if key.physical_keycode else key.keycode
	key.keycode = key.physical_keycode
	return key


func _send(event: InputEventKey, pressed: bool, echo := false) -> void:
	event.pressed = pressed
	event.echo = echo
	Input.parse_input_event(event.duplicate())
	Input.flush_buffered_events()
