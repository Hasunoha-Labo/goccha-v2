extends SceneTree
## Offscreen film of one fight in the game a player starts, the blows only: a charge taken, a
## blow taken standing, one stepped out of, one sidestepped, one walked round, then the kill.
## The picture is the game's own, at the camera's own distance and
## pitch; only its direction is turned, as a player turns it. Arguments after `--`, all optional:
##   place=surface|dungeon   the first opponent, or the one down the first entrance
##   view=default|turned|behind|side
##       the camera as the game has it; turned half round; from behind the hero, who then hides
##       the most of the creature; from the side of the blow
##   pace=normal|slow   slow plays the blows at a quarter of their speed
##   only=charge,stand,stand_side_on,step_out,sidestep,walk_round,kill
## Writes /out/film/*.jpg and /out/film/log.tsv, one line a shot with what the public rows say
## and what is drawn. A run has 300 s, and each blow that lands costs the hero 8 of 36 health, so
## split slow and dungeon runs with `only`: those that land, then those that miss and the kill.
## Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const OUT := "/out/film"
const BEATS := ["charge", "stand", "stand_side_on", "step_out", "sidestep", "walk_round", "kill"]
const CHOICES := {
	"place": ["surface", "dungeon"],
	"view": ["default", "turned", "behind", "side"],
	"pace": ["normal", "slow"],
}
## The end of the warning, as much of it as the rush and a little more takes [ticks].
const WARNING := 22
## Frames shown after a blow lands, and after the creature falls, at full speed.
const AFTER := 8
const FALLEN := 75

var drive: Driver
var view: Node3D
var fight: RealFight
var chosen := {"place": "surface", "view": "default", "pace": "normal"}
var beats: Array = BEATS
var _log: FileAccess
var _shots := 0
## Set while a blow is watched to its end.
var _tail := false
## How fast the world was last asked to run, so it is asked once a change.
var _slow := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure := _read_arguments()
	if failure == "":
		DirAccess.make_dir_recursive_absolute(OUT)
		_log = FileAccess.open(OUT + "/log.tsv", FileAccess.WRITE)
		_log.store_line("shot\tbeat\ttick\tleft\tfoe_phase\thero_phase\thp\trange_m\tbearing_deg\tlunge_m\thidden\thero_px\tfoe_px\tcues")
		view = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		fight = RealFight.new(drive)
		fight.seconds = Driver.DT
		failure = await _play()
		await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("monster fight film: %d shots of %s, %s" % [_shots, beats, chosen])
	print("GOCCHA_MONSTER_FIGHT_FILM_OK")
	quit()


func _read_arguments() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument == "--capture":
			continue
		var parts := argument.split("=")
		if parts.size() == 2 and parts[0] == "only":
			beats = Array(parts[1].split(","))
			for beat: String in beats:
				if beat not in BEATS:
					return "no beat %s" % beat
		elif parts.size() == 2 and CHOICES.has(parts[0]) and parts[1] in CHOICES[parts[0]]:
			chosen[parts[0]] = parts[1]
		else:
			return "cannot read %s" % argument
	return ""


func _play() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "" and chosen.place == "dungeon":
		failure = await fight.kill()
		if failure == "":
			failure = await fight.descend()
		if failure == "":
			failure = await _look_round()
	fight.each = _shoot
	for beat: String in beats:
		if failure != "":
			return failure
		_aim_camera()
		failure = await fight.call(beat)
		if failure == "":
			_tail = true
			for i in (FALLEN if beat == "kill" else AFTER) * (4 if _slow else 1):
				await fight.step()
			_tail = false
	return failure if failure != "" or _shots > 0 else "nothing was filmed"


## Steps a little way each way from the stairs until an opponent is in sight.
func _look_round() -> String:
	for way: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
		fight.port.set_move(way)
		for i in 45:
			if fight.find() == "":
				fight.port.set_move(Vector2.ZERO)
				return ""
			await fight.step()
	fight.port.set_move(Vector2.ZERO)
	return fight.find()


## Turns the camera for the next blow and leaves it there until the one after.
func _aim_camera() -> void:
	var toward := -fight.apart().normalized()
	match chosen.view:
		"turned":
			drive.tap(KEY_C)
			var yaw := deg_to_rad(view.camera.yaw)
			drive.face(Vector2(sin(yaw), cos(yaw)))
		"behind":
			drive.face(toward)
		"side":
			drive.face(toward.orthogonal())


func _shoot() -> void:
	var foe := fight.foe()
	if foe.is_empty():
		return
	var left: int = foe.phase_end_tick - fight.port.snapshot.tick
	var watched: bool = _tail or foe.phase in ["strike", "hurt", "fallen"] or (foe.phase == "windup" and left <= WARNING)
	var slow: bool = watched and chosen.pace == "slow"
	if slow != _slow:
		_slow = slow
		var refused: String = fight.port._world.set_time_scale(1, 4 if slow else 1)
		if refused != "":
			push_error(refused)
	if not watched:
		return
	await RenderingServer.frame_post_draw
	var shot := "%04d_%s" % [_shots, fight.beat]
	if root.get_texture().get_image().save_jpg("%s/%s.jpg" % [OUT, shot], 0.92) != OK:
		push_error("could not write " + shot)
	_shots += 1
	var creature: Node3D = view.combat.creatures.get(fight.foe_id)
	if creature == null:
		return
	var hidden: float = Cover.hidden(Cover.drawn(creature, Probe.triangles(creature.skeleton)),
			Cover.drawn(view.player, Probe.triangles(view.player.skeleton())), view.camera).share
	var hero_px: Vector2 = view.camera.unproject_position(view.player.position)
	var foe_px: Vector2 = view.camera.unproject_position(creature.position)
	_log.store_line("\t".join([shot, fight.beat, str(fight.port.snapshot.tick), str(left), foe.phase, fight.me().phase,
		str(fight.me().hp), "%.3f" % fight.apart().length(), "%.1f" % rad_to_deg(fight.bearing()),
		"%.3f" % creature.observe().get("lunge", 0.0), "%.2f" % hidden, "%d,%d" % [hero_px.x, hero_px.y],
		"%d,%d" % [foe_px.x, foe_px.y], "%s/%s" % [fight.cues(fight.foe_id), fight.cues(0)]]))
