extends SceneTree
## Offscreen film of both kinds of enemy a player first meets: the game's own start and region,
## the beetle by the start, then down the stairs nearest to it to the room where the cave bats wait.
## The picture is the game's own, at its own speed and from the camera's own place. The fighter
## answers what it sees no sooner than a person could, and the same way whatever comes of it:
##   the beetle: a blow on its windup, one of its blows stepped out of, then a blow on every windup
##   the bats: a blow at the nearest whenever one is in reach, until none is left
## A test only: nothing here is part of the game.
## Writes the film as film.gd does and /out/log.tsv, one line a frame with what the public rows
## say. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const FPS := 30
## The way from the landing of the crypt by the start to the bats' room, clear of the beetle:
## where it turns, in tiles. It holds for the region of WorldPort.SEED alone.
const WAY: Array[Vector2] = [Vector2(13, 19), Vector2(14, 19), Vector2(14, 16), Vector2(17, 16), Vector2(17, 15),
	Vector2(30, 15), Vector2(30, 16), Vector2(36, 16), Vector2(36, 24)]
## The film begins as the last corner but one is passed.
const FILMED_FROM := 7
const FALLEN_SECONDS := 2.0
## A bat that stays away is walked up to until it is this near [m].
const MET_AT := 1.6
## From seeing something to pressing a key [ticks], about 0.22 s.
const REACTION := 14

var drive: Driver
var view: Node3D
var fight: RealFight
var _log: FileAccess
var _shots := 0
var film := Film.new(FPS)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tstep\ttick\tbat\thero\thp\tapart_m\tcues")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	var failure := await _play()
	failure = film.finish(failure)
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_%s_OK" % get_script().resource_path.get_file().get_basename().to_upper())
	quit()


func _play() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		fight.each = _shoot
		fight.beat = "approach"
		failure = await fight.approach(RealFight.BAIT)
	if failure == "":
		failure = await _strike_on_windup()
	if failure == "":
		failure = await _step_away()
	if failure == "":
		failure = await _strike_every_windup()
	await _rest()
	fight.each = Callable()
	if failure == "":
		failure = await fight.descend()
	if failure != "":
		return failure
	fight.foe_id = 0
	for i in WAY.size():
		if i == FILMED_FROM:
			fight.each = _shoot
		failure = await _walk_to(WAY[i] + Vector2(0.5, 0.5))
		if failure != "":
			return failure
		if _bat_stirs():
			break
	if not _bat_stirs():
		return "no bat came"
	failure = await _fight_the_bats()
	await _rest()
	return failure


## Stands as they come and strikes whichever is nearest as soon as a person could, walking up to
## one that stays away, until none is left.
func _fight_the_bats() -> String:
	fight.beat = "bats"
	var due := -1
	for i in RealFight.FRAMES:
		var nearest := INF
		for row: Dictionary in fight.port.objects.combatants:
			var away := Vector2(row.position - fight.me().position).length()
			if row.kind == "cave_bat" and row.phase != "fallen" and away < nearest:
				nearest = away
				fight.foe_id = row.observed_id
		if fight.me().phase == "fallen":
			return "the bats felled the fighter"
		if _down():
			return ""
		var tick: int = fight.port.snapshot.tick
		if fight.port.query_attack(fight.foe_id) != "":
			due = -1
		elif due < 0:
			due = tick + REACTION
		elif tick >= due:
			drive.tap(KEY_J)
			due = -1
		var far: bool = fight.apart().length() > MET_AT and fight.foe().phase == "idle"
		fight.port.set_move(-fight.apart().normalized() if far else Vector2.ZERO)
		await fight.step()
	return "bats still stand"


func _down() -> bool:
	return fight.foe().get("phase", "") == "fallen"


## Lets `ticks` go by, standing.
func _wait(ticks: int) -> String:
	var until: int = fight.port.snapshot.tick + ticks
	return await fight._walk_until(func() -> bool: return fight.port.snapshot.tick >= until)


## Stands until the creature raises its next blow, and walks up to one that no longer comes: it
## keeps to its own ground, and a step back may have left that.
func _see_windup(since: int) -> String:
	return await fight._walk_until(fight._in_windup(since), func() -> Vector2:
		return -fight.apart().normalized() if fight.foe().phase == "idle" else Vector2.ZERO)


## Sees the next windup, strikes as soon as a person could and stands until one of them is hit.
func _strike_on_windup() -> String:
	fight.beat = "strike_on_windup"
	var failure := await _see_windup(fight.port.snapshot.tick)
	if failure == "":
		failure = await _wait(REACTION)
	if failure != "":
		return failure
	var since: int = fight.port.snapshot.tick
	drive.tap(KEY_J)
	return await fight._walk_until(func() -> bool:
		return [fight.me(), fight.foe()].any(func(row: Dictionary) -> bool:
			return row.phase in ["hurt", "fallen"] and row.phase_start_tick > since) or fight.foe().phase == "recover")


## Sees the next windup, walks straight back as soon as a person could, until the blow has come.
func _step_away() -> String:
	fight.beat = "step_away"
	var since: int = fight.port.snapshot.tick
	var failure := await _see_windup(since)
	if failure == "":
		failure = await _wait(REACTION)
	if failure != "":
		return failure
	var away := fight.apart().normalized()
	return await fight._walk_until(fight._struck(since), func() -> Vector2: return away)


func _strike_every_windup() -> String:
	for blow in 8:
		var failure := await _strike_on_windup()
		if failure != "" or _down():
			return failure
	return "the creature still stands"


## Watches the fallen for a while.
func _rest() -> void:
	for i in roundi(FALLEN_SECONDS * FPS):
		await fight.step()


func _bat_stirs() -> bool:
	for row: Dictionary in fight.port.objects.combatants:
		if row.kind == "cave_bat" and row.get("visible", true):
			fight.foe_id = row.observed_id
			return row.phase != "idle"
	return false


## Holds the key toward `goal` until there, or until a bat stirs.
func _walk_to(goal: Vector2) -> String:
	fight.beat = "walk"
	for i in RealFight.FRAMES:
		var way := goal - Vector2(fight.me().position) / RealFight.UNIT
		if way.length() < 0.12 or _bat_stirs():
			fight.port.set_move(Vector2.ZERO)
			return ""
		fight.port.set_move(way.normalized())
		await fight.step()
	return "stuck on the way to %s" % goal


func _shoot() -> void:
	await RenderingServer.frame_post_draw
	_shots += 1
	film.add(root.get_texture().get_image(), _shots)
	var foe := fight.foe()
	var told := [[], []] if foe.is_empty() else [fight.cues(fight.foe_id), fight.cues(0)]
	_log.store_line("\t".join([str(_shots), fight.beat, str(fight.port.snapshot.tick), foe.get("phase", "-"), fight.me().phase,
		str(fight.me().hp), "-" if foe.is_empty() else "%.3f" % fight.apart().length(), "%s/%s" % told]))
