extends RefCounted
## Films of what onward.gd shows (#265, #74): what the rules would hand out, by a list of orders, once as the game opens on it and once close by.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Onward := preload("res://wildlife/onward.gd")
const Blow := preload("res://wildlife/blow.gd")
const CombatEffects := preload("res://explore/combat_effects.gd")
const CombatView := preload("res://explore/combat_view.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const FallBlow := preload("res://actor/fall_blow.gd")
const FPS := 60
## What its feet hold on the ground: no change of its velocity is quicker, whether it sets off, stops, turns or does two of them at once [m/s²]. For now, by the kind.
const GRIP := {"fox": 12.0, "rabbit": 20.0, "deer": 9.0, "wolf": 10.0, "boar": 8.5, "bear": 6.5}
## [for how long [s], how fast it wants to go [m/s], degrees a second to its left, what it is at].
const COURSES := {
	"fox": [[0.4, 0.0, 0.0, ""], [1.4, 0.39, 0.0, ""], [0.5, 6.0, 0.0, ""], [0.3, 6.0, -110.0, ""], [2.75, 6.0, 110.0, ""], [0.2, 6.0, 0.0, ""], [1.8, 0.0, 0.0, ""]],
	"rabbit": [[2.0, 0.0, 0.0, "feeding"], [1.6, 0.0, 0.0, "looking"], [1.4, 0.0, 0.0, "feeding"], [0.3, 6.0, 0.0, ""], [0.55, 6.0, 190.0, ""], [1.0, 6.0, -190.0, ""], [0.45, 6.0, 190.0, ""], [1.5, 0.0, 0.0, "looking"]],
	"deer": [[0.35, 0.0, 0.0, ""], [0.75, 0.5, 0.0, ""], [0.75, 7.0, 0.0, ""], [2.50, 7.0, 120.0, ""], [1.45, 0.0, 0.0, ""]],
	"wolf": [[0.35, 0.0, 0.0, ""], [0.80, 0.57, 0.0, ""], [0.70, 7.0, 0.0, ""], [2.50, 7.0, 110.0, ""], [1.45, 0.0, 0.0, ""]],
	"boar": [[0.35, 0.0, 0.0, ""], [0.85, 0.56, 0.0, ""], [0.65, 6.0, 0.0, ""], [2.45, 6.0, 105.0, ""], [1.40, 0.0, 0.0, ""]],
	"bear": [[0.35, 0.0, 0.0, ""], [0.75, 0.35, 0.0, ""], [0.90, 6.0, 0.0, ""], [2.35, 6.0, 108.0, ""], [1.45, 0.0, 0.0, ""]],
}
## Where it begins, over the ground from the middle of the picture [m right, m back], and headed how far from the right [degrees]; and where the hero stands.
const FROM := {
	"fox": [-4.1, -3.0, 44.0], "rabbit": [-4.4, -2.2, 0.0],
	"deer": [-4.3, -2.4, -18.0], "wolf": [-4.4, -1.9, -22.0], "boar": [-4.0, -2.2, -22.0], "bear": [-4.4, -2.2, -18.0],
}
const HERO := {
	"fox": [-1.7, 1.8], "rabbit": [-2.6, 1.3],
	"deer": [-2.4, 2.4], "wolf": [-2.4, 2.2], "boar": [-2.8, 2.0], "bear": [-1.5, 2.4],
}


func film(film_: Object, wanted: Array[String], views: Array) -> void:
	for id in wanted:
		var row: Dictionary = Wildlife.kind(id).bodies[0]
		var size: Array = row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var right: Vector3 = film_._across()
		var back := Vector3(right.z, 0, -right.x)
		film_._title.text = Wildlife.kind(id).name_ja
		film_.view.player.position = film_._on(film_._spot + right * float(HERO[id][0]) + back * float(HERO[id][1]))
		var frame := 0
		for shot: String in views:
			var folder := "%s_%s" % [id, shot] if film_._split else id
			DirAccess.make_dir_recursive_absolute("%s/%s" % [film_.OUT, folder])
			if film_._split:
				frame = 0
			var node := Wildlife.body(id, row.stage)
			film_.view.add_child(node)
			var one := Onward.new(row, node, 7)
			var at: Vector3 = film_._spot + right * float(FROM[id][0]) + back * float(FROM[id][1])
			var heading := atan2(right.x, right.z) + deg_to_rad(FROM[id][2])
			var now := 0.0
			for moment: Array in moments(COURSES[id], heading, GRIP[id]):
				var goes: Vector3 = moment[0]
				if goes.length() > Onward.STANDS:
					heading = atan2(goes.x, goes.z)
				at += goes / FPS
				now += 1.0 / FPS
				node.position = film_._on(at)
				node.rotation.y = heading
				one.show(1.0 / FPS, goes.length(), heading, moment[1], now)
				if shot == "near":
					# It goes with the animal and stops with it: an eye that comes after makes what stands slide.
					film_._look(Vector3(at.x, film_._spot.y, at.z), maxf(1.3, 3.6 * length), -45.0, 24.0, float(row.high_m[1]) * 0.45)
				else:
					film_._look(film_._spot, film_.PLAY)
				frame += 1
				film_.view.terrain.run_wind(1.0 / FPS)
				await RenderingServer.frame_post_draw
				film_._save(film_.root.get_texture().get_image(), "%s/frame_%04d.png" % [folder, frame])
			node.free()
			if film_._split:
				print("video frames: %s %d at %d fps" % [folder, frame, FPS])
		if not film_._split:
			print("video frames: %s %d at %d fps" % [id, frame, FPS])


## Courses for condition 6 (eating + raising head; wolf/fox stalking + bursting into run + running bite).
const ACTS := {
	"deer": [[2.9, 0.0, 0.0, "feeding"], [2.6, 0.0, 0.0, "looking"]],
	"boar": [[2.9, 0.0, 0.0, "feeding"], [2.6, 0.0, 0.0, "looking"]],
	"bear": [[2.9, 0.0, 0.0, "feeding"], [2.6, 0.0, 0.0, "looking"]],
	"wolf": [[0.85, 0.0, 0.0, "looking"], [1.95, 0.45, 0.0, "stalk"], [0.62, 7.0, 0.0, "stalk"], [0.68, 5.5, -115.0, ""], [1.40, 0.0, 0.0, ""]],
	"fox": [[0.35, 0.0, 0.0, ""], [2.35, 1.2, 0.0, "low"], [0.95, 6.0, 0.0, ""], [0.65, 5.0, -95.0, ""], [0.90, 0.0, 0.0, ""]],
}


func film_acts(film_: Object, wanted: Array[String], views: Array) -> void:
	for id in wanted:
		if id not in ACTS:
			film_._failure = "no acts course for %s" % id
			return
		var row: Dictionary = Wildlife.kind(id).bodies[0]
		if id == "fox":
			await _film_fox_hunt(film_, row, views)
			continue
		var size: Array = row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var right: Vector3 = film_._across()
		var back := Vector3(right.z, 0, -right.x)
		film_._title.text = Wildlife.kind(id).name_ja
		var frame := 0
		var is_wolf := (id == "wolf")
		for shot: String in views:
			var folder := "%s_%s" % [id, shot] if film_._split else id
			DirAccess.make_dir_recursive_absolute("%s/%s" % [film_.OUT, folder])
			if film_._split:
				frame = 0
			var node := Wildlife.body(id, row.stage)
			film_.view.add_child(node)
			var effects := CombatEffects.new()
			film_.view.add_child(effects)
			var one := Onward.new(row, node, 7)
			var start_at: Vector3 = film_._spot + (right * -3.3 + back * -0.35 if is_wolf else Vector3.ZERO)
			var at := start_at
			var heading := atan2(right.x, right.z) + deg_to_rad(18.0 if is_wolf else -18.0)
			var ahead := Vector3(sin(heading), 0.0, cos(heading))
			var all_m := moments(ACTS[id], heading, GRIP[id])
			# For wolf, place the hero tangent to the peel-off arc so the running bite snaps right at them while the body clears cleanly.
			var bite_ticks := 8
			var bite_start := -1
			var bite_hit := -1
			var hero_pos: Vector3
			var hero_face := heading + PI
			var hit_ahead := ahead
			var hit_left := Vector3(ahead.z, 0.0, -ahead.x)
			if is_wolf:
				bite_hit = roundi((0.85 + 1.95 + 0.62 + 0.14) * FPS)
				bite_start = bite_hit - roundi(bite_ticks / Blow.TICKS * FPS)
				var hit_pos := start_at
				for idx in mini(bite_hit + 1, all_m.size()):
					hit_pos += (all_m[idx][0] as Vector3) / FPS
				var g_hit: Vector3 = all_m[bite_hit][0]
				var h_hit := atan2(g_hit.x, g_hit.z)
				hit_ahead = Vector3(sin(h_hit), 0.0, cos(h_hit))
				hit_left = Vector3(hit_ahead.z, 0.0, -hit_ahead.x)
				hero_face = h_hit + PI
				hero_pos = film_._on(hit_pos + hit_ahead * (float(row.reach_m.get("bite", 0.6)) - 0.04) + hit_left * 0.44)
			else:
				hero_pos = film_._on(film_._spot - right * (0.65 + length * 0.55) + back * 0.4)
			film_.view.player.position = hero_pos
			film_.view.player.rotation.y = hero_face
			film_.view.player.struck = null
			film_.view.player.present_combat({"phase": "idle", "heading": hero_face}, 0.0, true)
			var now := 0.0
			var hit_fired := false
			var sway: StruckSway = null
			var hit_tick := 100
			var hold := CombatView.HOLDS.hurt
			var hold_left := 0.0
			var since_hit := -1.0
			for idx in all_m.size():
				var moment: Array = all_m[idx]
				var goes: Vector3 = moment[0]
				if is_wolf and idx == bite_start:
					one.bite(bite_ticks)
				var shake := Vector3.ZERO
				if is_wolf and idx >= bite_hit and bite_hit >= 0:
					if not hit_fired:
						hit_fired = true
						hold_left = hold
						since_hit = 0.0
						effects.impact(false, 1.0, hit_tick, 0, film_.view.player)
						sway = StruckSway.new()
						var fb := FallBlow.unseen(hero_face, 0.14, 0.55)
						fb.toward = hit_ahead
						fb.motion = hit_ahead
						fb.force = 1.15
						sway.take(hit_tick, fb, 1.0)
						sway.stop(hit_tick, hold * Blow.TICKS)
						film_.view.player.struck = sway
					else:
						since_hit += 1.0 / FPS
					var clock_ticks := hit_tick + since_hit * Blow.TICKS
					effects.update(clock_ticks, Blow.TICKS)
					sway.look({"phase": "hurt" if since_hit < 0.35 else "idle", "phase_start_tick": hit_tick, "phase_end_tick": hit_tick + 22}, clock_ticks, Blow.TICKS)
					film_.view.player.present_combat({"phase": "hurt" if since_hit < 0.35 else "idle", "heading": hero_face}, clampf(since_hit / 0.35, 0.0, 1.0), false)
					if since_hit < 0.16:
						var amp := exp(-since_hit / 0.065)
						shake = right * sin(since_hit * 105.0) * 0.022 * amp + Vector3.UP * cos(since_hit * 130.0) * 0.012 * amp
				if hold_left > 0.0:
					hold_left = maxf(0.0, hold_left - 1.0 / FPS)
				else:
					if goes.length() > Onward.STANDS:
						heading = atan2(goes.x, goes.z)
					at += goes / FPS
					now += 1.0 / FPS
					node.position = film_._on(at)
					node.rotation.y = heading
					one.show(1.0 / FPS, goes.length(), heading, moment[1], now)
				if shot == "near":
					film_._look(Vector3(at.x, film_._spot.y, at.z) + shake, maxf(1.3, (3.85 if is_wolf else 3.6) * length), -45.0, 22.0, float(row.high_m[1]) * 0.45)
				else:
					film_._look(film_._spot + shake, film_.PLAY)
				frame += 1
				film_.view.terrain.run_wind(1.0 / FPS)
				await RenderingServer.frame_post_draw
				film_._save(film_.root.get_texture().get_image(), "%s/frame_%04d.png" % [folder, frame])
			effects.clear()
			effects.free()
			film_.view.player.struck = null
			film_.view.player.present_combat({"phase": "idle", "heading": hero_face}, 0.0, true)
			node.free()
			if film_._split:
				print("video frames: %s %d at %d fps" % [folder, frame, FPS])
		if not film_._split:
			print("video frames: %s %d at %d fps" % [id, frame, FPS])


## Fox hunt film: stalk (`low`, 1.2 m/s) -> seamless run -> running bite on a live rabbit ahead.
## In `near` view, records side profile followed by front-quarter view into one folder.
func _film_fox_hunt(film_: Object, row: Dictionary, views: Array) -> void:
	var right: Vector3 = film_._across()
	var back := Vector3(right.z, 0, -right.x)
	var size: Array = row.size_m
	var length := maxf(size[0], maxf(size[1], size[2]))
	var rabbit_row: Dictionary = Wildlife.kind("rabbit").bodies[0]
	film_._title.text = Wildlife.kind("fox").name_ja
	var base_heading := atan2(right.x, right.z) + deg_to_rad(10.0)
	var start_at: Vector3 = film_._spot + right * -4.2 + back * -0.45
	var all_m := moments(ACTS["fox"], base_heading, GRIP["fox"])
	var bite_ticks := 6
	var bite_hit := roundi((0.35 + 2.35 + 0.85) * FPS)
	var bite_start := bite_hit - roundi(bite_ticks / Blow.TICKS * FPS)
	var hit_pos := start_at
	for idx in mini(bite_hit + 1, all_m.size()):
		hit_pos += (all_m[idx][0] as Vector3) / FPS
	var g_hit: Vector3 = all_m[bite_hit][0]
	var h_hit := atan2(g_hit.x, g_hit.z)
	var hit_ahead := Vector3(sin(h_hit), 0.0, cos(h_hit))
	var rabbit_course := [
		[2.25, 0.0, 0.0, "feeding"],
		[0.60, 0.0, 0.0, "looking"],
		[0.70, 4.2, 0.0, ""],
		[0.55, 5.5, 130.0, ""],
		[1.10, 0.0, 0.0, "looking"],
	]
	var rabbit_m := moments(rabbit_course, h_hit, GRIP["rabbit"])
	var rabbit_travel := Vector3.ZERO
	for idx in mini(bite_hit + 1, rabbit_m.size()):
		rabbit_travel += (rabbit_m[idx][0] as Vector3) / FPS
	var rabbit_start := hit_pos + hit_ahead * (float(row.reach_m.get("bite", 0.414)) + 0.14) - rabbit_travel
	var hero_pos: Vector3 = film_._on(film_._spot + right * -1.8 + back * 2.2)
	var frame := 0
	for shot: String in views:
		var folder := "fox_%s" % shot if film_._split else "fox"
		DirAccess.make_dir_recursive_absolute("%s/%s" % [film_.OUT, folder])
		if film_._split:
			frame = 0
		var passes: Array = [["side", rad_to_deg(base_heading) - 84.0, 14.0], ["quarter", rad_to_deg(base_heading) - 30.0, 15.0]] if shot == "near" else [["play", -45.0, 39.0]]
		for pass_info: Array in passes:
			var pass_name: String = pass_info[0]
			var cam_yaw: float = pass_info[1]
			var cam_pitch: float = pass_info[2]
			var pass_offset := frame
			var node := Wildlife.body("fox", row.stage)
			film_.view.add_child(node)
			var r_node := Wildlife.body("rabbit", rabbit_row.stage)
			film_.view.add_child(r_node)
			var effects := CombatEffects.new()
			film_.view.add_child(effects)
			var one := Onward.new(row, node, 7)
			var rabbit := Onward.new(rabbit_row, r_node, 11)
			film_.view.player.position = hero_pos
			film_.view.player.rotation.y = atan2(-back.x, -back.z)
			film_.view.player.struck = null
			film_.view.player.present_combat({"phase": "idle", "heading": film_.view.player.rotation.y}, 0.0, true)
			var at := start_at
			var heading := base_heading
			var r_at := rabbit_start
			var r_heading := h_hit
			var now := 0.0
			var hit_fired := false
			var since_hit := -1.0
			var run_switch := -1
			var stalk_start := -1
			var prev_clip := ""
			for idx in all_m.size():
				var moment: Array = all_m[idx]
				var goes: Vector3 = moment[0]
				if idx == bite_start:
					one.bite(bite_ticks)
				if goes.length() > Onward.STANDS:
					heading = atan2(goes.x, goes.z)
				at += goes / FPS
				now += 1.0 / FPS
				node.position = film_._on(at)
				node.rotation.y = heading
				one.show(1.0 / FPS, goes.length(), heading, moment[1], now)
				if stalk_start < 0 and one.clip == "stalk":
					stalk_start = idx
				if run_switch < 0 and prev_clip == "stalk" and one.clip == "run":
					run_switch = idx
				prev_clip = one.clip
				var rm: Array = rabbit_m[mini(idx, rabbit_m.size() - 1)]
				var r_goes: Vector3 = rm[0]
				if r_goes.length() > Onward.STANDS:
					r_heading = atan2(r_goes.x, r_goes.z)
				r_at += r_goes / FPS
				r_node.position = film_._on(r_at)
				r_node.rotation.y = r_heading
				rabbit.show(1.0 / FPS, r_goes.length(), r_heading, rm[1], now)
				if idx >= bite_hit and shot == "play":
					if not hit_fired:
						hit_fired = true
						since_hit = 0.0
						effects.impact(false, 0.85, 100, 0, r_node)
					else:
						since_hit += 1.0 / FPS
					effects.update(100.0 + since_hit * Blow.TICKS, Blow.TICKS)
				if shot == "near":
					var aim := Vector3(at.x, film_._spot.y, at.z) + Vector3(sin(heading), 0.0, cos(heading)) * 0.12
					film_._look(aim, maxf(1.3, 2.75 * length), cam_yaw, cam_pitch, 0.19)
				else:
					film_._look(film_._spot, film_.PLAY)
				frame += 1
				await RenderingServer.frame_post_draw
				film_._save(film_.root.get_texture().get_image(), "%s/frame_%04d.png" % [folder, frame])
			print("fox_acts_marks: pass=%s offset=%d stalk_start=%d run_switch=%d bite_start=%d bite_hit=%d total=%d" % [pass_name, pass_offset, stalk_start, run_switch, bite_start, bite_hit, all_m.size()])
			effects.clear()
			effects.free()
			r_node.free()
			node.free()
		if film_._split:
			print("video frames: %s %d at %d fps" % [folder, frame, FPS])
	if not film_._split:
		print("video frames: fox %d at %d fps" % [frame, FPS])


## What the rules would hand out from one frame to the next, from what it wants: [its velocity [m/s], what it is at].
static func moments(course: Array, heading: float, grip: float) -> Array:
	var out := []
	var goes := Vector3.ZERO
	for order: Array in course:
		for i in roundi(order[0] * FPS):
			heading += deg_to_rad(order[2]) / FPS
			goes = goes.move_toward(Vector3(sin(heading), 0.0, cos(heading)) * float(order[1]), grip / FPS)
			# It is on its way as long as it still goes, whatever it means to do then, except stalking which is a way of going.
			var stands := goes.length() <= Onward.STANDS
			out.append([goes, order[3] if order.size() > 3 and (stands != (order[3] in ["stalk", "low"])) else ""])
	return out
