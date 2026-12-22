extends Node
## F5/F9 follow v1's key_config.gd and app_session.gd. A menu calls the same
## request_save and request_load. Only the active exploration scene may use
## the slot. Tests inject their own temporary path.
## A journey keeps to one slot (journey_slots.gd) from its first record on, and writes over
## nothing but its own last one: what else it finds there stays, and it takes a free slot.
## Results and confirmations appear in this node's own line, like v1's
## message log. No permanent key list: the controls stay functional.

const WorldPort := preload("res://explore/world_port.gd")
const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const SlotPicture := preload("res://explore/slot_picture.gd")
const FONT := preload("res://assets/MPLUSRounded1c-Medium.ttf")
const EXPLORE := "res://explore/explore.tscn"
const ERRORS := {
	"incompatible_definitions": "品物・鑑定・戦闘・身体・地下・救助の定義が違う版の記録なので読み込めません",
	"invalid": "旅の記録が壊れています",
	"read_failed": "旅の記録を読み込めません",
}
const WORDS := {
	"saved": "旅の記録を保存しました",
	"saved_in": "旅の記録をスロット %d に保存しました",
	"moved": "スロット %d には別の記録があるので、スロット %d に保存しました",
	"reload": "もう一度読み込むと記録に戻ります。未保存の進行は失われます",
	"elsewhere": "この記録は、別の画面で書き換えられています。もう一度読み込むとその記録に移り、未保存の進行は失われます",
}

## Every change of the line below, "" when it clears. A menu drawn above the
## scene can show the same text.
signal notice_changed(text: String)

## Where the line stands, as a share of the view's height.
const STANDS_AT := 0.72
## Kept between the line and a window above it, and to the edge of the view [px].
const MARGIN := 14.0

## Its record, or "" until the first one is written.
var path := ""
## The bytes this journey last wrote there or came from.
var known := ""
## What its card says of it: one of JourneySlots.KINDS and the drawn map's title.
var kind := ""
var title := ""
var resumed := false
## Takes the picture for the card. Tests, which draw nothing, put their own here.
var picture: Callable = SlotPicture.take
## Pictures still to come.
var _taking := 0
signal _taken
var notice := Label.new()
## The request a repeat confirms: "" or "load".
var _pending := ""
## The bytes of the record that request was asked about.
var _asked := ""
## A confirmed load is on its way: this journey is given up, and writes and reads nothing more.
var going_back := false
var _timer := Timer.new()


func _ready() -> void:
	var layer := CanvasLayer.new()
	layer.name = "JourneyNotice"
	add_child(layer)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("161620b0")
	panel.set_expand_margin_all(6)
	panel.set_corner_radius_all(4)
	notice.add_theme_stylebox_override("normal", panel)
	notice.add_theme_font_override("font", FONT)
	notice.add_theme_font_size_override("font_size", 16)
	notice.add_theme_color_override("font_color", Color("dfd3bc"))
	notice.add_theme_color_override("font_outline_color", Color("1e1621"))
	notice.add_theme_constant_override("outline_size", 6)
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A toast below the middle: clear of the status, pickup and bottom lines.
	notice.anchor_left = 0.5
	notice.anchor_right = 0.5
	notice.anchor_top = STANDS_AT
	notice.anchor_bottom = STANDS_AT
	notice.grow_horizontal = Control.GROW_DIRECTION_BOTH
	notice.grow_vertical = Control.GROW_DIRECTION_BEGIN
	notice.visible = false
	layer.add_child(notice)
	get_viewport().size_changed.connect(_fit)
	_timer.one_shot = true
	# Confirmations expire on time even while a menu pauses the tree.
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.timeout.connect(_clear)
	add_child(_timer)
	if resumed:
		_notice("旅の記録から再開しました")


func _notification(what: int) -> void:
	# A confirmation never carries across opening or closing a pause menu.
	if what == NOTIFICATION_PAUSED or what == NOTIFICATION_UNPAUSED:
		cancel_pending()


func _clear() -> void:
	_pending = ""
	notice.text = ""
	notice.visible = false
	notice_changed.emit("")


func _notice(message: String, confirm := "") -> void:
	_pending = confirm
	notice.text = message
	_fit()
	notice.visible = true
	_timer.start(4.0)
	notice_changed.emit(message)


## One line where the view has the room, else as many as it takes.
func _fit() -> void:
	var room := notice.get_viewport_rect().size.x - 2.0 * MARGIN
	var line := FONT.get_string_size(notice.text, HORIZONTAL_ALIGNMENT_LEFT, -1, notice.get_theme_font_size("font_size")).x
	notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if line > room else TextServer.AUTOWRAP_OFF
	notice.custom_minimum_size.x = room if line > room else 0.0
	notice.reset_size()


## Keeps the line readable while a window of the scene lies where it stands: before that window
## and below its lower edge, at `foot` [px]. NAN when there is none.
func stand_below(foot: float) -> void:
	var lower := 0.0
	if is_finite(foot):
		var height := notice.get_viewport_rect().size.y
		lower = clampf(foot + MARGIN + notice.size.y - STANDS_AT * height, 0.0, (1.0 - STANDS_AT) * height - MARGIN)
	(notice.get_parent() as CanvasLayer).layer = 2 if is_finite(foot) else 1
	notice.offset_top = lower
	notice.offset_bottom = lower


## A line from the scene, in place of a question that was not answered.
func tell(message: String) -> void:
	_notice(message)


## Forget an unconfirmed load, for example when a menu closes.
## The message on screen stays until it times out.
func cancel_pending() -> void:
	_pending = ""


## A key a window took for itself never arrives here. It ends a pending confirmation as any
## key but the confirming one does, and takes the question off the screen with it.
func key_taken() -> void:
	if _pending != "":
		_clear()


func has_record() -> bool:
	return FileAccess.file_exists(path)


## Whether the record is the one this journey last wrote or came from. Another window of the game
## may have written there since.
func is_own() -> bool:
	return record_state() == "own"


## "none" before the first record, "own", or what another window did to it: "changed" or "gone".
func record_state() -> String:
	if known == "":
		return "none"
	var now := JourneySlots.digest(path)
	return "own" if now == known else "gone" if now == "" else "changed"


## False when the scene stopped at its startup error: there is no world to
## write and no running scene to leave.
func _playing() -> bool:
	var port: Variant = get_parent().get("port")
	return port != null and port.startup_error == ""


## v1 save_game wrote and said nothing once the traveller fell.
func _fallen() -> bool:
	var health := SelfVitals.read(get_parent().port).health
	return health != null and health.hp == 0


## The F5 flow. It asks nothing (owner decision, #235): the journey's own record is the only one
## ever written over.
func request_save() -> void:
	if not _playing():
		return
	if _fallen():
		_clear()
		return
	var before := JourneySlots.number_of(path)
	match save():
		"":
			var number := JourneySlots.number_of(path)
			if before != 0 and before != number:
				_notice(WORDS.moved % [before, number])
			else:
				_notice(WORDS.saved if number == 0 else WORDS.saved_in % number)
		"defeated":
			_clear()
		"going_back":
			pass
		"definitions_mismatch":
			_notice("この旅と現在の品物・鑑定・戦闘・身体・救助の定義が合わないため保存できません")
		_:
			_notice("保存できませんでした")


## The F9 flow. A repeated request confirms leaving the current progress.
func request_load() -> void:
	if going_back or not _playing():
		return
	if _pending == "load":
		_pending = ""
		_resume()
	else:
		_ask_load()


## Its own place may hold what another window of the game wrote, also since it was asked before.
func _ask_load() -> void:
	_asked = JourneySlots.digest(path)
	if _asked == "":
		_notice("旅の記録がありません")
	else:
		_notice(WORDS.elsewhere if known != "" and _asked != known else WORDS.reload, "load")


func _unhandled_input(event: InputEvent) -> void:
	if get_tree().current_scene != get_parent() or not event is InputEventKey:
		return
	if not event.pressed or event.echo or event.is_command_or_control_pressed():
		return
	var saves: bool = event.is_action("journey_save")
	# With Alt the keys that take things work as well, and these two do not.
	if event.alt_pressed or not (saves or event.is_action("journey_load")):
		key_taken()
		return
	get_viewport().set_input_as_handled()
	if saves:
		request_save()
	else:
		request_load()


## The world and the screen it is played on, in one file. What the screen still means to do
## (walk to a target, then strike, take, search or use the stairs; a blow waiting for its
## opening) is in neither. It ends here, so that the journey goes on from this moment as its
## record does. The record is whole before anything else is written, and saving does not wait for
## the picture. "" or why nothing was written.
func save() -> String:
	if going_back:
		return "going_back"
	get_parent().end_intent()
	var where := path
	if path == "":
		where = JourneySlots.free_path()
	elif has_record() and not is_own():
		where = JourneySlots.free_path(path.get_base_dir())
	var refused: String = get_parent().port.save_journey(where, get_parent().view_state())
	if refused != "":
		return refused
	path = where
	known = JourneySlots.digest(where)
	var place := "above" if get_parent().port.stairs.return_at == null else "below"
	JourneySlots.write_card(path, known, kind, title, place, null)
	_add_picture(place)
	return ""


func _add_picture(place: String) -> void:
	var record := known
	_taking += 1
	var image: Image = await picture.call(get_parent())
	# A later record has a picture of its own.
	if image != null and record == known:
		JourneySlots.write_card(path, record, kind, title, place, image)
	_taking -= 1
	_taken.emit()


## Before the scene goes: the picture of the last record is of this scene.
func settled() -> void:
	while _taking > 0:
		await _taken


## v1 app_session.gd version_refusal: name the side that wrote the record.
static func _refusal(result: Dictionary) -> String:
	if result.error != "unsupported_version":
		return ERRORS[result.error]
	var made_by := "前の版" if result.saved_version < result.current_version else "新しい版"
	return "%sのゲームの記録なので読み込めません（記録は形式 %d、この版は形式 %d）" % [
		made_by, result.saved_version, result.current_version
	]


## The scene a record goes on in, as {scene}, or why it does not, as {error}. It starts with empty
## land, motion and targeting caches, puts the saved view back, then reconciles the saved held
## direction against the keys down on tick(0). Only the very bytes the player was `shown` go on:
## the error is "changed" or "gone" when another window did that to them, also while they are read.
static func scene_of(record: String, shown: String) -> Dictionary:
	var result := WorldPort.resume_journey(record)
	# After it was read, so that one written meanwhile is not taken for the one shown.
	var now := JourneySlots.digest(record)
	if now != shown:
		return {"error": "gone" if now == "" else "changed"}
	if result.has("error"):
		return result
	var next: Node = load(EXPLORE).instantiate()
	next.world = result.world
	next._direction = result.direction
	next.resumed_view = result.view
	var journey := next.get_node("JourneySave")
	var card := JourneySlots.read_card(record, shown)
	journey.path = record
	journey.known = shown
	journey.kind = card.kind
	journey.title = card.title
	journey.resumed = true
	return {"scene": next}


func _resume() -> void:
	going_back = true
	await settled()
	var result := scene_of(path, _asked)
	if result.has("error"):
		going_back = false
		if result.error in ["changed", "gone"]:
			_ask_load()
		else:
			_notice(_refusal(result))
		return
	set_process_unhandled_input(false)
	get_parent().set_process_unhandled_input(false)
	# The fresh scene starts running even if a menu paused this one.
	get_tree().paused = false
	await get_parent().close()
	get_tree().change_scene_to_node(result.scene)
