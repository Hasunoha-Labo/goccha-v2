extends RefCounted
## What the character remembers of a floor they are not on, for the map, asked the way the map asks
## the port about the floor they are on. Nothing of it changes until they are there again.

var number: int
var snapshot := {}
var objects := {}
## The kind of entrance it is below, as `stairs.place` of the port, "" above ground.
var place := ""
var _port: RefCounted
var _told := {}


func _init(port: RefCounted, which: int) -> void:
	_port = port
	number = which
	_told = port.floor_memory(which)
	snapshot = {"entities": _told.entities}
	objects = {"sacks": _told.sacks}
	place = _told.place


func area_size() -> Vector2i:
	return _told.size


func is_below() -> bool:
	return place != ""


func known_features() -> Dictionary:
	return _told.known


func terrain(area: Rect2i) -> Dictionary:
	return _port.floor_terrain(number, area)


## How many storeys below ground the floor `which` lies, counted by the ways up the character knows both
## ends of. 0 above ground, and where no such ways lead there.
static func depth(port: RefCounted, which: int) -> int:
	var storeys := 0
	while true:
		var told: Dictionary = {} if storeys == 0 and not port.is_below() and which == port.floor_number() else port.floor_memory(which)
		if told.is_empty() or told.place == "":
			return storeys
		var above := -1
		for entity: Dictionary in told.entities:
			if entity.get("leads", "") == "up":
				above = port.floor_beyond(which, entity.id).get("floor", -1)
		if above < 0:
			return 0
		which = above
		storeys += 1
	return 0
