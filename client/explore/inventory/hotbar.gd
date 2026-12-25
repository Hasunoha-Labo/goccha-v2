extends PanelContainer
## 下部中央の 1 段のホットバー。鞄の品を並べる 10 枠（1〜9・0）。
## クリックと数字キーは同じ activate を通る。鞄の品へカーソルを合わせて数字キーを押すと、その枠に登録する。
## v1 src/view/hud_hotbar.gd（ba6af630）の枠（hotbar_frame、48px、左上のキーの名、右下の個数・装備中の E）を移した。
## v2 にまだ戦技・魔術は無いので、品の枠だけを持つ。
## 消耗品の枠は品の種類を指す。使い切っても ×0 のまま同じ種類を待ち、別の品には変わらない
## （v1 controls.gd の depleted・refill）。種類は観測の行の refill_key で、名前や絵は比べない。

const Contract := preload("bag_rows.gd")
const Items := preload("item_text.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")
const ItemLook := preload("res://explore/item_look.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const ACTIONS := preload("res://explore/ui/actions.gd").HOTBAR
const SIZE := 10
const SLOT_SIZE := 48
const SLOT_PAD := 3
const CORNER_HEIGHT := 16.0
const SOCKET_BG := Color("1f1d1c")
const SOCKET_BORDER := Color("3f3933")
const KEY_COLOR := Color("9e9484")
const COUNT_COLOR := Color("ffffff")
## v1 の選択中の枠と番号。
const ACTIVE_BG := Color("2c2418")
const ACTIVE_KEY_COLOR := Color("ffe37a")
## v1 の補充待ちの絵（BLOCKED_MODULATE）。
const WAITING_MODULATE := Color(0.58, 0.58, 0.65, 0.94)
## 空けた枠。一度も使っていない枠（null）と違い、自動では埋まらない。
const EMPTIED := 0

## 枠ごとの、今押すと使う品の観測番号。0 は品が無い。refresh が _keys から求める。
var bound: Array[int] = []
var slots: Array[PanelContainer] = []
## 枠が指すもの。null・EMPTIED・観測番号・消耗品の種類（文字列）。型が混ざるので == で比べず、
## find と has で探す。
var _keys: Array = []
## 自分で外した・上書きした品（観測番号か種類）。もう一度登録するまで、自動では詰めない。
var _removed: Array = []
## 最後に読んだ鞄が確かか。読み取れない鞄からは、使い切ったとは言えない。
var _known := false
var _style := _slot_style(SOCKET_BG, SOCKET_BORDER, 1)
var _active_style := _slot_style(ACTIVE_BG, UiStyle.GOLD_LIGHT, 2)
## 外見キーと素材と部位と、壊れているか → Texture2D。
var icon_for: Callable
## 消耗品の種類 → 名前。一つも持っていない品を、待っている枠の説明に使う。
var name_for: Callable

signal slot_input(event: InputEvent, index: int)


func _init() -> void:
	name = "Hotbar"
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	add_theme_stylebox_override("panel", Wave2Widgets.frame_box("hotbar_frame", Vector4i(12, 5, 12, 7)))
	var row := UiStyle.hbox(self, 3)
	bound.resize(SIZE)
	_keys.resize(SIZE)
	for index in SIZE:
		var slot := PanelContainer.new()
		slot.name = "Quick%d" % (index + 1)
		slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
		slot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.add_theme_stylebox_override("panel", _style)
		slot.gui_input.connect(func(event: InputEvent) -> void: slot_input.emit(event, index))
		var stack := Control.new()
		stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(stack)
		var icon := UiStyle.fixed_icon(null)
		icon.name = "Icon"
		UiStyle.anchor_to(icon, Control.PRESET_FULL_RECT, Vector4(3.0, 3.0, -3.0, -3.0))
		stack.add_child(icon)
		var caption := _slot_label("Caption", "", UiStyle.PARCHMENT, 9, HORIZONTAL_ALIGNMENT_CENTER, 40.0, 3)
		caption.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		UiStyle.anchor_to(caption, Control.PRESET_FULL_RECT, Vector4(1.0, 10.0, -1.0, -10.0))
		stack.add_child(caption)
		var number := _slot_label("Number", "", KEY_COLOR, 9, HORIZONTAL_ALIGNMENT_LEFT, 13.0, 3)
		KeyNames.follow(number, func() -> void: _name_key(number, ACTIONS[index]))
		stack.add_child(number)
		var count := _slot_label("Count", "", COUNT_COLOR, 11, HORIZONTAL_ALIGNMENT_RIGHT, CORNER_HEIGHT)
		UiStyle.anchor_to(count, Control.PRESET_BOTTOM_RIGHT, Vector4(-32.0, -CORNER_HEIGHT - 2.0, -1.0, -2.0))
		stack.add_child(count)
		row.add_child(slot)
		slots.append(slot)


## 番号の所に、枠のキーの名を書く。長い名は枠の幅まで広げる。
func _name_key(number: Label, action: StringName) -> void:
	number.text = KeyNames.of(action)
	var wide := number.get_theme_font("font").get_string_size(number.text, HORIZONTAL_ALIGNMENT_LEFT, -1, number.get_theme_font_size("font_size")).x
	UiStyle.anchor_to(number, Control.PRESET_TOP_LEFT, Vector4(2.0, 0.0, 2.0 + clampf(wide, 12.0, SLOT_SIZE - SLOT_PAD * 2 - 4.0), 13.0))


## 枠のキーをまとめて呼ぶ名。
static func keys_text() -> String:
	return "数字" if ACTIONS.all(func(action: StringName) -> bool: return KeyNames.of(action).is_valid_int()) else "枠のキー"


func _slot_style(fill: Color, border: Color, width: int) -> StyleBox:
	var style := UiStyle.box(fill, border, width, 0)
	style.set_content_margin_all(SLOT_PAD)
	return style


## 鞄で選んでいる品の枠を、v1 の選択中の枠と同じ金の縁と番号で示す。null ならどれも示さない。
## v2 に「構えている枠」の規則は無いので、示すのは鞄の選択だけ。
func show_selected(row: Contract.Row) -> void:
	var selected := slot_of(row)
	for index in SIZE:
		var active := index == selected
		slots[index].add_theme_stylebox_override("panel", _active_style if active else _style)
		var number: Label = slots[index].get_child(0).get_node("Number")
		number.add_theme_color_override("font_color", ACTIVE_KEY_COLOR if active else KEY_COLOR)


## v1 _slot_label。枠の中に重ねる 1 行の文字。
func _slot_label(
	node_name: String, text: String, color: Color, font_size: int, align: HorizontalAlignment,
	max_height: float, outline_px: int = 5
) -> Label:
	var fitted := font_size
	while fitted > 8 and ceilf(UiStyle.bold_font().get_height(fitted)) > max_height:
		fitted -= 1
	var node := UiStyle.clipped_label(text, color, fitted, true, align)
	node.name = node_name
	node.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	node.add_theme_color_override("font_outline_color", Color("060504"))
	node.add_theme_constant_override("outline_size", outline_px)
	node.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	node.add_theme_constant_override("shadow_offset_x", 1)
	node.add_theme_constant_override("shadow_offset_y", 1)
	return node


## 枠が品を指すときの鍵。補充できる消耗品は種類、ほかは一つずつの観測番号。
static func _key(row: Contract.Row) -> Variant:
	return row.refill_key if row.refill_key != "" else row.id


## 品が登録されている枠。無ければ -1。
func slot_of(row: Contract.Row) -> int:
	return _keys.find(_key(row)) if row != null else -1


## 枠が補充を待っている消耗品の種類。待っていなければ空。
func waiting(index: int) -> String:
	return _keys[index] if _known and bound[index] == 0 and _keys[index] is String else ""


func waits() -> bool:
	return range(SIZE).any(func(index: int) -> bool: return waiting(index) != "")


## 鍵の指す品がもう無いか。消耗品の種類は、持っていなくても残る。読み取れない鞄からは決めない。
static func _gone(key: Variant, bag: Contract.Bag) -> bool:
	return bag.ok() and key is int and key != EMPTIED and bag.row(key) == null


## 一度も使っていない枠にだけ、使える品（使う・装備する品）を左から詰める。空いた枠を別の品で
## 埋めると、覚えている数字が別の品に変わる。読み取れない鞄では登録を変えない。
func refresh(bag: Contract.Bag) -> void:
	_known = bag.ok()
	if _known:
		for index in SIZE:
			if _gone(_keys[index], bag):
				_keys[index] = EMPTIED
		_removed = _removed.filter(func(key: Variant) -> bool: return not _gone(key, bag))
		for row: Contract.Row in bag.rows:
			var free := _keys.find(null)
			if free < 0:
				break
			if slot_of(row) < 0 and not _removed.has(_key(row)) and Items.primary(row) in ["equip", "use"]:
				_keys[free] = _key(row)
	for index in SIZE:
		var row: Contract.Row = null
		var total := 0
		for candidate: Contract.Row in bag.rows:
			if slot_of(candidate) == index:
				row = candidate if row == null else row
				total += candidate.count
		bound[index] = row.id if row != null else 0
		var stack := slots[index].get_child(0)
		var icon: TextureRect = stack.get_node("Icon")
		var caption: Label = stack.get_node("Caption")
		var count: Label = stack.get_node("Count")
		icon.texture = null
		icon.modulate = Color.WHITE
		caption.text = ""
		caption.add_theme_color_override("font_color", UiStyle.PARCHMENT if row == null else Items.ink(row, UiStyle.PARCHMENT))
		count.text = ""
		if row == null:
			var kind := waiting(index)
			if kind != "":
				# 種類の鍵は、その消耗品の外見キーと同じ（protocol.rs refill_key）。
				icon.texture = icon_for.call(ItemLook.public_key({"appearance": kind}), "", "", false) if icon_for.is_valid() else null
				icon.modulate = WAITING_MODULATE
				caption.text = "" if icon.texture != null else waiting_name(index)
				count.text = "×0"
				count.add_theme_color_override("font_color", UiStyle.ROSE)
			continue
		var tex: Texture2D = icon_for.call(row.look, row.material, row.slot, row.broken) if icon_for.is_valid() else null
		icon.texture = tex
		# 絵の無い品（外見キーが空・未登録）は名前を刻む。
		caption.text = "" if tex != null else row.name
		count.text = "E" if row.equipped else ("×%d" % total if total > 1 else "")
		count.add_theme_color_override("font_color", Color("ffe37a") if row.equipped else COUNT_COLOR)


## 待っている枠の品の名前。
func waiting_name(index: int) -> String:
	return name_for.call(waiting(index)) if name_for.is_valid() else ""


## 待っている枠も外せる。何も指していない枠はそのまま。
func remove(index: int) -> void:
	_displace(index)


## 登録し直した品の元の枠へは、行き先にあったものが移る。元の枠が無ければ、行き先にあったものは
## 外した品として扱い、ほかの枠へ勝手に移さない。
func assign(index: int, row: Contract.Row) -> void:
	var key: Variant = _key(row)
	_removed.erase(key)
	var previous := _keys.find(key)
	if previous < 0:
		_displace(index)
	else:
		_keys[previous] = EMPTIED if _keys[index] == null else _keys[index]
	_keys[index] = key


func _displace(index: int) -> void:
	var key: Variant = _keys[index]
	if key is String or (key is int and key != EMPTIED):
		_removed.append(key)
		_keys[index] = EMPTIED


## 旅の記録に残す登録。一つずつの品は観測番号、消耗品は種類だけで指す。無くなった品は、次の観測の
## 前でも残さない。
func state(bag: Contract.Bag) -> Dictionary:
	return {
		"slots": _keys.map(func(key: Variant) -> Variant: return EMPTIED if _gone(key, bag) else key),
		"removed": _removed.filter(func(key: Variant) -> bool: return not _gone(key, bag)),
	}


## 最初の refresh より前に呼ぶ。そのあとの自動登録は、記録の空きと「自分で外した品」に従う。
func restore(saved: Dictionary) -> void:
	_keys = saved.slots.duplicate()
	_removed = saved.removed.duplicate()


func index_at(global_pos: Vector2) -> int:
	if not is_visible_in_tree():
		return -1
	for index in SIZE:
		if slots[index].get_global_rect().has_point(global_pos):
			return index
	return -1
