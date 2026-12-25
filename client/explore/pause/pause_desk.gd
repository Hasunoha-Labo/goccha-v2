extends CanvasLayer
## The menu Esc opens over a journey, as v1's was: back, record, go back to the record, and the
## title, where a journey is chosen. The world stands still meanwhile. The exploration scene adds
## one and knows nothing else of it.

const GraphicsWindow := preload("res://explore/graphics/graphics_window.gd")
const Question := preload("res://explore/ui/question.gd")
const MapWindow := preload("res://explore/maps/map_window.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const TITLE := "res://title/title.tscn"
## Above the scene's windows and the journey's line.
const LAYER := 3
const WIDTH := 360.0
const WORDS := {
	"menu": "休止中",
	"back": "ゲームに戻る",
	"save": "旅を記録する",
	"load": "記録を読み込む",
	"title": "タイトルへ戻る…",
	"unsaved": "いまの旅を記録できなかったので、タイトルへ戻っていません",
	"leaving": "タイトルへ戻ります",
	"now": "いまの旅",
	"record": "旅の記録",
	"none": "まだ記録していません。",
	"changed": "この旅の記録は、別の画面で書き換えられました。",
	"gone": "この旅の記録は、なくなっています。",
	"unkept": "記録せずに戻ると、続きから遊べません。",
	"own": "%s に記録しました。そのあとの分は、記録しなければ失われます。",
	"fallen": "倒れているので、ここからは記録できません。",
	"kept": "最後の記録（%s）は残ります。",
	"record_and_go": "記録してタイトルへ戻る",
	"go": "記録せずにタイトルへ戻る",
	"stay": "やめる",
	"world": "世界 %d",
	"maps": "地図は、タイトル画面の「ニューゲーム」で選べます",
}

var settings := GraphicsWindow.new()
var menu := Control.new()
var leaving := Question.new()
var _view: Node3D
var _journey: Node
var _save: Button
var _load: Button
var _buttons: Array[Button] = []
## The button Enter presses.
var _at := 0
## On the way to the title nothing more is taken, and the world stands still until it is gone.
var _going := false
## The journey's own line, which lies behind this menu.
var _told: Label
## Which world this is, to name it by later. A drawn map's number would not give its land.
var _world: Label


func _init(view: Node3D) -> void:
	name = "PauseDesk"
	layer = LAYER
	process_mode = PROCESS_MODE_ALWAYS
	_view = view


func _ready() -> void:
	_journey = _view.get_node("JourneySave")
	menu.name = "PauseMenu"
	menu.theme = UiStyle.build_theme()
	menu.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var rows := UiStyle.vbox(Widgets.modal_stele(menu, WIDTH, 0.6), 9)
	rows.add_child(Widgets.stone_banner(WORDS.menu))
	_button(rows, WORDS.back, &"journey_menu", "cta_brass", _rest)
	_save = _button(rows, WORDS.save, &"journey_save", "slab_stone", _journey.request_save)
	_load = _button(rows, WORDS.load, &"journey_load", "slab_stone", _journey.request_load)
	_button(rows, "設定", "", "slab_stone", _settings)
	_button(rows, WORDS.title, "", "slab_stone", _ask).name = "Title"
	_told = UiStyle.label("", UiStyle.WHEAT, 12)
	_told.custom_minimum_size = Vector2(WIDTH - 50.0, 36.0)
	_told.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_told.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_told.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rows.add_child(_told)
	_world = UiStyle.label("", UiStyle.PARCHMENT_DIM, 12)
	_world.name = "World"
	_world.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(_world)
	add_child(menu)
	add_child(leaving)
	add_child(settings)
	settings.closed.connect(menu.show)
	_journey.notice_changed.connect(_tell)
	leaving.answered.connect(_answered)
	get_window().files_dropped.connect(_dropped)


func _button(rows: Control, text: String, key: Variant, slab: String, action: Callable) -> Button:
	var button := Widgets.keycap_slab_button(text, key, slab, action, 38.0)
	button.gui_input.connect(_pointed.bind(_buttons.size()))
	rows.add_child(button)
	_buttons.append(button)
	return button


## Only a pointer that moves chooses, as in question.gd.
func _pointed(event: InputEvent, which: int) -> void:
	if event is InputEventMouseMotion and which != _at and not _buttons[which].disabled:
		_mark(which)


func _mark(which: int) -> void:
	_at = which
	Question.ring(_buttons, _at)


## The next button upwards or downwards that can be pressed, if there is one.
func _step(by: int) -> void:
	var next := _at + by
	while next >= 0 and next < _buttons.size() and _buttons[next].disabled:
		next += by
	if next >= 0 and next < _buttons.size():
		_mark(next)


func _dropped(_paths: PackedStringArray) -> void:
	_journey.tell(WORDS.maps)


func busy() -> bool:
	return menu.visible or settings.visible or leaving.visible or _under_way()


## To the title, or back to the record: this scene is being left, and nothing is asked any more.
func _under_way() -> bool:
	return _going or _journey.going_back


func _open() -> void:
	get_tree().paused = true
	_told.text = ""
	_world.visible = _journey.kind == "usual"
	if _world.visible:
		_world.text = WORDS.world % _view.port.number()
	_save.disabled = _view._fallen()
	_load.disabled = not _journey.has_record()
	_journey.get_node("JourneyNotice").hide()
	_mark(0)
	menu.show()


func _settings() -> void:
	_journey.cancel_pending()
	menu.hide()
	settings.open()


func _rest() -> void:
	menu.hide()
	_journey.get_node("JourneyNotice").show()
	get_tree().paused = false


func _tell(text: String) -> void:
	_told.text = text
	_load.disabled = not _journey.has_record()


## Nothing goes on to the world, which stands still behind it (press_order.gd).
var passing := []


func keeps_keys() -> bool:
	return busy()


func use(given: Array) -> bool:
	if not busy():
		return false
	if settings.visible:
		if settings.keys.clash.visible:
			settings.keys.clash.use(given)
			return true
		if settings.keys.waiting != &"" or &"ui_cancel" not in given:
			# To whatever has the focus there, or to the key-capture leaf.
			return false
		settings.close()
	elif _under_way():
		pass
	elif leaving.visible:
		leaving.use(given)
	elif &"ui_up" in given:
		_step(-1)
	elif &"ui_down" in given:
		_step(1)
	elif &"ui_accept" in given:
		_buttons[_at].pressed.emit()
	elif &"ui_cancel" in given:
		_rest()
	elif &"journey_save" in given:
		_journey.request_save()
	elif &"journey_load" in given:
		_journey.request_load()
	return true


## The world's end of it: no window had a use for the key.
func use_behind(given: Array) -> bool:
	if &"journey_menu" not in given:
		return false
	_open()
	return true


## What becomes of the journey, told before it happens. Enter alone never throws anything away.
func _ask() -> void:
	if _under_way():
		return
	_journey.cancel_pending()
	menu.hide()
	var state: String = _journey.record_state()
	var at := MapWindow.when(FileAccess.get_modified_time(_journey.path)) if state == "own" else ""
	var rows := []
	var answers := [["go", WORDS.go], ["stay", WORDS.stay]]
	var first := 1
	if _view._fallen():
		rows = [[WORDS.now, WORDS.fallen, UiStyle.FLESH]]
		if state != "none":
			rows.append([WORDS.record, WORDS.kept % at if state == "own" else WORDS[state]])
	else:
		rows = [[WORDS.now, WORDS.own % at if state == "own" else WORDS[state] + WORDS.unkept, UiStyle.FLESH]]
		answers.push_front(["save", WORDS.record_and_go])
		first = 0
	leaving.ask(WORDS.leaving, rows, answers, first, state)


## `state` is what was said of the record. It is asked again when that is no longer so and the
## progress would go.
func _answered(what: String, state: String) -> void:
	if what == "stay":
		_open()
		return
	if what == "go" and state != _journey.record_state():
		_ask()
		return
	if what == "save" and _journey.save() != "":
		_open()
		_tell(WORDS.unsaved)
		return
	_going = true
	await _journey.settled()
	await _view.close()
	get_tree().paused = false
	get_tree().change_scene_to_file(TITLE)
