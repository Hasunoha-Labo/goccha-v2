extends SceneTree
## Offscreen film of gear that wears down, breaks and is mended, in the game a player starts: the
## first opponent, a sword and a vest that are nearly worn out, the marks and the lines on the
## screen, the body in what broke, then a repair kit from the bag's own menu.
## worn_out.gd says what is set for it.
## Writes /out/frames/frame_*.png for tools/offscreen/frames_to_video.sh, stills /out/*.png, and
## /out/sounds.tsv: every sound of a fight or a hand that starts, for a sound track made after.
## Through tools/offscreen/run.sh; with "-- stills" it keeps the stills of the bag and the body and
## no film, so that each of the two runs ends within a capture's time.

const Driver := preload("res://explore/tests/driver.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const WornOut := preload("res://explore/tests/worn_out.gd")
const OUT := "/out/frames"
const FPS := 30

var drive: Driver
var view: Node3D
var fight: RealFight
var _shots := 0
var _filming := false
var _stills := "stills" in OS.get_cmdline_user_args()
var _sounds: FileAccess
var _heard := {}
var _dir := DirAccess.create_temp("wear")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	_sounds = FileAccess.open("/out/sounds.tsv", FileAccess.WRITE)
	_sounds.store_line("frame\tcue\tstream\tvolume_db\tpitch")
	var failure := WornOut.put(_dir.get_current_dir())
	if failure == "":
		view = load(Driver.SCENE).instantiate()
		root.add_child(view)
		view.set_process(false)
		drive = Driver.new(self, null, null, view)
		drive.frame(0.0)
		fight = RealFight.new(drive)
		fight.seconds = 1.0 / FPS
		fight.each = _film
		failure = await _play()
		await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("gear wear film: %d frames" % _shots)
	print("GOCCHA_GEAR_WEAR_FILM_OK")
	quit()


func _play() -> String:
	var failure := fight.find()
	if failure == "":
		failure = drive.gather()
	if failure != "":
		return failure
	var ids := {}
	for row: Dictionary in fight.port.objects.bag.items:
		if row.identified and row.has("durability"):
			ids["%s_%d" % [row.appearance, row.durability.points]] = row.observed_id
	for key: String in ["sword_14", "vest_7"]:
		failure = await fight.wear(ids[key])
		if failure != "":
			return failure
	if _stills:
		# The bag before the fight: a whole spear, and what the two in use have left.
		drive.tap(KEY_TAB)
		await _wait(0.3)
		_open_gear()
		await _wait(0.6)
		await _point("Item%d" % ids["spear_45"], "card_whole")
		await _point("Socket_hand", "card_used")
		await _point("Socket_body", "card_low")
		_open_gear()
		drive.tap(KEY_TAB)
		await _wait(0.2)
		await _body("body_whole")
	failure = await fight.approach(2.0)
	if failure != "":
		return failure
	view._pickup_feedback("")
	_filming = not _stills
	await _wait(0.4)
	# The sword is nearly worn out by the first blow and breaks at the second, the vest between.
	for step: String in ["give", "take", "give"]:
		var was := _left("hand" if step == "give" else "body")
		failure = await fight.stand() if step == "take" else await _strike()
		for i in FPS:
			if failure != "" or _left("hand" if step == "give" else "body") != was:
				break
			await fight.step()
		if failure != "":
			return failure
		if _stills and step == "give" and _left("hand") == 0:
			break  # Before the next bite, whose white flash would hide the body.
		await _wait(0.5)
		_still("screen_%s_%d" % [step, _left("hand" if step == "give" else "body")])
		await _wait(0.2)
	# The bag stops nothing, so the pause comes first.
	drive.tap(KEY_SPACE)
	await _wait(0.2 if _stills else 0.6)
	await _body("body_broken")
	if _stills:
		for slot: String in ["hand", "body"]:
			await _rest(view.status_panel.gear_marks[slot][0].get_global_rect().get_center(), "mark_" + slot)
	drive.tap(KEY_TAB)
	await _wait(0.3)
	_open_gear()
	await _wait(0.6)
	if _stills:
		await _point("Item%d" % ids["spear_45"], "card_beside_broken")
	for part: String in ["hand", "body"]:
		await _point("Socket_" + part, "card_broken_" + part)
		await _wait(0.8)
		drive.click(MOUSE_BUTTON_RIGHT, _center("Socket_" + part))
		await _wait(0.6)
		_still("menu_" + part)
		if not _press("修理キットで直す"):
			return "the menu offers no kit"
		await _wait(0.4)
		await _point("Socket_" + part, "card_mended_" + part)
		await _wait(0.7)
	drive.tap(KEY_TAB)
	await _wait(0.5)
	await _body("body_mended")
	return ""


func _left(slot: String) -> int:
	for row: Dictionary in fight.port.objects.bag.items:
		if row.equipped and row.slot == slot:
			return row.durability.points
	return -1


## Swings once, when it is in reach and the arm is free.
func _strike() -> String:
	return await fight._walk_until(func() -> bool:
		if fight.me().phase == "idle" and fight.port.query_attack(fight.foe_id) == "":
			drive.tap(KEY_J)
			return true
		return false,
		func() -> Vector2:
			return -fight.apart().normalized() if fight.port.query_attack(fight.foe_id) == "out_of_reach" else Vector2.ZERO)


func _wait(seconds: float) -> void:
	for i in roundi(seconds * FPS):
		await fight.step()


func _center(title: String) -> Vector2:
	var node: Control = view.find_child(title, true, false)
	return node.get_global_rect().get_center()


## The tag at the edge of the bag shows or hides what is worn.
func _open_gear() -> void:
	drive.click(MOUSE_BUTTON_LEFT, view.inventory._tag.get_global_rect().get_center())


## A still of the traveller from the front and near, which the film leaves out.
func _body(title: String) -> void:
	if not _stills:
		return
	var way: float = fight.me().heading
	drive.face(-Vector2(sin(way + 0.5), cos(way + 0.5)))
	for i in 12:
		drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	await _wait(0.8)
	_still(title)
	for i in 12:
		drive.wheel(MOUSE_BUTTON_WHEEL_DOWN)
	drive.tap(KEY_C)
	await _wait(0.8)


## Rests the pointer there until the card stands, and keeps a still of it.
func _point(title: String, still: String) -> void:
	await _rest(_center(title), still)


func _rest(at: Vector2, still: String) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	root.push_input(event, true)
	root.warp_mouse(at)  # A card on the screen stands where the pointer really is.
	OS.delay_msec(150)
	await _wait(0.2)
	_still(still)


func _press(text: String) -> bool:
	for node: Node in view.find_children("*", "Button", true, false):
		if node.is_visible_in_tree() and (node.text == text or node.find_children("*", "Label", true, false).any(
				func(label: Label) -> bool: return label.text == text)):
			drive.click(MOUSE_BUTTON_LEFT, (node as Button).get_global_rect().get_center())
			return true
	return false


func _still(title: String) -> void:
	root.get_texture().get_image().save_png("/out/%s.png" % title)


func _film() -> void:
	await RenderingServer.frame_post_draw
	if _stills:
		return
	for voice: AudioStreamPlayer in view.sounds._combat_voices + [view.sounds._world_voice]:
		# A frame takes longer to draw than a short sound to play, so what tells a start is the
		# pitch, which every start draws anew.
		var now := [voice.stream, voice.pitch_scale]
		var started: bool = voice.stream != null and _heard.get(voice) != now
		_heard[voice] = now
		if _filming and started:
			_sounds.store_line("\t".join([str(_shots), str(voice.get_meta("cue")), voice.stream.resource_path,
					"%.2f" % voice.volume_db, "%.4f" % voice.pitch_scale]))
	if _filming:
		root.get_texture().get_image().save_png("%s/frame_%04d.png" % [OUT, _shots + 1])
		_shots += 1
