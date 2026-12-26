extends Node
## Keeps text legible in small windows. The project's stretch fits the whole design area into
## the window, as v1 does, which shrinks 12-unit text below 5 pixels in a 520x550 window. From
## MIN_SCALE down this raises the window's content scale instead, so the logical screen gets
## smaller and panels fold by the room they have. Larger windows keep the stretch's own scale.
## The project starts one for the whole run, and it is the only writer of the window's content
## scale factor: a factor set elsewhere is replaced at once. Resizing the window, as tests do,
## just fits it again.
##
## Because this is the project's autoload, every `--script` run (tests and films) passes here
## before its `_initialize()`. When a script is started without an isolated home (`ISOLATED_HOME`),
## it is refused here before it can write to the player's settings or saves. Headless test scripts
## (without `--capture`) also drop the idle low-processor sleep so frame awaits do not sleep away
## wall time; the game and offscreen captures keep their own pacing.

## Window pixels per logical unit that small windows keep: 12-unit text stays 9 pixels.
const MIN_SCALE := 0.75
## The logical screen is never made smaller than this. It holds the hotbar with its margins
## (531 + 2 * 12 wide), and the status panel, the folio and the hotbar above each other
## (148 + 473 + 60 + 16 high). A window too small for both keeps the room and loses scale.
const MIN_ROOM := Vector2(560, 700)
const GROUP := "screen_scale"
## Set by the runners to the scratch HOME made for a script run.
const ISOLATED_HOME := "GOCCHA_ISOLATED_HOME"

## Whether this node sets the scale. A second one beside it does nothing.
var active := false
var _refused := false


func _init() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.get_script() == null:
		return
	var user_dir := OS.get_user_data_dir()
	if has_isolated_home(user_dir, OS.get_environment("HOME"), OS.get_environment(ISOLATED_HOME)):
		if drops_idle_sleep(DisplayServer.get_name(), OS.get_cmdline_user_args()):
			OS.low_processor_usage_mode_sleep_usec = 1
		return
	_refused = true
	var script_path: String = tree.get_script().resource_path
	printerr("ERROR: refusing to run %s: user:// (%s) is not isolated (%s); use just smoke or tools/offscreen/run.sh" % [
		script_path if script_path != "" else "script", user_dir, ISOLATED_HOME
	])
	tree.set_script(null)
	tree.quit(1)


## True only for headless test scripts, never for real windows or `--capture` runs.
static func drops_idle_sleep(display_name: String, user_args: PackedStringArray) -> bool:
	return display_name == "headless" and not user_args.has("--capture")


## True only when `marked` names a real non-root directory that matches `home` and contains `user_dir`.
static func has_isolated_home(user_dir: String, home: String, marked: String) -> bool:
	if not marked.begins_with("/"):
		return false
	var root_dir := marked.simplify_path().trim_suffix("/")
	if root_dir == "":
		return false
	if home.simplify_path().trim_suffix("/") != root_dir:
		return false
	var actual := user_dir.simplify_path().trim_suffix("/")
	return actual == root_dir or actual.begins_with(root_dir + "/")


func _enter_tree() -> void:
	if _refused:
		return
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
