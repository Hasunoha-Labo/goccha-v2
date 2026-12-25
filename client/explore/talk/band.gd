extends Control
## The words of the talk under way, in a dark band along the bottom: who speaks above its left end, what
## they say letter by letter, and the replies to the right of it, or above it where the screen is
## narrow.

const Ui := preload("res://explore/ui/ui_style.gd")
const Steps := preload("res://explore/talk/steps.gd")
const Talk := preload("res://explore/talk/talk.gd")

const INK := Color(0.05, 0.045, 0.04, 0.66)
const CHOSEN_INK := Color(0.05, 0.045, 0.04, 0.8)
const PALE := Color("f0e2c0")
const STRONG := Color("ffcf6b")
const SIZE := Vector2(600, 124)
const CELL := 4.0
const REPLY_CELL := 3.0
## From the lower edge of the screen to the band, and from its other edges [px].
const BELOW := 54.0
const MARGIN := 24.0
const TEXT_SIZE := 21
const LINE_GAP := 6
## From the band's edges to the words.
const INSIDE := Vector2(64, 28)
const REPLY := Vector2(168, 36)
const REPLY_STEP := 46.0
const REPLY_TEXT := 16
const REPLY_INSIDE := 24.0
## From the band to the replies beside it, and how far above its top they begin.
const BESIDE := 28.0
const ABOVE := 14.0
## Room for the hand that points at the chosen reply.
const HAND := 22.0
## How far a reply slides in.
const SLIDE := 14.0
const NAME_RISE := 26.0

var talk: Talk
## How much of it all shows.
var shown := 0.0
var _plan := {}
var _planned: Array = []
var _who := Ui.label("", PALE, 15, true)
var _words := RichTextLabel.new()
var _more := Ui.label("▼", PALE, 14)
var _hand := Ui.label("▶", PALE, 13)
var _labels: Array[Label] = []
var _page: Variant = null
var _time := 0.0


func _init(shared: Talk) -> void:
	talk = shared
	name = "Band"
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_who.add_theme_constant_override("outline_size", 5)
	_who.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_words.scroll_active = false
	_words.mouse_filter = MOUSE_FILTER_IGNORE
	_words.add_theme_font_override("normal_font", Ui.bold_font())
	_words.add_theme_font_size_override("normal_font_size", TEXT_SIZE)
	_words.add_theme_constant_override("line_separation", LINE_GAP)
	_words.add_theme_color_override("default_color", Color.WHITE)
	_words.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	for part: Control in [_who, _words, _more, _hand]:
		add_child(part)
	hide()


## Once a frame, with how much of it shows. While it goes, it keeps what it last said.
func refresh(amount: float, delta: float) -> void:
	shown = amount
	visible = amount > 0.0
	modulate.a = amount
	_time += delta
	if not talk.active():
		for part: Control in [_more, _hand] + _labels:
			part.hide()
		queue_redraw()
		return
	_settle()
	_who.text = talk.who
	_who.position = _plan.name
	var said: Array = talk.says[talk.page]
	if not is_same(said, _page):
		_page = said
		_words.clear()
		for part: Dictionary in said:
			if part.strong:
				_words.push_color(STRONG)
			_words.add_text(part.text)
			if part.strong:
				_words.pop()
	_words.position = _plan.band.position + INSIDE
	_words.size = Vector2(_plan.band.size.x - 2.0 * INSIDE.x, _plan.band.size.y - INSIDE.y)
	_words.visible_characters = talk.letters()
	_more.visible = talk.is_whole() and not talk.is_last() and int(_time * 2.5) % 2 == 0
	_more.position = Vector2(_plan.band.get_center().x - 7.0, _plan.band.end.y - 2.0)
	_hand.visible = false
	for i in _labels.size():
		var here := _reply_at(i)
		var ready := talk.shown(i)
		_labels[i].show()
		_labels[i].text = talk.replies[i].label
		_labels[i].position = here.position + Vector2(REPLY_INSIDE, 0.0)
		_labels[i].size = here.size - Vector2(REPLY_INSIDE, 0.0)
		_labels[i].modulate.a = ready * (1.0 if talk.replies[i].refusal == "" else 0.4)
		if i == talk.chosen:
			_hand.visible = ready > 0.0
			_hand.modulate.a = ready
			_hand.position = here.position + Vector2(-HAND + 2.0, 8.0)
	queue_redraw()


## The reply under `at`, by its place, or -1.
func reply_under(at: Vector2) -> int:
	for i in _labels.size() if talk.active() and talk.can_answer() else 0:
		if _reply_at(i).has_point(at):
			return i
	return -1


## Where everything goes for the talk as it is now: {band, name, replies, clear}. `clear` is the room
## above all of it.
func plan() -> Dictionary:
	_settle()
	return _plan


func _settle() -> void:
	var room := get_viewport_rect().size
	var labels: Array = talk.replies.map(func(reply: Dictionary) -> String: return reply.label)
	var asked := [room, talk.says, labels]
	if asked == _planned:
		return
	_planned = asked
	_plan = lay(room, talk.says.map(Talk.text), labels)
	while _labels.size() > labels.size():
		_labels.pop_back().free()
	while _labels.size() < labels.size():
		var label := Ui.label("", Color.WHITE, REPLY_TEXT, true)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		add_child(label)
		_labels.append(label)


static func lay(room: Vector2, pages: Array, labels: Array) -> Dictionary:
	var font := Ui.bold_font()
	var each := REPLY
	for label: String in labels:
		each.x = maxf(each.x, font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, REPLY_TEXT).x + REPLY_INSIDE * 2.0)
	each.x = minf(ceilf(each.x / REPLY_CELL) * REPLY_CELL, room.x - 2.0 * MARGIN - HAND)
	var column := BESIDE + each.x + SLIDE if not labels.is_empty() else 0.0
	var wide := minf(SIZE.x, floorf((room.x - 2.0 * MARGIN) / CELL) * CELL)
	var beside := wide == SIZE.x and wide + column <= room.x - 2.0 * MARGIN
	var tall := SIZE.y
	for page: String in pages:
		var lines := TextParagraph.new()
		lines.add_string(page, font, TEXT_SIZE)
		# The label breaks a line up to a letter sooner than this measure does.
		lines.width = wide - 2.0 * INSIDE.x - TEXT_SIZE
		var high := lines.get_size().y + LINE_GAP * lines.get_line_count()
		tall = maxf(tall, ceilf((high + INSIDE.y * 1.5) / CELL) * CELL)
	# In the middle, or as far to the left as the replies need.
	var left := (room.x - wide) * 0.5
	if beside:
		left = minf(left, room.x - MARGIN - wide - column)
	var band := Rect2(Vector2(left, room.y - BELOW - tall).round(), Vector2(wide, tall))
	var top := band.position.y - NAME_RISE
	var high := labels.size() * REPLY_STEP
	var first := Vector2(band.end.x + BESIDE, minf(band.position.y - ABOVE, room.y - MARGIN - high)) if beside \
			else Vector2(band.end.x - each.x, top - high)
	var replies: Array[Rect2] = []
	for i in labels.size():
		replies.append(Rect2(first + Vector2(0.0, i * REPLY_STEP), each))
	if not labels.is_empty():
		top = minf(top, first.y)
	return {"band": band, "name": Vector2(band.position.x + 44.0, band.position.y - NAME_RISE), "replies": replies,
			"clear": Rect2(MARGIN, MARGIN, room.x - 2.0 * MARGIN, top - 2.0 * MARGIN)}


func _reply_at(place: int) -> Rect2:
	var here: Rect2 = _plan.replies[place]
	here.position.x += SLIDE * (1.0 - talk.shown(place))
	return here


func _draw() -> void:
	if _plan.is_empty():
		return
	Steps.draw(self, _plan.band, CELL, INK)
	for i in _labels.size() if talk.active() else 0:
		var ready := talk.shown(i)
		if ready > 0.0:
			var picked := i == talk.chosen
			var ink := CHOSEN_INK if picked else INK
			ink.a *= ready
			Steps.draw(self, _reply_at(i), REPLY_CELL, ink, Color(PALE, ready) if picked else Color.TRANSPARENT)
