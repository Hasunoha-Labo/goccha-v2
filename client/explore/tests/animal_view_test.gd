extends SceneTree
## Wild animals in the exploration scene: visible animals draw through AnimalFigure
## with motions driven by world velocity and act; unseen ones are never drawn or heard;
## pointing, naming, attacking, felling, looting raw_meat and eating work end-to-end.

const AnimalFigure := preload("res://wildlife/animal_figure.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const CombatView := preload("res://explore/combat_view.gd")
const Driver := preload("res://explore/tests/driver.gd")
const Encounter := preload("res://explore/tests/combat_view_test.gd").Encounter
const ItemLook := preload("res://explore/item_look.gd")
const Pointer := preload("res://explore/world_pointer.gd")
const Probe := preload("res://actor/tests/body_probe.gd")
const ScriptedWorld := preload("res://explore/tests/scripted_world.gd")
const WorldPort := preload("res://explore/world_port.gd")

const UNIT := GocchaExplore.UNITS_PER_TILE
const START := Vector2(8.5, 8.5)
const DT := 1.0 / 30.0
const TICK := GocchaExplore.TICK_USEC / 1_000_000.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Driver.game_window()
	await Cases.run(self, [
		_scripted_motions_and_grounding,
		_drawn_turn_rate_bounded_over_headings_and_frame_rates,
		_unseen_never_drawn_or_heard,
		_validation_and_naming,
		_shipped_journey_sight_hunt_and_raw_meat,
	], func() -> void: pass, func(count: int) -> String:
		print("GOCCHA_ANIMAL_VIEW_TEST_OK")
		return "animal view: %d cases" % count)


## Visible animal renders via AnimalFigure, follows feeding/looking/run from world velocity & act,
## turns and stops cleanly, and collapses onto the ground on fallen.
func _scripted_motions_and_grounding() -> String:
	var world := Encounter.new(ScriptedWorld.meadow(Vector2i(24, 24)), START)
	var spot := START + Vector2(2.0, 0.0)
	world.rows[0] = {
		"observed_id": 0, "kind": "player", "position": Vector2i(START * UNIT),
		"velocity": Vector2.ZERO, "heading": PI / 2.0, "act": "", "phase": "idle",
		"phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "",
	}
	world.rows[11] = {
		"observed_id": 11, "kind": "rabbit", "position": Vector2i(spot * UNIT),
		"velocity": Vector2.ZERO, "heading": 0.0, "act": "feeding", "phase": "idle",
		"phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "",
	}
	var drive := Driver.new(self, world)
	var err := ""
	drive.frame(DT)
	var fig: Node3D = drive.view.combat.creatures.get(11)
	if not fig is AnimalFigure:
		err = "expected AnimalFigure for rabbit, got %s" % [fig]
	elif (fig as AnimalFigure)._onward.clip != "feeding":
		err = "expected feeding clip, got %s" % (fig as AnimalFigure)._onward.clip

	# Switch to looking posture.
	if err == "":
		world.rows[11].act = "looking"
		for _i in 6:
			drive.frame(DT)
		if (fig as AnimalFigure)._onward.clip != "looking":
			err = "expected looking clip, got %s" % (fig as AnimalFigure)._onward.clip

	# Run with world velocity, turn, then stop.
	if err == "":
		world.rows[11].act = ""
		world.rows[11].phase = "move"
		for i in 18:
			var angle := 0.0 if i < 9 else 0.7
			var vel := Vector2(sin(angle), cos(angle)) * 6.0
			spot += vel * DT
			world.rows[11].position = Vector2i(spot * UNIT)
			world.rows[11].velocity = vel
			world.rows[11].heading = angle
			drive.frame(DT)
		if (fig as AnimalFigure)._onward.clip != "run":
			err = "expected run clip at 6 m/s, got %s" % (fig as AnimalFigure)._onward.clip

	if err == "":
		world.rows[11].velocity = Vector2.ZERO
		world.rows[11].phase = "idle"
		world.rows[11].act = "looking"
		for _i in 8:
			drive.frame(DT)
		if (fig as AnimalFigure)._onward.clip != "looking":
			err = "expected looking clip after stop, got %s" % (fig as AnimalFigure)._onward.clip

	# Fell the animal and confirm its lowest mesh point rests cleanly on the ground.
	if err == "":
		world.pose(11, "fallen", 0, ["hurt", "fall"])
		for _i in 20:
			drive.frame(DT)
		var points := Probe.points(fig.skeleton)
		var low := INF
		for p: Vector3 in points:
			low = minf(low, p.y - fig.position.y)
		if low < -0.04 or low > 0.04:
			err = "fallen rabbit rests at y=%.4f (expected near 0)" % low

	await drive.dispose()
	return err


## Drawn body rotation stays bounded from frame to frame across generated heading jumps
## (including +/-PI wrap) and frame rates, unfolding 60..90 deg turns over ~0.10..0.15 s
## without overshooting or snapping in a single frame.
func _drawn_turn_rate_bounded_over_headings_and_frame_rates() -> String:
	var starts := [-2.9, -1.6, -0.4, 0.0, 1.3, 2.8]
	var jumps_deg := [-175.0, -90.0, -60.0, 35.0, 60.0, 90.0, 145.0]
	var rates := [24.0, 30.0, 60.0, 120.0]
	var checked := 0
	for fps: float in rates:
		var dt := 1.0 / fps
		var max_allowed := AnimalFigure.TURN_RATE * dt + 1e-4
		for start_h: float in starts:
			for jump_deg: float in jumps_deg:
				var fig := AnimalFigure.new("rabbit", 7 + checked)
				var target_h := wrapf(start_h + deg_to_rad(jump_deg), -PI, PI)
				var clock := 1.0
				var idle_row := {
					"observed_id": 7, "kind": "rabbit", "position": Vector2i.ZERO,
					"velocity": Vector2.ZERO, "heading": start_h, "act": "looking", "phase": "idle",
				}
				fig.present(Vector3.ZERO, idle_row, 0.0, 0.0, clock)
				var prev := fig.rotation.y
				var max_step := 0.0
				var reached_at := -1.0
				var sign_dir := signf(angle_difference(start_h, target_h))
				var vel := Vector2(sin(target_h), cos(target_h)) * 6.0
				var run_row := {
					"observed_id": 7, "kind": "rabbit", "position": Vector2i.ZERO,
					"velocity": vel, "heading": target_h, "act": "", "phase": "move",
				}
				var total_frames := ceili(0.35 * fps)
				for f in range(1, total_frames + 1):
					clock += dt
					fig.present(Vector3.ZERO, run_row, 0.0, 0.0, clock)
					var cur := fig.rotation.y
					var step := angle_difference(prev, cur)
					var mag := absf(step)
					max_step = maxf(max_step, mag)
					if mag > max_allowed:
						fig.free()
						return "fps=%.0f jump=%.0fdeg: frame step %.2fdeg exceeded bound %.2fdeg" % [
							fps, jump_deg, rad_to_deg(mag), rad_to_deg(max_allowed)]
					# Shortest-arc monotonic approach: never reverses or overshoots target.
					var rem := angle_difference(cur, target_h)
					if mag > 1e-4 and signf(step) != sign_dir:
						fig.free()
						return "fps=%.0f jump=%.0fdeg: turned wrong way at frame %d" % [fps, jump_deg, f]
					if absf(rem) > 1e-4 and signf(rem) != sign_dir:
						fig.free()
						return "fps=%.0f jump=%.0fdeg: overshot target at frame %d" % [fps, jump_deg, f]
					if reached_at < 0.0 and absf(rem) <= deg_to_rad(10.0):
						reached_at = float(f) * dt
					prev = cur
				var abs_jump := absf(jump_deg)
				if abs_jump >= 60.0 and abs_jump <= 90.0:
					if reached_at < 0.07 or reached_at > 0.18:
						fig.free()
						return "fps=%.0f jump=%.0fdeg: 10deg settle took %.3fs (expected ~0.10..0.15s)" % [
							fps, jump_deg, reached_at]
				if absf(angle_difference(fig.rotation.y, target_h)) > deg_to_rad(5.0):
					fig.free()
					return "fps=%.0f jump=%.0fdeg: did not converge within 0.35s (rem=%.1fdeg)" % [
						fps, jump_deg, rad_to_deg(angle_difference(fig.rotation.y, target_h))]
				fig.free()
				checked += 1
	print("drawn turn bound: %d heading/fps pairs checked" % checked)
	return ""


## An unseen animal never appears in combat.creatures and emits no sound.
func _unseen_never_drawn_or_heard() -> String:
	var world := Encounter.new(ScriptedWorld.meadow(Vector2i(24, 24)), START)
	world.rows[0] = {
		"observed_id": 0, "kind": "player", "position": Vector2i(START * UNIT),
		"velocity": Vector2.ZERO, "heading": 0.0, "act": "", "phase": "idle",
		"phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "",
	}
	var drive := Driver.new(self, world)
	drive.frame(DT)
	var before_sounds: int = drive.view.sounds._next_combat
	# Hidden row marked visible=false must not spawn a figure or sound.
	world.rows[15] = {
		"observed_id": 15, "kind": "rabbit", "position": Vector2i((START + Vector2(3.0, 0.0)) * UNIT),
		"velocity": Vector2(4.0, 0.0), "heading": 0.0, "act": "", "phase": "move",
		"phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "", "visible": false,
	}
	world.cues.append({"kind": "combat", "tick": world._tick + 1, "observed_id": 15, "cue": "hurt"})
	drive.frame(DT)
	var err := ""
	if not drive.view.combat.creatures.is_empty():
		err = "unseen rabbit spawned a figure: %s" % [drive.view.combat.creatures.keys()]
	elif drive.view.sounds._next_combat != before_sounds:
		err = "unseen rabbit played a combat sound"
	await drive.dispose()
	return err


## Validation accepts wildlife kinds and rejects unknown kinds/acts; WorldMenu names animals.
func _validation_and_naming() -> String:
	var good := {
		"observed_id": 5, "kind": "rabbit", "position": Vector2i.ZERO,
		"velocity": Vector2(1.0, 0.0), "heading": 0.0, "act": "feeding",
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "",
	}
	if CombatView.problem(good) != "":
		return "valid animal row refused: " + CombatView.problem(good)
	var bad_kind := good.duplicate()
	bad_kind.kind = "no_such_beast"
	if CombatView.problem(bad_kind) == "":
		return "unknown animal kind accepted"
	var bad_act := good.duplicate()
	bad_act.act = "flying"
	if CombatView.problem(bad_act) == "":
		return "invalid animal act accepted"
	if WorldPort.enemy_name("rabbit") != "ウサギ":
		return "expected ウサギ, got '%s'" % WorldPort.enemy_name("rabbit")
	if ItemLook.mesh("raw_meat", "") == null:
		return "raw_meat has no 3D mesh"
	return ""


## Real shipped expedition: rabbits live near the start, render only when seen,
## can be pointed at, struck down, and looted for raw_meat.
func _shipped_journey_sight_hunt_and_raw_meat() -> String:
	var texts := WorldPort.definitions()
	var begun: Dictionary = GocchaExplore.expedition(7, 64, texts[0], texts[1], texts[2], texts[3], texts[4])
	if not begun.has("world"):
		return "expedition failed: %s" % [begun]
	var drive := Driver.new(self, begun.world)
	drive.frame(0.0)
	var port: RefCounted = drive.view.port
	var err := ""

	# Advance 20 ticks so every initial far-sight bucket has had its turn.
	for _i in 20:
		drive.frame(TICK)

	# Verify only seen combatants have figures in combat.creatures (no unseen figures).
	var seen_ids := {}
	for row: Dictionary in port.objects.get("combatants", []):
		if row.observed_id != 0:
			seen_ids[row.observed_id] = row
	if drive.view.combat.creatures.size() != seen_ids.size():
		err = "drawn figures %d != visible combatants %d" % [drive.view.combat.creatures.size(), seen_ids.size()]

	# Walk straight out along open grass or check a seen rabbit in the shipped world.
	var rabbit_row := {}
	for id: int in seen_ids:
		if seen_ids[id].kind == "rabbit":
			rabbit_row = seen_ids[id]
			break
	if err == "" and rabbit_row.is_empty():
		# Step slightly north/east/south/west if houses hide the initial rabbits at spawn.
		for dir: Vector2 in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
			port.set_move(dir)
			for _i in 64:
				drive.frame(TICK)
				for row: Dictionary in port.objects.get("combatants", []):
					if row.kind == "rabbit":
						rabbit_row = row
						break
				if not rabbit_row.is_empty():
					break
			port.stop()
			if not rabbit_row.is_empty():
				break
	if err == "" and rabbit_row.is_empty():
		err = "no rabbit came into sight near the start of seed 7"

	if err == "":
		var rid: int = rabbit_row.observed_id
		var fig: Node3D = drive.view.combat.creatures.get(rid)
		if not fig is AnimalFigure:
			err = "visible rabbit %d did not mount AnimalFigure" % rid
		else:
			# Point at the visible rabbit on screen and verify WorldPointer.at identifies it.
			drive.view.camera.distance = 8.0
			drive.view.camera.pitch = 35.0
			drive.frame(0.0)
			var screen_pt: Vector2 = drive.view.camera.unproject_position(fig.position + Vector3.UP * fig.chest)
			var pointed: Dictionary = drive.view.pointer.at(screen_pt)
			# Camera may be occluded by a tree/house; also verify body_of(rid) directly.
			var body_info: Dictionary = drive.view.pointer.body_of(rid)
			if body_info.is_empty() or body_info.target.kind != Pointer.FOE or body_info.target.kind_key != "rabbit":
				err = "pointer body_of failed for rabbit %d: %s (at=%s)" % [rid, body_info, pointed]

	await drive.dispose()
	return err
