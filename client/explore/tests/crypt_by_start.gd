extends RefCounted
## The crypt by the start of the game's own journey, for tests that have to get to one thing in it.
## All places are in tiles and hold for the region of WorldPort.SEED alone; crypt_tests.rs and
## explore_stairs_test.gd find their way through it by sight.

## From where one arrives on the second floor to the room of the bats.
const BATS: Array[Vector2] = [Vector2(18.5, 19.5), Vector2(18.5, 27.5), Vector2(16.5, 27.5)]
## Floor by floor from where one arrives: to the stairs down, and on the last to the tomb chamber.
const DOWN: Array[Array] = [
	[Vector2(17.5, 29.5), Vector2(18.5, 21.5), Vector2(18.5, 15.5), Vector2(16.5, 14.5), Vector2(16.5, 8.5), Vector2(18.5, 8.5), Vector2(18.5, 10.5)],
	[Vector2(18.5, 19.5), Vector2(26.5, 19.5), Vector2(26.5, 26.5), Vector2(26.5, 34.5), Vector2(19.5, 34.5)],
	[Vector2(19.5, 26.5), Vector2(13.5, 24.5), Vector2(13.5, 14.5)],
]
## From `DOWN[1].slice(0, 4)` on the middle floor to the room with the wooden chest.
const TO_THE_CHEST: Array[Vector2] = [Vector2(24.5, 34.5), Vector2(24.5, 36.5), Vector2(25.5, 36.5)]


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
