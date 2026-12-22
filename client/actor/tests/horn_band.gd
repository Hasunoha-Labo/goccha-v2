extends "res://actor/tests/creature_figure_test.gd"
## Measures, without judging, how near the drawn horn and head end to the posed hero all along
## the edge of #120's horn line: one row a place, as the rules call it and as it is drawn, for
## a hero who has stopped and for one still running and drawn a tick behind. Not a smoke test:
## godot --headless --script res://actor/tests/horn_band.gd

const AHEAD := [0.47, 0.55, 0.6, 0.65, 0.7, 0.76, 0.82, 0.88, 0.92]
const ACROSS := [0.16, 0.2, 0.24, 0.26, 0.28, 0.3, 0.33, 0.36, 0.42]


func _run() -> void:
	var horn: Dictionary = EnemyRecord.of("iron_beetle").attack.contact
	var near: float = horn.near_units * UNIT_M
	var near_half: float = horn.near_half_width_units * UNIT_M
	var far: float = horn.far_units * UNIT_M
	var far_half: float = horn.far_half_width_units * UNIT_M
	var standing := _hero_at("Idle_Ready", 0.0)
	var strides: Array[Array] = []
	for i in [0, 2, 4]:
		strides.append([_hero_at("Run_Forward", i * 0.2), PI / 2.0])
	print("attack\tahead\tacross\trule\tstopped_lunge\tstopped_least\tstopped_most\trunning_lunge\trunning_least\trunning_most\treads")
	for mps: float in [0.0, RAM_MPS]:
		for ahead: float in AHEAD:
			for across: float in ACROSS:
				if Vector2(across, ahead).length() > REACH_M:
					continue
				var half := lerpf(near_half, far_half, clampf((ahead - near) / (far - near), 0.0, 1.0))
				var place := ["", ahead / UNIT_M, across / UNIT_M, across <= half, mps]
				var still := _nearest(place, true, [[standing, PI + atan2(across, ahead)], [standing, PI / 2.0]])
				var running := _nearest(place, false, strides)
				var reads := "ok"
				if place[3] and maxf(still.far, running.far) > TOUCH:
					reads = "HIT SHORT"
				elif not place[3] and minf(still.near, running.near) <= TOUCH:
					reads = "MISS TOUCHES"
				print("%s\t%.2f\t%.2f\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%s" % ["charge" if mps > 0.0 else "stand", ahead, across,
					"hit" if place[3] else "miss", still.lunge, still.near, still.far, running.lunge, running.near, running.far, reads])
	print("GOCCHA_HORN_BAND_OK")
	quit()
