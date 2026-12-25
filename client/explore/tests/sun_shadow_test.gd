extends SceneTree
## How far the sun's shadows reach, for every setting and every view the wheel and a drag can give:
## the player and what stands near keep their shadow however far the camera is pulled back, no
## shadow gets coarser at the normal distance, and without shadows nothing but the shadows changes.
## What that looks like needs pixels: sun_shadow_shot.gd.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const Graphics := preload("res://explore/graphics/graphics.gd")
## Ground around the player that keeps its shadows, by setting [m]: at "near" hardly more than
## the player's own feet, as at the normal distance.
const AROUND: Array[float] = [0.0, 0.1, 10.0]
const VIEWS := 12

var drive: Driver
var _dir := DirAccess.create_temp("sun_shadow")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Graphics.path = _dir.get_current_dir().path_join("graphics.cfg")
	drive = Driver.new(self, ScriptedWorld.new(ScriptedWorld.meadow(Vector2i(24, 16)), Vector2(12.5, 8.5)))
	drive.frame()
	await CaseRunner.run(self, [_reaches_the_player, _follows_a_new_setting, _loses_only_the_shadows],
			drive.dispose, func(ran: int) -> String: return "sun shadows: %d cases" % ran)


func _sun() -> DirectionalLight3D:
	return drive.view.get_node("Sun")


## "" when the shadows are whole, not yet fading, on the ground around the player.
func _whole(setting: int) -> String:
	var camera: Camera3D = drive.view.camera
	var sun := _sun()
	var whole := sun.directional_shadow_max_distance * sun.directional_shadow_fade_start
	for i in 16:
		var at: Vector3 = drive.view.player.global_position + Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 16) * AROUND[setting]
		var depth := -camera.to_local(at).z
		if depth > whole:
			return "%s: shadows fade from %.2f m, the ground %.1f m from the player is at %.2f m (camera %.1f m, tilt %.0f)" % [
					["none", "near", "far"][setting], whole, AROUND[setting], depth, camera.distance, camera.pitch]
	if camera.distance <= camera.QUARTER_DISTANCE and sun.directional_shadow_max_distance != Graphics.SHADOW[setting]:
		return "at %.1f m the shadows reach %.1f m, which is another detail than %.1f m" % [
				camera.distance, sun.directional_shadow_max_distance, Graphics.SHADOW[setting]]
	return ""


## Wheels through the whole range and turns and tilts the view at each stop.
func _reaches_the_player() -> String:
	var random := RandomNumberGenerator.new()
	random.seed = 74
	var camera: Camera3D = drive.view.camera
	var seen := Vector2(INF, 0.0)
	for setting: int in [1, 2]:
		drive.view.graphics.choose("shadows", setting)
		for button: MouseButton in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
			var last := -1.0
			while camera.distance != last:
				last = camera.distance
				for i in VIEWS:
					camera.yaw = random.randf_range(-180.0, 180.0)
					camera.pitch = [camera.PITCH_RANGE.x, camera.PITCH_RANGE.y][i] if i < 2 else random.randf_range(camera.PITCH_RANGE.x, camera.PITCH_RANGE.y)
					drive.frame(0.0)
					var failure := _whole(setting)
					if failure != "":
						return failure
				seen = Vector2(minf(seen.x, last), maxf(seen.y, last))
				drive.wheel(button)
				# The very frame after the wheel, before anything else happens.
				drive.frame(0.0)
				var failure := _whole(setting)
				if failure != "":
					return "right after the wheel, " + failure
	return "" if seen == camera.DISTANCE_RANGE else "the wheel reached only %s" % seen


## A setting changed in the pause menu shows at once, without a frame of the world.
func _follows_a_new_setting() -> String:
	var camera: Camera3D = drive.view.camera
	for distance: float in [camera.DISTANCE_RANGE.y, camera.QUARTER_DISTANCE]:
		camera.distance = distance
		drive.frame(0.0)
		for setting: int in [1, 2, 0, 2]:
			drive.view.graphics.choose("shadows", setting)
			var failure := _whole(setting) if setting > 0 else ""
			if failure != "":
				return failure
	return ""


## The renderer draws a sun with shadows in another way than one without, and lighter; so the sun
## has to stay one with shadows, and the same in all else.
func _loses_only_the_shadows() -> String:
	var lights := []
	for setting in 3:
		drive.view.graphics.choose("shadows", setting)
		drive.frame(0.0)
		var sun := _sun()
		if (sun.shadow_caster_mask != 0) != (setting > 0):
			return "setting %d: shadows of the layers %x" % [setting, sun.shadow_caster_mask]
		lights.append([sun.visible, sun.shadow_enabled, sun.light_energy, sun.light_color, sun.shadow_opacity, sun.global_basis])
	return "" if lights[0] == lights[2] and lights[1] == lights[2] and lights[2][1] else "the setting changes the sun itself: %s" % [lights]
