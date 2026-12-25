extends Control
## The window with the map of the land the character knows, a small model in a tray. It opens on the
## character and goes along with them until the map is dragged. A press on a way whose other end they
## have seen too shows the floor behind it, as they remember it. North is up. Time runs on behind it, as
## behind the open bag. It decides nothing: what may be on it is chart_land.gd's, chart_marks.gd's
## and the port's to say.

const Actions := preload("res://explore/ui/actions.gd")
const Land := preload("res://explore/chart/chart_land.gd")
const Floor := preload("res://explore/chart/chart_floor.gd")
const Marks := preload("res://explore/chart/chart_marks.gd")
const Widgets := preload("res://explore/ui/wave2_widgets.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
const Model := preload("res://explore/chart/chart_model.gd")
const Tray := preload("res://explore/chart/chart_tray.gd")
const ACTION := &"chart"
## Pixels to a cell in the middle of the tray, from the widest view to the closest.
const SCALES: Array[float] = [2.5, 5.0, 10.0, 20.0]
## No floor opens wider than this. One of which less is known opens closer.
const OPENS_AT := 1
## What stays free around all that is known of a floor where it opens, for the names and hints there.
const FREE := Vector2(40.0, 52.0)
## Room round the window, and between it and what else is on the screen.
const EDGE := 12.0
## Beside the status panel only as long as the window keeps this width.
const LEAST_WIDTH := 640.0
## How far a press may slip and still be none that drags [px].
const SLIP := 4.0
## The world behind the tray is dimmed by so much, and the tray's own shade on it.
const DIM := Color(0.05, 0.04, 0.05, 0.34)
const WOOD := [Color("5a3a24"), Color("2a1a10"), Color("f6e3b8")]
const BRASS := [Color("d9a441"), Color("4a2c10"), Color("2b1708")]
const BRASS_LIT := Color("f2c768")

## A pad button closed the map, which ends a pending save or load.
signal keyed

## The actions whose keys do under the window what they always do (press_order.gd). It takes every
## other key, so that none acts on a world the player does not see.
var passing: Array = Actions.BESIDE.filter(func(action: StringName) -> bool: return action != &"explore_aim")
## Of the floor the character is on.
var land := Land.new()
## The other floor that is shown, and its land.
var away: Floor
var _away_land: Land
## The step of SCALES the map is drawn at: what is known of the floor fits, until the player zooms.
var step := OPENS_AT
var _zoomed := false
## The figure is yet to put on what the character wears.
var _dresses := false
## The floor is yet to be fitted, once the window has its size.
var _opens := false
## The cell in the middle of the map, once it was dragged away from the character.
var middle := Vector2.ZERO
var follows := true
var marks: Array[Marks.Mark] = []
var _places: Array[Marks.Place] = []
## Where those of them lead that lead anywhere, by their numbers, as floor_beyond() tells it.
var _ways := {}
## How many storeys below ground the floor shown is known to lie, 0 where that is not known.
var _depth := 0
var _hero := Vector2.ZERO
var _facing := 0.0
var _port: RefCounted
## What the marks were last laid out for.
var _laid := []
## All that the window takes, in which everything lies.
var _paper := Panel.new()
var _picture := Model.new()
var _over := Control.new()
var _back: Button
var _close: Button
var _hints: PanelContainer
## Beside them while a mark on the map leads to another floor.
var _way_hint: PanelContainer
var _north := Label.new()
var _name := PanelContainer.new()
var _name_text := Label.new()
## Which floor it is.
var _title := PanelContainer.new()
var _title_text := Label.new()
var _dragging := false
## The way under the pointer.
var _pointed: Marks.Mark
var _pressed_at := Vector2.INF
var _pointer := Vector2.INF


func _init() -> void:
	name = "Chart"
	theme = UiStyle.build_theme()
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	draw.connect(func() -> void: draw_rect(Rect2(Vector2.ZERO, size), DIM))
	_paper.name = "Paper"
	_paper.clip_contents = true
	_paper.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	# A wheel over the map would else go on to the camera.
	_paper.mouse_force_pass_scroll_events = false
	_paper.gui_input.connect(_on_paper)
	_paper.mouse_exited.connect(func() -> void: _pointer = Vector2.INF)
	_paper.draw.connect(_draw_shade)
	add_child(_paper)
	_over.name = "Marks"
	_over.mouse_filter = MOUSE_FILTER_IGNORE
	_over.draw.connect(_draw_plates)
	_paper.add_child(_picture)
	_paper.add_child(_over)
	_over.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_north.name = "North"
	_north.text = "N"
	_north.mouse_filter = MOUSE_FILTER_IGNORE
	_north.add_theme_font_override("font", UiStyle.bold_font())
	_north.add_theme_font_size_override("font_size", 20)
	_north.add_theme_color_override("font_color", Color("f3d9a0"))
	# High land may lie behind it.
	_north.add_theme_color_override("font_outline_color", WOOD[1])
	_north.add_theme_constant_override("outline_size", 6)
	_paper.add_child(_north)
	_close = Widgets.voxel_close_button(close, Vector2(24, 26), [ACTION])
	_paper.add_child(_close)
	_back = Widgets.keycap_slab_button("現在地へ", "", "slab_stone", go_back, 32.0)
	_back.name = "Back"
	_paper.add_child(_back)
	_hints = Widgets.key_hint_bar([[&"journey_menu", "閉じる"], ["ホイール", "拡大/縮小"], ["ドラッグ", "動かす"]])
	_hints.name = "KeyHints"
	_way_hint = Widgets.key_hint_bar([["クリック", "この先の階"]])
	_way_hint.name = "WayHint"
	for bar in [_hints, _way_hint]:
		bar.mouse_filter = MOUSE_FILTER_IGNORE
		_paper.add_child(bar)
	_name.name = "PlaceName"
	_title.name = "FloorName"
	for slip: Array in [[_title, _title_text, 15], [_name, _name_text, 14]]:
		slip[0].mouse_filter = MOUSE_FILTER_IGNORE
		slip[0].add_theme_stylebox_override("panel", UiStyle.box(WOOD[0], WOOD[1], 2, 0, 6))
		slip[1].add_theme_color_override("font_color", WOOD[2])
		slip[1].add_theme_font_override("font", UiStyle.bold_font())
		slip[1].add_theme_font_size_override("font_size", slip[2])
		slip[0].add_child(slip[1])
		_paper.add_child(slip[0])
	hide()


func open() -> void:
	go_back()
	_opens = not _zoomed
	_laid = []
	_dresses = true
	show()


func close() -> void:
	hide()
	_dragging = false
	_pointer = Vector2.INF


## To where the character is.
func go_back() -> void:
	if away != null:
		_turn_to(null)
	follows = true


## Shows the floor behind the way at `place`, from its other end.
func go_through(place: Marks.Place) -> void:
	if not _ways.has(place.id):
		return
	var beyond: Dictionary = _ways[place.id]
	_turn_to(null if beyond.floor == _port.floor_number() else Floor.new(_port, beyond.floor))
	follows = false
	middle = Vector2(beyond.at) / GocchaExplore.UNITS_PER_TILE


func _turn_to(other: Floor) -> void:
	away = other
	_opens = true
	_zoomed = false
	_away_land = null
	_laid = []
	_pointer = Vector2.INF
	if away != null:
		_away_land = Land.new()
		_away_land.begin(away.area_size())
		_away_land.make(away)
		_places = Marks.places(away.snapshot, away.objects, _away_land)


func _shown_land() -> Land:
	return _away_land if away != null else land


static func _closes_pad(event: InputEvent) -> bool:
	return not event is InputEventKey and not event is InputEventMouse and event.is_action("ui_cancel")


## Whether the open window takes the press `event`, which then tells the character nothing.
func takes(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		return visible and _paper.get_global_rect().has_point(event.position)
	return visible and (_closes_pad(event) or event is InputEventKey
			and not passing.any(func(action: StringName) -> bool: return event.is_action(action)))


## Another floor, or the same after hours away: nothing of it is known until observed again.
func change_floor(port: RefCounted) -> void:
	land.begin(port.area_size())
	_turn_to(null)
	follows = true


## Called once per observation, with what of the land changed in it. The window begins to
## the right of `corner`, the status panel's, or below it where the screen is narrow, and ends above `bottom`.
func refresh(port: RefCounted, changed: Dictionary, corner: Vector2, bottom: float) -> void:
	land.learn(changed)
	_port = port
	if not visible:
		return
	_lay_window(corner, bottom)
	_hero = Vector2(port.snapshot.player.position) / GocchaExplore.UNITS_PER_TILE
	if away == null:
		land.make(port)
		_places = Marks.places(port.snapshot, port.objects, land)
	if _opens:
		_opens = false
		_fit()
	_facing = port.snapshot.player.facing
	if _dresses:
		_dresses = false
		_picture.dress(port)
	_show()


## As close as all that is known of the floor fits, on land around the character or else around itself. Where
## it does not fit the map stays where it is.
func _fit() -> void:
	var known := Rect2(_shown_land().bounds)
	var wide := known.size
	if follows and not land.below:
		wide = (known.end - _hero).max(_hero - known.position) * 2.0
	var room := _picture.tray.room.size * Tray.UNIT
	step = fitting(wide, room)
	if not follows and _fits(wide, step, room):
		middle = known.get_center()


## Where the map lies as long as it goes along with the character: they are in its middle, but on a floor
## below ground it goes no further than what is known of that, all of which it shows where it fits.
func _beside_hero() -> Vector2:
	return kept_in(_hero, Rect2(land.bounds), (_picture.tray.room.size * Tray.UNIT * 0.5 - FREE) / SCALES[step]) if land.below else _hero


## The point nearest to `at` from which `half` a view each way shows nothing beyond `known`, or its middle where it is smaller.
static func kept_in(at: Vector2, known: Rect2, half: Vector2) -> Vector2:
	var low := known.position + half
	var high := known.end - half
	return Vector2(known.get_center().x if low.x > high.x else clampf(at.x, low.x, high.x),
			known.get_center().y if low.y > high.y else clampf(at.y, low.y, high.y))


## The closest step at which so many cells fit into `room` pixels, but none wider than OPENS_AT.
static func fitting(wide: Vector2, room: Vector2) -> int:
	for closer in range(SCALES.size() - 1, OPENS_AT, -1):
		if _fits(wide, closer, room):
			return closer
	return OPENS_AT


static func _fits(wide: Vector2, at: int, room: Vector2) -> bool:
	var drawn := wide * SCALES[at] + FREE * 2.0
	return drawn.x <= room.x and drawn.y <= room.y


## The point of the land, in cells, that is seen at a pixel of the map.
func cell_at(pixel: Vector2) -> Vector2:
	return _picture.tray.under(pixel)


func _show() -> void:
	_back.visible = not follows
	if follows:
		middle = _beside_hero()
	var ground := _shown_land()
	_picture.show_land(ground, middle, SCALES[step] / Tray.UNIT, _hero if away == null else Vector2.INF, _facing)
	var now := [ground, ground.version, middle, step, _paper.size, _hero if away == null else Vector2.INF]
	var same := _laid.size() == now.size() + 1 and _same(_laid.back())
	if not same:
		_find_ways()
		_tell_floor()
	if not same or now != _laid.slice(0, -1):
		_laid = now + [_places]
		var taken: Array[Rect2] = []
		for part: Control in [_title, _north, _close, _back, _hints, _way_hint]:
			taken.append(part.get_rect())
		taken.append(_picture.hero_rect())
		marks = Marks.lay(_places, _picture.tray, _ways, taken)
		_picture.stand(marks)
		_over.queue_redraw()
	_way_hint.visible = _hints.visible and _way_hint.position.x + _way_hint.size.x < _back.position.x \
			and marks.any(func(mark: Marks.Mark) -> bool: return mark.leads)
	_tell_name()


func _find_ways() -> void:
	_ways = {}
	var number: int = away.number if away != null else _port.floor_number()
	_depth = Floor.depth(_port, number)
	for place in _places:
		var beyond: Dictionary = _port.floor_beyond(number, place.id) if place.id > 0 else {}
		if not beyond.is_empty():
			beyond.above = place.kind == "out" or place.kind == "up" and _depth == 1
			_ways[place.id] = beyond


## Which floor it is, by the storeys that are known to lie above it.
func _tell_floor() -> void:
	var place: String = away.place if away != null else _port.stairs.place
	_title_text.text = "%s 地下%s" % [Marks.KINDS[place], "%d階" % _depth if _depth > 0 else ""] if place != "" else "地上"
	_title.size = _title.get_combined_minimum_size()


func _same(before: Array[Marks.Place]) -> bool:
	if before.size() != _places.size():
		return false
	for i in before.size():
		if not before[i].same(_places[i]):
			return false
	return true


func _lay_window(corner: Vector2, bottom: float) -> void:
	var from := Vector2(corner.x, EDGE)
	if size.x - corner.x - EDGE < LEAST_WIDTH:
		from = Vector2(EDGE, corner.y)
	var room := Rect2(from, Vector2(size.x - EDGE, bottom) - from)
	if Rect2(_paper.position, _paper.size) != room:
		UiStyle.place(_paper, room)
		_paper.queue_redraw()
	_picture.lay(room.size)
	var tray := _picture.tray
	var a := tray.room.position
	var d := tray.room.end
	var back_rim := tray.point(Vector3(0.0, Tray.TOP, a.y - Tray.RIM * 0.5))
	var front_rim := tray.point(Vector3(0.0, Tray.TOP, d.y + Tray.RIM * 0.5))
	_north.size = _north.get_combined_minimum_size()
	_north.position = (back_rim - _north.size * 0.5).round()
	_close.position = (tray.point(Vector3(d.x + Tray.RIM * 0.5, Tray.KNOB, a.y - Tray.RIM * 0.5)) - _close.size * 0.5).round().clamp(Vector2.ZERO, _paper.size - _close.size)
	_title.size = _title.get_combined_minimum_size()
	_title.position = Vector2(tray.point(Vector3(a.x, Tray.TOP, a.y - Tray.RIM * 0.5)).x + 14.0, back_rim.y - _title.size.y * 0.5).round().max(Vector2.ZERO)
	_back.size = _back.get_combined_minimum_size()
	_back.position = Vector2(tray.point(Vector3(d.x, Tray.TOP, d.y + Tray.RIM * 0.5)).x - _back.size.x - 14.0, front_rim.y - _back.size.y * 0.5).round()
	_hints.size = _hints.get_combined_minimum_size()
	_hints.position = Vector2(tray.point(Vector3(a.x, Tray.TOP, d.y + Tray.RIM * 0.5)).x + 14.0, front_rim.y - _hints.size.y * 0.5).round()
	_way_hint.size = _way_hint.get_combined_minimum_size()
	_way_hint.position = _hints.position + Vector2(_hints.size.x + 6.0, 0.0)
	_hints.visible = _hints.position.x + _hints.size.x < _back.position.x


func keeps_keys() -> bool:
	return visible


func use(given: Array) -> bool:
	if not visible or &"ui_cancel" not in given:
		return false
	close()
	return true


func _input(event: InputEvent) -> void:
	if visible and event.is_pressed() and _closes_pad(event):
		keyed.emit()
		close()
		get_viewport().set_input_as_handled()


func _on_paper(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if event.pressed:
				_pressed_at = event.position
			elif event.position.distance_to(_pressed_at) < SLIP and _mark_at(event.position) != null:
				go_through(_mark_at(event.position).place)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom(1, event.position)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom(-1, event.position)
	elif event is InputEventMouseMotion:
		_pointer = event.position
		_dragging = _dragging and event.button_mask & MOUSE_BUTTON_MASK_LEFT != 0
		if _dragging and event.relative != Vector2.ZERO:
			follows = false
			# What was taken hold of stays under the pointer.
			_look_at(middle + cell_at(event.position - event.relative) - cell_at(event.position))
	_paper.accept_event()


## One step closer or wider. The land under the pointer stays there, but on the character's own
## place the map goes on along with them.
func zoom(by: int, at: Vector2) -> void:
	var next := clampi(step + by, 0, SCALES.size() - 1)
	if next == step:
		return
	if follows:
		step = next
		_zoomed = true
		_show()
		return
	var off := (cell_at(at) - middle) * SCALES[step]
	var under := middle + off / SCALES[step]
	step = next
	_zoomed = true
	_look_at(under - off / SCALES[step])


## No further than land is on the map: where the floor itself ends is not known.
func _look_at(cell: Vector2) -> void:
	var known := Rect2(_shown_land().bounds)
	middle = cell.clamp(known.position, known.end)
	_show()


func _mark_at(point: Vector2) -> Marks.Mark:
	for mark in marks:
		if mark.plate.has_point(point):
			return mark
	for leads: bool in [true, false]:
		for mark in marks:
			if mark.leads == leads and mark.has_point(point):
				return mark
	return null


## A plate tells its name already.
func _tell_name() -> void:
	var under := _mark_at(_pointer)
	var points := under if under != null and under.leads and not _dragging else null
	if points != _pointed:
		_pointed = points
		_over.queue_redraw()
	_paper.mouse_default_cursor_shape = CURSOR_POINTING_HAND if points != null else CURSOR_ARROW
	_name.visible = under != null and not under.plate.has_area() and not _dragging
	if _name.visible:
		_name_text.text = Marks.KINDS[under.place.kind]
		_name.size = _name.get_combined_minimum_size()
		var at := Vector2(under.rect.get_center().x - _name.size.x * 0.5, under.rect.position.y - _name.size.y - 4.0)
		if at.y < 0.0:
			at.y = under.rect.end.y + 4.0
		_name.position = at.clamp(Vector2.ZERO, _paper.size - _name.size).round()


## The shade the tray throws on the world behind it.
func _draw_shade() -> void:
	var tray := _picture.tray
	if tray.picture == Vector2.ZERO:
		return
	var outer := tray.room.grow(Tray.CORNER)
	for i in 7:
		var under := PackedVector2Array()
		for corner: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]:
			var at := outer.position + outer.size * corner
			under.append(tray.point(Vector3(at.x, Tray.FOOT, at.y)) + (corner * 2.0 - Vector2.ONE) * (2.0 + i * 3.0) + Vector2(4.0, 10.0))
		_paper.draw_colored_polygon(under, Color(0.0, 0.0, 0.0, 0.075))


## Plates of wood, and of brass with a tip up or down where a press leads to another floor.
func _draw_plates() -> void:
	var font := UiStyle.bold_font()
	for i in range(marks.size() - 1, -1, -1):
		var mark := marks[i]
		var plate := mark.plate
		if not plate.has_area():
			continue
		var tones: Array = BRASS if mark.leads else WOOD
		var face: Color = BRASS_LIT if mark == _pointed else tones[0]
		if mark.size > 0.0 and plate.end.y <= mark.rect.position.y:
			var post := Rect2(mark.rect.get_center().x - 1.5, plate.end.y, 3.0, mark.rect.position.y - plate.end.y + 1.0)
			# Behind the character's pointer.
			if not post.intersects(_picture.hero_rect()):
				_over.draw_rect(post, tones[1])
		_over.draw_rect(plate.grow(1.0), tones[1])
		_over.draw_rect(plate.grow(-1.0), face)
		_over.draw_rect(Rect2(plate.position + Vector2.ONE, Vector2(plate.size.x - 2.0, 2.0)), face.lightened(0.28))
		_over.draw_rect(Rect2(plate.position + Vector2(1.0, plate.size.y - 3.0), Vector2(plate.size.x - 2.0, 2.0)), face.darkened(0.25))
		var from := plate.position + Marks.PAD
		if mark.leads:
			var up := mark.place.kind in ["up", "out"]
			var tip := Vector2(from.x + 5.0, plate.get_center().y)
			var r := Vector2(6.0, -5.0 if up else 5.0)
			_over.draw_colored_polygon(PackedVector2Array([tip + Vector2(0.0, r.y), tip + Vector2(-r.x, -r.y), tip + Vector2(r.x, -r.y)]), tones[2])
			from.x += Marks.TIP
		var tall := font.get_ascent(mark.letters) + font.get_descent(mark.letters)
		_over.draw_string(font, Vector2(from.x, plate.get_center().y - tall * 0.5 + font.get_ascent(mark.letters)), mark.text, HORIZONTAL_ALIGNMENT_LEFT, -1, mark.letters, tones[2])
