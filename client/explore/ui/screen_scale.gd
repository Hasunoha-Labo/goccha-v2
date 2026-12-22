extends Node
## Keeps text legible in small windows. The project's stretch fits the whole design area into
## the window, as v1 does, which shrinks 12-unit text below 5 pixels in a 520x550 window. From
## MIN_SCALE down this raises the window's content scale instead, so the logical screen gets
## smaller and panels fold by the room they have. Larger windows keep the stretch's own scale.
## The project starts one for the whole run, and it is the only writer of the window's content
## scale factor: a factor set elsewhere is replaced at once. Resizing the window, as tests do,
## just fits it again.

## Window pixels per logical unit that small windows keep: 12-unit text stays 9 pixels.
const MIN_SCALE := 0.75
## The logical screen is never made smaller than this. It holds the hotbar with its margins
## (531 + 2 * 12 wide), and the status panel, the folio and the hotbar above each other
## (148 + 473 + 60 + 16 high). A window too small for both keeps the room and loses scale.
const MIN_ROOM := Vector2(560, 700)
const GROUP := "screen_scale"

## Whether this node sets the scale. A second one beside it does nothing.
var active := false


func _enter_tree() -> void:
	active = get_tree().get_first_node_in_group(GROUP) == null
	if not active:
		return
	add_to_group(GROUP)
	get_window().size_changed.connect(_fit)
	_fit()


func _exit_tree() -> void:
	if not active:
		return
	active = false
	remove_from_group(GROUP)
	get_window().size_changed.disconnect(_fit)
	get_window().content_scale_factor = 1.0


## What the stretch's own scale has to be multiplied by in a window of `pixels`: at least 1,
## and never more than the design area exceeds MIN_ROOM. A minimized window can report no size
## at all; there is nothing to fit then, and the next size it reports is fitted again.
static func factor(pixels: Vector2, base: Vector2) -> float:
	if minf(pixels.x, pixels.y) <= 0.0 or minf(base.x, base.y) <= 0.0:
		return 1.0
	var fitted := minf(pixels.x / base.x, pixels.y / base.y)
	var roomy := minf(pixels.x / MIN_ROOM.x, pixels.y / MIN_ROOM.y)
	return maxf(1.0, minf(MIN_SCALE, roomy) / fitted)


func _fit() -> void:
	var window := get_window()
	# Without stretching one logical unit is one pixel already.
	var wanted := 1.0
	if window.content_scale_mode != Window.CONTENT_SCALE_MODE_DISABLED:
		wanted = factor(window.size, window.content_scale_size)
	# Setting the factor announces a new size, which comes back here.
	if not is_equal_approx(window.content_scale_factor, wanted):
		window.content_scale_factor = wanted
