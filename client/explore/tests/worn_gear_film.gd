extends SceneTree
## Offscreen film of the protagonist's gear in the game as a player starts it, at the camera's
## own distance and angle: wearing, swapping and taking off the departure's gear, walking in
## eight directions in each look, changing gear while paused, then the first opponent, with
## every frame around the blows. Bag commands and held moves go through the port, the attack
## and the pause through keys. Writes /out/film/*.jpg and /out/film/log.tsv, one line a frame
## with what the public rows and the figure say. Run through tools/offscreen/run.sh.

const Driver := preload("res://explore/tests/driver.gd")
const OUT := "/out/film"
const FIGHT_FRAMES := 900
## Metres between the bodies at which the blows are worth filming.
const CLOSE := 3.0
## Metres to keep while walking round the opponent to the side the camera sees the blows from.
const ROUND := 2.2

var drive: Driver
var view: Node3D
var port: RefCounted
var _log: FileAccess
var _shots := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	_log = FileAccess.open(OUT + "/log.tsv", FileAccess.WRITE)
	_log.store_line("shot\tlabel\ttick\tpaused\tphase\tclip\tat\thand\tbody\thp\tfoe_phase\tplayer_px")
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	port = view.port
	drive.frame()
	var failure := await _dress()
	if failure == "":
		failure = await _change_while_paused()
	if failure == "":
		failure = await _fight()
	if failure == "":
		failure = await _undress()
	await drive.dispose()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("gear film: %d frames" % _shots)
	print("GOCCHA_WORN_GEAR_FILM_OK")
	quit()


func _dress() -> String:
	await _film("bare", 1)
	await _walk("bare")
	for key: String in ["sword", "vest", "spear", "scale_armor", "sword"]:
		var failure := _bag(key, BagContract.EQUIP)
		if failure != "":
			return failure
		await _film("equip_" + key, 3)
		if key in ["vest", "scale_armor"]:
			await _walk("walk_" + key)
	return ""


func _change_while_paused() -> String:
	drive.tap(KEY_SPACE)
	await _film("paused", 1)
	for step: Array in [["scale_armor", BagContract.UNEQUIP], ["vest", BagContract.EQUIP], ["scale_armor", BagContract.EQUIP]]:
		var failure := _bag(step[0], step[1])
		if failure != "":
			return failure
		await _film("paused_%s_%s" % [step[1], step[0]], 1)
	drive.tap(KEY_SPACE)
	await _film("resumed", 3)
	return ""


## Walks round the opponent until the weapon arm is on the camera's side, takes one blow in
## scale armour, answers with the sword, changes to the spear and the vest, and finishes with
## the spear. The first swing of each weapon is paused halfway.
func _fight() -> String:
	var foe := 0
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0:
			foe = row.observed_id
	if foe == 0:
		return "no opponent in sight"
	var hurt := false
	var changed := false
	var paused := {}
	var was := "idle"
	var across: Vector3 = view.camera.global_basis.x
	var away: Vector3 = -view.camera.global_basis.z
	var side := Vector2(away.x, away.z).normalized() * 0.6 - Vector2(across.x, across.z).normalized() * 0.8
	var circling := true
	for i in FIGHT_FRAMES:
		var me := _row(0)
		var other := _row(foe)
		if other.is_empty():
			return "the opponent left sight"
		if me.phase == "fallen":
			return "the player fell"
		if other.phase == "fallen":
			await _film("fallen_foe", 12)
			return "" if hurt and paused.size() == 2 else "the fight missed a blow: hurt %s, swings %s" % [hurt, paused.keys()]
		var gap := Vector2(other.position - me.position)
		var reach: String = port.query_attack(foe)
		hurt = hurt or me.phase == "hurt"
		var turn := (-gap).angle_to(side)
		circling = circling and absf(turn) > 0.3
		if circling:
			var along := (-gap).normalized().rotated(signf(turn) * PI / 2.0)
			var metres := gap.length() / GocchaExplore.UNITS_PER_TILE
			port.set_move((along + gap.normalized() * clampf(metres - ROUND, -1.0, 1.0)).normalized())
		elif reach == "out_of_reach":
			port.set_move(gap.normalized())
		else:
			port.set_move(Vector2.ZERO)
			if hurt and me.phase == "idle":
				if was == "recover" and not changed:
					changed = true
					for key: String in ["spear", "vest"]:
						var failure := _bag(key, BagContract.EQUIP)
						if failure != "":
							return failure
					await _film("fight_swap", 2)
				drive.tap(KEY_J)
		was = me.phase
		if gap.length() / GocchaExplore.UNITS_PER_TILE > CLOSE:
			drive.frame()
			continue
		await _film("fight", 1)
		me = _row(0)
		if me.phase == "windup" and view.player.observe().phase > 0.2 and not paused.has(me.weapon):
			paused[me.weapon] = true
			drive.tap(KEY_SPACE)
			await _film("fight_paused", 3)
			drive.tap(KEY_SPACE)
			await _film("fight_resumed", 1)
	return "the fight did not end"


func _undress() -> String:
	for key: String in ["vest", "spear"]:
		var failure := _bag(key, BagContract.UNEQUIP)
		if failure != "":
			return failure
		await _film("unequip_" + key, 3)
	await _walk("bare_again")
	return ""


## A short walk in each of eight directions, three frames of each.
func _walk(label: String) -> void:
	for i in 8:
		port.set_move(Vector2.from_angle(i * PI / 4.0))
		for k in 8:
			drive.frame()
		await _film("%s_%d" % [label, i * 45], 3)
	port.set_move(Vector2.ZERO)
	for k in 10:
		drive.frame()


func _film(label: String, frames: int) -> void:
	for i in frames:
		drive.frame()
		await RenderingServer.frame_post_draw
		var shot := "%04d_%s" % [_shots, label]
		if root.get_texture().get_image().save_jpg("%s/%s.jpg" % [OUT, shot], 0.92) != OK:
			push_error("could not write " + shot)
		_shots += 1
		var me := _row(0)
		var foe_phase := ""
		for row: Dictionary in port.objects.combatants:
			if row.observed_id != 0:
				foe_phase = row.phase
		var shown: Dictionary = view.player.observe()
		var at: Vector2 = view.camera.unproject_position(view.player.position + Vector3.UP * 0.5)
		_log.store_line("\t".join([shot, label, str(port.snapshot.tick), str(port.paused), str(me.get("phase")),
			shown.clip, "%.3f" % shown.phase, view.player.worn().hand, view.player.worn().body,
			str(me.get("hp")), foe_phase, "%d,%d" % [at.x, at.y]]))


func _row(id: int) -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == id:
			return row
	return {}


## The carried piece that looks like `key`, picked up first if it still lies in reach.
func _bag(key: String, action: String) -> String:
	for again in 2:
		for row: Dictionary in port.objects.bag.items:
			if row.appearance == key and row.equipped == (action == BagContract.UNEQUIP):
				var result: String = port.bag_action(row.observed_id, action)
				return "" if result == BagContract.ACCEPTED else "%s %s: %s" % [action, key, result]
		for row: Dictionary in port.objects.items:
			if row.appearance == key and port.query_pick_up(row.observed_id) == "":
				port.pick_up(row.observed_id)
				drive.frame()
				break
	return "no %s to %s" % [key, action]
