extends "res://explore/tests/combined_fight_test.gd"
## Measures, without judging how it looks, what the combined fight does not gate: a hero struck
## from behind as it recoils, a blow that lands beside the aim, the same blow at a quarter of the
## speed, and a blow paused halfway. Fails only when the fight does not come to what it measures
## or a pause moves a body. With --capture it writes pictures to /out. Not a smoke test:
## tools/offscreen/run.sh <out> res://explore/tests/fight_measures.gd

var _shots := 0


func _run() -> void:
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	await CaseRunner.run(self, [_dresses, _struck_from_behind, _struck_beside_the_aim, _struck_in_slow_time],
			drive.dispose, func(ran: int) -> String: return "GOCCHA_FIGHT_MEASURES_OK\nfight measures: %d cases" % ran)


func _shot(label: String) -> void:
	if OS.get_cmdline_user_args().has("--capture"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/out/%02d_%s.png" % [_shots, label])
		_shots += 1


## Waits for the warning, then walks `way` (from the bearing to the hero) for `ticks`, and stands.
func _move_then_stand(from: float, way: Callable, ticks: int) -> String:
	var since: int = view.port.snapshot.tick
	var failure := await fight.approach(from)
	if failure == "":
		failure = await fight._walk_until(fight._in_windup(since))
	if failure != "":
		return failure
	var until: int = view.port.snapshot.tick + ticks
	var along: Vector2 = way.call(fight.apart().normalized())
	failure = await fight._walk_until(func() -> bool: return view.port.snapshot.tick >= until, func() -> Vector2: return along)
	if failure != "":
		return failure
	return await fight._walk_until(fight._struck(since))


## The recoil follows the hero's own facing, so one struck from behind leans back at the horn.
func _struck_from_behind() -> String:
	fight.beat = "from behind"
	var hp: int = fight.me().hp
	var failure := await _move_then_stand(0.72, func(out: Vector2) -> Vector2: return out, 4)
	if failure != "":
		return failure
	if fight.me().hp >= hp:
		return "the blow from behind did not land at %.3f m" % fight.apart().length()
	var facing: Vector3 = view.player.global_basis.z
	var along: Vector3 = view.combat.creatures[fight.foe_id].global_basis.z
	print("struck from behind: the hero faces %.0f deg off the way the blow goes" % rad_to_deg(facing.angle_to(along)))
	for i in 12:
		var blow := _blow()
		print("  frame %d, hero %s: deepest along the blow %.3f m, nearest %.3f m" % [i, fight.me().phase, blow.gap, blow.near])
		await _shot("behind")
		await fight.step()
	return ""


func _struck_beside_the_aim() -> String:
	fight.beat = "beside the aim"
	var hp: int = fight.me().hp
	var failure := await _move_then_stand(0.85, func(out: Vector2) -> Vector2: return out.orthogonal(), 5)
	if failure != "":
		return failure
	var blow := _blow()
	await _shot("beside")
	print("beside the aim: hit %s, horn and head %.3f m from the hero" % [fight.me().hp < hp, blow.near])
	return "" if fight.me().hp < hp else "a short sway was not struck"


func _struck_in_slow_time() -> String:
	fight.beat = "slow"
	var refused: String = view.port._world.set_time_scale(1, 4)
	var failure := await fight.stand()
	if refused != "" or failure != "":
		return refused + failure
	_blow()
	await _shot("slow")
	var creature: Node3D = view.combat.creatures[fight.foe_id]
	drive.tap(KEY_SPACE)
	await fight.step()
	var foe := Probe.bones(creature.skeleton)
	var hero := Probe.bones(view.player.skeleton())
	var places := [creature.global_transform, creature._model.position, view.player.global_transform]
	for i in 30:
		await fight.step()
	await _shot("paused")
	var held: bool = places == [creature.global_transform, creature._model.position, view.player.global_transform]
	for pair: Array in [[foe, Probe.bones(creature.skeleton)], [hero, Probe.bones(view.player.skeleton())]]:
		for i in pair[0].size():
			held = held and pair[0][i].is_equal_approx(pair[1][i])
	drive.tap(KEY_SPACE)
	await fight.step()
	await fight.step()
	print("paused 30 frames in the blow: bodies held %s" % held)
	return "" if held else "a body moved while paused"
