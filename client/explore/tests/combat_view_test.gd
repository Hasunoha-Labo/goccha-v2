extends SceneTree
## Real exploration scene and WorldPort, scripted public observations. No combat rules.
## The outcome of every exchange must read from bodies, effects and sound, never words.
const Driver := preload("res://explore/tests/driver.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const RecoilTrack := preload("res://actor/tests/recoil_track.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const START := Vector2(8.5, 8.5)
const DT := GocchaExplore.TICK_USEC / 1000000.0
const FRAME := 1.0 / 30.0
## Words the old caption overlay drew; none may appear anywhere on screen.
const CAPTIONS: Array[String] = ["命中", "空振り", "防御", "被弾", "倒れた", "！"]
const BEETLE_HEADING := -3 * PI / 4
## Ground beside the fallen beetle of _reset_rows().
const BESIDE := START + Vector2(1.6, 0.4)
## A sole within this height of the ground stands on it [m].
const CONTACT := 0.012
## #120 enemies.json: the farthest the beetle's blow lands [m], and its windup in ticks.
const REACH := 980.0 / 1024.0
const WINDUP := 48
## A horn this far short of the hero still reads as a touch [m].
const TOUCH := 0.1
## What the scripted bodies are of on the outside, if not of flesh.
const OUTSIDES := {"iron_beetle": "chitin"}

class Encounter extends World:
	var rows := {}
	var cues: Array[Dictionary] = []
	var observer := 1
	var floor_id := 1
	var legacy := false
	var items: Array[Dictionary] = []
	## How much of a blow comes through what takes only part of it, in hundredths.
	var through := 70
	## Whom the player's blows went to.
	var struck: Array[int] = []

	func query_attack(_id: Variant) -> String:
		return ""

	func attack(id: Variant) -> String:
		struck.append(id)
		return ""

	func snapshot() -> Dictionary:
		# The figure faces where the fighter does, as in the rules.
		if rows.has(0):
			_facing = rows[0].heading
		var state := super.snapshot()
		state.observer_id = observer
		state.floor = floor_id
		return state

	func object_snapshot() -> Dictionary:
		var objects := super.object_snapshot()
		objects.items = items.duplicate(true)
		if not legacy:
			objects.combatants = rows.values().duplicate(true)
		return objects

	func advance(usec: int) -> Array[Dictionary]:
		super.advance(usec)
		var batch := cues
		cues = []
		return batch

	func query_pick_up(_id: int) -> String:
		return ""

	## Leaves an item of the body `source` on the ground and reports it.
	func drop(id: int, at: Vector2, source: int) -> void:
		items.append({"observed_id": id, "name": "品", "visible": true, "last_seen_tick": 0,
			"position": Vector2i(at * UNIT), "appearance": "scale_armor"})
		cues.append({"kind": "loot_dropped", "tick": _tick + 1, "observed_id": id, "source_observed_id": source})

	func pose(id: int, phase: String, duration := 0, events: Array = []) -> void:
		var tick := _tick + 1
		var row: Dictionary = rows[id]
		row.phase = phase
		row.phase_start_tick = tick
		row.phase_end_tick = tick + duration if duration else 0
		row.erase("tell")
		if id != 0:
			rows[id] = EnemyRecord.told(row, row.kind)
		for cue: String in events:
			cues.append({"kind": "combat", "tick": tick, "observed_id": id, "cue": cue})
			if cue == "swing":
				cues[-1].weapon = row.weapon
			elif cue == "block":
				cues[-1].through = through if "hurt" in events else 0
			if cue in ["block", "hurt"]:
				cues[-1].outside = OUTSIDES.get(row.kind, "flesh")
				if cue == "block" and row.armor != "":
					cues[-1].merge({"outside": "iron", "worn": row.armor}, true)


var world: Encounter
var drive: Driver
var view: Node3D


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	world = Encounter.new(World.meadow(Vector2i(20, 20)), START)
	_reset_rows()
	drive = Driver.new(self, world)
	view = drive.view
	await _drawn_once()
	await Cases.run(self, [_anticipation, _sidestep, _contact, _edge_of_reach, _recoil_sides, _recoil_unknown, _crouch_in_combat,
			_recoil_pause_and_return, _deflect, _partial, _shares, _breaks, _sways_and_strikes, _once, _change_gear,
			_unknown_gear, _collapse, _second_body, _felled_beside_another, _nearest_of_several, _from_afar, _default_zoom, _malformed, _flash_reset, _legacy, _boundaries],
			drive.dispose, func(count: int) -> String:
				print("GOCCHA_COMBAT_VIEW_TEST_OK")
				return "combat presentation: %d cases" % count)


func _reset_rows() -> void:
	for id in [0, 7]:
		world.rows[id] = {"observed_id": id, "kind": "player" if id == 0 else "iron_beetle",
			"position": Vector2i((START if id == 0 else START + Vector2(0.85, 0.85)) * UNIT),
			"heading": PI / 4 if id == 0 else BEETLE_HEADING, "phase": "idle",
			"phase_start_tick": 0, "phase_end_tick": 0,
			"weapon": "sword" if id == 0 else "", "armor": "scale_armor" if id == 0 else ""}


func _still(label: String) -> bool:
	if not OS.get_cmdline_user_args().has("--capture"):
		return true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image().save_png("/out/%s.png" % label) == OK


## Nothing the combat view adds is text, and no combat word is drawn anywhere.
func _textless() -> String:
	if not view.combat.find_children("*", "Label3D", true, false).is_empty():
		return "combat view made a 3D label"
	if not view.combat.find_children("*", "Label", true, false).is_empty():
		return "combat view made a label"
	for node in view.find_children("*", "", true, false):
		if node is Label3D or node is Label:
			for word in CAPTIONS:
				if word in node.text and node.is_visible_in_tree():
					return "combat word on screen: " + node.text
	return ""


func _played(cue: String) -> bool:
	for voice: AudioStreamPlayer in view.sounds._combat_voices:
		if voice.playing and voice.get_meta("cue", "") == cue:
			return true
	return false


## A cue of the exchange before may still sound, so stop those before the next.
func _hush() -> void:
	for voice: AudioStreamPlayer in view.sounds._combat_voices:
		voice.stop()


func _silent() -> bool:
	for voice: AudioStreamPlayer in view.sounds._combat_voices:
		if voice.playing:
			return false
	return true


## The beetle stands on its own feet: the lowest skinned vertex on the ground under it and
## at least a tripod of soles down.
func _grounded(enemy: Node3D) -> bool:
	var tibias := _tibias(enemy)
	var low := Probe.lowest(enemy.skeleton, enemy.position.y, tibias)
	var down := 0
	for bone: String in tibias:
		down += 1 if low[bone] < CONTACT else 0
	return absf(low.all) < CONTACT and down >= 3


func _tibias(enemy: Node3D) -> Array:
	var motion: Dictionary = enemy.meta.entry("Walk_Tripod").locomotion
	return (motion.per_limb_peak_cm as Dictionary).keys()


func _landings_shown() -> int:
	return _of("landing").filter(func(e: Dictionary) -> bool: return e.node.visible).size()


## The pieces are drawn once without any size, before the first blow (struck_pieces.gd).
func _drawn_once() -> void:
	for i in 5:
		await process_frame


func _pieces() -> Array[Dictionary]:
	return view.combat.effects.pieces._ring


static func _draws(effects: Node3D) -> bool:
	return effects.find_children("*", "VisualInstance3D", true, false).any(func(one: Node3D) -> bool: return one.visible)


func _sheds_only(kind: String) -> bool:
	return not _pieces().is_empty() and _pieces().all(func(piece: Dictionary) -> bool: return piece.kind == kind)


func _of(kind: String) -> Array[Dictionary]:
	return view.combat.effects._effects.filter(func(e: Dictionary) -> bool: return e.kind == kind)


func _settle() -> void:
	world.pose(0, "idle")
	world.pose(7, "idle")
	for i in 12:
		drive.frame(FRAME)


func _anticipation() -> String:
	for i in 6:
		drive.frame(FRAME)
	if not view.player.weapon().is_visible_in_tree():
		return "missing visible equipment"
	var enemy: Node3D = view.combat.creatures[7]
	if not _grounded(enemy):
		return "idle beetle floats or sinks"
	world.rows[7].position += Vector2i(80, 80)
	world.pose(7, "move")
	drive.frame(DT)
	if enemy.observe().clip != "Walk_Tripod" or enemy.observe().walk <= 0.0:
		return "did not walk the step it took"
	_hush()
	world.pose(7, "windup", 48, ["windup"])
	for i in 10:
		drive.frame(FRAME)
	# Two thirds in: still braced, head down, eyes hot. The body alone announces the blow:
	# nothing is drawn on the ground (owner decision, #136).
	if _draws(view.combat.effects):
		return "the windup drew a warning beside the body"
	if enemy.observe().clip != "Attack_HornToss" or enemy.observe().at < 0.5 * enemy._markers.telegraph_hold:
		return "windup did not draw back into the horn toss's telegraph"
	if not _grounded(enemy):
		return "bracing lifted the beetle's feet off the ground"
	if not _played("monster_growl"):
		return "missing windup growl"
	var failure := _textless()
	if failure != "":
		return failure
	var pose := Probe.bones(enemy.skeleton)
	drive.tap(KEY_SPACE)
	# In no time at all, in which the growl cannot have ended by itself.
	drive.frame(0)
	if not _silent():
		return "pause left sound running"
	drive.frame(0.5)
	drive.tap(KEY_SPACE)
	drive.frame(0)
	if Probe.bones(enemy.skeleton) != pose or not _silent():
		return "pause advanced the pose or its end brought the sound back"
	if not await _still("01-windup"):
		return "windup capture failed"
	# The rush keeps the committed heading even as the beetle closes in.
	# As in #120, the body holds its ground for two thirds of the windup before it charges.
	for i in 5:
		drive.frame(FRAME)
	var step := Vector2i(Vector2(sin(BEETLE_HEADING), cos(BEETLE_HEADING)) * 90)
	for i in 4:
		world.rows[7].position += step
		drive.frame(FRAME)
		if not is_equal_approx(enemy.rotation.y, BEETLE_HEADING):
			return "beetle swivelled away from its committed heading"
	if enemy.observe().get("leap", "") != "flight" or Probe.lowest(enemy.skeleton, enemy.position.y, []).all <= CONTACT:
		return "the rush dragged its feet along the ground"
	if not await _still("02-rush"):
		return "rush capture failed"
	return ""


## Stepping aside: the horn follows through into empty air, nothing lands.
func _sidestep() -> String:
	var aside := START + Vector2(0.75, -0.75)
	world.warp(aside)
	world.rows[0].position = Vector2i(aside * UNIT)
	drive.frame(FRAME)
	_hush()
	world.pose(7, "strike", 6, ["swing", "miss"])
	drive.frame(DT)
	var enemy: Node3D = view.combat.creatures[7]
	if not _played("swing_heavy") or not _played("miss"):
		return "missing swing or whoosh"
	if not _pieces().is_empty() or view.combat.effects.flash_strength(0) > 0 or _played("hurt"):
		return "a miss showed contact"
	var toss: float = enemy.observe().at
	drive.frame(DT * 2)
	if enemy.observe().at <= toss:
		return "miss did not follow through"
	if not await _still("03-miss"):
		return "miss capture failed"
	world.warp(START)
	world.rows[0].position = Vector2i(START * UNIT)
	_settle()
	return ""


## Standing in its way: the blow lands on the contact tick, held for a beat.
func _contact() -> String:
	var clock: float = view.motion.clock()
	_hush()
	world.pose(7, "strike", 6, ["swing", "hit"])
	world.pose(0, "hurt", 10, ["hurt"])
	drive.frame(DT)
	var enemy: Node3D = view.combat.creatures[7]
	if view.combat.effects.flash_strength(0) < 0.9 or not _sheds_only("grains"):
		return "hit did not flash or shed at contact"
	if not _played("swing_heavy") or not _played("hurt") or _played("miss"):
		return "wrong hit sounds"
	var from: Vector3 = _pieces()[0].arcs[0][1]
	var bones: Skeleton3D = view.player.skeleton()
	var trunk := bones.global_transform * bones.get_bone_global_pose(bones.find_bone("chest")).origin
	if from.distance_to(trunk) > 0.3:
		return "pieces %.2f m away from the struck chest" % from.distance_to(trunk)
	var held := Probe.bones(enemy.skeleton)
	drive.frame(DT)
	if Probe.bones(enemy.skeleton) != held:
		return "no hitstop at contact"
	if absf(view.motion.clock() - clock - 2 * DT * view.port.ticks_per_second()) > 0.6:
		return "hitstop touched the observed clock"
	var failure := _textless()
	if failure != "" or not await _still("04-hit"):
		return failure if failure != "" else "hit capture failed"
	if _lean().length() > 0.02:
		return "the hero leans %s while the blow still holds" % _lean()
	var chest: int = view.player.skeleton().find_bone("chest")
	drive.frame(DT * 6)
	var recoil: Quaternion = view.player.skeleton().get_bone_pose_rotation(chest)
	drive.frame(DT)
	world.pose(7, "recover", 12)
	drive.frame(DT * 30)
	if recoil.angle_to(view.player.skeleton().get_bone_pose_rotation(chest)) < 0.25:
		return "player did not recoil and settle"
	_settle()
	if not _silent():
		return "the blow is still heard long after it"
	if view.combat.effects.flash_strength(0) > 0 or not _pieces().is_empty():
		return "hit effects persisted"
	return ""


## A hit from the very edge of reach, read off both bodies as they are drawn: the horn meets
## the recoiling hero while the beetle's own place stays the observed one. A body that cannot
## lunge must fail the same measure, as it did before.
func _edge_of_reach() -> String:
	var enemy: Node3D = view.combat.creatures[7]
	var along := Vector3(sin(BEETLE_HEADING), 0, cos(BEETLE_HEADING))
	var before: Vector2i = world.rows[7].position
	var row: Dictionary = enemy._row
	var gaps: Array[float] = []
	for lunges: bool in [true, false]:
		# A body whose horn is not measured never lunges.
		enemy._row = row if lunges else row.merged({"horn": 0.0}, true)
		# Cut toward the hero, so rounding to the sim's grid never puts it out of reach.
		world.rows[7].position = Vector2i(START * UNIT) - Vector2i(Vector2(along.x, along.z) * REACH * UNIT)
		_settle()
		world.pose(7, "windup", WINDUP, ["windup"])
		for i in WINDUP:
			drive.frame(DT)
		world.pose(7, "strike", 6, ["swing", "hit"])
		world.pose(0, "hurt", 10, ["hurt"])
		drive.frame(DT)
		var apart: Vector3 = view.player.position - enemy.position
		if Vector2(apart.x, apart.z).length() > REACH + 0.001 or Vector2(apart.x, apart.z).length() < REACH - 0.01:
			return "the lunge moved the body the world reports, %.3f m apart" % apart.length()
		if enemy.observe().clip != "Attack_HornToss":
			return "the blow was not shown"
		gaps.append(Probe.gap(Probe.points(enemy.skeleton), Probe.points(view.player.skeleton()), along, enemy.position.y + 0.2))
		if lunges and not _grounded(enemy):
			return "the lunge left the ground"
		if not await _still("14-edge-hit" if lunges else "15-edge-hit-without-lunge"):
			return "edge of reach capture failed"
	enemy._row = row
	world.rows[7].position = before
	_settle()
	print("edge of reach: gap %.3f m as drawn, %.3f m without the lunge" % [gaps[0], gaps[1]])
	if absf(gaps[0]) > TOUCH:
		return "a hit shows the horn %.3f m from the hero" % gaps[0]
	if gaps[1] <= TOUCH:
		return "the touch measure passes a blow that stops short"
	return ""


## How far the struck body leans, level, from its chest to its head: zero standing still.
func _lean() -> Vector3:
	var skeleton: Skeleton3D = view.player.skeleton()
	var ends: Array = ["chest", "head"].map(func(bone: String) -> Vector3:
		return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin)
	var rests: Array = ["chest", "head"].map(func(bone: String) -> Vector3:
		return skeleton.global_transform * skeleton.get_bone_global_rest(skeleton.find_bone(bone)).origin)
	var lean: Vector3 = ends[1] - ends[0] - (rests[1] - rests[0])
	lean.y = 0.0
	return lean


## Puts the beetle `turn` radians round the hero from straight ahead.
func _flank(turn: float, id := 7) -> Vector3:
	var out := Vector2.from_angle(PI / 2 - float(world.rows[0].heading) - turn)
	world.rows[id].position = Vector2i((START + out * 0.85) * UNIT)
	return Vector3(out.x, 0, out.y)


func _struck(hero: Array = ["hurt"], striker: Array = ["swing", "hit"]) -> void:
	world.pose(7, "strike", 6, striker)
	world.pose(0, "hurt", 10, hero)
	drive.frame(DT)


## The lean off standing on this frame, which shows the blow land, and on each one after it
## until the sway is over, `slower` times as many to the same world clock.
func _recoil(slower := 1) -> Array:
	var stands := _lean()
	var track := [Vector3.ZERO]
	for i in 60 * slower:
		drive.frame(DT / slower)
		if not view.combat._struck.has(0):
			break
		track.append(_lean() - stands)
	return track


static func _furthest(track: Array) -> Vector3:
	return track.reduce(func(best: Vector3, lean: Vector3) -> Vector3: return lean if lean.length() > best.length() else best)


## A blow drives the hero away from the body that landed it, from every side, and less where
## armour took part of it: standing as it lands, then yielding, then standing as before. Slow
## time only draws the same lean out.
func _recoil_sides() -> String:
	for side: Array in [["front", 0.0], ["left", PI / 2], ["rear", PI], ["right", -PI / 2], ["rear left", PI * 0.75]]:
		var toward := _flank(side[1])
		drive.frame(FRAME)
		_struck()
		if _lean().length() > 0.02:
			return "hit from the %s leans %s as the blow lands" % [side[0], _lean()]
		var track := _recoil()
		var full := _furthest(track)
		var problem := RecoilTrack.problem(track, -toward, 0.05, 0.005)
		if problem != "":
			return "hit from the %s, striker toward %s: %s" % [side[0], toward, problem]
		_settle()
		if _lean().length() > 0.02:
			return "hit from the %s left a lean of %s" % [side[0], _lean()]
		_struck(["block", "hurt"])
		track = _recoil()
		var partial := _furthest(track)
		problem = RecoilTrack.problem(track, -toward, full.length() * 0.3, 0.005)
		if problem != "" or partial.length() > full.length() * 0.75:
			return "partial block from the %s leans %s, a clean hit %s: %s" % [side[0], partial, full, problem]
		_settle()
		_struck()
		var slow := _furthest(_recoil(4))
		if slow.distance_to(full) > full.length() * 0.1:
			return "hit from the %s leans %s in slow time, %s at speed" % [side[0], slow, full]
		_settle()
	_reset_rows()
	_settle()
	return ""


## With no one body to lean away from the hero leans nowhere; a blow that missed, or a body
## merely standing there, never counts as the striker.
func _recoil_unknown() -> String:
	_flank(PI)
	world.rows[8] = world.rows[7].duplicate()
	world.rows[8].observed_id = 8
	var ahead := _flank(0.0, 8)
	drive.frame(FRAME)
	_struck(["hurt"], ["swing", "miss"])
	var lean := _furthest(_recoil())
	if lean.length() > 0.02:
		return "leans %s from a blow that missed" % lean
	_settle()
	world.pose(8, "strike", 6, ["swing", "hit"])
	_struck(["hurt", "hurt"])
	lean = _furthest(_recoil())
	if lean.length() > 0.02:
		return "leans %s between two strikers" % lean
	_settle()
	world.pose(8, "strike", 6, ["swing", "hit"])
	_struck(["hurt", "hurt"], [])
	lean = _furthest(_recoil())
	if lean.length() > 0.02:
		return "leans %s when a second blow has no seen striker" % lean
	_settle()
	world.pose(8, "strike", 6, ["swing", "miss"])
	_struck()
	lean = _furthest(_recoil())
	if lean.dot(ahead) < 0.05:
		return "leans %s with the striker behind and a miss ahead" % lean
	_settle()
	# Armour that turned the whole blow leaves nothing to sway from.
	world.pose(7, "strike", 6, ["swing", "hit"])
	world.pose(0, "idle", 0, ["block"])
	for i in 8:
		drive.frame(DT)
		if _lean().length() > 0.02:
			return "leans %s from a blow its armour turned" % _lean()
	_settle()
	world.rows[7].visible = false
	_struck()
	lean = _furthest(_recoil())
	if lean.length() > 0.02:
		return "leans %s from a body out of sight" % lean
	world.rows.erase(8)
	_reset_rows()
	_settle()
	return ""


## Paused, the lean stands still. Loading or another observer brings no cue back, so the rest
## of that sway leans nowhere rather than where the last game's striker stood.
func _recoil_pause_and_return() -> String:
	var toward := _flank(PI)
	drive.frame(FRAME)
	_struck()
	drive.frame(DT * 9)
	var before := _lean()
	view.port.set_paused(true)
	for i in 5:
		drive.frame(FRAME)
	if not _lean().is_equal_approx(before) or before.dot(-toward) < 0.03:
		return "paused lean went from %s to %s" % [before, _lean()]
	view.port.set_paused(false)
	drive.frame(DT)
	if _lean().dot(-toward) < 0.02 or _lean().length() > before.length():
		return "resumed lean went from %s to %s" % [before, _lean()]
	_settle()
	_struck()
	drive.frame(DT * 5)
	if _lean().dot(-toward) < 0.05:
		return "no lean to lose: %s" % _lean()
	world.observer += 1
	drive.frame(DT)
	if view.player.observe().clip != "Idle_Ready" or _lean().length() > 0.02:
		return "leans %s after the observer changed" % _lean()
	_reset_rows()
	_settle()
	return ""


## Pressing V while hurt or recovering moves the body smoothly over real frames through the scene,
## neither leaping in one frame nor freezing until combat ends.
func _crouch_in_combat() -> String:
	var head_y := func() -> float:
		var sk: Skeleton3D = view.player.skeleton()
		return sk.get_bone_global_pose(sk.find_bone("head")).origin.y
	var upright_y: float = head_y.call()
	drive.tap(KEY_V)
	for i in 30:
		drive.frame(DT)
	var low_y: float = head_y.call()
	if upright_y - low_y < 0.08:
		return "did not crouch before hurt: %.3f to %.3f" % [upright_y, low_y]
	world.pose(0, "hurt", 20)
	drive.frame(DT)
	var before: float = head_y.call()
	drive.tap(KEY_V)
	var worst := 0.0
	for i in 12:
		drive.frame(DT)
		var now: float = head_y.call()
		worst = maxf(worst, absf(now - before))
		before = now
	var mid_y: float = head_y.call()
	_settle()
	if worst > 0.03:
		return "toggling V in hurt leaped the head %.1f cm in one frame" % (worst * 100.0)
	if mid_y - low_y < (upright_y - low_y) * 0.3:
		return "V in hurt did not advance posture: %.3f -> %.3f (upright %.3f)" % [low_y, mid_y, upright_y]
	return ""


## The shell turns the whole blow: a cold flash, a few chips and a clank, no sway, no stop.
func _deflect() -> String:
	_hush()
	world.pose(0, "strike", 6, ["swing"])
	world.pose(7, "idle", 0, ["block"])
	drive.frame(DT)
	var flash: Dictionary = view.combat.effects._flashes.get(7, {})
	if not _sheds_only("chips") or flash.is_empty() or flash.color.b <= flash.color.r:
		return "deflection did not flash cold and chip the shell"
	if not _played("block_shield") or _played("hit") or _played("hurt"):
		return "wrong deflection sounds"
	if view.combat._holds.has(7) or view.combat._holds.has(0):
		return "deflection stopped the action"
	if not await _still("05-deflect"):
		return "deflect capture failed"
	_settle()
	return ""


## The more of a blow comes through, the more the body flashes and sways, up to a clean hit.
func _shares() -> String:
	var enemy: Node3D = view.combat.creatures[7]
	var last := {"flash": 0.0, "lean": 0.0, "share": 0}
	for share in [30, 55, 80, 100]:
		world.through = share
		world.pose(0, "strike", 6, ["swing", "hit"])
		world.pose(7, "hurt", 10, ["hurt"] if share == 100 else ["block", "hurt"])
		drive.frame(DT)
		var flash: float = view.combat.effects._flashes[7].color.a
		drive.frame(DT * 3)
		var lean := _deepest_lean(enemy)
		if flash <= last.flash or lean <= last.lean:
			return "%d of 100 through flashes %.2f and leans %.3f, but %s" % [share, flash, lean, last]
		last = {"flash": flash, "lean": lean, "share": share}
		_settle()
	world.through = 70
	return ""


## The furthest a struck creature leans from here to the end of its hurt phase. A blow that
## armour softened stops it for less time, so at any one moment the two leans are at different
## points of the same swing.
func _deepest_lean(enemy: Node3D) -> float:
	var deepest: float = enemy.observe().get("lean", 0.0)
	for i in 5:
		drive.frame(DT)
		deepest = maxf(deepest, enemy.observe().get("lean", 0.0))
	return deepest


## Armour takes part of it: clank and flesh together, a softer sway than a clean hit.
func _partial() -> String:
	var enemy: Node3D = view.combat.creatures[7]
	_hush()
	world.pose(0, "strike", 6, ["swing", "hit"])
	world.pose(7, "hurt", 10, ["block", "hurt"])
	drive.frame(DT)
	if not _played("block_shield") or not _played("hit"):
		return "partial defence lost a sound"
	var flash: float = view.combat.effects._flashes[7].color.a
	# The lean springs out of the hitstop a few ticks after the blow.
	drive.frame(DT * 3)
	if not _grounded(enemy):
		return "the sway lifted the beetle's feet off the ground"
	if not await _still("06-partial"):
		return "partial capture failed"
	var partial := _deepest_lean(enemy)
	_settle()
	_hush()
	world.pose(0, "strike", 6, ["swing", "hit"])
	world.pose(7, "hurt", 10, ["hurt"])
	drive.frame(DT)
	var clean: float = view.combat.effects._flashes[7].color.a
	drive.frame(DT * 3)
	var full := _deepest_lean(enemy)
	if partial <= 0.0 or partial >= full or flash >= clean:
		return "partial defence looked like a clean hit"
	_settle()
	return ""


## The blow that breaks a weapon still sounds and drives as that weapon, though the hand is empty by
## the time it shows. The next is the bare hand's.
func _breaks() -> String:
	var drove: Array[Dictionary] = []
	for with: Array in [["spear", "spear"], ["spear", ""], ["", ""]]:
		world.rows[0].weapon = with[0]
		_settle()
		_hush()
		world.pose(0, "strike", 6, ["swing", "hit"])
		world.pose(7, "hurt", 10, ["hurt"])
		world.rows[0].weapon = with[1]
		drive.frame(DT)
		var sounds := ["thrust", "hit_pierce"] if with[0] == "spear" else ["swing_light", "hit"]
		if not _played(sounds[0]) or not _played(sounds[1]):
			return "a blow with '%s' that leaves '%s' in the hand misses its sounds" % with
		var blow: RefCounted = view.combat._struck[7]._blows[-1].blow
		drove.append({"at": blow.at, "motion": blow.motion, "force": blow.force})
	if drove[0] != drove[1] or drove[1] == drove[2]:
		return "a whole spear, a breaking one and a bare hand drive the body by %s" % [drove]
	_reset_rows()
	_settle()
	return ""


## Every kind struck twice as it raises its blow sways, a second blow on the first, and is as one
## nobody struck when its own lands. Felled in the middle of a swing it takes no further one.
func _sways_and_strikes() -> String:
	var beetle: String = world.rows[7].kind
	for kind: String in Bodies.ROWS:
		world.rows[7].kind = kind
		_settle()
		world.pose(7, "windup", WINDUP, ["windup"])
		drive.frame(DT)
		var most := [0.0, 0.0]
		for blow in 2:
			world.pose(0, "strike", 6, ["swing", "hit"])
			world.cues.append({"kind": "combat", "tick": world._tick + 1, "observed_id": 7, "cue": "hurt"})
			for i in 8:
				drive.frame(DT)
				most[blow] = maxf(most[blow], view.combat.creatures[7].observe().get("lean", 0.0))
		while view.motion.clock() < world.rows[7].phase_end_tick - 1:
			drive.frame(DT)
		var left: float = view.combat.creatures[7].observe().get("lean", 0.0)
		if most[0] < 0.3 or most[1] <= most[0] or absf(left) > 0.001:
			return "%s sways %.2f, then %.2f, and %.2f as its own blow lands" % [kind, most[0], most[1], left]
		_settle()
		world.pose(0, "strike", 6, ["swing", "hit"])
		world.pose(7, "hurt", 10, ["hurt"])
		drive.frame(DT * 6)
		world.pose(0, "strike", 6, ["swing", "hit"])
		world.pose(7, "fallen", 0, ["hurt", "fall"])
		drive.frame(DT)
		if view.combat._struck[7]._blows.size() != 1:
			return "%s takes %d blows as it is felled" % [kind, view.combat._struck[7]._blows.size()]
		drive.frame(DT * 60)
		if view.combat._struck.has(7):
			return "%s still sways as it lies" % kind
	world.rows[7].kind = beetle
	_reset_rows()
	_settle()
	return ""


## Each event is presented once: a cue sounds once, not again when delivered again on a
## later frame, and a cue arriving on the next frame is not lost.
func _once() -> String:
	_hush()
	var starts: int = view.sounds._next_combat
	world.pose(7, "windup", 48, ["windup"])
	drive.frame(DT)
	if _voices_since(starts) != 1 or not _played("monster_growl"):
		return "windup cue not heard exactly once"
	# The same event delivered again on a later frame is already settled.
	world.cues.append({"kind": "combat", "tick": world.rows[7].phase_start_tick, "observed_id": 7, "cue": "windup"})
	drive.frame(DT)
	if _voices_since(starts) != 1:
		return "windup cue heard again on the next frame"
	world.pose(0, "strike", 6, ["swing"])
	drive.frame(DT)
	if _voices_since(starts) != 2 or not _played("slash"):
		return "the next frame's swing was lost or doubled"
	drive.frame(DT)
	if _voices_since(starts) != 2:
		return "swing heard again on the following frame"
	_settle()
	return ""


func _voices_since(start: int) -> int:
	var size: int = view.sounds._combat_voices.size()
	return (view.sounds._next_combat - start + size) % size


func _change_gear() -> String:
	_hush()
	world.pose(0, "windup", 10, ["windup"])
	drive.frame(DT * 8)
	if view.player.observe().clip != "Attack_Slash":
		return "sword not raised"
	drive.frame(DT * 2)
	_hush()
	world.pose(0, "strike", 4, ["swing", "miss"])
	drive.frame(DT)
	if not is_equal_approx(view.player.observe().phase, 0.6) or not _played("slash"):
		return "miss did not coincide with slash contact"
	world.pose(0, "recover", 16)
	drive.frame(DT * 12)
	world.rows[0].weapon = "spear"
	world.rows[0].armor = "vest"
	_hush()
	world.pose(0, "windup", 20, ["windup"])
	drive.frame(DT * 20)
	if view.player.worn() != {"hand": "spear", "body": "vest"} \
			or not view.player.weapon().is_visible_in_tree() or not view.player.body_mesh().is_visible_in_tree():
		return "held gear did not change: %s" % view.player.worn()
	_hush()
	world.pose(0, "strike", 4, ["swing", "hit"])
	world.pose(7, "hurt", 10, ["hurt"])
	drive.frame(DT)
	if view.player.observe().clip != "Attack_Thrust" or not _played("thrust") or not _played("hit_pierce"):
		return "spear thrust or pierce missing"
	if not await _still("07-thrust"):
		return "spear capture failed"
	_settle()
	return ""


## A look the player's row does not give as a known key hides that layer at once, and only it.
func _unknown_gear() -> String:
	for unknown: Variant in ["undisclosed", "", null]:
		world.rows[0].weapon = "sword"
		world.rows[0].armor = "scale_armor"
		drive.frame(FRAME)
		if view.player.worn() != {"hand": "sword", "body": "scale_armor"}:
			return "known gear not shown: %s" % view.player.worn()
		world.rows[0].weapon = unknown
		drive.frame(FRAME)
		if view.player.weapon() != null or view.player.worn().body != "scale_armor":
			return "weapon '%s' shows %s" % [unknown, view.player.worn()]
		world.rows[0].weapon = "sword"
		world.rows[0].armor = unknown
		drive.frame(FRAME)
		if view.player.worn() != {"hand": "sword", "body": ""}:
			return "armour '%s' shows %s" % [unknown, view.player.worn()]
	_reset_rows()
	_settle()
	return ""


func _collapse() -> String:
	var enemy: Node3D = view.combat.creatures[7]
	var at := Vector2(enemy.position.x, enemy.position.z)
	_hush()
	world.pose(0, "strike", 4, ["swing", "hit"])
	world.pose(7, "fallen", 0, ["hurt", "fall"])
	world.drop(21, BESIDE, 7)
	drive.frame(DT)
	if not _played("kill"):
		return "a kill was not heard"
	if view.combat.effects.flash_strength(7) < 0.9:
		return "killing blow did not flash"
	# Nothing comes off the body, and what it leaves lies there from the start.
	if not _lies(21) or view.combat.effects._effects.any(func(e: Dictionary) -> bool: return e.kind != "landing"):
		return "the loot was not on the ground at once and alone"
	# Thrown over in the air, it lands on its back half a second in, rocks there and lies still.
	for i in 6:
		drive.frame(FRAME)
	if not await _still("09-loot"):
		return "loot capture failed"
	for i in 6:
		drive.frame(FRAME)
	if _landings_shown() != 0:
		return "dust rose before the body landed"
	if Probe.upright(enemy.skeleton, "body") > 0.9 or not await _still("08-falling"):
		return "beetle was not turning over before it lands"
	for i in 9:
		drive.frame(FRAME)
	if not _of("landing").any(func(dust: Dictionary) -> bool: return dust.node.visible and _lands_at(dust, at)) or not await _still("09-landed"):
		return "no dust where the body landed"
	for i in 63:
		drive.frame(FRAME)
	var knocked: Vector3 = enemy.skeleton.get_bone_pose_scale(enemy.bone_index.ko_eyes)
	if Probe.upright(enemy.skeleton, "body") > -0.9 or knocked.x < 0.9 or absf(Probe.lowest(enemy.skeleton, enemy.position.y, []).all) > CONTACT:
		return "beetle did not end on its back, knocked out, on the ground"
	if _landings_shown() != 0 or not await _still("10-down"):
		return "the dust where the body landed lingered"
	_hush()
	world.pose(0, "fallen", 0, ["hurt", "fall"])
	drive.frame(FRAME * 8)
	var half: float = view.player.observe().phase
	drive.frame(FRAME * 8)
	if view.player.observe().clip != "Death_Collapse" or view.player.observe().phase <= half:
		return "hero did not collapse"
	world.items.clear()
	_reset_rows()
	world.pose(0, "idle")
	world.pose(7, "idle")
	drive.frame(FRAME)
	return ""


## Whether the dust of a landing rises at a ground point.
func _lands_at(dust: Dictionary, at: Vector2) -> bool:
	var middle: Vector3 = dust.node.global_position
	return Vector2(middle.x, middle.z).distance_to(at) < 0.01


func _lies(id: int) -> bool:
	return view.objects._markers[id].get_node("Body/Model").is_visible_in_tree()


## Another v1 body takes the same paths: a bat the world reports hovers at the hero's chest,
## takes a blow and, with no death clip and nothing worn, drops where it dies.
func _second_body() -> String:
	world.rows[9] = {"observed_id": 9, "kind": "cave_bat", "position": Vector2i((START + Vector2(-0.9, 0.6)) * UNIT),
		"heading": PI * 0.6, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
	for i in 6:
		drive.frame(FRAME)
	var bat: Node3D = view.combat.creatures.get(9)
	if bat == null or bat.kind != "cave_bat":
		return "bat row not shown with its own body"
	var hover: float = Probe.lowest(bat.skeleton, bat.position.y, ["body"])["body"]
	var middle: float = bat.chest
	if absf(hover - lerpf(middle, bat.meta.data.hover_rest_height_m, 0.5)) > 0.06:
		return "bat hovers %.3f m up" % hover
	if not await _still("12-bat"):
		return "bat capture failed"
	# Its bite is a small body's: heard light where the beetle's toss is heavy.
	_hush()
	world.pose(9, "strike", 6, ["swing", "miss"])
	drive.frame(DT)
	if not _played("swing_light") or _played("swing_heavy") or not _played("miss"):
		return "the bat's bite does not sound like its own"
	_hush()
	world.pose(0, "strike", 4, ["swing", "hit"])
	world.pose(9, "fallen", 0, ["hurt", "fall"])
	world.drop(51, BESIDE, 9)
	drive.frame(DT)
	if view.combat.effects.flash_strength(9) < 0.9 or not _played("kill"):
		return "bat kill not shown"
	for i in 30:
		drive.frame(FRAME)
	if absf(Probe.lowest(bat.skeleton, bat.position.y, []).all) > CONTACT:
		return "bat did not drop to the ground"
	if not await _still("13-bat-down"):
		return "fallen bat capture failed"
	world.rows.erase(9)
	world.items.clear()
	_settle()
	return ""


## A bat felled in the tick another beside it bites is driven off by the hero's blow, not by
## that bite, and lies in the same place when the hero looks away and back.
func _felled_beside_another() -> String:
	for bat: Array in [[8, 944], [9, 968]]:
		world.rows[bat[0]] = {"observed_id": bat[0], "kind": "cave_bat", "position": Vector2i(START * UNIT) + Vector2i(bat[1], 0),
			"heading": 0.0, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
	world.rows[0].weapon = "spear"
	drive.frame(FRAME)
	_hush()
	world.pose(9, "strike", 6, ["swing", "hit"])
	# As the world tells it: each blow's "hit", then the "hurt" of the one it met.
	world.pose(0, "strike", 4, ["hurt", "swing", "hit"])
	world.pose(8, "fallen", 0, ["hurt", "fall"])
	drive.frame(DT)
	var pierced := _played("hit_pierce")
	for i in 30:
		drive.frame(FRAME)
	var lies := _drawn_from_its_spot(8)
	world.rows[8].visible = false
	drive.frame(FRAME)
	var gone: bool = not view.combat.creatures.has(8)
	world.rows[8].visible = true
	drive.frame(FRAME)
	var again := _drawn_from_its_spot(8)
	for id in [8, 9]:
		world.rows.erase(id)
	_reset_rows()
	_settle()
	if lies.x < 0.05:
		return "the bat felled from the west was driven %s" % lies
	if not pierced:
		return "the hero's spear did not sound on the felled bat"
	return "" if gone and again.distance_to(lies) < 0.01 else "the felled bat lay %s off its spot, then %s (gone: %s)" % [lies, again, gone]


## How far the drawn body of a creature lies from where the world has it, on the ground.
func _drawn_from_its_spot(id: int) -> Vector3:
	var body: Node3D = view.combat.creatures[id]
	var points := Probe.points(body.skeleton)
	var middle := Vector3.ZERO
	for point in points:
		middle += (point - body.global_position) / points.size()
	return Vector3(middle.x, 0.0, middle.z)


## The attack key goes to the nearest that still stands, whichever the world lists first.
func _nearest_of_several() -> String:
	var here: Vector2i = view.port.snapshot.player.position
	for bat: Array in [[8, Vector2i(700, 0)], [9, Vector2i(0, -500)], [10, Vector2i(-600, 0)]]:
		world.rows[bat[0]] = {"observed_id": bat[0], "kind": "cave_bat", "position": here + bat[1],
			"heading": 0.0, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
	world.struck.clear()
	for i in 3:
		drive.frame(DT)
		drive.tap(KEY_J)
		world.pose(world.struck.back() if not world.struck.is_empty() else 9, "fallen", 0)
	var struck := world.struck.duplicate()
	for id in [8, 9, 10]:
		world.rows.erase(id)
	_settle()
	return "" if struck == [9, 10, 8] else "the attack key went to %s" % [struck]


## An opponent further off than what is near is seen and heard, the fainter the further, but the
## attack key does not go to it.
func _from_afar() -> String:
	var here: Vector2i = view.port.snapshot.player.position
	world.near = 3.0
	world.struck.clear()
	var levels: Array[float] = []
	for metres: float in [1.0, 2.9, 5.0, 8.0]:
		_hush()
		world.rows[8] = {"observed_id": 8, "kind": "cave_bat", "position": here - Vector2i(roundi(metres * UNIT), 0),
			"heading": 0.0, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
		world.rows[7].phase = "fallen"
		world.pose(8, "windup", 48, ["windup"])
		drive.frame(DT)
		if not view.combat.creatures.has(8) or not _played("monster_growl"):
			return "a bat %.1f m off is not both seen and heard" % metres
		for voice: AudioStreamPlayer in view.sounds._combat_voices:
			if voice.playing:
				levels.append(voice.volume_db)
		drive.tap(KEY_J)
		if world.struck.is_empty() != (metres > world.near):
			return "the attack key went to %s with a bat %.1f m off" % [world.struck, metres]
		world.struck.clear()
	_hush()
	var beyond: float = view.combat.SILENT + 1.0
	view.combat._points[8] = view.combat._points[0] + Vector3(beyond, 0.0, 0.0)
	view.combat._sound(view.sounds, 8, "monster_growl")
	world.near = 1000.0
	world.rows.erase(8)
	_reset_rows()
	if not _silent():
		return "a bat %.1f m off is heard" % beyond
	_settle()
	return "" if levels.size() == 4 and is_equal_approx(levels[0], levels[1]) and levels[1] > levels[2] and levels[2] > levels[3] \
			else "near, near, further and further yet it sounds at %s dB" % [levels]


## At the default camera the winding-up beetle is on screen, with no warning drawn beside it.
func _default_zoom() -> String:
	drive.tap(KEY_C)
	drive.frame(FRAME)
	_hush()
	world.pose(7, "windup", 48, ["windup"])
	for i in 10:
		drive.frame(FRAME)
	var enemy: Node3D = view.combat.creatures[7]
	var screen: Vector2 = view.get_viewport().get_visible_rect().size
	if not Rect2(Vector2.ZERO, screen).has_point(view.camera.unproject_position(enemy.global_position)):
		return "the winding-up beetle is off screen at the default zoom"
	if _draws(view.combat.effects):
		return "the windup drew a warning beside the body"
	if not await _still("11-default-zoom"):
		return "default zoom capture failed"
	_settle()
	return _textless()


## Old worlds without combat show nothing; a malformed row is refused, not guessed.
func _malformed() -> String:
	world.legacy = true
	drive.frame(FRAME)
	if not view.combat.creatures.is_empty():
		return "legacy world kept combatants"
	world.legacy = false
	var bad := [
		{"observed_id": -3, "kind": "iron_beetle"},
		{"observed_id": 8, "kind": "player"},
		{"observed_id": 9, "kind": "iron_beetle", "phase": "dancing"},
		{"observed_id": 10, "kind": "iron_beetle", "position": Vector2(1, 1)},
		{"observed_id": 11, "kind": "iron_beetle", "phase_end_tick": -1},
		{"observed_id": 12, "kind": "iron_beetle", "heading": NAN},
		{"observed_id": 13, "kind": "iron_beetle", "armor": null},
		{"observed_id": 14, "kind": "no_such_kind"},
	]
	for patch: Dictionary in bad:
		var row: Dictionary = world.rows[7].duplicate()
		row.merge(patch, true)
		if view.combat.problem(row) == "":
			return "accepted malformed row %s" % patch
		world.rows[patch.observed_id] = row
	var starts: int = view.sounds._next_combat
	for wrong: Dictionary in [{"cue": "explode"}, {"cue": "block"}, {"cue": "block", "through": 101},
			{"cue": "hurt", "outside": 3}, {"cue": "block", "through": 0, "outside": "iron", "worn": null}]:
		world.cues.append(wrong.merged({"kind": "combat", "tick": world._tick + 1, "observed_id": 7}))
	drive.frame(FRAME)
	if view.combat.creatures.size() != 1 or not view.combat.creatures.has(7) or view.sounds._next_combat != starts:
		return "presented a malformed combatant or event"
	for patch: Dictionary in bad:
		world.rows.erase(patch.observed_id)
	return ""


## A floor change while the player is flashing white leaves no tint on the player.
func _flash_reset() -> String:
	_hush()
	world.pose(7, "strike", 6, ["swing", "hit"])
	world.pose(0, "hurt", 10, ["hurt"])
	drive.frame(DT)
	if view.combat.effects.flash_strength(0) < 0.5:
		return "player hit did not flash"
	world.floor_id += 1
	drive.frame(DT)
	for mesh: MeshInstance3D in view.player.find_children("*", "MeshInstance3D", true, false):
		if mesh.material_overlay != null:
			return "player kept the hit tint after a floor change: %s" % mesh.get_path()
	_settle()
	return ""


## A game started on a world without combat (main before #120) shows only what its bag rows
## show (nothing here) and its own pose: nothing of the combat view touches it.
func _legacy() -> String:
	var old := Encounter.new(World.meadow(Vector2i(20, 20)), START)
	old.legacy = true
	var other := Driver.new(self, old)
	for i in 6:
		other.frame(FRAME)
	await _drawn_once()
	var failure := ""
	if other.view.player.weapon() != null or other.view.player.worn().body != "":
		failure = "legacy world showed gear no row shows: %s" % other.view.player.worn()
	elif not other.view.combat.creatures.is_empty() or _draws(other.view.combat.effects):
		failure = "legacy world drew combat"
	await other.dispose()
	return failure


func _boundaries() -> String:
	for change in ["observer", "floor", "rewind", "hidden"]:
		_hush()
		world.pose(0, "strike", 4, ["swing", "hit"])
		world.pose(7, "hurt", 6, ["hurt"])
		drive.frame(DT)
		if not _played("hit"):
			return "no sound to take away before " + change
		var prior: Node3D = view.combat.creatures[7]
		var starts: int = view.sounds._next_combat
		world.rows[0].weapon = "undisclosed"
		world.rows[0].armor = ""
		world.pose(0, "idle")
		match change:
			"observer": world.observer += 1
			"floor": world.floor_id += 1
			"rewind": world._tick = 0
			"hidden":
				world.pose(7, "windup", 30, ["windup"])
				world.rows.clear()
		drive.frame(DT)
		if is_instance_valid(prior) or view.sounds._next_combat != starts or view.player.observe().clip != "Idle_Ready":
			return "stale identity, sound or pose after " + change
		if view.player.weapon() != null or view.player.worn().body != "":
			return "old gear visible after %s: %s" % [change, view.player.worn()]
		# Hiding keeps pieces already thrown, but nothing stays bound to the unseen body.
		var effects: Node3D = view.combat.effects
		if change != "hidden" and (_draws(effects) or not _pieces().is_empty()) or effects.flash_strength(7) > 0:
			return "old effects after " + change
		if not _silent():
			return "old sound after " + change
		_reset_rows()
		drive.frame(DT)
	world.rows.clear()
	world.rows[7] = {"observed_id": 7, "kind": "iron_beetle", "position": Vector2i(START * UNIT),
		"heading": 0.0, "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": ""}
	_hush()
	world.pose(7, "windup", 20, ["windup"])
	drive.frame(DT)
	world.rows.clear()
	world.floor_id += 1
	drive.frame(0)
	if view.combat.get_child_count() != 1 or _draws(view.combat.effects):
		return "floor switch retained absent combatants"
	return _textless()
