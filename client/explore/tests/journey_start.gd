extends RefCounted
## Lets a test choose when the game's next new journey begins, through the file the game reads.

const WorldPort := preload("res://explore/world_port.gd")


## Journeys begun from here on open at this time of day. `folder` is the test's own.
static func at(folder: DirAccess, hour: int, minute: int) -> void:
	write(folder, text(hour, minute))


## A start at this time of day, spelled as content/journey/start.json is.
static func text(hour: int, minute: int) -> String:
	return JSON.stringify({"$schema": "../schemas/journey_start.schema.json", "version": 1,
			"start_hour": hour, "start_minute": minute})


static func write(folder: DirAccess, content: String) -> void:
	WorldPort.start_file = folder.get_current_dir().path_join("start.json")
	var file := FileAccess.open(WorldPort.start_file, FileAccess.WRITE)
	file.store_string(content)
	file.close()


## Frees an exploration scene that stopped at its start, with the parts it had not put in the
## tree yet.
static func drop(scene: Node) -> void:
	for part: Dictionary in scene.get_property_list():
		var node: Variant = scene.get(part.name)
		if node is Node and node != scene and node.get_parent() == null and not node is Window:
			node.free()
	scene.free()
