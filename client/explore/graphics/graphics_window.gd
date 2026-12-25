extends Control
## The same page on the title and at the pause desk. The parent restores its own focus.
signal closed

## Its width where the window has room for it.
const WIDTH := 580.0
## The place of a 戻す, kept free while the row has its default and shows none.
const RESET := Vector2(64, 40)
## What the keys and the pad change the volume by. The mouse sets every percent.
const VOLUME_STEP := 5.0
## A held pad goes on after the first and then at the second [s], as the engine's own sliders do.
const REPEAT := [0.5, 0.05]
const Graphics := preload("res://explore/graphics/graphics.gd")
const KeySettings := preload("res://explore/graphics/key_settings.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const ROWS := {
	"resolution": ["3D の描画倍率", "50%", "75%", "100%"],
	"distance": ["描画距離", "近く", "中間", "遠く"],
	"grass": ["草花の範囲", "狭い", "標準", "広い"],
	"shadows": ["影の範囲", "なし", "近く", "標準"],
	"metrics": ["性能表示", "オフ", "オン"],
	"volume": ["全体の音量"],
	"fullscreen": ["画面", "ウィンドウ", "全画面"],
	"display_size": ["解像度"],
}

var graphics := Graphics.new()
var keys := KeySettings.new()
var _panel: PanelContainer
var _leaves: Array[Button] = []
var _leaf := 0
var _rows: GridContainer
var _buttons := {}
var _resets := {}
var _reset_all: Button
var _notice: Label
var _volume_slider: HSlider
var _volume_value: Label
var _size_options: OptionButton
var _size_values: Array[Vector2i] = []
var _dragging_volume := false
var _repeat_in := 0.0


func _init() -> void:
	name = "GraphicsWindow"
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	_panel = Widgets.modal_stele(self, WIDTH, 0.56)
	var column := UiStyle.vbox(_panel, 10)
	column.add_child(Widgets.stone_banner("設定"))
	var leaf_bar := UiStyle.hbox(column, 6)
	leaf_bar.name = "Leaves"
	for i in 2:
		var tab := _button(leaf_bar, ["画面と音", "操作"][i], _show_leaf.bind(i))
		tab.name = ["LeafGraphics", "LeafKeys"][i]
		tab.custom_minimum_size.y = 34.0
		_leaves.append(tab)
	var rows := GridContainer.new()
	rows.name = "Rows"
	rows.columns = 3
	rows.add_theme_constant_override("h_separation", 12)
	rows.add_theme_constant_override("v_separation", 6)
	column.add_child(rows)
	_rows = rows
	for key: String in ROWS:
		var caption := UiStyle.label(ROWS[key][0], UiStyle.PARCHMENT, 15, true)
		rows.add_child(caption)
		var options := UiStyle.hbox(rows, 4)
		options.size_flags_horizontal = SIZE_EXPAND_FILL
		if key == "volume":
			_volume_slider = _slider(options)
			_volume_value = UiStyle.label("", UiStyle.WHEAT, 14, true)
			_volume_value.custom_minimum_size.x = 48
			_volume_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			options.add_child(_volume_value)
		elif key == "display_size":
			_size_options = _sizes(options)
		else:
			_buttons[key] = []
			for i in ROWS[key].size() - 1:
				var button := _button(options, ROWS[key][i + 1], graphics.choose.bind(key, i))
				button.name = key + str(i)
				_buttons[key].append(button)
		var reset_action: Callable = (graphics.choose_size.bind(Vector2i.ZERO) if key == "display_size"
				else graphics.choose.bind(key, Graphics.DEFAULTS[key]))
		var place := MarginContainer.new()
		place.custom_minimum_size = RESET
		rows.add_child(place)
		var reset := _button(place, "戻す", reset_action)
		reset.name = key + "Reset"
		reset.tooltip_text = caption.text + "を初期設定に戻す"
		_resets[key] = reset
	keys.hide()
	keys.state_changed.connect(func() -> void:
		if is_node_ready():
			_refresh_resets()
			_refresh_notice())
	column.add_child(keys)
	_notice = UiStyle.label("", UiStyle.WHEAT, 13)
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.custom_minimum_size.y = 20.0
	column.add_child(_notice)
	var footer := UiStyle.hbox(column, 12)
	_reset_all = _button(footer, "すべて初期設定に戻す", func() -> void:
		if _leaf == 0:
			graphics.reset()
		else:
			keys.reset_all())
	_reset_all.name = "ResetAll"
	_button(footer, "閉じる  " + KeyNames.of("ui_cancel"), close, "cta_brass").name = "Close"
	add_child(keys.clash)
	resized.connect(_fit)
	graphics.changed.connect(_refresh)
	KeyNames.follow(_notice, func() -> void:
		if is_node_ready() and _leaf == 1:
			keys.refresh()
		elif is_node_ready():
			_refresh_notice())


func _fit() -> void:
	_panel.custom_minimum_size.x = minf(WIDTH, size.x - 24.0)
	keys.fit(size)


func _ready() -> void:
	graphics.start(get_window())
	get_window().size_changed.connect(_window_changed)
	_fit()
	_refresh()


## The player or the system resized the window, or turned it to full screen or back.
func _window_changed() -> void:
	graphics.scale_3d()
	if visible:
		_refresh()


static func _button(parent: Control, caption: String, action: Callable, slab := "slab_wood") -> Button:
	var button := Widgets.slab_button(caption, slab, action, 40)
	button.focus_mode = FOCUS_ALL
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_stylebox_override("focus", UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2))
	parent.add_child(button)
	return button


func _refresh_leaves() -> void:
	for i in _leaves.size():
		Widgets.style_compact_slab(_leaves[i], true, i == _leaf, 34.0)
		_leaves[i].add_theme_font_size_override("font_size", 14)
		_leaves[i].add_theme_color_override("font_focus_color", _leaves[i].get_theme_color("font_color"))


func _refresh() -> void:
	if not is_node_ready():
		return
	_refresh_leaves()
	for key: String in _buttons:
		var chosen := _chosen(key)
		for i in _buttons[key].size():
			var button: Button = _buttons[key][i]
			Widgets.style_compact_slab(button, true, i == chosen)
			button.add_theme_font_size_override("font_size", 14)
			button.add_theme_color_override("font_focus_color", button.get_theme_color("font_color"))
	_volume_slider.set_value_no_signal(graphics.choices.volume)
	_volume_value.text = "%d%%" % graphics.choices.volume
	_refresh_sizes()
	_refresh_resets()
	_refresh_notice()


func _refresh_notice() -> void:
	if _leaf == 0:
		_notice.add_theme_color_override("font_color", UiStyle.WHEAT if graphics.saved else UiStyle.FLESH)
		_notice.text = ("探索中は %s で性能表示を切り替えられます" % KeyNames.of("explore_metrics")
				if graphics.saved else "設定を保存できませんでした")
	else:
		_notice.add_theme_color_override("font_color", keys.notice_color)
		_notice.text = keys.notice_text


## A row shows its 戻す only while there is something to bring back, and the footer its own likewise.
## The focus leaves a button before it goes: to what the row chooses, or to where the page begins.
func _refresh_resets() -> void:
	var any := false
	for key: String in _resets:
		var differs := graphics.differs(key)
		any = any or differs
		if not differs:
			_pass_focus(_resets[key], _control(key))
		_resets[key].visible = differs
	var can_reset := any if _leaf == 0 else keys.any_changed
	if not can_reset:
		var target := _control("resolution") if _leaf == 0 else keys.first_focus()
		if target != null:
			_pass_focus(_reset_all, target)
	_reset_all.disabled = not can_reset
	_reset_all.focus_mode = FOCUS_ALL if can_reset else FOCUS_NONE


func _show_leaf(index: int) -> void:
	if _leaf == index:
		return
	if _leaf == 0:
		_let_go()
	else:
		keys.cancel()
	_leaf = index
	_rows.visible = _leaf == 0
	keys.visible = _leaf == 1
	if _leaf == 1:
		_refresh_leaves()
		keys.refresh()
	else:
		_refresh()


## A focus that came from the mouse stays unseen.
static func _pass_focus(from: Control, to: Control) -> void:
	if from.has_focus():
		to.grab_focus(not from.has_focus(true))


func _chosen(key: String) -> int:
	return int(graphics.fullscreen()) if key == "fullscreen" else graphics.choices[key]


func _control(key: String) -> Control:
	match key:
		"volume":
			return _volume_slider
		"display_size":
			return _size_options
	return _buttons[key][_chosen(key)]


## A piece of brass in a dark edge, lit from the right.
static func _brass(size: Vector2i) -> Texture2D:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	image.fill(UiStyle.TIMBER_DARK)
	image.fill_rect(Rect2i(Vector2i(2, 2), size - Vector2i(4, 4)), UiStyle.GOLD)
	image.fill_rect(Rect2i(size.x - 4, 2, 2, size.y - 4), UiStyle.GOLD_LIGHT)
	return ImageTexture.create_from_image(image)


func _slider(parent: Control) -> HSlider:
	var slider := HSlider.new()
	slider.name = "Volume"
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 1
	slider.scrollable = false
	slider.focus_mode = FOCUS_ALL
	slider.size_flags_horizontal = SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(140, 40)
	slider.add_theme_stylebox_override("slider", Widgets.frame_box("col_well"))
	slider.add_theme_stylebox_override("grabber_area", UiStyle.box(UiStyle.TIMBER_DARK, UiStyle.STONE, 1, 0, 2))
	slider.add_theme_stylebox_override("grabber_area_highlight", UiStyle.box(UiStyle.TIMBER_DARK, UiStyle.GOLD, 1, 0, 2))
	slider.add_theme_stylebox_override("focus", UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2))
	var knob := _brass(Vector2i(16, 28))
	slider.add_theme_icon_override("grabber", knob)
	slider.add_theme_icon_override("grabber_highlight", knob)
	slider.value_changed.connect(func(value: float) -> void:
		graphics.preview_volume(roundi(value))
		_volume_value.text = "%d%%" % graphics.choices.volume
		_refresh_resets()
		if not _dragging_volume:
			graphics.choose("volume", graphics.choices.volume)
	)
	slider.drag_started.connect(func() -> void: _dragging_volume = true)
	slider.drag_ended.connect(func(_changed: bool) -> void: _let_go())
	slider.gui_input.connect(_step_volume)
	parent.add_child(slider)
	return slider


func _let_go() -> void:
	if _dragging_volume:
		_dragging_volume = false
		graphics.choose("volume", graphics.choices.volume)


## A held key repeats by itself. A stick reports every move, of which only the first is a step.
func _step_volume(event: InputEvent) -> void:
	for side: Array in [[&"ui_left", -VOLUME_STEP], [&"ui_right", VOLUME_STEP]]:
		if not event.is_action_pressed(side[0], true):
			continue
		_volume_slider.accept_event()
		if event is InputEventKey:
			_volume_slider.value += side[1]
		elif Input.is_action_just_pressed_by_event(side[0], event):
			_volume_slider.value += side[1]
			_repeat_in = REPEAT[0]
			set_process(true)


## Repeats the step of a held pad, which has no echo of its own.
func _process(delta: float) -> void:
	var side := signf(Input.get_axis(&"ui_left", &"ui_right"))
	if side == 0.0 or not _volume_slider.has_focus():
		set_process(false)
		return
	_repeat_in -= delta
	if _repeat_in <= 0.0:
		_repeat_in += REPEAT[1]
		_volume_slider.value += side * VOLUME_STEP


func _sizes(parent: Control) -> OptionButton:
	var options := OptionButton.new()
	options.name = "DisplaySize"
	options.focus_mode = FOCUS_ALL
	options.allow_reselect = true
	options.size_flags_horizontal = SIZE_EXPAND_FILL
	options.custom_minimum_size.y = 40
	options.add_theme_font_size_override("font_size", 14)
	options.add_theme_stylebox_override("normal", Widgets.frame_box("slab_wood"))
	options.add_theme_stylebox_override("hover", Widgets.frame_box("slab_wood", Vector4i(-1, -1, -1, -1), Color(1.12, 1.12, 1.12)))
	options.add_theme_stylebox_override("pressed", Widgets.frame_box("slab_wood"))
	options.add_theme_stylebox_override("focus", UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2))
	var list := options.get_popup()
	list.add_theme_stylebox_override("panel", Widgets.frame_box("stele_frame"))
	list.add_theme_stylebox_override("hover", UiStyle.box(UiStyle.TIMBER_DARK, UiStyle.GOLD, 1))
	list.add_theme_font_size_override("font_size", 14)
	list.add_theme_icon_override("radio_checked", _brass(Vector2i(8, 14)))
	list.add_theme_icon_override("radio_unchecked", ImageTexture.create_from_image(Image.create(8, 14, false, Image.FORMAT_RGBA8)))
	options.item_selected.connect(func(i: int) -> void: graphics.choose_size(_size_values[i]))
	parent.add_child(options)
	options.focus_neighbor_left = NodePath(".")
	return options


func _refresh_sizes() -> void:
	var sizes := graphics.sizes()
	if _size_values != sizes:
		_size_values = sizes
		_size_options.clear()
		for size: Vector2i in sizes:
			var text := "%d × %d" % [size.x, size.y]
			_size_options.add_item("今の大きさ  " + text if size == get_window().size and not Graphics.SIZES.has(size) else text)
	_size_options.select(sizes.find(graphics.shown_size()))


func open() -> void:
	keys.cancel()
	_leaf = 0
	_rows.visible = true
	keys.hide()
	_fit()
	_refresh()
	show()
	_control("resolution").grab_focus()


func close() -> void:
	# A knob that is still held says nothing when it is hidden.
	_let_go()
	keys.cancel()
	hide()
	closed.emit()
