extends SceneTree
## Every key goes through the list of actions: no script the game loads reads or names a key of its
## own, the list and the input map say the same, no two actions that work in one place share a key,
## and a key that is moved is the one the game answers to and names on the screen.

const Actions := preload("res://explore/ui/actions.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const Port := preload("res://explore/world_port.gd")
const SCENES := ["res://title/title.tscn", "res://explore/explore.tscn"]
## What may read a key itself, and why.
const READS := {
	"res://explore/ui/key_names.gd": "names keys",
	"res://explore/ui/bindings.gd": "moves actions to keys",
	"res://explore/graphics/key_settings.gd": "reads the key pressed while waiting to rebind an action",
}
## What may take a key event or ask Input for an action, and why. Every other window over the world has
## `use` and gets its keys in turn (press_order.gd).
const HEARS := {
	"res://explore/ui/press_order.gd": "gives every key away",
	"res://explore/explore.gd": "is told of every press, and has the click on the world",
	"res://explore/chart/chart_window.gd": "tells which presses mean the map, and closes on the pad's cancel button",
	"res://explore/free_camera.gd": "turns by buttons and the wheel",
	"res://explore/ui/curtain.gd": "keeps everything from who lies in the dark",
	"res://explore/graphics/graphics_window.gd": "its slider hears keys and a held pad while it has the focus",
	"res://explore/graphics/key_settings.gd": "takes every key and button while waiting to rebind an action",
	"res://explore/ui/question.gd": "is asked on the title too",
	"res://title/title.gd": "has no world below it",
	"res://title/slots_window.gd": "lies on the title",
	"res://explore/maps/map_window.gd": "lies on the title",
	"res://explore/ui/key_names.gd": "names keys",
	"res://explore/ui/bindings.gd": "moves actions to keys",
}
## Where a mouse button means the place it points at.
const POINTS := ["res://explore/world_menu.gd", "res://explore/maps/map_window.gd",
	"res://title/slots_window.gd", "res://explore/loot/loot_panel.gd", "res://explore/shop/shop_panel.gd",
	"res://explore/inventory/inventory.gd", "res://explore/talk/screen.gd", "res://explore/chart/chart_window.gd",
	"res://explore/ui/key_names.gd", "res://explore/ui/bindings.gd"]
## Letters that are no keys.
const LETTERS := {
	"res://explore/ui/compass_clock.gd": "the quarters of the sky",
	"res://explore/chart/chart_window.gd": "N marks the north",
	"res://explore/inventory/hotbar.gd": "E marks what is worn",
	"res://explore/ui/key_names.gd": "names keys",
}
static var _asked := RegEx.create_from_string("(?:\\bis_action(?:_type|(?:_just)?_(?:pressed|released)(?:_by_event)?)?|\\b(?:Input|InputMap)\\.(?:get_axis|get_vector|\\w*action\\w*)|\\bPressOrder\\.(?:pressed|axis|vector))\\(([^)]*)\\)")
static var _hears := RegEx.create_from_string("\\b(InputEventKey|_unhandled_key_input|_shortcut_input)\\b|\\bis_pressed\\(|\\.is_action(_just)?(_pressed|_released)?(_by_event)?\\(|\\bInput\\.get_(axis|vector|action)|\\bInputMap\\.event_is_action\\(")
static var _quoted := RegEx.create_from_string("\"([^\"]*)\"")
var drive: Driver
var _scripts := 0
var _shown := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_the_list, _a_wrong_name, _the_scripts, _the_brackets, _the_screen], _leave,
			func(n: int) -> String: return "keys: %d cases, %d scripts read, %d names on screen followed" % [n, _scripts, _shown])


func _leave() -> void:
	if drive != null:
		await drive.dispose()


## Each action has a key it may be put on, and none that does something else where it works.
func _the_list() -> String:
	for action: StringName in InputMap.get_actions():
		if not action.begins_with("ui_") and not Actions.TABLE.has(action):
			return "%s is in the input map and not in the list" % action
	for action: StringName in Actions.TABLE:
		if not InputMap.has_action(action) or KeyNames.of(action) == "":
			return "%s has no key" % action
		for event in InputMap.action_get_events(action):
			var button := event as InputEventMouseButton
			var kind := Actions.KEYS if event is InputEventKey else "" if button == null \
					else "wheel" if button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] else Actions.BUTTONS
			if kind != "" and not Actions.goes_on(action, kind):
				return "%s starts on %s" % [action, event.as_text()]
			if _key(event) in [KEY_SHIFT, KEY_ALT] and not Actions.held(action):
				return "%s starts on a key that is only held" % action
			for other: StringName in Actions.TABLE:
				if other != action and Actions.meet(action, other) and _key(event) != 0 \
						and InputMap.action_get_events(other).any(func(with: InputEvent) -> bool: return _key(with) == _key(event)):
					return "%s and %s both start on %s" % [action, other, KeyNames.name_of(event)]
	return ""


static func _key(event: InputEvent) -> int:
	if event is InputEventMouseButton:
		return -event.button_index
	if event is InputEventKey:
		return event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return 0


# --- the scripts -------------------------------------------------------------


func _the_scripts() -> String:
	var reads := RegEx.create_from_string("\\b(physical_keycode|keycode|key_label|unicode|is_key_pressed|is_physical_key_pressed|is_key_label_pressed)\\b|(?<![\\w.])KEY_[A-Z0-9_]+\\b")
	var own := RegEx.create_from_string("const (KEY_\\w+)")
	var strings := RegEx.create_from_string("\"((?:[^\"\\\\]|\\\\.)*)\"")
	var named := RegEx.create_from_string("(?<![A-Za-z_])(Esc|Escape|Tab|Space|Enter|Shift|Ctrl|Alt|Delete|F\\d\\d?)(?![A-Za-z_])|^[A-Z<>]$|(?<![A-Za-z0-9])[A-Z](?= ?(で|を押|キー))")
	var none := {}
	for path: String in _loaded():
		_scripts += 1
		var mine := []
		var text := FileAccess.get_file_as_string(path)
		for found in own.search_all(text):
			mine.append(found.get_string(1))
		var at := 0
		for line in text.split("\n"):
			at += 1
			# A comment may name what a key is at first.
			if line.strip_edges().begins_with("#"):
				continue
			for found in reads.search_all(line):
				if found.get_string() not in mine and not READS.has(path):
					none["%s:%d reads %s" % [path, at, found.get_string()]] = true
			if _hears.search(line) != null and not HEARS.has(path):
				none["%s:%d takes a key past the order of the windows (press_order.gd)" % [path, at]] = true
			if line.contains("MOUSE_BUTTON_") and path not in POINTS:
				none["%s:%d reads a mouse button" % [path, at]] = true
			for found in strings.search_all(line):
				if named.search(found.get_string(1)) != null and not LETTERS.has(path):
					none["%s:%d names a key in %s" % [path, at, found.get_string()]] = true
			for name in _unlisted(line):
				none["%s:%d asks for %s, which is not in the list" % [path, at, name]] = true
	return "" if none.is_empty() and _scripts > 100 else "%d scripts\n%s" % [_scripts, "\n".join(none.keys())]


## The names a line asks the input for that are no action. A figure has actions of its own, which are
## movements.
static func _unlisted(line: String) -> Array:
	var names := []
	for found in _asked.search_all(line):
		for name in _quoted.search_all(found.get_string(1)):
			if not Actions.TABLE.has(StringName(name.get_string(1))):
				names.append(name.get_string(1))
	return names


func _a_wrong_name() -> String:
	for line: String in ["event.is_action(\"idle\")", "event.is_action_pressed(&\"idle\", true)", "Input.is_action_just_released(\"idle\")",
			"Input.is_action_pressed(\"take\") or Input.is_action_pressed(\"idle\")", "Input.get_axis(\"explore_turn_left\", \"idle\")",
			"Input.get_vector(\"idle\", \"take\", \"take\", \"take\")", "Input.get_action_strength(\"idle\")", "Input.action_release(\"idle\")",
			"InputMap.has_action(&\"idle\")", "PressOrder.pressed(\"idle\")", "PressOrder.axis(\"take\", \"idle\")", "InputMap.action_get_events(\"idle\")"]:
		if _unlisted(line) != ["idle"]:
			return "%s gives %s" % [line, _unlisted(line)]
	for line: String in ["event.is_action_pressed(\"take\")", "_rig.action_length(ROLES[&\"idle\"])", "_rig.is_action_done(&\"idle\")"]:
		if _unlisted(line):
			return "%s gives %s" % [line, _unlisted(line)]
	for line: String in ["func _unhandled_key_input(event: InputEvent) -> void:", "if event.is_pressed():", "if is_pressed():",
			"if InputMap.event_is_action(event, &\"take\"):", "if Input.is_action_just_pressed_by_event(&\"ui_left\", event):",
			"var key := event as InputEventKey"]:
		if _hears.search(line) == null:
			return "%s was not seen as taking a key" % line
	return ""


## Every script reached from the two scenes of the game.
func _loaded() -> Array:
	var link := RegEx.create_from_string("\"([^\"\\s]+\\.(?:gd|tscn))\"")
	var found := {}
	var left := SCENES.duplicate()
	while left:
		var path: String = left.pop_back()
		if found.has(path):
			continue
		found[path] = true
		for reached in link.search_all(FileAccess.get_file_as_string(path)):
			var next := reached.get_string(1)
			if not next.begins_with("res://"):
				next = path.get_base_dir().path_join(next)
			if FileAccess.file_exists(next):
				left.append(next)
	return found.keys().filter(func(path: String) -> bool: return path.ends_with(".gd"))


## A bracket uses the stairs wherever a keyboard has it, by [place, Shift, what is printed there,
## what is typed]: US and Japanese, German both ways, French, Dvorak. Once the action is moved, none does.
func _the_brackets() -> String:
	var typed := [[KEY_COMMA, true, KEY_COMMA, "<"], [KEY_PERIOD, true, KEY_PERIOD, ">"], [KEY_SECTION, false, KEY_LESS, "<"],
		[KEY_SECTION, true, KEY_LESS, ">"], [KEY_QUOTELEFT, false, KEY_LESS, "<"], [KEY_W, true, KEY_COMMA, "<"], [KEY_E, true, KEY_PERIOD, ">"]]
	var others := [[KEY_COMMA, false, KEY_COMMA, ","], [KEY_W, true, KEY_W, "W"], [KEY_SHIFT, true, KEY_SHIFT, ""]]
	for moved: bool in [false, true]:
		if moved:
			_move(&"use_stairs", KEY_B)
		for row: Array in typed + others:
			var key := InputEventKey.new()
			key.physical_keycode = row[0]
			key.shift_pressed = row[1]
			key.keycode = row[2]
			key.unicode = row[3].unicode_at(0) if row[3] else 0
			key.pressed = true
			if KeyNames.answers(key, &"use_stairs") != (row in typed and not moved):
				return "%s, moved %s: wrong answer" % [row, moved]
			key.echo = true
			if KeyNames.answers(key, &"use_stairs"):
				return "%s held on is taken as pressed again" % [row]
	InputMap.load_from_project_settings()
	return ""


# --- the screen --------------------------------------------------------------


func _texts() -> PackedStringArray:
	var told := PackedStringArray()
	for node in get_nodes_in_group(KeyNames.GROUP):
		told.append(node.tooltip_text if node is Button else node.text)
	return told


## The folio looks at the world once a drawn frame.
func _frame() -> void:
	drive.frame()
	await process_frame


func _move(action: StringName, code: Key) -> void:
	var key := InputEventKey.new()
	key.physical_keycode = code
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, key)
	KeyNames.renew()


## The keys of the running game move, and it answers to them and names them at once.
func _the_screen() -> String:
	drive = Driver.new(self, Port.begin(Port.SEED).world)
	await _frame()
	var pickup: Node = drive.view.pickup
	var before := _texts()
	for change: Array in [[&"bag", KEY_I], [&"take", KEY_B], [&"take_next", KEY_N], [&"hotbar_3", KEY_F1], [&"loot_take_all", KEY_L],
			[&"item_rotate", KEY_O], [&"wake", KEY_Y], [&"journey_load", KEY_F2], [&"journey_save", KEY_H], [&"chart", KEY_V]]:
		_move(change[0], change[1])
		var name := KeyNames.of(change[0])
		if change[0] != &"take" and change[0] != &"take_next" and not Array(_texts()).any(func(text: String) -> bool: return text.contains(name)):
			return "nothing on the screen names %s for %s" % [name, change[0]]
	var after := _texts()
	for i in before.size():
		_shown += int(before[i] != after[i])
	drive.tap(KEY_TAB)
	await _frame()
	if pickup.is_bag_open():
		return "the bag still opens with Tab"
	drive.tap(KEY_I)
	await _frame()
	if not pickup.is_bag_open():
		return "the bag does not open with I"
	drive.tap(KEY_ESCAPE)
	await _frame()
	if pickup.is_bag_open():
		return "Esc does not close the bag"
	drive.tap(KEY_M)
	await _frame()
	if drive.view.chart.visible:
		return "the map still opens with M"
	drive.tap(KEY_V)
	await _frame()
	if not drive.view.chart.visible:
		return "the map does not open with V"
	drive.tap(KEY_I)
	await _frame()
	if drive.view.chart.visible or not pickup.is_bag_open():
		return "I does not open the bag over the map"
	drive.tap(KEY_I)
	await _frame()
	var target: int = pickup.target
	drive.tap(KEY_X)
	if pickup.target != target:
		return "X still goes on to the next thing"
	drive.tap(KEY_N)
	if pickup.target == target:
		return "N does not go on to the next thing"
	var sent: int = drive.view.port.issued.size()
	drive.tap(KEY_G)
	if drive.view.port.issued.size() != sent:
		return "G still takes"
	drive.tap(KEY_B)
	if drive.view.port.issued.size() != sent + 1:
		return "B does not take"
	await _frame()
	InputMap.load_from_project_settings()
	KeyNames.renew()
	return "" if _texts() == before else "the screen kept a key that was put back:\n%s\n%s" % [before, _texts()]
