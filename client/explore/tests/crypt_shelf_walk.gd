extends "crypt_things_walk.gd"
## Stills of a shelf in the crypt by the start of the game's own journey whose lid came loose, beside
## those that stay shut: before anybody touched it, and open.
## Through tools/offscreen/run.sh with `-- stills`.

const TO_THE_SHELF: Array[Vector2] = [Vector2(23.5, 20.5), Vector2(23.5, 24.9)]


func _through() -> String:
	var failure := await _walk(DOWN[0], INF)
	if failure == "":
		await _take(KEY_PERIOD)
		failure = await _walk(TO_THE_SHELF, INF)
	if failure != "":
		return failure
	await _alone()
	await _both("1_loose")
	var id := 0
	for row: Dictionary in drive.view.port.objects.chests:
		if not row.blocks and drive.here().distance_to(Vector2(row.position) / GocchaExplore.UNITS_PER_TILE) < 4.0:
			id = row.observed_id
	if id == 0:
		return "no shelf that opens is near: %s" % [drive.view.port.objects.chests]
	var from: Vector2 = drive.here()
	drive.view._order(drive.view.WorldOrders.OPEN, {"kind": "chest", "id": id})
	for i in FPS * 10:
		await _frame()
		if drive.view.chests.raised(id) >= 1.0:
			break
	drive.view.loot.close()
	failure = await _walk([from], INF)
	if failure == "":
		await _both("2_open")
		await _aslant("2_open_other_side", 135.0)
	return failure


func _both(name: String) -> void:
	await _stand(name, 1.0)
	await _aslant(name + "_aslant")
