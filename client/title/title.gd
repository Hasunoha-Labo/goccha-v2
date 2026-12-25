extends Control
## Where a journey is chosen, with v1's picture and name: go on, which opens the shelf of the
## journeys recorded (slots_window.gd), or a new game, which asks in which world. Every answer
## opens the exploration scene. No world is made before that.

const GraphicsWindow := preload("res://explore/graphics/graphics_window.gd")
const Landscape := preload("res://title/landscape.gdshader")
const EXPLORE := "res://explore/explore.tscn"
const WorldPort := preload("res://explore/world_port.gd")
const JourneySave := preload("res://explore/journey_save.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const SlotsWindow := preload("res://title/slots_window.gd")
const PrepareCave := preload("res://explore/cave/prepare.gd")
const PrepareChart := preload("res://explore/chart/chart_prepare.gd")
const EditedMap := preload("res://explore/edited_map.gd")
const MapWindow := preload("res://explore/maps/map_window.gd")
const Bindings := preload("res://explore/ui/bindings.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
## So many numbers a new world is drawn from: enough to meet none twice, and short to pass on.
const WORLDS := 1_000_000
const LOGO := Vector2(453, 114)
const BUTTON := Vector2(320, 60)
const GAP := 12
## Room for so many buttons, so that nothing moves from one question to the next.
const ROWS := 4
const TOLD_CHARS := 24
## How long a world may run before its traveller comes until the next frame is drawn [us], looked at
## every so many ticks.
const RUN_USEC := 24_000
const RUN_TICKS := 16
const WORDS := {
	"resume": "つづきから",
	"new": "ニューゲーム",
	"quit": "ゲームを終了する",
	"where": "どこで遊びますか",
	"usual": "新しい世界",
	"on_map": "描いた地図",
	"back": "もどる",
	"opening": "土地を用意しています……\n10秒ほどかかることがあります",
	"begun": "「%s」の土地で、新しい旅を始めました",
	"begun_untitled": "描かれた地図の土地で、新しい旅を始めました",
}

## The number a new world is looked for from. Tests put their own in its place, for every title
## they come to.
static var pick := any_world
var settings := GraphicsWindow.new()
var window := MapWindow.new()
var slots := SlotsWindow.new()
var _column: VBoxContainer
var _buttons: Array[Button] = []
var _asked: Label
var _rows: VBoxContainer
var _told: Label
var _wait: Label
var _stopped := false


func _ready() -> void:
	Bindings.start()
	# The exploration scene asks for the opposite.
	get_tree().auto_accept_quit = true
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	add_child(_landscape())
	var side := CenterContainer.new()
	side.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	side.anchor_right = 0.5
	add_child(side)
	var column := UiStyle.vbox(side, 10)
	_column = column
	column.custom_minimum_size.y = LOGO.y + 40.0 + ROWS * (BUTTON.y + GAP) + 84.0
	var logo := UiStyle.fixed_icon(preload("res://title/wordmark.png"), LOGO)
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	column.add_child(logo)
	_asked = UiStyle.label("", UiStyle.WHEAT, 18, true)
	_asked.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_asked.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_asked.add_theme_constant_override("outline_size", 6)
	_asked.custom_minimum_size.y = 40.0
	column.add_child(_asked)
	_rows = UiStyle.vbox(column, GAP)
	_told = UiStyle.label("", UiStyle.PARCHMENT, 14, true)
	_told.name = "Told"
	_told.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_told.add_theme_constant_override("outline_size", 5)
	_told.custom_minimum_size = Vector2(LOGO.x + 90.0, 64.0)
	_told.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_told)
	window.closed.connect(_ask_where.bind("Maps"))
	window.chosen.connect(_begin_on)
	add_child(window)
	slots.closed.connect(_leave_shelf)
	slots.chosen.connect(_resume)
	slots.cleared.connect(_clear)
	add_child(slots)
	add_child(settings)
	settings.closed.connect(_leave_settings)
	_wait = UiStyle.label(WORDS.opening, UiStyle.WHEAT, 18, true)
	_wait.add_theme_stylebox_override("normal", UiStyle.box(Color(UiStyle.INK, 0.8)))
	_wait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wait.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_wait.mouse_filter = MOUSE_FILTER_STOP
	UiStyle.fill_parent(_wait)
	_wait.hide()
	add_child(_wait)
	get_window().files_dropped.connect(_dropped)
	_open()


static func _landscape() -> TextureRect:
	var landscape := UiStyle.fixed_icon(preload("res://title/camp.png"))
	landscape.name = "Landscape"
	landscape.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	landscape.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var moving := ShaderMaterial.new()
	moving.shader = Landscape
	moving.set_shader_parameter("layers", preload("res://title/motion.png"))
	moving.set_shader_parameter("cels", preload("res://title/cels.png"))
	landscape.material = moving
	return landscape


# --- the menu ----------------------------------------------------------------


func _open(at := "") -> void:
	var rows := []
	if JourneySlots.any():
		rows.append(["Resume", WORDS.resume, _open_shelf])
	rows.append(["New", WORDS.new, _ask_where])
	rows.append(["Settings", "設定", _settings])
	rows.append(["Quit", WORDS.quit, get_tree().quit])
	_put("", rows, at)


func _settings() -> void:
	_column.hide()
	settings.open()


func _leave_settings() -> void:
	_column.show()
	_open("Settings")


## `said` tells what happened to the slot with the number `on`. With no record left there is no
## shelf either.
func _open_shelf(on := 0, said := "") -> void:
	var taken := JourneySlots.taken()
	if taken.is_empty():
		_leave_shelf()
		_told.text = said
		return
	_column.hide()
	slots.open(taken, on, said)


func _leave_shelf() -> void:
	slots.hide()
	_column.show()
	_open("Resume")


func _clear(slot: JourneySlots.Slot) -> void:
	match JourneySlots.clear(slot):
		"":
			_open_shelf()
		"gone":
			_open_shelf(0, SlotsWindow.WORDS.gone % slot.number)
		var kept:
			_open_shelf(slot.number, SlotsWindow.WORDS[kept])


func _ask_where(at := "") -> void:
	_put(WORDS.where, [["Usual", WORDS.usual, _begin], ["Maps", WORDS.on_map, window.open], ["Back", WORDS.back, _open.bind("New")]], at)


## The question and its answers: [name, caption, action]. Enter gives the one called `at`, or the
## first.
func _put(asked: String, rows: Array, at := "") -> void:
	_asked.text = asked
	_told.text = ""
	UiStyle.clear_children(_rows)
	_buttons.clear()
	for row: Array in rows:
		_button(row[0], row[1], row[2])
	var first := _buttons.filter(func(button: Button) -> bool: return button.name == at)
	(first + _buttons)[0].grab_focus()


func _button(id: String, caption: String, action: Callable) -> void:
	var button := Widgets.slab_button(caption, "slab_wood", action, BUTTON.y)
	button.name = id
	button.custom_minimum_size.x = BUTTON.x
	button.size_flags_horizontal = SIZE_SHRINK_CENTER
	button.focus_mode = FOCUS_ALL
	UiStyle.apply_display(button)
	button.add_theme_stylebox_override("focus", UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2))
	button.gui_input.connect(_pointed.bind(button))
	_rows.add_child(button)
	_buttons.append(button)


## Only a pointer that moves chooses: one that lies where a button appears must not make it Enter's.
func _pointed(event: InputEvent, button: Button) -> void:
	if event is InputEventMouseMotion and not button.has_focus():
		button.grab_focus()


func _dropped(paths: PackedStringArray) -> void:
	if _wait.visible:
		return
	if settings.visible:
		settings.close()
	if slots.visible:
		_leave_shelf()
	if not window.visible:
		window.open()
	window.hand_over(paths)


func _input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	if settings.visible:
		if settings.keys.clash.visible:
			get_viewport().set_input_as_handled()
			if event.pressed and not event.is_command_or_control_pressed() and not event.alt_pressed:
				settings.keys.clash.key(event)
		elif settings.keys.waiting == &"" and event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			settings.close()
		return
	if _wait.visible:
		get_viewport().set_input_as_handled()
		_stopped = _stopped or event.is_action_pressed("ui_cancel")
	elif window.visible or slots.visible:
		get_viewport().set_input_as_handled()
		if event.pressed and not event.is_command_or_control_pressed() and not event.alt_pressed:
			(slots if slots.visible else window).key(event)
	elif _asked.text != "" and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_buttons[-1].pressed.emit()


# --- setting out -------------------------------------------------------------


## Making a world takes seconds in which nothing else is drawn, so the player is told first.
## False if a journey is being made ready already: a mouse button let go of asks once more.
func _drawn_wait() -> bool:
	if _wait.visible:
		return false
	_stopped = false
	_wait.show()
	await get_tree().process_frame
	await get_tree().process_frame
	await PrepareCave.once(self)
	await PrepareChart.once(self)
	return true


func _fail(why: String, at := "Maps") -> void:
	_wait.hide()
	window.hide()
	_ask_where(at)
	_told.text = why


## Lets the world run until its traveller is there, and frames be drawn meanwhile. Without the
## "world" if it could not, or with "" as the "error" if the player would rather not wait: then
## nothing is kept of it.
func _arrived(begun: Dictionary) -> Dictionary:
	while not begun.has("error"):
		var until := Time.get_ticks_usec() + RUN_USEC
		var left: int = begun.under_way.advance(RUN_TICKS)
		while left > 0 and Time.get_ticks_usec() < until:
			left = begun.under_way.advance(RUN_TICKS)
		if left == 0:
			break
		await get_tree().process_frame
		if _stopped:
			return {"error": ""}
	return WorldPort.arrived(begun)


static func any_world() -> int:
	return randi_range(0, WORLDS - 1)


## A journey in a world of its own, or in the one the game was told.
func _begin() -> void:
	if not await _drawn_wait():
		return
	var begun := await _arrived(WorldPort.set_out_told(OS.get_cmdline_user_args(), func() -> Dictionary: return WorldPort.set_out(pick.call(), true)))
	if begun.has("error"):
		_fail(begun.error, "Usual")
		return
	var next: Node = load(EXPLORE).instantiate()
	next.world = begun.world
	_begin_with(next, "usual")


## A journey on the land of a map from the window.
func _begin_on(map: MapWindow.Library.Entry) -> void:
	if not await _drawn_wait():
		return
	var bytes := window.library.bytes_of(map)
	if bytes.is_empty():
		_fail(MapWindow.WORDS.other)
		return
	var begun := await _arrived(EditedMap.set_out(bytes))
	if begun.has("error"):
		_fail(begun.error)
		return
	if not window.library.hold(map):
		_fail(MapWindow.WORDS.uncopied)
		return
	var next: Node = load(EXPLORE).instantiate()
	next.world = begun.world
	var title: String = begun.title
	var short := title if title.length() <= TOLD_CHARS else title.left(TOLD_CHARS) + "…"
	var told: String = WORDS.begun_untitled if title == "" else WORDS.begun % short
	next.ready.connect(func() -> void: next.get_node("JourneySave").tell(told))
	_begin_with(next, "on_map", title)


## A new journey has no slot before its first record, and then a free one.
func _begin_with(next: Node, kind: String, title := "") -> void:
	var journey := next.get_node("JourneySave")
	journey.kind = kind
	journey.title = title
	get_tree().change_scene_to_node(next)


## The very record the shelf showed, or none.
func _resume(slot: JourneySlots.Slot) -> void:
	if not await _drawn_wait():
		return
	var opened := JourneySave.scene_of(slot.path, slot.digest)
	if opened.has("scene"):
		get_tree().change_scene_to_node(opened.scene)
		return
	_wait.hide()
	match opened.error:
		"changed":
			_open_shelf(slot.number, SlotsWindow.WORDS.other)
		"gone":
			_open_shelf(0, SlotsWindow.WORDS.gone % slot.number)
		_:
			slots.refuse(slot, JourneySlots.refusal(opened))
