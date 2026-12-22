extends CanvasLayer
## The menu Esc opens over a journey, as v1's was: back, record, go back to the record, and the
## title, where a journey is chosen. The world stands still meanwhile. The exploration scene adds
## one and knows nothing else of it.

const Question := preload("res://explore/ui/question.gd")
const MapWindow := preload("res://explore/maps/map_window.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const KeyNames := preload("res://explore/ui/key_names.gd")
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
	"maps": "地図は、タイトル画面の「ニューゲーム」で選べます",
}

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
	_button(rows, WORDS.back, KeyNames.of("journey_menu"), "cta_brass", _rest)
	_save = _button(rows, WORDS.save, KeyNames.of("journey_save"), "slab_stone", _journey.request_save)
	_load = _button(rows, WORDS.load, KeyNames.of("journey_load"), "slab_stone", _journey.request_load)
	_button(rows, WORDS.title, "", "slab_stone", _ask)
	_told = UiStyle.label("", UiStyle.WHEAT, 12)
	_told.custom_minimum_size = Vector2(WIDTH - 50.0, 36.0)
	_told.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_told.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_told.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rows.add_child(_told)
	add_child(menu)
	add_child(leaving)
	_journey.notice_changed.connect(_tell)
	leaving.answered.connect(_answered)
	get_window().files_dropped.connect(_dropped)


func _button(rows: Control, text: String, key: String, slab: String, action: Callable) -> Button:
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
	return menu.visible or leaving.visible or _under_way()


## To the title, or back to the record: this scene is being left, and nothing is asked any more.
func _under_way() -> bool:
	return _going or _journey.going_back


func _open() -> void:
	get_tree().paused = true
	_told.text = ""
	_save.disabled = _view._fallen()
	_load.disabled = not _journey.has_record()
	_journey.get_node("JourneyNotice").hide()
	_mark(0)
	menu.show()


func _rest() -> void:
	menu.hide()
	_journey.get_node("JourneyNotice").show()
	get_tree().paused = false


func _tell(text: String) -> void:
	_told.text = text
	_load.disabled = not _journey.has_record()


func _input(event: InputEvent) -> void:
	if not busy() or not event is InputEventKey:
		return
	get_viewport().set_input_as_handled()
	if _under_way() or not event.pressed or event.is_command_or_control_pressed() or event.alt_pressed:
		return
	if leaving.visible:
		leaving.key(event)
	elif event.is_action("ui_up"):
		_step(-1)
	elif event.is_action("ui_down"):
		_step(1)
	elif not event.echo:
		if event.is_action("ui_accept"):
			_buttons[_at].pressed.emit()
		elif event.is_action("journey_menu") or event.is_action("ui_cancel"):
			_rest()
		elif event.is_action("journey_save"):
			_journey.request_save()
		elif event.is_action("journey_load"):
			_journey.request_load()


## Only a key no window of the scene had a use for arrives here.
func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or busy() or not key.pressed or key.echo or key.alt_pressed or key.is_command_or_control_pressed():
		return
	if key.is_action("journey_menu"):
		get_viewport().set_input_as_handled()
		_open()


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
