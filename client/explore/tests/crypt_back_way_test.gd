extends "floor_save_test.gd"
## The crypt's back way through the real world. Up the ladder on the middle floor, out of the shaft
## in the open, which says what it is and carries who stands on it, and down it again. And down it
## alone: the steps up are not seen yet then, and a record made there still says it is below ground.

const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const DrawnGround := preload("res://explore/tests/drawn_ground.gd")
const WorldPointer := preload("res://explore/world_pointer.gd")
const WorldMenu := preload("res://explore/world_menu.gd")
const JourneySlots := preload("res://explore/journey_slots.gd")
const Field := preload("res://explore/cave/cave_field.gd")
## Where the shaft opens, some fifteen metres from the entrance: WorldPort.SEED's region.
const SHAFT := Vector2(782.5, 675.5)
## Where the memorial by the entrance hides it. It is seen from anywhere else about.
const BEHIND_THE_TOWER := Vector2(768.5, 687.5)
## From the way to the stairs down on the middle floor.
const TO_THE_LADDER: Array[Vector2] = [Vector2(29.5, 26.5), Vector2(29.5, 31.5), Vector2(31.5, 31.5)]


func _cases() -> Array:
	return [_out_of_the_shaft_and_in_again, _a_record_made_inside_the_back_way]


func _out_of_the_shaft_and_in_again() -> String:
	await _open("back_way")
	var failure := _reach_the_stairs()
	if failure == "":
		failure = _offered("enter")
	if failure != "":
		return failure
	var entrance := drive.here()
	_use_stairs()
	var port: RefCounted = drive.view.port
	for way: Array in [CryptByStart.DOWN[0], CryptByStart.DOWN[1].slice(0, 3) + TO_THE_LADDER]:
		if way != CryptByStart.DOWN[0]:
			_use_stairs()
			port = drive.view.port
		failure = CryptByStart.go(port, way, drive.frame.bind(8 * TICK))
		if failure != "":
			return failure
	failure = _offered("ladder")
	if failure != "":
		return failure
	var foot := drive.here()
	_use_stairs()
	port = drive.view.port
	if port.is_below() or drive.here().distance_to(entrance) < 3.0:
		return "the ladder led to %s, the entrance is at %s" % [drive.here(), entrance]
	failure = _offered("shaft")
	if failure != "":
		return failure
	failure = _offered_beside_it()
	if failure != "":
		return failure
	var cell := Vector2i(drive.here().floor())
	if port.known_land()[cell].feature != "shaft":
		return "\"%s\" stands where the ladder comes up" % port.known_land()[cell].feature
	for i in 60:
		drive.frame()
	var feet: Vector3 = drive.view.player.global_position
	var boards := DrawnGround.standing(drive.view, feet)
	if absf(boards - feet.y) > 0.03:
		return "feet at %s over the shaft, drawn ground at %s" % [feet.y, boards]
	failure = _says_so_from_afar(cell, BEHIND_THE_TOWER)
	if failure != "":
		return failure
	_use_stairs()
	if not drive.view.port.is_below() or drive.here().distance_to(foot) > 0.5:
		return "down the shaft led to %s, not to the ladder at %s" % [drive.here(), foot]
	return _offered("ladder")


## Whether the pointer still tells the shaft in `cell` for one from `away`, where it is only remembered.
func _says_so_from_afar(cell: Vector2i, away: Vector2) -> String:
	var back := drive.here()
	var failure := drive.walk_to(away, func() -> String: return "")
	if failure != "":
		return failure
	drive.frame(0.0)
	var view := drive.view
	for entity: Dictionary in view.port.snapshot.entities:
		if entity.cell == cell and entity.visible:
			return "the shaft is still in sight from %s" % away
	var middle: Vector2 = view.camera.unproject_position(view.pointer.on_ground(Vector3(cell.x + 0.5, 0.0, cell.y + 0.5)))
	var told: Dictionary = view.pointer.at(middle)
	if told.get("kind") != WorldPointer.STAIRS or told.way != "shaft":
		return "the pointer at the shaft remembered at %s tells %s" % [middle, told]
	return drive.walk_to(back, func() -> String: return "")


## Whether the shaft is offered as such also from the cells about it, where it is still within reach.
func _offered_beside_it() -> String:
	for side: Vector2 in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
		var failure := drive.walk_to(SHAFT + side * 0.75, func() -> String: return "")
		if failure == "" and Vector2i(drive.here().floor()) == Vector2i(SHAFT.floor()):
			failure = "still on the shaft at %s" % drive.here()
		if failure == "":
			failure = _offered("shaft")
		if failure != "":
			return failure
	return drive.walk_to(SHAFT, func() -> String: return "")


## Whether the way at hand is of that kind, and the screen says so.
func _offered(way: String) -> String:
	drive.frame(0.0)
	var port: RefCounted = drive.view.port
	var words: String = WorldMenu.WAYS[way][1]
	if not port.stairs.available or port.way_at_hand() != way or not drive.view._status.text.contains(words):
		return "at the %s: %s, \"%s\"" % [way, port.way_at_hand(), drive.view._status.text]
	return ""


func _a_record_made_inside_the_back_way() -> String:
	await _open("back_way")
	var failure := _reach_the_stairs()
	if failure == "":
		failure = _card_says("above")
	if failure == "":
		failure = drive.walk_to(SHAFT, func() -> String: return "")
	if failure != "":
		return failure
	drive.frame(0.0)
	if not drive.view.port.stairs.available:
		return "no way in at %s" % drive.here()
	_use_stairs()
	var port: RefCounted = drive.view.port
	if not port.is_below() or port.stairs.return_at != null:
		return "the back way led to %s, the way up %s" % [drive.here(), port.stairs.return_at]
	# The first observation here needs ordinary floor and rock too, even
	# though the stair back up is still undiscovered.
	var cave: Node = drive.view.terrain.cave
	var known: Dictionary = port.known_land()
	if cave == null or known.is_empty():
		return "no underground terrain at the back way"
	for cell: Vector2i in known:
		if cave.field.kind(cell) == Field.UNSEEN:
			return "the cave missed known ground at %s on entry" % cell
	return _card_says("below")


## Saves, and reads what the shelf of records will show of it.
func _card_says(place: String) -> String:
	var failure := _save()
	var record: Node = drive.view.get_node("JourneySave")
	var card: Dictionary = JourneySlots.read_card(record.path, record.known)
	if failure == "" and card.get("place", "") != place:
		return "the card says \"%s\", not \"%s\"" % [card.get("place", ""), place]
	return failure
