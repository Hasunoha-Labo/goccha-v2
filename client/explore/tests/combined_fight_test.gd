extends SceneTree
## The whole fight in the game a player starts: the real rules, the v1 creature body and the
## gear worn on the hero, each read off what is drawn. The horn meets a hero the rules say it
## hit head-on and keeps clear of one they say it missed, gone out of reach or only aside; the
## creature never turns to make up for either. Nothing comes off it as it falls: what it leaves
## is in its body.
## Frames run at the game's own 60 a second, so the hero is drawn behind the world as in play.

const Driver := preload("res://explore/tests/driver.gd")
const CaseRunner := preload("res://explore/tests/case_runner.gd")
const RealFight := preload("res://explore/tests/real_fight.gd")
const RenderChecks := preload("res://explore/tests/render_checks.gd")
const DrawnCombatants := preload("res://explore/tests/drawn_combatants.gd")
const DrawnObjects := preload("res://explore/tests/drawn_objects.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
## The same touch as creature_figure_test.gd, which set it before the body could lunge [m].
const TOUCH := 0.1
const BLOW_ABOVE := 0.2
## A hero who stands still is dead ahead of the aim taken at them, but for the grid's rounding.
const HEAD_ON := deg_to_rad(2.0)
## A hero who steps aside and back stands within a tick's walk of the aim, and this far round.
const NEARLY_ON := deg_to_rad(4.0)
const SIDE_ON := deg_to_rad(80.0)
const CAPE := ["cape_0", "cape_1"]
## Surfaces are compared at points this close together, and no further apart than this [m].
const GRAIN := 0.025
const FAR := 0.5

var drive: Driver
var view: Node3D
var fight: RealFight
var bare: Mesh
## Where the hero stood as each windup began, how far off that the creature still was when last
## seen, by the rules and as drawn, the heading its strike has, and the first frame to go wrong.
var _aim := NAN
var _off := Vector2.INF
var _struck := {}
var _turned := ""
## Health the hero has lost so far. It also heals as it goes, so no two totals tell a blow.
var _lost := 0
var _hp := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	view = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	drive = Driver.new(self, null, null, view)
	drive.frame(0.0)
	fight = RealFight.new(drive)
	fight.each = _watch
	await CaseRunner.run(self, [_dresses, _charge_lands, _standing_hit_lands, _side_on_hit_lands, _stepping_out_is_missed,
			_sidestep_is_missed, _walking_round_is_missed, _turns_to_strike, _falls_whole, _holds_its_shell],
			drive.dispose, func(ran: int) -> String: return "combined fight: %d cases" % ran)


## Every frame: what the hero lost since the last is counted, and an opponent comes round to where
## the hero stood as its windup began, never after the hero, and keeps that heading in its strike.
func _watch() -> void:
	var hp: int = fight.me().hp
	_lost += maxi(_hp - hp, 0)
	_hp = hp
	var shown: float = view.player.observe().heading
	if _turned == "" and absf(angle_difference(shown, view.motion.heading())) > 0.001:
		_turned = "the hero is shown at %.3f, the display clock has them at %.3f" % [shown, view.motion.heading()]
	var foe := fight.foe()
	if foe.is_empty() or not foe.phase in ["windup", "strike"]:
		_aim = NAN
		_off = Vector2.INF
		_struck = {}
		return
	var body: Node3D = view.combat.creatures[fight.foe_id]
	var ways := {"row": foe.heading, "drawn": body.rotation.y}
	if is_nan(_aim):
		_aim = atan2(fight.apart().x, fight.apart().y)
	var off := Vector2(absf(angle_difference(_aim, ways.row)), absf(angle_difference(_aim, ways.drawn)))
	if _turned == "" and (off.x > maxf(_off.x, NEARLY_ON) or off.y > maxf(_off.y, NEARLY_ON)):
		_turned = "turned away from where it aimed, %.4f, to %s, in its %s" % [_aim, ways, foe.phase]
	_off = off
	if foe.phase != "strike":
		return
	if _struck.is_empty():
		_struck = ways
	if _turned == "" and (off.x > NEARLY_ON or ways.row != _struck.row or not is_equal_approx(ways.drawn, _struck.drawn)):
		_turned = "struck along %s, now %s, aimed at %.4f" % [_struck, ways, _aim]


func _dresses() -> String:
	bare = view.player.body_mesh().mesh
	var failure := fight.find()
	for key: String in ["sword", "scale_armor"]:
		if failure == "":
			var id: int = await fight.carried(key)
			failure = await fight.wear(id) if id != 0 else "no %s at the start" % key
	if failure != "":
		return failure
	return _sound({"hand": "sword", "body": "scale_armor"})


## The figure wears `gear` and everything drawn is accounted for.
func _sound(gear: Dictionary) -> String:
	if view.player.worn() != gear:
		return "the hero wears %s, not %s" % [view.player.worn(), gear]
	if (view.player.body_mesh().mesh == bare) != (gear.body == ""):
		return "the body drawn does not fit %s" % gear
	if (view.player.weapon() == null) != (gear.hand == ""):
		return "the weapon drawn does not fit %s" % gear
	var failure := RenderChecks.body(view)
	return failure if failure != "" else DrawnCombatants.check(view, {})


## The blow just struck, as drawn: the room left along the heading to the hero's body (`gap`)
## and to the cape behind it, the least distance from the horn and head to the body whichever
## way it lies (`near`), the lunge, and how much of the creature the hero hides.
func _blow() -> Dictionary:
	var creature: Node3D = view.combat.creatures[fight.foe_id]
	var hero: Skeleton3D = view.player.skeleton()
	var body := Probe.spread(Probe.triangles(hero, func(bone: String) -> bool: return bone not in CAPE), GRAIN)
	var cape := Probe.spread(Probe.triangles(hero, func(bone: String) -> bool: return bone in CAPE), GRAIN)
	var head := Probe.spread(Probe.triangles(creature.skeleton, func(bone: String) -> bool: return bone == "head"), GRAIN)
	var points := Probe.points(creature.skeleton)
	var along: Vector3 = creature.global_basis.z
	var above: float = creature.global_position.y + BLOW_ABOVE
	var drawn := Vector3(view.player.position - creature.position)
	var blow := {
		"range": fight.apart().length(),
		"bearing": fight.bearing(),
		"gap": Probe.gap(points, body, along, above),
		"cape": Probe.gap(points, cape, along, above),
		"near": Probe.nearest(head, body, FAR),
		"lunge": creature.observe().lunge,
		"hidden": _hidden(creature),
	}
	print("%s: %.3f m apart by the rules, %.3f m as drawn, %.1f deg off the heading; gap %.3f m, cape %.3f m, horn and head %.3f m off, lunge %.3f m; hero hides %.2f of it; cues %s / %s" % [
		fight.beat, blow.range, Vector2(drawn.x, drawn.z).length(), rad_to_deg(blow.bearing), blow.gap, blow.cape,
		blow.near, blow.lunge, blow.hidden, fight.cues(fight.foe_id), fight.cues(0)])
	return blow


## The share of the creature's outline the hero, its gear included, hides from the camera.
func _hidden(creature: Node3D) -> float:
	return Cover.hidden(Cover.drawn(creature, Probe.triangles(creature.skeleton)),
			Cover.drawn(view.player, Probe.triangles(view.player.skeleton())), view.camera).share


## A blow the rules land on a hero standing in front of it.
func _lands_head_on(lost: int) -> String:
	var blow := _blow()
	if not "hit" in fight.cues(fight.foe_id) or _lost == lost:
		return "the rules did not land it: %s, %d lost" % [fight.cues(fight.foe_id), _lost - lost]
	if blow.bearing > HEAD_ON:
		return "%.1f deg off is no head-on blow" % rad_to_deg(blow.bearing)
	if absf(blow.gap) > TOUCH or blow.near > TOUCH:
		return "the horn ends %.3f m ahead and %.3f m away from the hero it hit" % [blow.gap, blow.near]
	# The same blow from a body that cannot lunge must fail the same measure.
	if blow.gap + blow.lunge <= TOUCH:
		return "struck too near to tell a lunge from none: gap %.3f m, lunge %.3f m" % [blow.gap, blow.lunge]
	return _turned if _turned != "" else _sound({"hand": "sword", "body": "scale_armor"})


func _charge_lands() -> String:
	var lost := _lost
	var failure := await fight.charge()
	return failure if failure != "" else _lands_head_on(lost)


func _standing_hit_lands() -> String:
	var lost := _lost
	var failure := await fight.stand()
	return failure if failure != "" else _lands_head_on(lost)


## The same hit on a hero who stands side-on, an arm held out toward the horn: the lunge must
## have been told which way the hero faces, or it would carry the horn through them.
func _side_on_hit_lands() -> String:
	var lost := _lost
	var failure := await fight.stand_side_on()
	if failure != "":
		return failure
	var blow := _blow()
	var creature: Node3D = view.combat.creatures[fight.foe_id]
	var round_by := absf(angle_difference(creature.rotation.y + PI, view.player.body().global_rotation.y))
	if not "hit" in fight.cues(fight.foe_id) or _lost == lost:
		return "the rules did not land it: %s, %d lost" % [fight.cues(fight.foe_id), _lost - lost]
	if blow.bearing > NEARLY_ON or round_by < SIDE_ON:
		return "%.1f deg off and turned %.0f deg is no side-on hit" % [rad_to_deg(blow.bearing), rad_to_deg(round_by)]
	if absf(blow.gap) > TOUCH or blow.near > TOUCH:
		return "the horn ends %.3f m ahead and %.3f m away from the side-on hero it hit" % [blow.gap, blow.near]
	return _turned if _turned != "" else _sound({"hand": "sword", "body": "scale_armor"})


## A blow the rules miss, with the horn and head clear of the hero's body by more than a touch.
func _misses(blow: Dictionary, lost: int) -> String:
	if not "miss" in fight.cues(fight.foe_id) or "hurt" in fight.cues(0) or _lost != lost:
		return "the rules did not miss: %s / %s, %d lost" % [fight.cues(fight.foe_id), fight.cues(0), _lost - lost]
	if blow.near <= TOUCH:
		return "the horn ends %.3f m from the hero it missed" % blow.near
	return _turned if _turned != "" else _sound({"hand": "sword", "body": "scale_armor"})


## The hero turns and runs, so the cape streams back toward the horn. Reach, horn and cape
## leave no room for it even without a lunge; its overlap is printed, not passed as clear.
func _stepping_out_is_missed() -> String:
	var lost := _lost
	var failure := await fight.step_out()
	if failure != "":
		return failure
	var blow := _blow()
	if blow.range <= fight.reach() or blow.range > fight.reach() + 0.2 or not is_finite(blow.gap):
		return "%.3f m away is no near miss out of reach" % blow.range
	if blow.cape <= TOUCH:
		print("OPEN: a missed horn is %.3f m from the cape of a hero running off, lunge %.3f m" % [blow.cape, blow.lunge])
	if blow.gap <= TOUCH:
		return "the horn ends %.3f m short of the hero it missed" % blow.gap
	return _misses(blow, lost)


## In reach but off the horn's line (#120): missed by the rules, and seen to be.
func _sidestep_is_missed() -> String:
	var lost := _lost
	var failure := await fight.sidestep()
	if failure != "":
		return failure
	var blow := _blow()
	if blow.range > fight.reach() or rad_to_deg(blow.bearing) < 15.0:
		return "%.3f m away at %.1f deg is no sidestep within reach" % [blow.range, rad_to_deg(blow.bearing)]
	return _misses(blow, lost)


## Beside the creature by the time it strikes. The picture must not turn it after the hero.
func _walking_round_is_missed() -> String:
	var lost := _lost
	var failure := await fight.walk_round()
	if failure != "":
		return failure
	var blow := _blow()
	if blow.range > fight.reach() or rad_to_deg(blow.bearing) < 60.0:
		return "the hero did not get round it: %.0f deg, %.3f m" % [rad_to_deg(blow.bearing), blow.range]
	return _misses(blow, lost)


## With their back to it the hero comes round to it before the blow lands, as _watch() sees it drawn.
func _turns_to_strike() -> String:
	var port: RefCounted = view.port
	var failure := await fight.approach(fight.reach() - 0.35)
	if failure != "":
		return failure
	var away := fight.apart().normalized()
	for i in 60:
		if cos(fight.me().heading - atan2(away.x, away.y)) > 0.95:
			break
		port.set_move(away)
		await fight.step()
	port.set_move(Vector2.ZERO)
	for i in 120:
		if port.query_attack(fight.foe_id) == "":
			break
		await fight.step()
	var from: float = fight.me().heading
	drive.tap(KEY_J)
	for i in 60:
		await fight.step()
		if fight.me().phase == "strike":
			var turned := absf(angle_difference(from, fight.me().heading))
			return _turned if turned > 1.5 else "the hero only turned %.2f to strike" % turned
	return "the hero never struck: %s" % port.query_attack(fight.foe_id)


## Nothing comes off the body as it falls, neither from its picture nor as a thing on the ground.
func _falls_whole() -> String:
	var lying: Array = view.port.objects.items.map(func(item: Dictionary) -> int: return item.observed_id)
	var failure := await fight.kill()
	if failure != "":
		return failure
	var port: RefCounted = view.port
	for i in 120:
		var fallen_off: Array = port.objects.items.filter(func(item: Dictionary) -> bool: return item.observed_id not in lying)
		if not fallen_off.is_empty() or port.events.any(func(event: Dictionary) -> bool: return event.kind == "loot_dropped"):
			return "%d frames into the fall it left %s" % [i, fallen_off]
		failure = DrawnCombatants.check(view, {})
		if failure == "":
			failure = DrawnObjects.check(view)
		if failure != "":
			return "%d frames into the fall: %s" % [i, failure]
		await fight.step()
	return ""


## One or two scraps of its shell, taken from the body once.
func _holds_its_shell() -> String:
	var port: RefCounted = view.port
	var failure := await fight.approach(fight.reach() - 0.05)
	if failure != "":
		return failure
	var offer: Dictionary = port.query_loot(fight.foe_id)
	if offer.reason != "" or offer.items.size() != 1 or offer.items[0].appearance != "chitin_scrap" \
			or offer.items[0].count not in [1, 2]:
		return "the body holds %s" % [offer]
	if port.loot_action(fight.foe_id, 0, "take_all") != "" or not port.query_loot(fight.foe_id).items.is_empty():
		return "the scraps were not taken: %s" % [port.issued.back()]
	await fight.step()
	return _sound({"hand": "sword", "body": "scale_armor"})
