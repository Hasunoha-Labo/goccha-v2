extends SceneTree
## Tests charging rush motion for creatures with `ram`:
## - Turning into a charge (#409 R1), even when turning is still finishing as the rush begins,
##   pushes off from where the feet stand without snapping or sliding, clears the ground and lands cleanly.
## - Changing `attack.windup_ticks` or `ram.duration_ticks` moves the drawing's rush start,
##   telegraph hold, push duration, flight and landing with the simulation, both directly and
##   through a real WorldPort reading edited `enemies.json`, while keeping hidden state hidden.

const Creature := preload("res://actor/creature_figure.gd")
const Bodies := preload("res://actor/creature_bodies.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const EnemyRecord := preload("res://actor/tests/enemy_record.gd")
const WorldPort := preload("res://explore/world_port.gd")
const EditedContent := preload("res://explore/tests/edited_content.gd")

const TPS := 64.0
const TICK := 1.0 / TPS
const RAM_TICKS := 16
const STRIKE := 6
const RECOVER := 44
const RAM_MPS := 5.8
const UNIT_M := 1.0 / 1024.0
const CONTACT := 0.012
const BEARING := 0.015
const SKATE := 0.02


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for check: Callable in [_turning_charge_pushes_off_without_snapping, _gather_and_rush_trunk_is_continuous, _rush_follows_the_definition]:
		var failure: String = check.call()
		if failure != "":
			push_error("%s: %s" % [check.get_method(), failure])
			quit(1)
			return
	print("GOCCHA_TEST_OK")
	quit()


func _body(kind: String, id := 1) -> Node3D:
	var body: Node3D = Creature.new(kind, id)
	root.add_child(body)
	return body


func _done(bodies: Array, failure: String) -> String:
	for body: Node3D in bodies:
		body.free()
	return failure


func _show(body: Node3D, phase: String, progress: float, span: float, clock: float,
		at := Vector3.ZERO, heading := 0.0, ramming := false) -> void:
	body.present(at, EnemyRecord.told({"phase": phase, "heading": heading}, body.kind, ramming), progress, span, clock)


func _events(body: Node3D, clip: String) -> Dictionary:
	var action: Dictionary = body.meta.entry(clip)
	var out := {}
	for event_name: String in action.get("events", {}):
		var event: Variant = action.events[event_name]
		var frame: float = event.frame if event is Dictionary else event
		out[event_name] = (frame - float(action.play_range[0])) / body.meta.fps
	return out


func _tibias(body: Node3D) -> Array:
	var move: String = Bodies.row(body.kind).move
	var motion: Dictionary = body.meta.entry(move).get("locomotion", {})
	return (motion.get("per_limb_peak_cm", {}) as Dictionary).keys()


## Turning into a charge (#409 R1), even when the turn is still running as the rush begins:
## the feet push off from where they stood without snapping or sliding, fly clear and land cleanly.
func _turning_charge_pushes_off_without_snapping() -> String:
	var turning: Dictionary = EnemyRecord.of("iron_beetle").turning
	var fastest := deg_to_rad(turning.degrees_per_second)
	var gains := deg_to_rad(turning.degrees_per_second_squared)
	for case: Array in [["180 deg before rush", PI, 56], ["180 deg into rush", PI, 48],
			["150 deg into rush", deg_to_rad(150.0), 48], ["-150 deg into rush", -deg_to_rad(150.0), 48]]:
		var label: String = case[0]
		var angle: float = case[1]
		var windup: int = case[2]
		var beetle := _body("iron_beetle")
		var tibias := _tibias(beetle)
		var at := Vector3.ZERO
		var come := 0.0
		var spin := 0.0
		var rush_start := windup - RAM_TICKS
		var stances := {}
		var last_feet: Array = []
		var max_push_step := 0.0
		var max_step := 0.0
		var max_flight := 0
		var min_land := 6
		var sunk := 0.0
		for tick in 16:
			_show(beetle, "idle", 0.0, 0.0, tick * TICK, at, 0.0)
		for i in windup + STRIKE + RECOVER:
			var tick := 16 + i
			if i < windup:
				spin = minf(minf(spin + gains * TICK, fastest), sqrt(maxf(2.0 * gains * (absf(angle) - come), 0.0)))
				come = minf(come + spin * TICK, absf(angle))
			var heading := come * signf(angle)
			if i > rush_start and i <= windup:
				at += Vector3(sin(heading), 0.0, cos(heading)) * RAM_MPS * TICK
			if i < windup:
				_show(beetle, "windup", float(i) / windup, windup * TICK, tick * TICK, at, heading, true)
			elif i < windup + STRIKE:
				_show(beetle, "strike", float(i - windup) / STRIKE, STRIKE * TICK, tick * TICK, at, heading)
			else:
				_show(beetle, "recover", float(i - windup - STRIKE) / RECOVER, RECOVER * TICK, tick * TICK, at, heading)
			if i >= rush_start:
				Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
				var low := Probe.lowest(beetle.skeleton, 0, tibias)
				sunk = minf(sunk, low.all)
				var down := 0
				for bone: String in tibias:
					down += 1 if low[bone] <= BEARING else 0
				if i >= rush_start + 3 and i < windup:
					max_flight = maxi(max_flight, down)
				elif i >= windup:
					min_land = mini(min_land, down)
				var feet: Array[Vector3] = []
				for pt: Vector3 in beetle._feet():
					feet.append(beetle.global_transform * pt)
				if not last_feet.is_empty():
					for leg in feet.size():
						var d: float = feet[leg].distance_to(last_feet[leg])
						max_step = maxf(max_step, d)
						if i <= rush_start + 2:
							max_push_step = maxf(max_push_step, d)
				last_feet = feet
		var slid := Probe.slip(stances, true)
		print("turning charge (%s): slid %.4f m (raw %.4f m), push step %.3f m (max %.3f m), flight max %d, land min %d, sunk %.4f m" % [
			label, slid, stances.raw, max_push_step, max_step, max_flight, min_land, -sunk])
		if slid > SKATE or stances.raw > SKATE:
			return _done([beetle], "%s: planted sole slid %.4f m (raw %.4f m)" % [label, slid, stances.raw])
		if max_push_step > 0.06 or max_step > 0.18:
			return _done([beetle], "%s: foot jumped %.3f m at push-off (max %.3f m)" % [label, max_push_step, max_step])
		if max_flight > 0 or min_land < 3:
			return _done([beetle], "%s: did not clear ground in flight (%d) or land (%d)" % [label, max_flight, min_land])
		if sunk < -CONTACT:
			return _done([beetle], "%s: foot sank %.4f m" % [label, -sunk])
		beetle.free()
	return ""


## Trunk height must be continuous through the entire gather (including the foot hand-over from
## many_legs to the attack clip) and rush, across generated frame rates, turns, entries and spans.
func _gather_and_rush_trunk_is_continuous() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4231
	var turning: Dictionary = EnemyRecord.of("iron_beetle").turning
	var fastest := deg_to_rad(turning.degrees_per_second)
	var gains := deg_to_rad(turning.degrees_per_second_squared)
	var worst_carried := 0.0
	var worst_carried_at := ""
	var worst_rate := 0.0
	var worst_rate_at := ""
	var worst_handover := 0.0
	var worst_handover_at := ""
	var worst_handover_3d := 0.0
	var worst_handover_3d_at := ""
	var worst_rush := 0.0
	var worst_rush_at := ""
	var entries := ["idle", "notice", "move"]
	var rates := [21.0, 27.0, 30.0, 48.0, 60.0, 120.0, 240.0]
	for kind: String in Bodies.ROWS:
		if not Bodies.ROWS[kind].get("gait", false):
			continue
		var is_ram: bool = EnemyRecord.of(kind).get("ram", null) != null
		var trials := 12 if is_ram else 6
		for trial in trials:
			var entry: String = entries[trial % entries.size()]
			var fps: float = rates[trial % rates.size()]
			var dt_ticks := TPS / fps
			var angle := rng.randf_range(-PI, PI) if trial > 0 else 0.0
			var windup: int = [48, 36, 56, 40][trial % 4] if is_ram else 48
			var rush: int = [16, 12, 20, 24][trial % 4] if is_ram else 0
			var gather_end := windup - rush if is_ram else roundi(windup * Creature.RUSH)
			var body := _body(kind, 3 + trial)
			var ref := _body(kind, 3 + trial)
			var carrier: int = body.bone_index[Bodies.row(kind).weight.carrier]
			var tell := EnemyRecord.tell(kind, is_ram)
			if is_ram:
				tell.rush_ticks = rush
			var clock := 0.0
			var at := Vector3.ZERO
			var h := 0.0
			var warm_ticks := 48
			while clock < warm_ticks:
				var ph := entry if clock >= 16.0 else "idle"
				if ph == "move":
					at += Vector3(sin(h), 0.0, cos(h)) * 1.2 * dt_ticks * TICK
				var nspan: float = body._window(body._row.notice).y if ph == "notice" else 0.0
				var nprog := clampf((clock - 16.0) * TICK / maxf(nspan, TICK), 0.0, 1.0) if ph == "notice" else 0.0
				body.present(at, EnemyRecord.told({"phase": ph, "heading": h,
					"phase_start_tick": 16 if clock >= 16.0 else 0,
					"phase_end_tick": warm_ticks if ph == "notice" else 0}, kind), nprog, nspan, clock * TICK)
				clock += dt_ticks
			var start_clk := clock
			var come := 0.0
			var spin := 0.0
			var prev_y := NAN
			var prev_off := Vector3.INF
			var prev_vel := NAN
			var was_handing := false
			var total := windup + (STRIKE if is_ram else 0)
			while clock - start_clk < total:
				var i := clock - start_clk
				var step_s := dt_ticks * TICK
				if i < windup and angle != 0.0:
					spin = minf(minf(spin + gains * step_s, fastest), sqrt(maxf(2.0 * gains * (absf(angle) - come), 0.0)))
					come = minf(come + spin * step_s, absf(angle))
					h = come * signf(angle)
				if is_ram and i > gather_end and i <= windup:
					at += Vector3(sin(h), 0.0, cos(h)) * RAM_MPS * step_s
				var prog := clampf(i / float(windup), 0.0, 1.0)
				if i < windup:
					var obs := {"phase": "windup", "heading": h, "phase_start_tick": int(start_clk),
						"phase_end_tick": int(start_clk) + windup}
					if not tell.is_empty():
						obs.tell = tell
					body.present(at, obs, prog, windup * TICK, clock * TICK)
				else:
					_show(body, "strike", clampf((i - windup) / float(STRIKE), 0.0, 1.0), STRIKE * TICK, clock * TICK, at, h)
				var y: float = (body.skeleton.global_transform * body.skeleton.get_bone_global_pose(carrier)).origin.y
				var is_handing: bool = body._gait.is_handing()
				if i <= gather_end:
					ref._model.transform = ref._stood
					ref._rush_ticks = rush
					ref._seek_phase("windup", prog, clock * TICK, 0.0, ref._rush_at(windup * TICK))
					var to_local: Transform3D = body.global_transform.affine_inverse() * body.skeleton.global_transform
					var ref_local: Transform3D = ref.global_transform.affine_inverse() * ref.skeleton.global_transform
					var off: Vector3 = to_local * body.skeleton.get_bone_global_pose(carrier).origin \
							- ref_local * ref.skeleton.get_bone_global_pose(carrier).origin
					if prev_off.is_finite() and i >= 12.0:
						var step_off := absf(off.y - prev_off.y)
						var step_3d := off.distance_to(prev_off)
						var rate_off := step_off / maxf(dt_ticks, 1.0)
						var label := "%s %s->windup(%d,%d) @%.0fHz turn=%.0fdeg i=%.1f (off=%s->%s)" % [
							kind, entry, windup, rush, fps, rad_to_deg(angle), i, prev_off.snappedf(0.0001), off.snappedf(0.0001)]
						if step_off > worst_carried:
							worst_carried = step_off
							worst_carried_at = label
						if rate_off > worst_rate:
							worst_rate = rate_off
							worst_rate_at = label
						if was_handing and not is_handing:
							if step_off > worst_handover:
								worst_handover = step_off
								worst_handover_at = label
							if step_3d > worst_handover_3d:
								worst_handover_3d = step_3d
								worst_handover_3d_at = label
					prev_off = off
				was_handing = is_handing
				if is_finite(prev_y):
					var dy := y - prev_y
					var vel := dy / maxf(dt_ticks, 1.0)
					var dv := absf(vel - prev_vel) if is_finite(prev_vel) else 0.0
					if is_ram and i > gather_end and i < windup:
						if dv > worst_rush:
							worst_rush = dv
							worst_rush_at = "%s rush(%d,%d) @%.0fHz i=%.1f (dv=%.4f)" % [kind, windup, rush, fps, i, dv]
					prev_vel = vel
				prev_y = y
				clock += dt_ticks
			body.free()
			ref.free()
	print("gather/rush trunk continuity: carried %.4f m (%.4f m/tick), hand-over y %.4f m / 3D %.4f m (%s), rush dv %.4f m/tick (%s)" % [
		worst_carried, worst_rate, worst_handover, worst_handover_3d, worst_handover_3d_at, worst_rush, worst_rush_at])
	if worst_carried > 0.015 or worst_rate > 0.008:
		return "trunk carried height stepped %.4f m (%.4f m/tick) in gather: %s" % [worst_carried, worst_rate, worst_rate_at]
	if worst_handover > 0.006:
		return "trunk carried height stepped %.4f m at hand-over: %s" % [worst_handover, worst_handover_at]
	if worst_handover_3d > 0.010:
		return "trunk carried pose stepped %.4f m (3D) at hand-over: %s" % [worst_handover_3d, worst_handover_3d_at]
	if worst_rush > 0.035:
		return "trunk velocity jumped %.4f m/tick in rush: %s" % [worst_rush, worst_rush_at]
	return ""


## Changing windup_ticks or ram.duration_ticks in the enemy definition moves the drawing's rush
## start, hold end and push duration with the simulation, both directly and through a real WorldPort.
func _rush_follows_the_definition() -> String:
	var clip: String = Bodies.row("iron_beetle").attack
	for def: Array in [[64, 12], [40, 24], [48, 8], [56, 20]]:
		var windup: int = def[0]
		var rush: int = def[1]
		var rush_start := windup - rush
		var beetle := _body("iron_beetle")
		var marks := _events(beetle, clip)
		var tibias := _tibias(beetle)
		var tell := EnemyRecord.tell("iron_beetle", true)
		tell.rush_ticks = rush
		var stances := {}
		var at := Vector3.ZERO
		var push_ticks := 0
		var flight_ticks := 0
		var max_flight_down := 0
		var min_land_down := 6
		var max_rise := 0.0
		var sunk := 0.0
		for tick in windup + STRIKE + RECOVER:
			if tick > rush_start and tick <= windup:
				at.z += RAM_MPS * TICK
			if tick < windup:
				beetle.present(at, {"phase": "windup", "heading": 0.0, "tell": tell}, float(tick) / windup, windup * TICK, tick * TICK)
			elif tick < windup + STRIKE:
				_show(beetle, "strike", float(tick - windup) / STRIKE, STRIKE * TICK, tick * TICK, at)
			else:
				_show(beetle, "recover", float(tick - windup - STRIKE) / RECOVER, RECOVER * TICK, tick * TICK, at)
			var shown: Dictionary = beetle.observe()
			if tick >= ceili(0.75 * rush_start) and tick <= rush_start:
				if shown.has("leap") or absf(shown.at - marks.telegraph_hold) > 0.002:
					return _done([beetle], "(%d,%d) tick %d before rush: leap=%s at=%.3f (hold=%.3f)" % [
						windup, rush, tick, shown.get("leap", ""), shown.at, marks.telegraph_hold])
			elif tick == rush_start + 1:
				if shown.get("leap", "") != "push":
					return _done([beetle], "(%d,%d) tick %d did not begin push: %s" % [windup, rush, tick, shown])
			if tick >= rush_start:
				Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
				var low := Probe.lowest(beetle.skeleton, 0, tibias)
				sunk = minf(sunk, low.all)
				var down := 0
				for bone: String in tibias:
					down += 1 if low[bone] <= BEARING else 0
				if tick < windup:
					if shown.get("leap", "") == "push":
						push_ticks += 1
					elif shown.get("leap", "") == "flight":
						flight_ticks += 1
						max_flight_down = maxi(max_flight_down, down)
						max_rise = maxf(max_rise, shown.get("rise", 0.0))
				else:
					min_land_down = mini(min_land_down, down)
		var slid := Probe.slip(stances, true)
		print("rush def (%d, %d): push %d ticks, flight %d ticks (rise %.3f m, down<=%d), land>=%d, slid %.4f m (raw %.4f m)" % [
			windup, rush, push_ticks, flight_ticks, max_rise, max_flight_down, min_land_down, slid, stances.raw])
		if push_ticks < 1 or push_ticks > 3 or flight_ticks < rush - 4 or max_flight_down > 0 or min_land_down < 3:
			return _done([beetle], "(%d,%d) bad leap phases: push=%d flight=%d down=%d land=%d" % [
				windup, rush, push_ticks, flight_ticks, max_flight_down, min_land_down])
		if slid > SKATE or stances.raw > SKATE or sunk < -CONTACT:
			return _done([beetle], "(%d,%d) slid %.4f m (raw %.4f m) sunk %.4f m" % [windup, rush, slid, stances.raw, -sunk])
		beetle.free()
	# End-to-end with a real WorldPort reading edited enemies.json (windup 40, ram 24).
	var old_root := WorldPort.content_root
	var dir := DirAccess.create_temp("rush_def_test")
	var orig_enemies := FileAccess.get_file_as_string(old_root.path_join("content/enemies/enemies.json"))
	var from_block := orig_enemies.substr(orig_enemies.find("\"windup_ticks\": 48"),
			orig_enemies.find("\"duration_ticks\": 16") - orig_enemies.find("\"windup_ticks\": 48") + "\"duration_ticks\": 16".length())
	var to_block := from_block.replace("\"windup_ticks\": 48", "\"windup_ticks\": 40").replace("\"duration_ticks\": 16", "\"duration_ticks\": 24")
	var put_err := EditedContent.put(dir.get_current_dir(), {"enemies/enemies": [from_block, to_block]})
	if put_err != "":
		WorldPort.content_root = old_root
		return "EditedContent failed: " + put_err
	var port := WorldPort.new()
	if port.startup_error != "":
		WorldPort.content_root = old_root
		return "edited WorldPort failed: " + port.startup_error
	port.observe()
	var dt := 1.0 / port.ticks_per_second()
	var foe_id := 0
	for row: Dictionary in port.objects.combatants:
		if row.observed_id != 0 and row.kind == "iron_beetle":
			foe_id = row.observed_id
			break
	if foe_id == 0:
		WorldPort.content_root = old_root
		return "no iron_beetle in edited WorldPort"
	var beetle := _body("iron_beetle", foe_id)
	var marks := _events(beetle, clip)
	var tibias := _tibias(beetle)
	var stances := {}
	var saw_charge := false
	var saw_push_on_move := false
	var saw_flight := false
	var saw_land := false
	var prev_pos := Vector3.INF
	var charge_start := -1
	var charge_end := -1
	for step in 480:
		var me := {}
		var foe := {}
		for row: Dictionary in port.objects.combatants:
			if row.observed_id == 0:
				me = row
			elif row.observed_id == foe_id:
				foe = row
		if foe.is_empty():
			break
		var apart := Vector2(me.position - foe.position) * UNIT_M
		if not saw_charge and apart.length() > 2.25:
			port.set_move(-apart.normalized())
		else:
			port.set_move(Vector2.ZERO)
		port.advance(dt)
		port.observe()
		for row: Dictionary in port.objects.combatants:
			if row.observed_id == foe_id:
				foe = row
		if foe.is_empty():
			break
		var tick: int = port.snapshot.tick
		var at := Vector3(foe.position.x * UNIT_M, 0.0, foe.position.y * UNIT_M)
		var span := float(foe.phase_end_tick - foe.phase_start_tick) * TICK if foe.phase_end_tick > foe.phase_start_tick else 0.0
		var progress := clampf(float(tick - foe.phase_start_tick) / float(foe.phase_end_tick - foe.phase_start_tick), 0.0, 1.0) if span > 0.0 else 0.0
		beetle.present(at, foe, progress, span, tick * TICK)
		var shown: Dictionary = beetle.observe()
		if foe.phase == "windup" and foe.get("tell", {}).get("rush_ticks", 0) > 0:
			if foe.has("hp") or foe.has("max_hp"):
				WorldPort.content_root = old_root
				return _done([beetle], "edited WorldPort leaked private hp")
			if not saw_charge:
				if int(foe.tell.rush_ticks) != 24:
					WorldPort.content_root = old_root
					return _done([beetle], "edited WorldPort reported rush_ticks=%s instead of 24" % foe.tell.rush_ticks)
				saw_charge = true
				charge_start = foe.phase_start_tick
				charge_end = foe.phase_end_tick
			var left_ticks := charge_end - tick
			var moved := Vector2(at.x - prev_pos.x, at.z - prev_pos.z).length() if prev_pos.is_finite() else 0.0
			if left_ticks == 24:
				if shown.has("leap") or absf(shown.at - marks.telegraph_hold) > 0.002:
					WorldPort.content_root = old_root
					return _done([beetle], "edited WorldPort leaped early at left=%d: %s" % [left_ticks, shown])
			elif left_ticks < 24 and moved > 0.01 and not saw_push_on_move:
				if shown.get("leap", "") != "push":
					WorldPort.content_root = old_root
					return _done([beetle], "edited WorldPort did not push on first ram tick (left=%d, progress=%.2f): %s" % [left_ticks, progress, shown])
				saw_push_on_move = true
			if shown.get("leap", "") == "flight":
				saw_flight = true
			if left_ticks <= 24:
				Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
		elif saw_charge and foe.phase == "strike":
			Probe.track(beetle.skeleton, tibias, 0.0, BEARING, tick * TICK, stances)
			var low := Probe.lowest(beetle.skeleton, 0, tibias)
			var down := 0
			for bone: String in tibias:
				down += 1 if low[bone] <= BEARING else 0
			if down < 3:
				WorldPort.content_root = old_root
				return _done([beetle], "edited WorldPort landed on %d soles" % down)
			saw_land = true
			break
		prev_pos = at
	WorldPort.content_root = old_root
	var world_slid := Probe.slip(stances, true)
	print("edited WorldPort rush (40, 24): span=%d ticks, push_on_move=%s, flight=%s, land=%s, slid %.4f m (raw %.4f m)" % [
		charge_end - charge_start, saw_push_on_move, saw_flight, saw_land, world_slid, stances.get("raw", 0.0)])
	if not (saw_charge and saw_push_on_move and saw_flight and saw_land):
		return _done([beetle], "edited WorldPort missed charge beat: charge=%s push=%s flight=%s land=%s" % [
			saw_charge, saw_push_on_move, saw_flight, saw_land])
	if world_slid > SKATE or stances.get("raw", 0.0) > SKATE:
		return _done([beetle], "edited WorldPort charge slid %.4f m" % stances.get("raw", 0.0))
	return _done([beetle], "")
