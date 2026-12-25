extends SceneTree
## Offscreen film of how enemies turn (#136), in the game's own start and region: the traveller
## walks round the beetle by the start and then round a bat of the crypt by it, not striking,
## while they come after the traveller and strike. From the camera's own place, then from close by.
## The same rule leads the traveller whatever the build does, so two builds can be laid side by side.
## A test only: nothing here is part of the game.
## Writes the film as film.gd does and /out/log.tsv, one line a frame. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const FPS := 30
## How far off the traveller goes round them [m].
const FAR := {"iron_beetle": 1.5, "cave_bat": 0.75}
const SECONDS := 3.0
## For how much of that the traveller walks, before standing for the blow.
const WALKS := 1.5
## Where the way to the bats is two tiles wide.
const ROOM := Vector2(16.5, 12.0)
## The crypt with one bat for its five, which together fill the passage and leave no way round one.
const FIVE := """"crypt": [
      {
        "enemy": "cave_bat",
        "count": 5"""
## The camera close by: how far off and how high.
const NEAR := 7.0
const HIGH := 34.0

var drive: Driver
var view: Node3D
var fight: RealFight
var film := Film.new(FPS)
var _log: FileAccess


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_log = FileAccess.open("/out/log.tsv", FileAccess.WRITE)
	_log.store_line("frame\tcut\ttick\tfoe\tphase\theading\tdrawn\toff\tapart\thp")
	RenderingServer.render_loop_enabled = false
	var dir := DirAccess.create_temp("foe_turn_film")
	var failure := EditedContent.put(dir.get_current_dir(), {"dungeons/dwellers": [FIVE, FIVE.replace("5", "1")]})
	if failure != "":
		push_error(failure)
		quit(1)
		return
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = 1.0 / FPS
	failure = film.finish(await _play())
	RenderingServer.render_loop_enabled = true
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("video frames: %d at %d fps" % [film.frames, FPS])
	print("GOCCHA_FOE_TURN_FILM_OK")
	quit()


func _play() -> String:
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure == "":
		failure = await fight.approach(FAR.iron_beetle)
	var met := drive.here()
	if failure == "":
		failure = await _round("beetle")
	if failure == "":
		failure = await _fell()
	# The entrance is in sight from the way one came by, not from wherever the fight led.
	if failure == "":
		failure = drive.walk_to(met, func() -> String: return "")
	if failure == "":
		failure = await fight.descend()
	if failure != "":
		return "%s; at %s, %s" % [failure, drive.here(), fight.me().phase]
	for goal in CryptByStart.BATS:
		for i in RealFight.FRAMES:
			var way := goal - drive.here()
			if way.length() < 0.12 or _stirs():
				break
			fight.port.set_move(way.normalized())
			await fight.step()
	# Back to where the passage is wide enough to go round it, no faster than it follows.
	for i in RealFight.FRAMES:
		var way := ROOM - drive.here()
		var near: bool = _stirs() and fight.apart().length() < FAR.cave_bat + 0.4
		if near and way.length() < 0.2:
			return await _round("bat")
		fight.port.set_move(way.normalized() if way.length() >= 0.2 else Vector2.ZERO)
		await fight.step()
	return "no bat came: %s at %s" % [fight.me().phase, drive.here()]


## Out of the picture, or it would come along to the stairs.
func _fell() -> String:
	for i in RealFight.FRAMES:
		if fight.foe().get("phase", "") == "fallen":
			return ""
		if fight.foe().is_empty():
			return "the beetle is out of sight"
		if fight.port.query_attack(fight.foe_id) == "":
			drive.tap(KEY_J)
		elif fight.apart().length() > 1.0:
			fight.port.set_move(-fight.apart().normalized())
		await fight.step()
		fight.port.set_move(Vector2.ZERO)
	return "the beetle still stands"


## Whether a bat has noticed the traveller: the nearest of those is the one to go round.
func _stirs() -> bool:
	var nearest := INF
	for row: Dictionary in fight.port.objects.combatants:
		var away := Vector2(row.position - fight.me().position).length()
		if row.kind == "cave_bat" and row.phase not in ["idle", "fallen"] and away < nearest:
			nearest = away
			fight.foe_id = row.observed_id
	return nearest < INF


func _round(cut: String) -> String:
	var distance: float = view.camera.distance
	var pitch: float = view.camera.pitch
	var side := 1.0
	var stood := 0
	var last := Vector2.INF
	for near: bool in [false, true]:
		if near:
			view.camera.distance = NEAR
			view.camera.pitch = HIGH
		for i in roundi(SECONDS * FPS):
			var foe := fight.foe()
			if foe.is_empty() or fight.me().phase == "fallen":
				return "%s: nobody to go round" % cut
			var out := fight.apart()
			var inward := out.normalized() * (out.length() - float(FAR[foe.kind]))
			# A wall in the way: round the other side.
			stood = stood + 1 if i < WALKS * FPS and drive.here().distance_to(last) < 0.01 else 0
			last = drive.here()
			if stood > 4:
				side = -side
				stood = 0
			var round := (side * out.normalized().orthogonal() - 1.5 * inward).limit_length(1.0)
			fight.port.set_move(round if i < WALKS * FPS else Vector2.ZERO)
			RenderingServer.render_loop_enabled = true
			drive.frame(1.0 / FPS)
			await RenderingServer.frame_post_draw
			film.add(root.get_texture().get_image())
			RenderingServer.render_loop_enabled = false
			_tell(cut + (" near" if near else ""))
	view.camera.distance = distance
	view.camera.pitch = pitch
	fight.port.set_move(Vector2.ZERO)
	return ""


func _tell(cut: String) -> void:
	var foe := fight.foe()
	if foe.is_empty() or not view.combat.creatures.has(fight.foe_id):
		return
	var out := fight.apart()
	var off := angle_difference(foe.heading, atan2(out.x, out.y))
	_log.store_line("\t".join([film.frames, cut, fight.port.snapshot.tick, foe.kind, foe.phase, "%.3f" % foe.heading,
		"%.3f" % view.combat.creatures[fight.foe_id].rotation.y, "%.3f" % off, "%.2f" % out.length(), fight.me().hp]))
