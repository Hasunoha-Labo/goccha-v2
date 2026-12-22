extends "res://furniture/tests/furniture_sheet.gd"
## Offscreen pictures of rooms furnished with the tavern, workshop and chapel pieces together with v1's.
##
##   bash tools/offscreen/run.sh build/furniture/<name> res://furniture/tests/trades_rooms.gd -- [<room>]...
##
## Writes <room>.png, the whole room; <room>_as_the_game_opens.png, from the distance the game opens at;
## <room>_night.png, by the pieces' own lamps; and, where something hangs from the ceiling,
## <room>_under_the_floor.png, from inside under the real upper floor. The other pictures look in from
## above, so they leave that floor out, and its lamps hang where it would be. Without a name it draws
## every room of ROOMS.

const NIGHT := 22 * 60

## As SCENES of furniture_sheet.gd.
const ROOMS := {
	"tavern": {
		"floor": "wood", "covered": true, "size": [7, 5], "centre": [3.0, 0.3, 1.9], "from": 15.0,
		"colours": {"timber": "leather", "masonry": "stone", "cloth": "clay"},
		"windows": [[0, 2, 1]],
		"pieces": [
			["stage", 0, 0, 0], ["wall_instruments", 2, 0, 0], ["target_board", 3, 0, 0],
			["keg_rack", 4, 0, 0], ["wine_rack", 5, 0, 0], ["pantry_shelf", 6, 0, 0],
			["tavern_counter", 4, 2, 0], ["tavern_counter", 5, 2, 0], ["tavern_counter", 6, 2, 0],
			["counter_stool", 4, 3, 0], ["counter_stool", 5, 3, 0], ["counter_stool", 6, 3, 0],
			["window_curtains", 0, 2, 1], ["dish_stand", 0, 3, 1], ["card_table", 2, 3, 0],
			["wood_stool", 1, 3, 0], ["wood_stool", 3, 3, 0], ["wood_stool", 2, 4, 0],
			["tavern_table", 5, 4, 0], ["wood_stool", 4, 4, 0], ["oak_barrel", 0, 4, 0],
			["candle_ring", 3, 2, 0], ["hanging_lantern", 5, 2, 0], ["hanging_lantern", 2, 3, 0],
		],
		"tops": [["clutter_meal", "tavern_table", [5, 4], 0.0, 0.0], ["clutter_tankards", "tavern_counter", [5, 2], 0.0, -0.09375]],
		"people": [[0.55, 0.15625, 0.0, 0.0], [3.0, 0.0, 1.55, 180.0], [5.0, 0.0, 1.35, 0.0]],
	},
	"workshop": {
		"floor": "stone", "covered": true, "size": [7, 5], "centre": [3.0, 0.3, 1.9], "from": 15.0,
		"colours": {"timber": "wood", "masonry": "clay", "cloth": "clay"},
		"windows": [[5, 0, 0]],
		"pieces": [
			["pottery_kiln", 0, 0, 0], ["ware_shelf", 1, 0, 0], ["tool_rack", 2, 0, 0], ["wall_mirror", 6, 0, 0],
			["potters_wheel", 1, 2, 0], ["loom", 3, 1, 0], ["wood_stool", 3, 2, 0], ["wool_basket", 4, 1, 0],
			["window_curtains", 5, 0, 0], ["cutting_table", 5, 1, 0], ["tanning_frame", 0, 3, 1],
			["workbench", 6, 3, 3], ["timber_stack", 3, 4, 0], ["spinning_wheel", 6, 1, 3], ["parts_bin", 1, 4, 0],
			["hanging_lantern", 5, 1, 0],
		],
		"tops": [["clutter_tools", "workbench", [6, 3], 0.0, 0.0]],
		"people": [[1.0, 0.0, 2.75, 180.0], [5.0, 0.0, 1.7, 180.0]],
	},
	"chapel": {
		"floor": "stone", "covered": true, "size": [7, 6], "centre": [3.0, 0.3, 2.3], "from": 16.0,
		"colours": {"timber": "bone", "masonry": "stone", "cloth": "salt"},
		"windows": [],
		"pieces": [
			["altar", 3, 0, 0], ["tapestry", 3, 0, 0], ["shrine_statue", 2, 0, 0], ["shrine_statue", 4, 0, 0],
			["votive_stand", 5, 0, 0], ["chapel_bell", 0, 5, 1], ["pulpit", 1, 1, 0], ["censer", 4, 1, 0],
			["kneeler", 5, 1, 0], ["gul_rug", 3, 1, 0], ["gul_rug", 3, 2, 0],
			["pew", 2, 3, 2], ["pew", 5, 3, 2], ["pew", 2, 4, 2], ["pew", 5, 4, 2],
			["chapel_font", 3, 5, 0], ["potted_plant", 6, 0, 0], ["candelabra", 0, 0, 0],
			["oil_lamp_bowl", 3, 0, 0], ["candle_ring", 3, 3, 0],
		],
		"tops": [], "people": [[3.0, 0.03125, 2.2, 180.0], [1.0, 0.25, 1.05, 0.0]],
	},
	"forge_corner": {
		"floor": "stone", "size": [3, 3], "centre": [1.0, 0.35, 0.9], "from": 8.5,
		"colours": {"timber": "leather", "masonry": "iron", "cloth": "clay"},
		"windows": [],
		"pieces": [
			["forge", 0, 0, 0], ["forge_bellows", 1, 0, 0], ["coal_bin", 2, 0, 0], ["anvil", 0, 1, 0],
			["quench_trough", 2, 1, 3],
		],
		"tops": [], "people": [[0.65, 0.0, 0.75, 180.0]],
	},
	"parlour": {
		"floor": "wood", "covered": true, "size": [4, 3], "centre": [1.5, 0.35, 0.9], "from": 10.0,
		"colours": {"timber": "wood", "masonry": "clay", "cloth": "dragonscale"},
		"windows": [[1, 0, 0]],
		"pieces": [
			["standing_clock", 0, 0, 0], ["window_curtains", 1, 0, 0], ["hearth", 2, 0, 0], ["wall_mirror", 3, 0, 0],
			["settle", 0, 1, 1], ["tavern_table", 2, 2, 0], ["wood_chair", 3, 2, 3], ["round_rug", 1, 1, 0],
			["candle_ring", 1, 1, 0],
		],
		"tops": [["clutter_vase", "tavern_table", [2, 2], 0.0, 0.0]], "people": [[3.0, 0.0, 0.9, 180.0]],
	},
}

var _rooms := []


func _arguments() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--"):
			continue
		if not ROOMS.has(argument):
			return "no room %s; there are %s" % [argument, ROOMS.keys()]
		_rooms.append(argument)
	if _rooms.is_empty():
		_rooms = ROOMS.keys()
	scene = _rooms[0]
	return ""


func _run() -> void:
	await super()
	if _failure == "":
		print("GOCCHA_TRADES_ROOMS_OK")


func _scene() -> void:
	for room: String in _rooms:
		await _shoot_room(room, NOON, "")
		await _shoot_room(room, NIGHT, "_night")


func _shoot_room(room: String, hour: int, suffix: String) -> void:
	var plan: Dictionary = ROOMS[room]
	minute = hour
	_light._apply(Daylight.look(minute, false))
	var stage := Node3D.new()
	root.add_child(stage)
	_room(stage, plan)
	var centre := Vector3(plan.centre[0], plan.centre[1], plan.centre[2])
	_look(centre, plan.from)
	await _shoot("/%s%s.png" % [room, suffix])
	if suffix == "":
		_look(centre, FreeCamera.QUARTER_DISTANCE)
		await _shoot("/%s_as_the_game_opens.png" % room)
		if plan.get("covered", false):
			await _shoot_below(stage, room, plan)
	stage.queue_free()
	await process_frame


## The room from the height of a face, with the upper floor of its material laid over every cell.
func _shoot_below(stage: Node3D, room: String, plan: Dictionary) -> void:
	for piece: Array in Stage.over(plan):
		_put(stage, piece[0], piece[1], piece[2])
	var held := pitch
	pitch = -2.0
	_look(Vector3(plan.centre[0], 0.75, plan.centre[2]), plan.from * 0.8)
	await _shoot("/%s_under_the_floor.png" % room)
	pitch = held
