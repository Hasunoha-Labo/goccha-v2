extends RefCounted
## The crypt by the start of the game's own journey, for tests that have to get to one thing in it.
## All places are in tiles and hold for the region of WorldPort.SEED alone; crypt_tests.rs and
## explore_stairs_test.gd find their way through it by sight.

## On the first floor: where the creature that waits there comes into view and has not noticed yet.
const MEET := Vector2(28.5, 23.5)
## From where one arrives to the room of the bats on that floor.
const BATS: Array[Vector2] = [Vector2(13.5, 23.5), Vector2(13.5, 12.5), Vector2(18.5, 12.5), Vector2(21.5, 12.5)]
## Floor by floor from where one arrives: to the stairs down, and on the last to before its chest.
const DOWN: Array[Array] = [
	[Vector2(13.5, 23.5), Vector2(13.5, 18.0), Vector2(6.5, 18.0), Vector2(6.5, 20.5)],
	[Vector2(27.5, 20.5), Vector2(27.5, 11.5), Vector2(35.5, 11.5), Vector2(35.5, 9.5)],
	[Vector2(25.5, 9.5), Vector2(25.5, 19.5), Vector2(22.5, 22.5), Vector2(20.5, 24.5), Vector2(12.5, 24.5), Vector2(12.5, 22.5), Vector2(17.5, 20.5), Vector2(18.5, 19.5)],
]


## Has the world itself walk each leg of `way`: "" or the leg it refused.
static func go(port: RefCounted, way: Array, frame: Callable) -> String:
	for at: Vector2 in way:
		if not port.move_to(Vector3(at.x, 0, at.y)):
			return "the walk to %s was refused" % at
		for i in 6000:
			frame.call()
			if port.snapshot.player.destination == null:
				break
		var here: Vector3 = port.player_point()
		if Vector2(here.x, here.z).distance_to(at) > 0.1:
			return "the walk to %s ended at %s" % [at, here]
	return ""
