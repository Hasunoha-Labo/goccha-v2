extends SceneTree
## A felled body in the real exploration scene, from scripted public observations: it goes down
## by the blow that felled it, and lies the same whatever the player does meanwhile. How a fall
## itself is worked out is fall_test.gd's to check.

const CombatGear := preload("res://actor/combat_gear.gd")
const Driver := preload("res://explore/tests/driver.gd")
const World := preload("res://explore/tests/scripted_world.gd")
const Encounter := preload("res://explore/tests/combat_view_test.gd").Encounter
const CombatView := preload("res://explore/combat_view.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const Fall := preload("res://actor/fall_body.gd")
const Run := preload("res://actor/fall_run.gd")
const Rest := preload("res://explore/tests/fall_rest.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const START := Vector2(8.5, 8.5)
## A rock, and where to stand right beside it with the rock to the west.
const ROCK := Vector2i(6, 13)
const BY_ROCK := Vector2(7.5, 13.5)
## A cell with rock along its north and its east.
const NOOK := Vector2i(13, 13)
## Where in it the hero is felled, from where the blow comes, and what is in the hand: each has the
## arm turned round by the rock while the fall takes over from the stance.
const IN_THE_NOOK := [
	[Vector2(0.35, 0.223), Vector2(0.36, -0.93), "sword"],
	[Vector2(0.318, 0.254), Vector2(0.16, -0.99), "sword"],
	[Vector2(0.416, 0.218), Vector2(-0.63, -0.78), "spear"],
]
const FRAME := 1.0 / 30.0
## Frames until a body has come to rest, the stop of the blow included.
const DOWN := 66
const SIDES: Array[Vector2] = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
## Of a flock, the one that goes almost straight the way of the blow (creature_figure.gd THROWS).
const BAT := 10
const HELD := 0.001
## The most the middle of what is in the hand moves in a sixtieth of a second [m]: on open ground it
## is a tenth of a metre.
const SWUNG := 0.15
## Falls of the hero drawn at random, and from what.
const STRUCK_DOWN := 48
const SEED := 136
const DOINGS: Array[String] = ["idle", "move", "windup", "strike", "recover", "hurt"]

var world: Room
var drive: Driver
var view: Node3D
var floors := 1


## An encounter in a place with a chest. It stands still once the hero has come to lie, as the world does.
class Room extends Encounter:
	var chests: Array[Dictionary] = []

	func advance(usec: int) -> Array[Dictionary]:
		if rows[0].phase == "fallen":
			usec = mini(usec, (rows[0].phase_start_tick + Rest.TICKS - _tick) * GocchaExplore.TICK_USEC)
		return super(usec)

	func object_snapshot() -> Dictionary:
		return super().merged({"chests": chests.duplicate(true)})


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _run() -> void:
	var land := World.meadow(Vector2i(20, 20))
	land[ROCK].ground = "rock"
	for n in range(-2, 3):
		land[NOOK + Vector2i(1, n)].ground = "rock"
		land[NOOK + Vector2i(n, -1)].ground = "rock"
	world = Room.new(land, START)
	_stand()
	drive = Driver.new(self, world)
	view = drive.view
	await Cases.run(self, [_the_killer_is_told_by_the_order, _hero_falls_away_from_the_striker,
			_what_is_in_the_hand_lies_on_the_ground, _hunger_has_no_blow, _the_hero_lies_still_once_the_world_does,
			_bat_falls_away_from_the_striker, _a_landing_raises_a_little_dust_once, _a_pause_changes_nothing, _out_of_sight_changes_nothing,
			_a_body_found_lying_is_always_drawn, _rock_beside_it_stays_clear, _what_is_in_the_hand_does_not_jump_by_rock,
			_a_chest_beside_it_stays_clear, _the_floor_goes_in_mid_fall],
			_end_in_mid_fall, func(count: int) -> String:
				print("frames that waited for a step: %d of %d" % [Run.waited, Run.asked])
				return "felled bodies: %d cases" % count)


## The hero with a bat a blow's reach away on `side`, both unhurt, on a floor seen anew.
func _stand(side := Vector2.RIGHT, at := START) -> void:
	world.warp(at)
	world.rows.clear()
	world.items.clear()
	for id: int in [0, BAT]:
		world.rows[id] = {"observed_id": id, "kind": "player" if id == 0 else "cave_bat",
			"position": Vector2i((at if id == 0 else at + side * 0.85) * UNIT),
			"heading": atan2(side.x, side.y) if id == 0 else atan2(-side.x, -side.y), "phase": "idle",
			"phase_start_tick": 0, "phase_end_tick": 0, "weapon": "sword" if id == 0 else "", "armor": ""}
	floors += 1
	world.floor_id = floors


func _frames(count: int) -> void:
	for i in count:
		drive.frame(FRAME)


## Begins anew with a bat, or another `foe`, on `side`, and has one of the two fell the other.
func _fell(side: Vector2, felled: int, at := START, weapon := "sword", foe := "cave_bat") -> void:
	_stand(side, at)
	world.rows[0].weapon = weapon
	world.rows[BAT].kind = foe
	_frames(3)
	world.pose(BAT if felled == 0 else 0, "strike", 6, ["swing", "hit"])
	world.pose(felled, "fallen", 0, ["hurt", "fall"])


func _skeleton(id: int) -> Skeleton3D:
	return view.player.skeleton() if id == 0 else view.combat.creatures[id].skeleton


## The middle of what is drawn of a body, from where the world has it.
func _lies(id: int) -> Vector3:
	var points := Probe.points(_skeleton(id))
	var middle := Vector3.ZERO
	for point in points:
		middle += point / points.size()
	var at := Vector2(world.rows[id].position) / UNIT
	return middle - Vector3(at.x, 0.0, at.y)


static func _apart(one: Array[Transform3D], other: Array[Transform3D]) -> float:
	var most := 0.0
	for i in one.size():
		most = maxf(most, one[i].origin.distance_to(other[i].origin))
	return most


func _the_killer_is_told_by_the_order() -> String:
	var tell := func(cues: Array) -> Array[Dictionary]:
		var events: Array[Dictionary] = []
		for cue: Array in cues:
			events.append({"tick": 5, "observed_id": cue[0], "cue": cue[1]})
		return events
	for case: Array in [
			[4, [[3, "hit"], [0, "hurt"], [4, "hit"], [0, "hurt"], [0, "fall"]]],
			[-1, [[3, "hit"], [0, "hurt"], [0, "hurt"], [0, "fall"]]],
			[-1, [[0, "fall"]]],
			[0, [[0, "hit"], [7, "hurt"], [7, "fall"], [3, "hit"], [0, "hurt"]]]]:
		var felled: int = 7 if case[0] == 0 else 0
		if CombatView.killer(tell.call(case[1]), 5, felled) != case[0]:
			return "%s is said to be felled by %d" % [case[1], CombatView.killer(tell.call(case[1]), 5, felled)]
	return ""


func _hero_falls_away_from_the_striker() -> String:
	for side in SIDES:
		_fell(side, 0)
		_frames(DOWN)
		var lies := _lies(0)
		var away := -Vector3(side.x, 0.0, side.y)
		if Vector3(lies.x, 0.0, lies.z).dot(away) < 0.1:
			return "struck from %s the hero lies at %s" % [side, lies]
		var low := INF
		for point in Probe.points(_skeleton(0)):
			low = minf(low, point.y - view.player.position.y)
		if absf(low) > 0.01:
			return "struck from %s the hero lies %f m off the ground" % [side, low]
	return ""


## From the blow on the weapon goes neither into the ground nor by leaps.
func _what_is_in_the_hand_lies_on_the_ground() -> String:
	for weapon: String in CombatGear.weapon_keys():
		for side in SIDES:
			_fell(side, 0, START, weapon)
			var before := Quaternion.IDENTITY
			for i in DOWN:
				_frames(1)
				var held: MeshInstance3D = view.player.weapon()
				var low := INF
				for corner in 8:
					low = minf(low, (held.global_transform * held.mesh.get_aabb().get_endpoint(corner)).y)
				low -= view.player.position.y
				var now := held.global_basis.get_rotation_quaternion()
				var turned := rad_to_deg(now.angle_to(before)) if i > 0 else 0.0
				before = now
				if low < -0.01 or turned > 45.0:
					return "struck from %s, frame %d: the %s is %.3f m off the ground, turned %.0f degrees in a frame" % [
							side, i, weapon, low, turned]
	return ""


func _hunger_has_no_blow() -> String:
	_stand()
	_frames(3)
	world.pose(0, "fallen", 0, ["fall"])
	_frames(DOWN)
	return "" if view.player.observe().clip == "Death_Collapse" else "hunger shows %s" % view.player.observe().clip


## Whoever fells the hero, from wherever, seen or not, and whatever it holds and is at.
func _the_hero_lies_still_once_the_world_does() -> String:
	var falls: float = CombatView.HOLDS.kill + Fall.END
	var stays := Rest.TICKS * GocchaExplore.TICK_USEC / 1_000_000.0
	if stays < falls:
		return "the world stands still after %.3f s, the fall takes %.3f s" % [stays, falls]
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var kinds: Array = Bodies.ROWS.keys()
	var hands: Array = [""] + Array(CombatGear.weapon_keys())
	var most := 0.0
	for i in STRUCK_DOWN:
		var how: String = ["blow", "blow", "blow", "unseen", "hunger"][i % 5]
		var foe: String = kinds[i % kinds.size()]
		var weapon: String = hands[rng.randi() % hands.size()]
		var doing: String = DOINGS[rng.randi() % DOINGS.size()]
		var frame := rng.randf_range(1.0 / 144.0, 1.0 / 20.0)
		_stand(Vector2.from_angle(rng.randf_range(-PI, PI)))
		world.rows[0].heading = rng.randf_range(-PI, PI)
		world.rows[0].weapon = weapon
		world.rows[BAT].kind = foe
		_frames(3)
		world.pose(0, doing, 0 if doing in ["idle", "move"] else 30)
		drive.frame(rng.randf_range(0.0, 0.25))
		drive.frame(rng.randf_range(0.0, 0.25))
		if how == "blow":
			world.pose(BAT, "strike", 6, ["swing", "hit"])
		world.pose(0, "fallen", 0, ["fall"] if how == "hunger" else ["hurt", "fall"])
		var stands: int = world.rows[0].phase_start_tick + Rest.TICKS
		# Over a tick, as the stand-in tells of the fall in its next frame, whatever that covers.
		drive.frame(1.0 / 60.0)
		while world._tick < stands:
			drive.frame(frame)
		var left := Rest.left(view)
		most = maxf(most, left)
		if left > Rest.LEFT or view.combat._falls.has(0) != (how == "blow"):
			return "felled by %s of %s with '%s' in the hand, at %s, the hero has %.3f m to go (falls by a blow: %s)" % [
					how, foe, weapon, doing, left, view.combat._falls.has(0)]
	print("%d falls of the hero: %.5f m to go at most" % [STRUCK_DOWN, most])
	return ""


func _dust() -> Array:
	return view.combat.effects._effects.filter(func(e: Dictionary) -> bool: return e.kind == "landing")


## Dust rises once from under a body of any kind as it lands, and stays about it: no wider than
## half as far again as the body reaches.
func _a_landing_raises_a_little_dust_once() -> String:
	for kind: String in ["player"] + Bodies.ROWS.keys():
		var id := 0 if kind == "player" else BAT
		if id == 0:
			_fell(Vector2.RIGHT, id)
		else:
			_fell(Vector2.RIGHT, id, START, "sword", kind)
		var rose := 0
		var before := 0
		var far := 0.0
		var goes_down: float = 0.0 if id == 0 else view.combat.creatures[id].fall_seconds
		for i in DOWN + ceili(goes_down / FRAME):
			drive.frame(FRAME)
			rose += maxi(_dust().size() - before, 0)
			before = _dust().size()
			for dust: Dictionary in _dust():
				for part: MeshInstance3D in dust.node.get_children():
					var box := part.global_transform * part.get_aabb()
					for corner in 8:
						var out: Vector3 = box.get_endpoint(corner) - dust.node.global_position
						far = maxf(far, Vector2(out.x, out.z).length())
		var breadth: float = view.combat._breadth(id)
		if rose != 1 or before != 0 or far < breadth * 0.5 or far > breadth * 1.7:
			return "%s landing: dust rose %d times, %d left, %.2f m wide about a body of %.2f m" % [kind, rose, before, far, breadth]
	return ""


func _bat_falls_away_from_the_striker() -> String:
	for side in SIDES:
		_fell(side, BAT)
		_frames(DOWN)
		var lies := _lies(BAT)
		if Vector3(lies.x, 0.0, lies.z).dot(Vector3(side.x, 0.0, side.y)) < 0.1:
			return "struck toward %s the bat lies at %s" % [side, lies]
	return ""


func _a_pause_changes_nothing() -> String:
	for id: int in [0, BAT]:
		_fell(Vector2.RIGHT, id)
		_frames(DOWN)
		var straight := Probe.bones(_skeleton(id))
		_fell(Vector2.RIGHT, id)
		_frames(12)
		view.port.set_paused(true)
		_frames(1)
		var held := Probe.bones(_skeleton(id))
		_frames(20)
		if _apart(held, Probe.bones(_skeleton(id))) > HELD:
			return "%d moves while the game is paused" % id
		view.port.set_paused(false)
		_frames(DOWN)
		if _apart(straight, held) < 0.02 or _apart(straight, Probe.bones(_skeleton(id))) > HELD:
			return "%d lies elsewhere after a pause" % id
	return ""


func _out_of_sight_changes_nothing() -> String:
	_fell(Vector2.RIGHT, BAT)
	_frames(DOWN)
	var straight := Probe.bones(_skeleton(BAT))
	_fell(Vector2.RIGHT, BAT)
	_frames(8)
	world.rows[BAT].visible = false
	_frames(DOWN)
	if view.combat.creatures.has(BAT):
		return "a bat out of sight is still drawn"
	# What stands beside it is learned of only now.
	world.truth[Vector2i(9, 8)].feature = "fence"
	world.look()
	_frames(3)
	if view.land.standing_in(Vector2i(9, 8)).is_empty():
		return "the fence is not known"
	world.rows[BAT].visible = true
	_frames(1)
	var again := Probe.bones(_skeleton(BAT))
	world.truth[Vector2i(9, 8)].feature = ""
	world.look()
	return "" if _apart(straight, again) <= HELD else "the bat lies %f m elsewhere when seen again" % _apart(straight, again)


func _a_body_found_lying_is_always_drawn() -> String:
	_stand()
	world.pose(BAT, "fallen", 0)
	_frames(30)
	floors += 1
	world.floor_id = floors
	var ends: Array = []
	for visit in 2:
		for i in 60:
			drive.frame(FRAME)
			if not view.combat.creatures.has(BAT):
				return "a body found lying is missing in frame %d" % i
			var low := INF
			var high := -INF
			for point in Probe.points(_skeleton(BAT)):
				low = minf(low, point.y - view.combat.creatures[BAT].position.y)
				high = maxf(high, point.y - view.combat.creatures[BAT].position.y)
			if absf(low) > 0.03 or high > 0.3:
				return "a body found lying is %f to %f m up in frame %d" % [low, high, i]
		ends.append(Probe.bones(_skeleton(BAT)))
		world.rows[BAT].visible = false
		_frames(2)
		world.rows[BAT].visible = true
	return "" if _apart(ends[0], ends[1]) <= HELD else "a body found lying lies elsewhere when seen again"


func _rock_beside_it_stays_clear() -> String:
	_fell(Vector2.RIGHT, 0, BY_ROCK)
	_frames(DOWN)
	var deepest := -INF
	for point in Probe.points(_skeleton(0)):
		deepest = maxf(deepest, ROCK.x + 1.0 - point.x)
	print("beside a rock the hero lies %.3f m clear of it" % -deepest)
	return "" if deepest < 0.06 else "the hero lies %f m in the rock" % deepest


func _what_is_in_the_hand_does_not_jump_by_rock() -> String:
	for case: Array in IN_THE_NOOK:
		_fell(case[1], 0, Vector2(NOOK) + Vector2(0.5, 0.5) + case[0], case[2])
		var held: MeshInstance3D = view.player.weapon()
		var before := held.global_transform * held.mesh.get_aabb().get_center()
		var most := 0.0
		for i in 60:
			drive.frame(1.0 / 60.0)
			var now := held.global_transform * held.mesh.get_aabb().get_center()
			most = maxf(most, now.distance_to(before))
			before = now
		print("beside rock the %s moves %.3f m a frame at most" % [case[2], most])
		if most > SWUNG:
			return "the %s jumps %.2f m in a frame at %s, struck from %s" % [case[2], most, case[0], case[1]]
	return ""


## The chest is what the hero falls toward, and fills the next cell.
func _a_chest_beside_it_stays_clear() -> String:
	var at := Vector2(8.45, 8.5)
	world.chests = [{"observed_id": 31, "position": Vector2i(Vector2(7.5, 8.5) * UNIT), "heading": 0.0,
		"opened": false, "blocks": true, "visible": true, "last_seen_tick": 0}] as Array[Dictionary]
	var reach: Array[float] = []
	for there in [true, false]:
		if not there:
			world.chests.clear()
		_fell(Vector2.RIGHT, 0, at)
		_frames(DOWN)
		var least := INF
		for point in Probe.points(_skeleton(0)):
			least = minf(least, point.x)
		reach.append(8.0 - least)
	print("the hero lies %.3f m into the cell of a chest, %.3f m without one" % reach)
	return "" if reach[0] < 0.06 and reach[1] > 0.2 else "the hero lies %f m into the cell of a chest, %f m without one" % reach


func _the_floor_goes_in_mid_fall() -> String:
	for frames in 6:
		_fell(Vector2.RIGHT, BAT if frames % 2 else 0)
		_frames(1 + frames)
		if view.combat._falls.is_empty():
			return "nothing fell"
		_stand()
		_frames(1)
		if not view.combat._falls.is_empty():
			return "a fall outlived its floor"
	return ""


## The scene goes while both are falling.
func _end_in_mid_fall() -> void:
	_fell(Vector2.RIGHT, BAT)
	_frames(1)
	await drive.dispose()
