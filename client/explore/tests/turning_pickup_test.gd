extends "res://explore/tests/turning_steps_test.gd"
## Whatever way it has just turned, the figure kneels for a thing only once its feet have brought it
## round, on the game's own start and by its own rules. A script of its own, for its time.

## What shows a pickup, how long it kneels [s], and how far it may still turn then without a thing to
## turn to, or be from where it turns to once the hand is down [rad].
const KNEEL := "Interact_Stow"
const KNEELS := Vector2(1.0, 1.4)
const STILL := 0.01
const FACES := 0.1
## How long after the kneel began the hand is down [s].
const HAND_DOWN := 0.4


func _cases() -> Array:
	return [_any_pickups]


## A thing at the feet and one at arm's length, picked up right after a change of heading of any size:
## come to a stand, still turning, and out of a walk.
func _any_pickups() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 136
	var worst := _nothing().merged({"kneels": 0, "turning": 0, "waits": 0, "waited": 0.0})
	_drive = Driver.new(self, null, null, _game())
	_drive.frame(0.0)
	var id: int = _drive.view.pickup.target
	_drive.tap(KEY_G)
	for i in 8:
		_drive.frame(0.25)
	# Up the road, away from what else lies at the start.
	_drive.view.port.set_move(Vector2.UP)
	for i in 6:
		_drive.frame(0.25)
	_stand()
	var place := _drive.here()
	var failure := ""
	for rate in RATES:
		for part in PARTS:
			for far: bool in [false, true]:
				for out_of: String in ["a stand", "a turn", "a walk"]:
					if failure != "":
						break
					failure = _pickup(id, place, rng, (part + rng.randf()) * TAU / PARTS, far, out_of, rate, worst)
					if failure != "":
						failure = "%d Hz, part %d, %s, out of %s: %s" % [roundi(1.0 / rate), part,
								"at arm's length" if far else "at the feet", out_of, failure]
	await _drive.dispose()
	if failure != "":
		return failure
	print("pickups: %s" % worst)
	return "" if worst.kneels == RATES.size() * PARTS * 6 and worst.turning > PARTS and worst.waits > PARTS else "too little to tell anything: %s" % worst


## Lays the thing `id` down near `place`, turns `aside` of where it points and takes the thing again.
func _pickup(id: int, place: Vector2, rng: RandomNumberGenerator, aside: float, far: bool, out_of: String, rate: float, worst: Dictionary) -> String:
	var port: RefCounted = _drive.view.port
	var player: Node3D = _drive.view.player
	if (_drive.here() - place).length() > NEAR:
		_drive.walk_to(place, func() -> String: return "")
	_stand()
	var lies := _drive.here()
	var answer: String = port.bag_action(id, BagContract.DROP)
	_drive.frame()
	if answer != BagContract.ACCEPTED or not _lies(id):
		return "it was not laid down: %s" % answer
	if far:
		port.set_move(Vector2.from_angle(rng.randf() * TAU))
		_drive.frame(0.2)
		_stand()
	var heading: float = _drive.view.motion.heading() + aside
	port.set_move(Vector2(sin(heading), cos(heading)))
	_drive.frame(0.25 if out_of == "a walk" else 0.05)
	port.set_move(Vector2.ZERO)
	if out_of == "a stand":
		_stand()
	elif out_of == "a turn":
		_drive.frame(rng.randf_range(0.0, 0.1))
	var turns := absf(angle_difference(_drive.view.motion.heading(), port.snapshot.player.bound)) > STILL
	worst.turning += int(turns)
	for i in port.objects.items.size():
		if _drive.view.pickup.target != id:
			_drive.tap(KEY_X)
			_drive.frame(0.0)
	if _drive.view.pickup.target != id:
		return "it is not offered, but %d" % _drive.view.pickup.target
	_drive.tap(KEY_G)
	_stood = [false, false]
	var knelt := 0.0
	var waited := 0.0
	var before := 0.0
	while true:
		_drive.frame(rate)
		var shown: Dictionary = player.observe()
		if not shown.picking:
			break
		if shown.clip != KNEEL:
			if knelt > 0.0:
				return "it got up before the thing was put away"
			waited += rate
			var failure := _soles(player, worst)
			if failure != "":
				return "before the kneel: %s" % failure
			continue
		if shown.moving:
			return "it kneels and steps at once, %.3f s into the kneel" % knelt
		var away := lies - Vector2(player.position.x, player.position.z)
		if away.length() <= player.PICK_FACE_MIN:
			if knelt > 0.0 and absf(angle_difference(before, shown.heading)) > STILL:
				return "it turns by %.2f in a frame, %.3f s into the kneel" % [angle_difference(before, shown.heading), knelt]
		elif knelt > HAND_DOWN:
			var aims: float = angle_difference(shown.heading + deg_to_rad(player.PICK_ASIDE), atan2(away.x, away.y))
			if absf(aims) > FACES:
				return "the thing is %.2f off the hand's side" % aims
		before = shown.heading
		knelt += rate
	worst.waits += int(turns and not far and waited > 0.0)
	worst.waited = maxf(worst.waited, waited)
	if knelt < KNEELS.x or knelt > KNEELS.y or _drive.view.objects.lifting() != 0 or _lies(id):
		return "knelt for %.2f s after %.2f s, it still lies there: %s" % [knelt, waited, _lies(id)]
	worst.kneels += 1
	return ""


func _lies(id: int) -> bool:
	return _drive.view.port.objects.items.any(func(item: Dictionary) -> bool: return item.observed_id == id)


## Until it neither goes nor turns, and is shown so.
func _stand() -> void:
	_drive.view.port.set_move(Vector2.ZERO)
	_drive.rest()
	for i in 3:
		_drive.frame(0.25)
