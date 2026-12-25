extends "crypt_things_walk.gd"
## Stills of the great tomb in the crypt by the start of the game's own journey: what was pushed out of
## the way to it, the chamber, and the ledge with what lies on it.
## Through tools/offscreen/run.sh with `-- stills`.

const TO_THE_SEAL: Array[Vector2] = [Vector2(27.5, 20.5), Vector2(27.5, 11.5), Vector2(34.4, 11.6)]
const TO_THE_LEDGE: Array[Vector2] = [Vector2(19.5, 19.5), Vector2(19.5, 11.5), Vector2(16.0, 12.3)]


func _through() -> String:
	var failure := await _walk(DOWN[0], INF)
	if failure == "":
		await _take(KEY_PERIOD)
		failure = await _walk(TO_THE_SEAL, INF)
	if failure == "":
		await _stand("1_seal", 1.0)
		await _aslant("1_seal_aslant", 225.0)
		failure = await _walk(DOWN[1].slice(2), INF)
	if failure == "":
		await _take(KEY_PERIOD)
		failure = await _walk(DOWN[2], INF)
	if failure == "":
		await _stand("2_chamber", 1.0)
		failure = await _walk(TO_THE_LEDGE, INF)
	if failure == "":
		await _aslant("3_ledge")
		await _aslant("3_ledge_behind", 225.0)
	return failure
