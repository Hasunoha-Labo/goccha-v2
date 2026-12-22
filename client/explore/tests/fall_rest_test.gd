extends "save_stage.gd"
## The hero struck down in ordinary play lies in the last pose of the fall, and so does what is in
## the hand, by the time the result comes over it: whatever it holds, faces and is at as the blow
## lands. Every case takes the record of one moment, the warning of the last blow the hero can
## take, and plays on from there. felled_test.gd has every foe do it, on the scripted world.

const RealFight := preload("res://explore/tests/real_fight.gd")
const Rest := preload("res://explore/tests/fall_rest.gd")
## What one blow of the first opponent takes at most.
const BLOW := 11
const HANDS: Array[String] = ["", "sword", "spear"]
const DOINGS: Array[String] = ["stands", "turns", "walks", "strikes"]
const CASES := 16
const SEED := 136

var _rng := RandomNumberGenerator.new()


func _cases() -> Array:
	return [_falls_to_rest, _a_pause_or_a_refused_save_changes_nothing]


func _port() -> RefCounted:
	return drive.view.port


func _me() -> Dictionary:
	return _port().objects.combatants[0]


## A record of the warning of the blow that fells, with all three to hold in the bag.
func _to_the_last_warning() -> String:
	await _open("last")
	var failure := drive.gather()
	var fight := RealFight.new(drive)
	if failure == "":
		failure = fight.find()
	while failure == "" and _me().hp > BLOW:
		failure = await fight.stand()
	if failure == "":
		failure = await fight.approach(fight.reach() - 0.05)
	if failure == "":
		failure = await fight._walk_until(fight._in_windup(_port().snapshot.tick))
	return failure if failure != "" else _save()


## From the record on: `hand` is taken up, and `ticks` before the blow the hero begins what it is
## doing. The first frame that shows the result ends it.
func _struck_down(hand: String, doing: String, ticks: int, way: float) -> String:
	var failure := await _load()
	if failure != "":
		return failure
	drive.frame(0.0)
	for row: Dictionary in _port().objects.bag.items:
		if hand != "" and row.appearance == hand:
			_port().bag_action(row.observed_id, BagContract.EQUIP)
			break
	drive.frame(0.0)
	if _me().weapon != hand:
		return "%s in the hand" % _me().weapon
	var blow: int = _foe().phase_end_tick
	for i in 600:
		if _me().phase == "fallen":
			break
		# One that gets out of the way of it is struck by the next, standing.
		var due: int = blow - _port().snapshot.tick
		var ahead := _toward_foe().normalized().rotated(way)
		match doing:
			"turns":
				_port().set_move(ahead if due == ticks else Vector2.ZERO)
			"walks":
				_port().set_move(ahead if due > 0 and due <= mini(ticks, 6) else Vector2.ZERO)
			"strikes":
				if due == ticks:
					_port().attack(_foe().observed_id)
		drive.frame(TICK)
	return "" if _me().phase == "fallen" else "still standing"


func _until_the_result() -> void:
	for i in 300:
		if drive.view.defeat.visible:
			return
		drive.frame(TICK)


func _falls_to_rest() -> String:
	var failure := await _to_the_last_warning()
	if failure != "":
		return failure
	_rng.seed = SEED
	var most := 0.0
	var late := ""
	for i in CASES:
		var hand := HANDS[i % HANDS.size()]
		var doing := DOINGS[i % DOINGS.size()]
		var ticks := _rng.randi_range(1, 40)
		var way := _rng.randf_range(-PI, PI)
		var case := "'%s' in the hand, %s %d ticks before, %.0f degrees off" % [hand, doing, ticks, rad_to_deg(way)]
		failure = await _struck_down(hand, doing, ticks, way)
		if failure != "":
			return "%s: %s" % [case, failure]
		var fell: int = _me().phase_start_tick
		_until_the_result()
		var left := Rest.left(drive.view)
		most = maxf(most, left)
		print("%s: %.4f m to go, %d ticks after the fall" % [case, left, _port().snapshot.tick - fell])
		if not drive.view.combat._falls.has(0):
			return "%s: no fall by the blow" % case
		if _port().snapshot.tick != fell + Rest.TICKS or left > Rest.LEFT:
			late = "%s: the result comes %d ticks after the fall, with %.3f m to go" % [case, _port().snapshot.tick - fell, left]
	print("%d falls: %.4f m to go at most" % [CASES, most])
	return late


## Nor does the frame rate.
func _a_pause_or_a_refused_save_changes_nothing() -> String:
	var lies: Array[PackedVector3Array] = []
	for between: String in ["", "pause", "save", "frames"]:
		var failure := await _struck_down("spear", "strikes", 12, 0.0)
		if failure != "":
			return failure
		for i in _rng.randi_range(10, 120):
			drive.frame(TICK)
		if between == "pause":
			drive.tap(KEY_SPACE)
			for i in 40:
				drive.frame(TICK)
			if not _port().paused:
				return "not paused"
			drive.tap(KEY_SPACE)
		elif between == "save":
			drive.tap(KEY_F5)
			drive.tap(KEY_F5)
		elif between == "frames":
			for i in 40:
				drive.frame(1.0 / 23.0)
		_until_the_result()
		if not drive.view.defeat.visible:
			return "no result after %s" % between
		drive.frame(TICK)
		lies.append(Rest.points(drive.view.player))
		if Rest.apart(lies[0], lies[-1]) > Rest.LEFT:
			return "after '%s' it lies %f m elsewhere" % [between, Rest.apart(lies[0], lies[-1])]
	return ""
