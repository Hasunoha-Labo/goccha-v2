extends SceneTree
## Whatever keys follow each other, on flat ground of the game's own rules, and wherever the one stands
## whom it strikes, with any weapon: the figure points where the world has it, and its feet carry it
## there. A sole that lies on the ground stays where it is, but for what the body turns over it, and none
## goes into the ground.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Shares := preload("res://actor/tests/shares.gd")
const PLACE := Vector2(28.5, 35.5)
const NEAR := 1.2
const KEYS: Array[Key] = [KEY_UP, KEY_RIGHT, KEY_DOWN, KEY_LEFT]
const RATES: Array[float] = [1.0 / 30.0, 1.0 / 60.0, 1.0 / 144.0]
const ORDERS := 60
## How far the middle of a sole may go while all of it is down, over the whole of its stance, and how
## deep any corner may go [m]. The most seen in nine minutes of any keys was 0.007.
const SLIDES := 0.01
const SINKS := 0.004
## A sole is down below this [m].
const DOWN := 0.003
## What it strikes with, "" for the fist. Each goes round the one it strikes in so many parts.
const WEAPONS: Array[String] = ["sword", "spear", ""]
const PARTS := 8
## So near it comes to strike, and for so long it goes on being watched after a blow [m, s].
const CLOSE := 0.8
const AFTER := 0.3
## For so long at most it stands on neither sole in a blow, caught in the middle of a step or shoved [s].
const HANGS := 0.12
## The corners of a sole in heights of its ankle, the outer side first.
const CORNERS: Array[Vector3] = [Vector3(2, -1, 2.5), Vector3(-1, -1, 2.5), Vector3(2, -1, -1.5), Vector3(-1, -1, -1.5)]

var _drive: Driver
## Of each foot: its corners a frame ago, whether all of it was down, and how far it slid since.
var _was: Array = [[], []]
var _stood: Array[bool] = [false, false]
var _slid: Array[float] = [0.0, 0.0]
var _hung := 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# How long one lasts beside the one it strikes is the tests' own.
	var own := DirAccess.create_temp("own")
	var failure := OwnNumbers.put(own.get_current_dir())
	if failure != "":
		push_error(failure)
		quit(1)
		return
	await CaseRunner.run(self, _cases(), func() -> void: pass, func(_ran: int) -> String: return "")


func _cases() -> Array:
	var all := [_any_keys] + WEAPONS.map(func(weapon: String) -> Callable: return _blows.bind(weapon))
	return Shares.mine(get_script(), all)


func _any_keys() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 136
	var worst := _nothing()
	for rate in RATES:
		_drive = Driver.new(self)
		_stood = [false, false]
		var failure := _drive.walk_to(PLACE, func() -> String: return "")
		for i in ORDERS:
			if failure != "":
				break
			failure = _order(rng, rate, worst)
		await _drive.dispose()
		if failure != "":
			return "%d Hz: %s" % [roundi(1.0 / rate), failure]
	print("stances %d, at most %.3f m slid, %.3f m deep, %.0f rad turned" % [worst.stances, worst.slide, worst.deep, worst.turned])
	return "" if worst.stances > 500 and worst.turned > 100.0 else "too little to tell anything: %s" % worst


## With its back to the one it strikes, and every other way round: as it stands, or as it comes to a
## stand. It is struck itself meanwhile, as it may be.
func _blows(weapon: String) -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 136
	var worst := _nothing()
	for rate in RATES:
		var fight: RealFight = null
		for part in PARTS:
			var failure := ""
			if fight == null or fight.me().hp < 15 or fight.foe().get("phase", "fallen") == "fallen":
				if fight != null:
					await _drive.dispose()
				fight = RealFight.new(Driver.new(self, null, null, _game()))
				_drive = fight.drive
				_drive.frame(0.0)
				failure = await _arm(fight, weapon)
			if failure == "":
				failure = await _blow(fight, (part + rng.randf()) * TAU / PARTS, rng.randf_range(-0.1, 0.5), rate, worst)
			if failure != "":
				await _drive.dispose()
				return "%s, %d Hz, part %d: %s" % [weapon, roundi(1.0 / rate), part, failure]
		await _drive.dispose()
	print("%s: %s" % [weapon if weapon != "" else "fist", worst])
	return "" if worst.blows == PARTS * RATES.size() and worst.round > 3.0 else "too little to tell anything: %s" % worst


## The game as it starts, where there is somebody to strike.
func _game() -> Node3D:
	var game: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(game)
	game.set_process(false)
	return game


func _arm(fight: RealFight, weapon: String) -> String:
	fight.seconds = Driver.DT
	var failure := fight.find()
	for key: String in [weapon, "scale_armor"]:
		if failure == "" and key != "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	return failure


## One blow at who is `aside` of where it points, `after` so long [s]: below zero it still turns.
func _blow(fight: RealFight, aside: float, after: float, rate: float, worst: Dictionary) -> String:
	fight.seconds = Driver.DT
	var failure := await fight.approach(CLOSE)
	while failure == "" and fight.me().phase not in ["idle", "move"]:
		await fight.step()
	if failure != "":
		return failure
	# One tap: it goes on turning after that.
	fight.port.set_move((-fight.apart()).normalized().rotated(aside))
	_drive.frame(0.1)
	fight.port.set_move(Vector2.ZERO)
	_drive.frame(maxf(0.35 + after, 0.0) if after < 0.0 else 0.35)
	_stood = [false, false]
	if after > 0.0:
		failure = _watch(rate, after, worst)
	if failure != "":
		return failure
	var heading: float = _drive.view.player.observe().heading
	_drive.tap(KEY_J)
	var struck := false
	var left := AFTER
	while left > 0.0:
		failure = _watch(rate, rate, worst)
		if failure != "":
			return "struck %.0f degrees aside, in its %s: %s" % [rad_to_deg(aside), fight.me().phase, failure]
		struck = struck or fight.me().phase == "strike"
		left = left - rate if fight.me().phase in ["idle", "move", "hurt"] else AFTER
	if not struck:
		return "no blow came of it, %.2f m apart, it is in its %s" % [fight.apart().length(), fight.me().phase]
	worst.blows += 1
	worst.round = maxf(worst.round, absf(angle_difference(heading, _drive.view.player.observe().heading)))
	return ""


static func _nothing() -> Dictionary:
	return {"slide": 0.0, "deep": 0.0, "stances": 0, "turned": 0.0, "blows": 0, "round": 0.0, "hangs": 0.0}


## One set of keys held for a while, a tap as often as not, or none.
func _order(rng: RandomNumberGenerator, rate: float, worst: Dictionary) -> String:
	var held: Array[Key] = []
	var away := _drive.here() - PLACE
	if away.length() > NEAR:
		_drive.face(-away)
		held = [KEY_UP]
	elif rng.randf() < 0.8:
		var first := rng.randi() % 4
		held = [KEYS[first]]
		if rng.randf() < 0.3:
			held.append(KEYS[(first + 1) % 4])
	for key in held:
		_drive.hold(key, true)
	var failure := _watch(rate, rng.randf_range(0.02, 0.15) if rng.randf() < 0.3 else rng.randf_range(0.15, 0.7), worst)
	for key in held:
		_drive.hold(key, false)
	return failure


func _watch(rate: float, seconds: float, worst: Dictionary) -> String:
	var player: Node3D = _drive.view.player
	for i in ceili(seconds / rate):
		var yaw: float = player.observe().heading
		_drive.frame(rate)
		var shown: float = player.observe().heading
		worst.turned += absf(angle_difference(yaw, shown))
		var points: float = _drive.view.motion.heading()
		if absf(angle_difference(points, shown)) > 0.001:
			return "shown at %.3f, the world has it at %.3f" % [shown, points]
		var failure := _soles(player, worst)
		# Going it may leave the ground, but not to strike.
		var fighters: Array = _drive.view.port.objects.combatants
		var goes: bool = fighters.is_empty() or fighters[0].phase in ["idle", "move"]
		_hung = 0.0 if _stood.has(true) or goes else _hung + rate
		worst.hangs = maxf(worst.hangs, _hung)
		if failure != "" or worst.hangs > HANGS:
			return "%s, turned to %.2f of %.2f" % [worst, shown, _drive.view.port.snapshot.player.bound]
	return ""


## Notes how both soles moved since the last frame.
func _soles(player: Node3D, worst: Dictionary) -> String:
	for side in 2:
		var soles := _sole(player, "foot_l" if side == 0 else "foot_r")
		for corner: Vector3 in soles:
			worst.deep = maxf(worst.deep, -corner.y)
		var flat := soles.all(func(c: Vector3) -> bool: return c.y < DOWN)
		if flat and _stood[side]:
			_slid[side] += _middle(soles).distance_to(_middle(_was[side]))
			worst.slide = maxf(worst.slide, _slid[side])
			worst.stances += 1
		else:
			_slid[side] = 0.0
		_stood[side] = flat
		_was[side] = soles
	return "%s" % worst if worst.slide > SLIDES or worst.deep > SINKS else ""


func _middle(soles: Array[Vector3]) -> Vector2:
	var sum := soles[0] + soles[1] + soles[2] + soles[3]
	return Vector2(sum.x, sum.z) / 4.0


## The corners of a sole, from the ground the figure stands on.
func _sole(player: Node3D, bone_name: String) -> Array[Vector3]:
	var skeleton: Skeleton3D = player.skeleton()
	var bone := skeleton.find_bone(bone_name)
	var rest := skeleton.get_bone_global_rest(bone)
	var at := Transform3D(player.body().global_transform.basis, player.position) * skeleton.get_bone_global_pose(bone)
	var axes := at.basis * rest.basis.inverse()
	var out: Array[Vector3] = []
	for corner in CORNERS:
		var c := Vector3(corner.x if rest.origin.x > 0.0 else -corner.x, corner.y, corner.z) * rest.origin.y
		out.append(at.origin + axes * c - Vector3(0, player.position.y, 0))
	return out
