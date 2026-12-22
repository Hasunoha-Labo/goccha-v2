extends SceneTree
## The shared human-relative scale (#138) on the meshes the client really loads:
## the rendered protagonist sets the reference, certified gear is left alone, a
## medicine shows 1.5x its physical size once, and bad input never
## yields 0, NaN or a crash.

const HumanScale := preload("res://explore/human_scale.gd")
const ACTOR := "res://assets/v1/actors/actor_player_wanderer_anim.glb"
const SWORD := "res://assets/v1/props/item_iron_sword.glb"
## Owner decisions 2026-12-20 (#138): medicines show 1.5x their physical size,
## the whetstone and scroll 2x, tiny worn gear (the ring) 3x.
const MEDICINE_DISPLAY := 1.5
const SMALL_DISPLAY := 2.0
const TINY_WORN_DISPLAY := 3.0

var cases := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [
		_reference_is_the_rendered_protagonist,
		_certified_sword_keeps_its_size,
		_salve_shows_one_and_a_half_times_once,
		_normal_items_show_their_physical_size,
		_bad_input_leaves_the_mesh_unscaled,
		_pipeline_only_sources_are_not_appearances,
		_procedural_parcel_fits_the_anonymous_size,
	]:
		cases += 1
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("human scale: %d cases" % cases)
	print("GOCCHA_TEST_OK")
	quit()


func _size(path: String) -> Vector3:
	var scene: Node = (load(path) as PackedScene).instantiate()
	var box := AABB()
	var first := true
	for node in scene.find_children("*", "MeshInstance3D", true, false):
		var part := (node as MeshInstance3D).mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	scene.free()
	return box.size


func _reference_is_the_rendered_protagonist() -> String:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(HumanScale.DATA))
	var height: float = data.reference.standing_height
	var shown := _size(ACTOR).y
	if not is_equal_approx(shown, height):
		return "rendered bind height %.5f, reference %.5f" % [shown, height]
	var salve: float = data.appearances.salve.ratio * height
	if not is_equal_approx(HumanScale.physical("salve"), salve):
		return "salve physical %.5f, expected %.5f" % [HumanScale.physical("salve"), salve]
	if not is_equal_approx(HumanScale.target("salve"), salve * data.appearances.salve.display):
		return "salve target %.5f, expected %.5f" % [HumanScale.target("salve"), salve * data.appearances.salve.display]
	return ""


func _certified_sword_keeps_its_size() -> String:
	var size := _size(SWORD)
	var factor := HumanScale.factor("sword", size)
	if factor != 1.0:
		return "the socket-certified sword (%s) would be scaled by %f" % [size, factor]
	return ""


func _salve_shows_one_and_a_half_times_once() -> String:
	# v1 item_herb_salve.glb, measured from its accessors.
	var raw := Vector3(0.125, 0.15625, 0.125)
	if not is_equal_approx(HumanScale.target("salve"), MEDICINE_DISPLAY * HumanScale.physical("salve")):
		return "salve shows %.5f for a physical %.5f" % [HumanScale.target("salve"), HumanScale.physical("salve")]
	var factor := HumanScale.factor("salve", raw)
	var shown := raw * factor
	if not is_equal_approx(maxf(shown.x, maxf(shown.y, shown.z)), HumanScale.target("salve")):
		return "scaled salve %s misses %.5f" % [shown, HumanScale.target("salve")]
	if HumanScale.factor("salve", shown) != 1.0:
		return "an already scaled salve would be scaled again"
	if HumanScale.factor("salve", shown * 1.02) != 1.0 or HumanScale.factor("salve", shown * 1.05) == 1.0:
		return "tolerance does not separate a 2% from a 5% difference"
	return ""


func _normal_items_show_their_physical_size() -> String:
	for key in ["stone_chunk", "chitin_scrap", "leather_scrap", "sword", "spear", "vest", "scale_armor", "parcel"]:
		if not is_equal_approx(HumanScale.target(key), HumanScale.physical(key)):
			return "%s shows %.5f for a physical %.5f" % [key, HumanScale.target(key), HumanScale.physical(key)]
	for key in ["whetstone", "scroll_identify", "travel_ration"]:
		if not is_equal_approx(HumanScale.target(key), SMALL_DISPLAY * HumanScale.physical(key)):
			return "%s is not shown twice as large" % key
	# v1 item_travel_ration.glb, 0.21875 long, already is 2x of 7/6 grasp: drawn as it is.
	if HumanScale.factor("travel_ration", Vector3(0.21875, 0.140625, 0.140625)) != 1.0:
		return "the raw travel ration is scaled again"
	if not is_equal_approx(HumanScale.target("silver_ring"), TINY_WORN_DISPLAY * HumanScale.physical("silver_ring")):
		return "the ring is not shown three times as large"
	# v1 item_silver_ring.glb, 0.125 long: 3x of a 0.03125 ring is 0.09375.
	var ring := Vector3(0.125, 0.125, 0.0625)
	if not is_equal_approx(HumanScale.factor("silver_ring", ring) * 0.125, HumanScale.target("silver_ring")):
		return "the raw ring does not reach its 3x size"
	if HumanScale.physical("unknown") != 0.0:
		return "an unregistered key reports a physical size"
	return ""


func _bad_input_leaves_the_mesh_unscaled() -> String:
	var fine := Vector3(0.1, 0.1, 0.1)
	for args: Array in [
		["", fine], ["unknown", fine], ["iron", fine],
		["salve", Vector3.ZERO], ["salve", Vector3(-0.1, 0.1, 0.1)],
		["salve", Vector3(NAN, 0.1, 0.1)], ["salve", Vector3(INF, 0.1, 0.1)],
	]:
		if HumanScale.problem(args[0], args[1]) == "":
			return "%s accepted" % [args]
		var factor := HumanScale.factor(args[0], args[1])
		if factor != 1.0:
			return "%s gave %f" % [args, factor]
	if HumanScale.has("") or HumanScale.target("unknown") != 0.0:
		return "unregistered keys report a size"
	return ""


func _pipeline_only_sources_are_not_appearances() -> String:
	for key in ["item_mana_potion", "item_return_potion", "item_antidote_vial", "mana_potion"]:
		if HumanScale.has(key):
			return "%s is reachable from the game" % key
	for key in ["salve", "travel_ration", "whetstone", "stone_chunk", "chitin_scrap", "leather_scrap", "scroll_identify", "silver_ring", "sword", "spear", "vest", "scale_armor", "parcel"]:
		if not HumanScale.has(key):
			return "%s is missing" % key
	return ""


## The fallback drawn for an unknown item is procedural: any proportions, one size.
func _procedural_parcel_fits_the_anonymous_size() -> String:
	var target := HumanScale.target("parcel")
	# Same physical size as the scroll (grasp x1.6), but never enlarged for display.
	if not is_equal_approx(target, HumanScale.physical("parcel")) or not is_equal_approx(target, HumanScale.physical("scroll_identify")):
		return "parcel %.5f differs from the scroll's physical %.5f" % [target, HumanScale.physical("scroll_identify")]
	for size: Vector3 in [Vector3(1, 0.6, 0.8), Vector3(0.05, 0.03, 0.04), Vector3(0.2, 0.2, 0.2)]:
		var box := BoxMesh.new()
		box.size = size
		var raw := box.get_aabb().size
		var shown := raw * HumanScale.factor("parcel", raw)
		if not is_equal_approx(maxf(shown.x, maxf(shown.y, shown.z)), target):
			return "a %s parcel shows %s, not %.5f long" % [size, shown, target]
	return ""
