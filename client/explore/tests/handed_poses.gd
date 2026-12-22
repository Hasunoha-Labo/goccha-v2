extends RefCounted
## Checks the poses the view handed a figure (see recording_figure.gd) against what the world
## reported, frame by frame. A pose is consistent when its point is where the world put the
## player at its world time: exactly the reported point at a reported tick, and otherwise
## travelling uniformly in XZ on the actual triangles drawn under the figure.

const EPSILON := 1e-9


## `handed` has one pose per frame; `seen` has the world's {tick, point} after each frame and
## `held`, whether the player was holding a move key in it.
## Returns {failure: "" or why, speed: the world's m/s while it moved, lag: most ticks the
## handed time trailed the world}.
static func check(label: String, handed: Array, seen: Array, tick_seconds: float) -> Dictionary:
	var result := {"failure": "", "speed": 0.0, "lag": 0.0}
	if handed.is_empty() or handed.size() != seen.size():
		result.failure = "%s: %d poses handed over %d frames" % [label, handed.size(), seen.size()]
		return result
	var ticks: Array[int] = []
	var points: Array[Vector3] = []
	for entry: Dictionary in seen:
		if ticks.is_empty() or entry.tick != ticks[-1]:
			ticks.append(entry.tick)
			points.append(entry.point)
	var travel: Vector3 = points[-1] - points[0]
	if _flat(travel) < 0.1:
		result.failure = "%s: the world did not move" % label
		return result
	# Ticks from the last one before the player set off to the first one after it stopped.
	var set_off := 0
	while points[set_off + 1].is_equal_approx(points[0]):
		set_off += 1
	var stopped := points.size() - 1
	while points[stopped - 1].is_equal_approx(points[-1]):
		stopped -= 1
	result.speed = _flat(travel) / ((ticks[stopped] - ticks[set_off]) * tick_seconds)
	var path := 0.0
	var previous := {}
	for i in handed.size():
		var pose: Dictionary = handed[i]
		var failure := ""
		if pose.kind != &"place":
			failure = "frame %d teleported" % i
		elif not pose.at.is_finite() or not is_finite(pose.sim_time):
			failure = "frame %d handed no world time" % i
		var newest: float = seen[i].tick * tick_seconds
		var clock: float = pose.sim_time / tick_seconds
		if failure == "" and (pose.sim_time > newest + EPSILON or pose.sim_time < newest - tick_seconds - EPSILON):
			failure = "frame %d handed time %.5f s while the world was at %.5f s" % [i, pose.sim_time, newest]
		if failure == "" and clock >= ticks[0] - EPSILON:
			result.lag = maxf(result.lag, seen[i].tick - clock)
			if not _matches_motion(ticks, points, clock, pose.at):
				failure = "frame %d handed %s off the observed path at tick %.3f" % [i, pose.at, clock]
		if failure == "" and absf(pose.at.y - seen[i].ground) > 1e-4:
			failure = "frame %d handed %s over ground at %.5f" % [i, pose.at, seen[i].ground]
		if failure == "" and not previous.is_empty():
			var step: Vector3 = pose.at - previous.at
			var dt: float = pose.sim_time - previous.sim_time
			var moving: bool = not pose.paused and previous.sim_time / tick_seconds >= ticks[set_off] - EPSILON \
					and clock <= ticks[stopped] + EPSILON
			if dt < -EPSILON:
				failure = "frame %d handed an earlier time (%.5f s after %.5f s)" % [i, pose.sim_time, previous.sim_time]
			elif pose.paused and (dt != 0.0 or step != Vector3.ZERO):
				failure = "frame %d moved the pose while paused" % i
			elif step.dot(travel) < -1e-6:
				failure = "frame %d stepped back by %s" % [i, step]
			elif moving and _flat(step) < 1e-7:
				failure = "frame %d stood still while the world moved" % i
			path += _flat(step)
		if failure == "" and pose.intent != seen[i].held:
			failure = "frame %d handed intent %s while a move key was %s" % [i, pose.intent, "held" if seen[i].held else "up"]
		if failure != "":
			result.failure = "%s: %s" % [label, failure]
			return result
		previous = pose
	if absf(path - _flat(travel)) > 0.001:
		result.failure = "%s: the poses covered %.4f m, the world %.4f m" % [label, path, _flat(travel)]
	return result


## At a sample, require the full fixed-point position. Between samples, compare
## distance per elapsed tick on either side without interpolating endpoint heights.
static func _matches_motion(ticks: Array[int], points: Array[Vector3], clock: float, at: Vector3) -> bool:
	for j in ticks.size():
		if absf(ticks[j] - clock) < EPSILON:
			return at.distance_to(points[j]) <= 1e-4
		if ticks[j] > clock and j > 0:
			var left := (at - points[j - 1]) * (ticks[j] - clock)
			var right := (points[j] - at) * (clock - ticks[j - 1])
			return _flat(left - right) <= 1e-4 * (ticks[j] - ticks[j - 1])
	return false


static func _flat(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()
