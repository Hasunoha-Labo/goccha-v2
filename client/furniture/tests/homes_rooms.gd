extends "res://furniture/tests/furniture_sheet.gd"
## Rooms that use the pieces for inns, homes and shops together with v1's, and people in the beds.
##
##   bash tools/offscreen/run.sh build/furniture/<name> res://furniture/tests/homes_rooms.gd -- [<room>]...
##
## Writes <room>.png close enough to judge the pieces and <room>_as_the_game_opens.png from the
## distance the game opens at. ROOMS follows SCENES of furniture_sheet.gd; `lying` are figures on
## their backs, [x, height of the bedding, z, heading of the feet in degrees].

const ROOMS := {
	"inn_room": {
		"floor": "wood", "size": [7, 4], "centre": [2.9, 0.3, 1.4], "from": 13.0,
		"colours": {"timber": "leather", "masonry": "stone", "cloth": "clay"},
		"pieces": [
			["bunk_bed", 0, 0, 0], ["guest_bed", 1, 0, 0], ["nightstand", 2, 0, 0], ["umbrella_stand", 3, 0, 0],
			["canopy_bed", 4, 0, 0], ["washstand", 6, 0, 0], ["wall_lantern", 2, 0, 0], ["luggage_stand", 3, 3, 0],
			["reception_desk", 1, 2, 0], ["woven_rug", 4, 2, 0], ["armchair", 3, 2, 1], ["folding_screen", 5, 2, 0],
			["wash_tub", 6, 2, 0], ["potted_plant", 0, 3, 0],
		],
		"tops": [["clutter_candle", "nightstand", [2, 0], 0.0, 0.0], ["counter_bell", "reception_desk", [1, 2], -0.25, 0.0625]],
		"people": [[1.2, 0.0, 1.45, 0.0], [1.7, 0.0, 2.85, 190.0]], "lying": [],
	},
	"home": {
		"floor": "wood", "size": [7, 4], "centre": [2.9, 0.3, 1.4], "from": 13.0,
		"colours": {"timber": "wood", "masonry": "clay", "cloth": "dragonscale"},
		"pieces": [
			["water_jar", 0, 0, 0], ["kitchen_sink", 1, 0, 0], ["cooking_stove", 2, 0, 0], ["dish_cupboard", 3, 0, 0],
			["hearth", 4, 0, 0], ["double_bed", 5, 0, 0], ["tavern_table", 1, 2, 0], ["wood_chair", 0, 2, 1],
			["wood_chair", 2, 2, 3], ["rocking_chair", 3, 1, 1], ["round_rug", 4, 1, 0], ["cradle", 5, 1, 0],
			["armchair", 3, 2, 1], ["child_bed", 5, 2, 0], ["toy_box", 6, 2, 0], ["wool_basket", 4, 2, 0],
		],
		"tops": [["clutter_meal", "tavern_table", [1, 2], 0.0, 0.0]],
		"people": [[1.6, 0.0, 0.75, 180.0], [2.6, 0.0, 3.0, 215.0]], "lying": [],
	},
	"shop": {
		"floor": "wood", "size": [6, 4], "centre": [2.5, 0.3, 1.4], "from": 12.0,
		"colours": {"timber": "wood", "masonry": "stone", "cloth": "ether"},
		"pieces": [
			["cloth_shelf", 0, 0, 0], ["cloth_shelf", 1, 0, 0], ["display_shelf", 2, 0, 0], ["coat_rack", 3, 0, 0],
			["umbrella_stand", 4, 0, 0], ["step_stool", 1, 1, 0], ["dress_form", 0, 2, 0], ["dress_form", 0, 3, 0],
			["display_case", 1, 2, 0], ["display_case", 2, 2, 0], ["shop_counter", 3, 2, 0], ["folding_screen", 5, 1, 0],
			["woven_rug", 4, 3, 0],
		],
		"tops": [["counter_bell", "shop_counter", [3, 2], -0.25, 0.0], ["clutter_scale", "shop_counter", [3, 2], 0.1875, 0.0]],
		"people": [[3.0, 0.0, 1.3, 0.0], [2.2, 0.0, 3.0, 180.0]], "lying": [],
	},
	"in_use": {
		"floor": "wood", "size": [7, 4], "centre": [3.0, 0.3, 1.3], "from": 12.5,
		"colours": {"timber": "wood", "masonry": "stone", "cloth": "ether"},
		"pieces": [
			["guest_bed", 0, 0, 0], ["double_bed", 1, 0, 0], ["canopy_bed", 3, 0, 0], ["bunk_bed", 5, 0, 0],
			["luggage_stand", 5, 2, 0], ["kitchen_sink", 6, 0, 0], ["wash_tub", 0, 2, 0], ["rocking_chair", 1, 2, 0],
			["armchair", 2, 2, 0], ["reception_desk", 3, 2, 0],
		],
		"tops": [],
		"people": [[6.0, 0.0, 0.52, 180.0], [3.25, 0.0, 1.5, 0.0], [3.0, 0.0, 2.7, 180.0]],
		"lying": [
			[0.0, 0.25, 0.40625, 0.0], [1.2, 0.3125, 0.4375, 0.0], [1.8, 0.3125, 0.4375, 0.0], [3.2, 0.3125, 0.4375, 0.0],
			[5.42, 0.125, -0.03125, 90.0], [5.42, 0.6875, -0.03125, 90.0],
		],
	},
}


func _arguments() -> String:
	for argument in OS.get_cmdline_user_args():
		if ROOMS.has(argument):
			wanted.append(argument)
		elif argument != "--capture":
			return "no room %s; there are %s" % [argument, ROOMS.keys()]
	if wanted.is_empty():
		wanted.assign(ROOMS.keys())
	return ""


func _run() -> void:
	await super()
	print("GOCCHA_HOMES_ROOMS_OK")


func _sheet() -> void:
	for room: String in wanted:
		var plan: Dictionary = ROOMS[room]
		var stage := Node3D.new()
		root.add_child(stage)
		_room(stage, plan)
		for at: Array in plan.lying:
			_lie(stage, Vector3(at[0], at[1], at[2]), deg_to_rad(at[3]))
		var centre := Vector3(plan.centre[0], plan.centre[1], plan.centre[2])
		_look(centre, float(plan.from))
		await _shoot("/%s.png" % room)
		_look(centre, FreeCamera.QUARTER_DISTANCE)
		await _shoot("/%s_as_the_game_opens.png" % room)
		stage.queue_free()
		await process_frame


## The protagonist on their back: the soles at `at`, the back of the head on the bedding.
func _lie(parent: Node3D, at: Vector3, feet: float) -> void:
	var bed := Node3D.new()
	bed.position = at + Vector3(0, 8.5 / 32.0, 0)
	bed.basis = Basis(Vector3.UP, feet) * Basis(Vector3.RIGHT, -PI / 2.0)
	parent.add_child(bed)
	_person(bed, Vector3.ZERO, 0.0)
