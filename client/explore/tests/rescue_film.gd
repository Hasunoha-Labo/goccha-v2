extends SceneTree
## Offscreen film of a journey that ends in a fall and goes on, in the game a player starts: the
## whole kit in the bag, blows taken until the traveller falls, the result, waking in the town, a
## rest until the wounds close, the way back on foot, the opponent beaten where it still stands and
## everything taken back out of the sack it lay in. Keys and clicks do everything but choose the
## way, which the game is told. Arguments after `--`:
##   place=surface|dungeon   the opponent by the start, or the first one down the nearest entrance
##   shots=<first>-<last>    which pictures of the whole journey to draw, to film it in several runs
## Writes /out/film/*.jpg at 15 a second of play and /out/film/log.tsv, one line a frame. Long
## walks are filmed at eight times the speed and the rest at thirty-two. A run has 300 s. Through
## tools/offscreen/run.sh with --fixed-fps 15, so that a notice stays as long as it does in play;
## without a display it plays the same journey and writes no pictures.

const Driver := preload("res://explore/tests/driver.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const OUT := "/out/film"
## Where a walk back ends if an opponent stands there [tiles].
const WARY := 5.0
## How far from what lies there the traveller stops to look at it [tiles].
const BESIDE := 1.5
const UNIT := float(GocchaExplore.UNITS_PER_TILE)
## Frames of play for one picture: a loaded machine draws no more in the time a run has.
const PACE := 2
const FAST := 8
const RESTING := 32
## Walks longer than this are filmed fast [tiles].
const LONG := 24.0

var drive: Driver
var view: Node3D
var port: RefCounted
var fight: RealFight
var place := "surface"
var beat := ""
var _saves := DirAccess.create_temp("film")
var _blind := DisplayServer.get_name() == "headless"
var _out := OUT
var _log: FileAccess
var _shots := 0
var _frames := 0
var _wanted := Vector2i(0, 1 << 30)
var _every := 1


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("place="):
			place = argument.trim_prefix("place=")
		elif argument.begins_with("shots="):
			var ends := argument.trim_prefix("shots=").split("-")
			_wanted = Vector2i(ends[0].to_int(), ends[1].to_int())
	if _blind:
		_out = OS.get_user_data_dir()
	DirAccess.make_dir_recursive_absolute(_out)
	_log = FileAccess.open(_out + "/log.tsv", FileAccess.WRITE)
	_log.store_line("shot\tbeat\ttick\thp\tphase\tat\tbag\tground\tspeed")
	view = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = _saves.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	port = view.port
	# The game's own reach for things, not the driver's.
	view.pickup.take_within = view._taking.take_within_percent / 100.0
	view.orders.take_within = view.pickup.take_within
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.seconds = Driver.DT
	var failure := await _play()
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("rescue film: %d shots at %s" % [_shots, place])
	print("GOCCHA_RESCUE_FILM_OK")
	quit()


func _play() -> String:
	var failure := await _gather("kit", 0)
	for key: String in ["sword", "vest"]:
		for row: Dictionary in port.objects.bag.items:
			if failure == "" and row.appearance == key and row.identified and not row.equipped:
				failure = await fight.wear(row.observed_id)
				break
	if failure == "" and place == "dungeon":
		failure = fight.find()
		if failure == "":
			failure = await fight.kill()
		if failure == "":
			failure = await fight.descend()
		if failure == "":
			failure = CryptByStart.go(port, CryptByStart.DOWN[0], drive.frame.bind(fight.seconds))
		if failure == "":
			fight.take_stairs_down()
			await fight.step()
			failure = CryptByStart.go(port, CryptByStart.BATS, drive.frame.bind(fight.seconds))
	if failure != "":
		return failure
	drive.tap(KEY_F5)
	await _bag("bag_before")
	await _film("before", 20)
	failure = fight.find()
	if failure != "":
		return failure
	fight.each = _shoot
	beat = "fight"
	for i in 12:
		if fight.me().phase == "fallen":
			break
		failure = await fight.stand()
	fight.each = Callable()
	if fight.me().phase != "fallen":
		return "still standing: " + failure
	var fell_at: Vector2i = port.snapshot.player.position
	var stair: Variant = port.stairs.return_at
	await _film("fallen", 30)
	await _film("result", 150)
	if not view.defeat.visible:
		return "no result was shown"
	var carried: Array = port.objects.bag.items
	var told: Dictionary = port.query_rescue()
	drive.click(MOUSE_BUTTON_LEFT, view.defeat._wake.get_global_rect().get_center())
	await _film("awake", 120)
	await _bag("bag_after")
	beat = "rest"
	_every = RESTING
	for i in 6000:
		if fight.me().hp >= fight.me().max_hp:
			break
		drive.frame()
		await _shoot()
	_every = 1
	# Back the way it came, under the same rules of travel as a click.
	beat = "walk_back"
	failure = await _travel(told.place)
	if failure == "" and stair != null:
		if not port.stairs.available:
			return "not at the entrance"
		view._take_stairs()
		await _film("downstairs", 20)
		failure = CryptByStart.go(port, CryptByStart.DOWN[0], drive.frame.bind(fight.seconds))
		if failure == "":
			view._take_stairs()
			await _film("downstairs", 20)
			failure = await _travel(fell_at)
	if failure != "":
		return failure
	if fight.find() == "":
		fight.each = _shoot
		beat = "fight_again"
		# It comes to the traveller, so that it does not fall on the things.
		for i in 240:
			if fight.foe().is_empty() or fight.apart().length() < fight.reach():
				break
			await fight.step()
		failure = await fight.kill()
		fight.each = Callable()
		if failure == "":
			beat = "to_the_sack"
			var aside := Vector2(port.snapshot.player.position - fell_at).normalized() * BESIDE * UNIT
			failure = await _travel(fell_at + Vector2i(aside))
		if failure != "":
			return failure
	await _film("sack", 60)
	failure = await _open_sack()
	if failure != "":
		return failure
	await _film("gathered", 20)
	await _bag("bag_again")
	return "" if _missing(carried).is_empty() else "did not come back: %s" % [_missing(carried)]


## The rows of `own` that the bag does not hold in full.
func _missing(own: Array) -> Array:
	var now := {}
	for row: Dictionary in port.objects.bag.items:
		now[row.observed_id] = row.count
	return own.filter(func(row: Dictionary) -> bool: return now.get(row.observed_id, 0) < row.count).map(
			func(row: Dictionary) -> String: return row.name)


## A click on the sack, the walk up to it, the window on what is in it, and R for all of it.
func _open_sack() -> String:
	if port.objects.sacks.size() != 1:
		return "not one sack: %s" % [port.objects.sacks]
	var drawn: Node3D = view.sacks.shown(port.objects.sacks[0].observed_id)
	var at := _shown(view.camera.unproject_position(drawn.position + Vector3.UP * 0.25))
	if not at.is_finite():
		return "nothing of the sack shows"
	drive.click(MOUSE_BUTTON_LEFT, at)
	beat = "to_the_sack"
	for i in 200:
		if view.loot.visible:
			break
		drive.frame()
		await _shoot()
	if not view.loot.visible:
		return "the sack did not open"
	await _film("open_sack", 90)
	drive.tap(KEY_R)
	return "" if port.objects.sacks.is_empty() else "something is left in the sack"


## The nearest pixel to `around` that shows the sack, or INF: the opponent may have died over it.
func _shown(around: Vector2) -> Vector2:
	for ring in range(0, 60, 3):
		for step in 12:
			var at := around + Vector2.from_angle(step * TAU / 12) * ring
			if view.pointer.at(at).get("kind") == view.WorldPointer.SACK:
				return at
	return Vector2.INF


## The thing on the ground that G means, or 0; what holds goods is not one.
func _offered() -> int:
	return 0 if view.pickup.holder != 0 else view.pickup.marked()


## G until nothing is offered, each as the player sees it: the walk up, the kneel, the hand.
func _gather(what: String, every: int) -> String:
	beat = what
	for i in 40:
		if port.objects.items.is_empty() or _offered() == 0:
			return ""
		var before: int = port.objects.bag.items.size() + port.objects.items.size()
		drive.tap(KEY_G)
		for step in 60:
			drive.frame()
			if every > 0:
				await _shoot()
			if port.objects.bag.items.size() + port.objects.items.size() != before or (step > 20 and _offered() != 0):
				break
	return "" if _offered() == 0 else "%d things are still lying" % port.objects.items.size()


func _travel(to: Vector2i) -> String:
	if not port.move_to(Vector3(to.x, 0, to.y) / UNIT):
		return "no way back"
	if Vector2(port.snapshot.player.position - to).length() > LONG * UNIT:
		_every = FAST
	for i in 9000:
		drive.frame()
		await _shoot()
		var at: Vector2i = port.snapshot.player.position
		if fight.find() == "" and fight.apart().length() < WARY:
			port.set_move(Vector2.ZERO)
			_every = 1
			return ""
		if port.snapshot.player.get("destination") == null:
			_every = 1
			return "" if Vector2(at - to).length() < UNIT else "stopped short, %s of %s" % [at, to]
	return "never arrived"


func _bag(what: String) -> void:
	drive.tap(KEY_TAB)
	await _film(what, 45)
	drive.tap(KEY_TAB)
	drive.frame(0.0)


func _film(what: String, frames: int) -> void:
	beat = what
	for i in frames:
		drive.frame()
		await _shoot()


func _shoot() -> void:
	_frames += 1
	if _frames % (_every * PACE) != 0:
		return
	var drawn := not _blind and _shots >= _wanted.x and _shots <= _wanted.y
	RenderingServer.render_loop_enabled = drawn
	if not drawn:
		await process_frame
		_note()
		return
	await RenderingServer.frame_post_draw
	var shot := "%05d" % _shots
	if root.get_texture().get_image().save_jpg("%s/%s.jpg" % [_out, shot], 0.9) != OK:
		push_error("could not write " + shot)
	_note()


func _note() -> void:
	var shot := "%05d" % _shots
	_shots += 1
	var me := fight.me()
	_log.store_line("\t".join([shot, beat, port.snapshot.tick, me.hp, me.phase, port.snapshot.player.position,
		port.objects.bag.items.size(), port.objects.items.size() + port.objects.sacks.size(), _every].map(str)))
