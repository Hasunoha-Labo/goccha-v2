extends "bat_fight_film.gd"
## Offscreen film of how a blow fells what it meets (#136), in the game's own region and at its own
## speed. Nothing here places a body or decides a blow. One scene a run, named after `--`:
##   hero-front, hero-back, hero-left, hero-right: the beetle fells the hero from that side of them
##   hero-bats: the cave bats fell the hero
##   bats-sword, bats-spear: the hero fells the bats
##   pause: as bats-sword, with the world paused while the last one falls
##   reload: as bats-sword, saved while the last one falls, then loaded
## and any of these after it: `near`, as close as the player may bring the camera;
## `ring`, how far a body may go from where it stood, round each fallen body, and a dot over its
## middle; `from=N`, no picture before the Nth: the film begins with it, and log.tsv calls it N.
## `spear`, that in the hand of the hero the beetle fells instead of the sword; `last`, no picture
## before the warning of the blow that fells the hero: the film begins with it.
## Through tools/offscreen/run.sh, as bat_fight_film.gd, with --fixed-fps 30 for the result to come
## up as fast as it does in play.

const Fall := preload("res://actor/fall_body.gd")
const FallRun := preload("res://actor/fall_run.gd")
const FallShape := preload("res://actor/fall_shape.gd")
const SIDES := {"hero-front": 0.0, "hero-right": PI / 2.0, "hero-back": PI, "hero-left": -PI / 2.0}
const LAST_SECONDS := 3.0
## What one blow of the beetle takes at most.
const BLOW := 11
const MID_FALL := 0.3
const STILL_SECONDS := 1.5

## Without what run.sh adds.
var _asked: Array = Array(OS.get_cmdline_user_args()).filter(func(arg: String) -> bool: return not arg.begins_with("--"))
var _rings := {}
## Goes with its folder when let go.
var _dir := DirAccess.create_temp("fall_film")


func _play() -> String:
	var scene: String = _asked[0] if not _asked.is_empty() else ""
	current_scene = view
	view.get_node("JourneySave").path = _dir.get_current_dir().path_join("slot")
	if "near" in _asked:
		for i in 12:
			drive.wheel(MOUSE_BUTTON_WHEEL_UP)
	var failure := ""
	if SIDES.has(scene):
		failure = await _fall_to_the_beetle(SIDES[scene])
	elif scene in ["hero-bats", "bats-sword", "bats-spear", "pause", "reload"]:
		failure = await _meet_the_bats("spear" if scene == "bats-spear" else "sword", scene)
	else:
		failure = "no scene called '%s'" % scene
	print("frames that waited for a fall: %d of %d" % [FallRun.waited, FallRun.asked])
	return failure


## With a sword in hand and no armor, takes every blow of the beetle with it `side` of the way the
## hero faces, until one fells.
func _fall_to_the_beetle(side: float) -> String:
	var failure := fight.find()
	if failure == "":
		var held := "spear" if "spear" in _asked else "sword"
		var weapon: int = await fight.carried(held)
		failure = await fight.wear(weapon) if weapon != 0 else "no %s at the start" % held
	fight.beat = "beetle"
	if failure == "":
		failure = await fight.approach(RealFight.BAIT)
	fight.each = _shoot
	var turned := -1
	for i in RealFight.FRAMES:
		if fight.me().phase == "fallen":
			await _watch(LAST_SECONDS)
			return failure
		var foe := fight.foe()
		var move := Vector2.ZERO
		if foe.phase == "windup" and foe.phase_start_tick != turned:
			turned = foe.phase_start_tick
			move = (-fight.apart()).normalized().rotated(side)
		elif foe.phase != "windup" and fight.apart().length() > RealFight.ROUND:
			move = -fight.apart().normalized()
		fight.port.set_move(move)
		await fight.step()
	return "the beetle did not fell the hero"


func _meet_the_bats(weapon: String, scene: String) -> String:
	var failure := fight.find()
	var armor := 0
	for key: String in [weapon, "scale_armor"]:
		if failure == "":
			armor = await fight.carried(key)
			failure = await fight.wear(armor) if armor != 0 else "no %s at the start" % key
	# It stands in the way to the stairs.
	if failure == "":
		failure = await fight.approach(RealFight.BAIT)
	if failure == "":
		failure = await _strike_every_windup()
	if failure == "" and scene == "hero-bats":
		failure = await fight.wear(armor, BagContract.UNEQUIP)
	if failure == "":
		failure = await fight.descend()
	fight.foe_id = 0
	for corner in WAY:
		if failure == "" and not _bat_stirs():
			failure = await _walk_to(corner + Vector2(0.5, 0.5))
	if failure != "" or not _bat_stirs():
		return failure if failure != "" else "no bat came"
	fight.each = _shoot
	if scene == "hero-bats":
		fight.beat = "stand"
		for i in RealFight.FRAMES:
			if fight.me().phase == "fallen":
				await _watch(LAST_SECONDS)
				return ""
			fight.port.set_move(Vector2.ZERO)
			await fight.step()
		return "the bats did not fell the hero"
	failure = await _fight_the_bats()
	if failure != "":
		return failure
	if scene == "pause":
		await _watch(MID_FALL)
		fight.port.set_paused(true)
		await _watch(STILL_SECONDS)
		fight.port.set_paused(false)
	elif scene == "reload":
		await _watch(MID_FALL)
		failure = await _load_what_is_saved()
	await _watch(LAST_SECONDS)
	return failure


func _load_what_is_saved() -> String:
	drive.tap(KEY_F5)
	var told: String = view.get_node("JourneySave").notice.text
	if not told.contains("保存しました"):
		return "not saved: " + told
	drive.tap(KEY_F9)
	drive.tap(KEY_F9)
	await scene_changed
	if current_scene == view:
		return "nothing was loaded"
	view = current_scene
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	_rings.clear()
	var old := fight
	fight = RealFight.new(drive)
	fight.seconds = old.seconds
	fight.each = old.each
	fight.foe_id = old.foe_id
	fight.beat = "loaded"
	return ""


func _watch(seconds: float) -> void:
	for i in roundi(seconds * FPS):
		await fight.step()


func _shoot() -> void:
	for arg: String in _asked:
		if arg.begins_with("from=") and _shots + 1 < arg.trim_prefix("from=").to_int():
			_shots += 1
			return
	if "last" in _asked and _shots == 0:
		var warned: bool = fight.me().hp <= BLOW and fight.foe().phase == "windup"
		RenderingServer.render_loop_enabled = warned
		if not warned:
			await process_frame
			return
	if "ring" in _asked:
		_draw_limits()
	await super()


func _draw_limits() -> void:
	for id: int in view.combat._falls:
		if id != 0 and not view.combat.creatures.has(id):
			continue
		if not _rings.has(id):
			var ring := MeshInstance3D.new()
			ring.mesh = TorusMesh.new()
			ring.mesh.inner_radius = Fall.ROOM - 0.008
			ring.mesh.outer_radius = Fall.ROOM + 0.008
			var dot := MeshInstance3D.new()
			dot.mesh = SphereMesh.new()
			dot.mesh.radius = 0.025
			dot.mesh.height = 0.05
			for mark: MeshInstance3D in [ring, dot]:
				mark.material_override = StandardMaterial3D.new()
				mark.material_override.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				mark.material_override.albedo_color = Color.ORANGE_RED if mark == dot else Color.WHITE
				mark.material_override.no_depth_test = true
				view.add_child(mark)
			ring.position = view.combat._points[id] + Vector3.UP * 0.02
			_rings[id] = dot
		_rings[id].global_position = _middle(view.player._rig.skeleton if id == 0 else view.combat.creatures[id].skeleton)


## Where the drawn body has its weight.
func _middle(skeleton: Skeleton3D) -> Vector3:
	var sum := Vector3.ZERO
	var mass := 0.0
	for part: FallShape.Part in FallShape.measure(skeleton).parts:
		sum += skeleton.global_transform * (skeleton.get_bone_global_pose(part.bone) * (part.tip * 0.5)) * part.mass
		mass += part.mass
	return sum / mass
