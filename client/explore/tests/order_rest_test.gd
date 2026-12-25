extends "res://explore/tests/order_save_test.gd"
## Orders and the way a traveller runs on once told to stop: an approach comes to rest beside a
## living foe and not upon it, and the window of a body asked for in passing opens where the
## traveller stands and stays.

const Orders := preload("res://explore/world_orders.gd")
## A frame moves the traveller this far at the most [m].
const FRAME := 0.05


func _cases() -> Array:
	return [_an_approach_rests_beside_the_foe, _a_body_asked_for_in_passing_stays_open.bind(false),
			_a_body_asked_for_in_passing_stays_open.bind(true)]


func _an_approach_rests_beside_the_foe() -> String:
	await _open("approach")
	var foe: int = _foe().observed_id
	drive.face(_toward_foe())
	drive.hold(KEY_UP, true)
	for i in 60:
		drive.frame(TICK)
		if _pixel(Pointer.FOE, foe).is_finite():
			break
	drive.hold(KEY_UP, false)
	var failure := await _choose_on(_pixel(Pointer.FOE, foe), "近づく")
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	for i in 600:
		if not drive.view.orders.active():
			break
		drive.frame(TICK)
	# It comes to meet the traveller, so how near they get is told from where it was.
	var stood: Vector2i = _foe().position
	var runs_on: float = port.coast()
	while port.coast() > 0.0:
		drive.frame(TICK)
	var apart := Vector2(port.snapshot.player.position - stood).length() / GocchaExplore.UNITS_PER_TILE
	print("told to stop with %.2f m to run on, it rests %.2f m from the foe" % [runs_on, apart])
	return "" if runs_on > 0.2 and absf(apart - Orders.BESIDE) <= FRAME else "rests %.2f m from the foe" % apart


## `paused`: the world stands still in the middle of the run, and the body is asked for in the pause.
func _a_body_asked_for_in_passing_stays_open(paused: bool) -> String:
	var body: Variant = await _beside_the_body("passing%s" % ("_paused" if paused else ""))
	if body is String:
		return body
	var failure := await _open_body(body)
	if failure != "":
		return failure
	var port: RefCounted = drive.view.port
	drive.tap(KEY_ESCAPE)
	drive.face(-_toward_foe())
	drive.hold(KEY_UP, true)
	for i in 60:
		drive.frame(TICK)
		if _distance() / GocchaExplore.UNITS_PER_TILE + port.coast() > 1.1:
			break
	drive.hold(KEY_UP, false)
	if port.query_loot(body).reason != "" or _loot().visible:
		return "not in passing: %s, window %s" % [port.query_loot(body).reason, _loot().visible]
	if paused:
		drive.tap(KEY_SPACE)
		drive.frame(TICK)
		if not port.paused or port.coast() < 0.1:
			return "paused %s with %.2f m to run on" % [port.paused, port.coast()]
	drive.click(MOUSE_BUTTON_LEFT, _pixel(Pointer.BODY, body))
	if paused:
		drive.frame(TICK)
		if _loot().visible:
			return "the window opens before the traveller stands"
		drive.tap(KEY_SPACE)
	for i in 160:
		drive.frame(TICK)
	return "" if _loot().visible and port.query_loot(body).reason == "" else "the window is gone, the body says '%s'" % port.query_loot(body).reason
