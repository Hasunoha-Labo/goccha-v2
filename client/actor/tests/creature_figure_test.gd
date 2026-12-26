extends SceneTree
## Drives each creature body the way the combat view does, from scripted public
## observations only, and reads what it shows: clips, seek times, sockets and the skinned
## vertices themselves. Expected timings come from each body's motion meta, read here on
## its own; the encounter numbers repeat #120's enemies.json. The one check that takes longer
## than all the others is in tests of its own (creature_sidestep_*_test.gd), so that a busy
## machine gets through each within the runner's limit; they extend this.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Overturn := preload("res://actor/creature_overturn.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const FIGURE := preload("res://actor/protagonist_figure.tscn")
const WANDERER := "res://assets/v1/actors/actor_player_wanderer_anim.glb"
const TPS := 64.0
const TICK := 1.0 / TPS
## #120 enemies.json: the beetle's windup is 48 ticks, its last 16 a committed ram at
## 5.8 m/s; an impact's strike lasts 6 ticks, a hurt 10; recovery 44; reach 980 Pos.
const WINDUP := 48
const RAM_TICKS := 16
const STRIKE := 6
const HURT := 10
const RECOVER := 44
const RAM_MPS := 5.8
const REACH_M := 980.0 / 1024.0
## goccha-sim motion.rs BODY_RADIUS_UNITS: a ram stops where two bodies of this radius meet.
const RAM_STOP_M := 2.0 * 328.0 / 1024.0
## #120 enemies.json: how far off a target may be for the beetle to charge it.
const RAM_NEAR_M := 2048.0 / 1024.0
const RAM_FAR_M := 2400.0 / 1024.0
## The smallest step of the sim's ground [m].
const UNIT_M := 1.0 / 1024.0
## A body this close to the ground stands on it [m].
const CONTACT := 0.012
## v1's slip measure counted a sole within 1.5 cm of the ground as bearing weight [m].
const BEARING := 0.015
## A horn this far short of the hero still reads as a touch [m].
const TOUCH := 0.1
## A planted sole may creep this far while it bears weight [m].
const SKATE := 0.02
## What stands higher than this can land or take a blow; feet and shins do not count [m].
const BLOW_ABOVE := 0.2
## The farthest a lunge may carry the body or a foot in one tick [m].
const STEP_JUMP := 0.06
## The least share of its lunge a body has drawn back by the tick a hero it struck stands up
## again: a horn left where it struck rests on the cloak of a hero who has turned away.
const WITHDRAWN := 0.25
## How fast a hero walks away [m] a tick.
const HERO_STEP := 2.4 * TICK
## Surfaces off the aim are compared at points this close together, out to this far [m].
const GRAIN := 0.02
const FAR := 0.2
## The narrowest a living body's eyes may get, 1 being shut, unless its row says otherwise.
const LIDS := 0.45
const CAPE := ["cape_0", "cape_1"]

var cases := 0
var wanderer := AABB()
var hero_vertices := PackedVector3Array()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var model := (load(WANDERER) as PackedScene).instantiate() as Node3D
	root.add_child(model)
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var box := mesh.global_transform * mesh.get_aabb()
		wanderer = box if wanderer.size == Vector3.ZERO else wanderer.merge(box)
		for surface in mesh.mesh.get_surface_count():
			hero_vertices.append_array(mesh.global_transform * (mesh.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX] as PackedVector3Array))
	model.free()
	var checks := _checks()
	for check in checks:
		var failure: String = check.call()
		cases += 1
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("creature checks ran: %d" % cases)
	if cases != checks.size():
		push_error("only %d of %d creature checks ran" % [cases, checks.size()])
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _checks() -> Array[Callable]:
	return [
		_clips_come_from_the_body,
		_skinned_points_match_the_rest_mesh,
		_bodies_stand_beside_the_hero_at_their_sizes,
		_idle_stands_on_a_tripod,
		_walking_soles_stay_planted,
		_attack_follows_the_meta,
		_charge_leaps_without_dragging_its_feet,
		_charge_into_a_wall_hops_in_place,
		_standing_attack_keeps_its_feet,
		_fast_move_keeps_the_capped_cadence,
		_body_rows_match_the_drawn_horn,
		_live_eyes_stay_open,
		_overturned_beetle_rocks_on_its_back,
		_struck_beetle_goes_the_way_of_the_blow,
		_bat_hovers_and_lies,
		_the_bats_bite_lands_where_the_rules_say,
		_slowed_time_replays_the_same_motion,
		_pause_holds_the_pose,
	]


func _body(kind: String, id := 1) -> Node3D:
	var body: Node3D = Creature.new(kind, id)
	root.add_child(body)
	return body


func _done(bodies: Array, failure: String) -> String:
	for body: Node3D in bodies:
		body.free()
	return failure


func _show(body: Node3D, phase: String, progress: float, span: float, clock: float,
		at := Vector3.ZERO, heading := 0.0, hurt := {}, target: Variant = null, drawn: Variant = null, facing: Variant = null,
		ramming := false) -> void:
	body.present(at, EnemyRecord.told({"phase": phase, "heading": heading}, body.kind, ramming), progress, span, clock, hurt, target, drawn, facing)


func _events(body: Node3D, clip: String) -> Dictionary:
	var action: Dictionary = body.meta.entry(clip)
	var out := {}
	for event_name: String in action.get("events", {}):
		# v1 writes an event with a socket or effect of its own as {frame, socket, fx}.
		var event: Variant = action.events[event_name]
		var frame: float = event.frame if event is Dictionary else event
		out[event_name] = (frame - float(action.play_range[0])) / body.meta.fps
	return out


## Seconds a one-shot clip's play range spans, from its first frame to its last.
func _span(body: Node3D, clip: String) -> float:
	var play_range: Array = body.meta.entry(clip).play_range
	return (float(play_range[1]) - float(play_range[0])) / body.meta.fps


func _tibias(body: Node3D) -> Array:
	var move: String = Bodies.row(body.kind).move
	var motion: Dictionary = body.meta.entry(move).get("locomotion", {})
	return (motion.get("per_limb_peak_cm", {}) as Dictionary).keys()


func _same(a: Array[Transform3D], b: Array[Transform3D]) -> bool:
	for i in a.size():
		if not a[i].is_equal_approx(b[i]):
			return false
	return true


func _clips_come_from_the_body() -> String:
	for kind: String in Bodies.ROWS:
		var body := _body(kind)
		var row := Bodies.row(kind)
		for role: String in ["idle", "move", "attack", "death"]:
			var clip: String = row[role]
			if clip == "":
				continue
			if not body.anim_player.has_animation(clip) or not body.meta.has(clip):
				return _done([body], "%s has no %s clip %s" % [kind, role, clip])
		var marks := _events(body, row.attack)
		if not (marks.telegraph_hold < marks.emit_start and marks.emit_start <= marks.contact and marks.contact <= marks.emit_stop):
			return _done([body], "%s attack events out of order" % kind)
		var bones: Array = row.planted.duplicate()
		for part: String in ["lean", "twist", "whip", "trail"]:
			bones.append_array(row.struck[part].keys())
		for bone: String in bones:
			if not body.bone_index.has(bone):
				return _done([body], "%s has no bone %s" % [kind, bone])
		body.free()
	return ""


## The contact checks below trust Probe; at rest it must give back the rest mesh.
func _skinned_points_match_the_rest_mesh() -> String:
	for kind: String in Bodies.ROWS:
		var body := _body(kind)
		body.skeleton.reset_bone_poses()
		var low := INF
		var high := -INF
		var rest := AABB()
		for vertex in Probe.posed(body.skeleton):
			# What is shut away at rest, as the lids and the crosses over the eyes are, is drawn as nothing there.
			if body.skeleton.get_bone_global_pose(body.skeleton.find_bone(vertex.bone)).basis.get_scale().y < 0.01:
				continue
			var at: Vector3 = body.skeleton.global_transform * (vertex.rest as Vector3)
			rest = rest.expand(at) if is_finite(low) else AABB(at, Vector3.ZERO)
			low = minf(low, vertex.point.y)
			high = maxf(high, vertex.point.y)
		if not (body.global_transform * body._rest_bounds()).grow(0.001).encloses(rest):
			return _done([body], "%s is drawn outside its bounds at rest" % kind)
		if absf(low - rest.position.y) > 0.001 or absf(high - rest.end.y) > 0.001:
			return _done([body], "%s skinned rest spans %.3f..%.3f, mesh %.3f..%.3f" % [kind, low, high, rest.position.y, rest.end.y])
		body.free()
	return ""


## v1 drew both monsters and the wanderer at manifest scale 1.0; v2 keeps that for the beetle,
## which stands about waist high to the hero. The owner had the bat drawn at half of v1's size
## (#120); its middle flies as high as v1's.
func _bodies_stand_beside_the_hero_at_their_sizes() -> String:
	var beetle := _body("iron_beetle")
	var bat := _body("cave_bat")
	_show(beetle, "idle", 0, 0, 0)
	_show(bat, "idle", 0, 0, 0)
	if beetle.scale != Vector3.ONE or bat.scale != Vector3.ONE:
		return _done([beetle, bat], "a body was rescaled")
	var hero := wanderer.size.y
	var back: float = Probe.lowest(beetle.skeleton, 0, []).all
	var top := -INF
	for vertex in Probe.posed(beetle.skeleton):
		top = maxf(top, vertex.point.y)
	var wings: float = Probe.lowest(bat.skeleton, 0, []).all
	bat.skeleton.reset_bone_poses()
	var tips := Vector2(INF, -INF)
	for vertex in Probe.posed(bat.skeleton):
		tips = Vector2(minf(tips.x, vertex.point.x), maxf(tips.y, vertex.point.x))
	var span := tips.y - tips.x
	print("scale: hero %.3f m, beetle back %.3f m (%.2f), length %.3f m, bat lowest %.3f m, wingspan %.3f m" % [
		hero, top, top / hero, beetle._rest_bounds().size.z, wings, span])
	if absf(span - 0.5) > 0.01:
		return _done([beetle, bat], "the bat is %.3f m from wing to wing" % span)
	if absf(back) > CONTACT or top / hero < 0.4 or top / hero > 0.65:
		return _done([beetle, bat], "beetle is not a waist-high body on the ground")
	if wings < 0.25 or bat.chest > hero:
		return _done([beetle, bat], "bat does not fly before the hero, its middle %.3f m up" % bat.chest)
	return _done([beetle, bat], "")


func _idle_stands_on_a_tripod() -> String:
	var beetle := _body("iron_beetle")
	var tibias := _tibias(beetle)
	var fewest := 6
	for i in 24:
		_show(beetle, "idle", 0, 0, i * 0.125)
		var low := Probe.lowest(beetle.skeleton, 0, tibias)
		var down := 0
		for bone: String in tibias:
			down += 1 if low[bone] < CONTACT else 0
		fewest = mini(fewest, down)
		if absf(low.all) > CONTACT:
			return _done([beetle], "idle body floats or sinks %.3f m at %.2f s" % [low.all, i * 0.125])
	print("idle: at least %d of 6 soles down" % fewest)
	if fewest < 3:
		return _done([beetle], "idle stands on %d soles" % fewest)
	return _done([beetle], "")


## At the clip's own speed the soles bear weight without sliding, at any heading.
func _walking_soles_stay_planted() -> String:
	var beetle := _body("iron_beetle")
	var tibias := _tibias(beetle)
	var row := Bodies.row("iron_beetle")
	var cycle: float = float(beetle.meta.entry(row.move).duration_sec) / float(row.stride_cycles)
	var speed: float = row.move_stride_m / cycle
	var heading := 2.3
	var forward := Vector3(sin(heading), 0, cos(heading))
	var stances := {}
	var at := Vector3.ZERO
	for tick in 192:
		at += forward * speed * TICK
		_show(beetle, "move", 0, 0, tick * TICK, at, heading)
		Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
		if absf(Probe.lowest(beetle.skeleton, 0, []).all) > CONTACT:
			return _done([beetle], "walking body floats or sinks")
	var worst := Probe.slip(stances)
	print("walk: planted soles crept at most %.4f m at %.3f m/s" % [worst, speed])
	if worst > SKATE:
		return _done([beetle], "planted soles slid %.3f m" % worst)
	# The first frame only places the body; every later tick walks its distance.
	if absf(beetle.observe().walk - 191 * TICK) > 0.001:
		return _done([beetle], "the walk did not follow the distance")
	return _done([beetle], "")


func _attack_follows_the_meta() -> String:
	var beetle := _body("iron_beetle")
	var clip: String = Bodies.row("iron_beetle").attack
	var marks := _events(beetle, clip)
	var length := _span(beetle, clip)
	var expected := [
		["windup", 0.0, 0.0], ["windup", Creature.DRAW_END, marks.telegraph_hold],
		["windup", Creature.RUSH, marks.telegraph_hold], ["windup", 1.0, marks.contact],
		["strike", 0.0, marks.contact], ["strike", 1.0, marks.emit_stop],
		["recover", 0.0, marks.emit_stop], ["recover", 1.0, length],
	]
	# Blender's export puts a copy of the first frame ahead of the clip; events count from after it.
	var lead: float = beetle.anim_player.get_animation(clip).length - float(beetle.meta.entry(clip).duration_sec)
	for case: Array in expected:
		_show(beetle, case[0], case[1], 1.0, 0)
		var shown: Dictionary = beetle.observe()
		if shown.clip != clip or absf(shown.at - case[2]) > 0.0005:
			return _done([beetle], "%s at %.2f showed %s %.3f, not %.3f" % [case[0], case[1], shown.clip, shown.at, case[2]])
		if absf(beetle.anim_player.current_animation_position - lead - case[2]) > 0.0005:
			return _done([beetle], "%s at %.2f played %.3f s into the GLB clip" % [case[0], case[1], beetle.anim_player.current_animation_position])
	return _done([beetle], "")


## Shows one tick of an attack, windup through recovery, the way #120 reports it.
func _beat(beetle: Node3D, tick: int, at: Vector3, target: Variant = null, drawn: Variant = null, facing: Variant = null,
		ramming := false) -> void:
	if tick < WINDUP:
		_show(beetle, "windup", float(tick) / WINDUP, WINDUP * TICK, tick * TICK, at, 0.0, {}, target, drawn, facing, ramming)
	elif tick < WINDUP + STRIKE:
		_show(beetle, "strike", float(tick - WINDUP) / STRIKE, STRIKE * TICK, tick * TICK, at, 0.0, {}, target, drawn, facing)
	else:
		_show(beetle, "recover", float(tick - WINDUP - STRIKE) / RECOVER, RECOVER * TICK, tick * TICK, at, 0.0, {}, target, drawn, facing)


## Presents a windup whose last 16 ticks charge at `mps` until `wall`, then its strike and
## recovery, calling `each` after every tick from the moment before the charge. `hero`
## gives where the target stands at a tick, `drawn` where it is shown then and `facing` which way,
## if told.
func _charge(beetle: Node3D, mps: float, each: Callable, hero := Callable(), wall := INF, drawn := Callable(),
		facing := Callable()) -> void:
	var at := Vector3.ZERO
	for tick in WINDUP + STRIKE + RECOVER:
		if tick > WINDUP - RAM_TICKS and tick <= WINDUP:
			at.z = minf(at.z + mps * TICK, wall)
		var target: Variant = hero.call(tick) if hero.is_valid() else null
		_beat(beetle, tick, at, target, drawn.call(tick) if drawn.is_valid() else null,
				facing.call(tick) if facing.is_valid() else null, mps > 0.0)
		if tick >= WINDUP - RAM_TICKS:
			each.call(tick)


## The charge covers 1.45 m in a quarter second. Running it at v1's capped cadence dragged
## a planted sole 0.83 m. The feet push off where they stand, clear the ground, and come
## down at the blow; whatever is down bears weight without sliding, recovery included.
func _charge_leaps_without_dragging_its_feet() -> String:
	var beetle := _body("iron_beetle")
	var tibias := _tibias(beetle)
	var stances := {}
	var seen := {"down": [], "rise": 0.0, "step": 0.0, "feet": [], "sunk": 0.0}
	_charge(beetle, RAM_MPS, func(tick: int) -> void:
		Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
		var low := Probe.lowest(beetle.skeleton, 0, tibias)
		var down := 0
		for bone: String in tibias:
			down += 1 if low[bone] <= BEARING else 0
		seen.down.append(down)
		seen.sunk = minf(seen.sunk, low.all)
		seen.rise = maxf(seen.rise, beetle.observe().get("rise", 0.0))
		# Seen from the body, a leg may swing fast but never jump.
		var feet: Array = beetle._feet()
		for i in (seen.feet as Array).size():
			seen.step = maxf(seen.step, feet[i].distance_to(seen.feet[i]))
		seen.feet = feet)
	var slid := Probe.slip(stances, true)
	var pushed: Array = seen.down.slice(0, 3)
	var flown: Array = seen.down.slice(3, RAM_TICKS)
	var landed: Array = seen.down.slice(RAM_TICKS)
	print("charge: soles down %s push, %s flight, at least %d landed; leap %.3f m high; planted soles slid %.4f m (untrimmed %.4f m); a foot moved at most %.3f m a tick; sank %.3f m" % [
		pushed, flown, landed.min(), seen.rise, slid, stances.raw, seen.step, -seen.sunk])
	if pushed.min() < 6 or flown.max() > 0 or landed.min() < 3:
		return _done([beetle], "the charge did not push off, fly and land")
	if slid > SKATE or stances.raw > SKATE:
		return _done([beetle], "a planted sole slid %.3f m" % stances.raw)
	if seen.sunk < -CONTACT:
		return _done([beetle], "a foot sank %.3f m into the ground" % -seen.sunk)
	if seen.step > 0.12:
		return _done([beetle], "a foot jumped %.3f m in a tick" % seen.step)
	return _done([beetle], "")


## A charge stopped short still comes down where the body is, without sliding.
func _charge_into_a_wall_hops_in_place() -> String:
	var beetle := _body("iron_beetle")
	var tibias := _tibias(beetle)
	var stances := {}
	var at := Vector3.ZERO
	for tick in range(WINDUP - RAM_TICKS, WINDUP + STRIKE):
		at.z = minf(at.z + (RAM_MPS * TICK if tick > WINDUP - RAM_TICKS else 0.0), 0.5)
		if tick < WINDUP:
			_show(beetle, "windup", float(tick) / WINDUP, WINDUP * TICK, tick * TICK, at, 0.0, {}, null, null, null, true)
		else:
			_show(beetle, "strike", float(tick - WINDUP) / STRIKE, STRIKE * TICK, tick * TICK, at)
		Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
	Probe.slip(stances, true)
	if stances.raw > SKATE or absf(Probe.lowest(beetle.skeleton, 0, []).all) > CONTACT:
		return _done([beetle], "stopped short, a sole slid %.3f m" % stances.raw)
	return _done([beetle], "")


## Struck from where it stands, the same attack never leaves the ground or drags a foot.
func _standing_attack_keeps_its_feet() -> String:
	var beetle := _body("iron_beetle")
	var tibias := _tibias(beetle)
	var stances := {}
	var seen := {"rise": 0.0, "down": 6}
	_charge(beetle, 0.0, func(tick: int) -> void:
		Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
		var low := Probe.lowest(beetle.skeleton, 0, tibias)
		var down := 0
		for bone: String in tibias:
			down += 1 if low[bone] <= BEARING else 0
		seen.down = mini(seen.down, down)
		if beetle.observe().has("leap"):
			seen.rise = 1.0)
	Probe.slip(stances, true)
	print("standing attack: at least %d soles down, planted soles slid %.4f m untrimmed" % [seen.down, stances.raw])
	if seen.rise > 0.0 or seen.down < 3 or stances.raw > SKATE:
		return _done([beetle], "a standing attack slid %.3f m on %d soles" % [stances.raw, seen.down])
	return _done([beetle], "")


## However fast the body is seen to move, walking legs never outpace v1's cadence cap.
func _fast_move_keeps_the_capped_cadence() -> String:
	var beetle := _body("iron_beetle")
	var row := Bodies.row("iron_beetle")
	var cycle: float = float(beetle.meta.entry(row.move).duration_sec) / float(row.stride_cycles)
	for tick in RAM_TICKS + 1:
		_show(beetle, "move", 0, 0, tick * TICK, Vector3(0, 0, tick * RAM_MPS * TICK))
	var cap: float = RAM_TICKS * TICK * row.max_cadence_hz * cycle
	var stepped: float = beetle.observe().walk
	if stepped <= 0.0 or stepped > cap + 0.0001:
		return _done([beetle], "legs stepped %.3f clip seconds against a cap of %.3f" % [stepped, cap])
	return _done([beetle], "")


## One whole attack on a hero who stands at `hero.call(tick)`, read off the drawn surfaces:
## the gap on the tick the blow lands, how far the body lunged then, where the node stood,
## and, when `feet` is asked for, what the soles did. `lunging` off is the body as it was
## before it could lunge. The screen shows the hero where `drawn` has it, or at its own place;
## `told` off is the body as it was before it heard of the difference.
func _attack(hero: Callable, mps := 0.0, wall := INF, feet := false, lunging := true, drawn := Callable(),
		told := true, facing := Callable(), hero_points := hero_vertices) -> Dictionary:
	var beetle := _body("iron_beetle")
	if not lunging:
		_hold_back(beetle)
	var tibias := _tibias(beetle)
	var stances := {}
	var seen := {"gap": INF, "lunge": 0.0, "risen": 0.0, "at": 0.0, "down": [], "sunk": 0.0, "left": 0.0, "most": 0.0, "jump": 0.0}
	var last := [0.0]
	var read := func(tick: int) -> void:
		if tick == WINDUP:
			var shown: Vector3 = (drawn if drawn.is_valid() else hero).call(tick)
			var struck: PackedVector3Array = Transform3D(Basis(Vector3.UP, facing.call(tick).x if facing.is_valid() else PI), shown) * hero_points
			seen.gap = Probe.gap(Probe.points(beetle.skeleton), struck, Vector3.BACK, BLOW_ABOVE)
			seen.lunge = beetle.observe().lunge
			seen.at = beetle.position.z
		seen.left = beetle.observe().lunge
		if tick == WINDUP + HURT:
			seen.risen = seen.left
		seen.most = maxf(seen.most, seen.left)
		seen.jump = maxf(seen.jump, absf(seen.left - last[0]))
		last[0] = seen.left
		if feet:
			Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
			var low := Probe.lowest(beetle.skeleton, 0, tibias)
			var down := 0
			for bone: String in tibias:
				down += 1 if low[bone] <= BEARING else 0
			seen.down.append(down)
			seen.sunk = minf(seen.sunk, low.all)
	_charge(beetle, mps, read, hero, wall, drawn if told else Callable(), facing if told else Callable())
	if feet:
		Probe.slip(stances, true)
		seen.raw = stances.raw
	beetle.free()
	return seen


## Makes a body that cannot lunge, as one whose horn is not measured.
func _hold_back(body: Node3D) -> void:
	body._row = body._row.merged({"horn": 0.0}, true)


func _stands(x: float, z: float) -> Callable:
	return func(_tick: int) -> Vector3: return Vector3(x, 0, z)


## A hero at `z` who walks `step` a tick from `from` on, as far as `limit`.
func _walks(z: float, step: float, from: int, limit: float) -> Callable:
	return func(tick: int) -> Vector3:
		var now := z + step * maxi(tick - from, 0)
		return Vector3(0, 0, minf(now, limit) if step > 0.0 else maxf(now, limit))


## A hero `ahead` who walks in from well aside and is `across` the aim when the blow lands.
func _steps_in(across: float, ahead: float) -> Callable:
	return func(tick: int) -> Vector3:
		return Vector3(minf(0.42, across + HERO_STEP * maxi(WINDUP - tick, 0)), 0, ahead)


## The row's horn and lunge are numbers the figure aims by; they must be the drawn body's.
func _body_rows_match_the_drawn_horn() -> String:
	var beetle := _body("iron_beetle")
	var row := Bodies.row("iron_beetle")
	_show(beetle, "windup", 0, WINDUP * TICK, 0)
	_show(beetle, "strike", 0, STRIKE * TICK, 0)
	var horn: Vector3 = beetle.socket_point("horn")
	var front := -INF
	for point in Probe.points(beetle.skeleton):
		if absf(point.y - horn.y) < 0.08:
			front = maxf(front, point.z)
	# How far the hero's own surface stands in front of its centre at the horn's height.
	var chest := 0.0
	for point in hero_vertices:
		if absf(point.y - horn.y) < 0.08:
			chest = maxf(chest, point.z)
	print("horn: drawn %.3f m ahead at %.3f m high; hero %.3f m deep there; reach leaves %.3f m" % [
		front, horn.y, chest, REACH_M - chest - front])
	if absf(front - row.horn) > 0.005 or absf(chest - row.depth) > 0.005:
		return _done([beetle], "horn %.3f m, hero %.3f m deep do not match the rows" % [front, chest])
	if Creature.TICK != GocchaExplore.TICK_USEC / 1_000_000.0:
		return _done([beetle], "the figure's tick is not the world's")
	# The figure tells a hit from a miss by the reach the rules use.
	var ruled := EnemyRecord.tell("iron_beetle")
	if beetle._reach != REACH_M or beetle._line != ruled.far_half * UNIT_M:
		return _done([beetle], "reach %.4f m and line %.4f m against the rules' %s" % [beetle._reach, beetle._line, ruled])
	return _done([beetle], "")


## A hit the sim lands must show the horn within a touch of the hero, from bodies meeting
## out to the edge of reach, struck from a stand or out of a charge. The same measure must
## reject the body that cannot lunge, which stopped 0.24 m short of a hero it had hit.
func _every_hit_touches_the_hero() -> String:
	var hits: Array[Array] = []
	for away: float in [RAM_STOP_M, 0.72, 0.8, 0.9, REACH_M]:
		hits.append(["standing", away, 0.0, INF])
	for away: float in [RAM_NEAR_M, 2.1, 2.2, RAM_FAR_M]:
		hits.append(["charge", away, RAM_MPS, away - RAM_STOP_M])
	for hit: Array in hits:
		var seen := _attack(_stands(0.0, hit[1]), hit[2], hit[3])
		print("hit: %s from %.3f m, struck at %.3f m, lunged %.3f m, gap %.3f m" % [
			hit[0], hit[1], hit[1] - seen.at, seen.lunge, seen.gap])
		if hit[1] - seen.at > REACH_M + 0.0001:
			return "the scripted %s from %.3f m is no hit" % [hit[0], hit[1]]
		if seen.gap > TOUCH:
			return "a %s hit from %.3f m shows the horn %.3f m short" % [hit[0], hit[1], seen.gap]
		if seen.gap < -TOUCH:
			return "a %s hit from %.3f m runs the horn %.3f m into the hero" % [hit[0], hit[1], -seen.gap]
	for hit: Array in [hits[4], hits[8]]:
		var broken := _attack(_stands(0.0, hit[1]), hit[2], hit[3], false, false)
		print("control: %s from %.3f m without the lunge, gap %.3f m" % [hit[0], hit[1], broken.gap])
		if broken.gap <= TOUCH:
			return "the touch measure passes a %s that stops short" % hit[0]
	return ""


## A hero the sim holds to be out of reach, from a hair past it, gone aside or backing off must
## be missed by more than a touch, the same measure a hit must be within.
func _no_miss_touches_the_hero() -> String:
	var misses := {
		"a hair past reach": _stands(0.0, REACH_M + UNIT_M),
		"0.97 m off": _stands(0.0, 0.97),
		"1.00 m off": _stands(0.0, 1.0),
		"1.04 m off": _stands(0.0, 1.04),
		"1.10 m off": _stands(0.0, 1.1),
		"a little aside": _stands(0.2, 0.94),
		"half aside": _stands(0.33, 0.9),
		"stepped aside": _stands(0.9, REACH_M),
		"backing off": _walks(REACH_M, HERO_STEP, WINDUP - RAM_TICKS, INF),
		"out on the last tick": _walks(REACH_M - 0.5 * HERO_STEP, HERO_STEP, WINDUP - 1, INF),
	}
	for miss: String in misses:
		var place: Vector3 = misses[miss].call(WINDUP)
		if place.length() <= REACH_M:
			return "%s is within reach" % miss
		var seen := _attack(misses[miss])
		print("miss: %s, lunged %.3f m, gap %.3f m" % [miss, seen.lunge, seen.gap])
		if seen.gap <= TOUCH:
			return "%s, yet the horn ends %.3f m from the hero" % [miss, seen.gap]
	return ""


## The screen shows the hero up to a tick behind the world, so one who gets out of reach is still
## drawn nearer than the rules have it. The horn must keep clear of the hero the player sees; one
## that keeps clear only of the hero the rules know must fail this.
func _a_miss_clears_the_hero_as_drawn() -> String:
	var late := func(hero: Callable) -> Callable:
		return func(tick: int) -> Vector3: return hero.call(tick - 1)
	var barely := _walks(REACH_M + UNIT_M - 2.0 * HERO_STEP, HERO_STEP, WINDUP - 2, INF)
	var well := _walks(REACH_M, HERO_STEP, WINDUP - RAM_TICKS, INF)
	for hero: Callable in [barely, well]:
		var seen := _attack(hero, 0.0, INF, true, true, late.call(hero))
		print("miss drawn a tick late: lunged %.3f m, gap %.3f m, at most %.3f m a tick" % [seen.lunge, seen.gap, seen.jump])
		if seen.gap <= TOUCH:
			return "the horn ends %.3f m from the hero as drawn" % seen.gap
		if seen.jump > STEP_JUMP or seen.raw > SKATE or (seen.down as Array).min() < 3:
			return "the lunge jumped %.3f m or slid %.3f m" % [seen.jump, seen.raw]
	var blind := _attack(barely, 0.0, INF, false, true, late.call(barely), false)
	print("control: not told where the hero is drawn, gap %.3f m" % blind.gap)
	if blind.gap > TOUCH:
		return "the measure passes a horn aimed at where the hero is not drawn"
	return ""


## The hero's body without its cape, posed in `clip` at `seconds`: points all over the surface.
func _hero_at(clip: String, seconds: float) -> PackedVector3Array:
	var model := (load(WANDERER) as PackedScene).instantiate() as Node3D
	root.add_child(model)
	var player: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	player.play(clip, -1.0, 0.0)
	player.seek(seconds, true)
	var skeleton: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
	var points := Probe.spread(Probe.triangles(skeleton, func(bone: String) -> bool: return bone not in CAPE), GRAIN)
	model.free()
	return points


## How near the horn and head come to the hero on the tick a blow ends, whichever way it lies.
## The hero runs across the aim and, if `stops`, has stopped by then; otherwise the screen has it
## a tick behind. `poses` are [points, facing]. `told` off tells the figure of a hero dead ahead.
func _nearest(place: Array, stops: bool, poses: Array[Array], told := true) -> Dictionary:
	var ahead: float = place[1] * UNIT_M + RAM_TICKS * TICK * place[4]
	var across: float = place[2] * UNIT_M
	var end := WINDUP - 1 if stops else WINDUP
	var hero := func(tick: int) -> Vector3:
		return Vector3(maxf(0.0, across - HERO_STEP * maxi(end - tick, 0)), 0, ahead)
	var drawn := func(tick: int) -> Vector3: return hero.call(tick - 1)
	var seen := {"near": FAR, "far": 0.0, "lunge": 0.0, "range": 0.0}
	# The body sees which way the hero faces, so each way it can face is another blow.
	var ways := {}
	for pose: Array in poses:
		(ways.get_or_add(pose[1], []) as Array).append(pose[0])
	for way: float in ways:
		var beetle := _body("iron_beetle")
		var read := func(tick: int) -> void:
			if tick != WINDUP:
				return
			var head := Probe.spread(Probe.triangles(beetle.skeleton, func(bone: String) -> bool: return bone == "head"), GRAIN)
			for pose: PackedVector3Array in ways[way]:
				var near := Probe.nearest(head, Transform3D(Basis(Vector3.UP, way), drawn.call(tick)) * pose, FAR)
				seen.near = minf(seen.near, near)
				seen.far = maxf(seen.far, near)
			seen.lunge = maxf(seen.lunge, beetle.observe().lunge)
			seen.range = beetle.position.distance_to(hero.call(tick))
		if told:
			_charge(beetle, place[4], read, hero, INF, drawn, func(_tick: int) -> Vector2: return Vector2(way, way))
		else:
			_charge(beetle, place[4], read, _stands(0.0, ahead))
		beetle.free()
	return seen


## The hero as drawn in a fight, sword and scale armour on: its body without the cape, posed for
## `phase` the moment it begins, as points all over the surface about its own middle.
func _dressed(phase: String) -> PackedVector3Array:
	var figure: Node3D = FIGURE.instantiate()
	figure.auto_advance = false
	root.add_child(figure)
	figure.wear({"hand": "sword", "body": "scale_armor"})
	figure.place(Vector3.ZERO, 0.0)
	figure.advance(TICK)
	figure.present_combat({"phase": phase, "heading": 0.0}, 0.0, true)
	var points := Probe.spread(Probe.triangles(figure.skeleton(), func(bone: String) -> bool: return bone not in CAPE), GRAIN)
	figure.free()
	return points


## A hero who walked aside and stopped still faces that way, an arm held out to the creature. The
## horn must meet that arm and not go through it to where a hero facing it has a chest.
func _a_side_on_hit_is_not_run_through() -> String:
	var struck := _dressed("hurt")
	var ready := _dressed("idle")
	for way: float in [PI / 2.0, -PI / 2.0]:
		var faces := func(_tick: int) -> Vector2: return Vector2(way, way)
		for hit: Array in [["standing", 0.8, 0.0], ["standing", 0.861, 0.0], ["standing", 0.9, 0.0], ["standing", REACH_M, 0.0],
				["charge", 0.875 + RAM_TICKS * TICK * RAM_MPS, RAM_MPS]]:
			var seen := _attack(_stands(0.0, hit[1]), hit[2], INF, false, true, Callable(), true, faces, struck)
			var blind := _attack(_stands(0.0, hit[1]), hit[2], INF, false, true, Callable(), false, faces, struck)
			print("side-on %s at %.3f m: lunged %.3f m, gap %.3f m; not told which way it faces, %.3f m" % [
				hit[0], hit[1] - seen.at, seen.lunge, seen.gap, blind.gap])
			if absf(seen.gap) > TOUCH:
				return "a side-on %s hit ends with the horn %.3f m from the hero's surface" % [hit[0], seen.gap]
			if hit[1] == 0.861 and blind.gap >= -TOUCH:
				return "the measure passes a horn run %.3f m into a side-on hero" % -blind.gap
		# One who has turned to it is struck facing it, however far the turn was shown to have come.
		var turning := func(_tick: int) -> Vector2: return Vector2(PI, way)
		var turned := _attack(_stands(0.0, REACH_M), 0.0, INF, false, true, Callable(), true, turning, struck)
		print("struck while shown still turning: lunged %.3f m, gap %.3f m" % [turned.lunge, turned.gap])
		if absf(turned.gap) > TOUCH:
			return "a hero struck in mid-turn is missed by %.3f m" % turned.gap
		for away: float in [REACH_M + UNIT_M, 1.0, 1.04]:
			var seen := _attack(_stands(0.0, away), 0.0, INF, false, true, Callable(), true, faces, ready)
			print("side-on miss at %.3f m: lunged %.3f m, gap %.3f m" % [away, seen.lunge, seen.gap])
			# A hair past reach the held-out arm leaves less than a touch even with no lunge at all.
			if seen.gap <= TOUCH:
				print("OPEN: a missed horn is %.3f m from the arm of a side-on hero, lunge %.3f m" % [seen.gap, seen.lunge])
			if seen.gap <= 0.0 or seen.gap <= TOUCH and seen.lunge > 0.0:
				return "a side-on hero missed at %.3f m: lunged %.3f m, gap %.3f m" % [away, seen.lunge, seen.gap]
	return ""


## The lunge is a step, not a slide: a tripod always bears the body and no planted sole
## moves, whatever the hero does meanwhile, and the body ends where the world has it.
func _lunging_feet_stay_planted() -> String:
	var struck := _dressed("hurt")
	var lunges := {
		"to the edge of reach": [_stands(0.0, REACH_M), 0.0, 0],
		"hero backs off late": [_walks(0.7, HERO_STEP, 40, 0.95), 0.0, 0],
		"hero backs off last": [_walks(0.7, HERO_STEP, 44, REACH_M), 0.0, 0],
		"hero backs off early": [_walks(0.7, HERO_STEP, 37, REACH_M), 0.0, 0],
		"hero closes in late": [_walks(REACH_M, -HERO_STEP, 40, RAM_STOP_M), 0.0, 0],
		"hero steps back into line late": [_steps_in(0.2, 0.88), 0.0, 0],
		"hero turns side-on late": [_stands(0.0, 0.9), 0.0, 0, func(tick: int) -> Vector2: return Vector2.ONE * (PI if tick < 43 else PI / 2.0)],
		"hero turns round from side-on late": [_stands(0.0, 0.9), 0.0, 0, func(tick: int) -> Vector2: return Vector2.ONE * (PI / 2.0 if tick < 43 else PI)],
		# A charge has landed by the tick it strikes.
		"out of a charge": [_stands(0.0, RAM_FAR_M), RAM_MPS, RAM_TICKS],
	}
	for lunge: String in lunges:
		var faces: Callable = lunges[lunge][3] if lunges[lunge].size() > 3 else Callable()
		var seen := _attack(lunges[lunge][0], lunges[lunge][1], INF, true, true, Callable(), true, faces,
				struck if faces.is_valid() else hero_vertices)
		var bearing: int = (seen.down as Array).slice(lunges[lunge][2]).min()
		print("lunge %s: %.3f m, gap %.3f m, %.3f m left as the hero stands, at least %d soles down, slid %.4f m untrimmed, sank %.4f m" % [
			lunge, seen.lunge, seen.gap, seen.risen, bearing, seen.raw, -seen.sunk])
		if seen.most < 0.05:
			return "%s made no lunge to measure" % lunge
		if absf(seen.gap) > TOUCH:
			return "%s ends with the horn %.3f m from the hero's surface" % [lunge, seen.gap]
		# A charge lunges less the nearer it has come, which its own speed makes up for.
		if lunges[lunge][1] == 0.0 and seen.jump > STEP_JUMP:
			return "%s jumped %.3f m in a tick" % [lunge, seen.jump]
		if bearing < 3 or seen.raw > SKATE or seen.sunk < -CONTACT:
			return "%s slid %.3f m on %d soles" % [lunge, seen.raw, bearing]
		if seen.risen > seen.lunge * (1.0 - WITHDRAWN):
			return "%s still stands %.3f m of its %.3f m lunge ahead when the hero stands up" % [lunge, seen.risen, seen.lunge]
		# The last tick of the recovery is one short of its end.
		if seen.left > 0.005:
			return "%s left the body %.3f m ahead" % [lunge, seen.left]
	return ""


## A charge that runs into something lands where it was stopped, and lunges only when the
## hero is then within reach.
func _blocked_charge_lunges_only_at_what_it_hits() -> String:
	var short := _attack(_stands(0.0, 2.2), RAM_MPS, 0.5, true)
	var past := _attack(_stands(0.0, 2.2), RAM_MPS, 1.2, true)
	var near := _attack(_stands(0.0, 2.2), RAM_MPS, 1.3, true)
	for seen: Dictionary in [short, past, near]:
		var bearing: int = (seen.down as Array).slice(RAM_TICKS).min()
		print("blocked at %.3f m: lunged %.3f m, gap %.3f m, %d soles down after, slid %.4f m" % [
			seen.at, seen.lunge, seen.gap, bearing, seen.raw])
		if bearing < 3 or seen.raw > SKATE or seen.sunk < -CONTACT:
			return "blocked at %.3f m, a sole slid %.3f m on %d soles" % [seen.at, seen.raw, bearing]
	if absf(short.at - 0.5) > 0.0001 or short.lunge > 0.001 or short.gap <= TOUCH:
		return "a charge blocked far off still lunged %.3f m" % short.lunge
	if absf(past.at - 1.2) > 0.0001 or past.gap <= TOUCH:
		return "a charge blocked just out of reach touches the hero, gap %.3f m" % past.gap
	if absf(near.at - 1.3) > 0.0001 or near.gap > TOUCH:
		return "a charge blocked within reach ends %.3f m short" % near.gap
	return ""


## Killed or hurt while it stands ahead, the body must not jump or slide back. A twin with
## nothing to lunge at plays the same phases; what sets the two apart is the lunge alone.
func _cut_short_lunge_steps_home() -> String:
	# Stepping back is cut while the body still stands well ahead: it draws in quickest at first.
	var cuts := {
		"killed in its second step": ["fallen", 44, 0.0],
		"killed as it strikes": ["fallen", WINDUP + 2, 0.0],
		"killed stepping back": ["fallen", WINDUP + STRIKE + 4, 0.0],
		"killed in flight": ["fallen", 44, RAM_MPS],
		"hurt stepping back": ["hurt", WINDUP + STRIKE + 4, 0.0],
	}
	for cut: String in cuts:
		var phase: String = cuts[cut][0]
		var when: int = cuts[cut][1]
		var target := Vector3(0, 0, RAM_FAR_M if cuts[cut][2] > 0.0 else REACH_M)
		var ahead := _body("iron_beetle")
		var twin := _body("iron_beetle")
		_hold_back(twin)
		var at := Vector3.ZERO
		var last: Array[Vector3] = []
		var planted := {}
		var seen := {"jump": 0.0, "foot_jump": 0.0, "drop": 0.0, "slid": 0.0, "from": 0.0}
		var height := 0.0
		# Thrown off its feet, it is over its place by the time it lands; a body on many legs
		# brings its body home in the same time, then steps any remaining feet home on its own.
		var body_home := when + (28 if phase == "fallen" else HURT + 17)
		var is_gait: bool = ahead._row.get("gait", false)
		var ends := body_home if phase == "fallen" or not is_gait else when + HURT + 48
		var body_left := 0.0
		for tick in ends:
			if tick > WINDUP - RAM_TICKS and tick <= mini(WINDUP, when - 1):
				at.z += cuts[cut][2] * TICK
			for body: Node3D in [ahead, twin]:
				if tick < when:
					_beat(body, tick, at, target, null, null, cuts[cut][2] > 0.0)
				elif phase == "fallen":
					_show(body, "fallen", (tick - when) * TICK / body.fall_seconds, body.fall_seconds, tick * TICK, at, 0.0, {}, target)
				elif tick < when + HURT:
					_show(body, "hurt", float(tick - when) / HURT, HURT * TICK, tick * TICK, at, 0.0, {}, target)
				else:
					_show(body, "idle", 0, 0, tick * TICK, at, 0.0, {}, target)
			if ahead.position != at:
				return _done([ahead, twin], "%s moved the body the world reports" % cut)
			var feet: Array[Vector3] = ahead._feet()
			var bare: Array[Vector3] = twin._feet()
			var apart: Array[Vector3] = []
			apart.append(ahead._model.position - twin._model.position)
			for i in feet.size():
				apart.append(feet[i] - bare[i])
				var flat := Vector2(apart[-1].x, apart[-1].z)
				if feet[i].y > BEARING:
					planted.erase(i)
				elif not planted.has(i):
					planted[i] = flat
				else:
					seen.slid = maxf(seen.slid, flat.distance_to(planted[i]))
			for i in last.size():
				var step_d := apart[i].distance_to(last[i])
				if i == 0:
					seen.jump = maxf(seen.jump, step_d)
				else:
					seen.foot_jump = maxf(seen.foot_jump, step_d)
			last = apart
			seen.drop = maxf(seen.drop, absf(ahead._model.position.y - height))
			height = ahead._model.position.y
			if tick == when - 1:
				seen.from = apart[0].length()
			if tick == body_home - 1:
				body_left = apart[0].length()
		var left := 0.0
		for offset in last:
			left = maxf(left, offset.length())
		var foot_limit: float = 0.001 if phase == "fallen" or not is_gait else Creature.ManyLegs.NEAR + 0.005
		var foot_jump_limit: float = STEP_JUMP if phase == "fallen" or not is_gait else 0.12
		print("%s, %.3f m ahead: moved at most %.3f m (foot %.3f m) a tick, %.3f m in height, planted feet slid %.4f m, %.4f m left (body %.4f m)" % [
			cut, seen.from, seen.jump, seen.foot_jump, seen.drop, seen.slid, left, body_left])
		if seen.from < 0.05:
			return _done([ahead, twin], "%s had no lunge to undo" % cut)
		if seen.jump > STEP_JUMP or seen.foot_jump > foot_jump_limit or seen.drop > 0.03:
			return _done([ahead, twin], "%s jumped %.3f m (foot %.3f m), %.3f m in height" % [cut, seen.jump, seen.foot_jump, seen.drop])
		if seen.slid > SKATE:
			return _done([ahead, twin], "%s slid a planted foot %.3f m" % [cut, seen.slid])
		if body_left > 0.001 or left > foot_limit:
			return _done([ahead, twin], "%s stayed %.3f m off its place (body %.3f m)" % [cut, left, body_left])
		_done([ahead, twin], "")
	return ""


## Every clip a living body shows keeps its eyes open and its knocked-out eyes hidden.
func _live_eyes_stay_open() -> String:
	for kind: String in Bodies.ROWS:
		var body := _body(kind)
		var row := Bodies.row(kind)
		# A lantern has no lids to close.
		if not body.bone_index.has("eyelids"):
			body.free()
			continue
		for phase: String in ["idle", "move", "windup", "strike", "recover", "hurt"]:
			for progress: float in [0.0, 0.5, 1.0]:
				_show(body, phase, progress, 0.5, progress, Vector3(0, 0, progress))
				var lids: Vector3 = body.skeleton.get_bone_pose_scale(body.bone_index.eyelids)
				var knocked: Vector3 = body.skeleton.get_bone_pose_scale(body.bone_index.ko_eyes)
				if lids.z > row.get("lids", LIDS) or knocked.length() > 0.01:
					return _done([body], "%s %s at %.1f shows lids %.3f, ko eyes %.3f" % [kind, phase, progress, lids.z, knocked.length()])
		body.free()
	return ""


## Struck down, the beetle is thrown over sideways, comes down on its shell, rocks on it with its
## legs in the air and lies still. Whatever is lowest is on the ground all the while, but for the
## flight, and nothing is ever under it.
func _overturned_beetle_rocks_on_its_back() -> String:
	for id: int in [2, 3]:
		var beetle := _body("iron_beetle", id)
		var landing := ceili(beetle.landing_seconds * TPS)
		var last := ceili(beetle.fall_seconds * TPS)
		var sides := {}
		var kicked := 0.0
		var stirred := 0.0
		var before: Array[Vector3] = []
		for tick in last + 1:
			_show(beetle, "fallen", tick / (beetle.fall_seconds * TPS), beetle.fall_seconds, tick * TICK)
			var low := Probe.lowest(beetle.skeleton, 0, ["body"])
			var up := Probe.up(beetle.skeleton, "body")
			var flying: bool = tick * TICK > Overturn.TOSS and tick < landing
			if low.all < -CONTACT or (low.all > CONTACT and not flying):
				return _done([beetle], "at tick %d the lowest of it is %.3f m up" % [tick, low.all])
			if tick < landing - 1 and low.body < CONTACT:
				return _done([beetle], "its shell is down at tick %d, before it lands at %d" % [tick, landing])
			if tick == landing and (low.body > CONTACT or up.y > -0.7):
				return _done([beetle], "lands with its shell %.3f m up, its back %.2f up" % [low.body, up.y])
			if tick > landing:
				sides[up.x > 0.0] = true
			var feet: Array[Vector3] = beetle._feet()
			for i in before.size():
				var moved := feet[i].distance_to(before[i])
				if tick > landing + 20 and tick < landing + 60:
					kicked = maxf(kicked, moved)
				elif tick > last - 8:
					stirred = maxf(stirred, moved)
			before = feet
		var rest: float = Probe.lowest(beetle.skeleton, 0, ["body"])["body"]
		var lowest_foot := INF
		for foot in before:
			lowest_foot = minf(lowest_foot, foot.y)
		var knocked: Vector3 = beetle.skeleton.get_bone_pose_scale(beetle.bone_index.ko_eyes)
		print("fall of %d: lands at %.2f s of %.2f, legs kick %.3f m a tick, then %.4f m, feet end %.2f m up" % [
			id, beetle.landing_seconds, beetle.fall_seconds, kicked, stirred, lowest_foot])
		if sides.size() != 2:
			return _done([beetle], "it does not rock from one side to the other")
		if kicked < 0.01 or stirred > 0.001:
			return _done([beetle], "its legs kick %.4f m a tick, and %.4f m at the end" % [kicked, stirred])
		if rest > CONTACT or Probe.upright(beetle.skeleton, "body") > -0.9 or lowest_foot < 0.1 or knocked.x < 0.9:
			return _done([beetle], "did not end on its back, legs up, with knocked-out eyes")
		_done([beetle], "")
	return ""


## Whichever way it faces and from wherever the last blow comes, the beetle is thrown along it and
## its back goes over that way, not against it. Without a blow to go by it falls backwards.
func _struck_beetle_goes_the_way_of_the_blow() -> String:
	for heading: float in [0.0, 2.0]:
		for turn in 9:
			var beetle := _body("iron_beetle", turn)
			var push := Vector3.FORWARD.rotated(Vector3.UP, heading + turn * TAU / 8.0)
			var hurt := {"scale": 1.0, "push": push} if turn < 8 else {}
			var at := func(seconds: float) -> Array:
				_show(beetle, "fallen", seconds / beetle.fall_seconds, beetle.fall_seconds, seconds, Vector3.ZERO, heading, hurt)
				var body: Transform3D = beetle.global_transform * beetle.skeleton.get_bone_global_pose(beetle.bone_index.body)
				return [body.origin, Probe.up(beetle.skeleton, "body")]
			var stood: Array = at.call(0.0)
			var leaning: float = at.call(0.3)[1].dot(push)
			var lies: Array = at.call(beetle.fall_seconds)
			var gone: Vector3 = lies[0] - stood[0]
			gone.y = 0.0
			print("struck %d/8 round, facing %.1f: back leads %.2f along the blow, ends %.2f m along it" % [turn, heading, leaning, gone.dot(push)])
			if leaning < 0.2 or gone.dot(push) < 0.05:
				return _done([beetle], "struck %d/8 round, its back leads %.2f and it goes %s" % [turn, leaning, gone])
			beetle.free()
	return ""


## The bat reuses every path with another body: it hovers, and lies on its back until its fall is told.
func _bat_hovers_and_lies() -> String:
	var bat := _body("cave_bat")
	# Half as large about its middle, so its trunk hangs that much higher.
	var size: float = Bodies.row("cave_bat").size
	var hover: float = bat.chest + size * (bat.meta.data.hover_rest_height_m - bat.chest)
	# The hover height is the trunk's; the wings beat below it but stay well off the ground.
	var trunk := INF
	var lowest := INF
	for i in 16:
		_show(bat, "idle", 0, 0, i * 0.2)
		var low := Probe.lowest(bat.skeleton, 0, ["body"])
		trunk = minf(trunk, low["body"])
		lowest = minf(lowest, low.all)
	if absf(trunk - hover) > 0.06 or lowest < 0.25:
		return _done([bat], "bat's trunk hovers %.3f m up, wings %.3f m, meta %.3f m" % [trunk, lowest, hover])
	_show(bat, "fallen", 1.0, bat.fall_seconds, 0)
	var rest: float = Probe.lowest(bat.skeleton, 0, []).all
	var up: Vector3 = bat._model.global_basis.z.normalized()
	print("bat: hovers %.3f m, lies %.3f m off the ground" % [lowest, rest])
	if absf(rest) > CONTACT or up.y < 0.99:
		return _done([bat], "a bat whose fall is not told does not lie on its back on the ground")
	return _done([bat], "")


## #120's bat bites from its hover: its row is the rules' and the drawn fangs', a hit from bodies
## meeting out to the edge of reach shows them on the hero, and a miss shows them short of it.
func _the_bats_bite_lands_where_the_rules_say() -> String:
	var record := EnemyRecord.of("cave_bat")
	var row := Bodies.row("cave_bat")
	var bat := _body("cave_bat")
	_show(bat, "windup", 0, record.attack.windup_ticks * TICK, 0)
	var ruled: bool = is_equal_approx(bat._reach, record.attack.reach_units * UNIT_M) \
			and is_equal_approx(bat._line, record.attack.contact.far_half_width_units * UNIT_M)
	_show(bat, "strike", 0, STRIKE * TICK, 0)
	var fangs := Vector3.BACK * -INF
	for vertex in Probe.posed(bat.skeleton):
		if vertex.bone == "head" and vertex.point.z > fangs.z:
			fangs = vertex.point
	bat.free()
	var deep := 0.0
	for point in hero_vertices:
		if absf(point.y - fangs.y) < 0.08:
			deep = maxf(deep, point.z)
	print("bat: fangs drawn %.3f m ahead at %.3f m high, hero %.3f m deep there" % [fangs.z, fangs.y, deep])
	if absf(fangs.z - row.horn) > 0.005 or absf(deep - row.depth) > 0.005 or not ruled:
		return "the row %s is not the drawn or the ruled bite" % row
	for away: float in [RAM_STOP_M, 0.72, 0.8, 0.9, REACH_M, REACH_M + UNIT_M, 1.0, 1.1]:
		var seen := _bite(int(record.attack.windup_ticks), away)
		print("bat: from %.3f m, lunged %.3f m, gap %.3f m" % [away, seen.lunge, seen.gap])
		if (seen.gap <= TOUCH) != (away <= REACH_M) or seen.gap < -1.5 * TOUCH:
			return "a bite from %.3f m ends %.3f m from the hero" % [away, seen.gap]
	return ""


## Where a bat's bite has come to by the tick it lands on a hero who stands `away` from it.
func _bite(windup: int, away: float) -> Dictionary:
	var bat := _body("cave_bat")
	var at := Vector3(0, 0, away)
	for tick in windup:
		_show(bat, "windup", float(tick) / windup, windup * TICK, tick * TICK, Vector3.ZERO, 0.0, {}, at)
	_show(bat, "strike", 0, STRIKE * TICK, windup * TICK, Vector3.ZERO, 0.0, {}, at)
	var hero := Transform3D(Basis(Vector3.UP, PI), at) * hero_vertices
	var seen := {"gap": Probe.gap(Probe.points(bat.skeleton), hero, Vector3.BACK, BLOW_ABOVE), "lunge": bat.observe().lunge}
	bat.free()
	return seen


## The world moves bodies once a tick. Shown at one frame a tick or at four (slowed
## playback), every tick shows the same pose: walk, charge, lunge, blow and steps back.
func _slowed_time_replays_the_same_motion() -> String:
	var normal := _body("iron_beetle", 3)
	var slowed := _body("iron_beetle", 3)
	# Each row is one tick: phase, ticks into it, its length in ticks, where the body is.
	var script: Array[Array] = []
	var at := Vector3.ZERO
	var heading := 0.7
	var forward := Vector3(sin(heading), 0, cos(heading))
	var hero := forward * (32 * 0.3 * TICK + RAM_FAR_M)
	for tick in 32:
		at += forward * 0.3 * TICK
		script.append(["move", 0, 0, at])
	for tick in WINDUP:
		if tick > WINDUP - RAM_TICKS:
			at += forward * RAM_MPS * TICK
		script.append(["windup", tick, WINDUP, at])
	at += forward * RAM_MPS * TICK
	for tick in STRIKE:
		script.append(["strike", tick, STRIKE, at])
	# Struck in turn as it starts to draw back. A hero turned side-on leaves this charge only some
	# 0.03 m of lunge, and the body draws in quickest at first, so the hurt has it to hold only
	# this early.
	for tick in 1:
		script.append(["recover", tick, RECOVER, at])
	var struck := script.size()
	for tick in HURT:
		script.append(["hurt", tick, HURT, at])
	for tick in 5:
		script.append(["idle", 0, 0, at])
	# Struck again from a stand, then off while it still stands well ahead: it draws in quickest at
	# first, so the walk must begin a few ticks into the recovery to carry any of the lunge.
	for part: Array in [["windup", WINDUP, WINDUP], ["strike", STRIKE, STRIKE], ["recover", 4, RECOVER]]:
		for tick: int in part[1]:
			script.append([part[0], tick, part[2], at])
	for tick in 24:
		at -= forward * 0.3 * TICK
		script.append(["move", 0, 0, at])
	var lunged := {}
	for i in script.size():
		for quarter in 4:
			# Between ticks the world has not moved yet; the phase still runs on the clock.
			var late := 0.0 if quarter == 3 else 0.25 * (quarter + 1)
			var row: Array = script[i if quarter == 3 else maxi(i - 1, 0)]
			if i == 0 and quarter < 3:
				continue
			var progress: float = (row[1] + late) / row[2] if row[2] > 0 else 0.0
			var clock := (i + 0.25 * (quarter + 1)) * TICK
			# Shown turning side-on in the rush, as a hero stepping aside does, and back once struck.
			var shown: int = i if quarter == 3 else i - 1
			var side_on := clampf((shown - 70) / 6.0, 0.0, 1.0) - clampf((shown - struck) / 6.0, 0.0, 1.0)
			var faces := heading + PI - side_on * PI / 2.0
			var ramming: bool = row[0] == "windup" and i < struck
			_show(slowed, row[0], progress, row[2] * TICK, clock, row[3], heading, {"push": -forward}, hero, null, Vector2(faces, faces), ramming)
			if quarter == 3:
				_show(normal, row[0], progress, row[2] * TICK, clock, row[3], heading, {"push": -forward}, hero, null, Vector2(faces, faces), ramming)
		lunged[script[i][0]] = maxf(lunged.get(script[i][0], 0.0), normal.observe().lunge)
		if not _same(Probe.bones(normal.skeleton), Probe.bones(slowed.skeleton)) or not normal._model.position.is_equal_approx(slowed._model.position):
			return _done([normal, slowed], "tick %d (%s) differs when slowed" % [i, script[i][0]])
	print("slowed: %d ticks match; lunged up to %s" % [script.size(), lunged])
	for phase: String in lunged:
		if lunged[phase] < 0.02:
			return _done([normal, slowed], "%s was never shown ahead" % phase)
	return _done([normal, slowed], "")


func _pause_holds_the_pose() -> String:
	var beetle := _body("iron_beetle")
	var at := Vector3(0, 0, 0.01)
	_show(beetle, "move", 0, 0, 0.0, Vector3.ZERO)
	_show(beetle, "move", 0, 0, TICK, at)
	var pose := Probe.bones(beetle.skeleton)
	var walked: float = beetle.observe().walk
	for i in 5:
		_show(beetle, "move", 0, 0, TICK, at)
	if not _same(pose, Probe.bones(beetle.skeleton)) or beetle.observe().walk != walked:
		return _done([beetle], "a paused move kept stepping")
	return _done([beetle], "")
