extends Control
## 革手帳「鞄」。左頁は 3D ボクセル品物が枠に収まるアタッシェケース（ドラッグ配置・T / 右クリック回転・
## 自動整理）、右端の札で出し入れする右頁は細ボクセル浮き彫りのウィトルウィウス人体図と装備ソケット。詳細や操作はホバーカードと
## 右クリックメニュー・ダブルクリック・ドラッグで完結する（v1 src/view/inventory_panel.gd、ba6af630）。
##
## 表示は最新の観測の写しで、二つ目の持ち物にはしない。操作は型の確かな観測からだけ送り、
## 送ったあとも配置・装備・鑑定の結果は次の観測で知る。開閉と足もとの拾得は PickupHud が持つ。

const Contract := preload("bag_rows.gd")
const Items := preload("item_text.gd")
const Chrome := preload("folio_chrome.gd")
const Tray := preload("bag_tray_3d.gd")
const Vitruvian := preload("vitruvian_pane.gd")
const StatsPage := preload("stats_page.gd")
const Card := preload("item_card.gd")
const Menu := preload("context_menu.gd")
const Hotbar := preload("hotbar.gd")
const Previews := preload("item_previews.gd")
const ItemLook := preload("res://explore/item_look.gd")
const Actions := preload("res://explore/ui/actions.gd")
const JourneySave := preload("res://explore/journey_save.gd")
const PickupHud := preload("res://explore/pickup_hud.gd")
const WorldPort := preload("res://explore/world_port.gd")
const EncumbranceView := preload("res://explore/ui/encumbrance_view.gd")
const InspectionCard := preload("res://explore/ui/inspection_card.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const StatusPanel := preload("res://explore/ui/status_panel.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Wave2Widgets := preload("res://explore/ui/wave2_widgets.gd")

const CELL := Tray.CELL_PX
const DRAG_THRESHOLD_PX := 6.0
const PAGE_HEIGHT := 380.0
const LEFT_PAGE_WIDTH := Contract.COLUMNS * CELL + UiStyle.SCROLL_GUTTER
const RIGHT_PAGE_WIDTH := Vitruvian.PANE_SIZE.x + UiStyle.SCROLL_GUTTER
const SPREAD_GAP := 10.0
const DRAWER_WIDTH := SPREAD_GAP + RIGHT_PAGE_WIDTH
const SINGLE_WIDTH := LEFT_PAGE_WIDTH + Chrome.FOLIO_PAD_X * 2.0
const SPREAD_WIDTH := SINGLE_WIDTH + DRAWER_WIDTH
## 装備の頁が鞄の後ろから出きる、または戻りきるまでの時間 [秒]。
const SLIDE_SECONDS := 0.2
## 身に着けられる品を札に重ねてから、装備の頁が出始めるまでの時間 [秒]。通り過ぎるだけでは出さない。
const TAG_DWELL := 0.3
const ROW_GAP := 6
const BAR_HEIGHT := 26.0
## 公開の部位で分ける。品の種類は観測に無いので、部位を持つかどうかだけを使う。
const FILTERS := [["all", "すべて"], ["gear", "装備品"], ["other", "ほか"]]
## v1 の鞄のキーの帯のうち、v2 で実際に効く操作だけ（リングは v2 に無い）。
const NOTICE_SECONDS := 3.0
## 鑑定の結果がこの時間内に観測へ現れなければ、待っていたことだけを伝えて終える。
const APPRAISAL_WAIT_MSEC := 4000
## v1 hud_windows.gd の鞄の置き場所。左上の状態表示の下に置き、右の世界を見せる。寸法はどれも親から
## 割り当てられた論理座標で、窓の実際の画素数は見ない。
const HOME_X := 16.0
const LEFT_EDGE := 12.0
const STATUS_GAP := 8.0
## 状態表示が出ていないときの上端。
const BARE_TOP := 60.0
## ホットバーの下の余白と、手帳との間。合わせて v1 の「ホットバーの高さ + 16」を空ける。
const HOTBAR_MARGIN := 12.0
const HOTBAR_GAP := 4.0
const HINT_GAP := 4.0
const EDGE := 8.0
## 高さが足りず、この倍率より小さくなるときは、v1 の低い窓と同じく状態表示に重ねて大きさを保つ。
const MIN_ZOOM := 0.7
const MESSAGE_HEIGHT := 54.0
## 知らせの札の枠と、その外に空ける幅。
const NOTICE_MARGIN := 64.0

var port: WorldPort
var pickup: PickupHud
var journey: JourneySave
## 最新の観測を読んだもの。壊れていれば ok() が偽で、操作は送らない。
var bag := Contract.Bag.new()
var book := PanelContainer.new()
var hotbar := Hotbar.new()
## Whether another window keeps the quick slots out of use.
var at_rest := func() -> bool: return false
var card := Card.new()
var menu := Menu.new()
var notice := PanelContainer.new()
var loadout := PanelContainer.new()
var filter := "all"
var selected_id := 0
## 亡骸や足もとの枠（LootPanel）。その下になったマスには落とさない。地面の枠か世界の上で放せば足もとに置く。
var loot: Control
## その枠のために右側に空けておく幅。見開きと並ばなければ片頁にする。
var reserve := 0.0:
	set(value):
		if reserve != value:
			reserve = value
			_layout()
## 開いている頁（Chrome.TABS の名前）。亡骸や店と並べるのは鞄の頁だけ。
var page := "bag"
## 札で装備の頁を出しているか。鞄を開くたびに閉じた所から始める。両頁が並ばない幅では鞄の頁と入れ替わる。
var gear_open := false
## 鞄と装備の両頁が並ぶか、並ぶ途中か、しまう途中か。
var spread := false
## 装備の頁の出具合。0 で鞄の後ろ、1 で出きった所。両頁が並ばない幅では途中が無い。
var _slide := 0.0
## 装備の頁を出したのが、今引いている品か。
var _drawn_by_drag := false
## 引いている品が札に重なっている時間 [秒]。
var _over_tag_for := 0.0
## 頁が出た時に、引いている品があった所。そこから動かすまでは、手帳の方がポインターの下へ動いてきただけで、
## 放す先は選ばれていない。動かせば INF。
var _drawn_at := Vector2.INF

var previews := Previews.new()
var _raw: Variant = null
var _column: VBoxContainer
var _tabs: Dictionary
var _tag: Chrome.GearTag
var _pages: HBoxContainer
var _left_page: VBoxContainer
## 装備の頁の出口。幅が伸び縮みし、頁は右端に付いて動く。まだ出ていない分は鞄の頁の縁で切れる。
var _drawer: Control
var _right_page: Control
var _spine: Chrome.Spine
var _stats: StatsPage
## 状態の頁に今出ている、世界の答え。
var _person := {}
var _filter_buttons: Array[Button] = []
var _tray_stage: Control
var _backdrop: Tray.Backdrop
var _tray: Tray
var _hits: Control
var _overlay: Tray.Overlay
var _weight: Dictionary
var _loadout_weight: Dictionary
## 荷重の表示に今出ている値。
var _burden: Array = []
var _vitruvian: Vitruvian
## 鞄の頁の下の知らせ。操作の結果と、いま言っておくこと（_hint）を別の行に出し、知らせが案内を隠さない。
var _footer: Label
## 手帳の外、右下に添えるキーの帯（v1 の key_hint_bar）。
var _hints: PanelContainer
var _notice_text: Label
var _notice_left := 0.0
var _notice_room := 0.0
var _feedback := ""
var _feedback_on_status := false
## 保存と再開の確認・結果のうち、まだ手帳の新しい知らせに替わっていない文。
var _journey_text := ""
var _render: Array[Dictionary] = []
var _hit_nodes: Dictionary = {}
var _hovered_id := 0
## 利用者が自分で選んだか。開いたときに示す先頭の品は、空いた部位を押しても着けない。
var _chosen := false
var _top := BARE_TOP
var _pointer := Vector2(-1, -1)
## 掴んで動かした分。装備の頁を出して寄せられても変えず、しまえば元の所へ戻す。
var _offset := Vector2.ZERO
## 並べ方を決めた時に、亡骸の窓があった所。
var _loot_at := Rect2()
## 動かしていない手帳の左上と、装備の頁も出きった時の札までの右端。
var _home := Vector2.ZERO
var _home_end := 0.0
var _grip_from := Vector2(-1, -1)
var _opened := false
var _sent := false

var _press_id := 0
## 右クリックメニューを開いた品。観測から消えたらメニューも閉じる。
var _menu_id := 0
var _press_at := Vector2.ZERO
var _grab := Vector2i.ZERO
var _drag_id := 0
var _drag_preview: Dictionary = {}
## 亡骸や足もとの枠から引かれてきた品が手にあるか。
var _carrying := false
var _cursor: Tray.DragCursor
var _held: Tray
## 絵の無い品を持ち上げたときの名前。
var _held_name: Label

## 鑑定を送った品と、送る前の状態。{id, identified, retry_tick, name, deadline}
var _appraisal: Dictionary = {}


func _init(world_port: WorldPort, pickup_hud: PickupHud, journey_save: JourneySave) -> void:
	name = "Inventory"
	port = world_port
	pickup = pickup_hud
	journey = journey_save
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	add_child(previews)
	_build_book()
	_build_hotbar()
	_build_loadout()
	_build_notice()
	add_child(card)
	add_child(menu)
	_cursor = Tray.DragCursor.new()
	_cursor.hide_token()
	add_child(_cursor)
	_held = Tray.new()
	_held.name = "HeldItem"
	_held.setup(ItemLook.mesh, true)
	_cursor.add_child(_held)
	_held_name = _carved_name("", UiStyle.WHEAT)
	_cursor.add_child(_held_name)
	# 同じ画面を占める亡骸の窓も、新しい大きさになってから場所を分ける。
	resized.connect(_layout, CONNECT_DEFERRED)
	pickup.feedback.connect(_on_pickup_feedback)
	_journey_text = journey.notice.text
	journey.notice_changed.connect(_on_journey_notice)


# --- 組み立て -------------------------------------------------------------


func _build_book() -> void:
	book.name = "Folio"
	book.mouse_filter = MOUSE_FILTER_STOP
	book.add_theme_stylebox_override("panel", Chrome.book_style())
	book.hide()
	_tag = Chrome.GearTag.new(_toggle_gear)
	_tag.hide()
	add_child(_tag)
	# 札は手帳の縁の下から出る。
	add_child(book)
	_column = VBoxContainer.new()
	_column.mouse_filter = MOUSE_FILTER_PASS
	_column.add_theme_constant_override("separation", ROW_GAP)
	book.add_child(_column)
	_tabs = Chrome.build_tabs(_turn_to, _close)
	_column.add_child(_tabs.root)
	var grip: Control = _tabs.grip
	grip.gui_input.connect(_on_grip_input)

	_pages = HBoxContainer.new()
	_pages.mouse_filter = MOUSE_FILTER_PASS
	_pages.add_theme_constant_override("separation", 0)
	_pages.custom_minimum_size = Vector2(LEFT_PAGE_WIDTH, PAGE_HEIGHT)
	_column.add_child(_pages)

	_left_page = VBoxContainer.new()
	_left_page.name = "BagPage"
	_left_page.custom_minimum_size = Vector2(LEFT_PAGE_WIDTH, 0.0)
	_left_page.size_flags_vertical = SIZE_SHRINK_BEGIN
	_left_page.mouse_filter = MOUSE_FILTER_PASS
	_left_page.add_theme_constant_override("separation", ROW_GAP)
	_pages.add_child(_left_page)
	_build_left_header()
	_build_tray()
	_weight = Chrome.build_weight_footer()
	_left_page.add_child(_weight.root)
	_footer = UiStyle.label("", UiStyle.WHEAT, 12, true)
	_footer.name = "Footer"
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.clip_text = true
	_footer.custom_minimum_size = Vector2(LEFT_PAGE_WIDTH, MESSAGE_HEIGHT)
	_left_page.add_child(_footer)

	_drawer = Control.new()
	_drawer.name = "Drawer"
	_drawer.clip_contents = true
	_drawer.custom_minimum_size.y = PAGE_HEIGHT
	_drawer.mouse_filter = MOUSE_FILTER_PASS
	_pages.add_child(_drawer)
	_right_page = MarginContainer.new()
	_right_page.name = "EquipmentPage"
	_right_page.mouse_filter = MOUSE_FILTER_PASS
	_drawer.add_child(_right_page)
	_right_page.set_anchors_and_offsets_preset(PRESET_RIGHT_WIDE)
	_right_page.offset_left = -RIGHT_PAGE_WIDTH
	_spine = Chrome.Spine.new(SPREAD_GAP)
	_drawer.add_child(_spine)
	_spine.set_anchors_and_offsets_preset(PRESET_LEFT_WIDE)
	_vitruvian = Vitruvian.new()
	_vitruvian.name = "BodyDiagram"
	_vitruvian.icon_for = previews.texture
	_vitruvian.socket_input.connect(_on_socket_input)
	_vitruvian.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_vitruvian.size_flags_vertical = SIZE_SHRINK_BEGIN
	_right_page.add_child(_vitruvian)
	_stats = StatsPage.new()
	_stats.icon_for = previews.texture
	_pages.add_child(_stats)

	_hints = Wave2Widgets.key_hint_bar([[&"ui_cancel", "閉じる"], ["ダブルクリック", "使う/装備"], ["右クリック", "操作"],
			[Hotbar.keys_text, "登録"], [&"item_rotate", "回転"]])
	_hints.name = "KeyHints"
	_hints.minimum_size_changed.connect(func() -> void:
		if _hints.visible:
			_layout.call_deferred())
	# 帯の上のクリックを下の地面への移動にしない。
	_hints.mouse_filter = MOUSE_FILTER_STOP
	_hints.hide()
	add_child(_hints)


func _build_left_header() -> void:
	var top := HFlowContainer.new()
	top.mouse_filter = MOUSE_FILTER_PASS
	top.add_theme_constant_override("h_separation", 4)
	top.add_theme_constant_override("v_separation", 4)
	_left_page.add_child(top)
	for entry: Array in FILTERS:
		var btn := UiStyle.button(str(entry[1]), _set_filter.bind(str(entry[0])))
		btn.focus_mode = FOCUS_NONE
		btn.toggle_mode = true
		btn.custom_minimum_size = Vector2(80, BAR_HEIGHT)
		btn.add_theme_font_size_override("font_size", 11)
		_filter_buttons.append(btn)
		top.add_child(btn)
	var organize := UiStyle.hbox(_left_page, 4)
	for pair: Array in [["自動整理", BagContract.PACK, "まとめられる品をまとめ、大きい品から左上へ詰めて空き枠を作る"], ["重量順", BagContract.SORT_WEIGHT, "重い品から左上へ並べる"]]:
		var btn := UiStyle.button(str(pair[0]), _send_bag.bind(str(pair[1])), str(pair[2]))
		btn.focus_mode = FOCUS_NONE
		btn.custom_minimum_size = Vector2(88.0, BAR_HEIGHT)
		Wave2Widgets.style_compact_slab(btn, false, false, BAR_HEIGHT)
		organize.add_child(btn)


func _build_tray() -> void:
	_tray_stage = Control.new()
	_tray_stage.name = "AttacheStage"
	_tray_stage.mouse_filter = MOUSE_FILTER_PASS
	_left_page.add_child(_tray_stage)
	_backdrop = Tray.Backdrop.new()
	_tray_stage.add_child(_backdrop)
	_tray = Tray.new()
	_tray.name = "BagModels"
	_tray.setup(ItemLook.mesh)
	_tray_stage.add_child(_tray)
	_hits = Control.new()
	_hits.name = "BackpackMat"
	_hits.mouse_filter = MOUSE_FILTER_PASS
	_tray_stage.add_child(_hits)
	_overlay = Tray.Overlay.new()
	_tray_stage.add_child(_overlay)
	_size_tray(4)


func _size_tray(lines: int) -> void:
	var px := Vector2(Contract.COLUMNS * CELL, maxi(1, lines) * CELL)
	for node: Control in [_tray_stage, _backdrop, _hits, _overlay]:
		node.custom_minimum_size = px
		node.size = px
	_backdrop.cols = Contract.COLUMNS
	_backdrop.rows = maxi(1, lines)


func _build_hotbar() -> void:
	hotbar.icon_for = previews.texture
	hotbar.name_for = WorldPort.supply_name
	hotbar.slot_input.connect(_on_hotbar_input)
	# Shown once an observation has rows or the folio opens.
	hotbar.hide()
	add_child(hotbar)


func _build_loadout() -> void:
	loadout.name = "Loadout"
	loadout.mouse_filter = MOUSE_FILTER_STOP
	loadout.add_theme_stylebox_override("panel", Wave2Widgets.frame_box("popup_frame"))
	_loadout_weight = Chrome.build_weight_stack()
	loadout.add_child(_loadout_weight.root)
	loadout.hide()
	add_child(loadout)


func _build_notice() -> void:
	notice.name = "Notice"
	notice.mouse_filter = MOUSE_FILTER_IGNORE
	notice.add_theme_stylebox_override("panel", Wave2Widgets.frame_box("popup_frame"))
	_notice_text = UiStyle.label("", UiStyle.PARCHMENT, 13, true)
	_notice_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	notice.add_child(_notice_text)
	notice.hide()
	add_child(notice)


# --- 観測の写し -----------------------------------------------------------


## 作り直すのは観測か開閉が変わったときだけ。通知・案内・鑑定待ちは文字だけを替える。
func _process(delta: float) -> void:
	_sent = false
	var opened := pickup.is_bag_open()
	var reopened := opened != _opened
	if reopened:
		_opened = opened
		pickup.self_modulate.a = 0.0 if opened else 1.0
		# 保存の知らせは画面の中ほどに出る。開いた手帳に重ねず、手帳の中で同じ文を出す。
		(journey.get_node("JourneyNotice") as CanvasLayer).visible = not opened
		_cancel_drag()
		menu.close()
		notice.hide()
		gear_open = false
		_slide = 0.0
		spread = false
		if not opened:
			page = "bag"
	if page != "bag" and _loot_rect().has_area():
		_turn_to("bag")
	var raw: Variant = port.objects.get("bag")
	if reopened or raw != _raw:
		_read(raw)
	elif not _appraisal.is_empty():
		_check_appraisal()
	_refresh_weight()
	if _opened and page == "stats" and port.kept_person() != _person:
		_show_person()
		_layout()
	elif _opened and page == "stats":
		_stats.show_body(port)
	_rest_on_tag(delta)
	_move_drawer(delta)
	_tick_notice(delta)
	_show_message()
	if _status_top() != _top or _opened and _loot_rect() != _loot_at:
		_layout()
	card.layout(size, _pointer)


## 旅の記録に残すホットバー。閉じていても、最後に送った操作のあとの鞄で確かめる。
func hotbar_state() -> Dictionary:
	return hotbar.state(Contract.read(port.objects.get("bag")))


## 状態の頁の能力は、左上の状態表示と同じ札で読む。
func explain_abilities(with: InspectionCard) -> void:
	_stats.card = with


## 再開した旅の登録。最初のコマを待たずに鞄を読み、直後の数字キーから効くようにする。
func restore_hotbar(saved: Dictionary) -> void:
	hotbar.restore(saved)
	_read(port.objects.get("bag"))


func _read(raw: Variant) -> void:
	# The game's own bag is read-only and stays the same instance until it changes, so comparing it takes
	# no look at the rows. A stand-in's may be edited under us.
	_raw = raw.duplicate(true) if raw is Dictionary and not raw.is_read_only() else raw
	bag = Contract.read(raw)
	if not bag.ok():
		for error: String in bag.errors:
			push_warning("inventory: broken bag observation: " + error)
	if _drag_id and bag.row(_drag_id) == null:
		_cancel_drag()
	if selected_id and bag.row(selected_id) == null:
		selected_id = 0
	if menu.visible and bag.row(_menu_id) == null:
		menu.close()
	_check_appraisal()
	_rebuild()
	if _drag_id:
		# The held piece may have been turned: lift it as it lies now.
		_lift(bag.row(_drag_id), bag.row(_drag_id).size)
		_update_drag()


func _rebuild() -> void:
	book.visible = _opened
	hotbar.refresh(bag)
	hotbar.visible = not bag.rows.is_empty() or _opened or hotbar.waits()
	_refresh_weight()
	if _opened:
		_rebuild_book()
	else:
		hotbar.show_selected(null)
	_layout()
	_hover()


## 荷重の二つの表示は、状態表示と同じ公開値の段階と境目を使う。段階は鞄が変わらなくても変わる。
## 閉じた鞄の荷重は一度だけ出す。状態表示が出していれば、右下の表示は出さない。
func _refresh_weight() -> void:
	var panel := _status_panel()
	loadout.visible = not _opened and (bag.weight_g > 0 or not bag.rows.is_empty()) \
			and not (panel != null and panel.visible and panel.weight_pill.visible)
	var needs := SelfVitals.read(port).needs
	var burden := [bag.weight_g, bag.max_weight_g, needs.burden_tier, needs.burden_threshold_permille] \
			if needs != null else [bag.weight_g, bag.max_weight_g]
	if burden == _burden:
		return
	_burden = burden
	for foot: Dictionary in [_weight, _loadout_weight]:
		Chrome.refresh_weight(foot, bag.weight_g, bag.max_weight_g, needs)


func _rebuild_book() -> void:
	_show_pages()
	var counts := {"all": bag.rows.size(), "gear": 0, "other": 0}
	for row: Contract.Row in bag.rows:
		counts["gear" if row.slot != "" else "other"] += 1
	for i in FILTERS.size():
		var key := str(FILTERS[i][0])
		_filter_buttons[i].text = "%s(%d)" % [FILTERS[i][1], counts[key]]
		Chrome.style_toggle(_filter_buttons[i], key == filter)
	_settle_selection()
	hotbar.show_selected(bag.row(selected_id))
	_rebuild_tray()
	var chosen := bag.row(selected_id)
	_vitruvian.selected_slot = chosen.slot if chosen != null and chosen.equipped else ""
	_vitruvian.refresh(bag)
	if page == "stats":
		_show_person()


func _show_person() -> void:
	_person = port.kept_person()
	_stats.show_person(bag, _person)
	_stats.show_body(port)


func _show_pages() -> void:
	Chrome.show_tab(_tabs, page)
	_stats.visible = page == "stats"
	_tag.visible = _opened and page == "bag"
	_tag.show_side(gear_open)
	_left_page.visible = page == "bag" and (spread or not gear_open)
	_drawer.visible = page == "bag" and (gear_open or _slide > 0.0)
	_spine.visible = _left_page.visible
	_drawer.custom_minimum_size.x = roundf(DRAWER_WIDTH * smoothstep(0.0, 1.0, _slide)) if _left_page.visible else RIGHT_PAGE_WIDTH


func _matches(row: Contract.Row) -> bool:
	return filter == "all" or (filter == "gear") == (row.slot != "")


## v1 と同じく、選んだ品が無いか絞り込みから外れたら、見えている先頭の品を選んで示す。
func _settle_selection() -> void:
	var current := bag.row(selected_id)
	if current != null and (current.equipped or _matches(current)):
		return
	_chosen = false
	selected_id = 0
	for row: Contract.Row in bag.rows:
		if not row.equipped and _matches(row):
			selected_id = row.id
			return


## 絵の無い品の名前を窪みに刻む文字（v1 は全品にモデルがあった）。
func _carved_name(text: String, ink: Color) -> Label:
	var label := UiStyle.clipped_label(text, ink, 11, true, HORIZONTAL_ALIGNMENT_CENTER)
	label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	label.add_theme_constant_override("outline_size", 3)
	label.add_theme_color_override("font_outline_color", Color("120b07"))
	return label


func _rebuild_tray() -> void:
	_size_tray(bag.lines)
	UiStyle.clear_children(_hits)
	_hit_nodes.clear()
	_render.clear()
	for row: Contract.Row in bag.rows:
		if row.equipped:
			continue
		var dimmed := not _matches(row)
		_render.append({
			"primary_id": row.id, "appearance": _look(row), "material": row.material, "broken": row.broken, "pos": row.cell, "size": row.size,
			"shape": Tray.rect_shape(row.size), "dimmed": dimmed, "selected": row.id == selected_id,
		})
	var drawn := _tray.sync_entries(Contract.COLUMNS, maxi(1, bag.lines), _render, _drag_id)
	for entry: Dictionary in _render:
		var row := bag.row(entry.primary_id)
		# 持ち上げた品の元の枠は、名前も番号も個数も無い空きに見せる（v1）。
		var lifted := row.id == _drag_id
		var hit := Tray.build_hit_area(row.rect(), entry.dimmed, -1 if lifted else hotbar.slot_of(row), 1 if lifted else row.count)
		hit.name = "Item%d" % row.id
		if entry.dimmed:
			hit.mouse_filter = MOUSE_FILTER_IGNORE
		hit.gui_input.connect(_on_item_input.bind(row.id))
		if not lifted and not drawn.has(row.id):
			var label := _carved_name(row.name, Items.ink(row, UiStyle.WHEAT))
			if entry.dimmed:
				label.modulate.a = 0.45
			UiStyle.fill_parent(label, 4.0)
			hit.add_child(label)
		_hits.add_child(hit)
		_hit_nodes[row.id] = hit
	_backdrop.entries = _render
	_backdrop.drag_item_id = _drag_id
	_backdrop.queue_redraw()
	_sync_overlay()


## 未鑑定で外見も知られていない品だけを v1 の布包みにする。モデルの無い外見の品は名前で示す。
static func _look(row: Contract.Row) -> String:
	if row.look == "":
		return "" if row.appearance == "" and not row.identified else "-"
	return row.look


func _sync_overlay() -> void:
	_overlay.entries = _render
	_overlay.hovered_id = _hovered_id
	_overlay.drag_active = _drag_id != 0 or _carrying
	_overlay.drag_item_id = _drag_id
	_overlay.drag_preview = _drag_preview
	_overlay.queue_redraw()
	_tray.show_drop_zone(_drag_preview)


func _status_panel() -> StatusPanel:
	return get_parent().get_node_or_null("StatusPanel") if is_inside_tree() else null


## 手帳の上端。兄弟の状態表示が出ていればその下に空ける。
func _status_top() -> float:
	var panel := _status_panel()
	return panel.get_rect().end.y + STATUS_GAP if panel != null and panel.visible else BARE_TOP


func _layout() -> void:
	if size.x <= 0:
		return
	_layout_hotbar()
	_layout_book()
	_place_notice()


func _layout_hotbar() -> void:
	hotbar.reset_size()
	var bar := hotbar.get_combined_minimum_size()
	var bar_zoom := minf(1.0, (size.x - EDGE * 2.0) / bar.x)
	hotbar.scale = Vector2.ONE * bar_zoom
	hotbar.position = Vector2((size.x - bar.x * bar_zoom) * 0.5, size.y - bar.y * bar_zoom - HOTBAR_MARGIN).floor()
	loadout.reset_size()
	loadout.size = loadout.get_combined_minimum_size()
	# Beside the hotbar on the bottom edge, clear of the play area; above it only when narrow.
	loadout.position = Vector2(size.x - loadout.size.x - 24, size.y - loadout.size.y - HOTBAR_MARGIN)
	if Rect2(loadout.position, loadout.size).intersects(Rect2(hotbar.position, bar * bar_zoom).grow(8)):
		loadout.position.y = hotbar.position.y - loadout.size.y - 8


## v1 の左上の置き場所に、右端の札まで入るよう原寸で置き、高さが足りないときは帯ごと縮める。掴んで動かした分は、
## 空けてある範囲の中に収める。装備の頁は、出きった手帳が画面に入り、亡骸の窓にもかからない時だけ鞄の頁の横へ
## 滑り出て、ほかは鞄の頁と入れ替わる。入れ替わっても手帳の幅と札の所は変わらない。
func _layout_book() -> void:
	_top = _status_top()
	_show_pages()
	var high := book.get_combined_minimum_size().y
	_hints.reset_size()
	_hints.size = _hints.get_combined_minimum_size()
	# 帯は鞄の頁の操作だけを書いている。
	_hints.visible = _opened and page == "bag" and _hints.size.x + EDGE * 2.0 <= size.x
	if page == "stats":
		_layout_stats(high)
		return
	var below := _hints.size.y + HINT_GAP if _hints.visible else 0.0
	var top := _top
	var bottom := hotbar.position.y - HOTBAR_GAP
	var reach := Chrome.GearTag.REACH
	var across := (size.x - EDGE * 2.0) / (SINGLE_WIDTH + reach)
	var beside := size.x - HOME_X - EDGE - reserve
	if reserve > 0.0 and beside >= SINGLE_WIDTH and beside < SINGLE_WIDTH + reach:
		# 札の分だけで亡骸の窓と並べなくなる幅では、札ごと手帳だけの幅に縮める。
		across = (beside - 1.0) / (SINGLE_WIDTH + reach)
	var zoom := minf(across, (bottom - top) / (high + below))
	if zoom < MIN_ZOOM:
		top = EDGE
		zoom = minf(across, (bottom - top) / (high + below))
	zoom = clampf(zoom, 0.01, 1.0)
	book.scale = Vector2.ONE * zoom
	var room := size.x - LEFT_EDGE * 2.0
	var left := LEFT_EDGE if size.x >= SPREAD_WIDTH + reach + HOME_X * 2.0 else 0.0
	var spot := func(wide: float) -> Rect2:
		var shown := Vector2(wide + reach, high) * zoom
		var lowest := Vector2(size.x - shown.x, bottom - (high + below) * zoom).max(Vector2(left, top))
		_home = Vector2(minf(HOME_X, lowest.x), top)
		return Rect2((_home + _offset).clamp(Vector2(left, top), lowest).floor(), shown)
	# 亡骸の窓の幅は画面だけで決める。頁の出入りで変えると、並べ直した品がポインターの下から動く。
	var widest := SPREAD_WIDTH if room - reserve >= SPREAD_WIDTH + reach else SINGLE_WIDTH
	spot.call(widest)
	_home_end = _home.x + (widest + reach) * zoom
	if _opened and loot != null and loot.visible:
		loot.share(self, free_room())
	_loot_at = _loot_rect()
	# 札の絵は影の分だけ REACH より広い。
	var fits: bool = room >= SPREAD_WIDTH + reach and not _loot_at.intersects((spot.call(SPREAD_WIDTH) as Rect2).grow(2.0))
	# 画面か窓か手帳が動いてかかるようになれば、品をやり取りする鞄の頁を残す。
	gear_open = gear_open and (fits or not spread)
	spread = fits and (gear_open or _slide > 0.0)
	if not spread:
		# 入れ替わっても手帳の幅と札の所は変わらない。札が少しでも見えて押せるうちは、頁を出しておく。
		var folio: Rect2 = spot.call(SINGLE_WIDTH)
		folio.size.x -= reach * zoom
		var tag := Rect2(folio.end.x, folio.position.y + Chrome.GearTag.DOWN * zoom, reach * zoom, _tag.size.y * zoom)
		gear_open = gear_open and not _loot_at.intersects(folio) and not _loot_at.encloses(tag)
		_slide = 1.0 if gear_open else 0.0
	_show_pages()
	book.reset_size()
	book.size = book.get_combined_minimum_size()
	book.position = spot.call(book.size.x).position
	_tag.hang(book)
	_hints.scale = book.scale
	var strip := _hints.size.x * zoom
	_hints.position = Vector2(
		clampf(book.position.x + book.size.x * zoom - strip, EDGE, maxf(EDGE, size.x - strip - EDGE)),
		book.position.y + high * zoom + HINT_GAP * zoom
	).floor()


## 状態の頁は手帳の幅が違うだけで、置き場所と縮め方は鞄の頁と同じ。
func _layout_stats(high: float) -> void:
	var wide := book.get_combined_minimum_size().x
	var bottom := hotbar.position.y - HOTBAR_GAP
	var across := (size.x - EDGE * 2.0) / wide
	var top := _top
	if minf(across, (bottom - top) / high) < MIN_ZOOM:
		top = EDGE
	var zoom := clampf(minf(across, (bottom - top) / high), 0.01, 1.0)
	book.scale = Vector2.ONE * zoom
	book.reset_size()
	book.size = Vector2(wide, high)
	var least := Vector2(LEFT_EDGE if size.x >= wide + LEFT_EDGE * 2.0 else 0.0, top)
	var most := Vector2(size.x - wide * zoom, bottom - high * zoom).max(least)
	_home = Vector2(minf(HOME_X, most.x), top)
	book.position = (_home + _offset).clamp(least, most).floor()


func _loot_rect() -> Rect2:
	return loot.window.get_global_rect() if loot != null and loot.visible else Rect2()


## 手帳とホットバーが空けている、横に並ぶ枠の場所。左右は手帳を閉じても動かしても変わらない。
func free_room() -> Rect2:
	var left := _home_end + EDGE
	var bottom := hotbar.position.y - HOTBAR_GAP if hotbar.visible else size.y - EDGE
	return Rect2(left, EDGE, size.x - EDGE - left, bottom - EDGE)


# --- 頁と窓の操作 ---------------------------------------------------------


func _close() -> void:
	pickup.turn_bag(port)
	# _process を待つと、その前に届いた次のキーが、閉じた頁に向けたものになる。
	if not pickup.is_bag_open():
		page = "bag"


func _turn_to(to: String) -> void:
	if page == to:
		return
	_cancel_drag()
	menu.close()
	notice.hide()
	page = to
	if _opened:
		_rebuild()


func _toggle_gear() -> void:
	_cancel_drag()
	_show_gear(not gear_open)


## 装備の頁を出すか、しまう。ここでは向きだけを決め、_move_drawer が動かす。途中で変えても、その所から戻る。
func _show_gear(out: bool) -> void:
	gear_open = out
	notice.hide()
	_layout()


func _move_drawer(delta: float) -> void:
	var to := 1.0 if gear_open else 0.0
	if _slide == to:
		return
	_slide = move_toward(_slide, to, delta / SLIDE_SECONDS)
	_layout()
	# 止まったままのポインターの下へ、部位の枠が動いてくる。
	if _drag_id:
		_update_drag()
	_hover()


## ポインターの下の部位。鞄の後ろにまだ隠れている所は数えない。
func _slot_under_pointer() -> String:
	return _vitruvian.hit_test_slot_at_global(_pointer) if _over_gear_page() else ""


func _over_gear_page() -> bool:
	return _drawer.is_visible_in_tree() and _drawer.get_global_rect().has_point(_pointer)


func _set_filter(value: String) -> void:
	_cancel_drag()
	filter = value
	_rebuild_book()


func _on_grip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_grip_from = _pointer if event.pressed else Vector2(-1, -1)
	elif event is InputEventMouseMotion and _grip_from.x >= 0:
		# 画面の端に寄せられていても、見えている所から動かす。
		_offset = book.position - _home + _pointer - _grip_from
		_grip_from = _pointer
		_layout()
		_offset = book.position - _home


# --- 操作の送信 -----------------------------------------------------------


## 型の確かな最新の観測に今も載り、その行が申し出ている操作だけを送る。
func _send(id: int, action: String, at := Vector2i(-1, -1)) -> bool:
	menu.close()
	if _sent or not bag.ok():
		if not bag.ok():
			_notify("鞄の情報を読み取れないため、操作できません")
		return false
	var row := bag.row(id)
	if row == null or not row.offers(action) or not Contract.ROW_ACTIONS.has(action):
		return false
	return _issue(row, action, at)


func _send_bag(action: String) -> void:
	_cancel_drag()
	menu.close()
	if _sent or not Contract.BAG_ACTIONS.has(action):
		return
	if not bag.ok():
		_notify("鞄の情報を読み取れないため、操作できません")
		return
	_issue(null, action, Vector2i(BagContract.NO_CELL, BagContract.NO_CELL))


func _issue(row: Contract.Row, action: String, at: Vector2i) -> bool:
	_sent = true
	var id := row.id if row != null else BagContract.WHOLE_BAG
	var before := row
	var result := port.bag_action(id, action, at.x, at.y)
	if result != "":
		if not Contract.REFUSALS.has(result):
			push_warning("inventory: unknown bag refusal %s" % result)
		_notify(Items.refusal(result))
		return false
	if action in [BagContract.IDENTIFY, BagContract.IDENTIFY_SCROLL]:
		_appraisal = {
			"id": id, "identified": before.identified, "retry_tick": before.retry_tick, "name": before.name,
			"deadline": Time.get_ticks_msec() + APPRAISAL_WAIT_MSEC,
		}
		_notify("鑑定しています…")
	else:
		_notify(Items.DONE[action] if row == null else "%s　%s" % [row.name, Items.DONE[action]])
	return true


## 鑑定を送った品の行が、送る前と変わった時点で結果を伝える。変わらなければ待ち、期限で打ち切る。
func _check_appraisal() -> void:
	if _appraisal.is_empty():
		return
	var row := bag.row(_appraisal.id)
	if row == null:
		_appraisal = {}
		return
	if row.identified and not _appraisal.identified:
		_notify("鑑定結果　%s" % row.name)
		_appraisal = {}
	elif row.retry_tick != _appraisal.retry_tick and row.retry_tick >= 0:
		_notify("正体は分からなかった　%s" % _retry(row))
		_appraisal = {}
	elif Time.get_ticks_msec() >= _appraisal.deadline:
		_notify("鑑定の結果はまだ分からない")
		_appraisal = {}


func _retry(row: Contract.Row) -> String:
	if row.retry_tick < 0:
		return ""
	var now: int = port.snapshot.get("tick", 0)
	var text := Contract.retry_text(row.retry_tick, now, port.ticks_per_second())
	return text + ("（一時停止中は進まない）" if port.paused and text != "" and not text.begins_with("今") else "")


## 拾得の結果は左上の状態の行が出す。手帳はその行を隠して開くので、開いている間は手帳が出す。
func _on_pickup_feedback(message: String) -> void:
	_notify(message, true)


func _on_journey_notice(text: String) -> void:
	_journey_text = text


## on_status は、閉じていれば状態の行が同じ文を出す知らせ。
func _notify(message: String, on_status := false) -> void:
	_feedback_on_status = on_status
	_feedback = message
	if _opened:
		# 新しい知らせが確認の文に替わる。見えない確認に、次の F5・F9 が答えないようにする。
		_journey_text = ""
		journey.cancel_pending()
	_notice_left = NOTICE_SECONDS
	_show_message()


func _show_message() -> void:
	var lines := PackedStringArray()
	if _opened and _journey_text != "":
		lines.append(_journey_text)
	elif _feedback != "":
		lines.append(_feedback)
	# 読み取れない鞄の断りは一度だけ言う。
	if _opened and (bag.ok() or _feedback == ""):
		var hint := _hint()
		if hint != "":
			lines.append(hint)
	var text := "\n".join(lines)
	if text != _footer.text:
		_footer.text = text
	# 開いた手帳は左上の状態の行を隠すので、鞄の頁の足が見えないときは同じ文を札に出す。閉じていれば
	# 一時停止は状態の行が出し、札は手帳からの知らせだけを出す。
	var elsewhere := _left_page.visible if _opened else _feedback_on_status
	var told := "" if elsewhere else text if _opened else _feedback
	notice.visible = told != ""
	if notice.visible:
		_fit_notice(told)
		_place_notice()


func _tick_notice(delta: float) -> void:
	if _notice_left <= 0:
		return
	_notice_left -= delta
	if _notice_left <= 0:
		_feedback = ""


## 札の文を、開いた手帳なら頁の幅、閉じていれば画面の幅に収まるところで折る。
func _fit_notice(text: String) -> void:
	var room := (book.size.x * book.scale.x if _opened else size.x) - NOTICE_MARGIN
	if _notice_text.text == text and _notice_room == room:
		return
	_notice_room = room
	_notice_text.text = text
	var font := _notice_text.get_theme_font("font")
	var font_size := _notice_text.get_theme_font_size("font_size")
	var widest := 0.0
	for line in text.split("\n"):
		widest = maxf(widest, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	_notice_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if widest > room else TextServer.AUTOWRAP_OFF
	_notice_text.custom_minimum_size.x = minf(ceilf(widest), room)
	# 折り返す Label は前の幅の高さを覚えている（item_card.gd と同じ）。
	_notice_text.size = _notice_text.custom_minimum_size
	_notice_text.update_minimum_size()


## 手帳の鞄の頁に出せない知らせ。拾得・階段・状態の案内が並ぶ上端を避け、ホットバーの上に出す。
## 装備の頁を開いているときは、キーの帯にも重ならないよう手帳の下縁の内側に出す。
func _place_notice() -> void:
	notice.reset_size()
	notice.size = notice.get_combined_minimum_size()
	var at := Vector2((size.x - notice.size.x) * 0.5, hotbar.position.y - notice.size.y - 8.0)
	if _opened:
		var shown := book.size * book.scale
		at = book.position + Vector2((shown.x - notice.size.x) * 0.5, shown.y - notice.size.y - Chrome.FOLIO_PAD_BOTTOM * book.scale.y)
		# 状態の頁は下まで埋まっているので、手帳の下、無ければ頁の上、無ければ右に逃がす。
		if page == "stats":
			var under := book.position.y + shown.y
			var above := _stats.get_global_rect().position.y - notice.size.y
			if under + notice.size.y <= hotbar.position.y:
				at.y = under
			elif above >= EDGE:
				at.y = above
			elif book.position.x + shown.x + EDGE + notice.size.x <= size.x - EDGE:
				at = Vector2(book.position.x + shown.x + EDGE, book.position.y + (shown.y - notice.size.y) * 0.5)
			else:
				at.y = book.position.y
	elif loadout.visible and Rect2(at, notice.size).intersects(Rect2(loadout.position, loadout.size).grow(8)):
		at.y = loadout.position.y - notice.size.y - 8.0
	notice.position = at.max(Vector2(EDGE, EDGE)).floor()


## いま言っておくこと。足もとの品は地面の輪が示すので、ここには書かない（#138）。
func _hint() -> String:
	if not bag.ok():
		return "鞄の情報を読み取れません"
	var held := bag.row(_drag_id)
	if held != null and not held.equipped and _over_ground():
		return "放すと足もとに置く"
	if _over_tag(held):
		return "このまま重ねていると、装備の頁が開く"
	return "一時停止中" if port.paused else ""


# --- 入力 -----------------------------------------------------------------


func _on_item_input(event: InputEvent, id: int) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	# Selecting rebuilds the tray and frees this hit area; claim the click first so it never
	# falls through to the ground as a travel order.
	get_viewport().set_input_as_handled()
	var row := bag.row(id)
	if row == null:
		return
	if event.button_index == MOUSE_BUTTON_LEFT:
		if event.double_click:
			_cancel_drag()
			_select(id)
			_send(id, Items.primary(row))
			return
		_select(id)
		if row.offers(BagContract.MOVE) or row.offers(BagContract.EQUIP):
			_press_id = id
			# _input has already read the viewport position; the hit area's event is in its own cells.
			_press_at = _pointer
			_grab = Vector2i((event.position / CELL).floor()).clamp(Vector2i.ZERO, row.size - Vector2i.ONE)
	elif event.button_index == MOUSE_BUTTON_RIGHT:
		if _drag_id:
			_send(_drag_id, BagContract.ROTATE)
		else:
			_open_context(row)


func _on_socket_input(event: InputEvent, slot: String, worn: Contract.Row) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	get_viewport().set_input_as_handled()
	if event.button_index == MOUSE_BUTTON_LEFT:
		if worn != null:
			if event.double_click:
				_send(worn.id, Items.primary(worn))
			else:
				_select(worn.id)
				if worn.offers(BagContract.UNEQUIP):
					_press_id = worn.id
					_press_at = _pointer
					_grab = Vector2i.ZERO
		else:
			# v1: 空いた部位を押すと、選んでいる品がその部位の品なら着ける。
			var chosen := bag.row(selected_id)
			if _chosen and chosen != null and chosen.slot == slot and not chosen.equipped:
				_send(chosen.id, BagContract.EQUIP)
	elif event.button_index == MOUSE_BUTTON_RIGHT and worn != null:
		_open_context(worn)


func _on_hotbar_input(event: InputEvent, index: int) -> void:
	if event is InputEventMouseButton and event.pressed:
		get_viewport().set_input_as_handled()
		if at_rest.call():
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			_activate(index)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_unregister(index)


## Uses a thing or puts it on. As in v1, pressing the slot of a worn piece never takes it off:
## a second press would undo the first. The socket and the menu do that.
func _activate(index: int) -> void:
	var row := bag.row(hotbar.bound[index])
	var action := Items.primary(row)
	if action in [BagContract.USE, BagContract.EQUIP]:
		_send(row.id, action)


## The menu, the digits and a drop on the bar all register here. A thing that is neither used nor
## worn would only leave a slot that does nothing in the place of one that did.
func _register(index: int, id: int) -> void:
	var row := bag.row(id)
	if row == null:
		return
	if Items.primary(row) == "":
		_notify("使うか身に着ける品だけを、ホットバーに登録できる")
		return
	hotbar.assign(index, row)
	_rebuild()


func _unregister(index: int) -> void:
	hotbar.remove(index)
	_rebuild()


func _select(id: int) -> void:
	_chosen = true
	if selected_id != id:
		selected_id = id
		_rebuild_book()


func _open_context(row: Contract.Row) -> void:
	_cancel_drag()
	card.hide_card()
	_select(row.id)
	_menu_id = row.id
	var entries: Array = []
	for action: String in Items.ACTIONS:
		if row.offers(action):
			entries.append({
				"label": Items.ACTIONS[action], "callback": _send.bind(row.id, action, Vector2i(-1, -1)),
				"hotkey": Items.HOTKEYS.get(action, &""),
				"color": UiStyle.WHEAT if action.begins_with(BagContract.IDENTIFY) else UiStyle.PARCHMENT,
			})
	if not row.identified and not row.offers(BagContract.IDENTIFY) and row.retry_tick >= 0:
		entries.append({"kind": "note", "label": "自分で鑑定　" + _retry(row), "color": UiStyle.INK_5})
	# 数字キーで使える品だけを登録できる（_register と同じ規則）。
	if Items.primary(row) != "":
		var current := hotbar.slot_of(row)
		var slots: Array = []
		for index in Hotbar.SIZE:
			slots.append({
				"label": ("✓ " if index == current else "") + "スロット", "hotkey": Hotbar.ACTIONS[index],
				"callback": _register.bind(index, row.id),
			})
		entries.append({"kind": "separator"})
		entries.append({"kind": "submenu", "label": "ホットバーに登録", "entries": slots})
		if current >= 0:
			entries.append({
				"label": "ホットバーから解除", "color": UiStyle.STONE_LIGHT, "callback": _unregister.bind(current),
			})
	if entries.is_empty():
		entries.append({"kind": "note", "label": "今できる操作はありません", "color": UiStyle.INK_5})
	var subtitle := EncumbranceView.grams(row.weight_g)
	if Items.SLOTS.has(row.slot):
		subtitle = Items.SLOTS[row.slot] + ("・装備中" if row.equipped else "") + " · " + subtitle
	menu.open(_pointer, Items.title(row), subtitle, entries,
			previews.texture(row.look, row.material, row.slot, row.broken), Items.ink(row, UiStyle.WHEAT))


func _pointed() -> Contract.Row:
	if menu.visible or _drag_id:
		return null
	if _opened:
		for id: int in _hit_nodes:
			var hit: Control = _hit_nodes[id]
			if hit.mouse_filter != MOUSE_FILTER_IGNORE and hit.is_visible_in_tree() and hit.get_global_rect().has_point(_pointer):
				return bag.row(id)
		var slot := _stats.slot_at(_pointer) if page == "stats" else _slot_under_pointer()
		if slot != "":
			return bag.worn(slot)
	var index := hotbar.index_at(_pointer)
	return bag.row(hotbar.bound[index]) if index >= 0 else null


func _hover() -> void:
	var row := _pointed()
	var id := row.id if row != null else 0
	if id != _hovered_id:
		_hovered_id = id
		_sync_overlay()
	if row == null:
		var index := hotbar.index_at(_pointer) if not menu.visible and not _drag_id else -1
		if index >= 0 and hotbar.waiting(index) != "":
			# 観測番号は正なので、枠の説明は負の番号で見分ける。
			card.watch(-1 - index, func() -> Array: return Card.waiting_rows(hotbar.waiting_name(index)))
		else:
			card.hide_card()
		return
	var current := bag
	card.watch(id, func() -> Array: return Card.item_rows(row, current, _retry(row)))


func _input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	_pointer = event.position
	if event is InputEventMouseMotion:
		if _press_id and not _drag_id and _pointer.distance_to(_press_at) >= DRAG_THRESHOLD_PX:
			_start_drag()
		if _drag_id:
			if _drawn_at.is_finite() and _pointer.distance_to(_drawn_at) >= DRAG_THRESHOLD_PX:
				_drawn_at = Vector2.INF
			_update_drag()
			get_viewport().set_input_as_handled()
		_hover()
	elif event is InputEventMouseButton:
		if _drag_id and event.pressed and event.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
			_send(_drag_id, BagContract.ROTATE)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			if _drag_id:
				_drop()
				get_viewport().set_input_as_handled()
			_press_id = 0
			_grip_from = Vector2(-1, -1)


## 窓を開いたまま使えるキー（press_order.gd）。足元の物は、鞄を見ながら拾える。
var passing: Array = Actions.BESIDE + [&"take", &"take_next"]


# Not _opened, which is a frame late: a key right after the one that opens the bag is for the bag.
func keeps_keys() -> bool:
	return pickup.is_bag_open()


func use(given: Array) -> bool:
	if not is_processing_input() or not _key(given):
		return false
	_journey_text = ""
	return true


func _key(given: Array) -> bool:
	var place := Hotbar.ACTIONS.find_custom(func(action: StringName) -> bool: return action in given)
	if place >= 0:
		var hovered := _pointed() if _opened else null
		if hovered != null:
			_register(place, hovered.id)
		else:
			_activate(place)
		return true
	if &"stats" in given and not _loot_rect().has_area():
		if pickup.is_bag_open() and page == "stats":
			_close()
		elif pickup.is_bag_open() or pickup.turn_bag(port):
			_turn_to("stats")
		return true
	if &"bag" in given and pickup.is_bag_open() and page == "stats":
		_turn_to("bag")
		return true
	if not _opened:
		return false
	if &"ui_cancel" in given:
		if _drag_id or _press_id:
			_cancel_drag()
		else:
			_close()
		return true
	if &"item_rotate" in given and page == "bag":
		var target := _drag_id
		if not target:
			var hovered := _pointed()
			target = hovered.id if hovered != null else selected_id
		_send(target, BagContract.ROTATE)
		return true
	return false


# --- ドラッグ -------------------------------------------------------------


func _start_drag() -> void:
	var row := bag.row(_press_id)
	if row == null:
		_cancel_drag()
		return
	_drag_id = row.id
	card.hide_card()
	menu.close()
	_lift(row, row.size)
	_rebuild_tray()
	_update_drag()


## Draws `row` in the hand, the way round it lies in the bag.
func _lift(row: Contract.Row, cells: Vector2i) -> void:
	_held.view_distance = _tray.camera_distance()
	var drawn := _held.sync_entries(cells.x, cells.y, [{
		"primary_id": row.id, "appearance": _look(row), "material": row.material, "broken": row.broken, "pos": Vector2i.ZERO, "size": cells,
		"shape": Tray.rect_shape(cells), "dimmed": false, "selected": false,
	}], 0, _tray.shared_scale)
	_held_name.text = row.name
	_held_name.add_theme_color_override("font_color", Items.ink(row, UiStyle.WHEAT))
	_held_name.visible = drawn.is_empty()
	_held_name.size = Vector2(cells * CELL)
	_held.scale = book.scale
	_held_name.scale = book.scale


func _update_drag() -> void:
	var row := bag.row(_drag_id)
	if row == null:
		_cancel_drag()
		return
	_grab = _grab.clamp(Vector2i.ZERO, row.size - Vector2i.ONE)
	_hold(row.size, _grab, row.offers(BagContract.MOVE) and not row.equipped)
	if row.slot != "" and not row.equipped and row.offers(BagContract.EQUIP):
		_vitruvian.set_drop_highlight(row.slot, "" if _drawn_at.is_finite() else _slot_under_pointer())
	_light_tag(row)
	_sync_overlay()


## 手の品をポインターの所に描き、鞄のマスの上なら置く先を示す。
func _hold(cells: Vector2i, grab: Vector2i, places: bool) -> void:
	_cursor.show_token(_pointer - (Vector2(grab) + Vector2.ONE * 0.5) * CELL * book.scale)
	_held.scale = book.scale
	_drag_preview = {}
	if places and _over_tray():
		var cell := Vector2i(((_tray_stage.get_global_transform().affine_inverse() * _pointer) / CELL).floor()) - grab
		_drag_preview = {"pos": cell, "shape": Tray.rect_shape(cells)}


func _over_tray() -> bool:
	return _tray_stage.is_visible_in_tree() and _tray_stage.get_global_rect().has_point(_pointer) \
			and not (loot != null and loot.covers(_pointer))


## 鞄の品を引いているか。
func holds() -> bool:
	return _drag_id != 0


## 亡骸や足もとの枠から引かれてきた品を、鞄の品と同じに描く。手帳が休んでいる間も枠が呼ぶ。
## 鞄の行数より長い品は、規則がそのマスへ置くときと同じく横にして持つ。
func carry(row: Contract.Row, grab: Vector2i, at: Vector2) -> void:
	_pointer = at
	var turned := row.size.y > bag.lines
	var cells := Vector2i(row.size.y, row.size.x) if turned else row.size
	if not _carrying:
		_carrying = true
		card.hide_card()
		_lift(row, cells)
	_hold(cells, Vector2i(grab.y, grab.x) if turned else grab, true)
	_sync_overlay()


## 引かれてきた品を今放せば入るマス。鞄のマスの上でなければ ANY_CELL。
func carried_cell() -> Vector2i:
	return _drag_preview.get("pos", BagContract.ANY_CELL)


func put_away() -> void:
	_carrying = false
	_drag_preview = {}
	_cursor.hide_token()
	_sync_overlay()


# 装備の頁をしまったまま、鞄の品を札へ引いたとき：札に重ねていると頁が出て、着ける部位を選んで放せる。
# 札の上で放しても何も起きない。引いた品が出した頁は、その頁の上で放したときだけ残り、ほかでは元へ戻る。


## 札が待っている品か。装備の頁が出ていれば、部位の枠が受け取る。
func _tag_takes(row: Contract.Row) -> bool:
	return row != null and not gear_open and row.slot != "" and not row.equipped and row.offers(BagContract.EQUIP)


## 手帳が亡骸の窓の下で休む所では、押しても効かないのと同じく、品も受けない。
func _over_tag(row: Contract.Row) -> bool:
	return _tag_takes(row) and _tag.get_global_rect().has_point(_pointer) and not book.get_global_rect().has_point(_pointer) \
			and not _loot_rect().has_point(_pointer) and not _loot_rect().intersects(book.get_global_rect())


## row は手にある品。無ければ null。
func _light_tag(row: Contract.Row) -> void:
	_tag.modulate = Chrome.GearTag.RECEIVING if _over_tag(row) else Chrome.GearTag.READY if _tag_takes(row) else Color.WHITE


func _rest_on_tag(delta: float) -> void:
	_over_tag_for = _over_tag_for + delta if _over_tag(bag.row(_drag_id)) else 0.0
	if _over_tag_for >= TAG_DWELL:
		_drawn_by_drag = true
		_drawn_at = _pointer
		_show_gear(true)
		_update_drag()


## 今放せば足もとに置く所か。地面の枠の上か、どの窓も載っていない世界の上。
func _over_ground() -> bool:
	if loot != null and loot.covers(_pointer):
		return loot.over_ground(_pointer)
	return get_viewport_rect().has_point(_pointer) and not (get_children() + [_status_panel()]).any(func(part: Node) -> bool:
		return part is Control and part.visible and (part == _hints or part.mouse_filter != MOUSE_FILTER_IGNORE) \
				and part.get_global_rect().has_point(_pointer))


func _drop() -> void:
	if _drawn_at.is_finite():
		_cancel_drag()
		return
	var row := bag.row(_drag_id)
	var puts_down := _over_ground()
	var preview := _drag_preview
	var on_tray := _over_tray()
	var slot := _slot_under_pointer()
	var bar := hotbar.index_at(_pointer)
	_drawn_by_drag = _drawn_by_drag and not _over_gear_page()
	_cancel_drag()
	if row == null:
		return
	if puts_down:
		if row.equipped:
			_notify("身に着けている品は、外してから置く")
		else:
			_send(row.id, BagContract.DROP)
	elif loot != null and loot.covers(_pointer):
		return
	elif bar >= 0:
		_register(bar, row.id)
	elif on_tray:
		if row.equipped:
			_send(row.id, BagContract.UNEQUIP)
		elif not preview.is_empty() and preview.pos != row.cell:
			_send(row.id, BagContract.MOVE, preview.pos)
	elif slot != "" and slot == row.slot and not row.equipped:
		_send(row.id, BagContract.EQUIP)


func _cancel_drag() -> void:
	var was := _drag_id != 0
	_press_id = 0
	_drag_id = 0
	_drawn_at = Vector2.INF
	_drag_preview = {}
	if _cursor != null:
		_cursor.hide_token()
	if _vitruvian != null:
		_vitruvian.clear_drop_highlight()
		_light_tag(null)
	if was and _opened:
		_rebuild_tray()
	if _drawn_by_drag:
		_drawn_by_drag = false
		_show_gear(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_cancel_drag()
