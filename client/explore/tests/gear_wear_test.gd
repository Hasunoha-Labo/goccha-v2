extends SceneTree
## Gear that wears out in the game a player starts (worn_out.gd): the line and the mark as the sword
## is nearly worn out and as it breaks, the sound of the break, the sword that stays in the hand with its broken look,
## and the repair kit from the bag's own menu that brings it back.

const Driver := preload("res://explore/tests/driver.gd")
const ItemLook := preload("res://explore/item_look.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const MarkRow := preload("res://explore/ui/mark_row.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const UiStyle := preload("res://explore/ui/ui_style.gd")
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
	if _mark() != null or _left().condition in ["worn", "broken"]:
		return "a sword with %s left is marked from the start" % _left()
	failure = await _strike("worn")
	if failure == "":
		failure = _told("硫黄製の剣が傷んできた（%d/%d）" % [_left().points, _left().max], MarkRow.piece(UiStyle.voxel_texture("sil_rhand"), false))
	if failure != "":
		return failure
	if view.sounds._world_voice.has_meta("cue") or view.player.worn().hand != "sword":
		return "the sword breaks before its time"
	failure = await _strike("broken")
	if failure == "":
		failure = _told("硫黄製の剣が壊れた！", MarkRow.piece(UiStyle.voxel_texture("sil_rhand"), true))
	if failure != "":
		return failure
	if not view.sounds._world_voice.playing or view.sounds._world_voice.get_meta("cue", "") != view.sounds.GEAR_BREAK or _held() != ItemLook.mesh("sword", "sulfur", true):
		return "it broke with the sound %s and a hand of '%s'" % [view.sounds._world_voice.get_meta("cue", ""), view.player.worn().hand]
	return await _mend()


## What the figure has in its hand.
func _held() -> Mesh:
	var weapon: MeshInstance3D = view.player.find_child("Weapon", true, false)
	return weapon.mesh if weapon != null else null


## Strikes until the sword is in that condition.
func _strike(condition: String) -> String:
	return await fight._walk_until(func() -> bool: return _left().condition == condition, func() -> Vector2:
		var answer: String = view.port.query_attack(fight.foe_id)
		if answer == "" and _left().condition != condition:
			drive.tap(KEY_J)
		return -fight.apart().normalized() if answer == "out_of_reach" else Vector2.ZERO)


## What the bag tells of how long the sword in the hand still lasts.
func _left() -> Dictionary:
	for row: Dictionary in view.port.objects.bag.items:
		if row.equipped and row.slot == "hand":
			return row.durability
	return {"points": -1, "max": -1, "condition": "nothing in the hand"}


## The mark at the top left for what the hand holds.
func _mark() -> TextureRect:
	return view.status_panel.marks.get_node_or_null("hand")


func _told(line: String, picture: Texture2D) -> String:
	if not view._status.text.contains(line):
		return "the line reads %s" % view._status.text
	return "" if _mark() != null and _mark().texture == picture else "the mark shows %s" % _mark()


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
	var mended: float = _left().max * WornOut.item("repair_kit").kind.supply.effect.repair.up_to_permille / 1000.0
	# Less than a point is told as one.
	if absf(_left().points - mended) >= 1.0 or _mark() != null or _held() != ItemLook.mesh("sword", "sulfur"):
		return "the kit left %s, a mark %s and a hand of '%s'" % [_left(), _mark(), view.player.worn().hand]
	if not view.inventory._footer.text.contains("硫黄製の剣　直した"):
		return "the bag says %s" % view.inventory._footer.text
	return ""


## A frame of the world and one of the engine, in which the bag reads what the world shows.
func _frame() -> void:
	await fight.step()
	# It tells of itself before the nodes run.
	await process_frame
	await process_frame
