extends "crypt_film.gd"
## Stills of what stands in the crypt by the start of the game's own journey: the town's shelves and
## where the next will lie, the shelves of those before it, the row with the water and the bone room.
## Through tools/offscreen/run.sh with `-- stills`.

const SelfVitals := preload("res://explore/ui/self_vitals.gd")
const ROWS: Array[Vector2] = [Vector2(13.5, 23.5), Vector2(13.5, 12.9), Vector2(6.5, 12.9)]
const NEXT: Array[Vector2] = [Vector2(13.5, 12.9), Vector2(13.5, 23.5), Vector2(21.5, 23.5), Vector2(22.4, 20.9)]
## The turn from which one sees along a row and into one side of it.
const ASLANT := 45.0
const DOWN_AGAIN: Array[Vector2] = [Vector2(21.5, 23.5), Vector2(13.5, 23.5)]


func _through() -> String:
	var failure := await _walk(ROWS, INF)
	if failure == "":
		await _stand("1_town", 1.0)
		await _aslant("1_town_aslant")
		failure = await _walk(NEXT, INF)
	if failure == "":
		await _stand("2_next", 1.0)
		failure = await _walk(DOWN_AGAIN + DOWN[0], INF)
	if failure == "":
		await _take(KEY_PERIOD)
		failure = await _walk([DOWN[1][0], Vector2(27.5, 16.5)], INF)
	if failure == "":
		await _stand("3_old", 1.0)
		await _aslant("3_old_aslant")
		for yaw: float in [135.0, 225.0, 315.0]:
			await _aslant("3_old_%d" % yaw, yaw)
		failure = await _walk([Vector2(27.5, 15.5), Vector2(31.8, 15.3)], INF)
	if failure == "":
		await _stand("4_water", 1.0)
		await _aslant("4_water_aslant")
		await _aslant("4_water_before", 225.0)
		for yaw: float in [135.0, 315.0]:
			await _aslant("4_water_%d" % yaw, yaw)
		failure = await _walk([Vector2(35.5, 15.5), Vector2(35.5, 17.2)], INF)
	if failure == "":
		await _alone()
		await _stand("5_bones", 0.0)
	return failure


## Until no blow shows on the hero any more, with those who live here left out of the picture.
func _alone() -> void:
	drive.view.combat.visible = false
	var quiet := 0
	var before := -1
	for i in FPS * 20:
		await _frame()
		var hp: int = SelfVitals.read(drive.view.port).health.hp
		quiet = quiet + 1 if hp == before else 0
		before = hp
		if quiet == FPS / 2:
			return
	push_error("one blow after the other")


func _aslant(name: String, yaw := ASLANT) -> void:
	var before: float = drive.view.camera.yaw
	_turn_to(yaw)
	await _stand(name, 1.0)
	_turn_to(before)


func _turn_to(yaw: float) -> void:
	var off := wrapf(yaw - drive.view.camera.yaw, -180.0, 180.0)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-off / Driver.DEGREES_PER_PIXEL, 0.0))
