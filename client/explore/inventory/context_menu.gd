extends Control
## 右クリック用のコンテキストメニュー（アイコン・見出し・注記・キーの刻印・画面内クランプ）。
## 画面全体を覆う透明バックドロップの上にメニュー本体を描くので、外側のクリックは下へ通さない。
## v1 src/view/context_menu.gd（ba6af630）を移した。「ホットバーに登録」の枠選びは v1 と同じ右隣のサブメニューで出す。

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const EDGE_MARGIN := 8.0

## メニューがキーを受け取った。受け取ったキーはほかへ届かない。
signal keyed

var _main_panel: PanelContainer
var _main_box: VBoxContainer
var _sub_panel: PanelContainer
var _sub_box: VBoxContainer
var _sub_button: Button
var _hotkeys: Dictionary = {}


func _init() -> void:
	name = "ItemMenu"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_main_panel = _make_panel()
	_main_box = UiStyle.vbox(_main_panel, 2)
	_sub_panel = _make_panel()
	_sub_box = UiStyle.vbox(_sub_panel, 2)
	_sub_panel.hide()


func _make_panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", Wave2Widgets.frame_box("popup_frame"))
	add_child(panel)
	return panel


func is_open() -> bool:
	return visible


func close() -> void:
	visible = false
	_hide_submenu()
	_hotkeys.clear()


## entries の各要素は label・callback（無ければ注記）・disabled・hint（キーの刻印）・hotkey・color・icon。
## kind が submenu の要素は entries に子の要素を持つ。子の hotkey もメニューが開いている間ずっと効く。
func open(screen_pos: Vector2, title: String, subtitle: String, entries: Array, header_icon: Texture2D = null,
		title_ink := UiStyle.WHEAT) -> void:
	if entries.is_empty():
		close()
		return
	UiStyle.clear_children(_main_box)
	_hide_submenu()
	_hotkeys.clear()
	if title != "":
		var head_row := HBoxContainer.new()
		head_row.add_theme_constant_override("separation", 8)
		head_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if header_icon != null:
			head_row.add_child(UiStyle.fixed_icon(header_icon, Vector2(28, 28)))
		var head := VBoxContainer.new()
		head.add_theme_constant_override("separation", 1)
		head.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head_row.add_child(head)
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 6)
		margin.add_theme_constant_override("margin_right", 6)
		margin.add_theme_constant_override("margin_top", 2)
		margin.add_theme_constant_override("margin_bottom", 3)
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.add_child(head_row)
		head.add_child(UiStyle.label(title, title_ink, 13, true))
		if subtitle != "":
			head.add_child(UiStyle.label(subtitle, UiStyle.STONE_LIGHT, 11))
		_main_box.add_child(margin)
		_main_box.add_child(HSeparator.new())
	_populate(_main_box, entries)
	visible = true
	move_to_front()
	_place_panel(screen_pos)


func _populate(target: VBoxContainer, entries: Array) -> void:
	for entry: Dictionary in entries:
		if entry.get("kind", "item") == "separator":
			target.add_child(HSeparator.new())
		elif entry.get("kind", "item") == "note":
			var note := UiStyle.label(str(entry.get("label", "")), entry.get("color", UiStyle.INK_5), 11)
			var pad := MarginContainer.new()
			pad.add_theme_constant_override("margin_left", 8)
			pad.add_theme_constant_override("margin_right", 8)
			pad.add_theme_constant_override("margin_top", 2)
			pad.add_theme_constant_override("margin_bottom", 2)
			pad.add_child(note)
			target.add_child(pad)
		else:
			target.add_child(_make_entry_button(entry))


func _make_entry_button(entry: Dictionary) -> Button:
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(204, 30)
	btn.text = str(entry.get("label", ""))
	var hint_text: String = str(entry.get("hint", ""))
	var color: Color = entry.get("color", UiStyle.PARCHMENT)
	var hint_width := 28.0
	var is_submenu: bool = entry.get("kind", "item") == "submenu"
	if is_submenu:
		var chev := UiStyle.voxel_icon("chev_right", Vector2(12, 16))
		chev.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
		chev.offset_left = -18
		chev.offset_right = -6
		chev.offset_top = -8
		chev.offset_bottom = 8
		btn.add_child(chev)
	elif hint_text != "":
		var cap := Wave2Widgets.key_mark(hint_text, color)
		cap.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
		hint_width = maxf(hint_width, cap.get_combined_minimum_size().x)
		cap.offset_left = -hint_width - 6
		cap.offset_right = -6
		cap.offset_top = -9
		cap.offset_bottom = 9
		btn.add_child(cap)
	var icon_tex: Texture2D = entry.get("icon", null)
	if icon_tex != null:
		btn.icon = icon_tex
		btn.expand_icon = false
	var disabled: bool = entry.get("disabled", false)
	btn.disabled = disabled
	btn.add_theme_color_override("font_color", color)
	btn.add_theme_color_override("font_hover_color", color.lightened(0.25))
	btn.add_theme_color_override("font_pressed_color", UiStyle.GOLD_LIGHT)
	btn.add_theme_color_override("font_disabled_color", UiStyle.INK_4)
	btn.add_theme_font_size_override("font_size", 12)
	var right := hint_width + 12.0 if is_submenu or hint_text != "" else 8.0
	var normal := UiStyle.box(Color(UiStyle.INK_2, 0.0), Color.TRANSPARENT, 0, 0, 4)
	normal.content_margin_left = 8
	normal.content_margin_right = right
	var hover := UiStyle.box(Color("3a2c22"), Color("c89652"), 1, 0, 4)
	hover.content_margin_left = 8
	hover.content_margin_right = right
	var pressed := UiStyle.box(UiStyle.TIMBER_DARK, UiStyle.HARVEST, 1, 0, 4)
	pressed.content_margin_left = 8
	pressed.content_margin_right = right
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("disabled", normal)
	if is_submenu:
		var children: Array = entry.entries
		for child: Dictionary in children:
			_bind_hotkey(child)
		btn.mouse_entered.connect(_open_submenu.bind(btn, children))
		btn.pressed.connect(_open_submenu.bind(btn, children))
		return btn
	# 本体の他の項目へ移ったら閉じる。子の項目は開いている間に作るので、ここには来ない。
	if _sub_button == null:
		btn.mouse_entered.connect(_hide_submenu)
	var cb: Variant = entry.get("callback", null)
	if cb is Callable:
		_bind_hotkey(entry)
		btn.pressed.connect(_choose.bind(cb))
	return btn


func _bind_hotkey(entry: Dictionary) -> void:
	var hotkey: int = entry.get("hotkey", 0)
	if hotkey != 0 and not entry.get("disabled", false):
		_hotkeys[hotkey] = entry.callback


func _open_submenu(anchor: Button, entries: Array) -> void:
	if _sub_button == anchor:
		return
	_sub_button = anchor
	UiStyle.clear_children(_sub_box)
	_populate(_sub_box, entries)
	_sub_panel.show()
	_sub_panel.size = _sub_panel.get_combined_minimum_size()
	var main := Rect2(_main_panel.position, _main_panel.size)
	var at := Vector2(main.end.x + 2.0, anchor.global_position.y - global_position.y - 4.0)
	if at.x + _sub_panel.size.x > size.x - EDGE_MARGIN:
		at.x = main.position.x - _sub_panel.size.x - 2.0
	var margin := Vector2.ONE * EDGE_MARGIN
	_sub_panel.position = at.clamp(margin, (size - _sub_panel.size - margin).max(margin)).floor()


func _hide_submenu() -> void:
	_sub_panel.hide()
	_sub_button = null


## 項目を選んだ（クリックでもキーでも）。先にメニューを閉じてから、その項目の処理を呼ぶ。
func _choose(callback: Callable) -> void:
	close()
	callback.call()


func _place_panel(anchor: Vector2) -> void:
	var view := size
	var panel_size := _main_panel.get_combined_minimum_size()
	_main_panel.size = panel_size
	var pos := anchor
	if pos.x + panel_size.x > view.x - EDGE_MARGIN:
		pos.x = anchor.x - panel_size.x
	if pos.y + panel_size.y > view.y - EDGE_MARGIN:
		pos.y = anchor.y - panel_size.y
	pos.x = clampf(pos.x, EDGE_MARGIN, maxf(EDGE_MARGIN, view.x - panel_size.x - EDGE_MARGIN))
	pos.y = clampf(pos.y, EDGE_MARGIN, maxf(EDGE_MARGIN, view.y - panel_size.y - EDGE_MARGIN))
	_main_panel.position = pos.floor()


func panel_rect() -> Rect2:
	return _main_panel.get_global_rect()


## point がメニュー本体か、出ているサブメニューの上にあるか。
func holds(point: Vector2) -> bool:
	return panel_rect().has_point(point) or (_sub_panel.visible and _sub_panel.get_global_rect().has_point(point))


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var ke := event as InputEventKey
	if ke == null or not ke.pressed or ke.echo or ke.ctrl_pressed or ke.alt_pressed or ke.meta_pressed:
		return
	if ke.physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
		keyed.emit()
	elif _hotkeys.has(ke.physical_keycode):
		_choose(_hotkeys[ke.physical_keycode])
		get_viewport().set_input_as_handled()
		keyed.emit()


func _gui_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if visible and click != null and click.pressed:
		close()
		accept_event()
