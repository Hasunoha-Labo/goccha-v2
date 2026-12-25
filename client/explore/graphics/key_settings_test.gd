extends "res://explore/tests/map_stage.gd"
## Controls leaf of the settings screen: rows generated from Bindings.rows(), live rebinding and
## clash/refusal handling across every action and generated keys/windows, strict input isolation
## while waiting on both Title and Pause, persistence across restart, save-failure notice, and
## overlap-free layout without shift when 戻す appears or disappears.

const Actions := preload("res://explore/ui/actions.gd")
const Bindings := preload("res://explore/ui/bindings.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WholeFile := preload("res://explore/whole_file.gd")

const SPARE_POOL := [
	KEY_B, KEY_H, KEY_I, KEY_L, KEY_N, KEY_O, KEY_V, KEY_Y, KEY_Z,
	KEY_F1, KEY_F2, KEY_F4, KEY_F6, KEY_F7, KEY_F8, KEY_F10, KEY_F11, KEY_F12,
	KEY_SEMICOLON, KEY_APOSTROPHE, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_SLASH, KEY_BACKSLASH,
	KEY_KP_0, KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8, KEY_KP_9,
	KEY_KP_ADD, KEY_KP_SUBTRACT, KEY_KP_MULTIPLY, KEY_KP_DIVIDE, KEY_KP_PERIOD,
]

var _rebinds := 0
var _refusals_seen := {}
var _windows_checked := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	OS.low_processor_usage_mode_sleep_usec = 1
	Graphics.path = _dir.get_current_dir().path_join("graphics.cfg")
	Bindings.path = _dir.get_current_dir().path_join("keys.cfg")
	Bindings.start()
	root.size = Driver.game_window()
	await Runner.run(self, [
		_rows_from_table,
		_every_action_and_refusal,
		_waiting_isolation_title,
		_waiting_isolation_pause,
		_resets_and_save_failure,
		_restart_keeps_choices,
		_layout_across_windows,
		_generated_sequences_stay_valid,
		_all_hints_never_cut,
		_menu_keys_always_work_and_notices_once,
		_open_page_live_updates,
	], _cleanup, func(n: int) -> String:
		return "key_settings: %d cases, %d rebinds, %d window layouts, refusals %s" % [n, _rebinds, _windows_checked, _refusals_seen])


func _cleanup() -> void:
	Bindings.path = _dir.get_current_dir().path_join("keys.cfg")
	Bindings.reset_all()
	await _leave()


func _spare_keys() -> Array[int]:
	var used := {}
	for action: StringName in Actions.TABLE:
		for code: int in Bindings._inputs(action):
			used[code] = true
	var free: Array[int] = []
	for code: int in SPARE_POOL:
		if not used.has(code):
			free.append(code)
	return free


func _open_keys_on_title() -> Control:
	await _open()
	var page: Control = current_scene.settings
	await _hit(current_scene.find_child("Settings", true, false))
	await _hit(page.find_child("LeafKeys", true, false))
	await process_frame
	return page


func _push_key(code: Key, pressed: bool, echo := false, shift := false, ctrl := false, alt := false, meta := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	event.echo = echo
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	event.alt_pressed = alt
	event.meta_pressed = meta
	root.push_input(event)


func _tap_key(code: Key, shift := false, ctrl := false, alt := false, meta := false) -> void:
	_push_key(code, true, false, shift, ctrl, alt, meta)
	_push_key(code, false, false, shift, ctrl, alt, meta)
	await process_frame


func _push_mouse(button: MouseButton, pressed: bool, at := Vector2(12, 12)) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	event.position = at
	event.global_position = at
	root.push_input(event, true)


func _click_mouse(button: MouseButton, at := Vector2(12, 12)) -> void:
	_push_mouse(button, true, at)
	_push_mouse(button, false, at)
	await process_frame


func _tap_joypad(button := JOY_BUTTON_A) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		root.push_input(event)
	await process_frame


func _begin_wait(page: Control, action: StringName) -> void:
	var btn: Button = page.keys.find_child("Key_" + String(action), true, false)
	btn.pressed.emit()
	await process_frame


func _notice(page: Control) -> String:
	return page.keys.notice_text


func _state() -> Dictionary:
	var snap := {}
	for action: StringName in Actions.TABLE:
		snap[action] = InputMap.action_get_events(action).map(func(e: InputEvent) -> String: return e.as_text())
	return snap


## 1. Rows, groups, wording, lazy build, tooltip-free guard, and fixed styling come directly from Bindings.rows() / Actions.TABLE.
func _rows_from_table() -> String:
	Bindings.reset_all()
	await _open()
	var page: Control = current_scene.settings
	await _hit(current_scene.find_child("Settings", true, false))
	await process_frame
	# Lazy build: opening Title and Settings leaf 0 must not build the controls rows yet.
	var list: VBoxContainer = page.keys.find_child("KeyRows", true, false)
	if list.get_child_count() != 0:
		return "KeySettings built %d rows before controls leaf was opened" % list.get_child_count()
	await _hit(page.find_child("LeafKeys", true, false))
	await process_frame
	var rows := Bindings.rows()
	var group_bar: HBoxContainer = page.keys.find_child("KeyGroups", true, false)
	var expected_groups: Array[String] = []
	for row: Dictionary in rows:
		if row.group not in expected_groups:
			expected_groups.append(row.group)
	if group_bar.get_child_count() != expected_groups.size():
		return "group tabs %d != %d" % [group_bar.get_child_count(), expected_groups.size()]
	for i in expected_groups.size():
		if (group_bar.get_child(i) as Button).text != expected_groups[i]:
			return "group tab %d text %s != %s" % [i, (group_bar.get_child(i) as Button).text, expected_groups[i]]
	var row_nodes := list.get_children().filter(func(c: Node) -> bool: return c.name.begins_with("Row_"))
	if row_nodes.size() != Actions.TABLE.size() or row_nodes.size() != rows.size():
		return "rendered rows %d != Actions.TABLE %d" % [row_nodes.size(), Actions.TABLE.size()]
	var seen_order: Array[StringName] = []
	for node: Node in row_nodes:
		seen_order.append(StringName(node.name.trim_prefix("Row_")))
	var expected_order: Array[StringName] = []
	for group: String in expected_groups:
		for row: Dictionary in rows:
			if row.group == group:
				expected_order.append(row.action)
	if seen_order != expected_order:
		return "row order mismatch: %s vs %s" % [seen_order, expected_order]
	for row: Dictionary in rows:
		var line: HBoxContainer = list.get_node("Row_" + String(row.action))
		var caption: Label = line.get_child(0)
		var btn: Button = line.get_node("Key_" + String(row.action))
		var place: MarginContainer = line.get_child(2)
		if caption.text != row.label:
			return "row %s label %s != %s" % [row.action, caption.text, row.label]
		if btn.text != " / ".join(row.keys):
			return "row %s keys %s != %s" % [row.action, btn.text, " / ".join(row.keys)]
		if btn.text.contains("Kp ") or btn.text.contains("BkSp"):
			return "row %s showed raw key label %s" % [row.action, btn.text]
		if row.fixed:
			if place.find_child("Reset_" + String(row.action), true, false) != null:
				return "fixed row %s has a reset button" % row.action
			var lock_lbl := place.get_child(0) as Label
			if lock_lbl == null or lock_lbl.text != "固定":
				return "fixed row %s missing 固定 label" % row.action
		else:
			var reset_btn: Button = place.find_child("Reset_" + String(row.action), true, false)
			if reset_btn == null or reset_btn.visible != row.changed:
				return "row %s reset visibility wrong" % row.action
			if reset_btn.tooltip_text != "" or reset_btn.accessibility_name != row.label + "を初期設定に戻す":
				return "row %s reset tooltip/a11y wrong: tip='%s' a11y='%s'" % [row.action, reset_btn.tooltip_text, reset_btn.accessibility_name]
		if btn.tooltip_text != "":
			return "row %s button has redundant tooltip '%s'" % [row.action, btn.tooltip_text]
	for ctrl: Node in page.keys.find_children("*", "Control", true, false):
		if (ctrl as Control).tooltip_text != "":
			return "KeySettings control %s has unapproved tooltip '%s'" % [ctrl.name, (ctrl as Control).tooltip_text]
	var accept_btn: Button = page.keys.find_child("Key_ui_accept", true, false)
	var remove_btn: Button = page.keys.find_child("Key_map_copy_remove", true, false)
	if not accept_btn.text.contains("テンキーの Enter") or not remove_btn.text.contains("Backspace"):
		return "expected full names: accept=%s remove=%s" % [accept_btn.text, remove_btn.text]
	for i in Actions.HOTBAR.size():
		var line: HBoxContainer = list.get_node("Row_" + String(Actions.HOTBAR[i]))
		if (line.get_child(0) as Label).text != "ホットバー %d" % (i + 1):
			return "hotbar row %d label was %s" % [i + 1, (line.get_child(0) as Label).text]
	# Keyboard navigation: Tab and arrows move focus across rows and never land on disabled ResetAll.
	var first: Control = page.keys.first_focus()
	first.grab_focus()
	await process_frame
	await _tap(KEY_DOWN)
	if root.gui_get_focus_owner() == first or root.gui_get_focus_owner() == null:
		return "Down arrow did not move focus from first key row"
	await _tap(KEY_TAB)
	if root.gui_get_focus_owner() == null or (root.gui_get_focus_owner() as BaseButton).disabled:
		return "Tab landed on null or disabled control"
	return ""


## 2. Every action in Actions.TABLE x random keys/buttons/wheels x window sizes, plus all 6 refusals
## and clash swap/cancel reached through the UI.
func _every_action_and_refusal() -> String:
	Bindings.reset_all()
	var page := await _open_keys_on_title()
	var rng := RandomNumberGenerator.new()
	rng.seed = 28402
	var spares := _spare_keys()
	var sizes := [Vector2i(420, 360), Vector2i(420, 600), Driver.game_window(), Vector2i(1600, 760)]
	var all_actions := Actions.TABLE.keys()
	for idx in all_actions.size():
		var action: StringName = all_actions[idx]
		root.size = sizes[idx % sizes.size()]
		await process_frame
		var btn: Button = page.keys.find_child("Key_" + String(action), true, false)
		var reset_btn: Button = page.keys.find_child("Reset_" + String(action), true, false)
		if action in Actions.FIXED:
			var before := _state()
			await _begin_wait(page, action)
			if page.keys.waiting != &"" or _notice(page) == "" or not _notice(page).contains(Actions.called(action)) or _state() != before:
				return "fixed action %s was not refused cleanly: waiting=%s notice=%s" % [action, page.keys.waiting, _notice(page)]
			_refusals_seen["fixed"] = _refusals_seen.get("fixed", 0) + 1
			continue
		# Assign a valid fresh input of the action's allowed kind.
		var chosen_event: InputEvent
		if Actions.goes_on(action, Actions.BUTTONS):
			var mb := InputEventMouseButton.new()
			mb.button_index = MOUSE_BUTTON_XBUTTON1 if idx % 2 == 0 else MOUSE_BUTTON_XBUTTON2
			mb.pressed = true
			chosen_event = mb
		else:
			var code: Key = spares[rng.randi() % spares.size()] as Key
			var ke := InputEventKey.new()
			ke.keycode = code
			ke.physical_keycode = code
			ke.pressed = true
			chosen_event = ke
		await _begin_wait(page, action)
		if page.keys.waiting != action or not btn.text.contains("押す"):
			return "%s did not enter waiting state: %s" % [action, btn.text]
		if chosen_event is InputEventMouseButton:
			await _click_mouse((chosen_event as InputEventMouseButton).button_index)
		else:
			await _tap_key((chosen_event as InputEventKey).keycode)
		if page.keys.clash.visible:
			await _hit(page.keys.clash.find_child("Swap", true, false))
		if page.keys.waiting != &"" or not chosen_event.is_action_pressed(action):
			return "%s did not take %s immediately" % [action, KeyNames.name_of(chosen_event, true)]
		if not btn.text.contains(KeyNames.name_of(chosen_event, true)):
			return "%s button text %s missing %s" % [action, btn.text, KeyNames.name_of(chosen_event, true)]
		if reset_btn == null or not reset_btn.visible:
			return "%s reset button hidden after change" % action
		_rebinds += 1
		# Also verify wheel works on KEYS_AND_WHEEL actions.
		if Actions.goes_on(action, "wheel"):
			await _begin_wait(page, action)
			await _click_mouse(MOUSE_BUTTON_WHEEL_LEFT)
			if page.keys.clash.visible:
				await _hit(page.keys.clash.find_child("Swap", true, false))
			if not btn.text.contains("ホイール左"):
				return "%s did not take wheel left: %s" % [action, btn.text]
			_rebinds += 1
		# Test a wrong kind for this action: refused and changes nothing.
		var before_kind := _state()
		await _begin_wait(page, action)
		if Actions.goes_on(action, Actions.BUTTONS):
			await _tap_key(spares[0] as Key)
		elif Actions.goes_on(action, "wheel"):
			await _click_mouse(MOUSE_BUTTON_LEFT)
		else:
			await _click_mouse(MOUSE_BUTTON_WHEEL_UP)
		if page.keys.waiting != &"" or _notice(page) == "" or _state() != before_kind:
			return "wrong kind on %s was not refused cleanly: notice=%s" % [action, _notice(page)]
		_refusals_seen["kind"] = _refusals_seen.get("kind", 0) + 1
	Bindings.reset_all()
	page.keys.refresh()
	root.size = Driver.game_window()
	await process_frame

	# Verify every remaining refusal reason explicitly through the UI.
	# escape (Shift+Esc), system (Ctrl, Meta, CapsLock, Ctrl+spare, Alt+spare), held (Shift/Alt on non-held), kind (KEY_UNKNOWN, joypad).
	var refusal_checks := [
		["escape", &"take", func() -> void: await _tap_key(KEY_ESCAPE, true)],
		["system", &"take", func() -> void: await _tap_key(KEY_CTRL)],
		["system", &"take", func() -> void: await _tap_key(KEY_META)],
		["system", &"take", func() -> void: await _tap_key(KEY_CAPSLOCK)],
		["system", &"take", func() -> void: await _tap_key(spares[0] as Key, false, true)],
		["system", &"take", func() -> void: await _tap_key(spares[0] as Key, false, false, true)],
		["held", &"take", func() -> void: await _tap_key(KEY_SHIFT, true)],
		["held", &"take", func() -> void: await _tap_key(KEY_ALT, false, false, true)],
		["focus", &"ui_accept", func() -> void: await _tap_key(KEY_TAB)],
		["kind", &"take", func() -> void: await _tap_key(KEY_UNKNOWN)],
		["kind", &"take", func() -> void: await _tap_joypad()],
		["kind", &"take", func() -> void: await _click_mouse(MOUSE_BUTTON_LEFT)],
	]
	for check: Array in refusal_checks:
		var kind: String = check[0]
		var action: StringName = check[1]
		var before := _state()
		await _begin_wait(page, action)
		await (check[2] as Callable).call()
		if page.keys.waiting != &"" or page.keys.clash.visible or _notice(page) == "" or _state() != before:
			return "refusal %s on %s failed: waiting=%s clash=%s notice=%s" % [kind, action, page.keys.waiting, page.keys.clash.visible, _notice(page)]
		if kind == "escape" and not _notice(page).contains(KeyNames.of(&"ui_cancel")):
			return "escape refusal missing key name: " + _notice(page)
		_refusals_seen[kind] = _refusals_seen.get(kind, 0) + 1

	# Clash dialog: names both actions, supports Cancel and Swap, and shows full Backspace name.
	var before_clash := _state()
	await _begin_wait(page, &"take")
	await _tap_key(KEY_X)
	if not page.keys.clash.visible:
		return "clash dialog did not open for take -> X"
	var clash_text := _said_on(page.keys.clash)
	if not clash_text.contains(Actions.called(&"take")) or not clash_text.contains(Actions.called(&"take_next")):
		return "clash dialog missing action names: " + clash_text
	# Cancel via Esc keeps both unchanged and restores focus to take row.
	await _tap(KEY_ESCAPE)
	if page.keys.clash.visible or _state() != before_clash or root.gui_get_focus_owner() != page.keys.find_child("Key_take", true, false):
		return "clash cancel via Esc failed"
	# Trigger clash again and Swap via Enter.
	await _begin_wait(page, &"take")
	await _tap_key(KEY_X)
	await _tap(KEY_ENTER)
	if page.keys.clash.visible or KeyNames.of(&"take") != "X" or KeyNames.of(&"take_next") != "G":
		return "clash swap failed: take=%s next=%s" % [KeyNames.of(&"take"), KeyNames.of(&"take_next")]
	# Clash dialog with Backspace displays full "Backspace", not "BkSp".
	await _begin_wait(page, &"ui_up")
	await _tap_key(KEY_BACKSPACE)
	if not page.keys.clash.visible or not _said_on(page.keys.clash).contains("Backspace") or _said_on(page.keys.clash).contains("BkSp"):
		return "clash dialog Backspace wording wrong: " + _said_on(page.keys.clash)
	await _hit(page.keys.clash.find_child("Cancel", true, false))

	# Unswappable clash refusal ("clash"): loot_take_all (R, TOGETHER with explore_tilt_up) -> G (take).
	# Offering R to take clashes with explore_tilt_up, so swap must refuse with "clash" and change nothing.
	Bindings.reset_all()
	page.keys.refresh()
	var before_unswappable := _state()
	await _begin_wait(page, &"loot_take_all")
	await _tap_key(KEY_G)
	if not page.keys.clash.visible:
		return "loot_take_all -> G did not open clash dialog"
	await _hit(page.keys.clash.find_child("Swap", true, false))
	if _notice(page) != "入れ替えると別の操作と重なるため変更できません" or _state() != before_unswappable:
		return "unswappable clash not refused cleanly: notice=%s" % _notice(page)
	_refusals_seen["clash"] = _refusals_seen.get("clash", 0) + 1

	# Held-only swap refusal: explore_aim (Shift, held) -> G (take, non-held) cannot move Shift to take.
	var before_held_swap := _state()
	await _begin_wait(page, &"explore_aim")
	await _tap_key(KEY_G)
	if not page.keys.clash.visible:
		return "explore_aim -> G did not open clash dialog"
	await _hit(page.keys.clash.find_child("Swap", true, false))
	if _notice(page) != "このキーは押したまま使う操作にだけ割り当てられます" or _state() != before_held_swap:
		return "held swap refusal wrong: notice=%s" % _notice(page)
	_refusals_seen["held"] = _refusals_seen.get("held", 0) + 1

	for why: String in ["fixed", "escape", "system", "held", "focus", "kind", "clash"]:
		if not _refusals_seen.has(why):
			return "refusal '%s' was never reached through UI" % why
	Bindings.reset_all()
	return ""


## 3. Waiting mode on Title screen (which has no PressOrder): Esc cancels only waiting, no key/mouse/wheel
## leaks outside, held key from choosing the row is not taken at once, focus-out cancels waiting, and
## window close cancels cleanly without blocking or corrupting keys.cfg.
func _waiting_isolation_title() -> String:
	Bindings.reset_all()
	var page := await _open_keys_on_title()
	var spares := _spare_keys()
	var take_btn: Button = page.keys.find_child("Key_take", true, false)
	var close_btn: Button = page.find_child("Close", true, false)
	var leaf0_btn: Button = page.find_child("LeafGraphics", true, false)
	var scroll: ScrollContainer = page.keys.find_child("KeyScroll", true, false)

	# Esc cancels waiting and closes NOTHING else.
	await _begin_wait(page, &"take")
	await _tap(KEY_ESCAPE)
	if page.keys.waiting != &"" or not page.visible or not page.keys.visible or _notice(page) != "変更を取り消しました":
		return "Esc on title did not cancel waiting alone"

	# Held key from choosing the row: Enter down -> echoes -> up enters waiting WITHOUT taking Enter;
	# echoes/releases of held keys while waiting are ignored and swallowed.
	var before_held := _state()
	take_btn.grab_focus()
	await process_frame
	_push_key(KEY_ENTER, true, false)
	await process_frame
	if page.keys.waiting != &"":
		return "Enter press down already started waiting before release"
	for i in 3:
		_push_key(KEY_ENTER, true, true)
	await process_frame
	if page.keys.waiting != &"" or _state() != before_held:
		return "held Enter echo took or started early"
	_push_key(KEY_ENTER, false, false)
	await process_frame
	if page.keys.waiting != &"take" or _state() != before_held:
		return "Enter release did not enter waiting cleanly: waiting=%s" % page.keys.waiting
	# Simulated echoes and releases of keys still held when waiting started must not be taken.
	for held_code: Key in [KEY_ENTER, KEY_SPACE, spares[0] as Key]:
		_push_key(held_code, true, true)
		_push_key(held_code, false, false)
	await process_frame
	if page.keys.waiting != &"take" or _state() != before_held:
		return "echo or release of held key was taken while waiting"
	# Fresh press of Enter binds cleanly, and its subsequent echo/release do NOT re-open waiting.
	_push_key(KEY_ENTER, true, false)
	await process_frame
	if page.keys.waiting != &"" or KeyNames.of(&"take") != "Enter":
		return "fresh Enter press did not bind take"
	_push_key(KEY_ENTER, true, true)
	_push_key(KEY_ENTER, false, false)
	await process_frame
	if page.keys.waiting != &"":
		return "swallowed Enter release re-triggered waiting"
	Bindings.reset(&"take")
	page.keys.refresh()

	# Navigation keys (Tab, arrows) do NOT move focus while waiting; mouse wheel does NOT scroll;
	# mouse clicks outside panel, on Close, and on LeafGraphics do NOT pass through.
	take_btn.grab_focus()
	await process_frame
	for nav: Key in [KEY_TAB, KEY_DOWN, KEY_UP, KEY_LEFT, KEY_RIGHT]:
		await _begin_wait(page, &"take")
		await _tap_key(nav)
		if root.gui_get_focus_owner() != take_btn or not page.visible or not page.keys.visible:
			return "nav key %d leaked while waiting on title (focus=%s)" % [nav, root.gui_get_focus_owner()]
		if page.keys.clash.visible:
			await _hit(page.keys.clash.find_child("Cancel", true, false))
		if root.gui_get_focus_owner() != take_btn:
			return "nav key %d lost focus after clash cancel" % nav
	Bindings.reset_all()
	page.keys.refresh()
	scroll.scroll_vertical = 120
	await process_frame
	var scroll_before := scroll.scroll_vertical
	await _begin_wait(page, &"take")
	await _click_mouse(MOUSE_BUTTON_WHEEL_DOWN, scroll.get_global_rect().get_center())
	if scroll.scroll_vertical != scroll_before or page.keys.waiting != &"":
		return "wheel scrolled list while waiting: %d -> %d" % [scroll_before, scroll.scroll_vertical]
	for spot: Vector2 in [Vector2(8, 8), close_btn.get_global_rect().get_center(), leaf0_btn.get_global_rect().get_center()]:
		await _begin_wait(page, &"take")
		await _click_mouse(MOUSE_BUTTON_LEFT, spot)
		if not page.visible or not page.keys.visible or page.keys.waiting != &"":
			return "click at %s leaked on title while waiting" % spot
	# Also mouse button outside panel on a BUTTONS action binds without passing through.
	await _begin_wait(page, &"explore_travel")
	await _click_mouse(MOUSE_BUTTON_XBUTTON1, Vector2(8, 8))
	if not page.visible or not page.keys.visible or KeyNames.of(&"explore_travel") != "ボタン8":
		return "outside X1 click did not bind explore_travel cleanly: %s" % KeyNames.of(&"explore_travel")
	Bindings.reset_all()
	page.keys.refresh()

	# Focus lost to another window cancels waiting cleanly.
	for note: int in [Node.NOTIFICATION_APPLICATION_FOCUS_OUT, Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT]:
		await _begin_wait(page, &"take")
		page.keys.notification(note)
		await process_frame
		if page.keys.waiting != &"" or _notice(page) != "変更を取り消しました":
			return "focus out %d did not cancel waiting" % note
	# After focus-out cancel, pressing a key must NOT rebind.
	var before_post_focus := _state()
	await _tap_key(spares[0] as Key)
	if _state() != before_post_focus:
		return "key pressed after focus-out still rebound"

	# Closing the game window while waiting cancels cleanly without corrupting keys.cfg or blocking quit.
	Bindings.set_input(&"bag", _event_key(spares[0] as Key))
	var saved_bytes := FileAccess.get_file_as_bytes(Bindings.path)
	var before_close := _state()
	await _begin_wait(page, &"take")
	page.keys.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await process_frame
	if page.keys.waiting != &"" or not auto_accept_quit or _state() != before_close or FileAccess.get_file_as_bytes(Bindings.path) != saved_bytes:
		return "WM_CLOSE_REQUEST on title left bad state or altered keys.cfg"

	# Esc when NOT waiting closes settings cleanly back to Title.
	await _tap(KEY_ESCAPE)
	if page.visible or root.gui_get_focus_owner().name != "Settings":
		return "Esc after cancel did not close settings on title"
	Bindings.reset_all()
	return ""


## 4. Waiting mode on Pause menu over a live journey: no input passes to PressOrder/world/HUD/PauseMenu,
## live hints update immediately on rebind, and gameplay uses the new key right after closing pause.
func _waiting_isolation_pause() -> String:
	Bindings.reset_all()
	var spares := _spare_keys()
	await _open()
	await _hit(current_scene.find_child("New", true, false))
	await _hit(current_scene.find_child("Usual", true, false))
	if not await _until(Driver.SCENE):
		return "journey did not open"
	var view := current_scene
	await process_frame
	await _tap(KEY_ESCAPE)
	var desk := _desk()
	var page: Control = desk.settings
	await _tap(KEY_DOWN)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	if not page.visible:
		return "pause menu did not open settings"
	await _hit(page.find_child("LeafKeys", true, false))
	await process_frame
	var tick_before: int = view.port.snapshot.tick
	var issued_before: int = view.port.issued.size()
	var close_btn: Button = page.find_child("Close", true, false)

	# Esc cancels waiting and closes neither settings nor pause menu.
	await _begin_wait(page, &"take")
	await _tap(KEY_ESCAPE)
	if page.keys.waiting != &"" or not page.visible or not page.keys.visible or desk.menu.visible or not paused:
		return "Esc on pause did not cancel waiting alone"

	# World/HUD keys, clicks outside panel (over world) and clicks on Close pass nothing through.
	for code: Key in [KEY_M, KEY_TAB, KEY_G, KEY_F3, KEY_F5, KEY_F9, KEY_SPACE]:
		await _begin_wait(page, &"take")
		await _tap_key(code)
		if page.keys.clash.visible:
			await _hit(page.keys.clash.find_child("Cancel", true, false))
		if not page.visible or not paused or view.chart.visible or view.pickup.is_bag_open() or view.meter.visible \
				or view.port.snapshot.tick != tick_before or view.port.issued.size() != issued_before:
			return "key %d leaked to world while waiting in pause" % code
	Bindings.reset_all()
	page.keys.refresh()
	for spot: Vector2 in [Vector2(10, 10), close_btn.get_global_rect().get_center()]:
		await _begin_wait(page, &"take")
		await _click_mouse(MOUSE_BUTTON_LEFT, spot)
		if not page.visible or not paused or view.port.issued.size() != issued_before:
			return "mouse click at %s leaked in pause while waiting" % spot

	# Focus lost and WM_CLOSE_REQUEST while waiting on Pause.
	await _begin_wait(page, &"take")
	page.keys.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await process_frame
	if page.keys.waiting != &"" or not page.visible or not paused:
		return "focus out in pause did not cancel waiting cleanly"
	var cfg_before := FileAccess.get_file_as_bytes(Bindings.path)
	await _begin_wait(page, &"take")
	page.keys.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await process_frame
	if page.keys.waiting != &"" or FileAccess.get_file_as_bytes(Bindings.path) != cfg_before:
		return "WM_CLOSE_REQUEST in pause left bad state"

	# Live rebind of bag, stats, chart and explore_metrics updates hints immediately and works right after unpausing.
	var new_bag: Key = spares[0] as Key
	var new_stats: Key = spares[1] as Key
	var new_chart: Key = spares[2] as Key
	var new_metrics: Key = spares[3] as Key
	for pair: Array in [[&"bag", new_bag], [&"stats", new_stats], [&"chart", new_chart], [&"explore_metrics", new_metrics]]:
		await _begin_wait(page, pair[0])
		await _tap_key(pair[1])
		if page.keys.clash.visible:
			await _hit(page.keys.clash.find_child("Swap", true, false))
	var pickup_hint: String = view.pickup.text
	if not pickup_hint.contains(KeyNames.of(&"bag")) or not pickup_hint.contains(KeyNames.of(&"chart")):
		return "journey HUD hint did not update live: " + pickup_hint
	var stats_tab: Control = view.inventory.book.find_child("StatsTab", true, false)
	var folio_close: Button = view.inventory._tabs.close_button
	if not _said_on(stats_tab).contains(KeyNames.of(&"stats")):
		return "stats tab key hint did not follow rebind: " + _said_on(stats_tab)
	# Leaf 0 notice also reflects the new explore_metrics key.
	await _hit(page.find_child("LeafGraphics", true, false))
	await process_frame
	if not (page._notice as Label).text.contains(KeyNames.of(&"explore_metrics")):
		return "graphics leaf notice did not update for explore_metrics: " + (page._notice as Label).text
	# Close settings and pause menu, verify new keys open bag and stats while old Tab/K do not,
	# and folio close tooltip follows the rebound stats key.
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ESCAPE)
	await process_frame
	if paused or desk.busy():
		return "could not return to journey from pause settings"
	await _tap(KEY_TAB)
	await _tap(KEY_K)
	if view.pickup.is_bag_open():
		return "old Tab or K still opened folio after rebinding in pause settings"
	await _tap(new_bag)
	if not view.pickup.is_bag_open() or view.inventory.page != "bag":
		return "new bag key did not open bag after pause settings"
	await _tap(new_stats)
	await process_frame
	if not view.pickup.is_bag_open() or view.inventory.page != "stats":
		return "new stats key did not switch to stats page"
	if not folio_close.tooltip_text.contains(KeyNames.of(&"stats")):
		return "folio close tooltip did not follow stats key: " + folio_close.tooltip_text
	await _tap(KEY_ESCAPE)
	# Reset stats via 戻す in settings and confirm tab hint + tooltip return to K.
	await _tap(KEY_ESCAPE)
	await _tap(KEY_DOWN)
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	await _hit(page.find_child("LeafKeys", true, false))
	await _hit(page.keys.find_child("Group3", true, false))
	await process_frame
	await process_frame
	await _hit(page.keys.find_child("Reset_stats", true, false))
	if KeyNames.of(&"stats") != "K" or not _said_on(stats_tab).contains("K"):
		return "resetting stats did not restore K on tab: " + _said_on(stats_tab)
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ESCAPE)
	await _tap(KEY_K)
	await process_frame
	if not view.pickup.is_bag_open() or view.inventory.page != "stats" or not folio_close.tooltip_text.contains("K"):
		return "restored K did not open stats page or update close tooltip: " + folio_close.tooltip_text
	await _tap(KEY_ESCAPE)
	Bindings.reset_all()
	return ""


## 5. Per-row 戻す, すべて初期設定に戻す scoped per leaf, zero shift of sibling controls, focus handoff,
## and save-failure notice when Bindings.saved is false.
func _resets_and_save_failure() -> String:
	Bindings.reset_all()
	var page := await _open_keys_on_title()
	var spares := _spare_keys()
	var changeable := Actions.TABLE.keys().filter(func(a: StringName) -> bool: return a not in Actions.FIXED and Actions.goes_on(a, Actions.KEYS))
	var rng := RandomNumberGenerator.new()
	rng.seed = 28405
	var baseline := {}

	for round in 16:
		var win := Vector2i(420, 360) if round < 4 else (Driver.game_window() if round < 8 else Vector2i(rng.randi_range(420, 1793), rng.randi_range(360, 800)))
		root.size = win
		Bindings.reset_all()
		var chosen_subset: Array[StringName] = []
		var count := 0 if round % 4 == 0 else (mini(6, spares.size()) if round % 4 == 3 else rng.randi_range(1, mini(4, spares.size())))
		var pool := changeable.duplicate()
		for i in count:
			var pick: StringName = pool.pop_at(rng.randi() % pool.size())
			Bindings.set_input(pick, _event_key(spares[i] as Key))
			chosen_subset.append(pick)
		page.keys.refresh()
		await process_frame
		await process_frame
		var wrong := _check_resets_and_positions(page, chosen_subset, baseline, win)
		if wrong != "":
			return "%s (round %d, win %s)" % [wrong, round, win]
		if not chosen_subset.is_empty():
			# Reset one row by keyboard Enter and confirm focus returns to its Key button.
			var one: StringName = chosen_subset.pop_back()
			var rbtn: Button = page.keys.find_child("Reset_" + String(one), true, false)
			rbtn.grab_focus()
			await _tap(Bindings._inputs(&"ui_accept")[0] as Key)
			await process_frame
			if rbtn.visible or root.gui_get_focus_owner() != page.keys.find_child("Key_" + String(one), true, false):
				return "resetting %s did not hide button or return focus" % one
			wrong = _check_resets_and_positions(page, chosen_subset, baseline, win)
			if wrong != "":
				return "%s after row reset" % wrong
		if not chosen_subset.is_empty():
			# ResetAll resets remaining keys and passes focus to first_focus().
			var reset_all: Button = page.find_child("ResetAll", true, false)
			reset_all.grab_focus()
			await _tap(Bindings._inputs(&"ui_accept")[0] as Key)
			await process_frame
			if not reset_all.disabled or root.gui_get_focus_owner() != page.keys.first_focus():
				return "ResetAll did not disable or return focus to first row"
			wrong = _check_resets_and_positions(page, [], baseline, win)
			if wrong != "":
				return "%s after ResetAll" % wrong

	# Leaf scoping: ResetAll on 画面と音 leaves keys changed; ResetAll on 操作 leaves graphics changed.
	root.size = Driver.game_window()
	await process_frame
	Bindings.set_input(&"bag", _event_key(spares[0] as Key))
	page.keys.refresh()
	await _hit(page.find_child("LeafGraphics", true, false))
	await _hit(page.find_child("resolution0", true, false))
	await _hit(page.find_child("ResetAll", true, false))
	if page.graphics.choices.resolution != Graphics.DEFAULTS.resolution or KeyNames.of(&"bag") != KeyNames.name_of(_event_key(spares[0] as Key)):
		return "ResetAll on graphics leaf affected keys"
	await _hit(page.find_child("resolution0", true, false))
	await _hit(page.find_child("LeafKeys", true, false))
	await _hit(page.find_child("ResetAll", true, false))
	if page.graphics.choices.resolution != 0 or KeyNames.of(&"bag") != "Tab":
		return "ResetAll on keys leaf affected graphics"
	page.graphics.reset()

	# Save failure (Bindings.saved == false) is shown on screen, then clears once writable again.
	var blocker := _dir.get_current_dir().path_join("not_a_dir")
	var f := FileAccess.open(blocker, FileAccess.WRITE)
	f.store_string("block")
	f.close()
	Bindings.path = blocker.path_join("keys.cfg")
	await _begin_wait(page, &"take")
	await _tap_key(spares[0] as Key)
	if Bindings.saved or _notice(page) != "キーの設定を保存できませんでした" or (page._notice as Label).text != "キーの設定を保存できませんでした":
		return "failed write was not shown on screen: saved=%s notice=%s" % [Bindings.saved, _notice(page)]
	Bindings.path = _dir.get_current_dir().path_join("keys.cfg")
	await _hit(page.find_child("ResetAll", true, false))
	if not Bindings.saved or _notice(page) != "":
		return "save-failure notice did not clear after writable save"
	return ""


func _check_resets_and_positions(page: Control, changed: Array, baseline: Dictionary, win: Vector2i) -> String:
	for row: Dictionary in Bindings.rows():
		if row.fixed:
			continue
		var rbtn: Button = page.keys.find_child("Reset_" + String(row.action), true, false)
		if rbtn.visible != (row.action in changed):
			return "Reset_%s visible=%s expected=%s" % [row.action, rbtn.visible, row.action in changed]
	var reset_all: Button = page.find_child("ResetAll", true, false)
	if reset_all.disabled != changed.is_empty():
		return "ResetAll disabled=%s expected=%s" % [reset_all.disabled, changed.is_empty()]
	var key_id := str(win)
	var list: Control = page.keys.find_child("KeyRows", true, false)
	var list_origin := list.get_global_rect().position
	var rects := {}
	for part: Control in page.keys.find_children("*", "Control", true, false):
		if not part.is_visible_in_tree() or part.name.begins_with("Reset_"):
			continue
		var rect := part.get_global_rect()
		if part == list:
			rects[page.keys.get_path_to(part)] = Rect2(Vector2(rect.position.x, 0.0), rect.size)
		elif list.is_ancestor_of(part):
			rects[page.keys.get_path_to(part)] = Rect2(rect.position - list_origin, rect.size)
		else:
			rects[page.keys.get_path_to(part)] = rect
	if not baseline.has(key_id):
		baseline[key_id] = rects
		return ""
	for path: NodePath in baseline[key_id]:
		if rects.has(path) and not (baseline[key_id][path] as Rect2).is_equal_approx(rects[path]):
			return "%s shifted from %s to %s" % [path, baseline[key_id][path], rects[path]]
	return ""


## 6. Restarting the game restores all changes made through the screen, including keypad, wheel,
## mouse button and swapped actions, and updates live hints from the start.
func _restart_keeps_choices() -> String:
	Bindings.reset_all()
	var spares := _spare_keys()
	var page := await _open_keys_on_title()
	await _begin_wait(page, &"bag")
	await _tap_key(spares[0] as Key)
	await _begin_wait(page, &"take")
	await _tap_key(KEY_X)
	await _hit(page.keys.clash.find_child("Swap", true, false))
	await _begin_wait(page, &"explore_zoom_in")
	await _click_mouse(MOUSE_BUTTON_WHEEL_LEFT)
	await _begin_wait(page, &"explore_pan")
	await _click_mouse(MOUSE_BUTTON_XBUTTON1)
	await _begin_wait(page, &"wake")
	await _tap_key(KEY_KP_5)
	var expected := _state()

	# Simulate fresh start on Title and inspect controls leaf.
	await _leave()
	InputMap.load_from_project_settings()
	Bindings._first = {}
	var page2 := await _open_keys_on_title()
	if _state() != expected:
		return "restart did not restore key bindings"
	if (page2.keys.find_child("Key_wake", true, false) as Button).text != "テンキーの 5":
		return "restarted wake row shows %s" % (page2.keys.find_child("Key_wake", true, false) as Button).text
	if not (page2.keys.find_child("Key_explore_zoom_in", true, false) as Button).text.contains("ホイール左"):
		return "restarted zoom row lost wheel choice"
	for changed_action: StringName in [&"bag", &"take", &"take_next", &"explore_zoom_in", &"explore_pan", &"wake"]:
		if not (page2.keys.find_child("Reset_" + String(changed_action), true, false) as Button).visible:
			return "restarted %s missing 戻す button" % changed_action
	# Also verify live journey HUD hints after restart.
	await _hit(page2.find_child("Close", true, false))
	await _hit(current_scene.find_child("New", true, false))
	await _hit(current_scene.find_child("Usual", true, false))
	if not await _until(Driver.SCENE):
		return "restarted journey failed to open"
	if not current_scene.pickup.text.contains(KeyNames.of(&"bag")):
		return "restarted journey HUD hint missing rebound bag key: " + current_scene.pickup.text
	Bindings.reset_all()
	return ""


## 7. Layout stays inside the frame without overlap across generated window sizes, on both leaves,
## scrolled groups, and with the clash dialog open.
func _layout_across_windows() -> String:
	Bindings.reset_all()
	var spares := _spare_keys()
	var page := await _open_keys_on_title()
	Bindings.set_input(&"bag", _event_key(spares[0] as Key))
	Bindings.set_input(&"explore_move_forward", _event_key(spares[1] as Key))
	page.keys.refresh()
	var sizes := [
		Vector2i(420, 360), Vector2i(420, 600), Vector2i(560, 700),
		Vector2i(800, 450), Vector2i(1024, 640), Driver.game_window(), Vector2i(1793, 800),
	]
	var group_bar: HBoxContainer = page.keys.find_child("KeyGroups", true, false)
	for win: Vector2i in sizes:
		root.size = win
		await process_frame
		await process_frame
		var wrong := _check_keys_layout(page, win == Driver.game_window())
		if wrong != "":
			return "%s at %s" % [wrong, win]
		# Jump through every group tab and verify active scrolling keeps everything inside bounds.
		for i in group_bar.get_child_count():
			await _hit(group_bar.get_child(i) as Button)
			await process_frame
			wrong = _check_keys_layout(page, false)
			if wrong != "":
				return "%s at %s group %d" % [wrong, win, i]
		# Clash dialog fits inside viewport without overlap.
		await _begin_wait(page, &"take")
		await _tap_key(KEY_X)
		await process_frame
		wrong = _check_clash_layout(page.keys.clash)
		if wrong != "":
			return "%s at %s" % [wrong, win]
		await _hit(page.keys.clash.find_child("Cancel", true, false))
		_windows_checked += 1
	root.size = Driver.game_window()
	Bindings.reset_all()
	return ""


func _check_keys_layout(page: Control, check_default_fit: bool) -> String:
	var panel: PanelContainer = page._panel
	var frame := panel.get_global_rect()
	var vp := page.get_viewport_rect()
	if not vp.encloses(frame) or (frame.get_center() - vp.get_center()).length() > 1.5:
		return "panel %s escapes or uncentered in %s" % [frame, vp]
	var style := panel.get_theme_stylebox("panel")
	var inside := Rect2(frame.position + style.get_offset(), frame.size - style.get_minimum_size()).grow(0.5)
	var scroll: ScrollContainer = page.keys.find_child("KeyScroll", true, false)
	# Controls outside the scroll must lie inside the stele frame and not overlap each other or the scroll box.
	var outer: Array[Control] = [scroll]
	for part: Control in page.find_children("*", "Control", true, false):
		if part == scroll or scroll.is_ancestor_of(part) or page.keys.clash.is_ancestor_of(part) or part == page.keys.clash:
			continue
		if (part is Label or part is BaseButton) and part.is_visible_in_tree():
			outer.append(part)
	for i in outer.size():
		var rect := outer[i].get_global_rect()
		if not inside.encloses(rect):
			return "outer %s at %s leaves %s" % [outer[i].name, rect, inside]
		for j in i:
			if rect.intersects(outer[j].get_global_rect()):
				return "outer %s overlaps %s" % [outer[i].name, outer[j].name]
	# Inside the scroll: every row stays within scroll width, columns align across all rows, no overlap.
	var list: VBoxContainer = page.keys.find_child("KeyRows", true, false)
	var scroll_rect := scroll.get_global_rect()
	var list_rect := list.get_global_rect()
	if list_rect.position.x < scroll_rect.position.x - 0.5 or list_rect.end.x > scroll_rect.end.x + 0.5:
		return "KeyRows horizontal bounds %s exceed scroll %s" % [list_rect, scroll_rect]
	var prev_end_y := -INF
	var col_edges: Array = []
	for child: Control in list.get_children():
		if not child.visible:
			continue
		var r := child.get_global_rect()
		if r.position.y < prev_end_y - 0.5:
			return "%s overlaps previous row vertically (%s < %s)" % [child.name, r.position.y, prev_end_y]
		prev_end_y = r.end.y
		if not child.name.begins_with("Row_"):
			continue
		var prev_x := -INF
		for c in child.get_child_count():
			var cell: Control = child.get_child(c)
			var cr := cell.get_global_rect()
			if cr.position.x < prev_x - 0.5 or cr.end.x > list_rect.end.x + 0.5:
				return "%s col %d at %s overlaps or overflows %s" % [child.name, c, cr, list_rect]
			prev_x = cr.end.x
			var edge := Vector2(cr.position.x, cr.end.x)
			if col_edges.size() <= c:
				col_edges.append(edge)
			elif not (col_edges[c] as Vector2).is_equal_approx(edge):
				return "%s col %d misaligned: %s vs %s" % [child.name, c, edge, col_edges[c]]
		if check_default_fit:
			var caption: Label = child.get_child(0)
			var cap_w := caption.get_theme_font("font").get_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.get_theme_font_size("font_size")).x
			if cap_w > caption.size.x + 1.0:
				return "%s label '%s' (%.1fpx) overflows (%.1fpx)" % [child.name, caption.text, cap_w, caption.size.x]
			var btn: Button = child.get_child(1)
			var font := btn.get_theme_font("font")
			var fsize := btn.get_theme_font_size("font_size")
			var sb := btn.get_theme_stylebox("normal")
			var avail := btn.size.x - sb.get_margin(SIDE_LEFT) - sb.get_margin(SIDE_RIGHT)
			var needed := font.get_string_size(btn.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
			if needed > avail + 1.0:
				return "%s key text '%s' (%.1fpx) overflows button (%.1fpx)" % [child.name, btn.text, needed, avail]
	return ""


func _check_clash_layout(clash: Control) -> String:
	var panel: PanelContainer = clash._panel
	var frame := panel.get_global_rect()
	var vp := clash.get_viewport_rect()
	if not vp.encloses(frame) or (frame.get_center() - vp.get_center()).length() > 1.5:
		return "clash panel %s escapes or uncentered in %s" % [frame, vp]
	var style := panel.get_theme_stylebox("panel")
	var inside := Rect2(frame.position + style.get_offset(), frame.size - style.get_minimum_size()).grow(0.5)
	var parts: Array[Control] = []
	for part: Control in clash.find_children("*", "Control", true, false):
		if not part.is_visible_in_tree():
			continue
		if part is BaseButton:
			parts.append(part)
		elif part is Label:
			var parent := part.get_parent()
			var inside_btn := false
			while parent != null and parent != clash:
				if parent is BaseButton:
					inside_btn = true
					if not (parent as Control).get_global_rect().grow(0.5).encloses(part.get_global_rect()):
						return "clash label %s leaves button %s" % [part.name, parent.name]
					break
				parent = parent.get_parent()
			if not inside_btn:
				parts.append(part)
	for i in parts.size():
		var rect := parts[i].get_global_rect()
		if not inside.encloses(rect):
			return "clash %s at %s leaves %s" % [parts[i].name, rect, inside]
		for j in i:
			if rect.intersects(parts[j].get_global_rect()):
				return "clash %s overlaps %s" % [parts[i].name, parts[j].name]
	return ""


static func _event_key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.physical_keycode = code
	key.keycode = code
	key.pressed = true
	return key


static func _all_bindable_keys() -> Array[int]:
	var out: Array[int] = []
	for code in range(32, 127):
		if Bindings._exists(code) and Bindings._refusal(&"hotbar_1", code) == "":
			out.append(code)
	# Valid Godot KEY_SPECIAL blocks (escape..KP_9, skipping undefined codepoint holes).
	for span: Array in [[KEY_ESCAPE, KEY_F35], [KEY_KP_MULTIPLY, KEY_KP_9], [KEY_BACK, KEY_VOLUMEUP], [KEY_MEDIAPLAY, KEY_LAUNCHF], [KEY_GLOBE, KEY_JIS_KANA]]:
		for code in range(span[0], span[1] + 1):
			if Bindings._exists(code) and Bindings._refusal(&"hotbar_1", code) == "":
				out.append(code)
	return out


func _assert_global_invariants(page: Control, tag: String) -> String:
	if page.keys.waiting != &"" or page.keys.clash.visible:
		return "%s: left waiting=%s clash=%s" % [tag, page.keys.waiting, page.keys.clash.visible]
	var rows := Bindings.rows()
	if rows.size() != Actions.TABLE.size():
		return "%s: rows size %d != %d" % [tag, rows.size(), Actions.TABLE.size()]
	for row: Dictionary in rows:
		var action: StringName = row.action
		if row.keys.is_empty() or Bindings._inputs(action).is_empty():
			return "%s: %s has no key" % [tag, action]
		if not row.clashes.is_empty():
			return "%s: %s clashes with %s" % [tag, action, row.clashes]
		var btn: Button = page.keys.find_child("Key_" + String(action), true, false)
		if btn.text != " / ".join(row.keys):
			return "%s: UI text mismatch on %s: '%s' vs '%s'" % [tag, action, btn.text, " / ".join(row.keys)]
		if not row.fixed:
			var rbtn: Button = page.keys.find_child("Reset_" + String(action), true, false)
			if rbtn.visible != row.changed:
				return "%s: Reset_%s visible=%s != changed=%s" % [tag, action, rbtn.visible, row.changed]
	# Up, down, confirm and back must each be reachable by a distinct keyboard key.
	var nav := [&"ui_up", &"ui_down", &"ui_accept", &"ui_cancel"]
	var nav_codes := {}
	for action: StringName in nav:
		var codes: Array = Bindings._inputs(action).filter(func(c: int) -> bool: return c > 0)
		if codes.is_empty():
			return "%s: %s has no keyboard key" % [tag, action]
		var ok := false
		for code: int in codes:
			if _event_key(code as Key).is_action_pressed(action):
				ok = true
			if nav_codes.has(code):
				return "%s: %s and %s share key %d" % [tag, action, nav_codes[code], code]
			nav_codes[code] = action
		if not ok:
			return "%s: %s does not respond to its own key" % [tag, action]
	return ""


## 8. Generated sequences (choose, answer clash, 戻す one row, reset all, spoil file, restart) and
## deterministic regression checks for reset clash, wheel changed flag, Shift clash label, pan gesture
## while waiting, and _swallow echo/release absorption.
func _generated_sequences_stay_valid() -> String:
	Bindings.reset_all()
	var page := await _open_keys_on_title()
	var spares := _spare_keys()

	# (a) Deterministic reset-makes-clash: ui_up -> B, ui_accept -> Up, then 戻す on ui_up must ask clash.
	var spare_b: Key = spares[0] as Key
	await _begin_wait(page, &"ui_up")
	await _tap_key(spare_b)
	await _begin_wait(page, &"ui_accept")
	await _tap_key(KEY_UP)
	if page.keys.clash.visible:
		return "ui_accept -> freed Up unexpectedly clashed"
	var before_reset_clash := _state()
	var reset_up: Button = page.keys.find_child("Reset_ui_up", true, false)
	reset_up.pressed.emit()
	await process_frame
	if not page.keys.clash.visible:
		return "戻す on ui_up silently clashed with ui_accept without asking"
	if not _said_on(page.keys.clash).contains(Actions.called(&"ui_accept")):
		return "reset clash dialog did not name ui_accept: " + _said_on(page.keys.clash)
	await _hit(page.keys.clash.find_child("Cancel", true, false))
	if _state() != before_reset_clash:
		return "cancelling reset clash still changed bindings"
	reset_up.pressed.emit()
	await process_frame
	await _hit(page.keys.clash.find_child("Swap", true, false))
	var inv_err := _assert_global_invariants(page, "after reset swap on ui_up")
	if inv_err != "":
		return inv_err
	if KeyNames.of(&"ui_up") != "↑" or KeyNames.of(&"ui_accept") == "↑":
		return "reset swap left ui_up=%s ui_accept=%s" % [KeyNames.of(&"ui_up"), KeyNames.of(&"ui_accept")]
	Bindings.reset_all()
	page.keys.refresh()

	# (b) wheel-row-stays-changed: zoom_in -> spare -> '=' clears changed and hides 戻す.
	await _begin_wait(page, &"explore_zoom_in")
	await _tap_key(spares[0] as Key)
	await _begin_wait(page, &"explore_zoom_in")
	await _tap_key(KEY_EQUAL)
	if (page.keys.find_child("Reset_explore_zoom_in", true, false) as Button).visible \
			or not (page.find_child("ResetAll", true, false) as Button).disabled:
		return "explore_zoom_in stayed marked changed after rebinding back to default '='"

	# (c) clash-names-shift: holding Shift + X must show 'X', not 'Shift+X', in clash dialog.
	await _begin_wait(page, &"take")
	await _tap_key(KEY_X, true)
	if not page.keys.clash.visible:
		return "Shift+X on take did not open clash dialog"
	if _said_on(page.keys.clash).contains("Shift+"):
		return "clash dialog showed Shift+ for key that binds without Shift: " + _said_on(page.keys.clash)
	await _hit(page.keys.clash.find_child("Cancel", true, false))

	# (d) pan-while-waiting: InputEventPanGesture over KeyScroll must not scroll while waiting.
	var scroll: ScrollContainer = page.keys.find_child("KeyScroll", true, false)
	scroll.scroll_vertical = 100
	await process_frame
	var scroll_before := scroll.scroll_vertical
	await _begin_wait(page, &"take")
	var pan := InputEventPanGesture.new()
	pan.position = scroll.get_global_rect().get_center()
	pan.delta = Vector2(0, 6.0)
	root.push_input(pan, true)
	await process_frame
	if scroll.scroll_vertical != scroll_before or page.keys.waiting != &"take":
		return "pan gesture scrolled list while waiting: %d -> %d" % [scroll_before, scroll.scroll_vertical]
	await _tap(KEY_ESCAPE)

	# (e) _swallow must absorb echoes of the bound/clashing key so GUI focus and clash choice do not jump.
	var wake_btn: Button = page.keys.find_child("Key_wake", true, false)
	wake_btn.grab_focus()
	await process_frame
	await _begin_wait(page, &"wake")
	_push_key(KEY_DOWN, true, false)
	await process_frame
	if KeyNames.of(&"wake") != "↓":
		return "wake did not bind to Down"
	_push_key(KEY_DOWN, true, true)
	_push_key(KEY_DOWN, false, false)
	await process_frame
	if root.gui_get_focus_owner() != wake_btn:
		return "echo of bound Down key leaked past _swallow and moved focus to %s" % root.gui_get_focus_owner()
	Bindings.reset_all()
	page.keys.refresh()
	await _begin_wait(page, &"take")
	_push_key(KEY_DOWN, true, false)
	await process_frame
	if not page.keys.clash.visible or page.keys.clash._at != 0:
		return "Down on take did not open clash on option 0"
	_push_key(KEY_DOWN, true, true)
	_push_key(KEY_DOWN, false, false)
	await process_frame
	if page.keys.clash._at != 0:
		return "echo of clashing Down key leaked past _swallow and moved clash choice to %d" % page.keys.clash._at
	await _hit(page.keys.clash.find_child("Cancel", true, false))

	# (f) 3 seeded generated sequences of 80 steps each: choose, clash swap/cancel, 戻す, reset all, spoil+restart, restart.
	var actions := Actions.TABLE.keys()
	var key_pool: Array = spares.slice(0, mini(12, spares.size())) + [KEY_UP, KEY_DOWN, KEY_TAB, KEY_G, KEY_X, KEY_R, KEY_K, KEY_ENTER, KEY_SHIFT, KEY_ESCAPE, KEY_KP_1, KEY_KP_ENTER, KEY_BACKSPACE]
	var btn_pool := [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_XBUTTON1, MOUSE_BUTTON_XBUTTON2]
	var wheel_pool := [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]
	for seed_val: int in [2841, 2842, 2843]:
		Bindings.reset_all()
		page.keys.refresh()
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val
		for step in 80:
			var roll := rng.randf()
			var step_tag := "seed %d step %d" % [seed_val, step]
			if roll < 0.62:
				var action: StringName = actions[rng.randi() % actions.size()]
				await _begin_wait(page, action)
				if page.keys.waiting != &"":
					if Actions.goes_on(action, Actions.BUTTONS) and rng.randf() < 0.85:
						await _click_mouse(btn_pool[rng.randi() % btn_pool.size()])
					elif Actions.goes_on(action, "wheel") and rng.randf() < 0.45:
						await _click_mouse(wheel_pool[rng.randi() % wheel_pool.size()])
					else:
						var code: Key = key_pool[rng.randi() % key_pool.size()] as Key
						await _tap_key(code, rng.randf() < 0.15)
					if page.keys.clash.visible:
						if _said_on(page.keys.clash).contains("Shift+"):
							return "%s: clash dialog leaked Shift+: %s" % [step_tag, _said_on(page.keys.clash)]
						var choice := "Swap" if rng.randf() < 0.7 else "Cancel"
						await _hit(page.keys.clash.find_child(choice, true, false))
			elif roll < 0.82:
				var changed_rows := Bindings.rows().filter(func(r: Dictionary) -> bool: return r.changed and not r.fixed)
				if not changed_rows.is_empty():
					var target: StringName = changed_rows[rng.randi() % changed_rows.size()].action
					var rbtn: Button = page.keys.find_child("Reset_" + String(target), true, false)
					rbtn.pressed.emit()
					await process_frame
					if page.keys.clash.visible:
						var choice := "Swap" if rng.randf() < 0.75 else "Cancel"
						await _hit(page.keys.clash.find_child(choice, true, false))
			elif roll < 0.88:
				var reset_all: Button = page.find_child("ResetAll", true, false)
				if not reset_all.disabled:
					reset_all.pressed.emit()
					await process_frame
			elif roll < 0.94:
				# Clean restart must keep exact bindings.
				var before_restart := _state()
				await _leave()
				InputMap.load_from_project_settings()
				Bindings._first = {}
				page = await _open_keys_on_title()
				if _state() != before_restart:
					return "%s: clean restart changed bindings" % step_tag
			else:
				# Spoil one line of keys.cfg (or inject a clashing pair) and restart: must never produce clashes.
				var raw := FileAccess.get_file_as_string(Bindings.path) if FileAccess.file_exists(Bindings.path) else "[keys]\n"
				var lines := Array(raw.split("\n"))
				if rng.randf() < 0.5 and lines.size() > 2:
					var victim := rng.randi_range(1, lines.size() - 1)
					if lines[victim].contains("="):
						lines[victim] = lines[victim].get_slice("=", 0) + "=[1-2 3]"
				else:
					lines.append("take=[%d]" % KEY_TAB)
					lines.append("bag=[1-2 3]")
				var f := FileAccess.open(Bindings.path, FileAccess.WRITE)
				f.store_string("\n".join(lines))
				f.close()
				await _leave()
				InputMap.load_from_project_settings()
				Bindings._first = {}
				page = await _open_keys_on_title()
			var err := _assert_global_invariants(page, step_tag)
			if err != "":
				return err
	Bindings.reset_all()
	return ""


## 9. Every bindable key has a distinct, uncut hint in every narrow hint place (Hotbar, Folio tabs,
## Pause/Pickup hints) at gameplay size (1360x820) and smallest supported windows (420x360, 420x600).
func _all_hints_never_cut() -> String:
	Bindings.reset_all()
	var keys := _all_bindable_keys()
	if keys.size() < 100:
		return "too few bindable keys discovered: %d" % keys.size()
	var seen_tight := {}
	for code: int in keys:
		var ev := _event_key(code as Key)
		var tight := KeyNames.name_of(ev, false)
		var full := KeyNames.name_of(ev, true)
		if tight == "" or full == "":
			return "key %d has empty name: tight='%s' full='%s'" % [code, tight, full]
		if seen_tight.has(tight):
			return "keys %d and %d share tight name '%s'" % [seen_tight[tight], code, tight]
		seen_tight[tight] = code
		if OS.get_keycode_string(code).begins_with("Kp "):
			if not full.begins_with("テンキーの "):
				return "keypad %d full name wrong: '%s'" % [code, full]
			if tight.begins_with("テンキーの") or tight.begins_with("Kp "):
				return "keypad %d tight name not shortened for players: '%s'" % [code, tight]

	# Open a real journey with bag visible so Hotbar, BagTab, StatsTab and Pickup HUD are live.
	await _leave()
	var drive := Driver.new(self, WorldPort.begin(WorldPort.SEED).world)
	for i in 4:
		drive.frame()
		await process_frame
	drive.tap(KEY_TAB)
	for i in 3:
		drive.frame()
		await process_frame
	var view := drive.view
	var hotbar: Control = view.inventory.hotbar
	var slot_lbl: Label = hotbar.slots[0].get_child(0).get_node("Number")
	var hot_font := slot_lbl.get_theme_font("font")
	var hot_size := slot_lbl.get_theme_font_size("font_size")
	var bag_tab: Button = view.inventory.book.find_child("BagTab", true, false)
	var stats_tab: Button = view.inventory.book.find_child("StatsTab", true, false)
	var tab_rail: Control = view.inventory.book.find_child("TabRail", true, false)
	var close_btn: Control = view.inventory._tabs.close_button

	# Check EVERY bindable key fits in Hotbar (38px slot badge) and Folio Tab without clipping or overflow.
	for code: int in keys:
		var ev := _event_key(code as Key)
		var tight := KeyNames.name_of(ev, false)
		var hot_w := hot_font.get_string_size(tight, HORIZONTAL_ALIGNMENT_LEFT, -1, hot_size).x
		if hot_w > 38.0 + 0.5:
			await drive.dispose()
			return "key %d ('%s') width %.1fpx overflows 38px hotbar slot" % [code, tight, hot_w]
	# Verify live DOM geometry on representative longest keys + all keypad keys at 1360x820, 420x360, 420x600.
	var probe_keys: Array[int] = [KEY_KP_ENTER, KEY_KP_0, KEY_KP_1, KEY_KP_ADD, KEY_BACKSPACE, KEY_DELETE, KEY_PAGEUP, KEY_INSERT, KEY_MEDIAPLAY, KEY_VOLUMEDOWN, KEY_LAUNCH0, KEY_ASCIITILDE]
	for win: Vector2i in [Driver.game_window(), Vector2i(420, 360), Vector2i(420, 600)]:
		root.size = win
		for i in 2:
			drive.frame()
			await process_frame
		for code: int in probe_keys:
			var ev := _event_key(code as Key)
			Bindings.set_input(&"hotbar_1", ev)
			Bindings.set_input(&"bag", ev)
			Bindings.set_input(&"stats", ev)
			for i in 2:
				drive.frame()
				await process_frame
			var shown := slot_lbl.text
			var needed := hot_font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, hot_size).x
			if needed > slot_lbl.size.x + 1.0:
				await drive.dispose()
				return "hotbar clipped '%s' (%.1fpx > %.1fpx) at %s" % [shown, needed, slot_lbl.size.x, win]
			for tab: Button in [bag_tab, stats_tab]:
				var cap: Control = tab.find_child("Keycap", true, false)
				var face: Control = tab.get_node("Face")
				var tab_rect := tab.get_global_rect().grow(0.5)
				if not tab_rect.encloses(cap.get_global_rect()) or not tab_rect.encloses(face.get_global_rect()):
					await drive.dispose()
					return "%s keycap '%s' overflows tab %s (cap=%s) at %s" % [tab.name, shown, tab.get_global_rect(), cap.get_global_rect(), win]
				if not tab_rail.get_global_rect().grow(0.5).encloses(tab.get_global_rect()):
					await drive.dispose()
					return "%s escapes TabRail at %s" % [tab.name, win]
			if bag_tab.get_global_rect().intersects(stats_tab.get_global_rect()) or stats_tab.get_global_rect().intersects(close_btn.get_global_rect()):
				await drive.dispose()
				return "tabs overlap each other or CloseButton on '%s' at %s" % [shown, win]
			# Also verify Pause menu keycap_slab_button fits its rebound key without clipping.
			Bindings.set_input(&"journey_save", ev)
			var desk := view.get_node("PauseDesk")
			var save_btn: Button = desk._save
			var save_cap: Control = save_btn.find_child("Keycap", true, false)
			if save_cap.get_combined_minimum_size().x + 80.0 > desk.WIDTH:
				await drive.dispose()
				return "pause save keycap '%s' exceeds menu width at %s" % [shown, win]
	root.size = Driver.game_window()
	Bindings.reset_all()
	await drive.dispose()
	return ""


func _sync_tap(code: Key) -> void:
	_push_key(code, true)
	_push_key(code, false)


## 10. Across ALL bindable keys and every menu operation (up, down, left, right, confirm, back):
## focus-stepping keys are refused for confirm, every accepted assignment keeps Title and Settings
## operable by keyboard alone (including after restart), and broken/dropped keys.cfg notices show once.
func _menu_keys_always_work_and_notices_once() -> String:
	Bindings.reset_all()
	await _open()
	var keys := _all_bindable_keys()
	var page: Control = current_scene.settings
	var new_btn: Button = current_scene.find_child("New", true, false)
	var set_btn: Button = current_scene.find_child("Settings", true, false)

	# 1. ui_down & ui_up over ALL bindable keys on laid-out Title buttons (including Space/Enter/KpEnter).
	for code: int in keys:
		for pair: Array in [[&"ui_down", new_btn, set_btn], [&"ui_up", set_btn, new_btn]]:
			Bindings.reset_all()
			if code in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
				Bindings.swap(&"ui_accept", _event_key(KEY_B))
			if Bindings.swap(pair[0], _event_key(code as Key)) == "":
				(pair[1] as Button).grab_focus()
				_sync_tap(code as Key)
				if root.gui_get_focus_owner() != pair[2]:
					return "Title %s=%d (%s) moved to %s instead of %s" % [pair[0], code, OS.get_keycode_string(code), root.gui_get_focus_owner(), (pair[2] as Button).name]

	# 2. ui_cancel (fixed) and ui_accept over ALL bindable keys on Title & Settings.
	var saw_focus_refusal := false
	for code: int in keys:
		if Bindings.swap(&"ui_cancel", _event_key(code as Key)) != "fixed":
			return "ui_cancel accepted key %d" % code
		Bindings.reset_all()
		var r_acc := Bindings.swap(&"ui_accept", _event_key(code as Key))
		if r_acc == "focus":
			saw_focus_refusal = true
		elif r_acc == "":
			var title_set: Button = current_scene.find_child("Settings", true, false)
			title_set.grab_focus()
			_sync_tap(code as Key)
			if not page.visible:
				return "Title Settings button unreachable with ui_accept=%d (%s)" % [code, OS.get_keycode_string(code)]
			var leaf_keys: Button = page.find_child("LeafKeys", true, false)
			leaf_keys.grab_focus()
			_sync_tap(code as Key)
			if not page.keys.visible:
				return "Settings LeafKeys unreachable with ui_accept=%d (%s)" % [code, OS.get_keycode_string(code)]
			var first_row: Button = page.keys.first_focus()
			first_row.grab_focus()
			_sync_tap(code as Key)
			if page.keys.waiting == &"":
				return "KeySettings row unreachable with ui_accept=%d (%s)" % [code, OS.get_keycode_string(code)]
			_sync_tap(KEY_ESCAPE)
			_sync_tap(KEY_ESCAPE)
			if page.visible:
				return "Esc did not close Settings after ui_accept=%d" % code
	if not saw_focus_refusal:
		return "no focus-stepping key was refused for ui_accept"

	# 3. ui_left & ui_right over ALL bindable keys on Settings buttons and Volume HSlider.
	current_scene._settings()
	await process_frame
	var res0: Button = page.find_child("resolution0", true, false)
	var res1: Button = page.find_child("resolution1", true, false)
	var res2: Button = page.find_child("resolution2", true, false)
	var vol: HSlider = page.find_child("Volume", true, false)
	for code: int in keys:
		for dir: Array in [[&"ui_left", res2, 45], [&"ui_right", res0, 55]]:
			Bindings.reset_all()
			if code in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
				Bindings.swap(&"ui_accept", _event_key(KEY_B))
			if Bindings.swap(dir[0], _event_key(code as Key)) == "":
				(dir[1] as Button).grab_focus()
				_sync_tap(code as Key)
				if root.gui_get_focus_owner() != res1:
					return "Settings %s=%d (%s) did not move to resolution1" % [dir[0], code, OS.get_keycode_string(code)]
				page.graphics.choose("volume", 50)
				vol.grab_focus()
				_sync_tap(code as Key)
				if page.graphics.choices.volume != dir[2]:
					return "Volume %s=%d (%s) became %d instead of %d" % [dir[0], code, OS.get_keycode_string(code), page.graphics.choices.volume, dir[2]]
	page.graphics.reset()
	page.close()
	await process_frame

	# Full restart with all 5 changeable menu keys rebound: Title & Settings stay 100% keyboard-operable.
	Bindings.reset_all()
	Bindings.swap(&"ui_up", _event_key(KEY_I))
	Bindings.swap(&"ui_down", _event_key(KEY_O))
	Bindings.swap(&"ui_left", _event_key(KEY_H))
	Bindings.swap(&"ui_right", _event_key(KEY_L))
	Bindings.swap(&"ui_accept", _event_key(KEY_B))
	await _leave()
	InputMap.load_from_project_settings()
	Bindings._first = {}
	await _open()
	page = current_scene.settings
	await _tap(KEY_O)
	await _tap(KEY_B)
	if not page.visible:
		return "after restart, rebound down+accept did not open Settings"
	await _tap(KEY_H)
	await _tap(KEY_B)
	if page.graphics.choices.resolution != 1:
		return "after restart, rebound left+accept did not choose 75%"
	await _tap(KEY_L)
	await _tap(KEY_B)
	if page.graphics.choices.resolution != 2:
		return "after restart, rebound right+accept did not restore 100%"
	page.find_child("LeafKeys", true, false).grab_focus()
	await _tap(KEY_B)
	if not page.keys.visible:
		return "after restart, rebound accept did not open LeafKeys"
	page.keys.first_focus().grab_focus()
	await _tap(KEY_O)
	var second := root.gui_get_focus_owner()
	if second == null or second == page.keys.first_focus():
		return "after restart, rebound down did not move in KeySettings"
	await _tap(KEY_I)
	if root.gui_get_focus_owner() != page.keys.first_focus():
		return "after restart, rebound up did not return to first row"
	await _tap(KEY_B)
	if page.keys.waiting == &"":
		return "after restart, rebound accept did not start waiting on row"
	await _tap(KEY_ESCAPE)
	if page.keys.waiting != &"" or not page.visible:
		return "after restart, Esc did not cancel waiting alone"
	await _tap(KEY_ESCAPE)
	if page.visible:
		return "after restart, Esc did not close Settings"

	# Broken keys.cfg (ui_accept=[Tab] + bag=[1-2 3]): rejected cleanly, keyboard still works,
	# and startup notice is shown ONCE when opening 操作 (not on leaf 0, not repeated on reopen).
	var f := FileAccess.open(Bindings.path, FileAccess.WRITE)
	f.store_string("[keys]\n\nui_accept=[%d]\nbag=[1-2 3]\n" % KEY_TAB)
	f.close()
	await _leave()
	InputMap.load_from_project_settings()
	Bindings._first = {}
	await _open()
	page = current_scene.settings
	await _tap(KEY_DOWN)
	await _tap(KEY_ENTER)
	if not page.visible:
		return "ui_accept=[Tab] in keys.cfg broke keyboard confirmation on Title"
	if Bindings.startup_notice == "":
		return "opening leaf 0 consumed startup_notice before player saw 操作"
	await _hit(page.find_child("LeafKeys", true, false))
	await process_frame
	var shown_notice: String = (page._notice as Label).text
	if not shown_notice.contains(Actions.called(&"ui_accept")) or not shown_notice.contains(Actions.called(&"bag")):
		return "dropped-line notice did not name ui_accept and bag: '%s'" % shown_notice
	if Bindings.startup_notice != "":
		return "Bindings.startup_notice was not cleared after showing once"
	await _tap(KEY_ESCAPE)
	await _tap(KEY_ENTER)
	await _hit(page.find_child("LeafKeys", true, false))
	await process_frame
	if (page._notice as Label).text != "":
		return "startup notice repeated on second open of 操作: '%s'" % (page._notice as Label).text
	await _tap(KEY_ESCAPE)
	Bindings.reset_all()
	return ""


## 11. Open LeafKeys updates font size on resize (fit -> refresh) and row text/reset on external
## key changes (KeyNames.follow -> keys.refresh); truncated writes surface notices on both leaves.
func _open_page_live_updates() -> String:
	Bindings.reset_all()
	var page := await _open_keys_on_title()
	var take_btn: Button = page.keys.find_child("Key_take", true, false)
	var bag_btn: Button = page.keys.find_child("Key_bag", true, false)
	var bag_reset: Button = page.keys.find_child("Reset_bag", true, false)
	var prev_mode := root.content_scale_mode
	var init_font := take_btn.get_theme_font_size("font_size")
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(420, 360)
	await process_frame
	await process_frame
	var compact_font := take_btn.get_theme_font_size("font_size")
	root.content_scale_mode = prev_mode
	root.size = Driver.game_window()
	await process_frame
	await process_frame
	if init_font != 14 or compact_font != 12 or take_btn.get_theme_font_size("font_size") != 14:
		return "open LeafKeys font sizes wrong across resize: %d -> %d -> %d" % [init_font, compact_font, take_btn.get_theme_font_size("font_size")]
	Bindings.swap(&"bag", _event_key(KEY_I))
	if bag_btn.text != "I" or not bag_reset.visible:
		return "external rebind did not update open LeafKeys: text='%s' reset=%s" % [bag_btn.text, bag_reset.visible]
	Bindings.reset_all()
	if bag_btn.text != "Tab" or bag_reset.visible:
		return "external reset_all did not update open LeafKeys: text='%s' reset=%s" % [bag_btn.text, bag_reset.visible]
	WholeFile.writer = func(tmp: String, _bytes: PackedByteArray) -> bool:
		FileAccess.open(tmp, FileAccess.WRITE).close()
		return true
	await _begin_wait(page, &"take")
	await _tap_key(KEY_B)
	var keys_bad := Bindings.saved or (page._notice as Label).text != "キーの設定を保存できませんでした"
	await _hit(page.find_child("LeafGraphics", true, false))
	await _hit(page.find_child("resolution0", true, false))
	var gfx_bad: bool = page.graphics.saved or (page._notice as Label).text != "設定を保存できませんでした"
	WholeFile.writer = WholeFile._write_closed
	page.graphics.reset()
	Bindings.reset_all()
	return "truncated write notice missing: keys_bad=%s gfx_bad=%s" % [keys_bad, gfx_bad] if keys_bad or gfx_bad else ""
