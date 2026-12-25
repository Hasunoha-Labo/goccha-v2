extends Container
## Small pictures side by side, one for each thing that is wrong with the character: gear that fails
## now, an ailment later. A picture is all there is to one: no word, no number, no card.
## The row takes the width its line leaves. The first stands at the right end and each new one to the
## left of the others, so that none moves for it. When the pictures no longer fit there at their full
## size, all of them shrink alike.

## Two pixels for each voxel of a silhouette.
const SIDE := 20.0
## Between two pictures, as a part of their side: wider than the crack in a broken one.
const GAP := 0.2
## The line is no higher for a mark: a picture reaches into the gaps above and below.
const HEIGHT := 14.0
## The silhouettes are drawn with 9x9 voxels. Broken in two they need one more each way.
const VOXELS := 9
const ROOM := VOXELS + 1
## The voxel each row from the top loses where a thing breaks. What is right of it slips by one.
const CRACK: Array[int] = [5, 4, 4, 5, 5, 4, 4, 3, 4]

## The pictures made so far, by silhouette: [whole, broken].
static var _made: Dictionary[Texture2D, Array] = {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Shows `picture` for `what`, in place of any it had.
func put(what: String, picture: Texture2D, colour := Color.WHITE) -> void:
	var mark: TextureRect = get_node_or_null(what)
	if mark == null:
		mark = TextureRect.new()
		mark.name = what
		mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(mark)
	mark.texture = picture
	mark.modulate = colour


func take(what: String) -> void:
	var mark := get_node_or_null(what)
	if mark != null:
		remove_child(mark)
		mark.queue_free()


## The picture of the piece whose silhouette is given, whole or fallen in two.
static func piece(silhouette: Texture2D, broken: bool) -> Texture2D:
	if not _made.has(silhouette):
		var image := silhouette.get_image()
		var voxel := image.get_width() / VOXELS
		var whole := Image.create(ROOM * voxel, ROOM * voxel, false, image.get_format())
		var halves: Image = whole.duplicate()
		whole.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i.ZERO)
		for row in VOXELS:
			var left := Rect2i(0, row, CRACK[row], 1)
			var right := Rect2i(CRACK[row] + 1, row, VOXELS - CRACK[row] - 1, 1)
			halves.blit_rect(image, Rect2i(left.position * voxel, left.size * voxel), left.position * voxel)
			halves.blit_rect(image, Rect2i(right.position * voxel, right.size * voxel), (right.position + Vector2i.ONE) * voxel)
		_made[silhouette] = [ImageTexture.create_from_image(whole), ImageTexture.create_from_image(halves)]
	return _made[silhouette][int(broken)]


func _get_minimum_size() -> Vector2:
	return Vector2(0.0, HEIGHT if get_child_count() > 0 else 0.0)


func _notification(what: int) -> void:
	if what != NOTIFICATION_SORT_CHILDREN or get_child_count() == 0:
		return
	var count := get_child_count()
	var side := minf(SIDE, floorf(size.x / (count + GAP * (count - 1))))
	var pace := side + floorf(side * GAP)
	for i in count:
		var left := size.x - side - pace * i
		fit_child_in_rect(get_child(i), Rect2(left, floorf((size.y - side) * 0.5), side, side))
