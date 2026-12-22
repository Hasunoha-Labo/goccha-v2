extends SceneTree
## How bright remembered things are drawn against the same things in sight, by the hour:
## bash tools/offscreen/run.sh OUT res://explore/tests/memory_light.gd
## In the seeded region as a new game opens it, each hour is drawn twice from one camera, once
## with the memory filter on everything perceived and once without, so only the filter differs.
## The hour is set on the light alone; the world does not move. fog.gd's rule holds for each
## surface but DARK: remembered stays under 0.8 of what it was in sight. The ground, trees and
## rock carry no filter. It needs real pixels, so smoke cannot run it; daylight_test.gd checks what it can.

const Driver := preload("res://explore/tests/driver.gd")
const Daylight := preload("res://explore/daylight.gd")
const LandView := preload("res://explore/land_view.gd")
const LUMA := Vector3(0.2126, 0.7152, 0.0722)
const LIMIT := 0.8
## The one surface let off LIMIT, and only as far as it goes at noon. A gap older than the light
## by the hour: main at 98252b57, with its one fixed light, draws it at 0.848 (18805 pixels).
const DARK := "house dark"
## Between two readings of one light.
const SLACK := 0.005
const STEP := 2
## A surface with fewer sampled pixels says more about its edges than about itself.
const LEAST := 150

var drive: Driver
var failure := ""
var limits := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame()
	view.get_node("Hud").hide()
	var surfaces := await _surfaces()
	var hours := {}
	for at in range(0, Daylight.MINUTES_PER_DAY, 60):
		hours[at] = true
	for table: Array in [Daylight.HOURS, Daylight.PATH]:
		for entry: Array in table:
			hours[entry[0] % Daylight.MINUTES_PER_DAY] = true
	var times := hours.keys()
	times.sort()
	print("time\t%s" % "\t".join(surfaces.keys()))
	await _compare("noon", Daylight.look(12 * 60, false), surfaces)
	for at: int in times:
		await _compare("%02d:%02d" % [at / 60, at % 60], Daylight.look(at, false), surfaces)
	print("sampled pixels\t%s" % "\t".join(surfaces.values().map(func(p: Array) -> String: return str(p.size()))))
	await drive.dispose()
	if surfaces.size() < 3:
		failure = "only %s in view" % [surfaces.keys()]
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_MEMORY_LIGHT_OK")
	quit()


func _compare(time: String, look: Dictionary, surfaces: Dictionary) -> void:
	drive.view.daylight._apply(look)
	drive.view.land.remember_in(look.memory)
	var seen := await _picture(null)
	var remembered := await _picture(LandView._filter(1.0))
	if time in ["00:00", "12:00", "19:00"]:
		seen.save_png("/out/%s_seen.png" % time.replace(":", ""))
		remembered.save_png("/out/%s_remembered.png" % time.replace(":", ""))
	var row := [time]
	for surface: String in surfaces:
		var before := _mean(seen, surfaces[surface])
		var after := _mean(remembered, surfaces[surface])
		row.append("%.3f/%.3f=%.2f" % [after, before, after / before])
		if time == "noon":
			limits[surface] = maxf(LIMIT, after / before + SLACK) if surface == DARK else LIMIT
		if after >= limits[surface] * before and failure == "":
			failure = "%s is %.2f as bright remembered as in sight at %s" % [surface, after / before, time]
	print("\t".join(row))


func _picture(overlay: Material) -> Image:
	for node: Node in drive.view.land.get_children():
		if node is MeshInstance3D:
			node.material_overlay = overlay
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _mean(image: Image, pixels: Array) -> float:
	var sum := 0.0
	for at: Vector2i in pixels:
		var c := image.get_pixelv(at)
		sum += Vector3(c.r, c.g, c.b).dot(LUMA)
	return sum / pixels.size()


## The pixels of each perceived thing, by the paint on it: {"house light": [Vector2i, ...]}.
## Found by drawing one kind at a time in its bare vertex colours over a plain picture.
func _surfaces() -> Dictionary:
	var environment: Environment = drive.view.daylight.environment
	var tone := [environment.tonemap_mode, environment.glow_enabled, environment.ssao_enabled]
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.0
	environment.glow_enabled = false
	environment.ssao_enabled = false
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.vertex_color_use_as_albedo = true
	paint.vertex_color_is_srgb = true
	paint.disable_fog = true
	var black := StandardMaterial3D.new()
	black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	black.albedo_color = Color.BLACK
	black.disable_fog = true
	var known: Dictionary = drive.view.port.known_land()
	var kinds := {}
	for node: Node in drive.view.land.get_children():
		if node is MeshInstance3D and node.has_meta("cell"):
			var kind: String = known[node.get_meta("cell")].feature
			kinds.get_or_add(kind if kind != "" else "site", []).append(node)
	var plain := await _picture(black)
	var found := {}
	for kind: String in kinds:
		for node: MeshInstance3D in kinds[kind]:
			node.material_overlay = paint
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var painted := root.get_texture().get_image()
		for node: MeshInstance3D in kinds[kind]:
			node.material_overlay = black
		for y in range(0, painted.get_height(), STEP):
			for x in range(0, painted.get_width(), STEP):
				var c := painted.get_pixel(x, y)
				if c == plain.get_pixel(x, y):
					continue
				var bright := Vector3(c.r, c.g, c.b).dot(LUMA)
				var shade := "light" if bright > 0.55 else ("mid" if bright > 0.3 else "dark")
				found.get_or_add("%s %s" % [kind, shade], []).append(Vector2i(x, y))
	for surface: String in found.keys():
		if found[surface].size() < LEAST:
			found.erase(surface)
	environment.tonemap_mode = tone[0]
	environment.glow_enabled = tone[1]
	environment.ssao_enabled = tone[2]
	return found
