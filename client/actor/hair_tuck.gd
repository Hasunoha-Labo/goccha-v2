extends RefCounted
## Which hair is hidden by what is worn on the head: that with a cell of it between itself and the middle of
## the head, and then whatever is no longer joined, through hair, to something that is not hair. Hats
## (character_parts.gd) and helmets (worn_piece.gd) go by it; tools/art/parts says it in full.

const STEPS: Array[Vector3i] = [
	Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD,
]


## Those of the cells `hair`. `plates` has the cells of what is worn; `tuck` is the "hair_tuck" of the parts list;
## `held` tells whether there is something else than hair in a cell.
static func hidden(hair: Array[Vector3i], plates: Dictionary, tuck: Dictionary, held: Callable) -> Array[Vector3i]:
	var middle := Vector3i(int(tuck.middle_doubled[0]), int(tuck.middle_doubled[1]), int(tuck.middle_doubled[2]))
	var joined := {}
	for cell in hair:
		if not _covered(cell, plates, middle, int(tuck.steps)):
			joined[cell] = false
	var frontier: Array[Vector3i] = []
	for cell: Vector3i in joined:
		for step in STEPS:
			if not joined[cell] and held.call(cell + step):
				joined[cell] = true
				frontier.append(cell)
	while not frontier.is_empty():
		var cell: Vector3i = frontier.pop_back()
		for step in STEPS:
			if joined.get(cell + step) == false:
				joined[cell + step] = true
				frontier.append(cell + step)
	return hair.filter(func(cell: Vector3i) -> bool: return not joined.get(cell, false))


static func _covered(cell: Vector3i, plates: Dictionary, middle: Vector3i, steps: int) -> bool:
	var start := cell * 2 + Vector3i.ONE
	for i in range(1, steps):
		var sum := start * (steps - i) + middle * i
		var at := Vector3i(_floor_div(sum.x, 2 * steps), _floor_div(sum.y, 2 * steps), _floor_div(sum.z, 2 * steps))
		if at != cell and plates.has(at):
			return true
	return false


static func _floor_div(value: int, by: int) -> int:
	@warning_ignore("integer_division")
	var quotient := value / by
	return quotient - 1 if value % by != 0 and value < 0 else quotient
