extends RefCounted
## What a player calls the key an action is on now, for hints and buttons.

const SHORT := {"Escape": "Esc", "Up": "↑", "Down": "↓", "Left": "←", "Right": "→",
	"PageUp": "PgUp", "PageDown": "PgDn"}
const TIGHT := {
	"Backspace": "BkSp",
	"On-screen keyboard": "OSK", "MediaPrevious": "MPrev", "MediaNext": "MNext",
	"MediaPlay": "MPlay", "MediaStop": "MStop", "MediaRecord": "MRec",
	"VolumeDown": "Vol-", "VolumeUp": "Vol+", "VolumeMute": "Mute",
	"LaunchMedia": "LMed", "LaunchMail": "Mail", "HomePage": "Web",
	"Favorites": "Fav", "OpenURL": "URL", "Backtab": "BTab",
	"StandBy": "StBy", "Forward": "Fwd", "Refresh": "Refr",
	"JIS Kana": "かな", "JIS Eisu": "英数",
}
const KEYPAD := {"Add": "+", "Subtract": "-", "Multiply": "*", "Divide": "/", "Period": "."}
const KEYPAD_TIGHT := {"Enter": "↵"}
const BUTTONS := {MOUSE_BUTTON_LEFT: "左ボタン", MOUSE_BUTTON_RIGHT: "右ボタン", MOUSE_BUTTON_MIDDLE: "中ボタン",
	MOUSE_BUTTON_WHEEL_UP: "ホイール上", MOUSE_BUTTON_WHEEL_DOWN: "ホイール下",
	MOUSE_BUTTON_WHEEL_LEFT: "ホイール左", MOUSE_BUTTON_WHEEL_RIGHT: "ホイール右"}
## What Shift makes of these keys where the languages below are typed.
const BRACKETS := {KEY_COMMA: "<", KEY_PERIOD: ">"}
const BRACKETS_IN := ["", "en", "ja"]
const GROUP := &"key_names"


## The first key of `action`, or the one at `at` if it has so many, by what is printed on this
## keyboard. "" when it has none.
static func of(action: StringName, at := 0) -> String:
	var names := all(action)
	return names[mini(at, names.size() - 1)] if names else ""


## Whether `event` presses `action`, also by the character typed where that is a key of it: a
## keyboard may have it in another place, or under Shift.
static func answers(event: InputEventKey, action: StringName) -> bool:
	if event.is_action_pressed(action):
		return true
	var typed := InputEventKey.new()
	typed.keycode = event.unicode as Key
	typed.pressed = event.pressed and not event.echo
	return typed.is_action_pressed(action)


static func is_modifier(event: InputEventKey) -> bool:
	var code := event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return code in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]


## Every key, then every mouse button of `action`. `full` keeps longer names where there is room.
static func all(action: StringName, full := false) -> PackedStringArray:
	var keys := PackedStringArray()
	var buttons := PackedStringArray()
	for event in InputMap.action_get_events(action):
		var into := keys if event is InputEventKey else buttons
		var called := name_of(event, full)
		if called != "" and called not in into:
			into.append(called)
	return keys + buttons


static func name_of(event: InputEvent, full := false) -> String:
	if event is InputEventMouseButton:
		return BUTTONS.get(event.button_index, "ボタン%d" % event.button_index)
	var key := event as InputEventKey
	if key == null:
		return ""
	var code: Key = key.keycode
	if _is_keypad(key.physical_keycode):
		code = key.physical_keycode
	elif code == KEY_NONE:
		code = key.physical_keycode
		if DisplayServer.get_name() != "headless":
			var mapped := DisplayServer.keyboard_get_keycode_from_physical(code)
			if mapped != KEY_NONE and mapped != KEY_UNKNOWN:
				code = mapped
	var called := OS.get_keycode_string(code)
	if code > KEY_SPACE and code <= KEY_ASCIITILDE:
		called = char(code)
	if called.begins_with("Kp "):
		var part: String = KEYPAD.get(called.substr(3), called.substr(3))
		called = ("テンキーの " + part) if full else ("Num" + KEYPAD_TIGHT.get(part, part))
	called = SHORT.get(called, called)
	if not full:
		if called.begins_with("Launch") and called.length() == 7:
			called = "L" + called.substr(6)
		called = TIGHT.get(called, called)
	if not key.shift_pressed or code == KEY_SHIFT:
		return called
	return BRACKETS[code] if BRACKETS.has(code) and _typed_in() in BRACKETS_IN else "Shift+" + called


static func _typed_in() -> String:
	if DisplayServer.get_name() == "headless":
		return ""
	return DisplayServer.keyboard_get_layout_language(DisplayServer.keyboard_get_current_layout()).left(2)


static func _is_keypad(code: Key) -> bool:
	return code != KEY_NONE and OS.get_keycode_string(code).begins_with("Kp ")


## What a hint says of `key`: a text as it is, the key of an action given as a StringName, or what
## a Callable makes of several.
static func text(key: Variant) -> String:
	if key is Callable:
		return key.call()
	return of(key) if key is StringName else key


## Has `write` put its key names on `node` now and whenever a key is changed. A node outside the
## tree, as a window made before the keys are taken up, hears of it when it comes in.
static func follow(node: Node, write: Callable) -> void:
	node.set_meta(GROUP, write)
	node.add_to_group(GROUP)
	node.tree_entered.connect(write)
	write.call()


## What `node` follows is about other actions now.
static func rewrite(node: Node) -> void:
	(node.get_meta(GROUP) as Callable).call()


## A key was changed (bindings.gd).
static func renew() -> void:
	for node in (Engine.get_main_loop() as SceneTree).get_nodes_in_group(GROUP):
		rewrite(node)
