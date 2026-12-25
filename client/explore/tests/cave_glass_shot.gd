extends "res://explore/tests/glass_shot.gd"
## Holds what the walls that are seen through really show below ground, pixel by pixel: behind
## one at rest every kind of body, a ring on the floor, dust and a blow's flash still show, from all
## four quarters and in each look; what is only remembered stays dim; and what was never seen leaves
## the picture as it is to the last pixel. Through tools/offscreen/run.sh.
## After `--`, `--place <kind>` checks one kind of place only.
## just pixels: -- --place abandoned_mine
## just pixels: -- --place rock_cave
## just pixels: -- --place crypt
## just pixels: -- --place ruins

const Below := preload("res://explore/tests/below_world.gd")
const PLACES: Array[String] = ["abandoned_mine", "rock_cave", "crypt", "ruins"]
const ROOM := Rect2i(12, 12, 7, 7)
const MIDDLE := Vector2(15.5, 15.5)


func _check() -> void:
	var args := OS.get_cmdline_user_args()
	var only := args[args.find("--place") + 1] if args.has("--place") else ""
	for place in PLACES:
		if only not in ["", place]:
			continue
		for quarter in 4:
			var opened := _open(place, quarter)
			var at := _corner(opened[1])
			await _bodies_show("%s_%d" % [place, quarter], opened[0], opened[1], at, (MIDDLE - at).normalized())
			await opened[1].dispose()
		await _nothing_unseen_shows(place)


func _open(place: String, quarter: int) -> Array:
	var rooms: Array[Rect2i] = [Rect2i(2, 2, 1, 1), ROOM]
	var world: Below = Below.dug(Vector2i(32, 32), rooms, MIDDLE, place)
	return [world, _drive(world, quarter)]


## The corner of the room next to the camera, close up against both its walls.
static func _corner(drive: Driver) -> Vector2:
	var eye: Vector3 = drive.view.camera.global_position
	return MIDDLE + Vector2(signf(eye.x - MIDDLE.x), signf(eye.z - MIDDLE.y)) * 3.3


func _show(view: Node3D, shown: bool) -> void:
	for chunk: Node3D in view.terrain.get_children():
		var part := chunk.get_node_or_null("Melting") as Node3D
		if part != null:
			part.visible = shown


## Flat on the floor, past what the foot of the wall hides of it. From low down the player stands
## by the wall, so that all walls towards the camera are down, and beside the line to the ring;
## else near enough to have the corner well in the picture.
func _places(kind: String, at: Vector2, away: Vector2) -> Array[Vector2]:
	if kind == "ring from low down":
		return [at + away.sign() * 2.2, at + Vector2(signf(away.x) * 1.5, 0.0)]
	return super(kind, at, away)


## Two worlds alike in all that was seen, and an opponent told of but out of sight in one.
func _nothing_unseen_shows(place: String) -> void:
	var pictures: Array[Image] = []
	for other: bool in [false, true, false]:
		var opened := _open(place, 0)
		var world: Below = opened[0]
		var drive: Driver = opened[1]
		world.warp(_corner(drive))
		for i in 30:
			drive.frame()
		if other:
			# Floor right behind the walls, where the other world has rock, and somebody on it.
			for cell: Vector2i in world.truth:
				if not world._known.has(cell):
					world.truth[cell].ground = "stone" if world.truth[cell].ground == "rock" else "rock"
			var beyond := _corner(drive) + (_corner(drive) - MIDDLE).normalized() * 1.6
			world.rows = [{"observed_id": 31, "kind": "iron_beetle", "position": Vector2i(beyond * UNIT), "heading": 0.0, "visible": false,
				"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}]
		for i in 90:
			drive.frame()
		pictures.append(await _shot())
		await drive.dispose()
	pictures[1].save_png("/out/%s_unseen.png" % place)
	for i: int in [2, 1]:
		var differ := _differ(pictures[0], pictures[i])
		if differ > 0:
			pictures[i].save_png("/out/%s_other.png" % place)
			pictures[0].save_png("/out/%s_first.png" % place)
			failures.append("%s: %s changes %d bytes of the picture" % [place, "a second take" if i == 2 else "what was not seen", differ])
		print("%s: %s differs in %d bytes" % [place, "the same world" if i == 2 else "what was not seen", differ])
