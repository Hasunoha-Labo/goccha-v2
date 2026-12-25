extends VBoxContainer
## The controls leaf of the settings screen: every action from Bindings.rows(), grouped as given,
## changed in place with clash swap/cancel, refusal wording, and per-row or all reset.

signal state_changed

const Actions := preload("res://explore/ui/actions.gd")
const Bindings := preload("res://explore/ui/bindings.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Question := preload("res://explore/ui/question.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")

const ROW_HEIGHT := 36.0
const RESET := Vector2(64, 36)
const RESET_PAD := Vector4i(8, 4, 8, 8)
const REFUSALS := {
	"system": "システムが使うキーは割り当てられません",
	"held": "このキーは押したまま使う操作にだけ割り当てられます",
	"focus": "項目の移動に使うキーは「決める」に割り当てられません",
	"clash": "入れ替えると別の操作と重なるため変更できません",
}

var clash := Question.new()
var waiting: StringName = &""
var any_changed := false
var notice_text := ""
var notice_color := UiStyle.WHEAT
var _groups_bar: HBoxContainer
var _scroll: ScrollContainer
var _list: VBoxContainer
var _groups := {}
var _rows := {}
var _active_group := ""
var _swallow := 0
var _built := false
var _compact := false
var _boxes := {}
var _font_size := 14


func _init() -> void:
	name = "KeySettings"
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	_groups_bar = UiStyle.hbox(self, 4)
	_groups_bar.name = "KeyGroups"
	_groups_bar.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll = UiStyle.v_scroll(0.0, 418.0)
	_scroll.name = "KeyScroll"
	_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.follow_focus = true
	_scroll.get_v_scroll_bar().value_changed.connect(_sync_group_from_scroll)
	add_child(_scroll)
	_list = UiStyle.vbox(_scroll, 4)
	_list.name = "KeyRows"
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	var rule := UiStyle.vbox(self, 0)
	for bar: Array in [[Color("17100c"), 2], [Color("4b3527"), 1]]:
		var line := ColorRect.new()
		line.mouse_filter = MOUSE_FILTER_IGNORE
		line.color = bar[0]
		line.custom_minimum_size.y = bar[1]
		rule.add_child(line)
	clash.name = "KeyClash"
	clash.answered.connect(_on_clash_answered)


func _build() -> void:
	if _built:
		return
	_built = true
	Bindings.start()
	_boxes = {
		"idle": [
			Widgets.compact_slab_box("btn_slab_stone"),
			Widgets.compact_slab_box("btn_slab_stone_hover"),
			Widgets.compact_slab_box("btn_slab_pressed"),
		],
		"waiting": [
			Widgets.compact_slab_box("btn_slab_brass"),
			Widgets.compact_slab_box("btn_slab_brass", Vector4i(-1, -1, -1, -1), Color(1.1, 1.1, 1.1, 1.0)),
			Widgets.compact_slab_box("btn_slab_brass", Vector4i(-1, -1, -1, -1), Color(0.92, 0.92, 0.92, 1.0)),
		],
		"disabled": Widgets.compact_slab_box("btn_slab_disabled"),
		"reset": [
			Widgets.frame_box("slab_wood", RESET_PAD, Color.WHITE),
			Widgets.frame_box("slab_wood", RESET_PAD, Color(1.12, 1.12, 1.12)),
			Widgets.frame_box("slab_wood", RESET_PAD, Color(0.92, 0.92, 0.92)),
		],
	}
	var grouped := {}
	for row: Dictionary in Bindings.rows():
		grouped.get_or_add(row.group, []).append(row)
	var ring := UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2)
	var index := 0
	for group: String in grouped:
		var tab := _focusable(UiStyle.button(group, _jump_to.bind(group)), ring, 28.0)
		tab.name = "Group%d" % index
		_groups_bar.add_child(tab)
		var heading := MarginContainer.new()
		heading.size_flags_horizontal = SIZE_EXPAND_FILL
		heading.add_theme_constant_override("margin_top", 8 if index > 0 else 0)
		heading.add_theme_constant_override("margin_bottom", 2)
		heading.add_child(Widgets.section_heading(group))
		_list.add_child(heading)
		for row: Dictionary in grouped[group]:
			_add_row(row, group, ring)
		_groups[group] = {"tab": tab, "heading": heading, "first": _rows[grouped[group][0].action].button}
		index += 1
	if not _groups.is_empty():
		_set_active_group(_groups.keys()[0])


func fit(viewport_size: Vector2) -> void:
	_scroll.custom_minimum_size.y = clampf(minf(686.0, viewport_size.y - 32.0) - 268.0, 160.0, 418.0)
	var compact := viewport_size.x < 480.0
	if compact != _compact:
		_compact = compact
		if _built and visible:
			refresh()


func first_focus() -> Control:
	_build()
	return _rows.values()[0].button if not _rows.is_empty() else null


func cancel() -> void:
	var had := waiting != &"" or _swallow != 0 or clash.visible or notice_text != ""
	waiting = &""
	_swallow = 0
	clash.hide()
	notice_text = ""
	notice_color = UiStyle.WHEAT
	if _built and had:
		refresh()


func reset_all() -> void:
	waiting = &""
	clash.hide()
	notice_text = ""
	Bindings.reset_all()
	if _built:
		refresh()


func _add_row(row: Dictionary, group: String, ring: StyleBox) -> void:
	var action: StringName = row.action
	var line := UiStyle.hbox(_list, 10)
	line.name = "Row_" + String(action)
	line.size_flags_horizontal = SIZE_EXPAND_FILL
	var label := UiStyle.clipped_label(row.label, UiStyle.STONE_LIGHT if row.fixed else UiStyle.PARCHMENT, 14, true)
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.size_flags_stretch_ratio = 0.78
	label.custom_minimum_size.y = ROW_HEIGHT
	line.add_child(label)
	var key_btn := _focusable(UiStyle.button("", _on_row_pressed.bind(action)), ring, ROW_HEIGHT)
	key_btn.name = "Key_" + String(action)
	key_btn.size_flags_stretch_ratio = 1.45
	key_btn.clip_text = true
	key_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	key_btn.add_theme_font_override("font", UiStyle.bold_font())
	key_btn.add_theme_font_size_override("font_size", _font_size)
	key_btn.add_theme_stylebox_override("disabled", _boxes.disabled)
	key_btn.add_theme_color_override("font_disabled_color", Color("7a6858"))
	if row.fixed:
		key_btn.accessibility_name = row.label + "（変更不可）"
		for state: String in ["normal", "hover", "pressed"]:
			key_btn.add_theme_stylebox_override(state, _boxes.disabled)
		for key: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			key_btn.add_theme_color_override(key, UiStyle.STONE_LIGHT)
	else:
		_style_key_btn(key_btn, false, false)
	key_btn.focus_entered.connect(_set_active_group.bind(group))
	line.add_child(key_btn)
	var place := MarginContainer.new()
	place.custom_minimum_size = RESET
	line.add_child(place)
	var reset_btn: Button = null
	if row.fixed:
		var locked := UiStyle.label("固定", UiStyle.STONE_LIGHT, 12)
		locked.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		locked.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		place.add_child(locked)
	else:
		reset_btn = _focusable(Widgets.slab_button("戻す", "slab_wood", _on_reset_pressed.bind(action), ROW_HEIGHT), ring, ROW_HEIGHT)
		reset_btn.name = "Reset_" + String(action)
		reset_btn.accessibility_name = row.label + "を初期設定に戻す"
		reset_btn.add_theme_font_size_override("font_size", 13)
		var rboxes: Array = _boxes.reset
		reset_btn.add_theme_stylebox_override("normal", rboxes[0])
		reset_btn.add_theme_stylebox_override("hover", rboxes[1])
		reset_btn.add_theme_stylebox_override("pressed", rboxes[2])
		reset_btn.focus_entered.connect(_set_active_group.bind(group))
		place.add_child(reset_btn)
	_rows[action] = {"button": key_btn, "reset": reset_btn, "wait": false, "clash": false}


func _style_key_btn(btn: Button, is_wait: bool, has_clash: bool) -> void:
	var boxes: Array = _boxes.waiting if is_wait else _boxes.idle
	btn.add_theme_stylebox_override("normal", boxes[0])
	btn.add_theme_stylebox_override("hover", boxes[1])
	btn.add_theme_stylebox_override("pressed", boxes[2])
	var fg := Widgets.DARK_INK if is_wait else (UiStyle.FLESH if has_clash else Color("f0ebe0"))
	var fg_hov := Widgets.DARK_INK if is_wait else Color("fff8e2")
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg_hov)
	btn.add_theme_color_override("font_pressed_color", fg_hov)
	btn.add_theme_color_override("font_focus_color", fg)


static func _focusable(btn: Button, ring: StyleBox, height: float) -> Button:
	btn.focus_mode = FOCUS_ALL
	btn.size_flags_horizontal = SIZE_EXPAND_FILL
	btn.custom_minimum_size.y = height
	btn.add_theme_stylebox_override("focus", ring)
	return btn


func refresh() -> void:
	if not _built:
		if not is_node_ready() or not visible:
			return
		_build()
	any_changed = false
	var key_font_size := 12 if _compact else 14
	var font_changed := key_font_size != _font_size
	_font_size = key_font_size
	for row: Dictionary in Bindings.rows():
		if not _rows.has(row.action):
			continue
		var entry: Dictionary = _rows[row.action]
		var btn: Button = entry.button
		var is_wait: bool = waiting == row.action
		var next_text := "%sを押す…" % _kind_word(row.action) if is_wait else " / ".join(row.keys)
		if btn.text != next_text:
			btn.text = next_text
		if font_changed:
			btn.add_theme_font_size_override("font_size", key_font_size)
		if not row.fixed:
			var has_clash: bool = not is_wait and not row.clashes.is_empty()
			if is_wait != entry.wait or has_clash != entry.clash:
				entry.wait = is_wait
				entry.clash = has_clash
				_style_key_btn(btn, is_wait, has_clash)
		var reset_btn: Button = entry.reset
		if reset_btn != null:
			any_changed = any_changed or row.changed
			if not row.changed and reset_btn.has_focus():
				btn.grab_focus(not reset_btn.has_focus(true))
			reset_btn.visible = row.changed
	if not Bindings.saved and waiting == &"" and notice_text == "":
		notice_text = "キーの設定を保存できませんでした"
		notice_color = UiStyle.FLESH
	elif visible and Bindings.startup_notice != "" and waiting == &"" and notice_text == "":
		notice_text = Bindings.startup_notice
		notice_color = UiStyle.FLESH
		Bindings.startup_notice = ""
	state_changed.emit()


func _set_active_group(group: String) -> void:
	if _active_group == group:
		return
	_active_group = group
	for name_key: String in _groups:
		var tab: Button = _groups[name_key].tab
		Widgets.style_text_tab(tab, name_key == group)
		tab.add_theme_font_size_override("font_size", 13)
		tab.add_theme_color_override("font_focus_color", tab.get_theme_color("font_color"))


func _jump_to(group: String) -> void:
	if not _groups.has(group):
		return
	var entry: Dictionary = _groups[group]
	var target_y := int((entry.heading as Control).position.y)
	if (entry.tab as Control).has_focus(true):
		(entry.first as Control).grab_focus()
	_scroll.scroll_vertical = target_y
	_scroll.set_deferred("scroll_vertical", target_y)
	_set_active_group(group)


func _sync_group_from_scroll(_value: float) -> void:
	var top := _scroll.scroll_vertical + 12
	var seen := _active_group
	for group: String in _groups:
		if (_groups[group].heading as Control).position.y <= top:
			seen = group
	if seen != "":
		_set_active_group(seen)


func _on_row_pressed(action: StringName) -> void:
	if action in Actions.FIXED:
		waiting = &""
		_tell(_refusal_words("fixed", action), UiStyle.FLESH)
		return
	waiting = action
	_tell("「%s」の%sを押してください（%s で取り消し）" % [Actions.called(action), _kind_word(action), KeyNames.of(&"ui_cancel")], UiStyle.WHEAT)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_swallow = 0
		if waiting != &"":
			waiting = &""
			_tell("変更を取り消しました", UiStyle.WHEAT)
	elif what == NOTIFICATION_WM_CLOSE_REQUEST:
		cancel()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var code: int = -(event as InputEventMouseButton).button_index if event is InputEventMouseButton \
			else ((event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode) if event is InputEventKey else 0)
	if _swallow != 0 and code == _swallow:
		if not event.is_pressed() or event.is_echo():
			_swallow = 0 if not event.is_pressed() else _swallow
			get_viewport().set_input_as_handled()
			return
		_swallow = 0
	if waiting != &"" and (event is InputEventPanGesture or event is InputEventMagnifyGesture):
		get_viewport().set_input_as_handled()
		return
	if waiting == &"" or not (event is InputEventKey or event is InputEventMouseButton or event is InputEventJoypadButton):
		return
	get_viewport().set_input_as_handled()
	if not event.is_pressed() or event.is_echo():
		return
	_swallow = code
	if event is InputEventKey and code == KEY_ESCAPE and not (event.shift_pressed or event.ctrl_pressed or event.meta_pressed or event.alt_pressed):
		waiting = &""
		_tell("変更を取り消しました", UiStyle.WHEAT)
		return
	_try_assign(waiting, event)


func _on_reset_pressed(action: StringName) -> void:
	waiting = &""
	var taken := Bindings.reset_clashes(action)
	if taken.is_empty():
		var why := Bindings.swap_reset(action)
		_tell(_refusal_words(why, action) if why != "" else "", UiStyle.FLESH if why != "" else UiStyle.WHEAT)
		return
	_tell("", UiStyle.WHEAT)
	clash.ask("キーが重なっています", [
		["変える操作", "%s → %s" % [Actions.called(action), " / ".join(Bindings.default_keys(action))]],
		["重なる操作", "、".join(taken.map(Actions.called))],
	], [["swap", "入れ替える"], ["cancel", "取り消す"]], 0, {"action": action, "reset": true})


func _try_assign(action: StringName, event: InputEvent) -> void:
	waiting = &""
	var refused := Bindings.refusal(action, event)
	if refused != "":
		_tell(_refusal_words(refused, action), UiStyle.FLESH)
		return
	var taken := Bindings.clashes(action, event)
	if taken.is_empty():
		var why := Bindings.swap(action, event)
		_tell(_refusal_words(why, action) if why != "" else "", UiStyle.FLESH if why != "" else UiStyle.WHEAT)
		return
	var shown := event.duplicate()
	if shown is InputEventKey:
		(shown as InputEventKey).shift_pressed = false
	_tell("", UiStyle.WHEAT)
	clash.ask("キーが重なっています", [
		["変える操作", "%s → %s" % [Actions.called(action), KeyNames.name_of(shown, true)]],
		["重なる操作", "、".join(taken.map(Actions.called))],
	], [["swap", "入れ替える"], ["cancel", "取り消す"]], 0, {"action": action, "event": shown})


func _on_clash_answered(what: String, about: Dictionary) -> void:
	var why := ""
	if what == "swap":
		why = Bindings.swap_reset(about.action) if about.get("reset", false) else Bindings.swap(about.action, about.event)
	_tell(_refusal_words(why, about.action) if why != "" else "", UiStyle.FLESH if why != "" else UiStyle.WHEAT)
	if _rows.has(about.action):
		(_rows[about.action].button as Control).grab_focus()


func _tell(text: String, color: Color) -> void:
	notice_text = text
	notice_color = color
	refresh()


static func _kind_word(action: StringName) -> String:
	if Actions.goes_on(action, Actions.KEYS) and Actions.goes_on(action, "wheel"):
		return "キーかホイール"
	return "マウスボタン" if Actions.goes_on(action, Actions.BUTTONS) else "キー"


static func _refusal_words(why: String, action: StringName) -> String:
	match why:
		"fixed":
			return "「%s」のキーは変更できません" % Actions.called(action)
		"escape":
			return "%s は割り当てられません" % KeyNames.of(&"ui_cancel")
		"kind":
			return "%sを押してください" % _kind_word(action)
	return REFUSALS.get(why, "このキーは割り当てられません")
