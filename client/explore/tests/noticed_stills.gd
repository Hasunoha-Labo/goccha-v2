extends SceneTree
## Stills of what the player notices from further off than 8 m (#265), at the start of the game's own
## region, after walks and with the wheel rolled back. Arguments after `--`:
##   to=<x>,<y>;...   walk to these places first, in metres east and south of the start
##   out=<n>          roll the wheel so far back first; 0 by default
##   yaw=<degrees>    turn the view by so much first
##   tilt=<degrees>   tilt it down by so much, up with less than 0
##   every=<s>        on the way too, tell it this often
## Writes /out/noticed.png. Prints all that is noticed there further off than 8 m: how far off it is and
## whether it lies in the picture. Without a display only the lines.
## Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Port := preload("res://explore/world_port.gd")
const Camera := preload("res://explore/free_camera.gd")
## The most one call advances the world by [s].
const CALL := 0.25
const WALK_WITHIN := 300.0
const NEAR := 8.0

var _asked := {"to": "", "out": "0", "yaw": "0", "tilt": "0", "every": "0"}
var _start := Vector2.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		var parts := argument.split("=")
		if parts.size() == 2 and _asked.has(parts[0]):
			_asked[parts[0]] = parts[1]
	var begun := Port.begin(Port.SEED)
	if begun.has("error"):
		push_error(begun.error)
		quit(1)
		return
	RenderingServer.render_loop_enabled = false
	root.size = Driver.game_window()
	var drive := Driver.new(self, begun.world)
	var view: Node3D = drive.view
	drive.frame(0.0)
	view.camera.yaw += _asked.yaw.to_float()
	view.camera.pitch = clampf(view.camera.pitch + _asked.tilt.to_float(), Camera.PITCH_RANGE.x, Camera.PITCH_RANGE.y)
	for i in _asked.out.to_int():
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_start = drive.here()
	for place: String in _asked.to.split(";", false):
		var goal := _start + Vector2(place.get_slice(",", 0).to_float(), place.get_slice(",", 1).to_float())
		if not view.port.move_to(view.land.on_ground(Vector3(goal.x, 0.0, goal.y), Vector3(goal.x, 0.0, goal.y))):
			push_error("no way to %s: %s" % [place, view.port.last_refusal])
			quit(1)
			return
		drive.frame(CALL)
		var gone := 0.0
		while view.port.snapshot.player.destination != null and gone < WALK_WITHIN:
			drive.frame(CALL)
			gone += CALL
			if _asked.every.to_float() > 0.0 and fposmod(gone, _asked.every.to_float()) < CALL:
				_tell(drive, true)
	# Until the figure stands and what came into sight on the way has gathered.
	for i in 12:
		drive.frame(CALL)
	_tell(drive, false)
	print("NOTICED camera %s" % [[view.camera.yaw, view.camera.pitch, view.camera.distance]])
	RenderingServer.render_loop_enabled = true
	if DisplayServer.get_name() != "headless":
		for i in 3:
			await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/noticed.png")
	print("GOCCHA_NOTICED_STILLS_OK")
	await drive.dispose()
	quit()


func _tell(drive: Driver, on_the_way: bool) -> void:
	var port: RefCounted = drive.view.port
	var camera: Camera3D = drive.view.camera
	var rows: Array[Dictionary] = []
	rows.append_array(port.snapshot.entities)
	for kind: String in port.objects:
		var told: Variant = port.objects[kind]
		if told is Array:
			for row: Variant in told:
				if row is Dictionary and row.has("position"):
					rows.append(row.merged({"kind": kind}))
	var found: Array[String] = []
	for row in rows:
		var at := Vector3(row.position.x, 0.0, row.position.y) / GocchaExplore.UNITS_PER_TILE
		var there: Vector3 = drive.view.land.on_ground(at, at)
		var away := Vector2(there.x, there.z).distance_to(drive.here())
		var pictured := camera.is_position_in_frustum(there)
		if away > NEAR and row.get("visible", true) and (pictured or not on_the_way or row.kind != "landmark"):
			found.append("%s %.0f m%s" % [row.get("settlement", row.kind), away, " in the picture" if pictured else ""])
	print("NOTICED %s m from the start: %s" % [drive.here() - _start, ", ".join(found)])
