extends SceneTree

const WorldPort := preload("res://explore/world_port.gd")
const Driver := preload("res://explore/tests/driver.gd")
const CryptByStart := preload("res://explore/tests/crypt_by_start.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const OwnNumbers := preload("res://explore/tests/own_numbers.gd")
const Wildlife := preload("res://wildlife/wildlife.gd")
## A fed traveller regains one HP per world minute (metabolism.tsv hp_regen).
const REGEN_TICKS := 384
## Bare hands take 9 a blow through its shell, and the beetle has 44.
const BLOWS := 5


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# Run the actual startup scene without injecting a different world: only the beetle's numbers are
	# the tests' own.
	var own := DirAccess.create_temp("own")
	var failure := OwnNumbers.put(own.get_current_dir())
	if failure != "":
		push_error(failure)
		quit(1)
		return
	var view: Node3D = load(Driver.SCENE).instantiate()
	root.add_child(view)
	view.set_process(false)
	var drive := Driver.new(self, null, null, view)
	drive.frame(0)
	failure = _fight(drive)
	if failure.is_empty():
		failure = _floor_change(drive)
	await drive.dispose()
	if not failure.is_empty():
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


## What a beetle's windup shows of its blow, from the record it is played by.
static func _tell() -> Dictionary:
	var beetle := EnemyRecord.of("iron_beetle")
	var horn: Dictionary = beetle.attack.contact
	return {"near": int(horn.near_units), "near_half": int(horn.near_half_width_units),
		"far": int(horn.far_units), "far_half": int(horn.far_half_width_units),
		"reach": int(beetle.attack.reach_units), "rush_ticks": 0}


func _same_tick(port: WorldPort, plain: WorldPort, dt: float) -> bool:
	plain.advance(dt)
	plain.observe()
	for row: Dictionary in port.objects.combatants:
		if row.phase not in ["idle", "move", "windup", "strike", "recover", "hurt", "fallen"]:
			return false
		# Only while a creature in sight winds up, and only the record's numbers.
		if row.has("tell") != (row.phase == "windup" and row.observed_id != 0):
			return false
		if row.has("tell") and (row.tell != _tell() or row.tell.values().any(
				func(n: Variant) -> bool: return typeof(n) != TYPE_INT)):
			return false
		if row.kind not in ["player", "iron_beetle"] and Wildlife.kind(row.kind).is_empty():
			return false
		if row.observed_id != 0 and (row.has("hp") or row.has("max_hp")):
			return false
	return port.snapshot == plain.snapshot and port.objects == plain.objects and port.events == plain.events


static func _combatant(port: WorldPort, id: int) -> Dictionary:
	for row: Dictionary in port.objects.combatants:
		if row.observed_id == id:
			return row
	return {}


func _fight(drive: Driver) -> String:
	var port: WorldPort = drive.view.port
	var plain := WorldPort.new()
	var dt := 1.0 / port.ticks_per_second()
	if not _same_tick(port, plain, 0.0):
		return "Default scene and port differ at startup"
	var fighters: Array = port.objects.combatants
	if fighters.size() != 2 or fighters[0].observed_id != 0 or fighters[1].kind != "iron_beetle":
		return "Missing visible encounter"
	if fighters[0].hp != 36 or fighters[0].max_hp != 36:
		return "Missing initial player health"
	var foe: Dictionary = fighters[1]
	if foe.size() != 11 or foe.armor != "" or foe.weapon != "" or typeof(foe.heading) != TYPE_FLOAT \
			or typeof(foe.velocity) != TYPE_VECTOR2 or typeof(foe.act) != TYPE_STRING:
		return "Unexpected appearance or private fields %s" % [foe]
	if foe.has("hp") or foe.has("max_hp"):
		return "Opponent health exposed"
	var target: int = foe.observed_id
	for guess: Variant in [-1, 0, 1 << 32, 99999, port.objects.items[0].observed_id, null, true, str(target), float(target), target + 0.9]:
		if port.query_attack(guess) != "unavailable" or port.attack(guess) != "unavailable":
			return "Guessed attack handle accepted"
	if port.query_attack(target) != "out_of_reach" or port.attack(target) != "out_of_reach":
		return "Distant attack accepted"
	if port.last_refusal != "" or port.refusals.back() != "out_of_reach":
		return "Combat refusal must only appear in diagnostics"
	drive.tap(KEY_TAB)
	var issued := port.issued.size()
	drive.tap(KEY_J)
	drive.tap(KEY_TAB)
	if port.issued.size() != issued:
		return "Attack through open bag"
	var forward := Vector2(foe.position - fighters[0].position).normalized()
	port.set_move(forward)
	plain.set_move(forward)
	drive.tap(KEY_J)
	var walking := port.issued.size()
	var steps := 0
	if ["near", "near_half", "far", "far_half", "reach"].any(func(k: String) -> bool: return _tell()[k] <= 0):
		return "Unreadable horn in the table"
	# A gatepost hides it for a moment on the way to it.
	while _combatant(port, target).get("phase", "") != "windup" and steps < 200:
		drive.frame(1.0 / port.ticks_per_second())
		if not _same_tick(port, plain, dt):
			return "Approach diverged at %d" % steps
		steps += 1
		if steps == 90:
			if drive.view._attack_target != 0 or port.issued.size() != walking:
				return "An expired press was retained"
			drive.tap(KEY_J)
			if drive.view._attack_target != target:
				return "Expected an early press outside reach"
			drive.tap(KEY_SPACE)
			plain.set_paused(true)
			drive.tap(KEY_SPACE)
			plain.set_paused(false)
			walking = port.issued.size()
	if port.issued.size() != walking:
		return "A pending press survived a pause"
	port.set_move(Vector2.ZERO)
	plain.set_move(Vector2.ZERO)
	if steps == 200 or port.query_attack(target) != "":
		return "Beetle never closed in"
	var raised: Dictionary = _combatant(port, target)
	if raised.get("tell") != _tell() or port.objects.combatants[0].has("tell"):
		return "Expected the windup's tell on the beetle alone: %s" % [port.objects.combatants]
	print("windup tell %s along heading %.3f" % [raised.tell, raised.heading])
	# A coerced float would now be a valid in-range target.
	if port.attack(float(target)) != "unavailable" or port.query_attack(target) != "":
		return "A non-integer committed an attack"
	var prior_items := {}
	for item: Dictionary in port.objects.items:
		prior_items[item.observed_id] = true
	var attacks := 0
	for i in 400:
		var before := port.issued.size()
		if attacks == BLOWS and drive.view._attack_target == 0:
			# Queue one more press before the killing blow. Do not retarget it.
			drive.tap(KEY_J)
		elif i == 30:
			# Press once during recovery. It should land at the next opening.
			drive.tap(KEY_J)
			if port.issued.size() != before:
				return "Early press sent a refused command"
		elif attacks != 1 and port.query_attack(target) == "":
			drive.tap(KEY_J)
		drive.frame(1.0 / port.ticks_per_second())
		if i == 47 and (port.objects.combatants[0].hp != 25 or port.objects.combatants[0].max_hp != 36):
			return "First hit did not update the controlled health"
		if port.issued.size() != before:
			if port.issued[-1] != ["attack", target, ""] or port.query_attack(target) != "busy":
				return "J failed to commit one strike"
			# Hit at tick 48 extends recovery to the end of the 10-tick flinch.
			if attacks == 1 and i != 58:
				return "Buffered strike at wrong tick %d" % i
			if plain.query_attack(target) != "" or plain.attack(target) != "":
				return "Standalone port refused the same strike"
			attacks += 1
		if not _same_tick(port, plain, dt):
			return "Combat diverged at %d" % i
		if _combatant(port, target).get("phase", "") == "fallen":
			break
	# Nothing comes off it as it falls. What it leaves is in its body, for whoever looks.
	var body: Dictionary = _combatant(port, target)
	var dropped: Array = port.objects.items.filter(func(item: Dictionary) -> bool:
		return item.visible and not prior_items.has(item.observed_id))
	var drops: Array = port.events.filter(func(e: Dictionary) -> bool: return e.get("kind") == "loot_dropped")
	if not dropped.is_empty() or not drops.is_empty() or body.observed_id != target or prior_items.has(target):
		return "Something fell off %s: %s, %s" % [body, dropped, drops]
	var offer: Dictionary = port.query_loot(target)
	if offer.reason != "" or offer.items.size() != 1 or offer.items[0].appearance != "chitin_scrap" \
			or offer.items[0].count not in [1, 2] or prior_items.has(offer.items[0].observed_id):
		return "Expected one or two scraps of its shell in the body, got %s" % [offer]
	var loot: int = offer.items[0].observed_id
	if port.query_pick_up(loot) != "unavailable":
		return "The scraps in the body also lie on the ground: %s" % port.query_pick_up(loot)
	if drive.view._attack_target != target:
		return "Expected one pending press on the last swing"
	drive.frame(0.0)
	if drive.view._attack_target != 0:
		return "An unavailable target retained its pending press"
	var cues := {}
	for e: Dictionary in port.events:
		if e.get("kind") == "combat":
			# A swing tells its weapon, a block and a hurt what was met, a block also how much came through
			# and, of armour, its look.
			var told := {"swing": 5, "block": 7 if e.has("worn") else 6, "hurt": 5}
			if e.size() != told.get(e.cue, 4) or e.observed_id not in [0, target]:
				return "Private combat data in event"
			if e.cue not in ["windup", "swing", "hit", "miss", "block", "hurt", "fall"]:
				return "Unexpected combat cue"
			cues[e.cue] = cues.get(e.cue, 0) + 1
	if attacks != BLOWS or cues.get("fall") != 1 or cues.get("block") != attacks or not cues.has("hurt"):
		return "Unexpected combat sequence %s" % [cues]
	if port.loot_action(target, loot, "take") != "" or plain.loot_action(target, loot, "take") != "" \
			or not _same_tick(port, plain, 0.0):
		return "Loot diverged after combat"
	print("default scene == standalone WorldPort through tick %d, including events, combatants and loot" % port.snapshot.tick)
	if port.objects.bag.items.size() != 1 or port.objects.bag.items[0].observed_id != loot \
			or not port.query_loot(target).items.is_empty() or not port.take_events().is_empty():
		return "Taking or one-shot event failure"
	print("seed 7: windup tick %d, J x %d, cues %s, took %s" % [steps, attacks, cues, port.objects.bag.items])
	return ""


func _cross(drive: Driver, code: Key) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.physical_keycode = code
		key.shift_pressed = true
		key.pressed = pressed
		root.push_input(key)
	drive.frame(0.0)


func _floor_change(drive: Driver) -> String:
	var port: WorldPort = drive.view.port
	var fought: int = port.snapshot.tick
	# One world minute (REGEN_TICKS) may pass during the walk and fight, restoring 1 HP after the first hit.
	@warning_ignore("integer_division")
	var after_fight: int = 14 + fought / REGEN_TICKS
	if port.objects.combatants[0].hp != after_fight:
		return "Expected two wounds after the first fight, not %d of 36" % port.objects.combatants[0].hp
	var marker := port.landmark_point()
	if not marker.is_finite():
		return "Missing guide"
	var walk := drive.walk_to(Vector2(marker.x, marker.z + 4.0), func() -> String: return "")
	if walk != "":
		return walk
	var gate := Driver.nearest_gate(port)
	if not gate.is_empty():
		walk = drive.walk_to(Vector2(gate.position) / GocchaExplore.UNITS_PER_TILE, func() -> String: return "")
	if walk != "" or not port.stairs.available:
		return "Could not reach the entrance " + walk
	_cross(drive, KEY_PERIOD)
	if port.stairs.return_at == null:
		return "Expected to come out below"
	# A strike still waiting for its opponent: the one down here is round a corner, out of sight.
	drive.view._attack_target = 1
	drive.view._attack_left = 1.0
	_cross(drive, KEY_COMMA)
	if port.stairs.return_at != null or drive.view._attack_target != 0 or not port.take_events().is_empty():
		return "Stale input or cues on return"
	print("combat input: expiry, pause, fallen target and stairs cleared the pending strike")
	_cross(drive, KEY_PERIOD)
	var rows: Array = port.objects.combatants
	# Only the walk heals. The three crossings take no time and give nothing back.
	@warning_ignore("integer_division")
	var wounded: int = after_fight + port.snapshot.tick / REGEN_TICKS - fought / REGEN_TICKS
	if rows.size() != 1 or rows[0].hp != wounded or wounded >= 36:
		return "Expected wounds to survive the stair crossing: %s, not %d" % [rows, wounded]
	var step := drive.frame.bind(1.0 / port.ticks_per_second())
	walk = CryptByStart.go(port, CryptByStart.DOWN[0], step)
	if walk != "" or not port.stairs.available:
		return "Expected to reach the second floor stairs: " + walk
	_cross(drive, KEY_PERIOD)
	walk = CryptByStart.go(port, CryptByStart.BATS, step)
	rows = port.objects.combatants
	if walk != "" or rows.size() < 2:
		return "Expected a distinct opponent below " + walk
	port.set_move(Vector2(rows[1].position - rows[0].position).normalized())
	for i in 500:
		drive.frame(1.0 / port.ticks_per_second())
		rows = port.objects.combatants
		if rows.size() < 2 or rows.slice(1).any(func(r: Dictionary) -> bool: return r.has("hp") or r.has("max_hp")):
			return "Unexpected opponent health or visibility"
		if rows.slice(1).any(func(r: Dictionary) -> bool: return r.phase == "windup"):
			port.set_move(Vector2.ZERO)
		if rows[0].phase == "fallen":
			break
	if rows[0].phase != "fallen" or rows[0].hp != 0 or rows[0].max_hp != 36:
		return "Missing zero health on defeat"
	if port.use_stairs() or port.last_refusal != "fallen":
		return "The last non-attack refusal must remain available after defeat"
	print("controlled health: 36 -> 25 -> 14 -> %d -> 0 of 36, no opponent values" % wounded)
	return ""
