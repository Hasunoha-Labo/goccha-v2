extends Control
## A question over the screen: what is at stake, and the answers one under the other. Up and down
## choose, Enter answers, Esc gives the last answer, which leaves everything as it was. The answer
## comes with what was asked about, whatever the screen has turned to since, and a question goes
## unanswered when the screen that asked it does.

const PressOrder := preload("res://explore/ui/press_order.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const WIDTH := 520.0

signal answered(what: String, about: Variant)

var _panel: PanelContainer
var _buttons: Array[Button] = []
var _at := 0
var _about: Variant


func _init() -> void:
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	_panel = Widgets.modal_stele(self, WIDTH, 0.55)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and visible and not is_visible_in_tree():
		hide()


## `rows` are [caption, text] or [caption, text, colour], `answers` [what, text]. `first` is the
## answer Enter alone gives, shown in brass unless it is the last one. `about` comes back with it.
func ask(title: String, rows: Array, answers: Array, first: int, about: Variant) -> void:
	_about = about
	UiStyle.clear_children(_panel)
	_buttons.clear()
	var lines := UiStyle.vbox(_panel, 10)
	lines.add_child(Widgets.banner(title))
	for row: Array in rows:
		_row(lines, row[0], row[1], row[2] if row.size() > 2 else UiStyle.PARCHMENT)
	for i in answers.size():
		var last := i == answers.size() - 1
		var key: Variant = &"ui_cancel" if last else ""
		var button := Widgets.keycap_slab_button(answers[i][1], key,
				"cta_brass" if i == first and not last else "slab_stone", answer.bind(answers[i][0]), 38.0)
		button.name = answers[i][0].capitalize()
		button.gui_input.connect(_pointed.bind(i))
		lines.add_child(button)
		_buttons.append(button)
		button.set_meta("what", answers[i][0])
	_mark(first)
	show()


static func _row(parent: Control, caption: String, text: String, colour: Color) -> void:
	var row := UiStyle.hbox(parent, 12)
	var head := UiStyle.label(caption, UiStyle.HARVEST, 13, true)
	head.custom_minimum_size.x = 92.0
	head.size_flags_vertical = SIZE_SHRINK_BEGIN
	row.add_child(head)
	var value := UiStyle.label(text, colour, 14)
	value.size_flags_horizontal = SIZE_EXPAND_FILL
	value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value)


func _mark(which: int) -> void:
	_at = clampi(which, 0, _buttons.size() - 1)
	ring(_buttons, _at)


## Draws the ring round the button Enter presses, and round no other.
static func ring(buttons: Array[Button], at: int) -> void:
	for i in buttons.size():
		var line := buttons[i].get_node_or_null("Ring")
		if line == null:
			line = Panel.new()
			line.name = "Ring"
			line.mouse_filter = MOUSE_FILTER_IGNORE
			line.add_theme_stylebox_override("panel", UiStyle.box(Color.TRANSPARENT, UiStyle.WHEAT, 2))
			UiStyle.fill_parent(line, -3.0)
			buttons[i].add_child(line)
		line.visible = i == at


## Only a pointer that moves chooses: one that lies where an answer appears must not make it Enter's.
func _pointed(event: InputEvent, which: int) -> void:
	if event is InputEventMouseMotion and which != _at:
		_mark(which)


func answer(what: String) -> void:
	hide()
	answered.emit(what, _about)


func key(event: InputEventKey) -> void:
	use(PressOrder.meant(event))


func use(given: Array) -> void:
	if &"ui_up" in given:
		_mark(_at - 1)
	elif &"ui_down" in given:
		_mark(_at + 1)
	elif &"ui_accept" in given:
		answer(_buttons[_at].get_meta("what"))
	elif &"ui_cancel" in given:
		answer(_buttons[-1].get_meta("what"))
