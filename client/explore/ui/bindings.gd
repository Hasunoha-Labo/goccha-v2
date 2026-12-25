extends RefCounted
## Puts actions on other keys and mouse buttons, and keeps that for the next start. The keys are
## how this machine is played, not part of a journey.
##
## An input is a number here: a key by its place on the keyboard, a mouse button below zero. Shift
## held with a key is no other key, because an action answers to its key with Shift too.

const Actions := preload("res://explore/ui/actions.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const WholeFile := preload("res://explore/whole_file.gd")
const SECTION := "keys"
const WHEEL := [-MOUSE_BUTTON_WHEEL_UP, -MOUSE_BUTTON_WHEEL_DOWN, -MOUSE_BUTTON_WHEEL_LEFT, -MOUSE_BUTTON_WHEEL_RIGHT]
const MODIFIERS := [KEY_SHIFT, KEY_ALT]
## Held, the system has its own use for every other key.
const SYSTEM := [KEY_CTRL, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_SCROLLLOCK]
## What Shift types with these keys. An action on the character is on the key as well, with Shift.
const TYPED := {KEY_COMMA: KEY_LESS, KEY_PERIOD: KEY_GREATER}

static var path := "user://keys.cfg"
static var saved := true
static var startup_notice := ""
## What each action was on when the game started, by its name.
static var _first := {}
## Lines for actions unknown to this version, kept across saves.
static var _extra := {}
static var _set_aside := false


## Takes up every readable row from keys.cfg. If anything cannot be read or is dropped, sets the
## original aside once before the first overwrite and tells the player once.
static func start() -> void:
	if _first:
		return
	saved = true
	startup_notice = ""
	_extra.clear()
	_set_aside = false
	for action: StringName in Actions.TABLE:
		_first[action] = InputMap.action_get_events(action)
	if not FileAccess.file_exists(path):
		KeyNames.renew()
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_set_aside = true
		startup_notice = "キー設定ファイルを読み込めませんでした（元のファイルは残しています）"
		KeyNames.renew()
		return
	var raw := file.get_buffer(file.get_length())
	file.close()
	# Line by line from raw bytes: ConfigFile drops the whole file on one bad line, and
	# get_string_from_utf8() truncates at a NUL byte.
	var line := RegEx.create_from_string("^\\s*(\\w+)\\s*=\\s*\\[\\s*(-?\\d{1,12}(?:\\s*,\\s*-?\\d{1,12})*)\\s*\\]\\s*$")
	var any_entry := RegEx.create_from_string("^\\s*(\\w+)\\s*=")
	var loaded: Array[StringName] = []
	var dropped_actions: Array[StringName] = []
	var dropped_other := false
	var at := 3 if raw.size() >= 3 and raw[0] == 0xEF and raw[1] == 0xBB and raw[2] == 0xBF else 0
	while at < raw.size():
		var stop := raw.find(0x0A, at)
		var end := raw.size() if stop < 0 else stop
		var chunk := raw.slice(at, end - 1 if end > at and raw[end - 1] == 0x0D else end)
		at = raw.size() if stop < 0 else stop + 1
		if not _valid_line(chunk):
			dropped_other = true
			continue
		var text := chunk.get_string_from_utf8()
		var stripped := text.strip_edges()
		if stripped == "" or stripped.begins_with("#") or stripped.begins_with(";") or stripped == "[%s]" % SECTION:
			continue
		var found := line.search(text)
		if found == null:
			var other_entry := any_entry.search(text)
			if other_entry != null:
				var bad_name := other_entry.get_string(1)
				var bad_action := StringName(bad_name)
				if Actions.TABLE.has(bad_action):
					if bad_action not in dropped_actions:
						dropped_actions.append(bad_action)
				else:
					_extra[bad_name] = stripped
			else:
				dropped_other = true
			continue
		var key_name := found.get_string(1)
		var action := StringName(key_name)
		if not Actions.TABLE.has(action):
			_extra[key_name] = stripped
			continue
		var parts := Array(found.get_string(2).split(",")).map(func(input: String) -> String: return input.strip_edges())
		if not parts.all(func(token: String) -> bool: return str(token.to_int()) == token):
			if action not in dropped_actions:
				dropped_actions.append(action)
			continue
		var chosen := parts.map(func(token: String) -> int: return token.to_int())
		if chosen.all(func(input: int) -> bool: return _refusal(action, input) == ""):
			# A key alone leaves the wheel where it was, and the reverse.
			_put(action, chosen + _coded(_first[action]).filter(func(had: int) -> bool:
				return chosen.all(func(input: int) -> bool: return signi(input) != signi(had))))
			loaded.erase(action)
			loaded.append(action)
		elif action not in dropped_actions:
			dropped_actions.append(action)
	var resolving := true
	while resolving:
		resolving = false
		for i in range(loaded.size() - 1, -1, -1):
			var action := loaded[i]
			if not _clashes_of(action, _inputs(action)).is_empty():
				_apply(action, _first[action])
				loaded.remove_at(i)
				if action not in dropped_actions:
					dropped_actions.append(action)
				resolving = true
				break
	if not dropped_actions.is_empty() or dropped_other:
		_set_aside = true
		startup_notice = _dropped_notice(dropped_actions, dropped_other)
	KeyNames.renew()


## Every action in the order of the settings: action, label, group, keys (their names), fixed,
## changed, and clashes, the actions it shares a key and a place with.
static func rows() -> Array[Dictionary]:
	var told: Array[Dictionary] = []
	for action: StringName in Actions.TABLE:
		var clashing: Array[StringName] = []
		for input in _inputs(action):
			clashing.append_array(_clashes(action, input).filter(func(other: StringName) -> bool: return other not in clashing))
		told.append({
			"action": action, "label": Actions.called(action), "group": Actions.group(action), "keys": KeyNames.all(action, true),
			"fixed": action in Actions.FIXED, "changed": _changed(action), "clashes": clashing,
		})
	return told


## Puts `action` on the key or button pressed, instead of the keys or of the buttons it was on.
## "" or why not: "fixed", "escape", "system" (the system's own), "held" (Shift and Alt go only on
## what lasts while held), "kind" (a button for a key, or the reverse).
static func set_input(action: StringName, event: InputEvent) -> String:
	var refused := _refused(action, event)
	if refused == "":
		var input := _code(event)
		_put(action, [input] + _inputs(action).filter(func(had: int) -> bool: return signi(had) != signi(input)))
		_keep()
	return refused


## Why `event` cannot be put on `action`, or "" if it may.
static func refusal(action: StringName, event: InputEvent) -> String:
	return _refused(action, event)


## The actions that `event` already does where `action` works.
static func clashes(action: StringName, event: InputEvent) -> Array[StringName]:
	return _clashes(action, _code(event))


## Default key and button names of `action`, as shown in the settings list.
static func default_keys(action: StringName) -> PackedStringArray:
	var keys := PackedStringArray()
	var buttons := PackedStringArray()
	for event: InputEvent in _first[action]:
		var into := keys if event is InputEventKey else buttons
		var called := KeyNames.name_of(event, true)
		if called != "" and called not in into:
			into.append(called)
	return keys + buttons


## The actions that restoring `action` to its default inputs would clash with.
static func reset_clashes(action: StringName) -> Array[StringName]:
	return _clashes_of(action, _coded(_first[action]))


## As set_input, and what the key did goes to the key `action` was on, or where it started if that is
## this key already. Also "clash": every such key would then do two things for one of them.
static func swap(action: StringName, event: InputEvent) -> String:
	var refused := _refused(action, event)
	if refused != "":
		return refused
	return _bind(action, [_code(event)], false)


## Restores `action` to its default inputs through the same clash-free rule as `swap`.
static func swap_reset(action: StringName) -> String:
	if not _changed(action):
		return ""
	return _bind(action, _coded(_first[action]), true)


## Low-level non-swapping reset (pair to `set_input`); UI callers use `swap_reset`.
static func reset(action: StringName) -> void:
	_apply(action, _first[action])
	_keep()


static func reset_all() -> void:
	for action: StringName in Actions.TABLE:
		_apply(action, _first[action])
	_keep()


## One clash-free rule for binding `action` to `targets`, moving clashing actions cleanly or rolling back.
static func _bind(action: StringName, targets: Array, full_replace: bool) -> String:
	for input: int in targets:
		var refused := _refusal(action, input)
		if refused != "":
			return refused
	var others := _clashes_of(action, targets)
	var before := {action: _inputs(action)}
	for other: StringName in others:
		before[other] = _inputs(other)
	var next_own: Array = targets.duplicate()
	if not full_replace:
		next_own.append_array(before[action].filter(func(had: int) -> bool:
			return targets.all(func(t: int) -> bool: return signi(t) != signi(had))))
	_put(action, next_own)
	for other: StringName in others:
		var kept: Array = before[other].filter(func(had: int) -> bool: return not targets.any(_alike.bind(had)))
		var lost_signs: Array[int] = []
		for had: int in before[other]:
			if targets.any(_alike.bind(had)) and signi(had) not in lost_signs:
				lost_signs.append(signi(had))
		var added: Array = []
		for s: int in lost_signs:
			var fits := func(had: int) -> bool: return signi(had) == s and not targets.any(_alike.bind(had)) and not kept.any(_alike.bind(had))
			var left: Array = before[action].filter(fits)
			var fallback: Array = (_coded(_first[action]) + _coded(_first[other])).filter(fits)
			var offered: Array = left + fallback.filter(func(x: int) -> bool: return x not in left)
			var at := offered.find_custom(func(given: int) -> bool: return _refusal(other, given) == "" and _clashes(other, given).is_empty())
			if at < 0:
				for each: StringName in before:
					_put(each, before[each])
				var why := _refusal(other, offered[0]) if offered else ""
				return why if why else "clash"
			added.append(offered[at])
		_put(other, added + kept)
	_keep()
	return ""


## What an event is by number, or 0.
static func _code(event: InputEvent) -> int:
	if event is InputEventMouseButton:
		return -event.button_index
	if event is InputEventKey:
		return event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return 0


static func _coded(events: Array[InputEvent]) -> Array:
	var codes := []
	for event in events:
		if _code(event) != 0 and _code(event) not in codes:
			codes.append(_code(event))
	return codes


static func _inputs(action: StringName) -> Array:
	return _coded(InputMap.action_get_events(action))


static func _refused(action: StringName, event: InputEvent) -> String:
	var code := _code(event)
	if event is InputEventWithModifiers and (event.ctrl_pressed or event.meta_pressed or event.alt_pressed and code != KEY_ALT):
		return "system"
	return _refusal(action, code)


static func _refusal(action: StringName, input: int) -> String:
	if action in Actions.FIXED:
		return "fixed"
	if input == KEY_ESCAPE:
		return "escape"
	if input in SYSTEM:
		return "system"
	if input in MODIFIERS and not Actions.held(action):
		return "held"
	if action == &"ui_accept" and _is_focus_step(input):
		return "focus"
	if not _exists(input):
		return "kind"
	var kind := Actions.KEYS if input > 0 else "wheel" if input in WHEEL else Actions.BUTTONS
	return "" if Actions.goes_on(action, kind) else "kind"


## Whether `input` is a key the engine uses without Ctrl/Alt/Meta to step GUI focus
## (such as ui_focus_next / ui_focus_prev). Assigning confirm to it makes buttons unreachable.
static func _is_focus_step(input: int) -> bool:
	if input <= 0:
		return false
	for name: StringName in InputMap.get_actions():
		if not String(name).begins_with("ui_focus_") or Actions.TABLE.has(name):
			continue
		for event: InputEvent in InputMap.action_get_events(name):
			if event is InputEventKey and not (event.ctrl_pressed or event.meta_pressed or event.alt_pressed) \
					and _alike(_code(event), input):
				return true
	return false


static func _valid_line(chunk: PackedByteArray) -> bool:
	var i := 0
	while i < chunk.size():
		var b := chunk[i]
		if b < 0x80:
			if (b < 0x20 and b != 0x09) or b == 0x7F:
				return false
			i += 1
			continue
		var need := 1 if b >= 0xC2 and b <= 0xDF else (2 if b >= 0xE0 and b <= 0xEF else (3 if b >= 0xF0 and b <= 0xF4 else 0))
		if need == 0 or i + need >= chunk.size():
			return false
		var b1 := chunk[i + 1]
		if (b == 0xE0 and b1 < 0xA0) or (b == 0xED and b1 >= 0xA0) or (b == 0xF0 and b1 < 0x90) or (b == 0xF4 and b1 >= 0x90):
			return false
		for k in range(1, need + 1):
			if (chunk[i + k] & 0xC0) != 0x80:
				return false
		i += need + 1
	return true


static func _dropped_notice(actions: Array[StringName], other: bool) -> String:
	if actions.is_empty():
		return "キー設定ファイルの一部を読み込めませんでした"
	var shown := actions.slice(0, mini(3, actions.size())).map(func(a: StringName) -> String: return "「%s」" % Actions.called(a))
	var tail := "ほか" if other or actions.size() > 3 else ""
	return "キー設定の%s%sを読み込めず初期設定に戻しました" % ["・".join(shown), tail]


## Whether there is such a key or button. A file may hold any number.
static func _exists(input: int) -> bool:
	if input <= 0:
		return -input in range(MOUSE_BUTTON_LEFT, MOUSE_BUTTON_XBUTTON2 + 1)
	return input != KEY_UNKNOWN and input & KEY_MODIFIER_MASK == 0 and OS.find_keycode_from_string(OS.get_keycode_string(input)) == input


## Whether one press may be both.
static func _alike(one: int, other: int) -> bool:
	return one == other or TYPED.get(one) == other or TYPED.get(other) == one


static func _clashes(action: StringName, input: int) -> Array[StringName]:
	var found: Array[StringName] = []
	for other: StringName in Actions.TABLE:
		if other != action and Actions.meet(action, other) and _inputs(other).any(_alike.bind(input)):
			found.append(other)
	return found


static func _same_inputs(one: Array, other: Array) -> bool:
	return one.all(func(input: int) -> bool: return input in other) and other.all(func(input: int) -> bool: return input in one)


static func _changed(action: StringName) -> bool:
	return not _same_inputs(_inputs(action), _coded(_first[action]))


static func _clashes_of(action: StringName, inputs: Array) -> Array[StringName]:
	var found: Array[StringName] = []
	for input: int in inputs:
		for other: StringName in _clashes(action, input):
			if other not in found:
				found.append(other)
	return found


static func _put(action: StringName, inputs: Array) -> void:
	var unique := []
	for input: int in inputs:
		if input not in unique:
			unique.append(input)
	if _same_inputs(unique, _coded(_first[action])):
		_apply(action, _first[action])
		return
	var events: Array[InputEvent] = []
	for input: int in unique:
		# One it started with comes back as it was. Shift belongs to it only while the character does.
		var had: Array = _first[action].filter(func(event: InputEvent) -> bool: return _code(event) == input)
		if had and (not had[0] is InputEventKey or not had[0].shift_pressed or TYPED.get(input) in inputs):
			events.append_array(had)
		elif input > 0:
			var key := InputEventKey.new()
			key.device = -1
			key.physical_keycode = input as Key
			events.append(key)
		else:
			var button := InputEventMouseButton.new()
			button.device = -1
			button.button_index = -input as MouseButton
			events.append(button)
	# A gamepad's part of it is not chosen here.
	events.append_array(_first[action].filter(func(event: InputEvent) -> bool: return _code(event) == 0))
	_apply(action, events)


static func _apply(action: StringName, events: Array[InputEvent]) -> void:
	# The key held now may no longer be the one whose release ends it.
	Input.action_release(action)
	InputMap.action_erase_events(action)
	for event in events:
		InputMap.action_add_event(action, event)


static func _keep() -> void:
	var config := ConfigFile.new()
	for action: StringName in Actions.TABLE:
		if _changed(action):
			config.set_value(SECTION, action, _inputs(action))
	var body := config.encode_to_text()
	if not _extra.is_empty():
		if not body.contains("[%s]" % SECTION):
			body = "[%s]\n\n" % SECTION + body
		elif not body.ends_with("\n"):
			body += "\n"
		for raw: String in _extra.values():
			body += raw + "\n"
	saved = WholeFile.replace(path, body, _backup_path(path) if _set_aside else "")
	if saved:
		_set_aside = false
		startup_notice = ""
	KeyNames.renew()


static func _backup_path(base: String) -> String:
	var candidate := base + ".unreadable"
	var n := 1
	while FileAccess.file_exists(candidate):
		candidate = "%s.unreadable.%d" % [base, n]
		n += 1
	return candidate
