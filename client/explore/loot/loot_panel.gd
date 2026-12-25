extends Control
## 倒した相手の亡骸か、開けた宝箱か、荷物袋か、荷車か、足もとの地面を開く枠。品は鞄と同じ大きさのマスに実寸で並ぶ。左クリックで一つ取り、
## 鞄のマスへ引けばそこへ入れ、右クリックで拾って装備・使用、R かボタンで全部取る（v1
## src/view/container_panel.gd、floating_window.gd、hud_context_menu.gd、ba6af630。実寸のマスは #120）。
## 品のモデル・調査カード・メニュー・持ち上げた品は手帳と同じもの。
##
## 中身は kept_loot と kept_ground の答えで、取れたかどうかは取り直した一覧で知る。距離・視界・階・空きと
## 重さは世界が決め、どのマスに置いて見せるか（LootGrid）だけをここで決める。探索画面が HUD の Inventory の
## 後に足し、観測のたびに refresh を呼ぶ。手帳との並びは world_windows.gd が share で伝える。

## 枠の外に出す知らせ。枠が開いている間の結果は枠の中に出す。
signal feedback(message: String)
## 枠かそのメニューがボタンを受け取ったか、品を取ろうとした。どれも、出ている保存の確認を終わらせる。
signal keyed
## 入れ物 source の中身が枠に読めた。empty は、何も入っていなかったか。
signal looked_into(source: int, empty: bool)

const Loot := preload("loot_rows.gd")
const LootGrid := preload("loot_grid.gd")
const Taking := preload("taking.gd")
const Actions := preload("res://explore/ui/actions.gd")
const BagRows := preload("res://explore/inventory/bag_rows.gd")
const Items := preload("res://explore/inventory/item_text.gd")
const Folio := preload("res://explore/inventory/inventory.gd")
const Tray := preload("res://explore/inventory/bag_tray_3d.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const Menu := preload("res://explore/inventory/context_menu.gd")
const Previews := preload("res://explore/inventory/item_previews.gd")
const ItemLook := preload("res://explore/item_look.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")

const CELL := Tray.CELL_PX
## 足もとの地面を開いているときの source_id。観測番号は正なので重ならない。
const GROUND := -1
## 開けるものの種類ごとの題名と絵。rows は、それが並ぶ port.objects の一覧。どこにも無ければ亡骸。
## 同じ一覧に並ぶものは、立つマスをふさぐか（blocks）で分ける。
## refusals は、その種類だけの言い方をする理由。入れ物を増やすときは、ここに一行足す。
const SOURCES := {
	"ground": {"name": "足もと", "icon": "head_crate", "empty": "足もとには何もない"},
	"body": {"name": "亡骸", "icon": "head_corpse"},
	"shelf": {"name": "棚墓", "icon": "head_crate", "rows": "chests", "blocks": false, "refusals": {"closed": "棚墓の蓋はまだ閉じている"},
		"empty": "棚墓には骨しか残っていない。"},
	"chest": {"name": "宝箱", "icon": "head_crate", "rows": "chests", "refusals": {"closed": "宝箱はまだ開いていない"}},
	"sack": {"name": "荷物袋", "icon": "head_crate", "rows": "sacks"},
	"cart": {"name": "荷車", "icon": "head_crate", "rows": "carts", "refusals": {"pulled": "人が引いている荷車は調べられない"}},
}
## v1 の収納の窓の上端（hud_windows.gd）。右上の時計の下に置く。
const TOP := 136.0
const EDGE := 8.0
## 中身と枠の間。既定の画面で、手帳の横とホットバーの上に 8×8 が収まるまで詰める。
const PAD := Vector2i(2, 4)
const FRAME_PAD := Vector4i(17, 26, 17, 30)
const NOTICE_SECONDS := 4.0
## 下の二行。知らせが出ても枠の高さは変わらない。
const FOOT_HEIGHT := 34.0
const UNREADABLE := "品を読み取れないため、操作できません"
## 鞄の品を受け取る地面の枠の色。
const RECEIVING := Color(1.5, 1.32, 0.9)
const LABELS := {Loot.TAKE: "拾う", Loot.TAKE_EQUIP: "拾って装備する", Loot.TAKE_USE: "拾って使う"}
const COLORS := {Loot.TAKE: UiStyle.SPRING, Loot.TAKE_EQUIP: UiStyle.GOLD_LIGHT, Loot.TAKE_USE: UiStyle.SPRING}
## 「全部取る」のあとに残った品の理由。世界が取り直した一覧に添えた take_all_blocked だけで決める。
const LEFT_BEHIND := {
	"no_space": "鞄に収まらない品を%sに残した",
	"too_heavy": "重さの上限を超える品を%sに残した",
	"": "一部の品を%sに残した",
}
const DONE := {Loot.TAKE: "%sを拾った", Loot.TAKE_EQUIP: "%sを拾って装備した", Loot.TAKE_USE: "%sを拾って使った"}

## WorldPort の kept_loot・loot_action・kept_ground・pick_up・objects を使う。
var port: RefCounted
var taking: Taking
## 開いている亡骸や宝箱や荷物袋や荷車の観測番号か GROUND。閉じていれば 0。
var source_id := 0
var loot := Loot.new()
## 比較と荷重に使う、最新の観測の鞄。
var bag := BagRows.Bag.new()
## 窓を開いたまま使えるキー（press_order.gd）。手の届く物を取る窓なので、足元の物も続けて取れる。
var passing: Array = Actions.BESIDE + Actions.HOTBAR + [&"item_rotate", &"take", &"take_next", &"attack_nearest",
	&"use_stairs", &"show_takeable"]
## 手帳が前に出ている間（メニューやドラッグ中）、探索画面が立てる。枠は見えたまま、何も受け取らない。
var resting := false:
	set(value):
		if value and not resting:
			_unpin()
			menu.close()
			_grip_from = Vector2(-1, -1)
			_let_go()
		resting = value
		if visible:
			_hover()
## 開いている手帳。閉じていれば null で、引いた品の行き先は無い。
var folio: Folio
## 手帳とホットバーが空けている、枠を置く場所。
var room := Rect2(0, 0, INF, INF)
var window := PanelContainer.new()
var card := Card.new()
var menu := Menu.new()

var _previews := Previews.new()
var _raw: Variant = null
var _raw_bag: Variant = null
var _icon: TextureRect
var _title: Label
var _grid := LootGrid.new()
var _scroll: ScrollContainer
var _stage: Control
var _backdrop: Tray.Backdrop
var _tray: Tray
var _hits: Control
var _overlay: Tray.Overlay
## マスの外に枠が取る幅。
var _chrome := 0.0
var _mat: PanelContainer
var _foot: Label
var _take_all: Button
var _notice := ""
var _notice_left := 0.0
var _pointer := Vector2(-1, -1)
## 利用者が動かした先の左上。動かしていなければ INF で、右端に寄せる。
var _home := Vector2.INF
var _grip_from := Vector2(-1, -1)
var _menu_id := 0
## 押した品と、しきい値を越えて引いている品。放すまでは何も送らない。
var _press_id := 0
var _press_at := Vector2.ZERO
var _grab := Vector2i.ZERO
var _drag_id := 0
## 「情報を見る」で留めたカードの品と、留めた場所。
var _pinned_id := 0
var _pinned_at := Vector2.ZERO


func _init(world_port: RefCounted, table: Taking = Taking.read()) -> void:
	name = "LootPanel"
	port = world_port
	taking = table
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	visible = false
	add_child(_previews)
	_build_window()
	add_child(card)
	add_child(menu)
	resized.connect(_layout)
	# ホイールで送ると、止まったままのポインターの下の品が変わる。
	_stage.item_rect_changed.connect(_hover)


# --- 開閉と観測 -----------------------------------------------------------


## その亡骸か宝箱か荷物袋か地面を開く。品が無いか開けなければ、理由を feedback で伝えて閉じたままにする。
func open_for(source: int) -> void:
	close()
	source_id = source
	_read()
	_settle()


## 最新の観測に合わせる。手が届かなくなるか、見失うか、中身が無くなれば閉じる。開いた後に地面から
## 品が無くなったなら黙って閉じる。G で拾った知らせを上書きしない。
func refresh() -> void:
	if visible and _read():
		if source_id == GROUND and loot.ok() and loot.reason == "" and loot.rows.is_empty():
			close()
		else:
			_settle()


func _settle() -> void:
	if loot.reason != "":
		_leave(_lost())
	elif loot.ok() and loot.rows.is_empty():
		_leave(_source().get("empty", "%sは空っぽだ。" % _name()))
	else:
		visible = true
		_rebuild()


func close() -> void:
	_let_go()
	visible = false
	source_id = 0
	loot = Loot.new()
	_grid = LootGrid.new()
	_raw = null
	_raw_bag = null
	_notice = ""
	_notice_left = 0.0
	_grip_from = Vector2(-1, -1)
	_unpin()
	menu.close()
	_scroll.scroll_vertical = 0


## 毎フレーム、手帳（閉じていれば null）と、手帳とホットバーが空けている場所を受け取る。
func share(book: Folio, free: Rect2) -> void:
	if book == null and folio != null:
		_let_go()
	folio = book
	if free != room:
		room = free
		if visible:
			_rebuild()


## 手帳の横に、いちばん狭い枠が入るか。
func fits() -> bool:
	return room.size.x >= least_width()


func least_width() -> float:
	return taking.fewest_columns * CELL + _chrome


func dragging() -> bool:
	return _press_id != 0 or _drag_id != 0


## 地面の枠の上か。そこで放した鞄の品は足もとに置かれる。
func over_ground(at: Vector2) -> bool:
	return source_id == GROUND and covers(at)


func covers(at: Vector2) -> bool:
	return visible and window.get_global_rect().has_point(at)


## area（手帳の矩形）を休ませるべきか。枠が重なっているか、メニューか留めたカードが出ている間だけ真。
func needs_front(area: Rect2) -> bool:
	return visible and (menu.visible or _pinned_id != 0 or window.get_global_rect().intersects(area))


## 閉じて、枠の外に一言残す。
func _leave(message: String) -> void:
	close()
	feedback.emit(message)


## 中身か鞄の観測が前と変わったか。
func _read() -> bool:
	var raw: Variant = port.kept_ground() if source_id == GROUND else port.kept_loot(source_id)
	var raw_bag: Variant = port.objects.get("bag")
	if raw == _raw and raw_bag == _raw_bag:
		return false
	if raw != _raw:
		loot = Loot.read(raw)
		for error: String in loot.errors:
			push_warning("loot: broken observation: " + error)
		if source_id != GROUND and loot.ok() and loot.reason == "":
			looked_into.emit(source_id, loot.rows.is_empty())
	_raw = raw
	_raw_bag = raw_bag
	bag = BagRows.read(raw_bag)
	return true


func _name() -> String:
	return _source().name if loot.title == "" else "%sの亡骸" % loot.title


## 開いているものの SOURCES の行。
func _source() -> Dictionary:
	if source_id == GROUND:
		return SOURCES.ground
	for kind: Dictionary in SOURCES.values():
		if kind.has("rows") and port.objects.get(kind.rows, []).any(func(row: Dictionary) -> bool:
				return row.observed_id == source_id and row.get("blocks", true) == kind.get("blocks", true)):
			return kind
	return SOURCES.body


## 開いているものを調べられない理由。見えない・別の階・倒れていない相手は unavailable で来る。
func _lost() -> String:
	var source := _source()
	if loot.reason == "unavailable":
		return "今は%sを調べられない" % source.name
	return source.get("refusals", {}).get(loot.reason, _reason(loot.reason))


static func _reason(code: String) -> String:
	return PickupHud.REASONS.get(code, Items.BAG_REASONS.get(code, Items.PICKUP_REASONS.get(code, "今は拾えない")))


# --- 組み立て -------------------------------------------------------------


func _build_window() -> void:
	window.name = "LootWindow"
	window.mouse_filter = MOUSE_FILTER_STOP
	window.mouse_force_pass_scroll_events = false
	var frame := Wave2Widgets.frame_box("shroud_frame", FRAME_PAD)
	window.add_theme_stylebox_override("panel", frame)
	add_child(window)
	var column := UiStyle.vbox(window, 0)
	column.add_child(_build_bar())
	var margin := MarginContainer.new()
	margin.mouse_filter = MOUSE_FILTER_IGNORE
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, PAD.x)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, PAD.y)
	column.add_child(margin)
	var body := UiStyle.vbox(margin, 6)
	_build_cells(body)
	_foot = UiStyle.label("", UiStyle.PARCHMENT_DIM, 11)
	_foot.name = "Foot"
	_foot.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_foot.clip_text = true
	_foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_foot.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_foot.custom_minimum_size.y = FOOT_HEIGHT
	body.add_child(_foot)
	var row := UiStyle.hbox(body)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_take_all = Wave2Widgets.keycap_slab_button("全部取る", &"loot_take_all", "slab_wood", take_all, 36.0)
	_take_all.name = "TakeAll"
	_take_all.focus_mode = FOCUS_NONE
	_take_all.custom_minimum_size.x = 132
	row.add_child(_take_all)
	_chrome = frame.get_minimum_size().x + PAD.x * 2.0 + _mat.get_combined_minimum_size().x


## v1 の題名バー。つかんで動かし、× で閉じる。
func _build_bar() -> Control:
	var bar := PanelContainer.new()
	bar.name = "TitleBar"
	bar.mouse_filter = MOUSE_FILTER_STOP
	bar.mouse_default_cursor_shape = CURSOR_MOVE
	var style := UiStyle.box(Color(0.08, 0.06, 0.05, 0.36), Color(0.08, 0.06, 0.05, 0.55), 0, 0, 4)
	style.border_width_bottom = 1
	bar.add_theme_stylebox_override("panel", style)
	bar.gui_input.connect(_on_bar_input)
	var row := UiStyle.hbox(bar, 6)
	_icon = UiStyle.voxel_icon("head_corpse", Vector2(18, 18))
	row.add_child(_icon)
	_title = UiStyle.clipped_label("", UiStyle.WHEAT, 13, true, HORIZONTAL_ALIGNMENT_CENTER)
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(_title)
	var shut := Wave2Widgets.voxel_close_button(close)
	shut.focus_mode = FOCUS_NONE
	row.add_child(shut)
	return bar


func _build_cells(body: Control) -> void:
	_mat = PanelContainer.new()
	_mat.mouse_filter = MOUSE_FILTER_IGNORE
	_mat.size_flags_horizontal = SIZE_SHRINK_CENTER
	_mat.add_theme_stylebox_override("panel", Wave2Widgets.mat_grid_box())
	body.add_child(_mat)
	_scroll = UiStyle.v_scroll(0.0, 0.0)
	_scroll.name = "LootScroll"
	_mat.add_child(_scroll)
	_stage = Control.new()
	_stage.name = "LootCells"
	_stage.mouse_filter = MOUSE_FILTER_IGNORE
	_scroll.add_child(_stage)
	_backdrop = Tray.Backdrop.new()
	_stage.add_child(_backdrop)
	_tray = Tray.new()
	_tray.name = "LootModels"
	_tray.setup(ItemLook.mesh, true)
	_stage.add_child(_tray)
	_hits = Control.new()
	_hits.name = "LootHits"
	_hits.mouse_filter = MOUSE_FILTER_IGNORE
	_stage.add_child(_hits)
	_overlay = Tray.Overlay.new()
	_stage.add_child(_overlay)


# --- 表示 -----------------------------------------------------------------


func _rebuild() -> void:
	_title.text = _name()
	_icon.texture = UiStyle.voxel_texture(_source().icon)
	if menu.visible and loot.row(_menu_id) == null:
		menu.close()
	if _pinned_id != 0 and loot.row(_pinned_id) == null:
		_unpin()
	if dragging() and loot.row(maxi(_press_id, _drag_id)) == null:
		_let_go()
	_take_all.disabled = not _can_take_all()
	_show_foot()
	_show_cells()
	_layout()


## 手帳の横に入るだけの列。いちばん狭い枠も入らなければ、手帳に重ねて画面の幅まで使う。
func _columns() -> int:
	var width := minf(room.size.x, size.x - EDGE * 2.0) if fits() else size.x - EDGE * 2.0
	return clampi(floori((width - _chrome) / CELL), 1, taking.columns)


func _show_cells() -> void:
	_grid.follow(loot.rows, _columns())
	var above := window.get_combined_minimum_size().y - _scroll.get_combined_minimum_size().y
	var rows := clampi(floori((minf(room.end.y, size.y - EDGE) - TOP - above) / CELL), 1, taking.rows)
	var lines := maxi(rows, _grid.lines())
	var area := Vector2(_grid.columns, lines) * CELL
	_scroll.custom_minimum_size = Vector2(area.x + UiStyle.SCROLL_GUTTER, rows * CELL)
	for node: Control in [_stage, _backdrop, _overlay]:
		node.custom_minimum_size = area
		node.size = area
	UiStyle.clear_children(_hits)
	var entries: Array[Dictionary] = []
	for row: BagRows.Row in loot.rows:
		# 未鑑定で外見も知られていない品は布包みになる。
		entries.append({
			"primary_id": row.id, "appearance": Folio._look(row), "material": row.material, "broken": row.broken, "pos": _grid.cells[row.id], "size": row.size,
			"shape": Tray.rect_shape(row.size), "dimmed": false, "selected": false,
		})
	var drawn := _tray.sync_entries(_grid.columns, lines, entries, _drag_id)
	for row: BagRows.Row in loot.rows:
		# 持ち上げた品の元のマスは空きに見せる（手帳と同じ）。
		var lifted := row.id == _drag_id
		var hit := Tray.build_hit_area(Rect2i(_grid.cells[row.id], row.size), false, -1, 1 if lifted else row.count)
		hit.name = "Loot%d" % row.id
		hit.gui_input.connect(_on_item_input.bind(row.id))
		if not lifted and not drawn.has(row.id):
			var label := UiStyle.clipped_label(row.name, Items.ink(row, UiStyle.WHEAT), 11, true, HORIZONTAL_ALIGNMENT_CENTER)
			label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
			UiStyle.fill_parent(label, 4.0)
			hit.add_child(label)
		_hits.add_child(hit)
	_backdrop.cols = _grid.columns
	_backdrop.rows = lines
	_backdrop.entries = entries
	_backdrop.drag_item_id = _drag_id
	_backdrop.queue_redraw()
	_overlay.entries = entries
	_overlay.drag_active = _drag_id != 0
	_overlay.drag_item_id = _drag_id
	_hover()


## 普段は鞄の空きと荷重、操作のあとしばらくはその結果。
func _show_foot() -> void:
	if not loot.ok():
		_foot.text = UNREADABLE
	elif _notice != "":
		_foot.text = _notice
	elif bag.ok():
		_foot.text = "鞄の空き　%d / %d マス\n荷重　%s / %s" % [bag.max_slots - bag.used_slots, bag.max_slots,
				EncumbranceView.grams(bag.weight_g), EncumbranceView.grams(bag.max_weight_g)]
	else:
		_foot.text = ""
	_foot.add_theme_color_override("font_color", UiStyle.WHEAT if _notice != "" or not loot.ok() else UiStyle.PARCHMENT_DIM)


func _say(message: String) -> void:
	_notice = message
	_notice_left = NOTICE_SECONDS
	_show_foot()


func _process(delta: float) -> void:
	if not visible:
		return
	if _notice_left > 0.0:
		_notice_left -= delta
		if _notice_left <= 0.0:
			_notice = ""
			_show_foot()
	card.layout(size, _pinned_at if _pinned_id != 0 else _pointer)
	# 鞄から引いてきた品を受け取れるときだけ、枠を明るくする。
	var receives: bool = folio != null and folio.holds() and over_ground(_pointer)
	window.self_modulate = RECEIVING if receives else Color.WHITE


## 利用者の望む左上から、画面に収まる所へ寄せる。広くなれば元の位置へ戻る（v1 floating_window.gd）。
func _layout() -> void:
	if not visible or size.x <= 0.0:
		return
	window.reset_size()
	window.position = _clamped(_home if _home.is_finite() else Vector2(minf(room.end.x, size.x - EDGE) - window.size.x, TOP))


func _clamped(at: Vector2) -> Vector2:
	var edge := Vector2(EDGE, EDGE)
	return at.clamp(edge, (size - window.size - edge).max(edge)).floor()


# --- 取る -----------------------------------------------------------------


## 一つでも取れる品があれば、入る分だけ取る。入らない品は世界が残す。
func take_all() -> void:
	menu.close()
	_let_go()
	refresh()
	if visible and not resting and _can_take_all():
		_act(null, Loot.TAKE_ALL)


func _can_take_all() -> bool:
	return loot.ok() and loot.rows.any(func(row: BagRows.Row) -> bool: return row.offers(Loot.TAKE))


## 今の一覧に載り、その品が申し出ている操作だけを送る。一覧は送る直前に取り直す。同じフレームの G などが
## 先に拾った品はもう載っていないので、何も送らず、何も言わない。
func _take(id: int, action: String, cell := BagContract.ANY_CELL) -> void:
	refresh()
	if not visible or not loot.ok():
		return
	var row := loot.row(id)
	if row == null:
		return
	if row.offers(action):
		_act(row, action, cell)
	else:
		_say(_reason("unavailable"))


## 送って一覧を取り直し、何が起きたかを新しい一覧から伝える。row が null なら全部。
func _act(row: BagRows.Row, action: String, cell := BagContract.ANY_CELL) -> void:
	keyed.emit()
	var source: String = _source().name
	var result := _send(row, action, cell)
	_read()
	var readable: bool = loot.ok() and loot.reason == ""
	# 荷物袋は最後の品と一緒に無くなる。
	var emptied: bool = loot.ok() and result == "" and (loot.rows.is_empty() if readable else loot.reason == "unavailable")
	var message := _reason(result)
	if row == null:
		if emptied or (readable and loot.rows.is_empty()):
			message = "品をすべて拾った"
		elif result == "":
			message = LEFT_BEHIND[loot.blocked] % source
	elif result == "":
		message = DONE[action] % Items.title(row)
	if loot.reason != "" or (readable and loot.rows.is_empty()):
		_leave(message)
		return
	_say(message)
	_rebuild()


## 地面の品は一つずつ拾う。全部のときは、一つでも拾えれば ""、拾えなければ最初の理由（take_all と同じ）。
func _send(row: BagRows.Row, action: String, cell: Vector2i) -> String:
	if source_id != GROUND:
		return port.loot_action(source_id, Loot.WHOLE_BODY if row == null else row.id, action, cell)
	if row != null:
		return port.pick_up(row.id, cell)
	var results := loot.rows.map(func(each: BagRows.Row) -> String: return port.pick_up(each.id))
	return "" if results.has("") else results[0]


# --- 入力 -----------------------------------------------------------------


func _on_item_input(event: InputEvent, id: int) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	# 取るか引くかは、放すか動かすかで決まる。押したことは先に受け取り、下の地面への移動にしない。
	if event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		if not resting:
			_press_id = id
			_press_at = _pointer
			_grab = Vector2i((event.position / CELL).floor())
	elif event.button_index == MOUSE_BUTTON_RIGHT:
		get_viewport().set_input_as_handled()
		if not resting:
			_open_menu(id)


func _open_menu(id: int) -> void:
	var row := loot.row(id)
	_let_go()
	if row == null:
		return
	_unpin()
	_menu_id = id
	var entries: Array = []
	if loot.ok():
		for action: String in Loot.ROW_ACTIONS:
			if row.offers(action):
				entries.append({"label": LABELS[action], "color": COLORS[action], "callback": _take.bind(id, action)})
	entries.append({"label": "情報を見る", "color": UiStyle.SKY_LIGHT, "callback": _pin.bind(id, _pointer)})
	var subtitle := EncumbranceView.grams(row.weight_g)
	if Items.SLOTS.has(row.slot):
		subtitle = Items.SLOTS[row.slot] + " · " + subtitle
	menu.open(_pointer, Items.title(row), subtitle, entries,
			_previews.texture(row.look, row.material, row.slot, row.broken), Items.ink(row, UiStyle.WHEAT))


## 調査カードを、次に押すか Esc まで留める。
func _pin(id: int, at: Vector2) -> void:
	_pinned_id = id
	_pinned_at = at
	_hover()


func _unpin() -> void:
	_pinned_id = 0
	card.hide_card()


func _pointed() -> int:
	if menu.visible or resting or _drag_id != 0 or not _scroll.get_global_rect().has_point(_pointer):
		return 0
	for hit: Control in _hits.get_children():
		if hit.get_global_rect().has_point(_pointer):
			return int(hit.name.trim_prefix("Loot"))
	return 0


func _hover() -> void:
	var hovered := _pointed()
	if hovered != _overlay.hovered_id:
		_overlay.hovered_id = hovered
	_overlay.queue_redraw()
	var row := loot.row(_pinned_id if _pinned_id != 0 else hovered)
	if row == null:
		card.hide_card()
		return
	var worn := bag
	card.watch(row.id, func() -> Array: return Card.item_rows(row, worn, ""))


func _on_bar_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and not resting:
		_grip_from = _pointer
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouse:
		_pointer = event.position
		if event is InputEventMouseButton:
			if covers(_pointer) or menu.visible or dragging():
				keyed.emit()
			if event.pressed and _pinned_id != 0:
				_unpin()
			if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_grip_from = Vector2(-1, -1)
				if dragging():
					get_viewport().set_input_as_handled()
					_release()
		elif event is InputEventMouseMotion:
			if _grip_from.x >= 0.0:
				_home = _clamped(window.position + _pointer - _grip_from)
				_grip_from = _pointer
				_layout()
			if _press_id != 0 and _pointer.distance_to(_press_at) >= Folio.DRAG_THRESHOLD_PX:
				_drag_id = _press_id
				_press_id = 0
				_show_cells()
			if _drag_id != 0:
				if folio != null:
					folio.carry(loot.row(_drag_id), _grab, _pointer)
				get_viewport().set_input_as_handled()
			_hover()


## 動かさずに放せばその品を取る。引いてきたなら、手帳の鞄のマスの上でだけ、そのマスへ取る。
func _release() -> void:
	var pressed := _press_id
	var dragged := _drag_id
	var cell := BagContract.ANY_CELL
	if folio != null and dragged != 0:
		# 最後に動いた所ではなく、放した所のマス。
		folio.carry(loot.row(dragged), _grab, _pointer)
		cell = folio.carried_cell()
	_let_go()
	if pressed != 0:
		_take(pressed, Loot.TAKE)
	# 左や上へはみ出したマスは「どこでも」と読まれかねない。どこにも送らない。
	elif cell.x >= 0 and cell.y >= 0:
		_take(dragged, Loot.TAKE, cell)


func _let_go() -> void:
	var was := _drag_id != 0
	_press_id = 0
	_drag_id = 0
	if was:
		if folio != null:
			folio.put_away()
		if visible:
			_show_cells()


func keeps_keys() -> bool:
	return visible


func use(given: Array) -> bool:
	if not visible or resting:
		return false
	if &"loot_take_all" in given:
		take_all()
		return true
	if &"ui_cancel" in given:
		if _pinned_id != 0:
			_unpin()
		elif dragging():
			_let_go()
		else:
			close()
		return true
	return false


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_grip_from = Vector2(-1, -1)
		_let_go()
