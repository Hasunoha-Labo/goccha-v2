extends PanelContainer
## The hover card of v1's hud_inspection.gd (goccha ba6af630), for text: after a short
## hold over a watched control it shows a title and a description in the popup frame, next to
## the pointer and inside the view. Item cards stay with the inventory, which may reuse this
## frame and the same watch calls. The card never takes the mouse, so it cannot swallow a
## click meant for the world or for the window under it.

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const STAT_DELAY_MS := 500
const TEXT_META := &"inspection_text"
const WATCH_META := &"inspection_watched"
const MARGIN := 12.0

var _body: VBoxContainer
var _source: Control
var _deadline := 0
var _pending: Array = []


func _init() -> void:
	name = "InspectionCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(264, 0)
	z_index = 8
	theme = UiStyle.build_theme()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_theme_stylebox_override("panel", Widgets.frame_box("popup_frame"))
	_body = UiStyle.vbox(self, 3)
	visible = false


## Shows `title` and `description` while the pointer rests on `control`. Calling it again
## with new text updates a card that is already open at once.
func watch_text(control: Control, title: String, description: String, delay_ms: int = STAT_DELAY_MS) -> void:
	var content := [title, description, delay_ms]
	var changed: bool = control.get_meta(TEXT_META, []) != content
	control.set_meta(TEXT_META, content)
	if control.mouse_filter == Control.MOUSE_FILTER_IGNORE:
		control.mouse_filter = Control.MOUSE_FILTER_PASS
	if not control.has_meta(WATCH_META):
		control.set_meta(WATCH_META, true)
		UiStyle.wire(control.mouse_entered, _queue.bind(control))
		UiStyle.wire(control.mouse_exited, _leave.bind(control))
		UiStyle.wire(control.tree_exiting, _leave.bind(control))
	elif changed and _source == control:
		_queue(control, not visible)


func hide_card() -> void:
	_source = null
	_pending = []
	visible = false


## Keep the hover while another card has priority. No new mouse_entered
## arrives if the player dismisses that card without moving the pointer.
func defer_card() -> void:
	if _source != null:
		_queue(_source)


func source() -> Control:
	return _source


func _queue(control: Control, delayed: bool = true) -> void:
	var text: Array = control.get_meta(TEXT_META, [])
	if text.is_empty():
		_leave(control)
		return
	_source = control
	_pending = text
	_deadline = Time.get_ticks_msec() + (int(text[2]) if delayed else 0)
	if not delayed:
		_show()
	else:
		visible = false


func _leave(control: Control) -> void:
	if _source == control:
		hide_card()


func _process(_delta: float) -> void:
	if _source != null and not _source.is_visible_in_tree():
		hide_card()
	if _source != null and not _pending.is_empty() and Time.get_ticks_msec() >= _deadline:
		_show()
	if visible:
		_layout(get_viewport_rect().size, get_viewport().get_mouse_position())


func _show() -> void:
	UiStyle.clear_children(_body)
	_body.add_child(_label(_pending[0], UiStyle.WHEAT, 14, true))
	_body.add_child(_label(_pending[1], UiStyle.PARCHMENT_DIM))
	_pending = []
	visible = true


func _label(text: String, color: Color, font_size: int = 12, bold: bool = false) -> Label:
	var node := UiStyle.label(text, color, font_size, bold)
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.custom_minimum_size = Vector2(240, 0)
	return node


func _layout(view: Vector2, mouse: Vector2) -> void:
	var card := get_combined_minimum_size()
	var pos := mouse + Vector2(22, 22)
	if pos.x + card.x > view.x - MARGIN:
		pos.x = mouse.x - card.x - 16
	if pos.y + card.y > view.y - MARGIN:
		pos.y = mouse.y - card.y - 16
	var margin := Vector2(MARGIN, MARGIN)
	size = card
	position = pos.clamp(margin, (view - card - margin).max(margin)).floor()
