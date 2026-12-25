extends SceneTree
## The trial of rhythm.gd (#265), for birds that beat quickly and slowly, sink and climb and fly as a gull does or as none does: each beats its wings as
## much as it needs, more in a climb, a turn and as it gains speed, and nothing of its wings or its height jumps, also as what it needs changes in the
## middle of a bout. The kinds of the list are judged by ``just wildlife check``, not here.

const Rhythm := preload("res://wildlife/tests/rhythm.gd")
const FRAME := 1.0 / 30.0

var _wrong: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var flown := 0
	var chance := RandomNumberGenerator.new()
	chance.seed = 265
	for beat: float in [0.1, 0.2, 0.5, 0.8, 1.2]:
		var fly := {"seconds": beat, "speed_mps": chance.randf_range(1.0, 15.0), "wings": {"sinks": chance.randf_range(0.2, 2.0), "climbs": chance.randf_range(0.3, 4.0)}}
		_flies(str(fly), fly)
		flown += 1
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("rhythm: %d bodies fly" % flown)
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and what not in _wrong:
		_wrong.append(what)


func _flies(called: String, fly: Dictionary) -> void:
	var beat := float(fly.seconds)
	var shares: Array[float] = []
	for needs: float in [0.0, 0.1, 0.3, 0.44, 0.7, 0.9, 1.0]:
		var sum := 0.0
		var before := []
		var many := roundi(200.0 / FRAME)
		for i in many:
			var now := Rhythm.beating(7, i * FRAME, needs, beat)
			sum += now[0] / many
			if not before.is_empty():
				_expect(absf(now[0] - before[0]) < 0.25, "%s: its wings jump from glide to beat at %.1f s" % [called, i * FRAME])
				_expect(now[1] > before[1] and now[1] - before[1] < 2.0 * FRAME / beat, "%s: its beat jumps at %.1f s" % [called, i * FRAME])
				_expect(absf(now[2] - before[2]) < 0.2, "%s: it jumps in height at %.1f s" % [called, i * FRAME])
			before = now
		shares.append(sum)
	_expect(shares[0] == 0.0 and shares[-1] > 0.999, "%s: beats %.2f of the time where it needs none, %.2f where it needs all" % [called, shares[0], shares[-1]])
	for i in shares.size() - 1:
		_expect(shares[i] < shares[i + 1], "%s: beats no more where it needs more: %s" % [called, shares])
	# What it needs changes in the middle of a bout, at once and by and by.
	for turns: Array in [[0.0, 0.12], [0.0, 0.6], [1.0, 0.0], [0.44, 0.85], [0.44, 0.28]]:
		for ramp: float in [FRAME, 0.4]:
			for k in 40:
				var wings_ := Rhythm.Wings.new()
				var before := []
				for i in roundi(4.0 / FRAME):
					var needs := lerpf(turns[0], turns[1], clampf((i * FRAME - 1.0 - 0.05 * k) / ramp, 0.0, 1.0))
					var now := wings_.shown(Rhythm.beating(7 + k, i * FRAME, needs, beat), FRAME)
					if not before.is_empty():
						_expect(absf(now[0] - before[0]) < 0.25 and absf(now[2] - before[2]) < 0.1, "%s: its wings or its height jump as it needs %.2f and then %.2f" % [called, turns[0], turns[1]])
					before = now
				var asked := Rhythm.beating(7 + k, 4.0 - FRAME, turns[1], beat)
				_expect(absf(before[0] - asked[0]) < 0.35, "%s: its wings do not come to what it needs" % called)
	var wings: Dictionary = fly.wings
	var speed := float(fly.speed_mps)
	var level := Rhythm.needed(wings, speed, 0.0, 0.0, 0.0)
	_expect(Rhythm.needed(wings, speed, 0.0, 0.3, 0.0) > level and Rhythm.needed(wings, speed, 0.0, 0.0, 1.5) > level and Rhythm.needed(wings, speed, 0.5, 0.0, 0.0) > level, "%s: a climb, a turn or more speed takes no more beats" % called)
	_expect(Rhythm.needed(wings, speed, 0.0, -float(wings.sinks), 0.0) == 0.0, "%s: beats its wings as it glides down" % called)
