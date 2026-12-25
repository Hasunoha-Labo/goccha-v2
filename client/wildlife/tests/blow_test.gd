extends SceneTree
## The trial of blow.gd (#265), on motions of its own that let go before they strike or never do, and that end as they strike or go on: whatever
## tick the rules choose, it strikes at that one and at none before, all the time before it lets go it goes on at one speed, and it strikes as
## quickly as in its file. The kinds of the list are judged by ``just wildlife check``, not here.

const Blow := preload("res://wildlife/tests/blow.gd")
const FRAME := 1.0 / 30.0
const TICK := 1.0 / 64.0
const NEAR := 1e-5

var _wrong: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var struck := 0
	var chance := RandomNumberGenerator.new()
	chance.seed = 265
	for lets_go: bool in [false, true]:
		for goes_on: bool in [false, true]:
			for one in 12:
				var draws := chance.randi_range(4, 30)
				var strikes := chance.randi_range(2, 6) if lets_go else 0
				var motion := {"strikes": (draws + strikes) * FRAME, "seconds": (draws + strikes + (chance.randi_range(4, 12) if goes_on else 0)) * FRAME}
				if lets_go:
					motion.lets_go = draws * FRAME
				# From what a bite in the run takes to the longest blow.
				for ticks in range(6, 73):
					if ticks * TICK > strikes * FRAME + NEAR:
						_strikes("%s in %d ticks" % [motion, ticks], motion, ticks)
						struck += 1
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("blow: %d blows land" % struck)
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and what not in _wrong and _wrong.size() < 20:
		_wrong.append(what)


func _strikes(called: String, motion: Dictionary, ticks: int) -> void:
	var strikes := float(motion.strikes)
	var lets_go := float(motion.get("lets_go", strikes))
	_expect(Blow.at(motion, 0, ticks) == 0.0, "%s: does not begin at its beginning" % called)
	_expect(Blow.at(motion, ticks, ticks) == strikes, "%s: is at %f as it has to strike" % [called, Blow.at(motion, ticks, ticks)])
	var goes := ticks * TICK - strikes + lets_go
	var last := 0.0
	for since in range(1, ticks + 1):
		var now := Blow.at(motion, since, ticks)
		var went := now - last
		_expect(since == ticks or now < strikes, "%s: strikes at tick %d" % [called, since])
		if since * TICK <= goes:
			_expect(absf(went - TICK * lets_go / goes) < NEAR, "%s: draws back quicker at one time than at another, at tick %d" % [called, since])
		elif (since - 1) * TICK >= goes:
			_expect(absf(went - TICK) < NEAR, "%s: goes %f s in tick %d of its strike" % [called, went, since])
		last = now
	for on in range(1, 12):
		_expect(absf(Blow.at(motion, ticks + on, ticks) - minf(float(motion.seconds), strikes + on * TICK)) < NEAR, "%s: does not go on at its own speed after it has struck" % called)
