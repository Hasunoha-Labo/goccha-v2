extends RefCounted
## Where things lie in the tray the map of known land is a model in, and where that is on the
## screen. The camera never moves: the tray fills the window it was laid for, and only the land in it
## does. A unit of the tray is UNIT pixels in its middle; the origin lies in the middle of the picture.

const Land := preload("res://explore/chart/chart_land.gd")
const UNIT := 5.0
const TILT := 53.0
const FOV := 13.0
## The rim, its iron corners, how high it and they stand, and its foot.
const RIM := 5.0
const CORNER := 6.4
const TOP := 2.3
const KNOB := 4.7
const FOOT := -10.0
## The floor of the tray, and that of a floor below ground on it.
const DEEP := -7.0
const BED := -5.4
## How far one step of the land's height rises where a cell is as large as a unit.
const RISE := 5.1
## How high walls below ground stand, in cells.
const WALL := 0.72
## Ground that lies too low for the tray lies on this.
const LOWEST := DEEP + 0.6
## Hilly land is lifted out of the tray until what lies so many times lower than the land around it as that strays still has room.
const STRAYS := 1.8
## So many pixels of the picture stay free over the highest land.
const SKY := 8.0

var picture := Vector2.ZERO
## The inside of the tray.
var room := Rect2()
## The size of a cell.
var size := 1.0
## The height at which a place is seen at the top of the picture: x times its z, and y.
var ceiling := Vector2.ZERO
## The cell in the middle of the room, and the height of land that lies level with the rim.
var middle := Vector2.ZERO
var level := 0.0
var land: Land
var below := false
var _focus := 1.0
var _away := 1.0
var _sin := sin(deg_to_rad(TILT))
var _cos := cos(deg_to_rad(TILT))


## Fills a picture of `pixels`.
func lay(pixels: Vector2) -> void:
	picture = pixels
	_focus = pixels.y * 0.5 / tan(deg_to_rad(FOV * 0.5))
	_away = _focus / UNIT
	var north := _depth(-pixels.y * 0.5 + 2.0, KNOB) + CORNER
	var south := _depth(pixels.y * 0.5 - 2.0, FOOT) - CORNER
	var half := (pixels.x * 0.5 - 2.0) * (_away - (south + CORNER) * _cos - TOP * _sin) / _focus - CORNER
	var top := SKY - pixels.y * 0.5
	ceiling = Vector2(_focus * _sin + top * _cos, -top * _away) / (_focus * _cos - top * _sin)
	# A window that has no size yet has room for nothing.
	room = Rect2(-half, north, half * 2.0, south - north) if half > 0.0 and south > north else Rect2(-1.0, -1.0, 2.0, 2.0)


## How far the camera is from the origin.
func away() -> float:
	return _away


## Shows `ground` round the cell `at`, a cell `cell_size` large.
func turn_to(ground: Land, at: Vector2, cell_size: float) -> void:
	land = ground
	middle = at
	size = cell_size
	below = land.below
	level = 0.0
	if not below:
		var around := land.level_round(at, room.size.length() * 0.35 / size)
		level = around.x - maxf(around.y * STRAYS + LOWEST / rise(), 0.0)


func rise() -> float:
	return RISE * sqrt(size)


## How high a block of the ground is: as high as it is wide.
func tread() -> float:
	return size * stride()


func wall() -> float:
	return BED + size * WALL


## How many cells one block of the ground covers each way.
func stride() -> int:
	return 1 if size > 0.75 else 2


## The cells that lie in the room.
func view() -> Rect2:
	return Rect2(middle - room.size * 0.5 / size, room.size / size)


## The tray's place of a point of the land, in cells, on its ground.
func foot(cell: Vector2) -> Vector3:
	var at := room.get_center() + (cell - middle) * size
	return Vector3(at.x, height(Vector2i(cell.floor())), at.y)


func height(cell: Vector2i) -> float:
	if below:
		return BED
	if land == null:
		return 0.0
	var many := stride()
	cell = cell / many * many
	var spot := Vector2(cell) + Vector2.ONE * 0.5 * many
	var high := (land.height(spot) - level) * rise()
	# Under the northern rim there is no room for high land, which is pressed down to where it is seen.
	var knee := 0.5 * (ceiling.x * (room.get_center().y + (spot.y - middle.y) * size) + ceiling.y)
	if high > knee:
		high = knee + knee * tanh((high - knee) / knee)
	high = maxf(floorf(high / tread() + 0.5) * tread(), LOWEST)
	return maxf(high - 1.1 * sqrt(size), DEEP + 0.3) if land.is_water(cell) else high


## The pixel at which a place of the tray is seen.
func point(at: Vector3) -> Vector2:
	var far := _away - at.z * _cos - at.y * _sin
	return picture * 0.5 + Vector2(at.x, at.z * _sin - at.y * _cos) * _focus / far


## The point of the land under a pixel, as if it all lay level with the rim.
func under(pixel: Vector2) -> Vector2:
	var from := pixel - picture * 0.5
	var z := _depth(from.y, 0.0)
	var at := Vector2(from.x * (_away - z * _cos) / _focus, z)
	return middle + (at - room.get_center()) / size


## How far inside the room a place lies.
func inside(at: Vector3) -> float:
	var far := (Vector2(at.x, at.z) - room.get_center()).abs()
	return minf(room.size.x * 0.5 - far.x, room.size.y * 0.5 - far.y)


## The z of what is seen `down` pixels below the middle at the height `y`.
func _depth(down: float, y: float) -> float:
	return (down * (_away - y * _sin) + _focus * y * _cos) / (_focus * _sin + down * _cos)
