extends PanelContainer
## ホバーで出す品の調査カード。popup_frame の枠に名前・種別・説明・比較を縦に並べる。
## v1 src/view/hud_inspection.gd（ba6af630）のホバーカード（264px、120ms 待ち、マウスの右下、
## 画面端で反転）を移した。文面は観測の行が持つ公開の文字列だけで作る。

const Contract := preload("bag_rows.gd")
const Durability := preload("durability_gauge.gd")
const Items := preload("item_text.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const ITEM_DELAY_MS := 120
const MARGIN := 12.0
## v1 の本文の幅（カード 264px の内側）。
const TEXT_WIDTH := 240.0
## 最後の行がいちばん長い行のこの割合より短ければ、一字や一語だけが残ったとみなす。
const STRAY_LINE := 0.25
## 項目の区切り。行はここで折り、「0.31 秒」のような値と単位は離さない。
const SEPARATORS := ["　", " · "]

## 比較の差一つの見出し・単位・向き。時間と重さは小さいほど有利。順は v1 item_compare.gd と同じく
## 威力・速さ・重さ。防具は厚さと硬さで、剣と防具の硬さは同じ物差し。
const DELTAS := [
	["force", "勢い", true], ["thickness", "厚さ", true], ["hardness", "硬さ", true], ["reach", "間合い", true],
	["windup_ticks", "予備", false], ["recovery_ticks", "硬直", false],
]
const GAUGE_HEIGHT := 14
const GAUGE_TEXT := 12
const CHIP_ICON := 12.0
const CHIP_GAP := 3
const CHIP_SPACING := 6
## v1 の枠の幅。文字の幅との差は縁で、縁は太らせない。
const CARD_WIDTH := 264.0
## 小さな窓で文字を戻す倍率の上限。v1 の文字サイズ設定（ui_text_scale.gd）のいちばん大きい段。
const MAX_ZOOM := 1.4

## 窓が縮めた分だけ、このカードの文字と幅を戻す倍率。等倍以上の窓では 1 で、v1 の寸法のまま。
var _zoom := 1.0
var _shown: Callable
var _body: VBoxContainer
var _deadline := 0
var _pending: Callable
var source := 0


func _init() -> void:
	name = "InspectionCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(CARD_WIDTH, 0)
	z_index = 8
	add_theme_stylebox_override("panel", Wave2Widgets.frame_box("popup_frame"))
	_body = UiStyle.vbox(self, 3)
	visible = false


## 同じ品へ何度呼んでもよい。別の品なら待ち時間からやり直す。
func watch(id: int, content: Callable) -> void:
	if id == source and (visible or _pending.is_valid()):
		if visible:
			_fill(content)
		else:
			_pending = content
		return
	hide_card()
	source = id
	_pending = content
	_deadline = Time.get_ticks_msec() + ITEM_DELAY_MS


func hide_card() -> void:
	source = 0
	_pending = Callable()
	_shown = Callable()
	visible = false


func layout(view: Vector2, mouse: Vector2) -> void:
	if _pending.is_valid() and Time.get_ticks_msec() >= _deadline:
		_fill(_pending)
		_pending = Callable()
	if not visible:
		return
	if _window_zoom() != _zoom:
		_fill(_shown)
	var card := get_combined_minimum_size()
	var pos := mouse + Vector2(22, 22)
	if pos.x + card.x > view.x - MARGIN:
		pos.x = mouse.x - card.x - 16
	if pos.y + card.y > view.y - MARGIN:
		pos.y = mouse.y - card.y - 16
	var margin := Vector2(MARGIN, MARGIN)
	size = card
	position = pos.clamp(margin, (view - card - margin).max(margin)).floor()


## 論理 1 の長さが窓の何画素になるかから決める。縮んだ窓でも、等倍の窓と同じ画素数で読める。
func _window_zoom() -> float:
	var shrunk := get_viewport().get_final_transform().get_scale().y if is_inside_tree() else 1.0
	return clampf(1.0 / shrunk, 1.0, MAX_ZOOM) if shrunk > 0.0 else 1.0


## content は行の並びを返す。行は [文字, 色, 大きさ, 太字] か、差の札 [[文字, 有利か], ...] か、
## 耐久のゲージ [耐久]。
func _fill(content: Callable) -> void:
	_shown = content
	_zoom = _window_zoom()
	var width := TEXT_WIDTH * _zoom
	custom_minimum_size.x = CARD_WIDTH - TEXT_WIDTH + width
	UiStyle.clear_children(_body)
	for row: Array in content.call():
		if row[0] is Array:
			_add_chips(row, width)
			continue
		if row[0] is Dictionary:
			_add_gauge(row[0], width)
			continue
		var node := UiStyle.label(str(row[0]), row[1], roundi(row[2] * _zoom), row[3])
		node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		node.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_body.add_child(node)
		node.text = pack(node.text, node.get_theme_font("font"), node.get_theme_font_size("font_size"), width)
		node.custom_minimum_size = Vector2(wrap_width(node, width), 0)
		# 折り返す Label の高さは今の幅で決まり、幅を変えても前の高さを覚えている。器が並べる前に
		# 幅を渡して測り直させないと、カードは一字ずつ折った高さで現れる。
		node.size = node.custom_minimum_size
		node.update_minimum_size()
	visible = _body.get_child_count() != 0


func _add_gauge(left: Dictionary, width: float) -> void:
	var bar := Durability.gauge(left, roundi(GAUGE_HEIGHT * _zoom), Durability.caption(left))
	bar.caption_size = roundi(GAUGE_TEXT * _zoom)
	bar.custom_minimum_size.x = width
	_body.add_child(bar)


## v1 の差の札。有利・不利の矢印と文字を、本文の幅に入るだけ横に並べる。器の折り返しは高さが
## 一拍遅れて決まるので、行はここで分ける。
func _add_chips(chips: Array, room: float) -> void:
	var icon := roundf(CHIP_ICON * _zoom)
	var line: HBoxContainer = null
	var used := 0.0
	for chip: Array in chips:
		var better: bool = chip[1]
		var node := UiStyle.label(str(chip[0]), UiStyle.SPRING if better else UiStyle.ROSE, roundi(11 * _zoom), true)
		var width := icon + CHIP_GAP + _width(node.get_theme_font("font"), node.text, node.get_theme_font_size("font_size"))
		if line == null or used + CHIP_SPACING + width > room:
			line = UiStyle.hbox(_body, CHIP_SPACING)
			used = width
		else:
			used += CHIP_SPACING + width
		var entry := UiStyle.hbox(line, CHIP_GAP)
		entry.add_child(UiStyle.voxel_icon("delta_gain" if better else "delta_loss", Vector2(icon, icon)))
		entry.add_child(node)


## 区切りで分かれた項目を、本文の幅に入るだけ一行に並べる。入らない項目は丸ごと次の行へ送る。
static func pack(text: String, font: Font, font_size: int, room: float) -> String:
	for separator: String in SEPARATORS:
		if not text.contains(separator):
			continue
		var lines := PackedStringArray()
		for part in text.split(separator, false):
			var joined := part if lines.is_empty() else lines[-1] + separator + part
			if not lines.is_empty() and _width(font, joined, font_size) <= room:
				lines[-1] = joined
			else:
				lines.append(part)
		return "\n".join(lines)
	return text


## 文は v1 と同じ本文の幅で折る。最後の行に一字や一語だけが残るときだけ、行数を変えずに、
## 残らない最も広い幅まで狭める。
static func wrap_width(node: Label, room: float) -> float:
	var full := line_widths(node, room)
	var width := room
	while width > room * 0.5:
		var lines := line_widths(node, width)
		if lines.size() != full.size():
			break
		var widest := 0.0
		for line in lines:
			widest = maxf(widest, line)
		if lines.size() < 2 or lines[-1] >= widest * STRAY_LINE:
			return width
		width -= 4.0
	return room


## node の文字を width で折った各行の幅（Label の AUTOWRAP_WORD_SMART と同じ切れ目）。
static func line_widths(node: Label, width: float) -> PackedFloat32Array:
	var font := node.get_theme_font("font")
	var font_size := node.get_theme_font_size("font_size")
	var server := TextServerManager.get_primary_interface()
	var shaped := server.create_shaped_text()
	server.shaped_text_add_string(shaped, node.text, font.get_rids(), font_size)
	var breaks := server.shaped_text_get_line_breaks(shaped, width, 0,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE)
	server.free_rid(shaped)
	var widths := PackedFloat32Array()
	for i in range(0, breaks.size(), 2):
		widths.append(_width(font, node.text.substr(breaks[i], breaks[i + 1] - breaks[i]), font_size))
	return widths


static func _width(font: Font, text: String, font_size: int) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x


## 品の行から、v1 _item_detail_rows と _add_comparison の並びで文面を作る。
## retry は再鑑定までの文言（無ければ空）。
static func item_rows(row: Contract.Row, bag: Contract.Bag, retry: String) -> Array:
	var lines: Array = [[Items.title(row), Items.ink(row, UiStyle.PARCHMENT if row.identified else UiStyle.WHEAT), 13, true]]
	var facts := PackedStringArray()
	facts.append("鑑定済み" if row.identified else "未鑑定")
	if Items.SLOTS.has(row.slot):
		facts.append(Items.SLOTS[row.slot] + ("・装備中" if row.equipped else ""))
	facts.append(EncumbranceView.grams(row.weight_g))
	facts.append("%d×%d マス" % [row.size.x, row.size.y])
	lines.append([" · ".join(facts), UiStyle.STONE_LIGHT, 12, false])
	lines.append_array(_worth(row, UiStyle.PARCHMENT_DIM, 12))
	lines.append_array(_durability(row))
	if not row.identified and retry != "":
		lines.append([retry, UiStyle.GOLD_LIGHT, 12, false])
	if not row.equipped and row.slot != "":
		var worn := bag.worn(row.slot)
		if worn != null and not row.gear.is_empty() and not worn.gear.is_empty():
			# 数値は今効いているもの。壊れた武器なら素手、壊れた防具なら守り無しとの差になる。
			var state := "・" + Durability.WORDS.broken if _broken(worn) else ""
			lines.append(["▶ 比較（装備中の%s%s）" % [Items.title(worn), state], UiStyle.SKY_LIGHT, 11, false])
			var chips := deltas(row, worn)
			lines.append(chips if not chips.is_empty() else ["性能差なし", UiStyle.STONE_LIGHT, 11, false])
		elif worn != null:
			# 片方でも性能が分からなければ差を一つも出さない。重さは未鑑定でも本当の値で、上の行に出ている。
			lines.append(["▶ 現在の装備　" + Items.title(worn), UiStyle.SKY_LIGHT, 11, false])
			lines.append_array(_worth(worn, UiStyle.STONE_LIGHT, 11))
			lines.append_array(_durability(worn))
	return lines


static func _broken(row: Contract.Row) -> bool:
	return row.durability.get("condition") == "broken"


## 品の性能の行。壊れた品のものは今は効いていないので、色を落とす。
static func _worth(row: Contract.Row, colour: Color, height: int) -> Array:
	if row.description == "":
		return []
	return [[row.description, UiStyle.STONE if _broken(row) else colour, height, false]]


static func _durability(row: Contract.Row) -> Array:
	return [] if row.durability.is_empty() else [[row.durability]]


## 補充を待っているホットバーの枠の説明（v1 hud_hotbar.gd _refresh_items）。
static func waiting_rows(supply: String) -> Array:
	return [
		[supply + "（補充待ち）", UiStyle.PARCHMENT, 13, true],
		["同じ品を入手すると自動補充。右クリックで登録解除。", UiStyle.PARCHMENT_DIM, 12, false],
	]


## row に替えたときの差 [[文字, 有利か], ...]。同じ部位で、両方の性能が公開されているときだけ呼ぶ。
static func deltas(row: Contract.Row, worn: Contract.Row) -> Array:
	var chips := []
	for field: Array in DELTAS:
		if row.gear.has(field[0]):
			_add_delta(chips, field[1], int(row.gear[field[0]]) - int(worn.gear[field[0]]), field[0], field[2])
	_add_delta(chips, "重さ", row.weight_g - worn.weight_g, "weight_g", false)
	return chips


static func _add_delta(chips: Array, label: String, change: int, field: String, more_is_better: bool) -> void:
	if change == 0:
		return
	var amount := absi(change)
	var text := str(amount)
	match field:
		"reach":
			text = Items.metres(amount)
		"thickness":
			text = Items.millimetres(amount)
		"windup_ticks", "recovery_ticks":
			text = Items.seconds(amount)
		"weight_g":
			text = EncumbranceView.grams(amount)
	chips.append(["%s %s%s" % [label, "+" if change > 0 else "-", text], (change > 0) == more_is_better])
