extends SceneTree
## The light follows the published clock and floor, and nothing else. Sweep the day
## minute by minute and check the first frame both at midnight and at the game's
## normal opening hour. daylight_journey_test.gd drives the journey through dusk and dawn.

const Driver := preload("res://explore/tests/driver.gd")
const PastCreature := preload("res://explore/tests/past_creature.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const JourneyStart := preload("res://explore/tests/journey_start.gd")
const WorldPort := preload("res://explore/world_port.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const Daylight := preload("res://explore/daylight.gd")
const LandView := preload("res://explore/land_view.gd")
const MINUTE_TICKS := 384
const DAY := 1440
## The minute of the day at which a new game opens.
const OPENS := 8 * 60
const UNIT := GocchaExplore.UNITS_PER_TILE
## Seconds of one advance call, the most ticks the world runs in one.
const CALL := 0.25
## The most any part of the light may change from one minute to the next: six real seconds.
const COLOUR_STEP := 0.025
const ENERGY_STEP := 0.05
const TURN_STEP := 2.5
## A shadow darker than this may not swing faster than a sun does.
const SEEN_SHADOW := 0.05
const SUN_STEP := 0.4

var drive: Driver
## The minute at which the driven journey began. The hour is worked out from it and the tick.
var began := OPENS
var saves := DirAccess.create_temp("daylight")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, _cases(), _finish, func(ran: int) -> String: return "daylight: %d cases" % ran)


func _cases() -> Array:
	return [_passes_gradually, _moods, _memory_sinks_with_the_light, _follows_the_compass,
			_reads_only_a_valid_clock, _fixed_below, _starts_at_night, _starts_lit]


func _finish() -> void:
	if drive:
		await drive.dispose()


## Every minute to the next, round midnight, in each part of the light.
func _passes_gradually() -> String:
	for at in DAY:
		var now := Daylight.look(at, false)
		var next := Daylight.look(at + 1, false)
		for key: String in ["ambient", "sun", "lamp", "glow", "haze", "memory"]:
			if _apart(now[key], next[key]) > COLOUR_STEP:
				return "%s jumps at minute %d" % [key, at]
		for key: String in ["ambient_energy", "sun_energy", "lamp_energy", "exposure", "white", "lamp_range"]:
			if absf(now[key] - next[key]) > ENERGY_STEP:
				return "%s jumps at minute %d" % [key, at]
		for i in 2:
			if _apart(now.sky[i], next.sky[i]) > COLOUR_STEP:
				return "the sky jumps at minute %d" % at
		var turn := _toward(now).angle_to(_toward(next))
		if rad_to_deg(turn) > TURN_STEP:
			return "the light turns %.1f degrees at minute %d" % [rad_to_deg(turn), at]
		if maxf(now.from[2], next.from[2]) > SEEN_SHADOW and rad_to_deg(turn) > SUN_STEP:
			return "a shadow swings %.1f degrees at minute %d" % [rad_to_deg(turn), at]
		# What render_checks.gd asks of any minute the game can be drawn in.
		if _toward(now).y <= 0 or now.sun.get_luminance() * now.sun_energy < 0.1:
			return "nothing lights the ground at minute %d" % at
	return ""


## Told apart without a clock: relations between the four times, not their values.
func _moods() -> String:
	var dawn := Daylight.look(5 * 60 + 30, false)
	var noon := Daylight.look(12 * 60, false)
	var evening := Daylight.look(17 * 60 + 30, false)
	var night := Daylight.look(0, false)
	for pair: Array in [[noon, dawn], [evening, dawn], [dawn, night], [noon, night]]:
		if _strength(pair[0]) <= _strength(pair[1]):
			return "the order of brightness is broken"
	if evening.sun.r - evening.sun.b < noon.sun.r - noon.sun.b + 0.1 or night.sun.b <= night.sun.r:
		return "evening is not warmer than noon, or night not cold"
	if evening.from[1] >= noon.from[1] - 10 or dawn.from[1] >= noon.from[1] - 10:
		return "the sun is not low at dawn and evening"
	if noon.lamp_energy > 0 or night.lamp_energy <= evening.lamp_energy:
		return "the lamp does not follow the dark"
	# v1's clock says morning from 5, its light from 6: in between it is neither night nor day.
	var five := _strength(Daylight.look(5 * 60, false))
	if five <= _strength(night) * 1.1 or five >= _strength(Daylight.look(6 * 60, false)):
		return "five o'clock is not on the way from night to morning"
	return ""


## The tone remembered things fade towards sinks with the light, or dark ones would be brighter
## than in sight. In noon's tone they were at 19, 20, 0 and 4 o'clock.
## memory_light.gd measures the pixels, which this cannot: it only holds the tones to what was measured.
func _memory_sinks_with_the_light() -> String:
	var noon: Color = Daylight.look(12 * 60, false).memory
	if noon != Color(0.14, 0.15, 0.21) or Daylight.look(0, true).memory != noon:
		return "noon or the floor below remembers in another tone"
	for at in DAY:
		var kept: float = Daylight.look(at, false).memory.get_luminance() / noon.get_luminance()
		if kept > (0.55 if at >= 19 * 60 or at <= 5 * 60 + 30 else 1.001):
			return "at minute %d memory keeps %.2f of noon's tone" % [at, kept]
	return ""


func _follows_the_compass() -> String:
	var morning := _toward(Daylight.look(7 * 60, false))
	var noon := _toward(Daylight.look(12 * 60, false))
	var evening := _toward(Daylight.look(17 * 60 + 30, false))
	# North is -Z and east +X, as the compass draws them.
	if morning.x < 0.5 or evening.x > -0.5 or noon.z < 0.5 or absf(noon.x) > 0.3:
		return "sun stands at %s, %s, %s" % [morning, noon, evening]
	var last := INF
	for at in range(5 * 60 + 45, 18 * 60 + 20):
		var yaw: float = Daylight.look(at, false).from[0]
		if yaw >= last:
			return "the sun turns back at minute %d" % at
		last = yaw
	return ""


func _reads_only_a_valid_clock() -> String:
	if Daylight.minute_of({"clock": {"hour": 23, "minute": 59}}) != 23 * 60 + 59 \
			or Daylight.minute_of({"clock": {"hour": 0, "minute": 0}}) != 0:
		return "misread a valid clock"
	for clock: Variant in [null, 5, {}, {"hour": 24, "minute": 0}, {"hour": 5, "minute": 60},
			{"hour": -1, "minute": 0}, {"hour": 5.0, "minute": 0}, {"hour": "5", "minute": 0}]:
		if Daylight.minute_of({"clock": clock}) != Daylight.UNTIMED:
			return "made a time of %s" % [clock]
	return "" if Daylight.minute_of({}) == Daylight.UNTIMED else "made a time of nothing"


func _fixed_below() -> String:
	for at in DAY:
		if Daylight.look(at, true) != Daylight.look(0, true):
			return "the hour reaches below ground at minute %d" % at
	return ""


## A game begun at midnight, before its first frame is drawn.
func _starts_at_night() -> String:
	var shipped := WorldPort.start_file
	JourneyStart.at(saves, 0, 0)
	began = 0
	var failure := _start()
	if failure == "" and drive.view.player.get_node("Lamp").light_energy <= 0:
		failure = "no lamp at midnight"
	await drive.dispose()
	WorldPort.start_file = shipped
	began = OPENS
	return failure


## The game as it starts, before its first frame is drawn.
func _starts_lit() -> String:
	var failure := _start()
	if failure == "" and drive.view.player.get_node("Lamp").light_energy > 0:
		failure = "the game opens by lamplight"
	return failure


func _start() -> String:
	var view: Node3D = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	var failure := _true()
	if failure == "":
		failure = RenderChecks.lighting(view)
	return failure


## From 23:50 over midnight, after the journey.
func _midnight() -> String:
	var seen := []
	for i in 20:
		_wait_until((23 * 60 + 50 + i) % DAY)
		var failure := _true()
		if failure != "":
			return failure
		seen.append(drive.view.port.snapshot.clock.day)
	return "" if seen[0] + 1 == seen[-1] else "midnight did not pass: %s" % [seen]


func _pause_holds_it() -> String:
	_wait_until(5 * 60 + 20)
	var port: RefCounted = drive.view.port
	drive.tap(KEY_SPACE)
	drive.frame()
	var held := _drawn()
	var commands: int = port.issued.size()
	for i in 240:
		drive.drag(MOUSE_BUTTON_RIGHT, Vector2(5, 0))
		drive.frame(0.1)
		if _drawn() != held:
			return "the light changed while the world was held, on turn %d" % i
	if not port.paused or port.issued.size() != commands:
		return "the light sent commands or the pause ended"
	drive.tap(KEY_SPACE)
	_wait_until(5 * 60 + 25)
	if _drawn() == held:
		return "the light stayed behind after the pause"
	return _true()


## Down and up again, and back to a journey saved at sunset, each read before any frame.
func _journey() -> String:
	var port: RefCounted = drive.view.port
	var failure := _walk_to_gate()
	if failure != "":
		return failure
	_wait_until(18 * 60)
	failure = _save()
	if failure != "":
		return failure
	var sunset := _drawn()
	_wait_until(20 * 60 + 30)
	if _drawn() == sunset:
		return "night did not fall"
	failure = await _load()
	if failure == "":
		failure = _true()
	if failure != "" or _drawn() != sunset:
		return "resumed at sunset under another light " + failure
	port = drive.view.port
	_stairs()
	if port.stairs.return_at == null:
		return "the stairs did not lead down"
	failure = _true()
	var rock := _drawn()
	_wait_until(21 * 60)
	if failure == "":
		failure = _true()
	if failure != "" or _drawn() != rock:
		return "the hour reached below ground " + failure
	failure = _save()
	if failure == "":
		failure = await _load()
	if failure != "" or _drawn() != rock:
		return "resumed below under another light " + failure
	_stairs()
	if drive.view.port.stairs.return_at != null:
		return "the stairs did not lead up"
	return _true()


## "" when the scene shows the light of the world's tick on this floor.
func _true() -> String:
	var view := drive.view
	var below: bool = view.port.stairs.return_at != null
	var expected := Daylight.look((began + int(view.port.snapshot.tick) / MINUTE_TICKS) % DAY, below)
	var daylight: Node = view.daylight
	var sun: DirectionalLight3D = view.get_node("Sun")
	var lamp: OmniLight3D = view.player.get_node("Lamp")
	var environment: Environment = daylight.environment
	if environment != view.get_viewport().find_world_3d().environment:
		return "the environment is not the one drawn"
	if (environment.background_mode == Environment.BG_SKY) == below:
		return "sky %s" % ("below ground" if below else "missing")
	for pair: Array in [[sun.light_color, expected.sun], [lamp.light_color, expected.lamp],
			[environment.ambient_light_color, expected.ambient], [environment.fog_light_color, expected.haze]]:
		if not pair[0].is_equal_approx(pair[1]):
			return "shows %s, the hour asks for %s" % pair
	for pair: Array in [[sun.light_energy, expected.sun_energy], [lamp.light_energy, expected.lamp_energy],
			[environment.tonemap_exposure, expected.exposure], [sun.shadow_opacity, expected.from[2]]]:
		if not is_equal_approx(pair[0], pair[1]):
			return "shows %s, the hour asks for %s" % pair
	var tone: Vector3 = LandView._filter(1.0).get_shader_parameter("tone")
	if not tone.is_equal_approx(Vector3(expected.memory.r, expected.memory.g, expected.memory.b)):
		return "remembers in %s, the hour asks for %s" % [tone, expected.memory]
	if rad_to_deg(sun.global_basis.z.angle_to(_toward(expected))) > 0.1:
		return "the sun stands at %s" % sun.global_basis.z
	if lamp.shadow_enabled or Vector2(lamp.global_position.x, lamp.global_position.z).distance_to(drive.here()) > 0.01:
		return "the lamp is not with the player"
	return ""


func _drawn() -> Array:
	var view := drive.view
	var environment: Environment = view.daylight.environment
	var sun: DirectionalLight3D = view.get_node("Sun")
	var lamp: OmniLight3D = view.player.get_node("Lamp")
	var sky: ShaderMaterial = environment.sky.sky_material
	return [environment.background_mode, environment.background_color, environment.ambient_light_color,
			environment.ambient_light_energy, environment.tonemap_exposure, environment.tonemap_agx_white,
			environment.fog_light_color, sun.global_basis, sun.light_color, sun.light_energy, sun.shadow_opacity,
			lamp.light_color, lamp.light_energy, lamp.omni_range, sky.get_shader_parameter("low"),
			sky.get_shader_parameter("high"), sky.get_shader_parameter("glow"), sky.get_shader_parameter("sunward")]


## Lets world time pass without drawing it, then draws one frame that adds none.
func _wait_until(minute: int) -> void:
	var port: RefCounted = drive.view.port
	var tick: int = port.snapshot.tick
	var left := posmod((minute - began) * MINUTE_TICKS - tick, DAY * MINUTE_TICKS)
	# Already in that minute (a step can overrun its start): stay, rather than wait a day.
	if left > (DAY - 1) * MINUTE_TICKS:
		left = 0
	for i in ceili(left / 16.0):
		port.advance(CALL)
	drive.frame(0.0)


func _walk_to_gate() -> String:
	var port: RefCounted = drive.view.port
	var marker: Vector3 = port.landmark_point()
	if not marker.is_finite():
		return "no guide to the entrance"
	# The beetle on the road comes to meet the walker and its body is in the way: go round it.
	var failure := PastCreature.walk(drive, Vector2(drive.here().x, marker.z + 4.0))
	for entity: Dictionary in port.snapshot.entities:
		if failure == "" and entity.visible and entity.kind == "dungeon_entrance":
			failure = PastCreature.walk(drive, Vector2(entity.position) / UNIT)
			break
	return failure if port.stairs.available else "could not reach the entrance " + failure


func _stairs() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = KEY_PERIOD
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)


func _save() -> String:
	var journey: Node = drive.view.get_node("JourneySave")
	drive.tap(KEY_F5)
	return "" if journey.notice.text.contains("保存しました") else "not saved: " + journey.notice.text


func _load() -> String:
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == null:
		return "nothing resumed"
	current_scene.set_process(false)
	drive = Driver.new(self, null, null, current_scene)
	return ""


static func _toward(look: Dictionary) -> Vector3:
	return Basis.from_euler(Vector3(-deg_to_rad(look.from[1]), deg_to_rad(look.from[0]), 0)).z


static func _apart(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


## Light on open ground, the lamp aside.
static func _strength(look: Dictionary) -> float:
	var up: float = sin(deg_to_rad(look.from[1]))
	return look.exposure * (look.sun.srgb_to_linear().get_luminance() * look.sun_energy * up
			+ look.ambient.srgb_to_linear().get_luminance() * look.ambient_energy)
