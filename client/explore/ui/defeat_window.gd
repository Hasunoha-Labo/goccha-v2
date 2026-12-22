extends Control
## What a fall cost, and what to do now: wake in the town, go back to the last record, or first
## look at where it happened. v1's defeat_window.gd (97d5acbc) with what this game has of it:
## there is no title screen to go back to, and the journey's hours are those
## since it began, not since the last rescue. The world says all of it (WorldPort.query_rescue),
## and nothing is chosen here.
##
## It opens once the body has come to lie. From then on the world stands still, so the player can
## take any time to read. The result covers the world and stops the pointer at it, but the bag
## still opens over it, to see what is being left. What stays behind is one row of the bag's own
## pictures, the finest first as the world orders it, and the number of the pieces that have no
## room there. While the player looks at the world only a bar
## stays, and the camera moves as ever; the world itself refuses every order to the fallen.

signal wake
signal load_record

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const BagRows := preload("res://explore/inventory/bag_rows.gd")
const Card := preload("res://explore/inventory/item_card.gd")
const Hotbar := preload("res://explore/inventory/hotbar.gd")
const Items := preload("res://explore/inventory/item_text.gd")
const Money := preload("res://explore/shop/money.gd")

## Every word of a fall and a rescue, here and in the notice on waking.
const WORDS := {
	"title": "力尽きた……",
	"cause": "倒れた原因",
	"place": "倒れた場所",
	"journeyed": "冒険の時間",
	"sack": "荷物袋",
	"wake": "街で目を覚ます",
	"inspect": "周りを見る",
	"load": "記録を読み込む",
	"back": "戻る",
	"no_record": "旅の記録がない",
	"no_refuge": "この土地には、目を覚ませる礼拝堂がない",
	"no_definition": "救助の定義を読み込めない",
	"hunger": "飢え",
	"blow": "%sの攻撃",
	"someone": "敵",
	"unknown": "不明",
	"hours": "%d時間 %02d分",
	"moment": "1分未満",
	"left": "現地に%d点",
	"nothing_left": "なし",
	"thanks": "お礼",
	"thanks_to": "礼拝堂へ",
	"count": "×%d",
	"rest": "ほか%d",
	"near_town": "街のそば",
	"from_town": "街の%s",
	"underground": "の迷宮",
	"woke": "%s後、街の%sのそばで目を覚ました。",
	"woke_somewhere": "%s後、街で目を覚ました。",
	"woke_poorer": "所持金から%sを礼拝堂に納めた。",
	"woke_without": "鞄の荷物は%sに残っている。",
	"slept_hours": "%d時間",
	"slept_minutes": "%d分",
}
## What a building of the town is called, by the bridge's building_role.
const BUILDINGS := {
	"general_store": "雑貨屋",
	"tavern_inn": "宿屋",
	"town_hall": "役場",
	"chapel": "礼拝堂",
	"workshop": "工房",
	"house": "民家",
}
## By the angle of the way there, clockwise from east, as +y is south.
const DIRECTIONS := ["東", "南東", "南", "南西", "西", "北西", "北", "北東"]

## v1 defeat_window.gd.
const WIDTH := 450.0
const BACKDROP := 0.68
const CAPTION := 86.0
const BUTTON := 38.0
const FADE_SECONDS := 0.45
const BAR_TOP := 12
## Room kept to the edges of the view [px].
const EDGE := 16.0
## Between two pictures [px]: eight of the hotbar's size fill the window.
const GAP := 2
## Closer to the town than this, a direction says nothing [m].
const NEAR_METRES := 12.0

var has_record := Callable()
## Whether another window lies over this one. A key is for the window in front, so none works here then,
## also one that window has no use for. F9 is the journey's (JourneySave), and the window in front shows
## what it asks.
var covered := Callable()
## Look, material, slot and whether it is broken → Texture2D, as the bag draws it.
var picture := Callable()
var card := Card.new()
var _result := Control.new()
var _bar := PanelContainer.new()
var _panel: PanelContainer
var _cause: Label
var _place: Label
var _journeyed: Label
var _left: Label
var _goods: HBoxContainer
var _thanks: Label
var _paid := Money.new(UiStyle.GOLD, 13)
var _pointer := Vector2.ZERO
var _wake: Button
var _inspect: Button
var _load: Button
var _back: Button
var _refused: Label
var _fade: Tween


func _init() -> void:
	name = "DefeatWindow"
	theme = UiStyle.build_theme()
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	hide()
	_result.name = "Result"
	add_child(_result)
	_panel = Widgets.modal_stele(_result, WIDTH, BACKDROP)
	var rows := UiStyle.vbox(_panel, 9)
	rows.add_child(Widgets.banner(WORDS.title))
	_cause = _row(rows, WORDS.cause, UiStyle.FLESH)
	_place = _row(rows, WORDS.place)
	_journeyed = _row(rows, WORDS.journeyed)
	_left = _row(rows, WORDS.sack)
	_goods = UiStyle.hbox(rows, GAP)
	_thanks = _row(rows, WORDS.thanks)
	_thanks.text = WORDS.thanks_to
	_thanks.autowrap_mode = TextServer.AUTOWRAP_OFF
	_thanks.size_flags_horizontal = SIZE_FILL
	_thanks.get_parent().add_child(_paid)
	_refused = UiStyle.label("", UiStyle.FLESH)
	_refused.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_refused.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rows.add_child(_refused)
	var first := UiStyle.hbox(rows, 8)
	_wake = _button(first, "Wake", WORDS.wake, "Enter", "cta_brass", wake.emit)
	_inspect = _button(first, "Inspect", WORDS.inspect, "", "slab_stone", inspect)
	_load = _button(UiStyle.hbox(rows, 8), "Load", WORDS.load, "F9", "slab_stone", load_record.emit)

	_bar.name = "Bar"
	_bar.add_theme_stylebox_override("panel", Widgets.frame_box("popup_frame"))
	add_child(_bar)
	var row := UiStyle.hbox(_bar, 8)
	_button(row, "Wake", WORDS.wake, "Enter", "cta_brass", wake.emit)
	_back = _button(row, "Back", WORDS.back, "Esc", "slab_stone", _show_result)
	add_child(card)


static func _row(parent: Control, caption: String, colour := UiStyle.PARCHMENT) -> Label:
	var row := UiStyle.hbox(parent, 12)
	var head := UiStyle.label(caption, UiStyle.HARVEST, 13, true)
	head.custom_minimum_size.x = CAPTION
	row.add_child(head)
	var value := UiStyle.label("", colour, 14)
	value.size_flags_horizontal = SIZE_EXPAND_FILL
	value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value)
	return value


static func _button(parent: Control, called: String, text: String, key: String, slab: String, pressed: Callable) -> Button:
	var button := Widgets.keycap_slab_button(text, key, slab, pressed, BUTTON)
	button.name = called
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	parent.add_child(button)
	return button


## Once a frame, with whether the traveller is down.
func refresh(port: RefCounted, fallen: bool) -> void:
	if not fallen:
		card.hide_card()
		hide()
		return
	if visible:
		card.layout(size, _pointer)
		return
	var told: Dictionary = port.query_rescue()
	if told.at_rest:
		_show(port, told)


func inspecting() -> bool:
	return visible and _bar.visible


## How much the rest of the screen is out of use, 0 to 1.
func shade() -> float:
	return 0.0 if not visible else 1.0 if _bar.visible else _result.modulate.a


## The lower edge of the result [px], NAN while it does not show.
func foot() -> float:
	return _panel.get_global_rect().end.y if _result.is_visible_in_tree() else NAN


## The result makes way for the world until the player comes back to it.
func inspect() -> void:
	card.hide_card()
	_result.hide()
	_bar.show()
	_bar.reset_size()
	_bar.set_anchors_and_offsets_preset(PRESET_CENTER_TOP, PRESET_MODE_KEEP_SIZE, BAR_TOP)


func _show_result() -> void:
	if _fade != null:
		_fade.kill()
	_result.modulate.a = 1.0
	_bar.hide()
	_result.show()


func _show(port: RefCounted, told: Dictionary) -> void:
	var refused: bool = told.reason != ""
	_refused.text = WORDS.get(told.reason, "")
	_refused.visible = refused
	for value: Label in [_cause, _place, _journeyed, _left]:
		value.get_parent().visible = not refused
	_thanks.get_parent().visible = not refused and told.paid_money > 0
	for button: Button in [_wake, _bar.find_child("Wake", true, false)]:
		button.disabled = refused
	_load.disabled = not has_record.call()
	_load.tooltip_text = WORDS.no_record if _load.disabled else ""
	var bag := BagRows.read(port.objects.bag)
	var pieces := [] if refused else rows_left(bag, told)
	if not refused:
		_cause.text = cause_text(told)
		_place.text = place_text(told)
		_journeyed.text = hours_text(told.journeyed)
		_paid.put(told.paid_money)
		_left.text = WORDS.left % count(pieces) if pieces else WORDS.nothing_left
	_panel.custom_minimum_size.x = minf(WIDTH, get_viewport_rect().size.x - 2.0 * EDGE)
	_lay_out(pieces, bag)
	show()
	_show_result()
	_result.modulate.a = 0.0
	_fade = create_tween()
	_fade.tween_property(_result, "modulate:a", 1.0, FADE_SECONDS)


## One row of pictures. Where they are too many, the last place tells how many pieces more there are.
func _lay_out(pieces: Array, bag: BagRows.Bag) -> void:
	card.hide_card()
	UiStyle.clear_children(_goods)
	_goods.visible = not pieces.is_empty()
	var room := _panel.custom_minimum_size.x - _panel.get_theme_stylebox("panel").get_minimum_size().x
	var places := floori((room + GAP) / (Hotbar.SLOT_SIZE + GAP))
	var shown := pieces if pieces.size() <= places else pieces.slice(0, places - 1)
	for row: BagRows.Row in shown:
		_goods.add_child(_slot(row, bag))
	var rest := count(pieces) - count(shown)
	if rest > 0:
		var more := UiStyle.label(WORDS.rest % rest, UiStyle.PARCHMENT, 13, true)
		more.name = "Rest"
		more.custom_minimum_size.x = Hotbar.SLOT_SIZE
		more.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		more.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		more.size_flags_vertical = SIZE_FILL
		_goods.add_child(more)


## A place of the hotbar without its number. Pointing at it tells what the bag tells of the piece.
func _slot(row: BagRows.Row, bag: BagRows.Bag) -> Control:
	var slot := PanelContainer.new()
	slot.name = "Left%d" % row.id
	slot.custom_minimum_size = Vector2.ONE * Hotbar.SLOT_SIZE
	var box := UiStyle.box(Hotbar.SOCKET_BG, Hotbar.SOCKET_BORDER, 1, 0)
	box.set_content_margin_all(Hotbar.SLOT_PAD)
	slot.add_theme_stylebox_override("panel", box)
	var look: Texture2D = picture.call(row.look, row.material, row.slot, row.broken) if picture.is_valid() else null
	if look != null:
		slot.add_child(UiStyle.fixed_icon(look))
	else:
		var called := UiStyle.clipped_label(row.name, Items.ink(row, UiStyle.PARCHMENT), 9, true, HORIZONTAL_ALIGNMENT_CENTER)
		called.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		slot.add_child(called)
	if row.count > 1:
		var many := UiStyle.label(WORDS.count % row.count, Hotbar.COUNT_COLOR, 11, true)
		many.name = "Count"
		many.size_flags_horizontal = SIZE_SHRINK_END
		many.size_flags_vertical = SIZE_SHRINK_END
		many.add_theme_color_override("font_outline_color", UiStyle.INK)
		many.add_theme_constant_override("outline_size", 5)
		slot.add_child(many)
	slot.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseMotion:
			_pointer = slot.get_global_transform() * event.position
			card.watch(row.id, func() -> Array: return Card.item_rows(row, bag, "")))
	slot.mouse_exited.connect(card.hide_card)
	return slot


## The bag rows that stay behind, in the order the world tells of them. Until the traveller wakes
## the bag still shows them.
static func rows_left(bag: BagRows.Bag, told: Dictionary) -> Array:
	return Array(told.left).map(bag.row).filter(func(row: BagRows.Row) -> bool: return row != null)


static func count(pieces: Array) -> int:
	return pieces.reduce(func(sum: int, row: BagRows.Row) -> int: return sum + row.count, 0)


static func cause_text(told: Dictionary) -> String:
	match told.cause:
		"hunger":
			return WORDS.hunger
		"blow":
			return WORDS.blow % (told.by if told.by != "" else WORDS.someone)
	return WORDS.unknown


static func hours_text(minutes: int) -> String:
	@warning_ignore("integer_division")
	return WORDS.hours % [minutes / 60, minutes % 60] if minutes > 0 else WORDS.moment


## Where it was from the town, so that the way back is known.
static func place_text(told: Dictionary) -> String:
	var way := Vector2(told.place - told.refuge) / GocchaExplore.UNITS_PER_TILE \
			* GocchaExplore.MILLIMETRES_PER_TILE / 1000.0
	var side: String = WORDS.near_town
	if way.length() >= NEAR_METRES:
		side = WORDS.from_town % DIRECTIONS[posmod(roundi(way.angle() / (TAU / 8.0)), 8)]
	return side + (WORDS.underground if told.underground else "")


## What the traveller is told on waking. A building without a name is left out of it, and so is
## a rescue that cost no money.
static func waking_text(told: Dictionary) -> String:
	@warning_ignore("integer_division")
	var slept: String = WORDS.slept_hours % (told.minutes / 60) if told.minutes % 60 == 0 else WORDS.slept_minutes % told.minutes
	var called: String = BUILDINGS.get(told.refuge_building, "")
	var woke: String = WORDS.woke % [slept, called] if called != "" else WORDS.woke_somewhere % slept
	var paid: String = WORDS.woke_poorer % Money.digits(told.paid_money) if told.paid_money > 0 else ""
	return woke + paid + (WORDS.woke_without % place_text(told) if told.left else "")


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not visible or not key.pressed or key.echo or covered.is_valid() and covered.call():
		return
	if key.physical_keycode in [KEY_ENTER, KEY_KP_ENTER] and not _wake.disabled:
		get_viewport().set_input_as_handled()
		wake.emit()
	elif key.physical_keycode == KEY_ESCAPE and _bar.visible:
		get_viewport().set_input_as_handled()
		_show_result()
