extends RefCounted
## Turns a body the way the world turns the player (crates/sim/src/explore/motion/turn.rs): at a limited
## speed, which it takes up and gives back at a limited rate.

## [rad/s, rad/s2]
const TURNS := Vector2(14.0, 140.0)

var heading := 0.0
var bound := 0.0
var _spin := 0.0


## How far it still has to go [rad].
func left() -> float:
	return bound - heading


func on(delta: float) -> void:
	var far := left()
	_spin = move_toward(_spin, signf(far) * minf(TURNS.x, sqrt(2.0 * TURNS.y * absf(far))), TURNS.y * delta)
	heading += clampf(_spin * delta, minf(far, 0.0), maxf(far, 0.0))


## How long it takes for so far, and a little more [s].
static func takes(far: float) -> float:
	var turner := new()
	turner.bound = far
	var seconds := 0.0
	while absf(turner.left()) > 0.0001 and seconds < 2.0:
		turner.on(1.0 / 144.0)
		seconds += 1.0 / 144.0
	return seconds + 0.05
