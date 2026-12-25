extends RefCounted
## 革手帳ウィンドウの共通外装と部品工場。鞍革外枠（folio_frame）、中央彫り込み背溝、
## 枠外突き出しタブ（アイコン＋四角キーキャップ）、縫い目の掴み、閉じるボタン、荷重の足。
## v1 src/view/folio_chrome.gd（ba6af630）を移した。タブは v2 で開ける頁だけを置く
## （パーク・工作・戦技の頁が入るまで架空のタブは出さない）。

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const VoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const Items := preload("item_text.gd")
const Actions := preload("res://explore/ui/actions.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")

const FOLIO_PAD_X := 22
const FOLIO_PAD_TOP := 20
const FOLIO_PAD_BOTTOM := 35
const HEADER_HEIGHT := 32.0
const TAB_WIDTH := 88.0
const SPINE_WIDTH := 16.0

const RIM := Color("594030")
const TEXT := Color("f0e2c8")
const TEXT_DIM := Color("bfa88e")
const TEXT_HI := Color("fff8e2")

## 頁の名前 → 絵と、開くキーの動作。並びはタブの並び。
const TABS := {
	"bag": [preload("res://assets/v2/ui/bag.png"), &"bag"],
	"stats": [preload("res://assets/v2/ui/person.png"), &"stats"],
}


class Spine:
	extends Control
	## 見開き革手帳の中央の背の溝。9-slice 伸縮の影響を受けずに一定の幅と彫り込みを保つ。

	func _init(width: float = SPINE_WIDTH) -> void:
		name = "FolioSpine"
		custom_minimum_size = Vector2(width, 10.0)
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var cx := floorf(size.x * 0.5)
		draw_rect(Rect2(cx - 5.0, 2.0, 10.0, maxf(0.0, size.y - 4.0)), Color("1d140f"))
		draw_rect(Rect2(cx - 2.0, 0.0, 4.0, size.y), Color("120c09"))
		draw_line(Vector2(cx - 5.0, 2.0), Vector2(cx - 5.0, size.y - 2.0), Color("3c2b21"), 1.0)
		draw_line(Vector2(cx + 5.0, 2.0), Vector2(cx + 5.0, size.y - 2.0), Color("3c2b21"), 1.0)


class StitchGrip:
	extends Control
	## 天帯の中央の掴み領域。濃茶革の縫い目点線を描き、手帳をつかんで動かせる場所を示す。

	func _init() -> void:
		name = "StitchGrip"
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_MOVE

	func _draw() -> void:
		var y := floorf(size.y * 0.5)
		var x := 10.0
		while x + 4.0 <= size.x - 10.0:
			draw_rect(Rect2(x, y, 4.0, 1.0), Color("7a5b40"))
			x += 8.0


class GearTag:
	extends TextureButton
	## 装備の頁を出し入れする札。手帳の右の縁の下から出て、手帳が伸びても縮んでも右端に付く。
	## 手帳の子にせず隣に置くと、この上のクリックや放した品が、ほかの窓と同じく世界へ抜けない。

	const CLOSED: Array[Texture2D] = [preload("res://assets/v2/ui/gear_tag_closed.png"),
			preload("res://assets/v2/ui/gear_tag_closed_hover.png"), preload("res://assets/v2/ui/gear_tag_closed_pressed.png")]
	const OPEN: Array[Texture2D] = [preload("res://assets/v2/ui/gear_tag_open.png"),
			preload("res://assets/v2/ui/gear_tag_open_hover.png"), preload("res://assets/v2/ui/gear_tag_open_pressed.png")]
	## 手帳の縁の下に隠れる幅と、手帳の上端からの距離。
	const TUCK := 8.0
	const DOWN := 46.0
	## 手帳の外に見える革の幅。絵の右端の影は数えない。
	const REACH := 41.0
	## 身に着けられる品が手にある間と、それを札に重ねている間の明るさ。
	const READY := Color(1.3, 1.2, 0.95)
	const RECEIVING := Color(1.7, 1.5, 1.0)

	func _init(on_press: Callable) -> void:
		name = "GearTag"
		focus_mode = Control.FOCUS_NONE
		# 札は動く。放した時ではなく押した時に受けないと、動いている間のクリックを逃す。
		action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
		pressed.connect(on_press)
		show_side(false)

	func show_side(is_open: bool) -> void:
		var side := OPEN if is_open else CLOSED
		texture_normal = side[0]
		texture_hover = side[1]
		texture_pressed = side[2]

	func hang(book: Control) -> void:
		scale = book.scale
		position = (book.position + Vector2(book.size.x - TUCK, DOWN) * book.scale).floor()


static func book_style() -> StyleBox:
	return Wave2Widgets.frame_box("folio_frame", Vector4i(FOLIO_PAD_X, FOLIO_PAD_TOP, FOLIO_PAD_X, FOLIO_PAD_BOTTOM))


static func style_toggle(btn: Button, on: bool) -> void:
	Wave2Widgets.style_text_tab(btn, on)


## 天帯。頁のタブ・掴み・閉じるボタンを並べる。どのタブも、絵と開くキーだけの同じ形。
static func build_tabs(on_page: Callable, on_close: Callable) -> Dictionary:
	var rail := PanelContainer.new()
	rail.name = "TabRail"
	rail.mouse_filter = Control.MOUSE_FILTER_PASS
	rail.custom_minimum_size.y = HEADER_HEIGHT
	var rail_style := StyleBoxFlat.new()
	rail_style.bg_color = Color("1b130e")
	rail_style.border_color = RIM
	rail_style.border_width_bottom = 1
	rail_style.content_margin_right = 4
	rail.add_theme_stylebox_override("panel", rail_style)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_theme_constant_override("separation", 2)
	rail.add_child(row)

	var tabs := {}
	for page: String in TABS:
		tabs[page] = _tab(page, on_page.bind(page))
		row.add_child(tabs[page])

	var grip := StitchGrip.new()
	row.add_child(grip)

	# 初めのキーは、開いている頁のもの（show_tab）。
	var closes: Array[StringName] = [&"bag", &"ui_cancel"]
	var close_btn := Wave2Widgets.voxel_close_button(on_close, Vector2(24.0, 26.0), closes)
	close_btn.focus_mode = Control.FOCUS_NONE
	row.add_child(close_btn)
	return {"root": rail, "tabs": tabs, "grip": grip, "close_button": close_btn, "closes": closes}


static func _tab(page: String, on_press: Callable) -> Button:
	var tab := UiStyle.button("", on_press, Actions.called(TABS[page][1]))
	tab.name = "%sTab" % page.capitalize()
	tab.focus_mode = Control.FOCUS_NONE
	tab.custom_minimum_size = Vector2(TAB_WIDTH, HEADER_HEIGHT - 1.0)
	var inner := HBoxContainer.new()
	inner.name = "Face"
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.alignment = BoxContainer.ALIGNMENT_CENTER
	inner.add_theme_constant_override("separation", 4)
	UiStyle.fill_parent(inner, 2.0)
	tab.add_child(inner)
	var picture := TextureRect.new()
	picture.texture = TABS[page][0]
	picture.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(picture)
	var mark := Wave2Widgets.key_mark(TABS[page][1], TEXT_HI)
	inner.add_child(mark)
	var fit := func() -> void:
		tab.custom_minimum_size.x = maxf(TAB_WIDTH, inner.get_combined_minimum_size().x + 8.0)
	UiStyle.wire(inner.ready, fit)
	mark.minimum_size_changed.connect(func() -> void:
		if inner.is_node_ready():
			fit.call())
	return tab


## 開いている頁のタブだけを前に出す。
static func show_tab(tabs: Dictionary, open_page: String) -> void:
	tabs.closes[0] = TABS[open_page][1]
	KeyNames.rewrite(tabs.close_button)
	for page: String in tabs.tabs:
		var tab: Button = tabs.tabs[page]
		var on := page == open_page
		for state: String in ["normal", "hover", "pressed"]:
			var look := "on" if on or state == "pressed" else "hover" if state == "hover" else "off"
			tab.add_theme_stylebox_override(state, Wave2Widgets.frame_box("t2_tab_" + look))
		tab.get_node("Face").modulate = Color.WHITE if on else Color(0.72, 0.72, 0.72)


## 荷重の足（アイコン・ボクセルゲージ・数値）。v1 _build_weight_footer。
static func build_weight_footer() -> Dictionary:
	var foot := HBoxContainer.new()
	foot.name = "WeightFoot"
	foot.custom_minimum_size.y = 28.0
	foot.mouse_filter = Control.MOUSE_FILTER_STOP
	foot.add_theme_constant_override("separation", 6)
	var icon := UiStyle.voxel_icon(Wave2Widgets.weight_icon_name(""), Vector2(16.0, 16.0))
	icon.name = "WeightIcon"
	icon.size_flags_vertical = Control.SIZE_SHRINK_END
	foot.add_child(icon)
	var bar := VoxelGauge.new(Color("49a854"), 14)
	bar.name = "WeightGauge"
	bar.custom_minimum_size = Vector2(176.0, 14.0)
	bar.size_flags_vertical = Control.SIZE_SHRINK_END
	bar.back = Color("17100c")
	bar.show_threshold_label = true
	foot.add_child(bar)
	var text := UiStyle.label("", UiStyle.PARCHMENT, 11, true)
	text.name = "WeightText"
	text.size_flags_vertical = Control.SIZE_SHRINK_END
	foot.add_child(text)
	return {"root": foot, "bar": bar, "text": text, "icon": icon}


## 閉じているときの荷重（ホットバーの横の下端に収まる縦積み）。部品と更新は build_weight_footer と同じ。
static func build_weight_stack() -> Dictionary:
	var parts := build_weight_footer()
	var row: HBoxContainer = parts.root
	row.custom_minimum_size.y = 0.0
	row.remove_child(parts.text)
	(parts.bar as Control).custom_minimum_size.x = 140.0
	var stack := VBoxContainer.new()
	stack.name = "WeightStack"
	stack.mouse_filter = Control.MOUSE_FILTER_STOP
	stack.add_theme_constant_override("separation", 2)
	stack.add_child(row)
	(parts.text as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	stack.add_child(parts.text)
	return {"root": stack, "bar": parts.bar, "text": parts.text, "icon": parts.icon}


## needs は自分の状態の公開値。段階の色・絵と「超過」の始まる割合の崖はそこからだけ取り、
## 無い（null）ときは通常の色で、崖を引かない。重さと上限から段階を推し量らない。
static func refresh_weight(foot: Dictionary, weight_g: int, max_weight_g: int, needs: SelfVitals.Needs) -> void:
	var tier := needs.burden_tier if needs != null else ""
	var look := EncumbranceView.style(tier)
	var bar: VoxelGauge = foot.bar
	bar.set_palette(look.gauge[0], look.gauge[1], look.gauge[2])
	bar.border_color = look.rim
	bar.threshold_ratio = EncumbranceView.caution_ratio(needs)
	bar.set_value(float(weight_g), float(maxi(1, max_weight_g)))
	var text: Label = foot.text
	text.text = "%s / %s" % [EncumbranceView.grams(weight_g), EncumbranceView.grams(max_weight_g)]
	text.add_theme_color_override("font_color", look.text)
	(foot.icon as TextureRect).texture = UiStyle.voxel_texture(Wave2Widgets.weight_icon_name(tier))
