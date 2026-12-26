extends SceneTree
## Offscreen film of what lives in an abandoned mine, in the nearest one of the region of SEED: the
## first group of slimes and of cave spiders the fighter comes upon. They notice, come and strike once
## unanswered; from then on the fighter strikes at every chance. The film goes on when the first of a
## group has fallen; the rest of it, and the way to the next, are played without being drawn. The
## picture is the game's own, at its own speed and from the camera's own place. A test only: nothing
## here is part of the game.
## With `-- --near` the camera comes as near as a player can bring it, for looking at bodies and feet.
## Writes the film as film.gd does, /out/<kind>.png half-way through its first windup, and
## /out/log.tsv, one line a frame with what the public rows say. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const WorldPort := preload("res://explore/world_port.gd")
const FPS := 30
const SEED := 14
const MOUTH := Vector2(1119.5, 1112.5)
## Whom to meet, and where the way there turns: from the foot of the stairs, then from the first fight.
const MEETINGS := [
	["slime", [Vector2(9.0, 27.0), Vector2(8.0, 19.0)]],
	["cave_spider", [Vector2(11.0, 17.0), Vector2(17.0, 17.0)]],
]
## From how near they are filmed [m].
const FILMED_FROM := 7.0
## How near the fighter goes to one that has not noticed yet [m].
const NEAR := 1.2
const FALLEN_SECONDS := 2.0
## From seeing something to pressing a key [ticks], about 0.22 s.
const REACTION := 14
## A frame of what is not drawn [s], and more of them than the way to the mine takes.
const UNDRAWN := 0.1
const WAY_FRAMES := 6000

var drive: Driver
var view: Node3D
var fight: RealFight
var film := Film.new(FPS)
var _log: FileAccess
var _struck := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	RenderingServer.render_loop_enabled = false
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tstep\ttick\tkind\tcreature\thero\thp\tapart_m\tcues")
	var begun := WorldPort.begin(SEED)
	var failure: String = begun.get("error", "")
	if failure == "":
		view = load(Driver.SCENE).instantiate()
		view.world = begun.world
		view.get_node("JourneySave").path = DirAccess.create_temp("mine").get_current_dir().path_join("journey")
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		fight = RealFight.new(drive)
		fight.seconds = UNDRAWN
		failure = await _play()
		if film.frames > 0:
			failure = film.finish(failure)
		RenderingServer.render_loop_enabled = false
		await drive.dispose()
		RenderingServer.render_loop_enabled = true
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_%s_OK" % get_script().resource_path.get_file().get_basename().to_upper())
	quit()


func _play() -> String:
	var failure := ""
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		failure = await _go(MOUTH)
	if failure != "":
		return failure
	if not fight.port.stairs.available:
		return "no way in at %s" % drive.here()
	fight.take_stairs_down()
	drive.tap(KEY_C)
	for i in FPS:
		await fight.step()
	if fight.port.stairs.return_at == null:
		return "the stairs did not lead down"
	if OS.get_cmdline_user_args().has("--near"):
		for i in 20:
			drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	for meeting: Array in MEETINGS:
		failure = await _meet(meeting[0], meeting[1])
		if failure != "":
			return "%s: %s" % [meeting[0], failure]
	return ""


## Has the world walk the fighter to `goal`, until there or until `met`.
func _go(goal: Vector2, met := Callable()) -> String:
	fight.beat = "walk"
	if not fight.port.move_to(Vector3(goal.x, 0, goal.y)):
		return "the walk to %s was refused" % goal
	for i in WAY_FRAMES:
		await fight.step()
		if met.is_valid() and met.call():
			fight.port.stop()
			return ""
		if fight.port.snapshot.player.destination == null:
			return "" if drive.here().distance_to(goal) < 1.0 else "the walk to %s ended at %s" % [goal, drive.here()]
	return "still on the way to %s at %s" % [goal, drive.here()]


## The nearest of its kind in sight that still stands becomes the opponent.
func _sees(kind: String, within := INF) -> bool:
	var nearest := within * RealFight.UNIT
	var found := 0
	for row: Dictionary in fight.port.objects.combatants:
		var away := Vector2(row.position - fight.me().position).length()
		if row.kind == kind and row.phase != "fallen" and away < nearest:
			nearest = away
			found = row.observed_id
	if found != 0:
		fight.foe_id = found
	return found != 0


func _meet(kind: String, way: Array) -> String:
	# Whoever is left of those met before.
	while fight.foe_id != 0 and _sees(fight.foe().kind):
		var left := await _fell_one(fight.foe().kind)
		if left != "":
			return left
	for at: Vector2 in way:
		var failure := await _go(at, _sees.bind(kind, FILMED_FROM))
		if failure != "":
			return failure
		if _sees(kind, FILMED_FROM):
			break
	if not _sees(kind, FILMED_FROM):
		return "none in sight at %s: %s" % [drive.here(), fight.port.objects.combatants]
	fight.beat = kind
	fight.seconds = 1.0 / FPS
	RenderingServer.render_loop_enabled = true
	fight.each = _shoot.bind(kind)
	var failure := await _fell_one(kind)
	if failure == "":
		for i in roundi(FALLEN_SECONDS * FPS):
			await fight.step()
	fight.each = Callable()
	RenderingServer.render_loop_enabled = false
	fight.seconds = UNDRAWN
	return failure


## Walks up until they come, stands for the first blow, then strikes the nearest whenever a person could.
func _fell_one(kind: String) -> String:
	var due := -1
	for i in RealFight.FRAMES:
		if fight.me().phase == "fallen":
			return "the fighter fell"
		if fight.foe().get("phase", "") == "fallen":
			return ""
		if not _sees(kind):
			return "it left sight"
		var tick: int = fight.port.snapshot.tick
		if not _struck.has(kind) or fight.port.query_attack(fight.foe_id) != "":
			due = -1
		elif due < 0:
			due = tick + REACTION
		elif tick >= due:
			drive.tap(KEY_J)
			due = -1
		var far: bool = fight.apart().length() > NEAR and fight.foe().phase == "idle"
		fight.port.set_move(-fight.apart().normalized() if far else Vector2.ZERO)
		await fight.step()
	return "it still stands"


func _shoot(kind: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	film.add(image)
	var foe := fight.foe()
	if foe.get("phase", "") == "strike":
		_struck[kind] = true
	elif foe.get("phase", "") == "windup" and not _struck.has(kind) \
			and 2 * fight.port.snapshot.tick <= foe.phase_start_tick + foe.phase_end_tick:
		image.save_png("/out/%s.png" % kind)
	var told := [[], []] if foe.is_empty() else [fight.cues(fight.foe_id), fight.cues(0)]
	_log.store_line("\t".join([str(film.frames), fight.beat, str(fight.port.snapshot.tick), kind, foe.get("phase", "-"), fight.me().phase,
			str(fight.me().hp), "-" if foe.is_empty() else "%.3f" % fight.apart().length(), "%s/%s" % told]))
