extends TextureRect
## A map seen from above, north up: the piece of the land it changes, as the world hands it over
## (GocchaEditedMap.judge). Only colours are decided here.

const GROUNDS := [Color("6f8f4a"), Color("b89a6a"), Color("8d6f4b"), Color("4a7f9c"), Color("6d6a68"), Color("a7a39a"),
	Color("8a7f70"), Color("c4b99f")]
## Trees, houses, fences, stepping stones, towers and entrances, after "none".
const TREE := Color("3f5f35")
const TREE_LIT := Color("5c7f44")
const ROOF := Color("a3553c")
const WALL := Color("5b3527")
const FENCE := Color("5a3d28")
const STEP := Color("c9c3b4")
const TOWER := Color("e6dfcd")
const EDGE := Color("1e1621")
const START := Color("ffd75e")
const FAULT := Color("ff5a4a")
## How much a cell brightens or darkens for each step it leans, and for each step it is high.
const LEAN := 0.09
const RISE := 0.02
## Pixels of the picture's drawing to a cell. It is shown larger or smaller as there is room.
const CELL := 6

## Whether the place the journey begins at is on the picture.
var has_start := false


func _init() -> void:
	expand_mode = EXPAND_IGNORE_SIZE
	stretch_mode = STRETCH_KEEP_ASPECT_CENTERED
	texture_filter = TEXTURE_FILTER_LINEAR
	mouse_filter = MOUSE_FILTER_IGNORE


## `fault` is the cell that is not allowed, or null.
func put(picture: Dictionary, start: Vector2i, fault: Variant) -> void:
	var size_: Vector2i = picture.size
	var image := Image.create_empty(size_.x * CELL, size_.y * CELL, false, Image.FORMAT_RGB8)
	var corners := (size_.x + 1) * (size_.y + 1)
	var cells := size_.x * size_.y
	var bytes: PackedByteArray = picture.bytes
	var base := bytes[0]
	for i in corners:
		base = mini(base, bytes[i])
	for y in size_.y:
		for x in size_.x:
			var i := y * size_.x + x
			var nw := bytes[y * (size_.x + 1) + x]
			var se := bytes[(y + 1) * (size_.x + 1) + x + 1]
			var ground: int = bytes[corners + i]
			# The light falls from the north-west, on water nothing leans.
			var light := 0.0 if ground == 3 else (nw - se) * -LEAN + (nw - base) * RISE
			var colour: Color = GROUNDS[ground]
			var at := Vector2i(x, y) * CELL
			image.fill_rect(Rect2i(at, Vector2i.ONE * CELL), colour.lightened(light) if light > 0.0 else colour.darkened(-light))
			_stand(image, at, bytes[corners + cells + i])
	has_start = Rect2i(picture.corner, size_).has_point(start)
	if has_start:
		_ring(image, (start - picture.corner) * CELL, START, 1)
	if fault != null:
		_ring(image, (fault - picture.corner) * CELL, FAULT, 2)
	texture = ImageTexture.create_from_image(image)


static func _stand(image: Image, at: Vector2i, what: int) -> void:
	match what:
		1:
			image.fill_rect(Rect2i(at + Vector2i(1, 1), Vector2i(4, 4)), TREE)
			image.fill_rect(Rect2i(at + Vector2i(1, 1), Vector2i(2, 2)), TREE_LIT)
		2:
			image.fill_rect(Rect2i(at, Vector2i(6, 6)), WALL)
			image.fill_rect(Rect2i(at, Vector2i(6, 4)), ROOF)
		3:
			image.fill_rect(Rect2i(at + Vector2i(0, 2), Vector2i(6, 2)), FENCE)
			image.fill_rect(Rect2i(at + Vector2i(2, 0), Vector2i(2, 6)), FENCE)
		4:
			image.fill_rect(Rect2i(at + Vector2i(1, 1), Vector2i(4, 4)), STEP)
		5:
			image.fill_rect(Rect2i(at, Vector2i(6, 6)), EDGE)
			image.fill_rect(Rect2i(at + Vector2i(1, 1), Vector2i(4, 4)), TOWER)
		6:
			image.fill_rect(Rect2i(at, Vector2i(6, 6)), EDGE)


## A square around the cell at `at`, `away` cells from it, dark at both sides so that it shows
## on every ground.
static func _ring(image: Image, at: Vector2i, colour: Color, away: int) -> void:
	var box := Rect2i(at, Vector2i.ONE * CELL).grow(away * CELL)
	for line: Array in [[0, EDGE], [1, colour], [2, colour], [3, colour], [4, EDGE]]:
		var edge := box.grow(-line[0])
		for side: Rect2i in [Rect2i(edge.position, Vector2i(edge.size.x, 1)), Rect2i(edge.position, Vector2i(1, edge.size.y)),
				Rect2i(edge.position + Vector2i(0, edge.size.y - 1), Vector2i(edge.size.x, 1)),
				Rect2i(edge.position + Vector2i(edge.size.x - 1, 0), Vector2i(1, edge.size.y))]:
			image.fill_rect(side, line[1])
