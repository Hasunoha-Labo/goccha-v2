extends SceneTree
## Real equipping in the real world: the departure's gear is picked up, worn, swapped and taken
## off through the bridge, and the protagonist on screen shows what the public rows say after
## each command, on the next frame, paused or not. In a game that is played, armour never worn before
## comes some frames later and holds nothing up (worn_wait_test.gd has every way that goes).

const Driver := preload("res://explore/tests/driver.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const ItemLook := preload("res://explore/item_look.gd")
const PersonView := preload("res://explore/person_view.gd")
const WorldPort := preload("res://explore/world_port.gd")

var drive: Driver
var view: Node3D
var bare: Mesh


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var texts := WorldPort.definitions()
	var world: GocchaExplore = GocchaExplore.expedition(7, 64, texts[0], texts[1], texts[2], texts[3], texts[4]).world
	drive = Driver.new(self, world)
	view = drive.view
	await Cases.run(self, [_starts_bare, _wears_and_swaps, _changes_while_paused, _takes_off, _new_armour_comes_when_it_is_worked_out],
			drive.dispose, func(count: int) -> String: return "worn gear in the world: %d cases" % count)


func _starts_bare() -> String:
	drive.frame()
	bare = view.player.body_mesh().mesh
	return _shows("", "")


func _wears_and_swaps() -> String:
	for step: Array in [
		["sword", "sword", ""],
		["vest", "sword", "vest"],
		["spear", "spear", "vest"],
		["scale_armor", "spear", "scale_armor"],
		["sword", "sword", "scale_armor"],
		["vest", "sword", "vest"],
	]:
		var failure := _command(step[0], BagContract.EQUIP)
		if failure == "":
			drive.frame()
			failure = _shows(step[1], step[2])
		if failure != "":
			return "equipping %s: %s" % [step[0], failure]
	return ""


func _changes_while_paused() -> String:
	drive.tap(KEY_SPACE)
	drive.frame()
	if not view.port.paused:
		return "the world did not pause"
	for step: Array in [
		["spear", BagContract.EQUIP, "spear", "vest"],
		["vest", BagContract.UNEQUIP, "spear", ""],
		["scale_armor", BagContract.EQUIP, "spear", "scale_armor"],
	]:
		var failure := _command(step[0], step[1])
		if failure == "":
			drive.frame()
			failure = _shows(step[2], step[3])
		if failure != "":
			return "%s %s while paused: %s" % [step[1], step[0], failure]
	drive.tap(KEY_SPACE)
	drive.frame()
	return "" if not view.port.paused else "the world did not resume"


func _takes_off() -> String:
	for step: Array in [["scale_armor", "spear", ""], ["spear", "", ""]]:
		var failure := _command(step[0], BagContract.UNEQUIP)
		if failure == "":
			drive.frame()
			failure = _shows(step[1], step[2])
		if failure != "":
			return "taking off %s: %s" % [step[0], failure]
	return ""


func _new_armour_comes_when_it_is_worked_out() -> String:
	PersonView.at_once = false
	# As if nobody had worn any: looks are kept by the rig's name.
	view.player.body().identity = "worn gear"
	view.player.body().redraw()
	drive.frame()
	bare = view.player.body_mesh().mesh
	for step: Array in [["vest", ""], ["sword", "sword"]]:
		var failure := _command(step[0], BagContract.EQUIP)
		if failure == "":
			drive.frame()
			failure = "" if view.player.worn().hand == step[1] else "the hand has '%s'" % view.player.worn().hand
		if failure != "":
			return "equipping %s: %s" % [step[0], failure]
		if step[0] == "vest" and view.player.body_mesh().mesh != bare:
			return "the vest was worked out while the frame waited"
	var told := Time.get_ticks_msec()
	while view.player.worn().body != "vest" and Time.get_ticks_msec() - told < 20000:
		await process_frame
		drive.frame()
	PersonView.at_once = true
	return _shows("sword", "vest")


## Gives the bag command for the carried piece that looks like `key`, picking it up first.
func _command(key: String, action: String) -> String:
	var port: RefCounted = view.port
	var id := _find(port.objects.bag.items, key)
	if id == 0:
		for row: Dictionary in port.objects.items:
			if row.appearance == key and port.query_pick_up(row.observed_id) == "":
				port.pick_up(row.observed_id)
				drive.frame()
				break
		id = _find(port.objects.bag.items, key)
		if id == 0:
			return "none could be picked up"
	var result: String = port.bag_action(id, action)
	return "" if result == BagContract.ACCEPTED else "the world refused: " + result


static func _find(rows: Array, key: String) -> int:
	for row: Dictionary in rows:
		if row.appearance == key:
			return row.observed_id
	return 0


## The figure shows exactly this weapon, in the hand, and this armour over the body.
func _shows(hand: String, armour: String) -> String:
	var rows := {"hand": "", "body": ""}
	var materials := {"hand": "", "body": ""}
	for row: Dictionary in view.port.objects.bag.items:
		if row.equipped:
			rows[row.slot] = row.appearance
			materials[row.slot] = row.get("material", "")
	if rows != {"hand": hand, "body": armour}:
		return "the bag rows say %s" % rows
	var worn: Dictionary = view.player.worn()
	if worn != {"hand": hand, "body": armour}:
		return "the figure says %s" % worn
	var weapons: Array = view.player.find_children("Weapon", "MeshInstance3D", true, false)
	if weapons.size() != (0 if hand == "" else 1):
		return "%d weapons on the figure" % weapons.size()
	if hand != "" and (weapons[0].mesh != ItemLook.mesh(hand, materials.hand) or not weapons[0].is_visible_in_tree()):
		return "the weapon drawn is not the %s" % hand
	var body: MeshInstance3D = view.player.body_mesh()
	if not body.is_visible_in_tree() or (body.mesh == bare) != (armour == ""):
		return "the body drawn does not fit '%s'" % armour
	var pieces := {}
	for surface in body.mesh.get_surface_count():
		pieces[(body.mesh as ArrayMesh).surface_get_name(surface).get_slice("/", 0)] = true
	pieces.erase("body")
	if pieces.keys() != ([] if armour == "" else [armour]):
		return "the body wears %s" % [pieces.keys()]
	return ""
