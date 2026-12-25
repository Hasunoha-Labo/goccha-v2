extends "res://explore/tests/map_stage.gd"
## Whatever the player puts where, no action loses its last key, no two that work in one place share
## one, Esc stays, and the next start finds it so. A refusal changes nothing.

const Actions := preload("res://explore/ui/actions.gd")
const Bindings := preload("res://explore/ui/bindings.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WholeFile := preload("res://explore/whole_file.gd")
const STEPS := 600
## Keys no action starts on.
const SPARE := [KEY_B, KEY_H, KEY_I, KEY_L, KEY_N, KEY_O, KEY_Y, KEY_Z, KEY_F1, KEY_F2, KEY_SEMICOLON]

var _refused := {}
var _swapped := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Bindings.path = _dir.get_current_dir().path_join("keys.cfg")
	Bindings.start()
	await Runner.run(self, [_any_order_of_changes, _a_taken_key, _the_brackets, _the_next_start, _the_screens_of_the_next_start, _a_spoilt_file, _unknown_and_names, _file_safety_and_order, _whole_file_cutoff, _odd_bytes_anywhere], _leave,
			func(n: int) -> String: return "bindings: %d cases, %d keys swapped, refused %s" % [n, _swapped, _refused])


static func _key(code: int, alt := false) -> InputEvent:
	if code < 0:
		var button := InputEventMouseButton.new()
		button.button_index = -code as MouseButton
		button.alt_pressed = alt
		button.pressed = true
		return button
	var key := InputEventKey.new()
	key.physical_keycode = code as Key
	key.keycode = code as Key
	key.alt_pressed = alt
	key.pressed = true
	return key


## Any key on any action, mostly with a swap where it is taken, else over it, and now and then one
## action put back: nobody is left without a key, the key chosen does it, what shares a key is told,
## and a swap leaves its key to one action and shares no other. A refusal changes nothing. All of it
## back is as it was.
func _any_order_of_changes() -> String:
	var chance := RandomNumberGenerator.new()
	chance.seed = 284
	var first := _state()
	var codes: Array = SPARE + [KEY_ESCAPE, KEY_CTRL, KEY_META, KEY_ALT, KEY_SHIFT, 0, KEY_UNKNOWN, -MOUSE_BUTTON_XBUTTON1]
	for action: StringName in Actions.TABLE:
		codes.append_array(Bindings._inputs(action))
	var names := Actions.TABLE.keys()
	for i in STEPS:
		var action: StringName = names[chance.randi() % names.size()]
		var event := _key(codes[chance.randi() % codes.size()], chance.randf() < 0.05)
		var before := _state()
		var shared := _shared()
		var taken := Bindings.clashes(action, event)
		var way := chance.randf()
		if way < 0.05:
			Bindings.reset(action)
			if _state()[action] != first[action]:
				return "%s did not come back" % action
			continue
		var swaps := way > 0.25
		var said := Bindings.swap(action, event) if swaps else Bindings.set_input(action, event)
		var told := "%s of %s on %s: '%s'" % ["swap" if swaps else "set", action, KeyNames.name_of(event), said]
		if said != "":
			_refused[said] = _refused.get(said, 0) + 1
			if _state() != before:
				return told + " and changed something"
			continue
		if KeyNames.name_of(event) not in KeyNames.all(action) or not event.is_action_pressed(action):
			return told + ", which is not among its keys"
		if swaps:
			_swapped += int(not taken.is_empty())
			if not Bindings.clashes(action, event).is_empty():
				return "%s still shares it with %s" % [told, Bindings.clashes(action, event)]
			for pair: Array in _shared():
				if pair not in shared:
					return "%s made %s share a key" % [told, pair]
		for row in Bindings.rows():
			if row.keys.is_empty():
				return "%s left %s without a key" % [told, row.action]
			if row.fixed and row.changed:
				return "%s moved %s" % [told, row.action]
			if row.action != action and (row.action not in taken or not swaps) and before[row.action] != _state()[row.action]:
				return "%s changed %s" % [told, row.action]
	for why in ["fixed", "escape", "system", "held", "kind", "clash"]:
		if not _refused.has(why):
			return "nothing was refused as '%s': %s" % [why, _refused]
	if _swapped < 50:
		return "only %d keys were swapped" % _swapped
	var one: StringName = names.filter(func(action: StringName) -> bool: return _state()[action] != first[action])[0]
	Bindings.reset(one)
	if _state()[one] != first[one]:
		return "%s alone did not come back" % one
	Bindings.reset_all()
	return "" if _state() == first else "not all came back"


## The pairs told to share a key. Every one that a press would find is among them.
func _shared() -> Array:
	var told := []
	for row in Bindings.rows():
		for other: StringName in row.clashes:
			if [row.action, other] not in told:
				told.append([row.action, other])
	return told


## Shift with a comma types a bracket, and the stairs hear the character.
func _the_brackets() -> String:
	var bracket := _key(KEY_COMMA)
	bracket.shift_pressed = true
	bracket.unicode = KEY_LESS
	if Bindings.clashes(&"bag", _key(KEY_COMMA)) != [&"use_stairs"] or Bindings.swap(&"bag", _key(KEY_COMMA)) != "":
		return "the comma is not told to be the stairs'"
	if KeyNames.answers(bracket, &"use_stairs") or KeyNames.all(&"use_stairs") != PackedStringArray(["Tab", ">"]):
		return "with the bag on the comma the stairs are on %s" % [KeyNames.all(&"use_stairs")]
	Bindings.reset_all()
	Bindings.set_input(&"bag", _key(KEY_COMMA))
	for row in Bindings.rows():
		if row.clashes != ({&"bag": [&"use_stairs"], &"use_stairs": [&"bag"]}.get(row.action, []) as Array):
			return "%s is told to share with %s" % [row.action, row.clashes]
	Bindings.reset_all()
	if Bindings.set_input(&"use_stairs", _key(KEY_COMMA)) != "" or not KeyNames.answers(_key(KEY_COMMA), &"use_stairs") \
			or KeyNames.of(&"use_stairs") != ",":
		return "the comma alone does not use the stairs"
	_start_again()
	if not KeyNames.answers(_key(KEY_COMMA), &"use_stairs"):
		return "nor does it at the next start"
	Bindings.reset_all()
	return "" if KeyNames.answers(bracket, &"use_stairs") else "the bracket did not come back"


## What each action is on, to the letter.
func _state() -> Dictionary:
	var told := {}
	for action: StringName in Actions.TABLE:
		told[action] = InputMap.action_get_events(action).map(func(event: InputEvent) -> String: return event.as_text())
	return told


## Without a swap the key goes on both, and each is told of the other. A hint on the screen follows.
func _a_taken_key() -> String:
	var hint := Label.new()
	KeyNames.follow(hint, func() -> void: hint.text = KeyNames.of(&"take"))
	root.add_child(hint)
	if Bindings.clashes(&"take", _key(KEY_X)) != [&"take_next"] or Bindings.set_input(&"take", _key(KEY_X)) != "":
		return "X on take meets %s" % [Bindings.clashes(&"take", _key(KEY_X))]
	var told := {}
	for row in Bindings.rows():
		if not row.clashes.is_empty():
			told[row.action] = row.clashes
	if told != {&"take": [&"take_next"], &"take_next": [&"take"]} or hint.text != "X":
		return "told %s, the hint says %s" % [told, hint.text]
	Bindings.reset(&"take")
	var said := hint.text
	hint.free()
	if said != "G":
		return "the hint still says " + said
	# Shared first and swapped after: the key goes to one of them all the same.
	Bindings.set_input(&"take", _key(KEY_X))
	if Bindings.swap(&"take", _key(KEY_X)) != "" or KeyNames.of(&"take") != "X" or KeyNames.of(&"take_next") != "G":
		return "swapped where both were on X: take on %s, the next on %s" % [KeyNames.of(&"take"), KeyNames.of(&"take_next")]
	Bindings.reset_all()
	return ""


## As the next start of the game finds things.
func _start_again() -> void:
	InputMap.load_from_project_settings()
	Bindings._first = {}
	Bindings.start()


func _the_next_start() -> String:
	Bindings.swap(&"take", _key(KEY_TAB))
	Bindings.set_input(&"explore_zoom_in", _key(KEY_Z))
	Bindings.set_input(&"explore_pan", _key(-MOUSE_BUTTON_XBUTTON1))
	if not Bindings.saved:
		return "the keys were not written"
	var chosen := _state()
	_start_again()
	if _state() != chosen:
		return "the next start found other keys"
	if KeyNames.of(&"take") != "Tab" or KeyNames.of(&"bag") != "G" or KeyNames.all(&"explore_zoom_in") != PackedStringArray(["Z", "ホイール上"]):
		return "take %s, bag %s, nearer %s" % [KeyNames.of(&"take"), KeyNames.of(&"bag"), KeyNames.all(&"explore_zoom_in")]
	Bindings.reset_all()
	_start_again()
	return "" if Bindings.rows().all(func(row: Dictionary) -> bool: return not row.changed) else "what was put back came back changed"


## What the title and the journey show from the first is what the keys are now, though parts of both
## are made before the keys are taken up.
func _the_screens_of_the_next_start() -> String:
	var config := ConfigFile.new()
	for action: StringName in [&"bag", &"hotbar_3", &"ui_accept", &"map_copy_remove", &"journey_save"]:
		config.set_value("keys", action, [SPARE[config.get_section_keys("keys").size() if config.has_section("keys") else 0]])
	config.save(Bindings.path)
	for scene: String in ["title", "journey"]:
		InputMap.load_from_project_settings()
		Bindings._first = {}
		var drive: Driver = null
		if scene == "title":
			await _open()
		else:
			await _leave()
			drive = Driver.new(self, WorldPort.begin(WorldPort.SEED).world)
		var shown := _texts()
		KeyNames.renew()
		var now := _texts()
		if drive != null:
			await drive.dispose()
		if shown != now or shown.size() < 5:
			return "the %s starts with %s\ninstead of %s" % [scene, shown, now]
	Bindings.reset_all()
	return ""


func _texts() -> PackedStringArray:
	var told := PackedStringArray()
	for node in get_nodes_in_group(KeyNames.GROUP):
		told.append(node.tooltip_text if node is Button else node.text)
	return told


## A line that says nothing usable costs that line alone, and what is changed next keeps the others.
func _a_spoilt_file() -> String:
	for wrong: String in ["[]", "G", "[G]", "[66", "66]", "\"G\"", "71", "[1.5]", "[66,,71]", "{\"a\": 1}", "", "[0]", "[999999]", "[-99]",
			"[1-2 3]", "[--5]", "[12 34]", "[6-5]", "[+65]", "[65,]", "[,65]", "[0065]", "[99999999999999999999999]",
			"[%d]" % KEY_UNKNOWN, "[%d, %d]" % [KEY_B, KEY_UNKNOWN],
			"[%d]" % (KEY_B | KEY_MASK_CTRL), "[%d]" % KEY_ESCAPE, "[%d, %d]" % [KEY_B, KEY_CTRL], "[%d]" % KEY_SHIFT, "[%d]" % -MOUSE_BUTTON_LEFT]:
		_spoil("[keys]\n\nhotbar_3=[%d]\ntake=%s\nui_cancel=[%d]\nlong_gone=[%d]\nbag=[%d]\n" % [KEY_F1, wrong, KEY_B, KEY_B, KEY_I])
		_start_again()
		if KeyNames.of(&"take") != "G" or KeyNames.of(&"ui_cancel") != "Esc" or KeyNames.of(&"bag") != "I" or KeyNames.of(&"hotbar_3") != "F1":
			return "%s left take on %s, close on %s, bag on %s, the third slot on %s" % [wrong, KeyNames.of(&"take"),
					KeyNames.of(&"ui_cancel"), KeyNames.of(&"bag"), KeyNames.of(&"hotbar_3")]
		Bindings.set_input(&"wake", _key(KEY_Y))
		_start_again()
		if KeyNames.of(&"bag") != "I" or KeyNames.of(&"wake") != "Y":
			return "after %s a change kept bag on %s, waking on %s" % [wrong, KeyNames.of(&"bag"), KeyNames.of(&"wake")]
	_spoil("explore_zoom_in=[%d]" % KEY_Z)
	_start_again()
	if KeyNames.all(&"explore_zoom_in") != PackedStringArray(["Z", "ホイール上"]):
		return "a key alone left nearer on %s" % [KeyNames.all(&"explore_zoom_in")]
	return _a_cut_file()


## A file that ends anywhere gives every line it has whole.
func _a_cut_file() -> String:
	var chosen := {&"bag": KEY_I, &"take": KEY_B, &"hotbar_3": KEY_F1, &"wake": KEY_Y}
	Bindings.reset_all()
	for action: StringName in chosen:
		Bindings.set_input(action, _key(chosen[action]))
	var whole := FileAccess.get_file_as_string(Bindings.path)
	for size in whole.length():
		var cut := whole.left(size)
		_spoil(cut)
		_start_again()
		for action: StringName in chosen:
			var kept := cut.contains("%s=[%d]" % [action, chosen[action]])
			if (KeyNames.of(action) == KeyNames.name_of(_key(chosen[action]))) != kept:
				return "cut after %d of %d, %s is on %s" % [size, whole.length(), action, KeyNames.of(action)]
	Bindings.reset_all()
	return ""


func _spoil(text: String) -> void:
	var file := FileAccess.open(Bindings.path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## KEY_UNKNOWN cannot be assigned by either keycode field, and player-facing key names follow
## the keypad, Backspace and hotbar wording rules across every action.
func _unknown_and_names() -> String:
	Bindings.reset_all()
	var before := _state()
	var phys_unknown := InputEventKey.new()
	phys_unknown.physical_keycode = KEY_UNKNOWN
	var key_unknown := InputEventKey.new()
	key_unknown.keycode = KEY_UNKNOWN
	for action: StringName in Actions.TABLE:
		var expected := "fixed" if action in Actions.FIXED else "kind"
		for bad: InputEventKey in [phys_unknown, key_unknown]:
			if Bindings.refusal(action, bad) != expected or Bindings.set_input(action, bad) != expected or Bindings.swap(action, bad) != expected:
				return "KEY_UNKNOWN was not refused as %s on %s" % [expected, action]
	if _state() != before:
		return "KEY_UNKNOWN changed bindings"
	var keypad := {
		KEY_KP_0: ["Num0", "テンキーの 0"], KEY_KP_1: ["Num1", "テンキーの 1"], KEY_KP_2: ["Num2", "テンキーの 2"],
		KEY_KP_3: ["Num3", "テンキーの 3"], KEY_KP_4: ["Num4", "テンキーの 4"], KEY_KP_5: ["Num5", "テンキーの 5"],
		KEY_KP_6: ["Num6", "テンキーの 6"], KEY_KP_7: ["Num7", "テンキーの 7"], KEY_KP_8: ["Num8", "テンキーの 8"],
		KEY_KP_9: ["Num9", "テンキーの 9"], KEY_KP_ENTER: ["Num↵", "テンキーの Enter"],
		KEY_KP_ADD: ["Num+", "テンキーの +"], KEY_KP_SUBTRACT: ["Num-", "テンキーの -"],
		KEY_KP_MULTIPLY: ["Num*", "テンキーの *"], KEY_KP_DIVIDE: ["Num/", "テンキーの /"],
		KEY_KP_PERIOD: ["Num.", "テンキーの ."],
	}
	for code: Key in keypad:
		var tight := KeyNames.name_of(_key(code), false)
		var full := KeyNames.name_of(_key(code), true)
		if tight != keypad[code][0] or full != keypad[code][1] or tight.begins_with("Kp ") or full.begins_with("Kp "):
			return "keypad %d named tight='%s' full='%s' instead of %s" % [code, tight, full, keypad[code]]
	# Linux/X11 NumLock-off sends nav keycode alongside keypad physical_keycode; keypad identity must win.
	var x11_numlock_off := {
		KEY_KP_0: KEY_INSERT, KEY_KP_1: KEY_END, KEY_KP_2: KEY_DOWN, KEY_KP_3: KEY_PAGEDOWN,
		KEY_KP_4: KEY_LEFT, KEY_KP_5: KEY_CLEAR, KEY_KP_6: KEY_RIGHT, KEY_KP_7: KEY_HOME,
		KEY_KP_8: KEY_UP, KEY_KP_9: KEY_PAGEUP, KEY_KP_PERIOD: KEY_DELETE,
	}
	for phys: Key in x11_numlock_off:
		var ev := InputEventKey.new()
		ev.physical_keycode = phys
		ev.keycode = x11_numlock_off[phys]
		if KeyNames.name_of(ev, false) != keypad[phys][0] or KeyNames.name_of(ev, true) != keypad[phys][1]:
			return "X11 keypad %d/%d named '%s'/'%s' instead of %s" % [phys, x11_numlock_off[phys], KeyNames.name_of(ev, false), KeyNames.name_of(ev, true), keypad[phys]]
	if KeyNames.name_of(_key(KEY_BACKSPACE), false) != "BkSp" or KeyNames.name_of(_key(KEY_BACKSPACE), true) != "Backspace":
		return "Backspace naming wrong: tight=%s full=%s" % [KeyNames.name_of(_key(KEY_BACKSPACE), false), KeyNames.name_of(_key(KEY_BACKSPACE), true)]
	if KeyNames.name_of(_key(-MOUSE_BUTTON_WHEEL_LEFT)) != "ホイール左" or KeyNames.name_of(_key(-MOUSE_BUTTON_WHEEL_RIGHT)) != "ホイール右":
		return "horizontal wheel naming wrong"
	for i in Actions.HOTBAR.size():
		var want := "ホットバー %d" % (i + 1)
		if Actions.called(Actions.HOTBAR[i]) != want:
			return "%s called %s instead of %s" % [Actions.HOTBAR[i], Actions.called(Actions.HOTBAR[i]), want]
	var rows := Bindings.rows()
	if rows.size() != Actions.TABLE.size():
		return "rows count %d != Actions.TABLE %d" % [rows.size(), Actions.TABLE.size()]
	for row: Dictionary in rows:
		for label: String in row.keys:
			if label.begins_with("Kp ") or label == "BkSp":
				return "%s row showed non-player name %s" % [row.action, label]
	return ""


## File loading never leaves a silent clash, keeps unknown future lines across saves, moves an
## unreadable file aside instead of overwriting it, and re-entering default key/wheel clears changed.
func _file_safety_and_order() -> String:
	_clear_backups()
	Bindings.reset_all()
	# 1. file-makes-clash: broken partner line (bag) must not leave take clashing with default bag.
	_spoil("[keys]\n\ntake=[%d]\nbag=[1-2 3]\n" % KEY_TAB)
	_start_again()
	for row: Dictionary in Bindings.rows():
		if not row.clashes.is_empty():
			return "broken partner line left clash on %s: %s" % [row.action, row.clashes]
	if KeyNames.of(&"bag") != "Tab" or KeyNames.of(&"take") != "G":
		return "broken partner fallback wrong: take=%s bag=%s" % [KeyNames.of(&"take"), KeyNames.of(&"bag")]
	if Bindings.startup_notice == "":
		return "file clash fallback left startup_notice empty"

	# 2. Two valid clashing lines in file: later line falls back to default, zero clashes remain.
	_spoil("[keys]\n\ntake=[%d]\nbag=[%d]\n" % [KEY_I, KEY_I])
	_start_again()
	for row: Dictionary in Bindings.rows():
		if not row.clashes.is_empty():
			return "duplicate key in file left clash on %s: %s" % [row.action, row.clashes]
	if KeyNames.of(&"take") != "I" or KeyNames.of(&"bag") != "Tab":
		return "duplicate file line resolution wrong: take=%s bag=%s" % [KeyNames.of(&"take"), KeyNames.of(&"bag")]

	# 3. Migration clash: saved take=[K] clashes with newly added default stats=[K].
	_spoil("[keys]\n\ntake=[%d]\n" % KEY_K)
	_start_again()
	for row: Dictionary in Bindings.rows():
		if not row.clashes.is_empty():
			return "migration clash with stats left clash on %s: %s" % [row.action, row.clashes]
	if KeyNames.of(&"stats") != "K" or KeyNames.of(&"take") != "G":
		return "migration clash wrong: stats=%s take=%s" % [KeyNames.of(&"stats"), KeyNames.of(&"take")]

	# 4. Unknown future action lines survive subsequent saves.
	_spoil("[keys]\n\nfuture_action=[66]\nbag=[%d]\n" % KEY_I)
	_start_again()
	Bindings.set_input(&"take", _key(KEY_B))
	var written := FileAccess.get_file_as_string(Bindings.path)
	if not written.contains("future_action=[66]"):
		return "unknown line future_action=[66] was lost on save:\n" + written

	# 5. Unreadable keys.cfg is kept beside the new file instead of overwritten.
	_spoil("[keys]\n\nbag=[%d]\n" % KEY_I)
	var orig_bytes := FileAccess.get_file_as_bytes(Bindings.path)
	OS.execute("chmod", ["000", Bindings.path])
	_start_again()
	var notice_unreadable: String = Bindings.startup_notice
	Bindings.set_input(&"take", _key(KEY_B))
	var backup := Bindings.path + ".unreadable"
	var backup_exists := FileAccess.file_exists(backup)
	if backup_exists:
		OS.execute("chmod", ["644", backup])
	if FileAccess.file_exists(Bindings.path):
		OS.execute("chmod", ["644", Bindings.path])
	if notice_unreadable == "" or not backup_exists or FileAccess.get_file_as_bytes(backup) != orig_bytes:
		return "unreadable file was not kept aside: notice='%s' backup_exists=%s" % [notice_unreadable, backup_exists]
	DirAccess.remove_absolute(backup)

	# 6. wheel-row-stays-changed: zoom_in -> Z -> '=' clears changed and drops it from file.
	Bindings.reset_all()
	Bindings.set_input(&"explore_zoom_in", _key(KEY_Z))
	Bindings.set_input(&"explore_zoom_in", _key(KEY_EQUAL))
	var zoom_row: Dictionary = Bindings.rows().filter(func(r: Dictionary) -> bool: return r.action == &"explore_zoom_in")[0]
	if zoom_row.changed or FileAccess.get_file_as_string(Bindings.path).contains("explore_zoom_in"):
		return "explore_zoom_in stayed changed after rebinding back to default '='"

	# 7. Bindings.swap_reset(action) resolves clashes through the same rule as swap.
	Bindings.reset_all()
	Bindings.swap(&"ui_up", _key(KEY_B))
	Bindings.swap(&"ui_accept", _key(KEY_UP))
	if Bindings.reset_clashes(&"ui_up") != [&"ui_accept"]:
		return "reset_clashes(&\"ui_up\") did not report ui_accept: %s" % [Bindings.reset_clashes(&"ui_up")]
	if Bindings.swap_reset(&"ui_up") != "":
		return "swap_reset(&\"ui_up\") failed to swap ui_accept out of Up"
	for row: Dictionary in Bindings.rows():
		if not row.clashes.is_empty():
			return "Bindings.swap_reset created clash on %s: %s" % [row.action, row.clashes]

	# 8. dropped-line-untold: broken line alone, refused focus key, and malformed junk line all notify.
	_spoil("bag=[1-2 3]\n")
	_start_again()
	if not Bindings.startup_notice.contains(Actions.called(&"bag")) or KeyNames.of(&"bag") != "Tab":
		return "dropped bag line did not notify: '%s'" % Bindings.startup_notice
	_spoil("[keys]\n\nui_accept=[%d]\nui_up=[%d]\n" % [KEY_TAB, KEY_ENTER])
	_start_again()
	if KeyNames.of(&"ui_accept") == "Tab" or KeyNames.of(&"ui_up") != "↑" or not Bindings.startup_notice.contains(Actions.called(&"ui_accept")):
		return "ui_accept=[Tab] + ui_up=[Enter] fallback wrong: accept=%s up=%s notice='%s'" % [KeyNames.of(&"ui_accept"), KeyNames.of(&"ui_up"), Bindings.startup_notice]
	_spoil("[keys]\n\nbag=[%d]\nnot a valid line\n" % KEY_I)
	_start_again()
	if KeyNames.of(&"bag") != "I" or Bindings.startup_notice == "":
		return "malformed junk line beside valid bag did not notify: bag=%s notice='%s'" % [KeyNames.of(&"bag"), Bindings.startup_notice]

	# 9. garbled-file-overwritten: UTF-16 BOM, non-UTF-8 bytes and non-config ASCII are kept aside before first write.
	var utf16 := PackedByteArray([0xFF, 0xFE, 0x5B, 0x00, 0x6B, 0x00, 0x65, 0x00, 0x79, 0x00, 0x73, 0x00, 0x5D, 0x00])
	var bin5 := PackedByteArray([0x80, 0xFE, 0xFF, 0x01, 0xC0])
	var junk5 := "xyz!?".to_utf8_buffer()
	for sample: PackedByteArray in [utf16, bin5, junk5]:
		var gf := FileAccess.open(Bindings.path, FileAccess.WRITE)
		gf.store_buffer(sample)
		gf.close()
		_start_again()
		var g_notice := Bindings.startup_notice
		Bindings.swap(&"take", _key(KEY_B))
		var g_backup := Bindings.path + ".unreadable"
		var kept_ok := FileAccess.file_exists(g_backup) and FileAccess.get_file_as_bytes(g_backup) == sample
		if FileAccess.file_exists(g_backup):
			DirAccess.remove_absolute(g_backup)
		if g_notice == "" or not kept_ok:
			return "garbled file (%d bytes) not backed up: notice='%s' kept_ok=%s" % [sample.size(), g_notice, kept_ok]

	Bindings.reset_all()
	return ""


func _clear_backups() -> void:
	for file_name: String in DirAccess.get_files_at(_dir.get_current_dir()):
		if ".unreadable" in file_name:
			DirAccess.remove_absolute(_dir.get_current_dir().path_join(file_name))


## For every write cutoff length (0..whole length) on WholeFile and its 3 callers (Bindings,
## Graphics, JourneySlots), either the old or new file stays complete and saved/return says which.
func _whole_file_cutoff() -> String:
	_clear_backups()
	var dir := _dir.get_current_dir()
	var old_gpath := Graphics.path
	Graphics.path = dir.path_join("graphics.cfg")
	var cut_at := func(limit: int) -> Callable:
		return func(tmp: String, bytes: PackedByteArray) -> bool:
			var f := FileAccess.open(tmp, FileAccess.WRITE)
			if f == null:
				return false
			f.store_buffer(bytes.slice(0, limit))
			f.close()
			return true
	var err := _check_cutoff_callers(dir, cut_at)
	WholeFile.writer = WholeFile._write_closed
	Graphics.path = old_gpath
	Bindings.reset_all()
	return err


func _check_cutoff_callers(dir: String, cut_at: Callable) -> String:
	var target := dir.path_join("whole.cfg")
	var bak := dir.path_join("whole.bak")
	var g := Graphics.new()
	g._window = root
	var rec := dir.path_join("journey.goccha")
	var drop_bak := func() -> void:
		if FileAccess.file_exists(bak):
			DirAccess.remove_absolute(bak)
	var callers: Array[Array] = [
		["WholeFile(empty)", target, "", func() -> void: _write_bytes(target, "old=1\n".to_utf8_buffer()), Callable(), func() -> Variant: return WholeFile.replace(target, "")],
		["WholeFile(utf8+bak)", target, bak, func() -> void: _write_bytes(target, "old=1\n".to_utf8_buffer()), drop_bak, func() -> Variant: return WholeFile.replace(target, "日本語=設定\n", bak)],
		["Bindings", Bindings.path, "", func() -> void: Bindings.reset_all(); Bindings.swap(&"bag", _key(KEY_I)), _start_again, func() -> Variant: Bindings.swap(&"take", _key(KEY_B)); return Bindings.saved],
		["Graphics", Graphics.path, "", func() -> void: g.choose("distance", 0), Callable(), func() -> Variant: g.choose("distance", 1); return g.saved],
		["JourneySlots", rec + ".card", "", func() -> void: JourneySlots.write_card(rec, "r1", "usual", "", "above", null), Callable(), func() -> Variant: JourneySlots.write_card(rec, "r2", "on_map", "湖", "below", null); return null],
	]
	for spec: Array in callers:
		WholeFile.writer = WholeFile._write_closed
		(spec[3] as Callable).call()
		var old_data := FileAccess.get_file_as_bytes(spec[1])
		if (spec[4] as Callable).is_valid():
			(spec[4] as Callable).call()
		(spec[5] as Callable).call()
		var new_data := FileAccess.get_file_as_bytes(spec[1])
		for cut in range(0, new_data.size() + 1):
			_write_bytes(spec[1], old_data)
			if (spec[4] as Callable).is_valid():
				(spec[4] as Callable).call()
			WholeFile.writer = cut_at.call(cut)
			var saved_state: Variant = (spec[5] as Callable).call()
			var expect := cut == new_data.size()
			if (saved_state != null and saved_state != expect) or FileAccess.file_exists(spec[1] + ".new") \
					or FileAccess.get_file_as_bytes(spec[1]) != (new_data if expect else old_data):
				return "%s cut %d/%d: saved=%s" % [spec[0], cut, new_data.size(), saved_state]
			if spec[2] != "" and (FileAccess.file_exists(spec[2]) != expect or (expect and FileAccess.get_file_as_bytes(spec[2]) != old_data)):
				return "%s backup wrong at cut %d/%d" % [spec[0], cut, new_data.size()]
	return ""


## Odd bytes (NUL, control, invalid UTF-8, UTF-16 BOM, Shift_JIS) at any byte position of a valid
## keys.cfg still apply every untouched row, notify once, and keep the original aside once.
func _odd_bytes_anywhere() -> String:
	_clear_backups()
	var valid := "# テスト\n[keys]\n\n".to_utf8_buffer()
	var spans: Array[Array] = []
	for item: Array in [[&"bag", KEY_I], [&"take", KEY_B], [&"hotbar_3", KEY_F1], [&"wake", KEY_Y]]:
		var start_pos := valid.size()
		var row_bytes := ("%s=[%d]\n" % [item[0], item[1]]).to_utf8_buffer()
		spans.append([item[0], item[1], start_pos, start_pos + row_bytes.size() - 1])
		valid.append_array(row_bytes)
	_write_bytes(Bindings.path, valid)
	_start_again()
	if Bindings.startup_notice != "":
		return "valid UTF-8 comment triggered notice: " + Bindings.startup_notice
	Bindings.swap(&"use_stairs", _key(KEY_Z))
	if FileAccess.file_exists(Bindings.path + ".unreadable"):
		return "valid UTF-8 file was unexpectedly backed up"
	var odds: Array[PackedByteArray] = [
		PackedByteArray([0x00]), PackedByteArray([0x01]), PackedByteArray([0x80]),
		PackedByteArray([0xFF, 0xFE]), PackedByteArray([0x83, 0x65, 0x83, 0x58, 0x83, 0x67]),
	]
	for pos in range(0, valid.size() + 1):
		for odd: PackedByteArray in odds:
			var corrupt := valid.slice(0, pos)
			corrupt.append_array(odd)
			corrupt.append_array(valid.slice(pos))
			_write_bytes(Bindings.path, corrupt)
			_start_again()
			for span: Array in spans:
				if (pos < span[2] or pos > span[3]) and KeyNames.of(span[0]) != KeyNames.name_of(_key(span[1])):
					return "odd %s at %d dropped untouched %s (got %s)" % [odd, pos, span[0], KeyNames.of(span[0])]
			if Bindings.startup_notice == "":
				return "odd %s at %d left startup_notice empty" % [odd, pos]
			for row: Dictionary in Bindings.rows():
				if not row.clashes.is_empty():
					return "odd %s at %d left clash on %s" % [odd, pos, row.action]
			Bindings.swap(&"use_stairs", _key(KEY_Z))
			var bak := Bindings.path + ".unreadable"
			if not FileAccess.file_exists(bak) or FileAccess.get_file_as_bytes(bak) != corrupt:
				return "odd %s at %d did not keep original aside" % [odd, pos]
			Bindings.swap(&"use_stairs", _key(KEY_H))
			if FileAccess.file_exists(bak + ".1"):
				return "odd %s at %d backed up twice" % [odd, pos]
			DirAccess.remove_absolute(bak)
	Bindings.reset_all()
	return ""


static func _write_bytes(target: String, data: PackedByteArray) -> void:
	var f := FileAccess.open(target, FileAccess.WRITE)
	f.store_buffer(data)
	f.close()
