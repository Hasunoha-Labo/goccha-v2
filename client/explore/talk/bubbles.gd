extends Control
## The calls of the people who have something to say, one bubble beside each head. A bubble is flat to
## the screen and made of cells the size of the figures' blocks, laid from the tail outwards. It is
## drawn over the whole picture of the world and under every window, so nothing in the world hides it:
## it stands only for people the observation shows as seen, which is told already.
##
## A bubble lies wholly on the screen and covers no other and none of what is `taken`: up right of the
## head, or the first other place that does. It keeps its place while that holds. One that finds no
## place waits.

const Ui := preload("res://explore/ui/ui_style.gd")
## Cells in a metre, as in the figures.
const CELLS := 32.0
const ROWS := 9
## How far each row stands in at both ends.
const CUTS: Array[int] = [4, 2, 1, 0, 0, 0, 1, 2, 4]
## Between the tail's tip and the first row, and the tail itself, for a bubble up right of a head:
## right and up from the first cell of the lowest row.
const RISE := 3.5
## From the middle of the head to where the tail begins [cells].
const REACH := 5.5
const LIFT := 6.9
const TAIL: Array[Vector2i] = [Vector2i(3, -1), Vector2i(4, -1), Vector2i(5, -1), Vector2i(2, -2), Vector2i(3, -2), Vector2i(1, -3)]
## The least of the lowest row that stays to each side of the tail when a bubble is moved along it.
const HOLD := 9
## Height of the letters, and kept free at both ends together [cells].
const LETTERS := 4.8
const ENDS := 8
## Letters smaller than this cannot be read, so from far off the cells stay this large [px].
const LEAST_LETTERS := 12.0
## Kept to the edge of the screen and to one another [px].
const MARGIN := 8.0
const COMES := 0.3
const GOES := 0.15
## The stretch over which a cell comes out of the tail [cells].
const SPREAD := 14.4
const INK := Color(0.05, 0.034, 0.02, 0.83)
const GRAIN := 0.55
const WORDS := Color("e6e3d8")

## {id, words, at: the head on screen, cell: the size of a cell there [px]}, the nearest first.
var _callers: Array[Dictionary] = []
## By id: {words, wide, on, off, place, anchor, cell}. `place` is {side, up, slide} once it has one.
var _shown: Dictionary[int, Dictionary] = {}


func _init() -> void:
	name = "Bubbles"
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)


## Once a frame. Whoever is no longer among the callers is gone at once unless `ending`, while a talk
## begins and all calls end.
func refresh(callers: Array[Dictionary], taken: Array[Rect2], ending: bool, delta: float) -> void:
	_callers = callers
	var present := {}
	for caller in callers:
		present[caller.id] = true
		var bubble: Dictionary = _shown.get(caller.id, {})
		if bubble.is_empty() or bubble.words != caller.words:
			if ending:
				continue
			bubble = {"words": caller.words, "wide": width(caller.words), "on": 0.0, "off": 0.0, "place": {}}
			_shown[caller.id] = bubble
		bubble.at = caller.at
		bubble.cell = caller.cell
		if ending:
			bubble.off += delta / GOES
		elif bubble.off > 0.0:
			bubble.off = 0.0
			bubble.on = 0.0
	for id: int in _shown.keys():
		if not present.has(id) or _shown[id].off >= 1.0:
			_shown.erase(id)
	var order: Array[Dictionary] = []
	for caller in callers:
		if _shown.has(caller.id):
			order.append(_shown[caller.id])
	settle(order, get_rect(), taken)
	for bubble in order:
		bubble.on = minf(bubble.on + delta / COMES, 1.0) if not bubble.place.is_empty() else 0.0
	queue_redraw()


## Where each bubble is drawn now, by the caller's id.
func places() -> Dictionary[int, Rect2]:
	var found: Dictionary[int, Rect2] = {}
	for id in _shown:
		if not _shown[id].place.is_empty():
			found[id] = body(_shown[id], _shown[id].place).merge(tail(_shown[id], _shown[id].place))
	return found


## Cells across for `words`.
static func width(words: String) -> int:
	var font := Ui.bold_font()
	return ceili(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, 72).x / 72.0 * LETTERS) + ENDS


## Gives each of `bubbles` its place, those that have one first.
static func settle(bubbles: Array[Dictionary], screen: Rect2, taken: Array[Rect2]) -> void:
	var room := screen.grow(-MARGIN)
	var full := taken.duplicate()
	var waiting: Array[Dictionary] = []
	for bubble in bubbles:
		bubble.cell = minf(maxf(bubble.cell, LEAST_LETTERS / LETTERS), room.size.x / (bubble.wide + 1))
		if bubble.place.is_empty() or not _take(bubble, _again(bubble, room), room, full):
			waiting.append(bubble)
	for bubble in waiting:
		var had: Dictionary = bubble.place
		bubble.place = {}
		for up: bool in [true, false]:
			for side: int in [1, -1]:
				if bubble.place.is_empty():
					_take(bubble, {"side": side, "up": up, "slide": 0}, room, full)
			for side: int in [1, -1]:
				if bubble.place.is_empty():
					_take(bubble, _slid(bubble, side, up, room), room, full)
		if not had.is_empty() and not bubble.place.is_empty():
			# It is laid anew on the other side.
			bubble.on = 0.0


static func _again(bubble: Dictionary, room: Rect2) -> Dictionary:
	var place: Dictionary = bubble.place
	return place if place.slide == 0 else _slid(bubble, place.side, place.up, room)


## Moved along its tail by as little as brings it onto the screen.
static func _slid(bubble: Dictionary, side: int, up: bool, room: Rect2) -> Dictionary:
	var place := {"side": side, "up": up, "slide": 0}
	var lies := body(bubble, place)
	var over := lies.end.x - room.end.x if side > 0 else room.position.x - lies.position.x
	place.slide = clampi(ceili(over / bubble.cell), 0, bubble.wide - HOLD - 1)
	return place


static func _take(bubble: Dictionary, place: Dictionary, room: Rect2, full: Array[Rect2]) -> bool:
	var lies := body(bubble, place)
	var whole := lies.merge(tail(bubble, place))
	if not room.encloses(whole) or full.any(func(other: Rect2) -> bool: return other.intersects(lies.grow(MARGIN * 0.5))):
		return false
	bubble.place = place
	full.append(lies)
	return true


## The middle of the cell (x, y), counted from the first of the lowest row.
static func _cell_at(bubble: Dictionary, place: Dictionary, x: float, y: float) -> Vector2:
	return bubble.at + Vector2(place.side * (REACH + x - 0.5), (-1.0 if place.up else 1.0) * (LIFT + y + RISE)) * bubble.cell


static func body(bubble: Dictionary, place: Dictionary) -> Rect2:
	var a := _cell_at(bubble, place, -0.5 - place.slide, -0.5)
	return Rect2(a, Vector2.ZERO).expand(_cell_at(bubble, place, bubble.wide - 0.5 - place.slide, ROWS - 0.5))


static func tail(bubble: Dictionary, place: Dictionary) -> Rect2:
	return Rect2(_cell_at(bubble, place, 0.5, -3.5), Vector2.ZERO).expand(_cell_at(bubble, place, 5.5, -0.5))


func _draw() -> void:
	for id in _shown:
		var bubble := _shown[id]
		if not bubble.place.is_empty() and bubble.on > 0.0:
			_draw_one(bubble)


func _draw_one(bubble: Dictionary) -> void:
	var laid: float = bubble.on * (1.0 - bubble.off)
	var reach: float = laid * (bubble.wide + SPREAD)
	var place: Dictionary = bubble.place
	var tip := _cell_at(bubble, place, 0.5, -RISE)
	for y in ROWS:
		for x in range(CUTS[y], bubble.wide - CUTS[y]):
			_draw_cell(bubble, tip, x - place.slide, y, reach)
	for at in TAIL:
		_draw_cell(bubble, tip, at.x, at.y, reach)
	var ink := WORDS
	ink.a = smoothstep(0.55, 1.0, bubble.on) * (1.0 - smoothstep(0.0, 0.4, bubble.off))
	if ink.a <= 0.0:
		return
	var font := Ui.bold_font()
	var size := maxi(roundi(LETTERS * bubble.cell), 1)
	var lies := body(bubble, place)
	# The size is a whole number; the words keep the room they were measured for.
	var fit: float = LETTERS * bubble.cell / size
	var wide := font.get_string_size(bubble.words, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x * fit
	var middle := (font.get_ascent(size) - font.get_descent(size)) * fit * 0.5
	draw_set_transform((lies.get_center() + Vector2(-wide * 0.5, middle)).round(), 0.0, Vector2.ONE * fit)
	draw_string(font, Vector2.ZERO, bubble.words, HORIZONTAL_ALIGNMENT_LEFT, -1, size, ink)
	draw_set_transform(Vector2.ZERO)


func _draw_cell(bubble: Dictionary, tip: Vector2, x: int, y: int, reach: float) -> void:
	var home := _cell_at(bubble, bubble.place, x, y)
	var t := clampf((reach - (home - tip).length() / bubble.cell) / SPREAD, 0.0, 1.0)
	if t <= 0.0:
		return
	t = 1.0 - (1.0 - t) * (1.0 - t)
	var side: float = bubble.cell * t
	var grain := 1.0 + GRAIN * ((hash(Vector2i(x + bubble.place.slide, y)) % 1000) / 500.0 - 1.0)
	draw_rect(Rect2(tip.lerp(home, lerpf(0.8, 1.0, t)) - Vector2.ONE * side * 0.5, Vector2.ONE * side),
			Color(INK.r * grain, INK.g * grain, INK.b * grain, INK.a))
