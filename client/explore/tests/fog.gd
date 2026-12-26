extends SceneTree
## just pixels: --resolution 192x128 --disable-vsync
## Orthographic, one 16x16 pixel square per metre. Keep the camera fixed and remove
## the moving figure and HUD so that only sight, props and their shadows can change.
## The ground and the trees on it are the terrain's and are drawn whether seen or not; what
## sight changes is the things that have to be perceived: they appear when first seen and are
## shown dimmed while remembered.
## At noon: by night the lamp's light moves with the figure, which most cases here put elsewhere in
## one step. One walk at midnight holds that nothing else jumps in that light.

const Driver := preload("res://explore/tests/driver.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Figure := preload("res://explore/tests/recording_figure.gd")
const SECRET := Vector2i(12, 5)
const ENTRANCE := Vector2i(11, 5)
## A house seen from the start and out of sight from the end, and the pixels of its roof.
const LEFT_BEHIND := Vector2i(3, 5)
const ROOF := Rect2i(18, 66, 12, 12)
## Avoid a tangent to the circular sight of ScriptedWorld. At z=5.5,
## a one-tick glimpse of (7,1) occurs only if a frame lands on x=7.5.
const START := Vector2(6.75, 5.375)
const END := Vector2(8.25, 5.375)
## At 30 Hz, a 400 ms eased reveal changes about 1/8 of the surface at
## its steepest. Allow 1/5 for rasterization and simultaneous shadow edges.
const MAX_COVERAGE := 0.20
const MAX_STEP := 0.075
const LUMA := Vector3(0.2126, 0.7152, 0.0722)

var drive: Driver
var failure := ""
var final_land := {}
var final_frame := PackedByteArray()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	var first := await _hidden(false)
	var other := await _hidden(true)
	for i in first.size() - 1:
		_check(first[i] == other[i], "unseen neighbour changed frame %d" % i)
	_check(first.back() != other.back(), "revealed neighbour made no difference")
	print("hidden pairs: %d, revealed pairs: 1" % (first.size() - 1))
	for rate in [30, 60, 64, 144, 240]:
		for phase in [0.0, 0.73]:
			if failure == "":
				await _walk(rate, phase)
	if failure == "":
		await _walk(60, 0.0, 0)
	for mouth: String in ["entrance", "cave_mouth"]:
		if failure == "":
			await _no_hole(mouth)
	if failure == "":
		await _scaled_reversal()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_FOG_OK")
	quit()


func _check(ok: bool, message: String) -> void:
	if not ok and failure == "":
		failure = message
		print(message)


func _start(secret := false, hour := 12, mouth := "entrance") -> void:
	var cells := World.meadow(Vector2i(16, 10))
	cells[ENTRANCE].feature = mouth
	cells[Vector2i(11, 4)].feature = "tree"
	# No water here: its ripple moves with real time, and these pictures are compared exactly.
	cells[LEFT_BEHIND].feature = "landmark"
	cells[Vector2i(7, 3)].ground = "rock"
	World.mound(cells, Vector2i(7, 3), 6)
	if secret:
		cells[SECRET].feature = "landmark"
	var world := World.new(cells, START)
	world.clock.hour = hour
	drive = Driver.new(self, world, Figure.new())
	drive.view.get_node("Hud").hide()
	drive.face(Vector2.UP)
	drive.view.camera.set_orthogonal(8, 0.3, 50)
	drive.view.get_node("Sun").directional_shadow_max_distance = 24
	await RenderingServer.frame_post_draw


func _picture(side := false) -> Image:
	var eye := Vector3(8, 16, 5)
	if side:
		eye.z -= 16
	drive.view.camera.look_at_from_position(eye, Vector3(8, 0, 5), Vector3.UP if side else Vector3.FORWARD)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image.get_size() == root.size, "capture does not match viewport")
	if root.size == Vector2i(384, 256):
		image.resize(192, 128, Image.INTERPOLATE_BILINEAR)
	else:
		_check(root.size == Vector2i(192, 128), "run at 192x128")
	return image


## A second raster size and a slow world clock. Reverse a dim halfway,
## then verify the original patch recovers within 0.4 presentation seconds.
func _scaled_reversal() -> void:
	root.size = Vector2i(384, 256)
	await _start()
	drive.view.world.time_scale = Vector2i(1, 4)
	var original := await _picture()
	var previous := _means(original)
	var peak := 0.0
	var before := original.get_region(ROOF).get_data()
	for point: Vector2 in [END, START]:
		drive.view.world.warp(point)
		var last: Image
		for i in (9 if point == END else 13):
			drive.frame()
			last = await _picture()
			var now := _means(last)
			peak = maxf(peak, _change(previous, now))
			previous = now
		var same := last.get_region(ROOF).get_data() == before
		_check(same == (point == START), "slow world changed presentation timing")
	print("384x256 quarter speed reversal: 22 frames, peak channel %.4f" % peak)
	_check(peak <= MAX_STEP, "jump on reversal or at double resolution")
	await drive.dispose()


func _hidden(secret: bool) -> Array:
	await _start(secret)
	var frames := [(await _picture()).get_data()]
	drive.view.world.warp(END)
	for i in 6:
		drive.frame(0.1)
		frames.append((await _picture(i % 2 == 1)).get_data())
	_check(not drive.view.port.known_land().has(SECRET), "secret already known")
	drive.view.world.warp(Vector2(9.5, 5.5))
	for i in 6:
		drive.frame(0.1)
	frames.append((await _picture()).get_data())
	await drive.dispose()
	return frames


func _walk(rate: int, phase: float, hour := 12) -> void:
	await _start(false, hour)
	var initial := await _picture()
	var previous := initial
	var changed := 0.0
	var peak := 0.0
	var elapsed := 0.0
	var count := 0
	drive.hold(KEY_RIGHT, true)
	while elapsed < 0.75:
		var dt := minf(0.75 - elapsed, (phase if count == 0 and phase > 0 else 1.0) / rate)
		elapsed += dt
		drive.frame(dt)
		var now := await _picture()
		changed = maxf(changed, _coverage(previous, now))
		peak = maxf(peak, _change(_means(previous), _means(now)))
		previous = now
		count += 1
	drive.hold(KEY_RIGHT, false)
	_check(drive.view.port.player_point().x == END.x, "walk missed end")
	drive.tap(KEY_SPACE)
	for i in ceili(0.60 * rate):
		drive.frame(1.0 / rate)
		var now := await _picture()
		changed = maxf(changed, _coverage(previous, now))
		peak = maxf(peak, _change(_means(previous), _means(now)))
		previous = now
		count += 1
	print("%d:00 %d Hz phase %.2f frames %d peak channel %.4f coverage %.4f" % [hour, rate, phase, count, peak, changed])
	_check(changed <= MAX_COVERAGE, "coverage jump %.4f at %d Hz" % [changed, rate])
	_check(drive.view.port.paused, "pause was not accepted")
	_check(peak <= MAX_STEP, "single-frame jump %.4f at %d Hz" % [peak, rate])
	if hour != 12:
		await drive.dispose()
		return
	var settled := await _picture()
	if final_frame.is_empty():
		final_land = drive.view.port.known_land()
		final_frame = settled.get_data()
		var seen := _sample(initial, ROOF.get_center()).dot(LUMA)
		var remembered := _sample(settled, ROOF.get_center()).dot(LUMA)
		print("roof of the house left behind: %.3f in sight, %.3f remembered" % [seen, remembered])
		_check(remembered < 0.8 * seen, "memory too bright")
	_check(drive.view.port.known_land() == final_land, "walk delivered different observations")
	_check(settled.get_data() == final_frame, "phase or rate changed final picture")
	drive.frame(3.0)
	_check((await _picture()).get_data() == final_frame, "still animating during pause")
	if rate == 30:
		await _revisit(settled)
	await drive.dispose()


## Revisit after the remembered entrance has been removed in the hidden world.
func _revisit(previous: Image) -> void:
	drive.tap(KEY_SPACE)
	drive.view.world.warp(START)
	for i in 18:
		drive.frame()
		var now := await _picture()
		_check(_change(_means(previous), _means(now)) <= MAX_STEP, "abrupt return to sight")
		previous = now
	var with_entrance := previous
	drive.view.world.truth[ENTRANCE].feature = ""
	drive.view.world.warp(END)
	for i in 18:
		drive.frame()
		var now := await _picture()
		_check(_change(_means(previous), _means(now)) <= MAX_STEP, "abrupt remembered prop update")
		previous = now
	_check(_coverage(with_entrance, previous) > 0.2, "the removed entrance is still drawn")


## While the entrance comes, and while it goes, what lies behind the land never shows through it:
## no pixel about its cell depends on the colour there, from above or aslant.
func _no_hole(mouth: String) -> void:
	await _start(false, 12, mouth)
	var frames := 0
	for comes: bool in [true, false]:
		if comes:
			drive.view.world.warp(END)
		else:
			drive.view.world.truth[ENTRANCE].feature = ""
			drive.view.world.look()
		for i in 15:
			drive.frame()
			for side: bool in [false, true]:
				var through := await _shows_through(side)
				_check(through == 0, "%d pixels show through the land in frame %d of the %s that %s" \
						% [through, i, mouth, "comes" if comes else "goes"])
				frames += 1
		_check((drive.view.port.known_land()[ENTRANCE].feature == mouth) == comes, "the %s did not change" % mouth)
	print("nothing shows through the land in %d pictures of the %s" % [frames, mouth])
	await drive.dispose()


func _shows_through(side: bool) -> int:
	var pictures: Array[Image] = []
	drive.view.daylight.environment.background_mode = Environment.BG_COLOR
	for colour: Color in [Color.MAGENTA, Color.GREEN]:
		drive.view.daylight.environment.background_color = colour
		pictures.append(await _picture(side))
	var middle: Vector2 = drive.view.camera.unproject_position(Vector3(ENTRANCE.x + 0.5, 0, ENTRANCE.y + 0.5))
	var count := 0
	for y in range(-12, 12):
		for x in range(-12, 12):
			var at := Vector2i(middle) + Vector2i(x, y)
			count += int(pictures[0].get_pixelv(at) != pictures[1].get_pixelv(at))
	return count


## Fraction of pixels changing by more than 8% in any channel in one cell.
func _coverage(a: Image, b: Image) -> float:
	var peak := 0
	for row in 8:
		for col in 12:
			var changed := 0
			for y in range(row * 16, row * 16 + 16):
				for x in range(col * 16, col * 16 + 16):
					var d := a.get_pixel(x, y) - b.get_pixel(x, y)
					if maxf(absf(d.r), maxf(absf(d.g), absf(d.b))) > 0.08:
						changed += 1
			peak = maxi(changed, peak)
	return peak / 256.0


## The fourth box-filtered mip measures coverage-weighted channel means, including
## occlusion and cast shadows, without cancelling changes between adjacent cells.
func _means(source: Image) -> Image:
	var image := source.duplicate() as Image
	for i in 4:
		image.resize(image.get_width() / 2, image.get_height() / 2, Image.INTERPOLATE_BILINEAR)
	return image


func _change(a: Image, b: Image) -> float:
	var peak := 0.0
	for y in a.get_height():
		for x in a.get_width():
			var d := a.get_pixel(x, y) - b.get_pixel(x, y)
			peak = maxf(peak, maxf(absf(d.r), maxf(absf(d.g), absf(d.b))))
	return peak


func _sample(image: Image, centre: Vector2i) -> Vector3:
	var sum := Vector3.ZERO
	for y in range(-3, 3):
		for x in range(-3, 3):
			var c := image.get_pixelv(centre + Vector2i(x, y))
			sum += Vector3(c.r, c.g, c.b)
	return sum / 36
