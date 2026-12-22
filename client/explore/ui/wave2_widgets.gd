extends RefCounted
## Ported from goccha ba6af630 src/view/wave2_widgets.gd; only res:// paths differ.
## ボクセル UI の共通部品群。
## 外枠は 9-slice タイル描画、内側の数値枠は彫り込み、押せるボタンは段付き平板で揃える。

const UiStyle := preload("res://explore/ui/ui_style.gd")
const UiVoxelGauge := preload("res://explore/ui/ui_voxel_gauge.gd")

const CELL_SIZE := Vector2(52, 55)
const MAT_CELL_SIZE := Vector2(52, 52)
const PAPER_INK := Color("3a2a1c")
const PAPER_DIM := Color("6d5740")
const DARK_INK := Color("3d2606")
const STONE_INK := Color("3a3026")
const KEYCAP_INK := Color("3d3328")

## 各 9-slice スプライトの (left, top, right, bottom) マージン。
const SLICE_MARGINS := {
	"hud_panel": Vector4i(36, 28, 36, 28),
	"hotbar_frame": Vector4i(36, 28, 36, 28),
	"hud_panel_clean": Vector4i(24, 28, 24, 28),
	"hotbar_frame_clean": Vector4i(24, 28, 24, 28),
	"folio_frame": Vector4i(40, 44, 40, 44),
	"crate_frame": Vector4i(40, 44, 40, 44),
	"shroud_frame": Vector4i(40, 44, 40, 44),
	"ledger_frame": Vector4i(40, 44, 40, 44),
	"board_frame": Vector4i(36, 48, 36, 44),
	"stele_frame": Vector4i(32, 36, 32, 34),
	"popup_frame": Vector4i(16, 20, 16, 18),
	"col_well": Vector4i(8, 8, 8, 12),
	"plate_carved": Vector4i(8, 8, 8, 14),
	"plate_suede": Vector4i(12, 12, 12, 20),
	"plate_suede_on": Vector4i(12, 12, 12, 20),
	"plate_suede_locked": Vector4i(12, 12, 12, 20),
	"slip_parchment": Vector4i(10, 10, 12, 14),
	"banner_crimson": Vector4i(10, 0, 10, 0),
	"banner_ochre": Vector4i(10, 0, 10, 0),
	"cta_brass": Vector4i(8, 5, 8, 15),
	"slab_wood": Vector4i(8, 5, 8, 15),
	"slab_walnut": Vector4i(8, 5, 8, 15),
	"slab_stone": Vector4i(8, 5, 8, 15),
	"sec_btn": Vector4i(8, 5, 8, 15),
	"keycap": Vector4i(4, 4, 4, 8),
	"dock_slot": Vector4i(6, 6, 6, 12),
	"dock_slot_on": Vector4i(6, 6, 6, 12),
	"mini_slot": Vector4i(5, 5, 5, 10),
	"mini_slot_on": Vector4i(5, 5, 5, 10),
	"tray_walnut": Vector4i(8, 8, 8, 12),
	"btn_slab": Vector4i(6, 5, 6, 8),
	"btn_slab_hover": Vector4i(6, 5, 6, 8),
	"btn_slab_pressed": Vector4i(6, 5, 6, 8),
	"btn_slab_disabled": Vector4i(6, 5, 6, 8),
	"btn_slab_brass": Vector4i(6, 5, 6, 8),
	"btn_slab_stone": Vector4i(6, 5, 6, 8),
	"btn_slab_stone_hover": Vector4i(6, 5, 6, 8),
	"t2_tab_on": Vector4i(4, 4, 4, 2),
	"t2_tab_hover": Vector4i(4, 4, 4, 2),
	"t2_tab_off": Vector4i(4, 4, 4, 2),
}

## 各枠の標準内側余白 (left, top, right, bottom)。
const DEFAULT_PADS := {
	"hud_panel": Vector4i(16, 16, 16, 22),
	"hotbar_frame": Vector4i(14, 10, 10, 12),
	"hud_panel_clean": Vector4i(16, 16, 16, 20),
	"folio_frame": Vector4i(22, 20, 22, 35),
	"crate_frame": Vector4i(22, 26, 22, 34),
	"shroud_frame": Vector4i(22, 26, 22, 34),
	"ledger_frame": Vector4i(24, 26, 24, 36),
	"board_frame": Vector4i(24, 28, 24, 34),
	"stele_frame": Vector4i(24, 26, 24, 28),
	"popup_frame": Vector4i(12, 12, 12, 14),
	"col_well": Vector4i(6, 6, 6, 8),
	"plate_carved": Vector4i(8, 6, 8, 9),
	"plate_suede": Vector4i(8, 6, 8, 12),
	"plate_suede_on": Vector4i(8, 6, 8, 12),
	"plate_suede_locked": Vector4i(8, 6, 8, 12),
	"slip_parchment": Vector4i(10, 8, 10, 12),
	"banner_crimson": Vector4i(14, 4, 14, 8),
	"banner_ochre": Vector4i(14, 4, 14, 8),
	"cta_brass": Vector4i(12, 5, 12, 11),
	"slab_wood": Vector4i(10, 2, 10, 11),
	"slab_walnut": Vector4i(10, 5, 10, 8),
	"slab_stone": Vector4i(10, 2, 10, 11),
	"sec_btn": Vector4i(10, 2, 10, 11),
	"keycap": Vector4i(6, 4, 6, 8),
	"dock_slot": Vector4i(4, 3, 4, 8),
	"dock_slot_on": Vector4i(4, 3, 4, 8),
	"mini_slot": Vector4i(3, 2, 3, 6),
	"mini_slot_on": Vector4i(3, 2, 3, 6),
	"tray_walnut": Vector4i(8, 6, 8, 10),
	"btn_slab": Vector4i(8, 1, 8, 5),
	"btn_slab_hover": Vector4i(8, 1, 8, 5),
	"btn_slab_pressed": Vector4i(8, 3, 8, 3),
	"btn_slab_disabled": Vector4i(8, 2, 8, 4),
	"btn_slab_brass": Vector4i(8, 1, 8, 5),
	"btn_slab_stone": Vector4i(8, 1, 8, 5),
	"btn_slab_stone_hover": Vector4i(8, 1, 8, 5),
	"t2_tab_on": Vector4i(6, 2, 6, 2),
	"t2_tab_hover": Vector4i(6, 2, 6, 2),
	"t2_tab_off": Vector4i(6, 2, 6, 2),
}

const STAT_TINTS := {
	"str": Color("d66848"),
	"dex": Color("70c4a0"),
	"vit": Color("e2687a"),
	"per": Color("e8b84a"),
	"int": Color("74a4f0"),
	"cha": Color("c88ae8"),
}


static func frame_box(
	sprite_name: String,
	pad_override: Vector4i = Vector4i(-1, -1, -1, -1),
	modulate: Color = Color.WHITE
) -> StyleBox:
	var margins: Vector4i = SLICE_MARGINS.get(sprite_name, Vector4i(12, 12, 12, 12))
	var pad: Vector4i = (
		pad_override
		if pad_override.x >= 0
		else DEFAULT_PADS.get(sprite_name, Vector4i(10, 8, 10, 10))
	)
	return UiStyle.voxel_box_tiled(sprite_name, margins, pad, modulate)


## 確認系モーダルの土台。owner を画面全面の入力止めにして暗幕を敷き、中央に石碑枠を置いて返す。
## owner は閉じた状態（visible = false）で始まる。
static func modal_stele(
	owner: Control, panel_width: float, backdrop_alpha: float
) -> PanelContainer:
	owner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	owner.mouse_filter = Control.MOUSE_FILTER_STOP
	owner.mouse_force_pass_scroll_events = false
	owner.visible = false
	var backdrop := ColorRect.new()
	backdrop.color = Color(UiStyle.INK, backdrop_alpha)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	owner.add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	owner.add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(panel_width, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", frame_box("stele_frame"))
	center.add_child(panel)
	return panel


static func stat_tint(stat_key: String) -> Color:
	return STAT_TINTS.get(stat_key, UiStyle.WHEAT)


static func stat_icon(stat_key: String, box_size: Vector2 = Vector2(24, 27)) -> TextureRect:
	return UiStyle.voxel_icon("stat_" + stat_key, box_size)


static func weight_icon_name(encumbrance: String) -> String:
	match encumbrance:
		"overloaded":
			return "weight_overload"
		"overburdened":
			return "weight_over"
		_:
			return "weight_normal"


static func weight_icon(encumbrance: String, box_size: Vector2 = Vector2(20, 22)) -> TextureRect:
	return UiStyle.voxel_icon(weight_icon_name(encumbrance), box_size)


## 体力ゲージの 3 色（上・中・下）。満腹度が「飢餓」のときもこの赤を使う。
static func paint_hp_gauge(gauge: UiVoxelGauge) -> void:
	gauge.set_palette(Color("e25c50"), Color("bc3b32"), Color("82221c"))


static func paint_sp_gauge(gauge: UiVoxelGauge) -> void:
	gauge.set_palette(Color("66b2f2"), Color("3a7ec2"), Color("235286"))


## 満腹度ゲージを、段階の名前（stats.hunger_tier）で塗る。満腹・通常は黄、空腹は橙、飢餓は赤。
static func paint_hunger_gauge(gauge: UiVoxelGauge, tier: String) -> void:
	match tier:
		"空腹":
			gauge.set_palette(Color("e89e48"), Color("c67228"), Color("804314"))
		"飢餓":
			paint_hp_gauge(gauge)
		_:
			gauge.set_palette(Color("e8b95a"), Color("c68e32"), Color("865c1b"))


static func clock_sprite_name(hour: int) -> String:
	return "clock_%02d" % posmod(hour, 24)


static func slab_button(
	text: String,
	sprite_name: String,
	callback: Callable,
	min_height: float = 34.0,
	tooltip: String = "",
	text_color: Color = Color(-1, 0, 0)
) -> Button:
	var btn := UiStyle.button(text, callback, tooltip)
	btn.custom_minimum_size.y = min_height
	btn.add_theme_font_override("font", UiStyle.bold_font())
	btn.add_theme_font_size_override("font_size", 12)
	var fg := text_color
	if fg.r < 0.0:
		if sprite_name == "cta_brass":
			fg = DARK_INK
		elif sprite_name == "slab_stone":
			fg = STONE_INK
		else:
			fg = Color("fff3da")
	var pad: Vector4i = DEFAULT_PADS.get(sprite_name, Vector4i(10, 5, 10, 11))
	btn.add_theme_stylebox_override("normal", frame_box(sprite_name, pad, Color.WHITE))
	btn.add_theme_stylebox_override(
		"hover", frame_box(sprite_name, pad, Color(1.12, 1.12, 1.12, 1.0))
	)
	btn.add_theme_stylebox_override(
		"pressed", frame_box(sprite_name, pad, Color(0.92, 0.92, 0.92, 1.0))
	)
	btn.add_theme_stylebox_override(
		"disabled", frame_box(sprite_name, pad, Color(0.42, 0.40, 0.38, 0.72))
	)
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg)
	btn.add_theme_color_override("font_pressed_color", fg)
	btn.add_theme_color_override("font_disabled_color", Color("7a6d60"))
	return btn


static func _sprite_box(
	sprite_name: String, mod: Color, trim_top: int = 0, trim_h: int = 0
) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	var tex := UiStyle.voxel_texture(sprite_name)
	box.texture = tex
	box.modulate_color = mod
	if tex != null and trim_h > 0:
		box.region_rect = Rect2(0.0, float(trim_top), float(tex.get_width()), float(trim_h))
	return box


## 22〜28px の小ボタン向け細ボクセル平板 StyleBox。上端の透明余白 3px を除いて等倍配置する。
static func compact_slab_box(
	sprite_name: String, pad: Vector4i = Vector4i(-1, -1, -1, -1), mod: Color = Color.WHITE
) -> StyleBox:
	var box := frame_box(sprite_name, pad, mod)
	if box is StyleBoxTexture:
		var sbox := box as StyleBoxTexture
		if sbox.texture != null:
			sbox.region_rect = Rect2(0.0, 3.0, float(sbox.texture.get_width()), 26.0)
	return box


## 小ボタンへ細ボクセル平板（胡桃／真鍮／石灰岩）の通常・ホバー・押下・無効をまとめて張る。
static func style_compact_slab(
	btn: Button, stone: bool = false, active: bool = false, min_h: float = 26.0
) -> Button:
	if min_h > 0.0:
		btn.custom_minimum_size.y = maxf(btn.custom_minimum_size.y, min_h)
	btn.add_theme_font_override("font", UiStyle.bold_font())
	btn.add_theme_font_size_override("font_size", 11)
	var norm_name := "btn_slab_brass" if active else ("btn_slab_stone" if stone else "btn_slab")
	var hov_name := (
		"btn_slab_brass" if active else ("btn_slab_stone_hover" if stone else "btn_slab_hover")
	)
	var prs_name := "btn_slab_brass" if active else "btn_slab_pressed"
	btn.add_theme_stylebox_override("normal", compact_slab_box(norm_name))
	btn.add_theme_stylebox_override(
		"hover",
		compact_slab_box(
			hov_name, Vector4i(-1, -1, -1, -1), Color(1.1, 1.1, 1.1, 1.0) if active else Color.WHITE
		)
	)
	btn.add_theme_stylebox_override(
		"pressed",
		compact_slab_box(
			prs_name,
			Vector4i(-1, -1, -1, -1),
			Color(0.92, 0.92, 0.92, 1.0) if active else Color.WHITE
		)
	)
	btn.add_theme_stylebox_override("disabled", compact_slab_box("btn_slab_disabled"))
	var fg := DARK_INK if active else (Color("f0ebe0") if stone else Color("f2e4ce"))
	var fg_hov := DARK_INK if active else Color("fff8e2")
	btn.add_theme_color_override("font_color", fg)
	btn.add_theme_color_override("font_hover_color", fg_hov)
	btn.add_theme_color_override("font_pressed_color", fg_hov)
	btn.add_theme_color_override("font_disabled_color", Color("7a6858"))
	return btn


## 細ボクセルの天面へ直接「×」を彫り込んだ閉じるボタン（CloseButton）。「×」は絵だけで、文字は持たない。
static func voxel_close_button(
	callback: Callable, btn_size: Vector2 = Vector2(24.0, 26.0), tooltip: String = "閉じる (Esc)"
) -> Button:
	var btn := UiStyle.button("", callback, tooltip)
	btn.name = "CloseButton"
	btn.custom_minimum_size = btn_size
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.add_theme_stylebox_override("normal", _sprite_box("btn_close", Color.WHITE, 3, 26))
	btn.add_theme_stylebox_override("hover", _sprite_box("btn_close_hover", Color.WHITE, 3, 26))
	btn.add_theme_stylebox_override("pressed", _sprite_box("btn_close_pressed", Color.WHITE, 3, 26))
	return btn


static func sprite_button(
	normal_sprite: String,
	disabled_sprite: String,
	callback: Callable,
	btn_size: Vector2 = Vector2(24, 28),
	tooltip: String = ""
) -> Button:
	var btn := UiStyle.button("", callback, tooltip)
	btn.custom_minimum_size = btn_size
	var dis := disabled_sprite if disabled_sprite != "" else normal_sprite
	btn.add_theme_stylebox_override("normal", _sprite_box(normal_sprite, Color.WHITE))
	btn.add_theme_stylebox_override(
		"hover", _sprite_box(normal_sprite, Color(1.12, 1.12, 1.12, 1.0))
	)
	btn.add_theme_stylebox_override(
		"pressed", _sprite_box(normal_sprite, Color(0.9, 0.9, 0.9, 1.0))
	)
	btn.add_theme_stylebox_override("disabled", _sprite_box(dis, Color.WHITE))
	return btn


## 頁内フィルタ用の文字タブ。選択中だけ下端に真鍮 2px 下線を引く。
static func style_text_tab(btn: Button, active: bool, dim_fg: Color = Color("bca68e")) -> void:
	btn.set_pressed_no_signal(active)
	if active:
		btn.add_theme_font_override("font", UiStyle.bold_font())
	else:
		btn.remove_theme_font_override("font")
	btn.add_theme_font_size_override("font_size", 11)
	btn.add_theme_color_override("font_color", Color("fff8e2") if active else dim_fg)
	btn.add_theme_color_override("font_hover_color", Color("fff8e2"))
	btn.add_theme_color_override("font_pressed_color", Color("fff8e2"))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.24, 0.17, 0.12, 0.35) if active else Color.TRANSPARENT
	normal.border_color = Color("e8ba54") if active else Color(0.35, 0.25, 0.18, 0.5)
	normal.border_width_bottom = 2 if active else 1
	normal.content_margin_left = 7
	normal.content_margin_right = 7
	normal.content_margin_top = 3
	normal.content_margin_bottom = 4
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(0.30, 0.21, 0.15, 0.55)
	hover.border_color = Color("f2d492") if active else Color("c89652")
	hover.border_width_bottom = 2 if active else 1
	hover.content_margin_left = 7
	hover.content_margin_right = 7
	hover.content_margin_top = 3
	hover.content_margin_bottom = 4
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", normal)
	btn.add_theme_stylebox_override("hover_pressed", hover)


## 窓の下端に添える操作キーヒント行。pairs は [["Esc", "閉じる"], ...] の配列。
static func key_hint_bar(pairs: Array) -> PanelContainer:
	var bar := PanelContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := UiStyle.box(Color(0.06, 0.045, 0.035, 0.80), Color(0.34, 0.26, 0.20, 0.72), 1, 0, 0)
	bg.content_margin_left = 8
	bg.content_margin_right = 8
	bg.content_margin_top = 2
	bg.content_margin_bottom = 2
	bar.add_theme_stylebox_override("panel", bg)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	bar.add_child(row)
	for pair: Array in pairs:
		row.add_child(key_hint_item(str(pair[0]), str(pair[1])))
	return bar


static func key_hint_item(key_text: String, caption: String, font_size: int = 11) -> HBoxContainer:
	return _key_group(PackedStringArray([key_text]), caption, font_size)


static func _key_group(keys: PackedStringArray, caption: String, font_size: int) -> HBoxContainer:
	var item := HBoxContainer.new()
	item.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item.add_theme_constant_override("separation", 3)
	for key_text: String in keys:
		if key_text != "":
			var cap := keycap(key_text)
			cap.custom_minimum_size = Vector2(22, 24)
			item.add_child(cap, true)
	if caption != "":
		var label := UiStyle.label(caption, UiStyle.PARCHMENT, font_size)
		align_key_caption(label)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_child(label)
	return item


static func key_hint_flow(pairs: Array, font_size: int = 11) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_theme_constant_override("h_separation", 10)
	flow.add_theme_constant_override("v_separation", 2)
	for pair: Array in pairs:
		if pair[0] is PackedStringArray:
			var group: PackedStringArray = pair[0]
			flow.add_child(_key_group(group, str(pair[1]), font_size))
		elif pair[0] != "":
			flow.add_child(key_hint_item(str(pair[0]), str(pair[1]), font_size))
	return flow


## The key face sits above the midpoint of the sprite because of its lower bevel.
static func align_key_caption(label: Label, sprite: String = "keycap") -> void:
	var pads: Vector4i = DEFAULT_PADS[sprite]
	var margin := StyleBoxEmpty.new()
	margin.content_margin_bottom = pads.w - pads.y
	label.add_theme_stylebox_override("normal", margin)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


static func keycap(text: String) -> PanelContainer:
	var cap := _key_label(text, KEYCAP_INK, frame_box("keycap"))
	cap.custom_minimum_size = Vector2(24, 26)
	return cap


## ボタン内は同じインクでキーの輪郭だけを描く。
static func key_mark(text: String, ink: Color) -> PanelContainer:
	var line := StyleBoxFlat.new()
	line.draw_center = false
	line.anti_aliasing = false
	line.border_color = Color(ink, 0.62)
	line.set_border_width_all(1)
	line.content_margin_left = 4
	line.content_margin_right = 4
	var mark := _key_label(text, ink, line)
	mark.custom_minimum_size = Vector2(18, 18)
	return mark


static func _key_label(text: String, ink: Color, style: StyleBox) -> PanelContainer:
	var cap := PanelContainer.new()
	cap.name = "Keycap"
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cap.add_theme_stylebox_override("panel", style)
	var lbl := UiStyle.label(text, ink, 11, true)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cap.add_child(lbl)
	return cap


static func button_row(btn: Button, inset: int = 10) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var style := btn.get_theme_stylebox("normal")
	row.offset_left = inset
	row.offset_right = -inset
	row.offset_top = style.get_margin(SIDE_TOP)
	row.offset_bottom = -style.get_margin(SIDE_BOTTOM)
	row.add_theme_constant_override("separation", 8)
	btn.add_child(row)
	return row


static func keycap_slab_button(
	label_text: String,
	key_text: String,
	sprite_name: String,
	callback: Callable,
	min_height: float = 38.0,
	tooltip: String = "",
	text_color: Color = Color(-1, 0, 0)
) -> Button:
	var btn := slab_button("", sprite_name, callback, maxf(min_height, 38.0), tooltip, text_color)
	var fg := btn.get_theme_color("font_color")
	var row := button_row(btn, 8)
	row.name = "KeycapRow"
	var lbl := UiStyle.label(label_text, fg, 12, true)
	lbl.name = "Caption"
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(lbl)
	var kc := key_mark(key_text, fg)
	kc.visible = key_text != ""
	row.add_child(kc)
	# The row needs the scene's font metrics before it can report its width.
	UiStyle.wire(row.ready, _fit_key_button.bind(btn))
	return btn


static func _fit_key_button(btn: Button) -> void:
	var row := btn.get_node("KeycapRow") as HBoxContainer
	var width := row.get_combined_minimum_size().x + row.offset_left - row.offset_right
	btn.custom_minimum_size.x = maxf(btn.custom_minimum_size.x, width)


static func set_button_caption(btn: Button, text: String, min_width: float = 0.0) -> void:
	var row := btn.get_node("KeycapRow") as HBoxContainer
	var caption := row.get_node("Caption") as Label
	caption.text = text
	btn.custom_minimum_size.x = min_width
	_fit_key_button(btn)


static func set_button_key(btn: Button, text: String) -> void:
	var row := btn.get_node("KeycapRow") as HBoxContainer
	var cap := row.get_node("Keycap") as PanelContainer
	var label := cap.get_child(0) as Label
	if label.text == text and cap.visible == (text != ""):
		return
	label.text = text
	cap.visible = text != ""
	btn.custom_minimum_size.x = 0
	_fit_key_button(btn)


static func section_heading(
	title: String,
	color: Color = UiStyle.WHEAT,
	rule_dark: Color = Color("17100c"),
	rule_light: Color = Color("4b3527")
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 7)
	var lbl := UiStyle.label(title, color, 14)
	lbl.add_theme_font_override("font", UiStyle.Fonts.face(UiStyle.Fonts.SECTION))
	row.add_child(lbl)
	var rule_wrap := VBoxContainer.new()
	rule_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rule_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rule_wrap.add_theme_constant_override("separation", 0)
	var top_line := ColorRect.new()
	top_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_line.color = rule_dark
	top_line.custom_minimum_size = Vector2(8, 2)
	var bot_line := ColorRect.new()
	bot_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bot_line.color = rule_light
	bot_line.custom_minimum_size = Vector2(8, 1)
	rule_wrap.add_child(top_line)
	rule_wrap.add_child(bot_line)
	row.add_child(rule_wrap)
	return row


static func carved_well(
	title: String,
	value_text: String,
	value_color: Color = UiStyle.PARCHMENT,
	sub_text: String = "",
	stat_key: String = "",
	centered: bool = false
) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", frame_box("plate_carved"))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	panel.add_child(row)
	if stat_key != "":
		row.add_child(stat_icon(stat_key, Vector2(24, 27)))
	var col := VBoxContainer.new()
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	row.add_child(col)
	var heading := UiStyle.clipped_label(title, Color("a99e87"), 10, true)
	col.add_child(heading)
	var val_row := HBoxContainer.new()
	if centered:
		heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		val_row.alignment = BoxContainer.ALIGNMENT_CENTER
	val_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	val_row.add_theme_constant_override("separation", 4)
	col.add_child(val_row)
	var val_lbl := UiStyle.label(value_text, value_color, 16, true)
	val_lbl.name = "Value"
	val_row.add_child(val_lbl)
	if sub_text != "":
		var sub_lbl := UiStyle.label(sub_text, UiStyle.STONE_LIGHT, 11, false)
		sub_lbl.name = "Sub"
		sub_lbl.size_flags_vertical = Control.SIZE_SHRINK_END
		val_row.add_child(sub_lbl)
	return panel


static func star_row(rank: int, max_rank: int, size_px: int = 14) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 1)
	for i: int in max_rank:
		var sprite := "star_on" if i < rank else "star_off"
		var icon := UiStyle.voxel_icon(sprite, Vector2(size_px, size_px))
		if i >= rank:
			icon.modulate = Color(1.42, 1.35, 1.26, 0.92)
		row.add_child(icon)
	return row


static func pip_row(
	base_count: int, current_count: int, max_count: int, pip_size: Vector2 = Vector2(9, 14)
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 2)
	for i: int in range(1, max_count + 1):
		var sprite := "pip_off"
		if i <= base_count:
			sprite = "pip_base"
		elif i <= current_count:
			sprite = "pip_add"
		row.add_child(UiStyle.voxel_icon(sprite, pip_size))
	return row


static func delta_row(
	label_text: String,
	before_text: String,
	after_text: String,
	improved: bool,
	neutral: bool = false,
	note_text: String = ""
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 6)
	var key_lbl := UiStyle.label(label_text, UiStyle.STONE_LIGHT, 11, true)
	key_lbl.custom_minimum_size.x = 46
	row.add_child(key_lbl)
	var before_lbl := UiStyle.label(before_text, UiStyle.STONE_LIGHT, 11)
	before_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	before_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(before_lbl)
	row.add_child(UiStyle.label("->", UiStyle.INK_4, 10))
	var after_color := UiStyle.PARCHMENT
	if not neutral:
		after_color = UiStyle.SPRING if improved else UiStyle.ROSE
	row.add_child(UiStyle.label(after_text, after_color, 12, true))
	if not neutral:
		var arrow := "delta_gain" if improved else "delta_loss"
		row.add_child(UiStyle.voxel_icon(arrow, Vector2(14, 14)))
	if note_text != "":
		row.add_child(UiStyle.label(note_text, UiStyle.WHEAT, 10, true))
	return row


static func banner(title: String, crimson: bool = true) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size.y = 36
	var sprite := "banner_crimson" if crimson else "banner_ochre"
	panel.add_theme_stylebox_override("panel", frame_box(sprite))
	var fg := Color("fff0e2") if crimson else Color("2e1e06")
	var lbl := UiStyle.label(title, fg, 14, true)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(lbl)
	return panel


## 休止中・帰還確認など、危険や警告ではない静かな石板見出し（真鍮・深紅を使わない）。
static func stone_banner(title: String, large: bool = false) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size.y = 34
	panel.add_theme_stylebox_override("panel", frame_box("plate_carved", Vector4i(14, 6, 14, 8)))
	var lbl := UiStyle.label(title, UiStyle.WHEAT, 14, true)
	if large:
		UiStyle.apply_display(lbl)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(lbl)
	return panel


static func attach_keycap(btn: Button, key_text: String) -> void:
	if key_text == "":
		return
	var holder := button_row(btn)
	holder.name = "KeycapOverlay"
	holder.alignment = BoxContainer.ALIGNMENT_END
	holder.add_child(key_mark(key_text, btn.get_theme_color("font_color")))


static func mat_grid_box() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color("221712")
	style.border_color = Color("17100c")
	style.set_border_width_all(1)
	style.set_content_margin_all(2)
	return style


static func cell_box(selected: bool, pit_sprite: String = "socket_pit") -> StyleBox:
	if selected:
		return UiStyle.voxel_box("hotbar_active_brass", 6, 4, 4)
	if pit_sprite == "mat":
		var style := StyleBoxFlat.new()
		style.bg_color = Color("241914")
		style.border_color = Color("17100c")
		style.set_border_width_all(1)
		style.set_content_margin_all(4)
		return style
	return UiStyle.voxel_box(pit_sprite, 6, 4, 4)
