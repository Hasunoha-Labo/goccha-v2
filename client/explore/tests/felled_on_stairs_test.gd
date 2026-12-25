extends SceneTree
## Those who stand on a stair and are felled there in the real exploration scene, from scripted
## public observations: every one stands on the steps that are drawn, neither body nor weapon
## leaps, and what falls comes to lie on the steps.

const Driver := preload("res://explore/tests/driver.gd")
const Encounter := preload("res://explore/tests/combat_view_test.gd").Encounter
const Cases := preload("res://explore/tests/case_runner.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const StairView := preload("res://explore/stair_view.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const FRAME := 1.0 / 60.0
## Frames until a body has come to rest, the stop of the blow included.
const DOWN := 132
const FOE := 10
## The middle of the stair's cell.
const STAIR := Vector2(8.5, 8.5)
## Where the hero is felled from there, from which side the blow comes, and what is in the hand;
## the last four stand on a rail or right beside one.
const HEROES := [
	[Vector2(0.0, 0.0), Vector2.UP, "sword"],
	[Vector2(0.24, -0.38), Vector2.LEFT, "sword"],
	[Vector2(-0.31, -0.26), Vector2.RIGHT, "spear"],
	[Vector2(0.1, 0.3), Vector2.DOWN, "spear"],
	[Vector2(0.47, -0.2), Vector2.LEFT, "spear"],
	[Vector2(-0.1, -0.44), Vector2.DOWN, "sword"],
	[Vector2(0.447, 0.1), Vector2.LEFT, "sword"],
	[Vector2(-0.447, -0.3), Vector2.UP, "sword"],
	[Vector2(0.34, -0.38), Vector2.RIGHT, "spear"],
	[Vector2(-0.447, 0.38), Vector2.LEFT, "spear"],
]
## The same of a bat, which has nothing in the hand.
const BATS := [
	[Vector2(0.1, 0.0), Vector2.UP],
	[Vector2(-0.2, -0.3), Vector2.RIGHT],
	[Vector2(0.3, -0.38), Vector2.DOWN],
	[Vector2(0.0, -0.2), Vector2.DOWN],
	[Vector2(-0.38, 0.1), Vector2.LEFT],
	[Vector2(0.2, 0.38), Vector2.UP],
	[Vector2(0.447, -0.15), Vector2.RIGHT],
	[Vector2(-0.1, -0.47), Vector2.UP],
]
## The same of a beetle, whose own overturn throws it and lets it lie level over the steps.
const BEETLES := [
	[Vector2(0.1, -0.2), Vector2.RIGHT],
]
## Near the back corners of a stair down, where the walls push a bat off the way it is thrown.
const CORNERS_X := [-0.42, -0.3, 0.0, 0.25, 0.34]
const CORNERS_Y := [-0.41, -0.38, -0.35, -0.3]
## Where on a flight a foe is seen to stand as high as the hero does.
const STANDS := [Vector2(0.0, 0.3), Vector2(0.1, 0.0), Vector2(-0.2, -0.3), Vector2(0.447, -0.1)]
## The most a body or a weapon rises in a frame: less than what comes down a flight does [m].
const LEAP := 0.07
## The most what is in the hand moves in a frame [m]: on open ground it is a tenth of a metre.
const SWUNG := 0.15
## The most the middle of a body rises above where it stood [m].
const LIFTED := 0.12
## How deep the edge of a step may press into what lies across it, and how far off the treads the
## lowest of what lies on the edges of two steps may be [m].
const IN_STEP := 0.1
const AFLOAT := 0.08
## The most of a body that may be out of sight under steps, rails and back, where a part of it leans
## on an edge: a share of what is drawn, and how far under counts [m].
const HIDDEN := 0.3
const UNDER := 0.02
## What of a flight lies clear of its rails and its back, from its middle [m].
const TREADS := Vector2(0.3, 0.32)

var world: Hall
var drive: Driver
var view: Node3D


## An encounter on a level stone floor with a stair up.
class Hall extends Encounter:
	var stair: Variant = null
	## A flight that begins past the stair's place, as the world's row of it, or {}.
	var flight := {}

	func stairs_snapshot() -> Dictionary:
		if not flight.is_empty():
			return {"available": false, "return_at": null, "place": "crypt",
					"ways": [flight.merged({"at": Vector2i(STAIR * UNIT), "outside": false})]}
		var at: Variant = Vector2i(stair * UNIT) if stair != null else null
		return {"available": false, "return_at": at, "place": "crypt" if stair != null else "",
				"ways": [] if stair == null else [{"at": at, "leads": "up", "outside": true}]}


func _initialize() -> void:
	Engine.max_fps = 60
	_run.call_deferred()


func _cases() -> Array:
	return [_on_a_stair_up, _on_a_stair_down]


func _run() -> void:
	var land := {}
	for x in 17:
		for y in 17:
			land[Vector2i(x, y)] = {"ground": "stone", "feature": "", "corners": Vector4i.ZERO}
	world = Hall.new(land, STAIR)
	drive = Driver.new(self, world)
	view = drive.view
	await Cases.run(self, _cases(), drive.dispose, func(count: int) -> String:
		return "felled on stairs: %d cases" % count)


func _on_a_stair_up() -> String:
	world.stair = STAIR
	var failure := _all_stand_alike()
	return failure if failure != "" else _felled("up")


func _on_a_stair_down() -> String:
	world.stair = null
	world.truth[Vector2i(STAIR)].feature = "entrance"
	world.look()
	# Its ground opens once it is fully drawn.
	for i in 120:
		drive.frame(FRAME)
	var failure := _all_stand_alike()
	if failure == "":
		failure = _in_the_corners()
	return failure if failure != "" else _felled("down")


## No bat ends inside the curb about a stair down.
func _in_the_corners() -> String:
	for y: float in CORNERS_Y:
		for x: float in CORNERS_X:
			for side: Vector2 in [Vector2.UP, Vector2.DOWN]:
				var off := Vector2(x, y)
				_begin_fall("cave_bat", off, side, "")
				# Only how it lies counts, and that is the same at any frame rate.
				for i in 12:
					drive.frame(DOWN * FRAME / 12)
				var hidden: float = _against_steps("down", FOE).hidden
				if hidden > HIDDEN:
					return "a bat at %s of the middle, struck from %s, is %d%% in the stone" % [off, side, roundi(hidden * 100)]
	return ""


## A foe stands where the hero does.
func _all_stand_alike() -> String:
	for off: Vector2 in STANDS:
		_put({0: STAIR + off}, {0: Vector2.DOWN}, "", "sword")
		var hero: float = view.player.position.y
		for who: String in ["cave_bat", "iron_beetle"]:
			_put({0: STAIR + off + Vector2(1.5, 0.0), FOE: STAIR + off}, {0: Vector2.LEFT, FOE: Vector2.DOWN}, who, "sword")
			var foe: float = view.combat.creatures[FOE].position.y
			if absf(foe - hero) > 0.005:
				return "%s at %s of the middle stands at %.2f m, the hero at %.2f m" % [who, off, foe, hero]
	return ""


## Puts the hero, and a `foe` if there is one, there, facing that way, on a floor seen anew.
func _put(at: Dictionary, facing: Dictionary, foe: String, weapon: String) -> void:
	world.warp(at[0])
	world.rows.clear()
	for id: int in at:
		world.rows[id] = {"observed_id": id, "kind": foe if id else "player", "position": Vector2i(at[id] * UNIT),
			"heading": atan2(facing[id].x, facing[id].y), "phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0,
			"weapon": "" if id else weapon, "armor": ""}
	world.floor_id += 1
	for i in 6:
		drive.frame(FRAME)


func _felled(kind: String) -> String:
	for foe: Array in [["player", HEROES], ["cave_bat", BATS], ["iron_beetle", BEETLES]]:
		for case: Array in foe[1]:
			var failure := _fell(kind, foe[0], case[0], case[1], case[2] if case.size() > 2 else "")
			if failure != "":
				return "%s at %s of the middle, struck from %s: %s" % [foe[0], case[0], case[1], failure]
	return ""


## Puts one there and has a blow fell it; the fall itself begins with the next frame.
func _begin_fall(who: String, off: Vector2, side: Vector2, weapon: String) -> int:
	var felled := 0 if who == "player" else FOE
	var striker := FOE - felled
	_put({felled: STAIR + off, striker: STAIR + off + side * 0.85}, {felled: side, striker: -side},
		who if felled else "cave_bat", weapon if weapon else "sword")
	world.pose(striker, "strike", 6, ["swing", "hit"])
	world.pose(felled, "fallen", 0, ["hurt", "fall"])
	return felled


func _fell(kind: String, who: String, off: Vector2, side: Vector2, weapon: String) -> String:
	var felled := _begin_fall(who, off, side, weapon)
	if not view.land.is_stair(Vector2i(STAIR)):
		return "there is no stair"
	var first := _middles(felled)
	var before := first
	var overturns := who == "iron_beetle"
	for i in DOWN:
		drive.frame(FRAME)
		var now := _middles(felled)
		for part: String in now:
			if now[part].y - before[part].y > LEAP and not overturns:
				return "%s leaps %.2f m up in frame %d" % [part, now[part].y - before[part].y, i]
		var swung: float = 0.0 if felled else now["the weapon"].distance_to(before["the weapon"])
		if swung > SWUNG:
			return "the weapon jumps %.2f m in frame %d" % [swung, i]
		if now["the body"].y - first["the body"].y > LIFTED and not overturns:
			return "it is lifted %.2f m by frame %d" % [now["the body"].y - first["the body"].y, i]
		before = now
	var lies := _against_steps(kind, felled)
	print("%s %s %s: %.3f m in the steps, lowest %.3f m, %d%% hidden" % [kind, who, off, lies.deep, lies.low, roundi(lies.hidden * 100)])
	if lies.deep > IN_STEP or (lies.low > AFLOAT and not overturns):
		return "it lies %.2f m in the steps, %.2f m off them" % [lies.deep, lies.low]
	if lies.hidden > HIDDEN and not overturns:
		return "%d%% of it is in the stone" % roundi(lies.hidden * 100)
	return ""


## How deep the steps press into what is drawn of a body, how far off them its lowest is, and what
## share of it is under steps, rails and back.
func _against_steps(kind: String, id: int) -> Dictionary:
	var low := INF
	var deep := 0.0
	var under := 0
	var points := Probe.points(_skeleton(id))
	for point in points:
		var from := Vector2(point.x, point.z) - STAIR
		var over := point.y - (StairView.surface(kind, from) if maxf(absf(from.x), absf(from.y)) < 0.5 else 0.0)
		low = minf(low, over)
		if absf(from.x) < TREADS.x and absf(from.y) < TREADS.y:
			deep = maxf(deep, -over)
		if over < -UNDER:
			under += 1
	return {"deep": deep, "low": low, "hidden": float(under) / points.size()}


func _skeleton(id: int) -> Skeleton3D:
	return view.player.skeleton() if id == 0 else view.combat.creatures[id].skeleton


## The middle of what is drawn of a body, and of what it holds.
func _middles(id: int) -> Dictionary:
	var skeleton := _skeleton(id)
	var bones := Probe.bones(skeleton)
	var middle := Vector3.ZERO
	for bone in bones:
		middle += skeleton.global_transform * bone.origin / bones.size()
	if id != 0:
		return {"the body": middle}
	var held: MeshInstance3D = view.player.weapon()
	return {"the body": middle, "the weapon": held.global_transform * held.mesh.get_aabb().get_center()}
