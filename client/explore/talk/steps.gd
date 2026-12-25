extends RefCounted
## The one shape of what is said on screen: a flat band without a rim whose ends go in by steps,
## made of square cells as the figures are of blocks.


## How many cells the row `row` of `rows` stands in at each end, for ends no rounder than `round` cells.
static func cut(row: int, rows: int, round: float) -> int:
	var middle := rows / 2.0
	var bend := minf(middle, round)
	var past := maxf(0.0, bend - middle + absf(row + 0.5 - middle))
	return ceili(bend - sqrt(maxf(0.0, bend * bend - past * past)))


## Draws the band into `place`; `line` goes round it unless it is clear.
static func draw(on: CanvasItem, place: Rect2, cell: float, ink: Color, line := Color.TRANSPARENT) -> void:
	var rows := int(place.size.y / cell)
	for row in rows:
		var gap := cut(row, rows, 7.0) * cell
		var from := place.position + Vector2(gap, row * cell)
		var wide := place.size.x - 2.0 * gap
		on.draw_rect(Rect2(from, Vector2(wide, cell)), ink)
		if line.a > 0.0:
			var edge := cell if row > 0 and row < rows - 1 else wide
			on.draw_rect(Rect2(from, Vector2(edge, cell)), line)
			on.draw_rect(Rect2(from + Vector2(wide - edge, 0.0), Vector2(edge, cell)), line)
