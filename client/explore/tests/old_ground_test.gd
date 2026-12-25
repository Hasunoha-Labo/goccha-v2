extends "res://explore/tests/daylight_test.gd"
## The shadows of old roads and houses: the view draws exactly the banks the world reports, on the
## ground, thinned by the hour alone, and whatever changes does so bit by bit. The rules' own test
## holds which banks those are.

const OldGround := preload("res://explore/old_ground.gd")
const DrawnOldGround := preload("res://explore/tests/drawn_old_ground.gd")
const DAWN := 5 * 60 + 40
## Where the walk leads, from the start [m]: past the houses of the town and by the crypt.
const WALK := Vector2(-12, -22)
const NEAR := 0.001

var _told := ""


func _run() -> void:
	await CaseRunner.run(self, _cases(), _finish, func(ran: int) -> String: return "old ground: %d cases%s" % [ran, _told])


func _cases() -> Array:
	return [_thins_until_nine, _draws_what_the_world_reports, _is_nowhere_below, _changes_bit_by_bit,
			_is_there_at_once_on_resuming, _is_gone_at_nine, _does_without_an_answer]


func _finish() -> void:
	await super()
	JourneyStart.at(saves, OPENS / 60, 0)


## Whatever the bank, over every minute of the day.
func _thins_until_nine() -> String:
	var random := RandomNumberGenerator.new()
	random.seed = 1
	for i in 400:
		var a := Vector2(random.randf_range(0, 1536), random.randf_range(0, 1536))
		var gone := OldGround.gone_at(a, a + Vector2.from_angle(random.randf() * TAU) * 0.5)
		var before := 1.0
		for minute in DAY:
			var now := OldGround.standing(gone, minute)
			if now > before or before - now > 0.02 or (minute <= 5 * 60 + 50 and now < 1.0) or (minute >= 8 * 60 + 50 and now > 0.0):
				return "at minute %d %.3f of a bank stands after %.3f" % [minute, now, before]
			before = now
	return ""


func _draws_what_the_world_reports() -> String:
	JourneyStart.at(saves, DAWN / 60, DAWN % 60)
	began = DAWN
	var failure := _start()
	if failure == "" and _reported().is_empty():
		failure = "the world reports nothing to draw"
	return failure if failure != "" else _settled_right()


## Along a real walk, frame by frame.
func _changes_bit_by_bit() -> String:
	var view := drive.view
	var goal := drive.here() + WALK
	if not view.port.move_to(view.land.on_ground(Vector3(goal.x, 0.0, goal.y), Vector3(goal.x, 0.0, goal.y))):
		return "no way there: " + view.port.last_refusal
	var came := 0
	var left := 0
	var had := _standing()
	for i in 1200:
		drive.frame()
		var now := _standing()
		for key: Vector4 in now.merged(had):
			var step: float = absf(now.get(key, 0.0) - had.get(key, 0.0))
			if step > Driver.DT / OldGround.DISSOLVE + NEAR:
				return "%s changed by %.3f in one frame" % [key, step]
			came += int(not had.has(key))
			left += int(not now.has(key))
		had = now
		if i > 10 and view.port.snapshot.player.destination == null:
			break
	if view.port.snapshot.player.destination != null or came < 5 or left < 5:
		return "%d came and %d left on the way" % [came, left]
	_told += ", %d banks came and %d left on a walk" % [came, left]
	_linger()
	return _settled_right()


func _is_there_at_once_on_resuming() -> String:
	var failure := _save()
	if failure != "":
		return failure
	var had := _standing()
	failure = await _load()
	if failure == "" and _standing() != had:
		failure = "resumed with %d banks, saved with %d" % [_standing().size(), had.size()]
	return failure if failure != "" else _settled_right()


func _is_nowhere_below() -> String:
	var failure := _walk_to_gate()
	if failure != "":
		return failure
	_stairs()
	if not drive.view.port.is_below():
		return "the stairs did not lead down"
	if drive.view.old_ground.visible or not _reported().is_empty():
		return "old roads lie below ground"
	_stairs()
	if drive.view.port.is_below() or _reported().is_empty():
		return "the way up shows no old road"
	return _settled_right()


func _is_gone_at_nine() -> String:
	for minute: int in [7 * 60, 8 * 60 + 20, 8 * 60 + 59]:
		_wait_until(minute)
		_linger()
		var failure := _settled_right()
		if failure != "":
			return "at minute %d: %s" % [minute, failure]
	if _standing().values().max() > 0.0:
		return "a bank stands a minute before nine"
	_wait_until(9 * 60)
	_linger()
	return "banks are drawn at nine" if drive.view.old_ground.visible or not _reported().is_empty() else ""


## A stand-in world has no ground of its own.
func _does_without_an_answer() -> String:
	await drive.dispose()
	const Scripted := preload("res://explore/tests/scripted_world.gd")
	var world := Scripted.new(Scripted.meadow(Vector2i(8, 8)), Vector2(4, 4))
	world.clock.hour = 6
	drive = Driver.new(self, world)
	drive.frame()
	return "something is drawn" if drive.view.old_ground.visible else ""


## Time for everything to gather or scatter, within one minute of the day.
func _linger() -> void:
	for i in ceili(OldGround.DISSOLVE / CALL) + 1:
		drive.view.old_ground.refresh(drive.view.port, drive.view.terrain, drive.view.daylight.minute, CALL)


func _standing() -> Dictionary:
	var found := {}
	var banks: Dictionary = drive.view.old_ground.banks
	for key: Vector4 in banks:
		found[key] = banks[key].stands
	return found


func _reported() -> Dictionary:
	return DrawnOldGround.reported(drive.view.port)


## "" when the banks drawn are those the world reports now, as they are at this minute.
func _settled_right() -> String:
	var view := drive.view
	var drawn: OldGround = view.old_ground
	var reported := _reported()
	var failure := DrawnOldGround.check(view)
	if failure != "" or drawn.banks.size() != reported.size():
		return failure + " %d banks are drawn, the world reports %d" % [drawn.banks.size(), reported.size()]
	var slots := {}
	for key: Vector4 in drawn.banks:
		var bank: OldGround.Bank = drawn.banks[key]
		slots[bank.slot] = true
		var a := Vector2(key.x, key.y)
		var b := Vector2(key.z, key.w)
		if absf(bank.stands - OldGround.standing(OldGround.gone_at(a, b), view.daylight.minute)) > NEAR:
			return "%s stands by %.3f" % [key, bank.stands]
		# The foot of the bank runs from end to end on the ground, a little past each.
		for side: Array in [[-0.5, a], [0.5, b]]:
			var foot: Vector3 = bank.lie * Vector3(side[0], -0.5, 0.0)
			var end := Vector3(side[1].x, view.terrain.height(Vector3(side[1].x, 0.0, side[1].y)), side[1].y)
			if foot.distance_to(end) > 0.03:
				return "%s ends %.3f m off the ground's %s" % [key, foot.distance_to(end), end]
		if [bank.lie.basis.y, bank.left] != [Vector3.UP * OldGround.HIGH[reported[key][0]], reported[key][1]]:
			return "of the %s %s %s is drawn, %.2f m high" % [reported[key], key, bank.left, bank.lie.basis.y.y]
	return "" if slots.size() == drawn.banks.size() else "two banks share a slot"
