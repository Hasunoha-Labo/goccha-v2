extends SceneTree
## What the "shadows" setting does to the picture, pixel by pixel, in the game's own town: without
## shadows every sunlit place looks as it does with them, at any hour, and only the shaded ones get
## lighter; and the player's own shadow is there from the nearest to the farthest camera.
## It leaves the pictures it judged. sun_shadow_test.gd holds the same rule without pixels, for every view.
## just pixels:

const Driver := preload("res://explore/tests/driver.gd")
const Daylight := preload("res://explore/daylight.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
## Dawn, morning, forenoon, noon, evening and night [minutes of the day].
const HOURS: Array[int] = [345, 420, 540, 720, 1050, 1320]
const DISTANCES: Array[float] = [6.0, 10.0, 15.5, 20.5, 27.1, 31.2, 35.9, 40.0]
const TILTS: Array[float] = [20.0, 39.0, 70.0]
## A channel changed by no more than this is the renderer's rounding, of 255.
const TOLD := 2
## The least of the picture that must have been in the sun, and in the shade, for a comparison to count.
const SUNLIT := 0.5
const SHADED := 0.01
## The parts of the body whose shadow is looked for on the ground, by their height [m]. From low down
## the shadow is a strip of a few pixels, so one spot alone can miss it.
const BODY: Array[float] = [0.3, 0.4, 0.5, 0.6, 0.7]
## The least that the shade takes from the ground there, of its light without shadows.
const DARKER := 0.15

var drive: Driver
var view: Node3D
var _dir := DirAccess.create_temp("sun_shadow")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	Graphics.path = _dir.get_current_dir().path_join("graphics.cfg")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	for child in view.get_children():
		if child is CanvasLayer:
			child.visible = false
	RenderingServer.render_loop_enabled = false
	drive.frame()
	var failure := _step_into_the_sun()
	for i in 70:
		drive.frame(0.0)
	RenderingServer.render_loop_enabled = true
	if failure == "":
		failure = await _same_in_the_sun()
	if failure == "":
		failure = await _keeps_its_shadow()
	await drive.dispose()
	if failure == "":
		print("GOCCHA_SUN_SHADOW_SHOT_OK")
	else:
		push_error(failure)
	quit(int(failure != ""))


## Down the road, clear of the houses' shadows.
func _step_into_the_sun() -> String:
	var goal: Vector3 = view.player.position + Vector3(7.0, 0.0, 0.0)
	if not view.port.move_to(view.land.on_ground(Vector3(goal.x, 0, goal.z), goal)):
		return "there is no way out of the houses' shadows"
	for i in 600:
		drive.frame()
		if view.port.snapshot.player.destination == null:
			return ""
	return "still on the way at %s" % view.player.position


func _picture(setting: int, minute: int, distance: float, tilt: float) -> Image:
	if view.graphics.choices.shadows != setting:
		view.graphics.choose("shadows", setting)
	view.camera.distance = distance
	view.camera.pitch = tilt
	drive.frame(0.0)
	view.daylight._apply(Daylight.look(minute, false))
	# The camera's own differs in the last digit from frame to frame, which moves edges by a pixel.
	var way := Basis(Vector3.UP, deg_to_rad(view.camera.yaw)) * Basis(Vector3.RIGHT, -deg_to_rad(tilt))
	view.camera.global_transform = Transform3D(way, view.camera.look + Vector3.UP * view.camera.TARGET_HEIGHT + way.z * distance)
	for i in 2:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	if distance == 15.5 or distance == DISTANCES[-1]:
		image.save_png("/out/%s_%04d_%02d_%02d.png" % [["none", "near", "far"][setting], minute, distance, tilt])
	return image


func _same_in_the_sun() -> String:
	for minute in HOURS:
		var bare := (await _picture(0, minute, 15.5, 39.0)).get_data()
		for setting: int in [1, 2]:
			var shaded := (await _picture(setting, minute, 15.5, 39.0)).get_data()
			var same := 0
			var darker := 0
			var most := 0
			for i in range(0, bare.size(), 3):
				var off := 0
				for j in 3:
					var by := bare[i + j] - shaded[i + j]
					off = by if absi(by) > absi(off) else off
				same += int(absi(off) <= TOLD)
				darker += int(off < -TOLD)
				most = mini(most, off)
			var all := bare.size() / 3.0
			print("SUN %02d:%02d %s: %.1f %% same, %.1f %% lighter without shadows, %d pixels darker (by %d at most)" % [
					minute / 60, minute % 60, ["", "near", "far"][setting], same / all * 100, (all - same - darker) / all * 100, darker, -most])
			if darker > 0:
				return "without shadows %d pixels get darker at minute %d" % [darker, minute]
			if same / all < SUNLIT or 1.0 - same / all < SHADED:
				return "nothing to compare at minute %d" % minute
	return ""


func _keeps_its_shadow() -> String:
	for i in TILTS.size() * DISTANCES.size():
		var tilt := TILTS[i / DISTANCES.size()]
		var distance := DISTANCES[i % DISTANCES.size()]
		var minute := [420, 1050][i % 2] as int
		var pictures: Array[Image] = []
		for setting in 3:
			pictures.append(await _picture(setting, minute, distance, tilt))
		var sun: Vector3 = view.daylight.sun.global_basis.z
		var taken := [0.0, 0.0]
		for height in BODY:
			var spot: Vector2 = view.camera.unproject_position(view.player.global_position + Vector3.UP * height - sun * height / sun.y)
			var bare := _luminance(pictures[0], spot)
			for j in 2:
				taken[j] = maxf(taken[j], 1.0 - _luminance(pictures[j + 1], spot) / bare)
		print("SHADOW %02d:%02d tilt %d, camera %.1f m: near takes %.0f %%, far %.0f %%" % [
				minute / 60, minute % 60, tilt, distance, taken[0] * 100, taken[1] * 100])
		if taken.min() < DARKER:
			return "the player has no shadow at %.1f m" % distance
	return ""


## Of the nine pixels round `spot`.
func _luminance(image: Image, spot: Vector2) -> float:
	var sum := 0.0
	for i in 9:
		sum += image.get_pixelv(Vector2i(spot) + Vector2i(i % 3 - 1, i / 3 - 1)).get_luminance()
	return sum / 9
