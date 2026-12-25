extends Control
## Which journey to go on with: a shelf with a niche for each slot, always the same one, where a
## picture stands of what the journey looked like when it was recorded. A record this build cannot
## open keeps its place behind a nailed board and says why there. There is always an empty slot, so
## a new journey never needs another's.
##
## Keys: the arrows choose, Enter goes on, Delete clears the slot, Esc goes back. It has every
## key while it is open.

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const Question := preload("res://explore/ui/question.gd")
const MapWindow := preload("res://explore/maps/map_window.gd")

const JourneySlots := preload("res://explore/journey_slots.gd")
const Slot := JourneySlots.Slot
const ART := "res://title/shelf/%s.png"
## A niche of the shelf, and where in it the frame, its picture, the book and the label stand.
const NICHE := Vector2(272, 270)
const FRAME_AT := Vector2(20, 11)
const PICTURE := Rect2(32, 25, 208, 126)
const BAR_AT := Vector2(16, 84)
const BOOK_AT := Vector2(96, 33)
const PLATE_AT := Vector2(16, 194)
const NUMBER := Rect2(16, 194, 32, 69)
const TEXT := Rect2(56, 196, 194, 66)
const MOST_COLUMNS := 4
const MOST_ROWS := 2
## What stands above and below the rows: the lantern, the crown, the foot and the buttons.
const AROUND := 278.0
const BACKDROP := 0.5
const INK := Color("3a2618")
const INK_SOFT := Color("6b4d33")
const INK_REASON := Color("ffb39c")
const WORDS := {
	"heading": "つづきから",
	# Every world but a drawn one is told by its picture alone.
	"usual": "",
	"on_map": "描いた地図",
	"unknown": "旅の記録",
	"above": "地上",
	"below": "地下",
	"written": "%s に記録",
	"empty": "空き",
	"another": "別の版なので開けません",
	"damaged": "壊れていて開けません",
	"unread": "いまは読み込めません",
	"changed": "いま別の画面で記録されたので、ゴミ箱へ移していません",
	"other": "別の画面で書き換えられたので、開いていません。いまの記録を出しています",
	"gone": "スロット %d の記録は、もうありません",
	"kept": "ゴミ箱へ移せませんでした。記録はそのままです",
	"stays": "開けない記録も、消えずに残っています。「ニューゲーム」で、また遊べます",
	"plain": "次に記録すると、絵と場所が付きます",
	"go": "つづける",
	"back": "もどる",
	"clear": "記録をゴミ箱へ…",
	"asking": "この旅の記録を、ゴミ箱へ移しますか",
	"slot": "スロット",
	"journey": "旅",
	"rest": "つづき",
	"no_more": "この旅のつづきは、遊べなくなります。",
	"others": "ほかの旅",
	"others_stay": "ほかのスロットの記録と、描いた地図は、そのままです。",
	"yes": "記録をゴミ箱へ移す",
	"no": "やめる",
}


signal chosen(slot: Slot)
signal cleared(slot: Slot)
signal closed

var slots: Array[Slot] = []
var at := -1
var question := Question.new()
var _columns := MOST_COLUMNS
var _shown := Vector2i.ZERO
var _shelf: VBoxContainer
var _grid: GridContainer
var _scroll: ScrollContainer
var _niches: Array[Control] = []
var _told: Label
var _said := ""
var _go: Button
var _clear: Button


func _init() -> void:
	name = "SlotsWindow"
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP
	hide()
	var backdrop := ColorRect.new()
	backdrop.color = Color(UiStyle.INK, BACKDROP)
	backdrop.mouse_filter = MOUSE_FILTER_IGNORE
	UiStyle.fill_parent(backdrop)
	add_child(backdrop)
	var center := CenterContainer.new()
	center.mouse_filter = MOUSE_FILTER_IGNORE
	UiStyle.fill_parent(center)
	add_child(center)
	var column := UiStyle.vbox(center, 4)
	_shelf = UiStyle.vbox(column, 0)
	_told = UiStyle.label("", UiStyle.PARCHMENT, 15, true)
	_told.add_theme_constant_override("outline_size", 5)
	_told.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_told.custom_minimum_size.y = 20
	column.add_child(_told)
	var foot := UiStyle.hbox(column, 10)
	foot.alignment = BoxContainer.ALIGNMENT_END
	for made: Array in [[WORDS.back, &"ui_cancel", "slab_walnut", close, 130.0], [WORDS.clear, &"map_copy_remove", "slab_walnut", _ask_clear, 196.0],
			[WORDS.go, &"ui_accept", "cta_brass", _choose, 198.0]]:
		var button := Widgets.keycap_slab_button(made[0], made[1], made[2], made[3], 46.0)
		button.custom_minimum_size.x = made[4]
		foot.add_child(button)
		_go = button
	_clear = foot.get_child(1)
	question.answered.connect(_answered)
	resized.connect(_fold)
	add_child(question)


static func _art(called: String) -> Texture2D:
	return UiStyle.load_png(ART % called)


## A picture of the shelf at its own size.
static func _part(called: String, at_ := Vector2.ZERO) -> TextureRect:
	var part := TextureRect.new()
	part.name = called
	part.texture = _art(called)
	part.texture_filter = TEXTURE_FILTER_NEAREST
	part.position = at_
	part.mouse_filter = MOUSE_FILTER_IGNORE
	return part


## A crown or a foot as wide as the niches, with an end piece over each outer post.
func _rail(called: String) -> Control:
	var rail := Control.new()
	rail.mouse_filter = MOUSE_FILTER_IGNORE
	for i in _columns:
		rail.add_child(_part(called, Vector2(i * NICHE.x, 0)))
	for x: float in [-6.0, _columns * NICHE.x - 18.0]:
		rail.add_child(_part(called + "_end", Vector2(x, 0)))
	rail.custom_minimum_size = Vector2(_columns * NICHE.x, _art(called).get_height())
	return rail


## How many niches the window has the room for, beside and above each other.
func _room() -> Vector2i:
	return Vector2i(clampi(int((size.x - 12.0) / NICHE.x), 1, MOST_COLUMNS), clampi(int((size.y - AROUND) / NICHE.y), 1, MOST_ROWS))


func _fold() -> void:
	if visible and _shown != _room():
		var taken: Array[Slot] = []
		taken.assign(slots.filter(func(slot: Slot) -> bool: return slot.written > 0))
		open(taken, at + 1, _told.text)


func _build_shelf() -> void:
	_shown = _room()
	_columns = _shown.x
	UiStyle.clear_children(_shelf)
	var crown := _rail("crown")
	crown.add_child(_part("lantern", Vector2(30, -52)))
	crown.add_child(_part("ivy", Vector2(_columns * NICHE.x - 196, 6)))
	crown.add_child(_part("ivy_b", Vector2(_columns * NICHE.x - 116, 8)))
	var heading := UiStyle.label(WORDS.heading, UiStyle.GOLD_LIGHT, 24)
	UiStyle.apply_display(heading)
	heading.add_theme_constant_override("outline_size", 8)
	heading.add_theme_color_override("font_outline_color", Color("2a170d"))
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.position = Vector2(0, 14)
	heading.size = Vector2(_columns * NICHE.x, 30)
	crown.add_child(heading)
	crown.z_index = 1
	crown.custom_minimum_size.y -= 12.0
	_shelf.add_child(crown)
	_scroll = UiStyle.v_scroll(_columns * NICHE.x, _shown.y * NICHE.y)
	_grid = GridContainer.new()
	_grid.columns = _columns
	_grid.add_theme_constant_override("h_separation", 0)
	_grid.add_theme_constant_override("v_separation", 0)
	_scroll.add_child(_grid)
	_shelf.add_child(_scroll)
	_shelf.add_child(_rail("foot"))


## The taken slots; the empty ones between and after them are added here. Enter goes to the one
## with the number `on`, or to the newest that can be opened. `said` tells what happened before.
func open(taken: Array[Slot], on := 0, said := "") -> void:
	_said = said
	_build_shelf()
	slots.clear()
	var last := 0
	for slot in taken:
		last = maxi(last, slot.number)
	# One more row as soon as no slot is free.
	var needed := last + 1 if taken.size() == last else last
	for i in maxi(ceili(float(JourneySlots.LEAST) / _columns), ceili(float(needed) / _columns)) * _columns:
		var empty := Slot.new()
		empty.number = i + 1
		slots.append(empty)
	for slot in taken:
		slots[slot.number - 1] = slot
	_niches.clear()
	for i in slots.size():
		var niche := Control.new()
		niche.name = "Slot%d" % slots[i].number
		niche.custom_minimum_size = NICHE
		niche.mouse_filter = MOUSE_FILTER_PASS
		niche.gui_input.connect(_on_niche_input.bind(i))
		_grid.add_child(niche)
		_niches.append(niche)
	at = -1
	show()
	choose(on - 1 if on > 0 and on <= slots.size() and slots[on - 1].written > 0 else _first())


## The newest that can be opened, or the newest at all. To open one is to read it whole, so no
## more are tried than it takes; the others are while the shelf is looked at.
func _first() -> int:
	var order := range(slots.size()).filter(func(i: int) -> bool: return slots[i].written > 0)
	order.sort_custom(func(a: int, b: int) -> bool: return slots[a].written > slots[b].written)
	for i: int in order:
		_judge(i)
		if slots[i].refused == "":
			return i
	return -1 if order.is_empty() else order[0]


func _judge(i: int) -> void:
	if not slots[i].judged:
		JourneySlots.judge(slots[i])


func _process(_delta: float) -> void:
	if not visible:
		return
	for i in slots.size():
		if slots[i].written > 0 and not slots[i].judged:
			_judge(i)
			_paint(i)
			return


func close() -> void:
	if visible:
		hide()
		closed.emit()


func choose(which: int) -> void:
	at = which
	if at >= 0:
		_judge(at)
	for i in _niches.size():
		_paint(i)
	var slot: Slot = slots[at] if at >= 0 else null
	_go.disabled = slot == null or slot.refused != ""
	_clear.disabled = slot == null
	_told.text = _said if _said != "" else "" if slot == null else WORDS.stays if slot.refused != "" else WORDS.plain if slot.picture == null else ""
	_said = ""
	if at >= 0:
		_scroll.ensure_control_visible.call_deferred(_niches[at])


func _paint(i: int) -> void:
	var slot := slots[i]
	var niche := _niches[i]
	var on := i == at
	var opens := slot.refused == ""
	UiStyle.clear_children(niche)
	niche.add_child(_part("niche_lit" if on else "niche"))
	if slot.written == 0:
		var free := _words("%d　%s" % [slot.number, WORDS.empty], Color("a98862"), 16, UiStyle.Fonts.EMPHASIS)
		free.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		free.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		UiStyle.place(free, Rect2(PLATE_AT, Vector2(240, 72)))
		niche.add_child(free)
		return
	if slot.picture == null:
		niche.add_child(_part("book_broken" if slot.refused == "damaged" else "book", BOOK_AT))
	else:
		var picture := UiStyle.fixed_icon(slot.picture, PICTURE.size)
		picture.texture_filter = TEXTURE_FILTER_NEAREST
		UiStyle.place(picture, PICTURE)
		picture.modulate = Color(0.55, 0.52, 0.52) if not opens else Color.WHITE if on else Color(0.86, 0.84, 0.84)
		niche.add_child(picture)
		niche.add_child(_part("frame_lit" if on else "frame", FRAME_AT))
	if not opens and slot.refused != "damaged":
		niche.add_child(_part("bar", BAR_AT))
	niche.add_child(_part("plate_shut" if not opens else "plate_lit" if on else "plate", PLATE_AT))
	var number := _words(str(slot.number), INK if opens else UiStyle.PARCHMENT_DIM, 24, UiStyle.Fonts.DISPLAY)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	number.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	UiStyle.place(number, NUMBER)
	niche.add_child(number)
	var lines := UiStyle.vbox(niche, 4 if opens else 0)
	lines.mouse_filter = MOUSE_FILTER_IGNORE
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	UiStyle.place(lines, TEXT)
	if called(slot) != "":
		lines.add_child(_words(called(slot), INK if opens else UiStyle.PARCHMENT, 18, UiStyle.Fonts.EMPHASIS))
	var told := MapWindow.when(slot.written)
	if slot.place != "":
		told = "%s　%s" % [WORDS[slot.place], told]
	lines.add_child(_words(told, INK_SOFT if opens else UiStyle.PARCHMENT_DIM, 16, UiStyle.Fonts.SECTION))
	if not opens:
		lines.add_child(_words(WORDS[slot.refused], INK_REASON, 16, UiStyle.Fonts.SECTION))


static func _words(text: String, colour: Color, size_: int, face: String) -> Label:
	var words := UiStyle.clipped_label(text, colour, size_)
	words.add_theme_font_override("font", UiStyle.Fonts.face(face))
	words.add_theme_constant_override("outline_size", 0)
	return words


static func called(slot: Slot) -> String:
	return slot.title if slot.title != "" else WORDS[slot.kind] if slot.kind != "" else WORDS.unknown


func _on_niche_input(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and slots[i].written > 0:
		get_viewport().set_input_as_handled()
		if i != at:
			choose(i)
		elif event.double_click:
			_choose()


func _choose() -> void:
	if at >= 0 and slots[at].refused == "":
		chosen.emit(slots[at])


## The chosen one did not open after all.
func refuse(slot: Slot, why: String) -> void:
	slot.refused = why
	choose(at)


func _ask_clear() -> void:
	if at < 0:
		return
	var slot := slots[at]
	var journey: String = WORDS.written % MapWindow.when(slot.written)
	if called(slot) != "":
		journey = "%s（%s）" % [called(slot), journey]
	question.ask(WORDS.asking, [[WORDS.slot, str(slot.number)], [WORDS.journey, journey],
			[WORDS.rest, WORDS.no_more], [WORDS.others, WORDS.others_stay]], [["yes", WORDS.yes], ["no", WORDS.no]], 1, slot)


func _answered(what: String, slot: Slot) -> void:
	if what == "yes":
		cleared.emit(slot)


## The nearest taken slot that way, in the same column if there is one.
func _step(by: Vector2i) -> void:
	var best := at
	var least := INF
	for i in slots.size():
		@warning_ignore("integer_division")
		var away := Vector2i(i % _columns - at % _columns, i / _columns - at / _columns)
		var along := away.x * by.x + away.y * by.y
		var aside := absi(away.x * by.y) + absi(away.y * by.x)
		if slots[i].written == 0 or along <= 0 or (by.x != 0 and aside > 0):
			continue
		if along * _columns + aside < least:
			least = along * _columns + aside
			best = i
	if best != at:
		choose(best)


func key(event: InputEventKey) -> void:
	if question.visible:
		question.key(event)
		return
	for turn: Array in [["ui_up", Vector2i.UP], ["ui_down", Vector2i.DOWN], ["ui_left", Vector2i.LEFT], ["ui_right", Vector2i.RIGHT]]:
		if event.is_action(turn[0]) and at >= 0:
			_step(turn[1])
			return
	if event.echo:
		return
	if event.is_action("ui_accept"):
		_choose()
	elif event.is_action("map_copy_remove"):
		_ask_clear()
	elif event.is_action("ui_cancel"):
		close()
