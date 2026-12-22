extends "res://explore/loot/loot_panel.gd"
## 店の窓。亡骸や地面の窓と同じ枠を手帳の横に開き、棚の品を実寸のマスに並べる（オーナー決定、#120）。
## 棚の品を押して選ぶと下に買う値段とボタンが、手帳の鞄の品を押すと売る値段とボタンが出る。押し間違いで
## 金が動かないよう、亡骸の窓と違って一度押しただけでは何も起きない。棚の品の二度押しと、鞄と棚の間を引く
## 操作は、そのまま売り買いになる。店の金で足りない品は、引いて放すと交換へ進む。
##
## 店の金で足りない品は「品で受け取る」から棚の品を選び、足りない分を埋めて交換する。値段も、足りるか
## どうかも、断る理由も query_trade と query_exchange が答え、ここでは足し算をしない。未鑑定の品には世界が
## 見せる値段しか無いので、交換の途中でもそれだけが出る。

## 取引が終わった。player が閉じたか、世界が終わらせた。
signal closed

const Visit := preload("visit.gd")
const Stall := preload("stall.gd")
const Money := preload("money.gd")

const BUY := "buy"
const SELL := "sell"
const LEDGER_PAD := Vector4i(16, 12, 16, 16)
const COUNTER_HEIGHT := 58.0
const BUTTON_WIDTH := 84.0
const BUTTON_HEIGHT := 30.0
const GAP := 6
const SUM_GAP := 4
const TAG_PAPER := Color("e9dcbd")
const TAG_WORN := Color("a99c86")
const TAG_EDGE := Color("6d5740")
const TAG_RED := Color("7d2932")
const TAG_SIZE := 10
const MARK_SHADE := Color("1e1621")
const CHOSEN_WIDTH := 4
## 取引を断る理由。trade_vocabulary の全部がある。
const REFUSALS := {
	"fallen": "倒れていて取引できない",
	"unavailable": "今は取引できない",
	"out_of_reach": "手が届かない",
	"equipped": "身に着けている品は、外してから売る",
	"not_traded": "この品は店では扱わない",
	"insufficient_money": "所持金が足りない",
	"shop_cannot_pay": "店の金と棚の品を合わせても、売値に届かない",
	"goods_needed": "店の金が足りない。残りは棚の品で受け取れる",
	"no_space": "鞄に空きがない",
	"too_heavy": "重さの上限を超える",
}
## 世界が取引を終わらせた理由。
const ENDED := {
	"fallen": "倒れたので、取引を終えた",
	"out_of_reach": "店の人と離れたので、取引を終えた",
	"unavailable": "店の人が見えなくなったので、取引を終えた",
}

var visit: Visit
var stall := Stall.new()

## 選んでいる棚の品か、売ろうとしている鞄の品。どちらか一つで、無ければ 0。
var _picked_id := 0
var _selling_id := 0
## 売る品の代わりに受け取る品を選んでいる間だけ真。
var _bartering := false
var _goods: Array[int] = []
var _terms := {}
## この画面で売り、まだ棚にある品。記録には残らない。
var _sold: Dictionary[int, bool] = {}
var _purse: Money
var _till: Money
var _counter: PanelContainer
var _bottom: HBoxContainer
var _what: Label
var _caption: Label
var _price: Money
var _sum: Money
var _tail: Label
## 一言の全部。選んだ数だけの行 _count と、理由や額の行（_foot・_sum・_tail）。
var _said: VBoxContainer
var _count: Label
var _cancel: Button
var _do: Button


func _init(world_port: RefCounted, trade: Visit, table: Taking = Taking.read()) -> void:
	super(world_port, table)
	name = "ShopPanel"
	visit = trade


# --- 開閉と観測 -----------------------------------------------------------


func open_for(partner: int) -> void:
	close()
	if not visit.open(partner):
		feedback.emit("今は取引できない")
		return
	source_id = partner
	_read()
	visible = true
	_rebuild()


## 観測のたび、visit が取り直したあとに呼ぶ。棚が空でも、売るために開いたままにする。
func refresh() -> void:
	if not visible:
		return
	if not visit.active():
		_leave(ENDED.get(visit.ended, ENDED.unavailable))
	elif _read():
		_rebuild()


func close() -> void:
	var was := visible
	super()
	visit.close()
	stall = Stall.new()
	loot = stall
	_drop_choice()
	if was:
		closed.emit()


func _drop_choice() -> void:
	_picked_id = 0
	_selling_id = 0
	_stop_barter()


func _stop_barter() -> void:
	_bartering = false
	_goods.clear()
	_terms = {}


func _read() -> bool:
	var raw_bag: Variant = port.objects.get("bag")
	if visit.view == _raw and raw_bag == _raw_bag:
		return false
	if visit.view != _raw:
		stall = Stall.read_trade(visit.view)
		loot = stall
		for error: String in stall.errors:
			push_warning("shop: broken observation: " + error)
	_raw = visit.view
	_raw_bag = raw_bag
	bag = BagRows.read(raw_bag)
	if stall.row(_picked_id) == null:
		_picked_id = 0
	if _selling_id != 0 and (bag.row(_selling_id) == null or stall.offer(_selling_id) == null):
		_selling_id = 0
		_stop_barter()
	for id: int in _sold.keys():
		if stall.row(id) == null:
			_sold.erase(id)
	if _bartering:
		_goods = _goods.filter(func(id: int) -> bool: return stall.row(id) != null)
		_reckon()
	return true


func _name() -> String:
	for person: Dictionary in port.objects.get("residents", []):
		if person.observed_id == source_id:
			return "%sの店" % person.name
	return "店"


## 選んだ品で交換するとどうなるかを、世界に聞く。
func _reckon() -> void:
	_terms = port.query_exchange(source_id, _selling_id, PackedInt64Array(_goods))


# --- 組み立て -------------------------------------------------------------


func _build_window() -> void:
	window.name = "ShopWindow"
	window.mouse_filter = MOUSE_FILTER_STOP
	window.mouse_force_pass_scroll_events = false
	var frame := Wave2Widgets.frame_box("ledger_frame", LEDGER_PAD)
	window.add_theme_stylebox_override("panel", frame)
	add_child(window)
	var column := UiStyle.vbox(window, 5)
	var bar := _build_bar()
	column.add_child(bar)
	_icon.texture = UiStyle.voxel_texture("emblem_scale")
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_purse = _build_money(_icon.get_parent(), "所持金")
	# × は端のまま。
	_icon.get_parent().move_child(_icon.get_parent().get_node("CloseButton"), -1)
	var inset := MarginContainer.new()
	inset.mouse_filter = MOUSE_FILTER_IGNORE
	for side: String in ["left", "right"]:
		inset.add_theme_constant_override("margin_" + side, 4)
	column.add_child(inset)
	var head := UiStyle.hbox(inset, 6)
	var shelf := UiStyle.label("店の棚", UiStyle.WHEAT, 13, true)
	shelf.size_flags_horizontal = SIZE_EXPAND_FILL
	head.add_child(shelf)
	_till = _build_money(head, "店の持ち金")
	_build_cells(column)
	_build_counter(column)
	_chrome = frame.get_minimum_size().x + _mat.get_combined_minimum_size().x


func _build_money(row: Control, caption: String) -> Money:
	row.add_child(UiStyle.label(caption, UiStyle.STONE_LIGHT, 11))
	var money := Money.new(UiStyle.GOLD_LIGHT, 15)
	row.add_child(money)
	return money


## 上の行は左に品、右端に値段。下の行は右端にボタン、そのすぐ左に一言（オーナー決定、#120）。
## 一言が入らないときの置き方は _arrange が決める。
func _build_counter(column: Control) -> void:
	_counter = PanelContainer.new()
	_counter.name = "Counter"
	_counter.mouse_filter = MOUSE_FILTER_IGNORE
	_counter.custom_minimum_size.y = COUNTER_HEIGHT
	_counter.add_theme_stylebox_override("panel", UiStyle.box(Color(0.09, 0.13, 0.10, 0.92), Color("435744"), 1, 0, 6))
	column.add_child(_counter)
	var lines := UiStyle.vbox(_counter, 2)
	var top := UiStyle.hbox(lines, GAP)
	_what = UiStyle.label("", UiStyle.PARCHMENT, 13, true)
	_what.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(_what)
	_caption = UiStyle.label("", UiStyle.STONE_LIGHT, 11)
	top.add_child(_caption)
	_price = Money.new(UiStyle.GOLD_LIGHT, 14)
	top.add_child(_price)
	_bottom = UiStyle.hbox(lines, GAP)
	_bottom.alignment = BoxContainer.ALIGNMENT_END
	_bottom.custom_minimum_size.y = BUTTON_HEIGHT
	_said = UiStyle.vbox(_bottom, 0)
	_said.alignment = BoxContainer.ALIGNMENT_CENTER
	_said.size_flags_horizontal = SIZE_EXPAND_FILL
	_count = UiStyle.label("", UiStyle.PARCHMENT_DIM, 11)
	_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_said.add_child(_count)
	var under := UiStyle.hbox(_said, SUM_GAP)
	under.alignment = BoxContainer.ALIGNMENT_END
	_foot = UiStyle.label("", UiStyle.PARCHMENT_DIM, 11)
	_foot.name = "Foot"
	_foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	under.add_child(_foot)
	_sum = Money.new(UiStyle.GOLD_LIGHT, 11)
	under.add_child(_sum)
	_tail = UiStyle.label("", UiStyle.PARCHMENT_DIM, 11)
	under.add_child(_tail)
	_cancel = _build_button(_bottom, "やめる", "slab_walnut", _leave_barter)
	_do = _build_button(_bottom, "", "slab_walnut", _press_do)


func _build_button(row: Control, text: String, slab: String, pressed: Callable) -> Button:
	var button := Wave2Widgets.slab_button(text, slab, pressed, BUTTON_HEIGHT)
	button.focus_mode = FOCUS_NONE
	button.custom_minimum_size.x = BUTTON_WIDTH
	row.add_child(button)
	return button


# --- 表示 -----------------------------------------------------------------


func _rebuild() -> void:
	_title.text = _name()
	_purse.put(stall.money)
	_till.put(stall.shop_money)
	if menu.visible and stall.row(_menu_id) == null:
		menu.close()
	if _pinned_id != 0 and stall.row(_pinned_id) == null:
		_unpin()
	if dragging() and stall.row(maxi(_press_id, _drag_id)) == null:
		_let_go()
	# 下の欄は列の数で折り方が変わり、その高さで棚の行の数が変わる。
	_grid.follow(stall.rows, _columns())
	_show_foot()
	_show_cells()
	_layout()


## 値札と印は品の当たり判定の子にして、品と一緒に動かす。
func _show_cells() -> void:
	super()
	for entry: Dictionary in _overlay.entries:
		entry.selected = entry.primary_id == _picked_id
	_overlay.queue_redraw()
	for row: BagRows.Row in stall.rows:
		if row.id == _drag_id:
			continue
		var hit := _hits.get_node("Loot%d" % row.id) as Control
		if _goods.has(row.id):
			_mark_chosen(hit)
		if _sold.has(row.id):
			_mark_sold(hit)
		if stall.offer(row.id) != null:
			hit.add_child(_tag(row, stall.offer(row.id)))


func _tag(row: BagRows.Row, offer: Stall.Offer) -> Control:
	var tag := PanelContainer.new()
	tag.name = "Tag"
	tag.mouse_filter = MOUSE_FILTER_IGNORE
	# 交換では買えるかどうかではなく値段だけが要る。
	var refused := offer.refusal != "" and not _bartering
	var paper := UiStyle.box(TAG_WORN if refused else TAG_PAPER, TAG_EDGE, 1, 0, 0)
	paper.content_margin_left = 2
	paper.content_margin_right = 3
	tag.add_theme_stylebox_override("panel", paper)
	if offer.money == Stall.NO_PRICE:
		tag.add_child(UiStyle.label("扱わない", Wave2Widgets.PAPER_INK, 9))
	else:
		var money := Money.new(TAG_RED if refused and offer.refusal == "insufficient_money" else Wave2Widgets.PAPER_INK, TAG_SIZE)
		money.add_theme_constant_override("separation", 2)
		money.put(offer.money)
		tag.add_child(money)
		if tag.get_combined_minimum_size().x > row.size.x * CELL - 2:
			money.bare()
	UiStyle.anchor_to(tag, PRESET_BOTTOM_RIGHT, Vector4(-1.0, -1.0, -1.0, -1.0))
	tag.grow_horizontal = GROW_DIRECTION_BEGIN
	tag.grow_vertical = GROW_DIRECTION_BEGIN
	return tag


func _mark_sold(hit: Control) -> void:
	var mark := UiStyle.label("売った品", UiStyle.SPRING, 9, true)
	mark.name = "Sold"
	mark.add_theme_constant_override("outline_size", 4)
	mark.add_theme_color_override("font_outline_color", MARK_SHADE)
	mark.position = Vector2(4, 1)
	hit.add_child(mark)


## 交換で受け取る品。枠だけで示す。色を見分けなくても、ホバーと選択の細い枠とは太さと地の明るさで違う。
func _mark_chosen(hit: Control) -> void:
	var edge := Panel.new()
	edge.name = "Chosen"
	edge.mouse_filter = MOUSE_FILTER_IGNORE
	edge.add_theme_stylebox_override("panel", UiStyle.box(Color(UiStyle.SPRING, 0.2), UiStyle.SPRING, CHOSEN_WIDTH, 0, 0))
	UiStyle.fill_parent(edge)
	hit.add_child(edge)


## 選んだ品の値段と、できることを出す。何も選んでいなければ空にし、売り買いの結果も言わない（オーナー決定、
## #120）。下の行に出すのは、できない理由と、交換であとどれだけ選ぶかだけ。
func _show_foot() -> void:
	var height := _counter.get_combined_minimum_size().y
	_fill_counter()
	_wrap(_what, _inner_width() - (_price.get_combined_minimum_size().x + GAP if _price.visible else 0.0)
			- (_width(_caption, _caption.text) + GAP if _caption.visible else 0.0))
	if _counter.get_combined_minimum_size().y != height:
		_show_cells()
		_layout()


func _fill_counter() -> void:
	var row := bag.row(_selling_id) if _selling_id != 0 else stall.row(_picked_id)
	_cancel.visible = _bartering
	_do.visible = row != null
	_price.visible = false
	_caption.visible = false
	_caption.text = ""
	if row == null or not stall.ok():
		_do.visible = false
		_what.text = ""
		_tell(_notice if stall.ok() else UNREADABLE, -1, "", UiStyle.ROSE)
		return
	var offer := stall.offer(row.id)
	_what.text = Items.title(row)
	_what.add_theme_color_override("font_color", Items.ink(row, UiStyle.PARCHMENT))
	if offer.money != Stall.NO_PRICE:
		_price.visible = true
		_price.put(offer.money)
		var one := "1つの" if row.count > 1 else ""
		_caption.visible = true
		_caption.text = one + ("買う値段" if _selling_id == 0 else "売る値段")
	if _bartering:
		_do.text = "交換する"
		_do.disabled = _terms.reason != ""
	elif _selling_id == 0:
		_do.text = "買う"
		_do.disabled = offer.refusal != ""
	else:
		_do.text = "品で受け取る" if offer.refusal == "goods_needed" else "売る"
		_do.disabled = not offer.refusal in ["", "goods_needed"]
	if _notice != "":
		_tell(_notice, -1, "", UiStyle.ROSE)
	elif _bartering:
		_tell_terms()
	elif offer.refusal == "insufficient_money":
		_tell(REFUSALS.insufficient_money + "　あと", offer.money - stall.money, "", UiStyle.ROSE)
	elif offer.refusal != "":
		_tell(_why(offer.refusal), -1, "", UiStyle.WHEAT if offer.refusal == "goods_needed" else UiStyle.ROSE)
	else:
		_tell("")


## 選んだ品の数と、あとどれだけ選ぶか、足りたあとはどちらがいくら払うか。
func _tell_terms() -> void:
	var chosen := "%d点を選択" % _goods.size()
	var rest: int = _terms.price_money - _terms.goods_money
	match _terms.reason:
		"goods_needed":
			_tell("あと", _terms.short_money, "分の品を棚から選ぶ", UiStyle.WHEAT, chosen)
		"insufficient_money":
			_tell("売値と所持金を合わせても足りない", -1, "", UiStyle.ROSE, chosen)
		"":
			if rest == 0:
				_tell("金のやり取りは無い", -1, "", UiStyle.PARCHMENT_DIM, chosen)
			elif rest > 0:
				_tell("店から", rest, "を受け取る", UiStyle.PARCHMENT_DIM, chosen)
			else:
				_tell("店に", -rest, "を払う", UiStyle.PARCHMENT_DIM, chosen)
		_:
			_tell(_why(_terms.reason), -1, "", UiStyle.ROSE, chosen)


## 一言。chosen は選んだ品の数、sum は text と tail の間に入る額。
func _tell(text: String, sum := -1, tail := "", ink := UiStyle.PARCHMENT_DIM, chosen := "") -> void:
	_sum.visible = sum >= 0
	_sum.put(maxi(sum, 0))
	_tail.text = tail
	_tail.visible = tail != ""
	for label: Label in [_count, _foot, _tail]:
		label.add_theme_color_override("font_color", ink)
	_arrange(chosen, text)


## 一言の置き方を選ぶただ一つの場所。ボタンの左に一行で入ればそこへ、入らなければ選んだ数のあとで
## 折って二行に、それも入らなければボタンの上に欄の幅いっぱいの行を取り、欄を高くする。どの文も切らず、
## 枠も広げない（オーナーの選んだ並びと、#120 の決め）。
func _arrange(chosen: String, text: String) -> void:
	var whole := text if chosen == "" else chosen + "　" + text
	var full := _inner_width()
	var beside := full
	for button: Button in [_cancel, _do]:
		if button.visible:
			beside -= button.get_combined_minimum_size().x + GAP
	var one_line := _line_width(whole) <= beside
	var two_lines := not one_line and chosen != "" and _line_width(text) <= beside
	var above := not one_line and not two_lines
	var home: Control = _counter.get_child(0) if above else _bottom
	if _said.get_parent() != home:
		_said.reparent(home, false)
		home.move_child(_said, 1 if above else 0)
	_count.visible = chosen != "" and not one_line and (two_lines or _line_width(whole) > full)
	_count.text = chosen
	_foot.text = text if _count.visible else whole
	_wrap(_foot, full if above and not _sum.visible else INF)


## 文と、額があればその額と続きを、一行に並べた幅。
func _line_width(text: String) -> float:
	var width := _width(_foot, text)
	for part: Control in [_sum, _tail]:
		if part.visible:
			width += SUM_GAP + part.get_combined_minimum_size().x
	return width


## 下の欄の中の幅。枠の幅は棚の列だけで決まる。
func _inner_width() -> float:
	return _grid.columns * CELL + UiStyle.SCROLL_GUTTER + _mat.get_theme_stylebox("panel").get_minimum_size().x \
			- _counter.get_theme_stylebox("panel").get_minimum_size().x


static func _width(label: Label, text: String) -> float:
	return ceilf(label.get_theme_font("font").get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			label.get_theme_font_size("font_size")).x)


## room に入らない文だけを折る。
static func _wrap(label: Label, room: float) -> void:
	var folds := _width(label, label.text) > room
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if folds else TextServer.AUTOWRAP_OFF
	label.custom_minimum_size.x = room if folds else 0.0
	# 折り返す Label の高さは今の幅で決まる（item_card.gd と同じ）。
	if folds:
		label.size = Vector2(room, 0)
	label.update_minimum_size()


static func _why(code: String) -> String:
	return REFUSALS.get(code, REFUSALS.unavailable)


func _process(delta: float) -> void:
	super(delta)
	if visible and folio != null and folio.holds() and not _bartering and covers(_pointer):
		window.self_modulate = RECEIVING


# --- 選ぶ -----------------------------------------------------------------


## 棚の品。交換の途中なら、受け取る品に加えるか外す。
func _pick(id: int) -> void:
	refresh()
	if not visible or not stall.ok() or stall.row(id) == null:
		return
	_notice = ""
	if _bartering:
		if _goods.has(id):
			_goods.erase(id)
		else:
			_goods.append(id)
		_reckon()
	else:
		_selling_id = 0
		_picked_id = id
	_rebuild()


## 手帳の鞄の品。別の品を選べば、途中の交換はやめる。
func _offer_sale(id: int) -> void:
	refresh()
	if not visible or not stall.ok() or stall.offer(id) == null or bag.row(id) == null or (_bartering and id == _selling_id):
		return
	_drop_choice()
	_notice = ""
	_selling_id = id
	_rebuild()


func _start_barter() -> void:
	_bartering = true
	_goods.clear()
	_notice = ""
	_reckon()
	_rebuild()


func _leave_barter() -> void:
	_stop_barter()
	_notice = ""
	_rebuild()


# --- 売り買い -------------------------------------------------------------


func _press_do() -> void:
	if not resting:
		_act_on_choice()


## 選んだ品について、ボタンが今言っていることをする。
func _act_on_choice() -> void:
	refresh()
	if not visible:
		return
	if _bartering:
		_exchange()
	elif _picked_id != 0:
		_buy(_picked_id)
	elif _selling_id != 0:
		if stall.offer(_selling_id).refusal == "goods_needed":
			_start_barter()
		else:
			_sell(_selling_id)


## cell は引いてきた品を放したマス。そこに入らなければ買わない（亡骸の窓と同じ）。
func _buy(id: int, cell := BagContract.ANY_CELL) -> void:
	refresh()
	if not visible or not stall.ok() or stall.row(id) == null:
		return
	# 引いた品や二度押した品が断られたら、下の欄はその品の値段と理由になる。
	_selling_id = 0
	_picked_id = id
	_settle_trade(port.trade_action(source_id, id, BUY, cell))


func _sell(id: int) -> void:
	refresh()
	if not visible or not stall.ok() or bag.row(id) == null:
		return
	var row := bag.row(id)
	if _settle_trade(port.trade_action(source_id, id, SELL)):
		_follow(row)


func _exchange() -> void:
	var row := bag.row(_selling_id)
	if _settle_trade(port.exchange_action(source_id, _selling_id, PackedInt64Array(_goods))):
		_stop_barter()
		_follow(row)


## 取引のあとの一覧を取り直し、断られたときだけ理由を伝える。店の棚に増えた品が、今売った品。
func _settle_trade(result: String) -> bool:
	keyed.emit()
	var before: Array = stall.rows.map(func(row: BagRows.Row) -> int: return row.id)
	visit.refresh()
	if not visit.active():
		_leave(ENDED.get(visit.ended, ENDED.unavailable))
		return false
	_read()
	if result == "":
		for row: BagRows.Row in stall.rows:
			if not before.has(row.id):
				_sold[row.id] = true
	# 選んだ品の行がもう同じ理由を額と一緒に出しているなら、重ねて言わない。
	_notice = ""
	if result != "" and result != _standing():
		_say(_why(result))
	_rebuild()
	return result == ""


## 選んだ品について、下の行が今出している理由。
func _standing() -> String:
	if _bartering:
		return _terms.reason
	var offer := stall.offer(_selling_id if _selling_id != 0 else _picked_id)
	return "" if offer == null else offer.refusal


## 重ねた品の一つを売ったら、同じマスに残る残りを続けて売れるよう選んだままにする。ほかの品や束には移らない。
func _follow(was: BagRows.Row) -> void:
	_selling_id = 0
	for row: BagRows.Row in bag.rows:
		if was.count > 1 and not row.equipped and row.cell == was.cell:
			_selling_id = row.id
			break
	_rebuild()


# --- 入力 -----------------------------------------------------------------


## 交換の途中は、押すたびに受け取るかどうかだけが変わる。二度押しでも引いても買わない。
func _on_item_input(event: InputEvent, id: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
			and not resting and (_bartering or event.double_click):
		get_viewport().set_input_as_handled()
		if _bartering:
			_pick(id)
		else:
			_buy(id)
		return
	super(event, id)


func _open_menu(id: int) -> void:
	var row := stall.row(id)
	_let_go()
	if row == null:
		return
	_unpin()
	_menu_id = id
	var entries: Array = []
	if stall.ok() and not _bartering:
		var refusal := stall.offer(id).refusal
		entries.append({"label": "買う" if refusal == "" else "買う（%s）" % _why(refusal), "color": UiStyle.GOLD_LIGHT,
				"disabled": refusal != "", "callback": _buy.bind(id)})
	entries.append({"label": "情報を見る", "color": UiStyle.SKY_LIGHT, "callback": _pin.bind(id, _pointer)})
	var subtitle := EncumbranceView.grams(row.weight_g)
	if Items.SLOTS.has(row.slot):
		subtitle = Items.SLOTS[row.slot] + " · " + subtitle
	menu.open(_pointer, Items.title(row), subtitle, entries,
			_previews.texture(row.look, row.material, row.slot, row.broken), Items.ink(row, UiStyle.WHEAT))


## 手帳は、このあとで押した品を選び、放した品を片づける。どちらも手帳が済ませてから読む。
func _input(event: InputEvent) -> void:
	if visible and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and folio != null:
		var inside := not covers(event.position) and folio.book.get_global_rect().has_point(event.position)
		if event.pressed and not resting and inside:
			_read_folio.call_deferred()
		elif not event.pressed and folio.holds() and covers(event.position) and not _bartering:
			_drop_from_bag.call_deferred(folio._drag_id)
	super(event)


func _read_folio() -> void:
	if folio == null:
		return
	var row := folio._pointed()
	if row != null:
		_offer_sale(row.id)


## 棚の上で放すのは、選んでボタンを押すのと同じ。店の金で足りない品なら、受け取る品を選ぶところへ進む
## （オーナー決定、#120）。放した直後はまだ resting なので、ボタンの受け口は通らない。
func _drop_from_bag(id: int) -> void:
	_offer_sale(id)
	if visible and _selling_id == id and not _do.disabled:
		_act_on_choice()


## 動かさずに放せば選ぶ。引いてきたなら、手帳の鞄のマスの上でだけ買う。
func _release() -> void:
	var pressed := _press_id
	var dragged := _drag_id
	var cell := BagContract.ANY_CELL
	if folio != null and dragged != 0:
		folio.carry(loot.row(dragged), _grab, _pointer)
		cell = folio.carried_cell()
	_let_go()
	if pressed != 0:
		_pick(pressed)
	elif cell.x >= 0 and cell.y >= 0:
		_buy(dragged, cell)


## R は亡骸の窓だけのキー。Esc は、選びかけの交換から順に閉じる。
func _key(event: InputEventKey) -> bool:
	if event.physical_keycode == KEY_R:
		return false
	if event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE and _bartering \
			and _pinned_id == 0 and not event.alt_pressed and not event.is_command_or_control_pressed():
		_leave_barter()
		return true
	return super(event)


## R も「全部取る」も無い。
func take_all() -> void:
	pass
