extends "res://explore/tests/cave_test.gd"
## Chests among the walls below ground: one in sight is read past the walls before it and takes
## the dark of the floor, one out of sight moves no wall, and the pointer names either wherever
## it is the first thing drawn, never through a wall that stands.

const CHEST := 31
const ROOM := Rect2i(14, 14, 5, 5)
const MIDDLE := Vector2(16.5, 16.5)


func _run() -> void:
	await Cases.run(self, [_reads_past_the_walls, _the_pointer_meets_it_among_walls, _out_of_sight_it_moves_no_wall,
			_takes_the_dark], _close, func(count: int) -> String: return "chests in a cave: %d cases%s" % [count, _summary])


## In the cell of ROOM farthest that way, its back to a wall.
func _chest(way: Vector2, visible := true) -> Dictionary:
	return {"observed_id": CHEST, "position": Vector2i((MIDDLE + way * 2.0) * UNIT), "heading": 0.0 if way.y < 0.0 else PI,
		"opened": false, "blocks": true, "visible": visible, "last_seen_tick": 0}


func _towards_camera() -> Vector2:
	var eye: Vector3 = drive.view.camera.global_position
	return Vector2(signf(eye.x - MIDDLE.x), signf(eye.z - MIDDLE.y))


func _drawn_chest() -> PackedVector3Array:
	return Cover.drawn(drive.view.chests.shown(CHEST))


## In the corner by the camera, where both walls stand before it, in every quarter view.
func _reads_past_the_walls() -> String:
	for place: String in ["crypt", "abandoned_mine"]:
		await _enter([ROOM], MIDDLE, place)
		for turn in 4:
			world.chests = [_chest(_towards_camera())]
			_settle()
			var failed := _reads(_drawn_chest(), "a chest in %s view %d" % [place, turn])
			if failed != "":
				return failed
			_turn(90.0)
	return ""


## Around it every pixel names it just where it is drawn before walls and ground: seen and
## remembered, with the walls at rest and on their way.
func _the_pointer_meets_it_among_walls() -> String:
	var met := {"seen": 0, "remembered": 0}
	var behind := 0
	for case: Array in [["crypt", Vector2(1, 1)], ["abandoned_mine", Vector2(-1, 1)]]:
		var place: String = case[0]
		var way: Vector2 = case[1]
		for visible: bool in [true, false]:
			await _enter([ROOM], MIDDLE, place)
			world.chests = [_chest(way, visible)]
			_settle()
			for passing in 2:
				if passing == 1:
					drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-90.0 / Driver.DEGREES_PER_PIXEL, 0.0))
					for i in 3:
						drive.frame()
				var camera: Camera3D = drive.view.camera
				var hits := DrawnHit.new(drive.view)
				var faces := _drawn_chest()
				var centre := camera.unproject_position(drive.view.chests.shown(CHEST).position)
				for x in range(-32, 33, 4):
					for y in range(-32, 33, 4):
						var at := centre + Vector2(x, y) + Vector2(0.37, 0.41)
						var from := camera.project_position(at, camera.near)
						var chest := from.distance_to(DrawnHit.first_face(faces, from, camera.project_ray_normal(at)))
						var wall: float = hits.thing(camera, at).get("along", INF)
						var ground: float = DrawnHit.under(drive.view.terrain, camera, at).get("along", INF)
						var land := minf(wall, ground)
						if hits.unsure or absf(chest - land) < 0.02:
							continue
						var told: Dictionary = drive.view.pointer.at(at)
						if told.get("kind") == Pointer.SELF:
							continue
						if (told.get("kind") == Pointer.CHEST) != (chest < land):
							return "%s: at %s the chest lies %.2f along and the land %.2f, and the pointer names %s" % [place, at, chest, land, told]
						if chest < land:
							if told.id != CHEST:
								return "%s: the chest is named %s" % [place, told]
							met["seen" if visible else "remembered"] += 1
						elif chest < INF and wall <= ground:
							behind += 1
	if met.seen < 100 or met.remembered < 100 or behind < 5:
		return "too few pixels: %s on the chest, %d on a wall before it" % [met, behind]
	_summary += ", pixels %s and %d on a wall before it" % [met, behind]
	return ""


## The walls are drawn as they would be without it, and it stays drawn as remembered. One in
## sight lowers more, and they rise again once it is lost from sight.
func _out_of_sight_it_moves_no_wall() -> String:
	# Long enough for the figure at its far end to lower none of the walls about the chest.
	await _enter([ROOM.grow(2)], MIDDLE)
	# Straight along an axis the side walls of a room hide no floor and stand.
	_turn(45.0)
	var way := _towards_camera()
	world.warp(MIDDLE + way * 2.0)
	_settle()
	world.warp(MIDDLE - way * 4.0)
	_settle()
	var alone := _picture()
	var low := DrawnCave.low_cells(drive.view)
	world.chests = [_chest(way)]
	_settle()
	if _picture() == alone:
		return "a chest in sight lowered no wall"
	world.chests = [_chest(way, false)]
	_settle()
	if _picture() != alone:
		return "a chest out of sight has low walls %s, %s without it" % [DrawnCave.low_cells(drive.view), low]
	var parts := _parts(drive.view.chests.shown(CHEST))
	if parts.is_empty() or parts.any(func(part: MeshInstance3D) -> bool: return part.material_overlay in [null, _dark()]):
		return "a chest out of sight is not drawn as remembered"
	return ""


func _dark() -> ShaderMaterial:
	return drive.view.terrain.cave._body


## At the edge of sight the dark of the floor lies over it as over any thing, frame after frame,
## and is gone once the land about it is in sight.
func _takes_the_dark() -> String:
	await _enter([Rect2i(6, 14, 20, 5)], Vector2(12.5, 16.5))
	var row := _chest(Vector2.ZERO)
	row.position = Vector2i(Vector2(16.5, 16.5) * UNIT)
	world.chests = [row]
	for i in 3:
		drive.frame()
		if _parts(drive.view.chests.shown(CHEST)).any(func(part: MeshInstance3D) -> bool: return part.material_overlay != _dark()):
			return "at the edge of sight no dark lies over the chest"
	world.warp(Vector2(15.5, 16.5))
	_settle()
	if _parts(drive.view.chests.shown(CHEST)).any(func(part: MeshInstance3D) -> bool: return part.material_overlay != null):
		return "the dark stays on a chest beside the figure"
	return ""
