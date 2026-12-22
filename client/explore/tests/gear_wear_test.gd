extends SceneTree
## Gear that wears out in the game a player starts (worn_out.gd): the line and the mark as the sword
## is nearly worn out and as it breaks, the sound of the break, the sword that stays in the hand with its broken look,
## and the repair kit from the bag's own menu that brings it back.

const Driver := preload("res://explore/tests/driver.gd")
const ItemLook := preload("res://explore/item_look.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WornOut := preload("res://explore/tests/worn_out.gd")

var drive: Driver
var view: Node3D
var fight: RealFight
var _dir := DirAccess.create_temp("wear")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Runner.run(self, [_wears_out_and_is_mended], func() -> void: await drive.dispose(),
			func(count: int) -> String: return "gear wear: %d cases" % count)


func _wears_out_and_is_mended() -> String:
	var failure := WornOut.put(_dir.get_current_dir())
	if failure != "":
		return failure
	view = load(Driver.SCENE).instantiate()
	view.get_node("JourneySave").path = _dir.get_current_dir().path_join("journey")
	root.add_child(view)
	current_scene = view
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	failure = fight.find()
	if failure == "":
		failure = drive.gather()
	if failure == "":
		failure = await fight.wear(await fight.carried("sword"))
	if failure != "":
		return failure
	if view.status_panel.gear_marks.hand[0].visible:
		return "a sword with 14 of 40 left is marked"
	failure = await _strike(7)
	if failure == "":
		failure = _told("鉄製の剣が傷んできた（7/40）", "7/40")
	if failure != "":
		return failure
	if view.sounds._world_voice.playing or view.player.worn().hand != "sword":
		return "the sword breaks before its time"
	failure = await _strike(0)
	if failure == "":
		failure = _told("鉄製の剣が壊れた！", "破損")
	if failure != "":
		return failure
	if view.sounds._world_voice.get_meta("cue", "") != view.sounds.GEAR_BREAK or _held() != ItemLook.mesh("sword", "iron", true):
		return "it broke with the sound %s and a hand of '%s'" % [view.sounds._world_voice.get_meta("cue", ""), view.player.worn().hand]
	return await _mend()


## What the figure has in its hand.
func _held() -> Mesh:
	var weapon: MeshInstance3D = view.player.find_child("Weapon", true, false)
	return weapon.mesh if weapon != null else null


## Strikes until the sword has `points` left.
func _strike(points: int) -> String:
	return await fight._walk_until(func() -> bool: return _left() == points, func() -> Vector2:
		var answer: String = view.port.query_attack(fight.foe_id)
		if answer == "" and _left() > points:
			drive.tap(KEY_J)
		return -fight.apart().normalized() if answer == "out_of_reach" else Vector2.ZERO)


func _left() -> int:
	for row: Dictionary in view.port.objects.bag.items:
		if row.equipped and row.slot == "hand":
			return row.durability.points
	return -1


func _told(line: String, mark: String) -> String:
	var shown: Array = view.status_panel.gear_marks.hand
	if not view._status.text.contains(line):
		return "the line reads %s" % view._status.text
	return "" if shown[0].visible and shown[1].text == mark else "the mark reads %s" % shown[1].text


func _mend() -> String:
	drive.tap(KEY_SPACE)
	drive.tap(KEY_TAB)
	await _frame()
	var row: RefCounted = view.inventory.bag.worn("hand")
	view.inventory._open_context(row)
	await _frame()
	for button: Button in view.inventory.menu.find_children("*", "Button", true, false):
		if button.text.begins_with("修理キットで直す"):
			drive.click(MOUSE_BUTTON_LEFT, button.get_global_rect().get_center())
	await _frame()
	await _frame()
	if _left() != 30 or view.status_panel.gear_marks.hand[0].visible or _held() != ItemLook.mesh("sword", "iron"):
		return "the kit left %d, a mark %s and a hand of '%s'" % [_left(), view.status_panel.gear_marks.hand[0].visible, view.player.worn().hand]
	if not view.inventory._footer.text.contains("鉄製の剣　直した"):
		return "the bag says %s" % view.inventory._footer.text
	return ""


## A frame of the world and one of the engine, in which the bag reads what the world shows.
func _frame() -> void:
	await fight.step()
	# It tells of itself before the nodes run.
	await process_frame
	await process_frame
