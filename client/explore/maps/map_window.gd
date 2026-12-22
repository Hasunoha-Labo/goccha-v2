extends Control
## Choosing a map to set out on: the maps on the left page, the chosen one on the right. Whether
## it can be played, and why not, is the world's answer.
##
## Keys: up and down choose, Enter goes on, Delete takes the game's copy away, Esc goes back. It has every key while it is open.

const Library := preload("map_library.gd")
const Picture := preload("map_picture.gd")
const EditedMap := preload("res://explore/edited_map.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
const Chrome := preload("res://explore/inventory/folio_chrome.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const Question := preload("res://explore/ui/question.gd")

const LIST := 348.0
const PAGE := 412.0
const GAP := 18.0
const HEIGHT := 492.0
const ROW := 48.0
const PICTURE := Vector2(PAGE, 264)
const BACKDROP := 0.6
const WORDS := {
	"heading": "描いた地図",
	"untitled": "題名のない地図",
	"damaged": "読めない地図",
	"by": "%s 作",
	"nobody": "作者の名前なし",
	"checking": "地図を調べています……",
	"changed": "変えたところ　地面と物 %d マス、高さ %d 点",
	"unchanged": "変えたところはありません",
	"refused": "この地図では旅に出られません",
	"mark_refused": "遊べない",
	"mark_cut_off": "行けない所あり",
	"start_mark": "上が北。黄色い枠は、旅の始まる場所",
	"north": "上が北",
	"fault_mark": "上が北。赤い枠は、理由に出ているマス",
	"unseen": "この地図は、絵にできません",
	"drop": "地図のファイルを、この窓に落としても加えられます",
	"none": "地図は、まだありません",
	"steps": [["1", "World Studio で地図を描いて、保存する"], ["2", "ダウンロードに入った地図が、ここに並ぶ"],
			["3", "地図を選んで、その土地で新しい旅に出る"]],
	"none_drop": "スマホで描いた地図は、AirDrop でこの Mac へ送ると並びます。\nファイルをこの窓に落としても加えられます。",
	"shut": "ダウンロードの中を見られません",
	"shut_short": "ダウンロードの中を見られないので、控えだけが並んでいます",
	"shut_help": "Mac の「システム設定」→「プライバシーとセキュリティ」→「ファイルとフォルダ」で、このゲームに「ダウンロード」を許すと、地図が並びます。\n\n許さなくても、地図のファイルをこの窓に落とせば遊べます。",
	"go": "旅に出る",
	"leaving": "新しい旅の土地を用意しています……",
	"let_go": "控えをゴミ箱へ…",
	"asking": "この地図の控えを、ゴミ箱へ移しますか",
	"map": "地図",
	"gone": "消えるもの",
	"only_copy": "ゲームが取った控えだけです。あなたが作った地図のファイルは消しません。",
	"list": "一覧",
	"stays_listed": "ダウンロードに元のファイルがあるので、一覧には残ります。",
	"leaves_list": "ダウンロードに元のファイルがないので、一覧から消えます。",
	"maybe_listed": "ダウンロードの中を見られないので、一覧から消えます。",
	"journey": "旅の記録",
	"journey_stays": "この地図で始めた旅は、記録から続けられます。",
	"yes": "控えをゴミ箱へ移す",
	"no": "やめる",
	"stuck": "控えをゴミ箱へ移せませんでした",
	"no_copy": "この地図の控えは、もうありません",
	"other": "この地図のファイルは、選んだあとに変わったか、なくなりました。もう一度選んでください",
	"uncopied": "地図の控えを取れませんでした。空き容量を確かめてください",
}

## A map was chosen and may be played.
signal chosen(entry: Library.Entry)
signal closed

var library := Library.new()
var entries: Array[Library.Entry] = []
var at := -1
var _book := PanelContainer.new()
var _list: VBoxContainer
var _scroll: ScrollContainer
var _page: VBoxContainer
var _rows: Array[Control] = []
var _hints: PanelContainer
## Below the list.
var _foot: Label
var _dropped: Array[Library.Entry] = []
var question := Question.new()


func _init() -> void:
	name = "MapWindow"
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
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
	var column := UiStyle.vbox(center, 6)
	_book.name = "MapFolio"
	_book.add_theme_stylebox_override("panel", Chrome.book_style())
	column.add_child(_book)
	var inside := UiStyle.vbox(_book, 8)
	var bar := UiStyle.hbox(inside, 6)
	var heading := UiStyle.label(WORDS.heading, UiStyle.WHEAT, 15, true)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.add_child(heading)
	bar.add_child(Widgets.voxel_close_button(close))
	var pages := UiStyle.hbox(inside, 0)
	var left := UiStyle.vbox(pages, 6)
	left.custom_minimum_size = Vector2(LIST + UiStyle.SCROLL_GUTTER, HEIGHT)
	_scroll = UiStyle.v_scroll(LIST, 0.0)
	_scroll.name = "MapList"
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_child(_scroll)
	_list = UiStyle.vbox(_scroll, 3)
	_foot = UiStyle.label("", UiStyle.PARCHMENT_DIM, 11)
	_foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	left.add_child(_foot)
	pages.add_child(Chrome.Spine.new(GAP))
	_page = UiStyle.vbox(pages, 6)
	_page.name = "MapPage"
	_page.custom_minimum_size = Vector2(PAGE, HEIGHT)
	_hints = Widgets.key_hint_bar([[KeyNames.of("ui_up") + KeyNames.of("ui_down"), "選ぶ"],
			[KeyNames.of("ui_accept"), WORDS.go], [KeyNames.of("ui_cancel"), "閉じる"]])
	_hints.size_flags_horizontal = SIZE_SHRINK_END
	column.add_child(_hints)
	question.answered.connect(_answered)
	add_child(question)


func open() -> void:
	GocchaEditedMap.prepare()
	entries = _dropped + library.read()
	at = -1
	show()
	_rebuild()
	choose(0 if not entries.is_empty() else -1)


func close() -> void:
	if visible:
		hide()
		closed.emit()


## Files the player let go over the game: each comes to the top, the last one chosen.
func hand_over(paths: PackedStringArray) -> void:
	for path in paths:
		var given := library.hand_over(path)
		given.original = entries.any(func(entry: Library.Entry) -> bool: return entry.digest == given.digest and entry.original)
		_dropped = _dropped.filter(func(entry: Library.Entry) -> bool: return entry.digest != given.digest)
		entries = entries.filter(func(entry: Library.Entry) -> bool: return entry.digest != given.digest)
		if not given.kept:
			_dropped.push_front(given)
		entries.push_front(given)
	_rebuild()
	choose(0)


func choose(which: int) -> void:
	at = clampi(which, -1, entries.size() - 1)
	for i in _rows.size():
		_paint_row(i)
	if at >= 0:
		_follow.call_deferred()
	_show_page()


func _follow() -> void:
	if at >= 0:
		_scroll.ensure_control_visible(_rows[at])


## One map a frame, the chosen one first, so that the window answers while they are judged.
func _process(_delta: float) -> void:
	if not visible or not GocchaEditedMap.ready():
		return
	var next := at if at >= 0 and entries[at].verdict.is_empty() else -1
	for i in entries.size() if next < 0 else 0:
		if entries[i].verdict.is_empty():
			next = i
			break
	if next < 0:
		return
	Library.judge(entries[next])
	_paint_row(next)
	if next == at:
		_show_page()


# --- the list ----------------------------------------------------------------


func _rebuild() -> void:
	_foot.text = "" if entries.is_empty() else WORDS.shut_short if library.shut else WORDS.drop
	UiStyle.clear_children(_list)
	_rows.clear()
	for i in entries.size():
		var row := PanelContainer.new()
		row.name = "Map%d" % i
		row.custom_minimum_size = Vector2(LIST, ROW)
		row.mouse_filter = MOUSE_FILTER_PASS
		row.gui_input.connect(_on_row_input.bind(i))
		_list.add_child(row)
		_rows.append(row)
		_paint_row(i)


func _paint_row(i: int) -> void:
	var entry := entries[i]
	var row := _rows[i]
	UiStyle.clear_children(row)
	var on := i == at
	row.add_theme_stylebox_override("panel", UiStyle.box(Color("3e2f22") if on else Color("221a15"),
			UiStyle.GOLD if on else Color("3f332a"), 2 if on else 1, 0, 6 if on else 7))
	var lines := UiStyle.vbox(row, 1)
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	var refused := entry.verdict.has("error")
	var top := UiStyle.hbox(lines, 8)
	var title := UiStyle.clipped_label(called(entry), UiStyle.STONE_LIGHT if refused else UiStyle.PARCHMENT, 13, true)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	top.add_child(title)
	top.add_child(UiStyle.label(when(entry.written), UiStyle.STONE_LIGHT, 11))
	var under := UiStyle.hbox(lines, 8)
	var author := UiStyle.clipped_label(by(entry), UiStyle.STONE_LIGHT, 11)
	author.size_flags_horizontal = SIZE_EXPAND_FILL
	under.add_child(author)
	if refused:
		under.add_child(UiStyle.label(WORDS.mark_refused, UiStyle.ROSE, 11, true))
	elif entry.verdict.get("notice", "") != "":
		under.add_child(UiStyle.label(WORDS.mark_cut_off, UiStyle.HARVEST, 11, true))


static func called(entry: Library.Entry) -> String:
	if entry.title != "":
		return entry.title
	return WORDS.damaged if entry.verdict.get("error", "") == EditedMap.REFUSALS.unreadable else WORDS.untitled


static func by(entry: Library.Entry) -> String:
	return WORDS.by % entry.author if entry.author != "" else WORDS.nobody


## Today and yesterday by name, on this computer's clock.
static func when(seconds: int) -> String:
	var ahead: int = Time.get_time_zone_from_system().bias * 60
	var there := Time.get_datetime_dict_from_unix_time(seconds + ahead)
	var clock := "%d:%02d" % [there.hour, there.minute]
	@warning_ignore("integer_division")
	var days := (int(Time.get_unix_time_from_system()) + ahead) / 86400 - (seconds + ahead) / 86400
	match days:
		0:
			return "今日 " + clock
		1:
			return "昨日 " + clock
	return "%d月%d日 %s" % [there.month, there.day, clock]


func _on_row_input(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		if i != at:
			choose(i)
		elif event.double_click:
			_go()


# --- the chosen map ----------------------------------------------------------


func _show_page() -> void:
	UiStyle.clear_children(_page)
	if at < 0:
		_show_nothing()
		return
	var entry := entries[at]
	var verdict := entry.verdict
	var frame := PanelContainer.new()
	frame.custom_minimum_size = PICTURE
	frame.add_theme_stylebox_override("panel", UiStyle.box(Color("17110e"), Color("594030"), 1, 0, 3))
	_page.add_child(frame)
	var caption := ""
	if verdict.has("picture"):
		var picture := Picture.new()
		picture.put(verdict.picture, GocchaEditedMap.start(), verdict.get("cell"))
		frame.add_child(picture)
		caption = WORDS.start_mark if picture.has_start else WORDS.north
		if verdict.has("cell"):
			caption = WORDS.fault_mark
	elif verdict.is_empty():
		_center(frame, WORDS.checking, UiStyle.STONE_LIGHT)
	else:
		_center(frame, WORDS.unseen, UiStyle.STONE_LIGHT)
	_line(caption, UiStyle.STONE_LIGHT, 11)
	_line(called(entry), UiStyle.WHEAT, 16, true)
	_line("%s　%s" % [by(entry), when(entry.written)], UiStyle.PARCHMENT_DIM, 12)
	if verdict.has("error"):
		_line(WORDS.refused, UiStyle.ROSE, 13, true)
		_line(verdict.error, UiStyle.FLESH, 13)
	elif not verdict.is_empty():
		var changes: Array = [verdict.changed_cells, verdict.changed_corners]
		_line(WORDS.changed % changes if changes != [0, 0] else WORDS.unchanged, UiStyle.PARCHMENT, 12)
		if verdict.notice != "":
			_line(verdict.notice, UiStyle.HARVEST, 13)
	var rest := Control.new()
	rest.size_flags_vertical = SIZE_EXPAND_FILL
	_page.add_child(rest)
	var go := Widgets.keycap_slab_button(WORDS.go, KeyNames.of("ui_accept"), "cta_brass", _go, 40.0)
	go.name = "Go"
	go.disabled = not entry.playable()
	if entry.kept:
		var away := Widgets.keycap_slab_button(WORDS.let_go, KeyNames.of("map_copy_remove"), "slab_walnut", _ask_let_go, 38.0)
		away.name = "LetGo"
		away.size_flags_horizontal = SIZE_SHRINK_END
		_page.add_child(away)
	_page.add_child(go)


## What to do, for one who has never had a map here.
func _show_nothing() -> void:
	var room := UiStyle.vbox(_page, 14)
	room.size_flags_vertical = SIZE_EXPAND_FILL
	room.alignment = BoxContainer.ALIGNMENT_CENTER
	if library.shut:
		_line(WORDS.shut, UiStyle.WHEAT, 16, true, room)
		_line(WORDS.shut_help, UiStyle.PARCHMENT, 13, false, room)
		return
	_line(WORDS.none, UiStyle.WHEAT, 16, true, room)
	for step: Array in WORDS.steps:
		var row := UiStyle.hbox(room, 10)
		row.add_child(Widgets.key_mark(step[0], UiStyle.WHEAT))
		row.add_child(UiStyle.label(step[1], UiStyle.PARCHMENT, 14))
	_line(WORDS.none_drop, UiStyle.PARCHMENT_DIM, 12, false, room)


func _line(text: String, colour: Color, size_: int, bold := false, parent: Control = _page) -> void:
	var label := UiStyle.label(text, colour, size_, bold)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = PAGE
	parent.add_child(label)


static func _center(parent: Control, text: String, colour: Color) -> void:
	var label := UiStyle.label(text, colour, 13)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	parent.add_child(label)


func _go() -> void:
	if at >= 0 and entries[at].playable():
		chosen.emit(entries[at])


func _ask_let_go() -> void:
	if at < 0 or not entries[at].kept:
		return
	var entry := entries[at]
	question.ask(WORDS.asking, [[WORDS.map, "%s（%s）" % [called(entry), by(entry)]], [WORDS.gone, WORDS.only_copy],
			[WORDS.list, _listed(entry)], [WORDS.journey, WORDS.journey_stays]], [["yes", WORDS.yes], ["no", WORDS.no]], 1, [entry, _listed(entry)])


## What becomes of its place in the list once the copy is gone.
func _listed(entry: Library.Entry) -> String:
	return WORDS.stays_listed if entry.original else WORDS.maybe_listed if library.shut else WORDS.leaves_list


## `about` is the map and what was said of its place in the list. Another map may have been let go
## over the window meanwhile, the player's own file taken away, which is asked again, or the copy.
func _answered(what: String, about: Array) -> void:
	if what != "yes":
		return
	var next := at
	_read_again()
	var place := entries.find_custom(func(entry: Library.Entry) -> bool: return entry.digest == about[0].digest and entry.kept)
	if place >= 0 and _listed(entries[place]) != about[1]:
		choose(place)
		_ask_let_go()
		return
	var told: String = WORDS.no_copy if place < 0 else "" if library.let_go(entries[place]) else WORDS.stuck
	_read_again()
	choose(mini(next, entries.size() - 1))
	if told != "":
		_foot.text = told


## A map just dropped lies in no folder the game looks into.
func _read_again() -> void:
	entries = _dropped + library.read()
	at = -1
	_rebuild()


func key(event: InputEventKey) -> void:
	if question.visible:
		question.key(event)
		return
	if event.is_action("ui_up"):
		choose(maxi(at - 1, 0) if at >= 0 else -1)
	elif event.is_action("ui_down"):
		choose(at + 1 if at >= 0 else -1)
	elif event.echo:
		return
	elif event.is_action("ui_accept"):
		_go()
	elif event.is_action("map_copy_remove"):
		_ask_let_go()
	elif event.is_action("ui_cancel"):
		close()
