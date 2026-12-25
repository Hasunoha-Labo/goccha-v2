extends Label
## The main viewport's render work, separate from wall time between frames.
## No render timers or per-frame samples while the readout is hidden.
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const PERIOD_USEC := 500_000
const SIDE := 360.0

var _since := 0
var _last := 0
var _frames := PackedInt64Array()


func _ready() -> void:
	name = "FrameMeter"
	mouse_filter = MOUSE_FILTER_IGNORE
	horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_theme_font_override("font", UiStyle.bold_font())
	add_theme_font_size_override("font_size", 13)
	add_theme_color_override("font_color", UiStyle.WHEAT)
	add_theme_stylebox_override("normal", Widgets.frame_box("popup_frame"))
	set_process(false)
	hide()
	resized.connect(_place)
	get_viewport().size_changed.connect(_place)
	_place()


func _place() -> void:
	var width := get_viewport_rect().size.x
	# In the middle where both sides leave it room: the status panel on the left, and on the right the
	# clock with the prompt beside it. In a narrower window below the status panel, the compass and the prompt under it.
	position = Vector2(roundf((width - size.x) * 0.5), 10) if width >= size.x + 2.0 * SIDE else Vector2(12, 296)


func enable(on: bool) -> void:
	if visible == on:
		return
	visible = on
	set_process(on)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)
	_restart()


func _exit_tree() -> void:
	if visible:
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), false)


func _restart() -> void:
	_frames.clear()
	_since = Time.get_ticks_usec()
	_last = _since
	text = "計測中…"


func _notification(what: int) -> void:
	if what == NOTIFICATION_UNPAUSED and visible and is_node_ready():
		_restart()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	_frames.append(now - _last)
	_last = now
	if now - _since < PERIOD_USEC:
		return
	_frames.sort()
	var fps := _frames.size() * 1_000_000.0 / (now - _since)
	var p95 := _frames[ceili(0.95 * _frames.size()) - 1] / 1000.0
	var viewport := get_viewport().get_viewport_rid()
	var cpu := RenderingServer.viewport_get_measured_render_time_cpu(viewport)
	var gpu := RenderingServer.viewport_get_measured_render_time_gpu(viewport)
	var calls := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	var memory := Performance.get_monitor(Performance.MEMORY_STATIC)
	text = "%.0f FPS   p95 %.1f ms   描画 %d 回   メモリ %s\n描画 CPU %s    GPU %s" % [
		fps, p95, calls, "%.0f MiB" % (memory / 1048576.0) if memory > 0 else "—", _ms(cpu), _ms(gpu)]
	reset_size()
	_frames.clear()
	_since = now


static func _ms(value: float) -> String:
	return "%.2f ms" % value if value > 0.0 else "—"
