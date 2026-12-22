extends RefCounted
## Ported from goccha ba6af630 src/view/ui_style.gd; only res:// paths differ. Game text, labels and helpers that read v1 rules are left out.
## View 共通の色・フォント・テーマ・文言。

const Fonts := preload("res://explore/ui/ui_fonts.gd")
const INK := Color("1c2025")
const INK_2 := Color("282e35")
const INK_3 := Color("394149")
const INK_4 := Color("62676d")
const INK_5 := Color("a5a6a5")
const UMBER := Color("2b2420")
const STONE := Color("877d73")
const STONE_LIGHT := Color("b8ab99")
const PARCHMENT_DIM := Color("d5cbb9")
const PARCHMENT := Color("f7f0df")
const TIMBER_DARK := Color("633c24")
const TIMBER := Color("84694e")
const OCHRE := Color("ad8c62")
const HARVEST := Color("e0af63")
const WHEAT := Color("f7da94")
const MOSS_DARK := Color("325438")
const MOSS := Color("527a46")
const LEAF := Color("7da356")
const SPRING := Color("b2c973")
const SEA_DARK := Color("294866")
const SEA := Color("3d6e8f")
const SKY := Color("6ba1ba")
const SKY_LIGHT := Color("abd6e3")
const BLOOD := Color("7d2932")
const CRIMSON := Color("b3423e")
## 主人公への強打・会心の数字。暗い縁取りの上でも通常被弾の ROSE 以上に読める明るい赤。
const SCARLET := Color("ff5a4a")
const ROSE := Color("db745e")
const FLESH := Color("f2b094")
const VOID := Color("5c1f70")
const ELDRITCH := Color("9630ad")
const ELDRITCH_LIGHT := Color("d65ce0")
const TOXIC := Color("73e05c")
const SPIRIT := Color("4ce8d6")
const BRONZE := Color("9e681c")
const GOLD := Color("dba228")
const GOLD_LIGHT := Color("fff3b0")
const STEEL := Color("8a9bb0")
const SILVER := Color("c7cfdd")
const WHITE := Color("ffffff")

const _PANEL_BG := Color("1f1c1a", 0.94)
const _PANEL_BORDER := Color("6e6456")
const _ACTIVE_BG := Color("3e2f22")
const _CORNER_RADIUS := 0

## 絵文字の代わりに使う 16×16 のドット絵アイコン（tools/art/gen_ui_icons.py が書き出す）。
const ICON_DIR := "res://assets/v1/ui_icons/"
const VOXEL_UI_DIR := "res://assets/v1/ui_voxel/"
const ICON_SIZE := 16
## 縦スクロールバーのために空けておく溝の幅（v_scroll）。バーの幅もこれに固定する。
const SCROLL_GUTTER := 8.0
## この幅以上のアイコン（128px など）はミップマップを作って滑らかに縮小する。
const SMOOTH_ICON_MIN_WIDTH := 64
static var _icons: Dictionary = {}
static var _voxel_textures: Dictionary = {}


static func font() -> Font:
	return Fonts.face(Fonts.BODY)


static func bold_font() -> Font:
	return Fonts.face(Fonts.BOLD)


static func emphasis(text: String, color: Color = WHEAT) -> Label:
	var node := label(text, color)
	apply_emphasis(node)
	return node


static func apply_emphasis(node: Label) -> void:
	node.add_theme_font_override("font", Fonts.face(Fonts.EMPHASIS))
	node.add_theme_font_size_override("font_size", 16)


static func apply_display(node: Control) -> void:
	node.add_theme_font_override("font", Fonts.face(Fonts.DISPLAY))
	node.add_theme_font_size_override("font_size", 24)


static func box(
	bg: Color,
	border: Color = Color.TRANSPARENT,
	border_width: int = 0,
	radius: int = 0,
	margin: int = 6
) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.set_content_margin_all(margin)
	style.anti_aliasing = false
	return style


static func build_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = font()
	theme.default_font_size = 13
	theme.set_stylebox(
		"panel", "PanelContainer", box(_PANEL_BG, _PANEL_BORDER, 1, _CORNER_RADIUS, 9)
	)
	theme.set_stylebox("panel", "Panel", box(_PANEL_BG, _PANEL_BORDER, 1, _CORNER_RADIUS, 0))
	theme.set_stylebox("panel", "TooltipPanel", box(_PANEL_BG, _PANEL_BORDER, 1, _CORNER_RADIUS))
	theme.set_color("font_color", "TooltipLabel", PARCHMENT)
	theme.set_color("font_color", "Label", PARCHMENT)
	theme.set_color("font_outline_color", "Label", INK)
	theme.set_color("default_color", "RichTextLabel", PARCHMENT)
	theme.set_color("font_outline_color", "RichTextLabel", INK)
	theme.set_stylebox("normal", "RichTextLabel", StyleBoxEmpty.new())
	theme.set_stylebox("normal", "Button", box(Color("26221f"), Color("5b5247"), 1, 0, 4))
	theme.set_stylebox("hover", "Button", box(Color("36302a"), Color("a6957c"), 1, 0, 4))
	theme.set_stylebox("pressed", "Button", box(_ACTIVE_BG, GOLD, 1, 0, 4))
	theme.set_stylebox("hover_pressed", "Button", box(_ACTIVE_BG, GOLD_LIGHT, 1, 0, 4))
	theme.set_stylebox("disabled", "Button", box(Color("191716"), Color("38332e"), 1, 0, 4))
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	theme.set_color("font_color", "Button", PARCHMENT)
	theme.set_color("font_hover_color", "Button", PARCHMENT)
	theme.set_color("font_pressed_color", "Button", PARCHMENT)
	theme.set_color("font_hover_pressed_color", "Button", PARCHMENT)
	theme.set_color("font_disabled_color", "Button", STONE)
	theme.set_constant("icon_max_width", "Button", 20)
	theme.set_constant("h_separation", "Button", 6)
	theme.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	theme.set_stylebox("scroll", "VScrollBar", box(Color("1c1917"), Color.TRANSPARENT, 0, 0, 2))
	theme.set_stylebox("grabber", "VScrollBar", box(_PANEL_BORDER, Color.TRANSPARENT, 0, 0, 2))
	theme.set_stylebox("grabber_highlight", "VScrollBar", box(STONE, Color.TRANSPARENT, 0, 0, 2))
	theme.set_stylebox(
		"grabber_pressed", "VScrollBar", box(STONE_LIGHT, Color.TRANSPARENT, 0, 0, 2)
	)
	theme.set_constant("separation", "VBoxContainer", 5)
	theme.set_constant("separation", "HBoxContainer", 4)
	theme.set_constant("h_separation", "HFlowContainer", 4)
	theme.set_constant("v_separation", "HFlowContainer", 4)
	theme.set_constant("h_separation", "GridContainer", 8)
	theme.set_constant("v_separation", "GridContainer", 4)
	return theme


static func label(
	text: String, color: Color = PARCHMENT, size: int = 13, bold: bool = false
) -> Label:
	var node := Label.new()
	node.text = text
	node.add_theme_color_override("font_color", color)
	node.add_theme_font_size_override("font_size", size)
	if bold:
		node.add_theme_font_override("font", bold_font())
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node


static func button(text: String, callback: Callable, tooltip: String = "") -> Button:
	var node := Button.new()
	node.text = text
	node.focus_mode = Control.FOCUS_NONE
	node.tooltip_text = tooltip
	wire(node.pressed, callback)
	return node


## シグナル source を target へつなぐ。つなげなければエラーを出す。
static func wire(source: Signal, target: Callable) -> void:
	var err := source.connect(target)
	if err != OK:
		push_error("signal connect failed: %s (%d)" % [source.get_name(), err])


## PNG を .import キャッシュを介さずに読む。読めなければ null。
static func load_png(path: String) -> Texture2D:
	var absolute := ProjectSettings.globalize_path(path)
	if absolute != "" and FileAccess.file_exists(absolute):
		var image := Image.load_from_file(absolute)
		if image != null and not image.is_empty():
			if image.get_width() >= SMOOTH_ICON_MIN_WIDTH:
				if image.generate_mipmaps() != OK:
					push_warning("Could not generate mipmaps for " + path)
			return ImageTexture.create_from_image(image)
	if ResourceLoader.exists(path):
		var resource: Resource = load(path)
		if resource is Texture2D:
			return resource
	return null


static func icon_texture(icon_name: String) -> Texture2D:
	if not _icons.has(icon_name):
		_icons[icon_name] = load_png(ICON_DIR + icon_name + ".png")
	return _icons[icon_name]


## ボクセル UI スプライトをミップマップなし（くっきり最近傍用）で読み込む。
static func voxel_texture(sprite_name: String) -> Texture2D:
	if _voxel_textures.has(sprite_name):
		return _voxel_textures[sprite_name]
	var path := VOXEL_UI_DIR + sprite_name + ".png"
	var tex: Texture2D = null
	var absolute := ProjectSettings.globalize_path(path)
	if absolute != "" and FileAccess.file_exists(absolute):
		var image := Image.load_from_file(absolute)
		if image != null and not image.is_empty():
			tex = ImageTexture.create_from_image(image)
	elif ResourceLoader.exists(path):
		var resource: Resource = load(path)
		if resource is Texture2D:
			tex = resource
	_voxel_textures[sprite_name] = tex
	return tex


## 9 スライス対応のボクセル枠 StyleBoxTexture を返す。画像が無ければ通常の枠へフォールバック。
static func voxel_box(
	sprite_name: String, margin_px: int, pad_x: int = 8, pad_y: int = 6
) -> StyleBox:
	var tex := voxel_texture(sprite_name)
	if tex == null:
		return box(_PANEL_BG, _PANEL_BORDER, 2, 0, pad_x)
	var style := StyleBoxTexture.new()
	style.texture = tex
	style.texture_margin_left = margin_px
	style.texture_margin_right = margin_px
	style.texture_margin_top = margin_px
	style.texture_margin_bottom = margin_px
	style.content_margin_left = pad_x
	style.content_margin_right = pad_x
	style.content_margin_top = pad_y
	style.content_margin_bottom = pad_y
	return style


## 4 辺別マージン＋タイル描画のボクセル枠 StyleBoxTexture を返す（1x 画素を引き伸ばさない）。
## margins / pad は Vector4i(left, top, right, bottom) の順。
static func voxel_box_tiled(
	sprite_name: String,
	margins: Vector4i,
	pad: Vector4i = Vector4i(8, 6, 8, 6),
	modulate: Color = Color.WHITE
) -> StyleBox:
	var tex := voxel_texture(sprite_name)
	if tex == null:
		return box(_PANEL_BG, _PANEL_BORDER, 2, 0, pad.x)
	var style := StyleBoxTexture.new()
	style.texture = tex
	style.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	style.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
	style.texture_margin_left = margins.x
	style.texture_margin_top = margins.y
	style.texture_margin_right = margins.z
	style.texture_margin_bottom = margins.w
	style.content_margin_left = pad.x
	style.content_margin_top = pad.y
	style.content_margin_right = pad.z
	style.content_margin_bottom = pad.w
	style.modulate_color = modulate
	return style


## 高解像度のアイコンは縮小で列が抜けないようミップマップで滑らかに、
## 16px のドット絵はくっきり見せるため最近傍で描く。画像が無ければ最近傍。
static func apply_icon_filter(node: CanvasItem, tex: Texture2D) -> void:
	node.texture_filter = (
		CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		if tex != null and tex.get_width() >= SMOOTH_ICON_MIN_WIDTH
		else CanvasItem.TEXTURE_FILTER_NEAREST
	)


## 決まった寸法で描く絵（ドット絵・ボクセル絵・品のアイコン）。元画像の大きさには広がらない。
## コンテナの中では box_size が最小寸法になり、place やアンカーで置けばその矩形に収まる。
## 絵の枠はすべてここで作る（TextureRect.new() を直接使わない）。
static func fixed_icon(tex: Texture2D, box_size: Vector2 = Vector2.ZERO) -> TextureRect:
	var node := TextureRect.new()
	# expand_mode は texture より先に決める。既定のまま絵を入れると、最小寸法が元画像の大きさになる。
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.custom_minimum_size = box_size
	node.size = box_size
	if box_size != Vector2.ZERO:
		# 寸法を決めた絵は、コンテナの中でも引き伸ばさせない。
		node.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		node.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node.texture = tex
	apply_icon_filter(node, tex)
	return node


## ボクセル UI の絵（assets/sprites/ui_voxel）を box_size の枠に最近傍で描く。
static func voxel_icon(sprite_name: String, box_size: Vector2) -> TextureRect:
	var node := fixed_icon(voxel_texture(sprite_name), box_size)
	node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	return node


## アイコンを等倍で置く枠。画像が無くても幅は確保する。
static func icon_rect(icon_name: String, size: int = ICON_SIZE) -> TextureRect:
	return fixed_icon(icon_texture(icon_name), Vector2(size, size))


## 幅を自分では決めない一行の文字。長い文字は枠を押し広げず、収まらない分を「…」で切る。
## 幅は place・アンカー・コンテナのどれかで与える。
static func clipped_label(
	text: String,
	color: Color = PARCHMENT,
	size: int = 13,
	bold: bool = false,
	align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT
) -> Label:
	var node := label(text, color, size, bold)
	# clip_text は寸法より先に立てる。あとから立てても、文字幅まで広がった寸法は戻らない。
	node.clip_text = true
	node.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	node.horizontal_alignment = align
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return node


## 文字の長さで幅が変わらないボタン。幅は custom_minimum_size かコンテナの伸縮で与える。
static func clipped_button(text: String, callback: Callable, tooltip: String = "") -> Button:
	var node := button(text, callback, tooltip)
	node.clip_text = true
	node.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return node


## コンテナでない親の中で、node を rect ちょうどに置く。最小寸法も rect に合わせる。
static func place(node: Control, rect: Rect2) -> void:
	node.custom_minimum_size = rect.size
	node.position = rect.position
	node.size = rect.size


## 親の矩形の preset の位置へアンカーで張り付け、そこからのずれ（左・上・右・下の順、px）を決める。
## 親の寸法が変わっても追従する。四つとも 0 の点アンカーなら、node は最小寸法のまま
## grow_horizontal / grow_vertical の向きへ広がる。
static func anchor_to(node: Control, preset: Control.LayoutPreset, edges: Vector4) -> void:
	node.set_anchors_preset(preset)
	node.offset_left = edges.x
	node.offset_top = edges.y
	node.offset_right = edges.z
	node.offset_bottom = edges.w


## 親の四辺から inset だけ内側に張り付ける（アンカー）。親の寸法が変わっても追従する。
static func fill_parent(node: Control, inset: float = 0.0) -> void:
	anchor_to(node, Control.PRESET_FULL_RECT, Vector4(inset, inset, -inset, -inset))


## 縦にだけ流れる領域。中身の幅 content_width の右にスクロールバーの溝（SCROLL_GUTTER）を
## 確保するので、バーが出ても中身の右端は隠れない。
static func v_scroll(content_width: float, height: float) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	no_focus_scroll(scroll)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.get_v_scroll_bar().custom_minimum_size.x = SCROLL_GUTTER
	scroll.custom_minimum_size = Vector2(content_width + SCROLL_GUTTER, height)
	return scroll


## 説明欄の見出しに置く額縁つきのアイコン。中の TextureRect は "Icon" という名前で引ける。
static func icon_badge(tex: Texture2D, size: int, accent: Color) -> PanelContainer:
	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(size, size)
	badge.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_theme_stylebox_override("panel", box(INK.lerp(accent, 0.10), accent, 1, 0, 3))
	var rect := fixed_icon(tex)
	rect.name = "Icon"
	badge.add_child(rect)
	return badge


## アイコンの右に content を並べる。
static func icon_row(icon_name: String, content: Control, size: int = ICON_SIZE) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon_rect(icon_name, size))
	row.add_child(content)
	return row


static func icon_button(
	icon_name: String, text: String, callback: Callable, tooltip: String = ""
) -> Button:
	var node := button(text, callback, tooltip)
	node.icon = icon_texture(icon_name)
	apply_icon_filter(node, node.icon)
	return node


static func pill(
	text: String, bg: Color, fg: Color = PARCHMENT, icon_name: String = ""
) -> PanelContainer:
	var panel := PanelContainer.new()
	var style := box(bg, Color(fg, 0.42), 1, 0, 0)
	style.content_margin_left = 7
	style.content_margin_right = 7
	style.content_margin_top = 1
	style.content_margin_bottom = 1
	panel.add_theme_stylebox_override("panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content: Control = label(text, fg, 12)
	if icon_name != "":
		content = icon_row(icon_name, content)
	panel.add_child(content)
	return panel


class StatBar:
	extends Control
	## 枠付きの細いゲージ。value/max を fill 色で描き、中央に文字を重ねる。

	var value := 0.0
	var maximum := 1.0
	var fill := Color("b3423e")
	var back := INK_2
	var caption := ""
	var caption_size := 11
	var text_scale := 1.0

	func _init(fill_color: Color = Color("b3423e"), height: int = 12) -> void:
		fill = fill_color
		custom_minimum_size = Vector2(40, height)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_ui_text_scale(scale_factor: float) -> void:
		text_scale = scale_factor
		queue_redraw()

	func set_value(current: float, top: float, text: String = "") -> void:
		value = current
		maximum = maxf(top, 0.001)
		caption = text
		queue_redraw()

	func _draw() -> void:
		var rect := Rect2(Vector2.ZERO, size)
		draw_rect(rect, INK)
		draw_rect(rect.grow(-1), back)
		var ratio := clampf(value / maximum, 0.0, 1.0)
		if ratio > 0.0:
			var inner := rect.grow(-1)
			inner.size.x = maxf(1.0, floorf(inner.size.x * ratio))
			draw_rect(inner, fill)
			draw_rect(Rect2(inner.position, Vector2(inner.size.x, 1)), fill.lightened(0.3))
		if caption != "":
			var font: Font = get_theme_default_font()
			var font_size := maxi(1, roundi(caption_size * text_scale))
			var text_size := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
			var pos := Vector2(
				floorf((size.x - text_size.x) / 2.0),
				floorf((size.y + font.get_ascent(font_size) - font.get_descent(font_size)) / 2.0)
			)
			draw_string_outline(
				font, pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 3, INK
			)
			draw_string(font, pos, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, PARCHMENT)


static func clear_children(node: Node) -> void:
	for child: Node in node.get_children():
		node.remove_child(child)
		child.queue_free()


## スクロール領域やバーがクリックでフォーカスを奪うと矢印キーが移動に届かなくなるので無効にする。
static func no_focus_scroll(scroll: ScrollContainer) -> void:
	scroll.focus_mode = Control.FOCUS_NONE
	scroll.get_v_scroll_bar().focus_mode = Control.FOCUS_NONE
	scroll.get_h_scroll_bar().focus_mode = Control.FOCUS_NONE


static func vbox(parent: Control, separation: int = 4) -> VBoxContainer:
	var container := VBoxContainer.new()
	container.add_theme_constant_override("separation", separation)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(container)
	return container


static func hbox(parent: Control, separation: int = 6) -> HBoxContainer:
	var container := HBoxContainer.new()
	container.add_theme_constant_override("separation", separation)
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(container)
	return container


static func spacer(parent: Control) -> void:
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(gap)
