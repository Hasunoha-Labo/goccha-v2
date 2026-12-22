extends RefCounted
## Turns the positions the world reports once per tick into a smooth path for the figure at
## any frame rate. The figure is shown on a display clock that runs one tick behind the time
## fed to the world, interpolated between the observed ticks that bracket it, so it trails the
## newest observation by at most one tick. A jump no walk could make is not interpolated:
## `observe` reports it and the view teleports the figure.

## Faster than any walk the world allows; a larger step between two observations is a warp.
const WARP_METRES_PER_TICK := 0.5
const HISTORY := 8

## [tick, point, heading] for recent observed ticks, oldest first.
var _samples: Array = []
var _clock := 0.0


## Records the state the world reported for `tick`. True when it is a warp.
func observe(tick: int, point: Vector3, heading: float) -> bool:
	if not _samples.is_empty():
		var last: Array = _samples[-1]
		if tick == last[0]:
			return false
		var gap := maxi(tick - int(last[0]), 1)
		if point.distance_to(last[1]) <= WARP_METRES_PER_TICK * gap:
			_samples.append([tick, point, heading])
			if _samples.size() > HISTORY:
				_samples.pop_front()
			return false
	_samples = [[tick, point, heading]]
	_clock = tick
	return true


## Runs the display clock by `real_delta` seconds at `ticks_per_second` (0 while paused).
func advance(real_delta: float, ticks_per_second: float) -> void:
	var newest: int = _samples[-1][0]
	_clock = clampf(_clock + maxf(real_delta, 0.0) * ticks_per_second, newest - 1.0, newest)


## The display clock in ticks: the newest observed tick minus at most one, with a fraction.
func clock() -> float:
	return _clock


## Velocity over the observed ticks around the display clock, in metres per tick.
func velocity_per_tick() -> Vector3:
	var span := _bracket()
	var ticks := maxi(int(span[1][0]) - int(span[0][0]), 1)
	return ((span[1][1] as Vector3) - span[0][1]) / ticks


func point() -> Vector3:
	var span := _bracket()
	return (span[0][1] as Vector3).lerp(span[1][1], span[2])


func heading() -> float:
	var span := _bracket()
	return lerp_angle(span[0][2], span[1][2], span[2])


## The observed ticks around the display clock and how far the clock is between them.
func _bracket() -> Array:
	for i in range(_samples.size() - 1, 0, -1):
		var before: Array = _samples[i - 1]
		if before[0] <= _clock:
			var after: Array = _samples[i]
			return [before, after, inverse_lerp(before[0], after[0], _clock)]
	return [_samples[0], _samples[0], 0.0]
