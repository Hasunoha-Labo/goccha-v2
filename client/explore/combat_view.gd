extends Node3D
## A projection of this observer's current sight and the port's one-shot events,
## shown through bodies, effects and sound only; never words over the field.
## Never consult remembered items, infer contact from range, or replay a sound on seek.
const Bodies := preload("res://actor/creature_bodies.gd")
const Creature := preload("res://actor/creature_figure.gd")
const Wildlife := preload("res://wildlife/wildlife.gd")
const AnimalFigure := preload("res://wildlife/animal_figure.gd")
const Effects := preload("res://explore/combat_effects.gd")
const CombatAudio := preload("res://actor/combat_audio.gd")
const Blow := preload("res://actor/fall_blow.gd")
const Fall := preload("res://actor/fall_body.gd")
const FallGround := preload("res://actor/fall_ground.gd")
const FallRun := preload("res://actor/fall_run.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const StruckPieces := preload("res://explore/struck_pieces.gd")
const ItemLook := preload("res://explore/item_look.gd")
const MaterialLooks := preload("res://explore/material_looks.gd")
const WorldPort := preload("res://explore/world_port.gd")
const FALL_SECONDS := 0.65
const PHASES: Array[String] = ["idle", "move", "windup", "strike", "recover", "hurt", "fallen"]
const CUES: Array[String] = ["windup", "swing", "hit", "miss", "block", "hurt", "fall"]
## v1 hit_feel.gd hitstop by tier: a deflection (GLANCE) does not stop, a hit that came through whole
## (STANDARD) stops briefly, a kill stops longest. Only the poses hold; the
## observed clock, the world and its commands never wait.
const HOLDS := {"hurt": 0.035, "kill": 0.095}
## The sway left of a blow that hardly came through what the body wears or is.
const LEAST_SWAY := 0.2
## Where a blow lands on the hero, above its feet; a creature's body says where on it.
const HERO_CHEST := 0.95
## How far the hero's middle stands from its near side, and the lowest a blow fells it [m].
const HERO_GIRTH := 0.15
const HERO_LOW := 0.76
## How far the hero reaches to either side when lying [m].
const HERO_BREADTH := 0.42
## How long after a body has landed its dust still rises, for one seen only then [s].
const DUST_LATE := 0.3
## From how far off nothing of a fight is heard any more [m].
const SILENT := 32.0

## The land the character knows (land_view.gd), which falling bodies meet; with none, they fall
## on open level ground.
var land: Node3D
## The cells that chests the character knows of fill: nobody walks there and no body falls there.
var _chests: Dictionary[Vector2i, bool] = {}

var creatures: Dictionary[int, Node3D] = {}
var effects := Effects.new()
var _visible := {}
var _inbox: Array[Dictionary] = []
var _holds := {}
## Which way the blow that began its phase drove each creature: {tick, push}.
var _driven := {}
## The blows each body still gives way to.
var _struck: Dictionary[int, StruckSway] = {}
## Per body felled in sight or found lying: {tick, run, start, dusted}. `start` is the clock its
## fall began at, or null when nobody saw it. Kept while the body is out of sight, so that it
## lies the same when seen again.
var _falls := {}
## Where the world has each visible body, on its ground.
var _points := {}
var _previous := -1
var _fall_ticks := 1.0
var _tps := 64.0
var _clock := 0.0
## Within what the player notices everything [m].
var _near := INF
var _context := []
var _tick := -1
var _reset := false
var _warned := false
var _terrain: Node3D
var _player: Node3D
## What a blow knocks off each material and substance (WorldPort.sheds).
var _sheds := {}
## The colours of what comes off each creature's own body, kept from when it was made.
var _shades: Dictionary[int, Array] = {}


func _init() -> void:
	effects.name = "Effects"
	add_child(effects)
	effects.pieces.ground = func(point: Vector3) -> Vector3: return _stand(point, point)


## Floors replace terrain, loading replaces the port. An observer change
## invalidates even handles reused at the same tick and the same position.
func begin(port: RefCounted, terrain: Node3D, sounds: Node) -> bool:
	var state: Dictionary = port.snapshot
	var context := [port.get_instance_id(), terrain.get_instance_id(),
		state.get("floor"), state.get("observer_id"), port.objects.get("observer_id")]
	_reset = context != _context or state.tick < _tick
	if _reset:
		_clear_absent({})
		_driven.clear()
		_struck.clear()
		_drop_falls()
		_visible.clear()
		_inbox.clear()
		effects.clear()
		sounds.retain_combat_sources({})
		_context = context
		_warned = false
		# Not at the first blow, which must not wait for a file.
		if _sheds.is_empty():
			_sheds = WorldPort.sheds()
	_previous = _tick
	_tick = state.tick
	_near = port.near_metres()
	_tps = port.ticks_per_second()
	_fall_ticks = FALL_SECONDS * _tps
	return _reset


## A worker may still be at a fall when the floor or the whole scene goes.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_drop_falls()


func _drop_falls() -> void:
	for id: int in _falls:
		_falls[id].run.stop()
	_falls.clear()


func _clear_absent(current: Dictionary) -> void:
	for id: int in _visible:
		if current.has(id):
			continue
		if creatures.has(id):
			creatures[id].free()
			creatures.erase(id)
			_shades.erase(id)
		effects.forget(id)
		# The blow is kept: a body felled by it lies where it drove it when seen again.
		_holds.erase(id)


## A port without combat (older worlds, main before #120) has no `combatants`
## key and shows nothing. A present but malformed row is refused, not guessed at.
func _rows(port: RefCounted) -> Array:
	var rows: Variant = port.objects.get("combatants")
	if rows == null:
		return []
	if rows is Array:
		return rows
	_refuse("combatants is not an array")
	return []


static func problem(row: Variant) -> String:
	if not row is Dictionary:
		return "row is not a dictionary"
	var id: Variant = row.get("observed_id")
	var kind: Variant = row.get("kind")
	if typeof(id) != TYPE_INT or id < 0:
		return "invalid observed_id"
	if typeof(kind) != TYPE_STRING or not (kind == "player" or Bodies.has(kind) or not Wildlife.kind(kind).is_empty()) or (id == 0) != (kind == "player"):
		return "invalid kind for observed_id"
	if typeof(row.get("position")) != TYPE_VECTOR2I:
		return "invalid position"
	if row.has("velocity"):
		var vel: Variant = row.get("velocity")
		if typeof(vel) != TYPE_VECTOR2 or not vel.is_finite():
			return "invalid velocity"
	var heading: Variant = row.get("heading")
	if not typeof(heading) in [TYPE_FLOAT, TYPE_INT] or not is_finite(heading):
		return "invalid heading"
	if row.has("act"):
		var act: Variant = row.get("act")
		if typeof(act) != TYPE_STRING or not act in ["", "feeding", "looking"]:
			return "invalid act"
	if typeof(row.get("phase")) != TYPE_STRING or not row.phase in PHASES:
		return "invalid phase"
	var start: Variant = row.get("phase_start_tick")
	var end: Variant = row.get("phase_end_tick")
	if typeof(start) != TYPE_INT or typeof(end) != TYPE_INT or start < 0 or (end != 0 and end < start):
		return "invalid phase ticks"
	if typeof(row.get("weapon")) != TYPE_STRING or typeof(row.get("armor")) != TYPE_STRING:
		return "invalid appearance"
	if row.has("tell"):
		for length: String in ["reach", "far_half", "rush_ticks"]:
			if not row.tell is Dictionary or typeof(row.tell.get(length)) != TYPE_INT:
				return "invalid tell"
		if row.tell.rush_ticks < 0:
			return "invalid tell"
	return ""


func _refuse(reason: String) -> void:
	if not _warned:
		push_warning("combat view refused a combatant observation: " + reason)
		_warned = true


## Returns true when the observed action owns the player pose this frame. `heading` is how far the
## player has turned by `clock`, which the newest row may be ahead of.
func refresh(port: RefCounted, terrain: Node3D, player: Node3D, sounds: Node, clock: float, heading: Variant = null, real_delta := 0.0) -> bool:
	_terrain = terrain
	_player = player
	_clock = clock
	_chests.clear()
	for chest: Dictionary in port.objects.get("chests", []).filter(func(row: Dictionary) -> bool: return row.blocks):
		var at: Vector3 = port.point(chest.position, 0)
		_chests[Vector2i(floori(at.x), floori(at.z))] = true
	var current := {}
	var hero := {}
	var struck := _hero_row(port)
	var target: Variant = null if struck.is_empty() else port.point(struck.position, 0)
	# The figure turns after the world's heading, but a blow shows it there at once.
	var facing: Variant = null
	if target != null and player.has_method("body"):
		facing = Vector2(struck.heading, player.body().global_rotation.y)
	for row: Variant in _rows(port):
		var reason := problem(row)
		if reason != "":
			_refuse(reason)
			continue
		if not row.get("visible", true):
			continue
		var id: int = row.observed_id
		# A hold or push belongs to the phase that began at its contact tick.
		for state: Dictionary in [_holds, _driven]:
			if state.has(id) and state[id].tick < row.phase_start_tick:
				state.erase(id)
		var point: Vector3 = port.point(row.position, 0)
		if id == 0:
			hero = row
			current[id] = row
			_points[id] = _stand(point, point)
			continue
		point = _stand(point, Vector3.INF)
		if not point.is_finite():
			continue
		if creatures.has(id) and creatures[id].kind != row.kind:
			creatures[id].free()
			creatures.erase(id)
		if not creatures.has(id):
			var made: Node3D = Creature.new(row.kind, id) if Bodies.has(row.kind) else AnimalFigure.new(row.kind, id)
			add_child(made)
			creatures[id] = made
			_shades[id] = StruckPieces.shades_of(made)
		var creature := creatures[id]
		_points[id] = point
		var progress := _progress(id, row, clock)
		var hurt := _hurt_of(id, row)
		if creature.falls_limp():
			var fall := _fall_of(id, row, port)
			if fall.is_empty() and row.phase == "fallen":
				_fell(id, row, null, Blow.unseen(row.heading, creature.girth, creature.chest))
				fall = _fall_of(id, row, port)
			hurt = hurt.merged({"fall": fall})
		creature.struck = _struck_of(id, row)
		if creature.has_method("observe_tick"):
			creature.observe_tick(_tick, point, row.heading, clock)
		creature.present(point, row, progress, _span(id, row) / _tps, clock / _tps, hurt, target, player.position, facing)
		current[id] = row
	_clear_absent(current)
	_visible = current
	sounds.retain_combat_sources({} if port.paused else current)
	for id: int in _falls:
		if current.has(id):
			_raise_dust(id)
	effects.update(clock, _tps)
	# Without combat in the world the figure keeps its own pose and gear.
	if port.objects.get("combatants") == null or not player.has_method("present_combat"):
		return false
	player.struck = _struck_of(0, hero)
	if heading != null and not hero.is_empty():
		hero = hero.merged({"heading": heading}, true)
	return player.present_combat(hero, _progress(0, hero, clock), _reset, _fall_of(0, hero, port), real_delta)


## The blows `id` still gives way to now, or null.
func _struck_of(id: int, row: Dictionary) -> StruckSway:
	if row.is_empty() or not _struck.has(id):
		return null
	_struck[id].look(row, _clock, _tps)
	if _struck[id].is_over():
		_struck.erase(id)
	return _struck.get(id)


## Where one at `point` stands, on the steps of a stair too; `unknown` outside the land.
func _stand(point: Vector3, unknown: Vector3) -> Vector3:
	return land.on_ground(point, unknown) if land != null else Vector3(point.x, _terrain.height(point), point.z)


## The visible hero as the world has it, for a creature's blow to be aimed at, or nothing.
func _hero_row(port: RefCounted) -> Dictionary:
	for row: Variant in _rows(port):
		if problem(row) == "" and row.observed_id == 0 and row.get("visible", true):
			return row
	return {}


## How far the fall of a felled body is: {run, seconds}, or {run} when nobody saw it begin.
## {pending} in the frame the world has it fall, whose events are read after the bodies are
## posed (resolve). Nothing for a body that stands, or whose fall nothing tells of.
func _fall_of(id: int, row: Dictionary, port: RefCounted) -> Dictionary:
	if _falls.has(id) and (row.get("phase") != "fallen" or _falls[id].tick != row.phase_start_tick):
		_falls[id].run.stop()
		_falls.erase(id)
	if row.get("phase") != "fallen":
		return {}
	if not _falls.has(id):
		var told: bool = _reset or port.paused or row.phase_start_tick <= _previous
		return {} if told else {"pending": true}
	var fall: Dictionary = _falls[id]
	if fall.start == null:
		fall.run.rest()
		return {"run": fall.run}
	var seconds := maxf(_clock - fall.start, 0.0) / _tps
	if seconds > Fall.END:
		fall.run.rest()
	return {"run": fall.run, "seconds": seconds}


## Begins the fall of a body, seen from the clock `start` on, or null for one that lies there.
func _fell(id: int, row: Dictionary, start: Variant, blow: Blow) -> void:
	var spot: Vector3 = _points[id]
	var read := FallGround.of_land(land, _chests) if land != null else func(_cell: Vector2i) -> Dictionary:
		return {"corners": Vector4.ONE * spot.y, "solid": false, "boxes": [] as Array[AABB]}
	var ground := FallGround.new(spot, read)
	var run: FallRun = _player.fall_by(blow, ground, row.heading) if id == 0 \
			else creatures[id].fall_by(blow, ground, spot, row.heading)
	_falls[id] = {"tick": row.phase_start_tick, "run": run, "start": start, "dusted": start == null}


## The blow of `striker` as its own attack with `weapon` lands it on `id`, by where the world has
## the two.
func _blow_of(striker: int, id: int, weapon: String) -> Blow:
	var from := Transform3D(Basis(Vector3.UP, _visible[striker].heading), _points[striker])
	var attack: Dictionary = _player.own_blow(weapon) if striker == 0 else creatures[striker].own_blow()
	if id == 0:
		return Blow.landed(attack, from, _points[id], HERO_GIRTH, HERO_LOW, HERO_CHEST)
	var body := creatures[id]
	return Blow.landed(attack, from, _points[id], body.girth, body.struck_low, body.struck_high)


## Whose blow felled `id` in `tick`, or -1 when the events do not tell: every blow gives its
## striker a "hit" and right after it the one it met a "hurt", and the last before the "fall" was
## the end of it. A striker out of sight sends no "hit", and nobody else is taken for it.
static func killer(events: Array[Dictionary], tick: int, id: int) -> int:
	var last := {}
	var striker := -1
	for event in events:
		if event.tick != tick:
			continue
		if event.observed_id == id and event.cue == "hurt":
			striker = last.observed_id if last.get("cue") == "hit" and last.observed_id != id else -1
		elif event.observed_id == id and event.cue == "fall":
			return striker
		last = event
	return -1


## Dust where a body comes down, once, as it does.
func _raise_dust(id: int) -> void:
	var fall: Dictionary = _falls[id]
	if fall.dusted:
		return
	var landing: Array = fall.run.landing()
	var since: float = (_clock - fall.start) / _tps - landing[0]
	if landing[0] < 0.0 or since < 0.0:
		return
	fall.dusted = true
	if since < DUST_LATE:
		effects.land(_points[id] + landing[1], _breadth(id), fall.start + landing[0] * _tps)


## Which way the blow that began this phase drove the body, {tick, push}, or nothing.
func _hurt_of(id: int, row: Dictionary) -> Dictionary:
	if _driven.has(id) and _driven[id].tick == row.get("phase_start_tick"):
		return _driven[id]
	return {}


## Length of the observed phase in ticks. A fall has no end in the world; it runs as long
## as the body takes to come down.
func _span(id: int, row: Dictionary) -> float:
	if row.phase == "fallen" and row.phase_end_tick == 0:
		return creatures[id].fall_seconds * _tps if creatures.has(id) else _fall_ticks
	return row.phase_end_tick - row.phase_start_tick


## Progress through the observed phase. A connecting blow holds the strike and
## the blow taken at their first pose for the hitstop, then plays the rest within
## the same phase window, so the phase still ends when the world says it does.
func _progress(id: int, row: Dictionary, clock: float) -> float:
	if row.is_empty():
		return 0.0
	var start: float = row.phase_start_tick
	var span := _span(id, row)
	if span <= 0:
		return 1.0
	if _holds.has(id) and _holds[id].tick == row.phase_start_tick:
		var hold := minf(_holds[id].ticks, span * 0.6)
		return clampf((clock - start - hold) / (span - hold), 0, 1)
	return clampf((clock - start) / span, 0, 1)


func receive(event: Dictionary, port: RefCounted, _sounds: Node) -> void:
	var id: Variant = event.get("observed_id")
	var tick: Variant = event.get("tick")
	if typeof(id) != TYPE_INT or typeof(tick) != TYPE_INT or not event.get("cue") in CUES \
			or (event.cue == "swing" and not event.get("weapon") is String) \
			or (event.cue == "block" and not event.get("through") in range(101)) \
			or not (event.get("outside", "") is String and event.get("worn", "") is String):
		_refuse("invalid combat event")
		return
	if _reset or port.paused or not _visible.has(id) or tick > _tick or tick <= _previous:
		return
	_inbox.append(event)


## Settle each exchange once all of a frame's cues are in. One strike reports
## swing, then miss, or block, hit, hurt and fall in the same tick; deciding per
## cue would show every partial defence as a clean deflection.
func resolve(port: RefCounted, sounds: Node) -> void:
	if _inbox.is_empty():
		return
	var ticks := {}
	# What each blow was struck with. The rows may tell of the hand after it: empty, if it broke.
	var weapons := {}
	# How much of each blow came through to the body, of those it did not feel whole.
	var shares := {}
	# What each blow met and came through to, by the cue that tells of it.
	var outsides := {}
	for event in _inbox:
		var cues: Dictionary = ticks.get_or_add(event.tick, {})
		(cues.get_or_add(event.observed_id, []) as Array).append(event.cue)
		var swung: Dictionary = weapons.get_or_add(event.tick, {})
		if event.cue == "swing":
			var by_hero: bool = event.observed_id == 0 and _player.has_method("dealt_with")
			swung[event.observed_id] = _player.dealt_with(event.weapon) if by_hero else event.weapon
		var through: Dictionary = shares.get_or_add(event.tick, {})
		if event.cue == "block":
			through[event.observed_id] = event.through / 100.0
		if event.has("outside"):
			var met: Dictionary = outsides.get_or_add(event.tick, {}).get_or_add(event.observed_id, {})
			met[event.cue] = event
	var events := _inbox.duplicate()
	_inbox.clear()
	var held := false
	var order := ticks.keys()
	order.sort()
	for tick: int in order:
		held = _exchange(tick, ticks[tick], weapons[tick], shares[tick], outsides.get(tick, {}), events, sounds) or held
	if held:
		refresh(port, _terrain, _player, sounds, _clock)


func _exchange(tick: int, cues: Dictionary, weapons: Dictionary, shares: Dictionary, outsides: Dictionary, events: Array[Dictionary], sounds: Node) -> bool:
	var landed: Array[int] = []
	for id: int in cues:
		var row: Dictionary = _visible[id]
		var creature: bool = id != 0
		var own: Array = cues[id]
		if "windup" in own and creature:
			_sound(sounds, id, "monster_growl")
		if "swing" in own:
			if not "miss" in own:
				landed.append(id)
			var swing_cue: String = Bodies.row(row.kind).swing if creature and Bodies.has(row.kind) else CombatAudio.swing(weapons[id], false)
			_sound(sounds, id, swing_cue)
		if "miss" in own:
			_sound(sounds, id, "miss")
	var held := false
	var bursts: Array[Dictionary] = []
	for id: int in cues:
		var own: Array = cues[id]
		var hurt := "hurt" in own
		var block := "block" in own
		if not (hurt or block or "fall" in own):
			continue
		var killed := "fall" in own
		var share: float = shares.get(id, 1.0)
		var row: Dictionary = _visible[id]
		var at := _ground(id)
		var striker := _striker(id, at, landed)
		var toward := at - _ground(striker) if striker >= 0 else -Vector3(sin(row.heading), 0, cos(row.heading))
		toward.y = 0
		var flat := toward.normalized() if toward.length_squared() > 0.0001 else Vector3.BACK
		var body: Node3D = _player if id == 0 else creatures.get(id)
		effects.impact(killed, share, tick, id, body)
		if outsides.has(id):
			var blow := _blow_of(striker, id, weapons.get(striker, "")) if striker >= 0 else Blow.unseen(row.heading, _girth(id), _chest(id))
			bursts.append_array(_bursts(id, blow, share, killed, outsides[id]))
		var hold := (HOLDS.kill if killed else HOLDS.hurt * share) * _tps
		held = held or hold > 0
		if hurt and id != 0:
			_driven[id] = {"tick": tick, "push": flat}
		# A body that is felled falls by the blow; one that stays up sways with it.
		if hurt and not killed:
			_sway(id, striker if id != 0 else _hitter(cues), tick, weapons, maxf(share * share, LEAST_SWAY))
		if hold > 0:
			for one: int in [id, striker]:
				if one >= 0:
					_holds[one] = {"tick": tick, "ticks": hold}
					if _struck.has(one):
						_struck[one].stop(tick, hold)
		# One impact per exchange as in v1: armour rings, then flesh or the hero's own hurt.
		if block:
			_sound(sounds, id, "block_shield")
		if hurt:
			_sound(sounds, id, "hurt" if id == 0 else CombatAudio.hit(weapons.get(striker, "")))
		if killed:
			_sound(sounds, id, "kill")
			if _fell_limp(id, row, tick, weapons, events):
				continue
			var landing: float = _fall_ticks * 0.55 if id == 0 else creatures[id].landing_seconds * _tps
			effects.land(at, _breadth(id), tick + landing)
	effects.pieces.throw(bursts, tick)
	effects.pieces.show_at(_clock, _tps)
	return held


## What `blow` knocks off `id`: of what it met, and of the body that it came through to. Metal throws
## sparks for the part it turned, and all else gives off more, the more came through. So a stopped
## blow, one through in part and a whole one differ on every body.
func _bursts(id: int, blow: Blow, share: float, killed: bool, met: Dictionary) -> Array[Dictionary]:
	var bursts: Array[Dictionary] = []
	var at := _points[id] + blow.at as Vector3
	if id == 0 and _player.has_method("skeleton"):
		# A blow is measured on a body as wide as its middle all the way up; the hero's head is wider.
		var bones: Skeleton3D = _player.skeleton()
		at.y = minf(at.y, (bones.global_transform * bones.get_bone_global_pose(bones.find_bone("chest"))).origin.y)
	var worn: bool = met.get("block", {}).has("worn")
	for cue: String in ["block", "hurt"]:
		# A body that softens a blow by itself is met once, not twice.
		if not met.has(cue) or (cue == "block" and not worn and met.has("hurt")):
			continue
		var of: String = met[cue].outside
		var shades: Array = _shades.get(id, [Color.GRAY])
		if cue == "block" and worn:
			# A piece whose material nobody told is what its picture shows.
			if of == "":
				of = ItemLook.BASE.get(met[cue].worn, "")
			var look := MaterialLooks.of(of)
			if look != null:
				shades = [look.shadow, look.base, look.light]
		var kind: String = _sheds.get(of, "")
		var part := 1.0 - share if kind == "sparks" else share
		var count: int = effects.pieces.count(kind, blow.force, part, killed)
		# A coat of the same as the body adds nothing to what the body tells.
		if count > 0 and not bursts.is_empty() and bursts[0].kind == kind:
			bursts.clear()
		if count > 0:
			bursts.append({"kind": kind, "count": count, "at": at, "along": blow.motion, "out": -blow.toward,
				"force": blow.force, "shades": StruckPieces.shades(kind, shades), "floor": _points[id].y})
	return bursts


func _girth(id: int) -> float:
	return HERO_GIRTH if id == 0 else creatures[id].girth


func _chest(id: int) -> float:
	return HERO_CHEST if id == 0 else creatures[id].chest


## Full from anywhere near the player, and from there on the fainter the further off.
func _sound(sounds: Node, id: int, cue: String) -> void:
	var spot: Vector3 = _points[id]
	var away := spot.distance_to(_points.get(0, spot))
	var left := inverse_lerp(SILENT, minf(_near, SILENT - 1.0), away)
	if left > 0.0:
		sounds.combat_cue(id, cue, linear_to_db(minf(left, 1.0)))


func _breadth(id: int) -> float:
	return HERO_BREADTH if id == 0 else creatures[id].breadth


## Lets go of a body felled in `tick`, if it is one that falls by its blow. The hero does so only
## when the blow is known: one that hunger fells sinks down.
func _fell_limp(id: int, row: Dictionary, tick: int, weapons: Dictionary, events: Array[Dictionary]) -> bool:
	if row.phase != "fallen" or row.phase_start_tick != tick or _falls.has(id):
		return false
	if not (_player.has_method("fall_by") if id == 0 else creatures[id].falls_limp()):
		return false
	var striker := killer(events, tick, id)
	var known := striker == 0 or creatures.has(striker)
	if id == 0 and not known:
		return false
	var start: float = tick + _holds[id].ticks
	_fell(id, row, start, _blow_of(striker, id, weapons.get(striker, "")) if known else Blow.unseen(row.heading, creatures[id].girth, creatures[id].chest))
	return true


func _ground(id: int) -> Vector3:
	if id == 0:
		return _player.position
	return creatures[id].position if creatures.has(id) else Vector3.ZERO


## Has `id` give way from `tick` on to the blow of `striker`; with none known it does not, as any
## lean could be into the one that struck.
func _sway(id: int, striker: int, tick: int, weapons: Dictionary, scale: float) -> void:
	if striker < 0:
		return
	(_struck.get_or_add(id, StruckSway.new()) as StruckSway).take(tick, _blow_of(striker, id, weapons.get(striker, "")), scale)


## Whose blow the hero took in this tick, or -1 when the cues do not say: every landed blow gives
## its striker a "hit" and the hero a "hurt", so two of either, or none, leave the side unknown and
## no body is guessed at.
func _hitter(cues: Dictionary) -> int:
	var strikers := cues.keys().filter(func(id: int) -> bool: return id != 0 and "hit" in cues[id])
	return strikers[0] if strikers.size() == 1 and cues[0].count("hurt") == 1 else -1


## Whose blow it was, of those in sight that landed one in this tick: only the hero strikes
## creatures, and they strike nobody else. The nearest, where several struck the hero at once.
func _striker(id: int, at: Vector3, landed: Array[int]) -> int:
	var best := -1
	var best_distance := INF
	for other in landed:
		if (other == 0) == (id == 0):
			continue
		var distance := at.distance_squared_to(_ground(other))
		if distance < best_distance:
			best = other
			best_distance = distance
	return best
