extends SceneTree
## Offscreen film of one blow with each of some weapons, in the game a player starts, at its first
## opponent, which here lasts longer and strikes weakly, so that it stays with one: walk up, strike, change.
## The departure's goods are the weapons; all else is what ships. Writes /out/film.mp4 and the stills
## /out/<weapon>_<walks|stands|strikes>.png. Through tools/offscreen/run.sh; user arguments are the
## weapons' looks, then
##   --body=<look>   what is worn (vest)
##   --near          the camera as close as the wheel brings it

const Driver := preload("res://explore/tests/driver.gd")
const Film := preload("res://explore/tests/film.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const WornOut := preload("res://explore/tests/worn_out.gd")
const FPS := 30
## As much as every weapon there is fells before it breaks: without that no game starts.
const LASTS := 60
const WEAK := 2

var drive: Driver
var view: Node3D
var fight: RealFight
var film := Film.new(FPS)
var _weapons: PackedStringArray = []
var _body := "vest"
var _filming := false
var _dir := DirAccess.create_temp("arms")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var given: Array = []
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--body="):
			_body = argument.get_slice("=", 1)
		elif not argument.begins_with("--"):
			_weapons.append(argument)
	for look: String in Array(_weapons) + [_body]:
		given.append({"gear": {"item": look, "material": "iron", "worn_points": 0, "labelled": true}})
	var failure := WornOut.put(_dir.get_current_dir(), given)
	if failure == "":
		var path := _dir.get_current_dir().path_join("content/enemies/enemies.json")
		var text := FileAccess.get_file_as_string(path)
		for number: Array in [["hp_points", LASTS], ["power_points", WEAK]]:
			text = RegEx.create_from_string('"%s": \\d+' % number[0]).sub(text, '"%s": %d' % number, true)
		FileAccess.open(path, FileAccess.WRITE).store_string(text)
		view = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		fight = RealFight.new(drive)
		fight.seconds = 1.0 / FPS
		fight.each = _shoot
		RenderingServer.render_loop_enabled = false
		failure = await _play()
		RenderingServer.render_loop_enabled = true
		await drive.dispose()
	failure = film.finish(failure)
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("arms film: %d frames" % film.frames)
	print("GOCCHA_ARMS_FILM_OK")
	quit()


func _play() -> String:
	var failure := fight.find()
	if failure == "":
		failure = drive.gather()
	var ids := {}
	for row: Dictionary in fight.port.objects.bag.items:
		ids[row.appearance] = row.observed_id
	for look: String in Array(_weapons) + [_body]:
		if failure == "" and not ids.has(look):
			failure = "no %s in the bag" % look
	if failure == "":
		failure = await fight.wear(ids[_body])
	if failure == "":
		failure = await fight.wear(ids[_weapons[0]])
	if failure == "":
		failure = await fight.approach(2.6)
	if failure != "":
		return failure
	view._pickup_feedback("")
	drive.face(fight.apart().normalized().orthogonal())
	if "--near" in OS.get_cmdline_user_args():
		view.camera.distance = view.camera.DISTANCE_RANGE.x
	RenderingServer.render_loop_enabled = true
	_filming = true
	for look in _weapons:
		if look != _weapons[0]:
			failure = await fight.wear(ids[look])
			await _wait(0.8)
			_still(look + "_stands")
		if failure == "":
			failure = await _strike(look)
		if failure != "":
			return "%s: %s" % [look, failure]
		await _wait(0.8)
	_filming = false
	return ""


## One blow, from walking up to the opponent to its landing.
func _strike(look: String) -> String:
	var walked := [0]
	var failure := await fight._walk_until(func() -> bool:
		if fight.me().phase == "idle" and fight.port.query_attack(fight.foe_id) == "":
			drive.tap(KEY_J)
			return true
		return false,
		func() -> Vector2:
			walked[0] += 1
			if walked[0] == 12:
				_still(look + "_walks")
			return -fight.apart().normalized() if fight.port.query_attack(fight.foe_id) == "out_of_reach" else Vector2.ZERO)
	if failure == "":
		failure = await fight._walk_until(func() -> bool: return fight.me().phase == "strike")
		_still(look + "_strikes")
	return failure


func _wait(seconds: float) -> void:
	for i in roundi(seconds * FPS):
		await fight.step()


func _still(title: String) -> void:
	if root.get_texture().get_image().save_png("/out/%s.png" % title) != OK:
		push_error("could not write " + title)


func _shoot() -> void:
	if not _filming:
		return
	await RenderingServer.frame_post_draw
	film.add(root.get_texture().get_image())
