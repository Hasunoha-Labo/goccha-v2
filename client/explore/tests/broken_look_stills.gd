extends SceneTree
## Stills of a weapon and a vest of one material that a fight breaks, in the game a player starts: on
## the traveller, from the usual view, from near and from behind, broken and as a kit mends one and then the other;
## or beside whole ones in the bag and on the ground. One stance and one light for all of them.
## Arguments after `--`:
##   material=<id>             iron by default
##   weapon=sword|spear        sword by default
##   then=weapon|vest|off      what is mended first, or both are taken off
## Writes /out/<material>_<what>.png. Through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const WornOut := preload("res://explore/tests/worn_out.gd")
## What each holds when whole.
const FULL := {"sword": 40, "spear": 45, "vest": 35}

var drive: Driver
var fight: RealFight
var _material := "iron"
var _weapon := "sword"
var _then := "weapon"
var _dir := DirAccess.create_temp("broken")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("material="):
			_material = argument.trim_prefix("material=")
		if argument.begins_with("weapon="):
			_weapon = argument.trim_prefix("weapon=")
		if argument.begins_with("then="):
			_then = argument.trim_prefix("then=")
	var goods: Array = [{"supply": {"item": "repair_kit", "count": 2}}]
	for item: String in [_weapon, "vest"]:
		for worn: int in [0, FULL[item] - 1]:
			goods.append({"gear": {"item": item, "material": _material, "worn_points": worn, "labelled": true}})
	var failure := WornOut.put(_dir.get_current_dir(), goods, 1)
	if failure == "":
		var view: Node3D = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		fight = RealFight.new(drive)
		failure = await _play()
		await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_BROKEN_LOOK_STILLS_OK")
	quit()


func _play() -> String:
	var view := drive.view
	var failure := drive.gather()
	if failure != "":
		return failure
	var ids := {}
	for row: Dictionary in view.port.objects.bag.items:
		if row.identified and FULL.has(row.appearance) and row.get("material") == _material:
			ids[[row.appearance, row.durability.points == 1]] = row.observed_id
	if ids.size() != 4:
		return "the start gave %s" % [ids]
	# One blow breaks each of the pieces with a point left.
	for item: String in [_weapon, "vest"]:
		failure = await fight.wear(ids[[item, true]])
		if failure != "":
			return failure
	failure = fight.find()
	if failure == "":
		failure = await fight.approach(1.5)
	if failure == "":
		failure = await _break("hand")
	if failure == "":
		failure = await _break("body")
	if failure != "":
		return failure
	# Away from the opponent, then until the stance has settled and the white of a bite is gone.
	for i in 24:
		fight.port.set_move(fight.apart().normalized())
		await fight.step()
	fight.port.set_move(Vector2.ZERO)
	for i in 20:
		await fight.step()
	drive.tap(KEY_SPACE)
	if _then != "off":
		await _body("both")
		var order: Array[String] = [_weapon, "vest"]
		if _then == "vest":
			order.reverse()
		for item: String in order:
			if view.port.bag_action(ids[[item, true]], BagContract.REPAIR) != BagContract.ACCEPTED:
				return "the %s is not mended" % item
			await _wait(2)
			if item == order[0]:
				await _body(order[1])
		await _body("whole")
		return ""
	for item: String in [_weapon, "vest"]:
		view.port.bag_action(ids[[item, true]], BagContract.UNEQUIP)
	drive.tap(KEY_TAB)
	await _wait(10)
	await _still("bag")
	for item: String in [_weapon, "vest"]:
		var at: Vector2 = view.find_child("Item%d" % ids[[item, true]], true, false).get_global_rect().get_center()
		var event := InputEventMouseMotion.new()
		event.position = at
		root.push_input(event, true)
		root.warp_mouse(at)
		OS.delay_msec(150)
		await _wait(6)
		await _still("card_" + item)
	drive.tap(KEY_TAB)
	drive.tap(KEY_SPACE)
	for piece: Array in ids:
		if view.port.bag_action(ids[piece], BagContract.DROP) != BagContract.ACCEPTED:
			return "%s is not put down" % [piece]
		await _walk(Vector2(1, 0), 14)
	drive.tap(KEY_SPACE)
	for i in 6:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	await _wait(24)
	await _still("ground")
	return ""


## Fights until what is worn in `slot` breaks.
func _break(slot: String) -> String:
	for i in 40:
		if fight.port.objects.bag.items.any(func(row: Dictionary) -> bool:
				return row.equipped and row.slot == slot and row.durability.points == 0):
			return ""
		if slot == "body":
			var failure := await fight.stand()
			if failure != "":
				return failure
		else:
			if fight.port.query_attack(fight.foe_id) == "":
				drive.tap(KEY_J)
			for j in 8:
				await fight.step()
	return "the %s does not break" % slot


func _walk(way: Vector2, frames: int) -> void:
	for i in frames:
		fight.port.set_move(way)
		await fight.step()
	fight.port.set_move(Vector2.ZERO)


## The traveller from the front, from the usual view and from near, then from behind.
func _body(title: String) -> void:
	var heading: float = fight.me().heading
	drive.face(-Vector2(sin(heading + 0.5), cos(heading + 0.5)))
	await _wait(24)
	await _still("usual_" + title)
	for i in 12:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	await _wait(24)
	await _still("near_" + title)
	drive.face(Vector2(sin(heading + 0.5), cos(heading + 0.5)))
	await _wait(24)
	await _still("back_" + title)
	for i in 12:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.tap(KEY_C)
	await _wait(24)


func _wait(frames: int) -> void:
	for i in frames:
		drive.frame()
	await process_frame


func _still(title: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/out/%s_%s.png" % [_material, title])
