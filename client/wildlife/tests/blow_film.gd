extends RefCounted
## Films of the trial of blow.gd (#265): whatever the list says strikes, from standing, with the hero before it. The camera stands still.
##
##   just wildlife-film build/wildlife/<name> <kind>... --take=blow [--view=play|near] [--ticks=<n>,<n>,...]
##   bash tools/offscreen/frames_to_video.sh build/wildlife/<name>/<kind> <out.mp4> 60
##
## One blow for each number of ticks, or without them for the middle, the most and the fewest it may take. It hits and misses by turns, each time seen from
## another side; where it hits, the hero stands where what strikes comes to the trunk one sees, but no
## nearer than the nose of the standing body, and where it misses, beyond that. What is not played from standing, as a bite in the run, is not shown here as it is in the game.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Rhythm := preload("res://wildlife/tests/rhythm.gd")
const Blow := preload("res://wildlife/tests/blow.gd")
const CombatEffects := preload("res://explore/combat_effects.gd")
const CombatView := preload("res://explore/combat_view.gd")
const StruckSway := preload("res://actor/struck_sway.gd")
const FallBlow := preload("res://actor/fall_blow.gd")
const FPS := 60
const FADE := 0.15
## How long it stands before and after [s]: quietly, with nothing but its breath, for what it does there would be taken for a part of the blow.
const BEFORE := 0.9
const AFTER := 0.7
## Where it looks, one after another, beside the right of the picture [degrees]. 190° strikes right-to-left so contact stays unobstructed.
const SIDES := [190.0, -25.0, 60.0, -120.0]
## So far from its middle the trunk of the hero begins that one sees [m]; and how much nearer the hero stands where it hits, and farther where it misses.
const TOUCHED := 0.141
const IN_REACH := 0.04
const OUT_OF_REACH := 0.4


func film(film_: Object, wanted: Array[String], views: Array, ticks: Array) -> void:
	for id in wanted:
		var row: Dictionary = Wildlife.kind(id).bodies[0]
		var strikes: Array = row.motions.keys().filter(func(name: String) -> bool: return name == "blow" and row.motions[name].has("strikes"))
		if strikes.is_empty():
			film_._failure = "nothing of %s strikes" % id
			return
		var frame := 0
		for shot: String in views:
			var folder := "%s_%s" % [id, shot] if film_._split else id
			DirAccess.make_dir_recursive_absolute("%s/%s" % [film_.OUT, folder])
			if film_._split:
				frame = 0
			for clip: String in strikes:
				var fits: Array = row.motions[clip].fits_ticks
				var asked := ticks if ticks else [roundi((fits[0] + fits[1]) / 2.0), int(fits[1]), int(fits[0])]
				var compact := asked.size() == 2
				for i in asked.size():
					frame = await _strike(film_, folder, row, clip, clampi(asked[i], int(fits[0]), int(fits[1])), i, shot == "near", frame, compact)
			if film_._split:
				print("video frames: %s %d at %d fps" % [folder, frame, FPS])
		if not film_._split:
			print("video frames: %s %d at %d fps" % [id, frame, FPS])


func _strike(film_: Object, folder: String, row: Dictionary, clip: String, ticks: int, number: int, near: bool, frame: int, compact := false) -> int:
	var id := folder.get_slice("_", 0)
	var node := Wildlife.body(id, row.stage)
	film_.view.add_child(node)
	var effects := CombatEffects.new()
	film_.view.add_child(effects)
	var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
	player.active = false
	var bones: Skeleton3D = node.find_children("*", "Skeleton3D", true, false)[0]
	var said: Dictionary = row.motions[clip]
	# What takes over as it strikes; without any it goes on itself.
	var then: Array = row.motions.keys().filter(func(name: String) -> bool: return row.motions[name].get("after", {}).get("motion", "") == clip)
	then.sort()
	var next: String = then[number % then.size()] if then else ""
	var hits := (number % 2 == 0)
	var right: Vector3 = film_._across()
	var heading := atan2(right.x, right.z) + deg_to_rad(SIDES[number % SIDES.size()])
	var ahead := Vector3(sin(heading), 0.0, cos(heading))
	var from: Vector3 = film_._spot - ahead * 0.4
	node.position = film_._on(from)
	node.rotation.y = heading
	var hero_pos: Vector3 = film_._on(from + ahead * (maxf(float(row.reach_m[clip]), float(row.high_m[2])) + TOUCHED + (OUT_OF_REACH if not hits else -IN_REACH)))
	var hero_face := heading + PI
	film_.view.player.position = hero_pos
	film_.view.player.rotation.y = hero_face
	film_.view.player.struck = null
	film_.view.player.present_combat({"phase": "idle", "heading": hero_face}, 0.0, true)
	film_._title.text = ""
	var cam_h := (float(row.low_m[1]) + float(row.high_m[1])) / 2.0 + 0.1
	var before := 0.45 if compact else BEFORE
	var after := 0.45 if compact else AFTER
	var hold := CombatView.HOLDS.hurt if hits else 0.0
	var given := ticks / Blow.TICKS
	var over := float(row.motions[next].seconds) if next else float(said.seconds) - float(said.strikes)
	var hit_fired := false
	var sway: StruckSway = null
	var hit_tick := 100
	var contact_h := clampf(float(row.high_m[1]) * 0.55, 0.35, 0.85)
	for i in roundi((before + given + hold + over + after) * FPS):
		var now := float(i) / FPS - before
		var since_hit := now - given
		var shake := Vector3.ZERO
		if hits and since_hit >= 0.0:
			if not hit_fired:
				hit_fired = true
				effects.impact(false, 1.0, hero_pos + Vector3.UP * contact_h - ahead * TOUCHED, ahead, hit_tick, 0, film_.view.player)
				sway = StruckSway.new()
				var fb := FallBlow.unseen(hero_face, TOUCHED, contact_h)
				fb.toward = ahead
				fb.motion = ahead
				fb.force = 1.25
				sway.take(hit_tick, fb, 1.0)
				sway.stop(hit_tick, hold * Blow.TICKS)
				film_.view.player.struck = sway
			var clock_ticks := hit_tick + since_hit * Blow.TICKS
			effects.update(clock_ticks, Blow.TICKS)
			sway.look({"phase": "hurt" if since_hit < 0.35 else "idle", "phase_start_tick": hit_tick, "phase_end_tick": hit_tick + 22}, clock_ticks, Blow.TICKS)
			film_.view.player.present_combat({"phase": "hurt" if since_hit < 0.35 else "idle", "heading": hero_face}, clampf(since_hit / 0.35, 0.0, 1.0), false)
			if since_hit < 0.16:
				var amp := exp(-since_hit / 0.065)
				shake = right * sin(since_hit * 105.0) * 0.025 * amp + Vector3.UP * cos(since_hit * 130.0) * 0.015 * amp
		if near:
			film_._look(film_._spot + shake, 4.6, -45.0, 26.0, cam_h)
		else:
			film_._look(film_._spot + shake, film_.PLAY)
		var anim_now := now if not hits or since_hit < 0.0 else (given if since_hit < hold else now - hold)
		if anim_now < FADE:
			Rhythm.show(bones, player.get_animation("rest"), _quiet(row.motions.rest, anim_now))
		if anim_now >= given + over:
			Rhythm.show(bones, player.get_animation("rest"), _quiet(row.motions.rest, anim_now - given - over))
		elif anim_now >= given and next and (not hits or since_hit >= hold):
			Rhythm.show(bones, player.get_animation(next), anim_now - given)
		elif anim_now >= 0.0:
			Rhythm.show(bones, player.get_animation(clip), Blow.at(said, anim_now * Blow.TICKS, ticks), minf(1.0, anim_now / FADE))
		frame += 1
		await RenderingServer.frame_post_draw
		film_._save(film_.root.get_texture().get_image(), "%s/frame_%04d.png" % [folder, frame])
	effects.clear()
	effects.free()
	film_.view.player.struck = null
	film_.view.player.present_combat({"phase": "idle", "heading": hero_face}, 0.0, true)
	node.free()
	return frame


## Where ``rest`` is so long before or after the blow [s]: in the breath it begins with, out of which the blow comes and into which it falls back.
func _quiet(rest: Dictionary, since: float) -> float:
	var long: float = rest.holds[0][1] if rest.get("holds") else 0.0
	return pingpong(absf(since), long)
