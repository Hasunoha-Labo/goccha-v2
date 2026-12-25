extends Control
## The clock and the compass in the top right corner, two instruments of one stone: the clock large,
## and the compass over its rim at the lower right, as v1 set its two rings (goccha ba6af630
## src/view/hud_manager.gd _build_location). The clock is a window on a sky of its own: the sun and
## the moon come up on the left over a strip of land, stand high and go down on the right, when the
## world's light says so (daylight.gd). Time and date stand below in small. Nothing here tells of the
## land around, its people or a goal. North goes by the camera, never by the figure: it lies where the
## world's north lies in the picture, also while the world is paused.
##
## Both keep their corner and lie under every window. While a window reaches over them, they are not
## drawn at all, so that never a part looks out from behind one.

const UiStyle := preload("res://explore/ui/ui_style.gd")
const Daylight := preload("res://explore/daylight.gd")
## The pictures are drawn by tools/art/folio/clock.py, all with voxels of four pixels.
const VOXEL := 4.0
const LAND := preload("res://assets/v2/ui/clock_land.png")
const CLOCK_RING := preload("res://assets/v2/ui/clock_ring.png")
const COMPASS_RING := preload("res://assets/v2/ui/compass_ring.png")
const SUN := preload("res://assets/v2/ui/clock_sun.png")
const MOON := preload("res://assets/v2/ui/clock_moon.png")
## Each instrument: its picture's place, the middle of its face and how far out its stone reaches,
## where a click is still its own.
const CLOCK := Rect2(0, 0, 144, 152)
const CLOCK_MIDDLE := Vector2(72, 77)
const CLOCK_ROUND := 72.0
const COMPASS := Rect2(96, 96, 92, 100)
const COMPASS_MIDDLE := Vector2(142, 147)
const COMPASS_ROUND := 46.0
## The room for the line below them.
const LINE := Rect2(0, 196, 188, 18)
const MARGIN := 12.0
const INK := Color("0e0a08")
## The clock's sky under each of daylight.gd's looks: high up, low over the land, and how the land
## itself is lit.
const SKIES := {
	"night": [Color8(22, 28, 56), Color8(44, 56, 100), Color(0.36, 0.42, 0.62)],
	"dawn": [Color8(98, 112, 172), Color8(246, 170, 112), Color(0.74, 0.70, 0.76)],
	"morning": [Color8(108, 168, 224), Color8(192, 218, 232), Color(1.0, 1.0, 1.0)],
	"noon": [Color8(96, 162, 226), Color8(156, 206, 242), Color(1.0, 1.0, 1.0)],
	"evening": [Color8(116, 146, 204), Color8(246, 190, 112), Color(0.96, 0.86, 0.74)],
	"dusk": [Color8(64, 56, 112), Color8(228, 124, 84), Color(0.56, 0.52, 0.66)],
}
## In voxels: across the sky's picture, how far its colours reach from its middle, and where the land
## begins below that (clock.py HORIZON).
const SKY := 30
const SKY_ROUND := 14.8
const HORIZON := 4.0
## How far the sun and the moon go from the middle of the horizon, to the sides and up.
const ARC := Vector2(9.5, 12.5)
## In voxels from the corner of the sky's picture. They come out as the land grows dark.
const STARS: Array[Vector2i] = [Vector2i(7, 10), Vector2i(12, 4), Vector2i(19, 8), Vector2i(24, 11), Vector2i(5, 15),
		Vector2i(16, 13), Vector2i(22, 16), Vector2i(10, 14)]
const STAR := Color8(214, 222, 246)
## On the compass: how far out the letters stand, and the needle between them.
const WAYS: Array[String] = ["N", "E", "S", "W"]
const LETTERS := 23.0
const LETTER_SIZE := 15
## How high a capital stands, of the letter's size.
const CAPITALS := 0.73
const NEEDLE := Vector2(5.0, 12.0)

## Radians clockwise from the top of the picture to the world's north.
var north := 0.0
var sun := _picture(SUN)
var moon := _picture(MOON)
var time := _written(UiStyle.WHEAT, 12)
var date := _written(UiStyle.PARCHMENT_DIM, 11)
## The layers beside its own that windows open in.
var over: Array[Node] = []
var _minute := -1
var _sky := TextureRect.new()
var _land := _picture(LAND)
var _ways := Control.new()
var _line := HBoxContainer.new()


func _init() -> void:
	name = "CompassClock"
	theme = UiStyle.build_theme()
	texture_filter = TEXTURE_FILTER_NEAREST
	mouse_filter = MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(PRESET_TOP_RIGHT)
	offset_left = -MARGIN - LINE.end.x
	offset_right = -MARGIN
	offset_top = MARGIN
	offset_bottom = MARGIN + LINE.end.y
	# After the windows have taken their places for this frame (world_windows.gd).
	process_priority = 2
	# The Esc menu stops everything else while it is open.
	process_mode = PROCESS_MODE_ALWAYS
	_sky.name = "Sky"
	_sky.size = Vector2.ONE * SKY * VOXEL
	_sky.position = CLOCK_MIDDLE - _sky.size / 2.0
	_line.alignment = BoxContainer.ALIGNMENT_END
	_line.position = LINE.position
	_line.size = LINE.size
	_line.add_theme_constant_override("separation", 6)
	_line.add_child(time)
	_line.add_child(date)
	_ways.draw.connect(_draw_ways)
	var compass := _picture(COMPASS_RING)
	compass.position = COMPASS.position
	for part: Control in [_sky, moon, sun, _land, _picture(CLOCK_RING), compass, _ways, _line]:
		add_child(part)
		part.mouse_filter = MOUSE_FILTER_IGNORE
	for word: Control in [time, date]:
		word.mouse_filter = MOUSE_FILTER_IGNORE


func _has_point(at: Vector2) -> bool:
	return at.distance_to(CLOCK_MIDDLE) <= CLOCK_ROUND or at.distance_to(COMPASS_MIDDLE) <= COMPASS_ROUND


func _process(_delta: float) -> void:
	give_way()


## Takes the newest observation and where the ground's ways lie in the picture (free_camera.gd).
func refresh(snapshot: Dictionary, ground_direction: Callable) -> void:
	var now := north_of(ground_direction)
	if now != north:
		north = now
		_ways.queue_redraw()
	var clock: Variant = snapshot.get("clock")
	_line.visible = clock != null
	for part: Control in [_sky, _land]:
		part.visible = clock != null
	if clock == null:
		sun.hide()
		moon.hide()
		_minute = -1
		return
	time.text = "%02d:%02d" % [clock.hour, clock.minute]
	date.text = "%d年%d月%d日" % [clock.year, clock.month, clock.day]
	var minute := Daylight.minute_of(snapshot)
	if minute != _minute:
		_minute = minute
		_show_sky(minute)


static func north_of(ground_direction: Callable) -> float:
	var right: Vector2 = ground_direction.call(Vector2.RIGHT)
	var up: Vector2 = ground_direction.call(Vector2.UP)
	return atan2(Vector2.UP.dot(right), Vector2.UP.dot(up))


## What it takes of the screen, for others to keep clear of.
func rooms() -> Array[Rect2]:
	var taken: Array[Rect2] = []
	for room: Rect2 in [CLOCK, COMPASS, LINE]:
		taken.append(Rect2(global_position + room.position, room.size))
	return taken


func give_way() -> void:
	var windows: Array[Node] = over.duplicate()
	windows.append_array(get_parent().get_children().slice(get_index() + 1))
	var mine := rooms()
	visible = not windows.any(func(node: Node) -> bool: return _reaches(node, mine))


## Whether a frame that is seen, `node` or one in it, reaches into one of `areas`.
static func _reaches(node: Node, areas: Array[Rect2]) -> bool:
	if node is CanvasItem and not node.visible or node is CanvasLayer and not node.visible:
		return false
	if node is PanelContainer or node is Panel:
		var frame: Rect2 = node.get_global_rect()
		return areas.any(func(area: Rect2) -> bool: return frame.intersects(area))
	return node.get_children().any(func(part: Node) -> bool: return _reaches(part, areas))


func _show_sky(minute: int) -> void:
	var between := Daylight.span(Daylight.HOURS, minute)
	var before: Array = SKIES[between[0][1]]
	var after: Array = SKIES[between[1][1]]
	var high: Color = before[0].lerp(after[0], between[2])
	var low: Color = before[1].lerp(after[1], between[2])
	var lit: Color = before[2].lerp(after[2], between[2])
	_land.modulate = lit
	var picture := Image.create(SKY, SKY, false, Image.FORMAT_RGBA8)
	var middle := Vector2.ONE * (SKY - 1) / 2.0
	for y in SKY:
		var down := clampf((y - middle.y + SKY_ROUND) / (HORIZON + SKY_ROUND), 0.0, 1.0)
		var color := high.lerp(low, down * down)
		for x in SKY:
			if Vector2(x, y).distance_to(middle) <= SKY_ROUND:
				picture.set_pixel(x, y, color)
	var night: Color = SKIES.night[2]
	var stars := clampf(remap(lit.g, night.g, 0.8, 1.0, 0.0), 0.0, 1.0)
	for star in STARS:
		picture.set_pixelv(star, picture.get_pixelv(star).lerp(STAR, stars))
	_sky.texture = ImageTexture.create_from_image(picture)
	var rise := _begins("dawn")
	var day := _begins("dusk") - rise
	var since := posmod(minute - rise, Daylight.MINUTES_PER_DAY)
	var past := float(since) / day if since < day else 1.0 + float(since - day) / (Daylight.MINUTES_PER_DAY - day)
	_stand(sun, past)
	_stand(moon, past + 1.0)


## `past` from its rising: at 1 it goes down, at 2 it comes up again. It goes voxel by voxel.
func _stand(body: TextureRect, past: float) -> void:
	var at := Vector2(0.0, HORIZON + 0.5) - Vector2.from_angle(past * PI) * ARC
	var across := body.texture.get_width() / VOXEL
	body.position = CLOCK_MIDDLE + (at - Vector2.ONE * across / 2.0).round() * VOXEL - Vector2(0, body.texture.get_height() - body.texture.get_width())
	body.visible = at.y < HORIZON + across / 2.0


static func _begins(look: String) -> int:
	return Daylight.HOURS.filter(func(hour: Array) -> bool: return hour[1] == look)[0][0]


## Where what lies `bearing` clockwise from north stands on the compass, `out` from its middle.
func toward(bearing: float, out: float) -> Vector2:
	return COMPASS_MIDDLE + Vector2.UP.rotated(north + bearing) * out


func _draw_ways() -> void:
	_draw_half(PI, UiStyle.PARCHMENT)
	_draw_half(0.0, UiStyle.ROSE)
	# Not in dots, as the stone is: those break up in a small window.
	var font := UiStyle.bold_font()
	for i in WAYS.size():
		var wide := font.get_string_size(WAYS[i], HORIZONTAL_ALIGNMENT_LEFT, -1, LETTER_SIZE).x
		var at := toward(i * TAU / 4.0, LETTERS) + Vector2(-wide / 2.0, LETTER_SIZE * CAPITALS / 2.0)
		_ways.draw_string(font, at.round(), WAYS[i], HORIZONTAL_ALIGNMENT_LEFT, -1, LETTER_SIZE, UiStyle.PARCHMENT if i else UiStyle.ROSE.lightened(0.2))


## One half of the needle, with a ridge along it: the side away from the light is darker.
func _draw_half(bearing: float, color: Color) -> void:
	var across := Vector2.RIGHT.rotated(north + bearing)
	for side: Vector2 in [across, -across]:
		_ways.draw_colored_polygon(PackedVector2Array([toward(bearing, NEEDLE.y), COMPASS_MIDDLE + side * NEEDLE.x, COMPASS_MIDDLE]),
				color if side.dot(Vector2(-0.6, -0.8)) > 0.0 else color.darkened(0.28))


static func _picture(texture: Texture2D) -> TextureRect:
	var part := TextureRect.new()
	part.texture = texture
	return part


static func _written(color: Color, size: int) -> Label:
	var label := UiStyle.label("", color, size, true)
	label.add_theme_color_override("font_outline_color", INK)
	label.add_theme_constant_override("outline_size", 4)
	return label
