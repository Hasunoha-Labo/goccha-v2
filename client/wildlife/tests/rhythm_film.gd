extends RefCounted
## Films of the trials of turns.gd and rhythm.gd (#265). A body whose list does not say where it is still is shown as it is without them,
## with a crossfade where it stops. Both go the same way at the same time.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Turns := preload("res://wildlife/turns.gd")
const Rhythm := preload("res://wildlife/rhythm.gd")
const FPS := 30
const FADE := 0.25
const PLAYED := 8.0
const NEAR := 12.0
## What walks is seen near from here on [s]: a few steps, the stop, and what it does there.
const ONWARD := 2.5
## A flight: [until, climbs, turns degrees a second, speed against its own].
const FLIGHT := [[2.6, 0.0, 0.0, 1.0], [6.0, 0.75, 34.0, 1.0], [8.4, 0.0, 0.0, 1.0], [10.4, -0.75, -20.0, 0.86], [INF, 0.0, 0.0, 1.0]]
## A walk: how many steps of every leg it goes and how long it stands then, over and over [s].
const WALKS := [[2, 9.0], [4, 14.0], [1, 6.0]]
## At the next place it is as if another stood there.
const NEXT := 1009


## One body, and all that is seen of it at a moment, in the order of time.
class Shown:
	extends RefCounted
	var row: Dictionary
	var who: int
	var node: Node3D
	var bones: Skeleton3D
	var motions := {}
	## Whether its list has what the trials need.
	var tried := false
	var wings := Rhythm.Wings.new()
	## Of its own way: ahead of where it began, and how far aside of it, how high and turned how.
	var at := Vector3.ZERO
	var heading := 0.0
	var roll := 0.0
	var since := 0.0
	var _climb := 0.0
	var _turn := 0.0
	var _speed := 1.0
	var _leg := 0
	var _part := "rest"
	var _in := 0.0
	var _cycles := 0
	var _faded := FADE
	var _left := ["rest", 0.0]
	var _going := 0.0
	## What it does where it stands: how long it has stood there, and which doing it is.
	var _stood := 0.0
	var _which := -1

	func _init(id: String, one: Dictionary, number: int, coat := "") -> void:
		row = one
		who = number
		node = Wildlife.body(id, one.stage, coat)
		var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
		for name: String in row.motions:
			motions[name] = player.get_animation(name)
		player.active = false
		bones = node.find_children("*", "Skeleton3D", true, false)[0]
		tried = row.motions.rest.has("holds")
		if tried and who >= 200:
			# It was there before we came.
			since = Turns.stood(who)

	func _show(clip: String, now: float, share := 1.0) -> void:
		Rhythm.show(bones, motions[clip], now, share)

	func stand(delta: float) -> void:
		since += delta
		_show("rest", Turns.at(row.motions.rest, who, since))

	func fly(delta: float) -> void:
		since += delta
		var leg: Array = FLIGHT.filter(func(one: Array) -> bool: return since < one[0])[0]
		var own := float(row.motions.fly.speed_mps)
		var was := _speed
		_climb = move_toward(_climb, leg[1], delta * 1.4)
		_turn = move_toward(_turn, deg_to_rad(leg[2]), delta * 1.2)
		_speed = move_toward(_speed, leg[3], delta * 0.25)
		heading += _turn * delta
		at += Vector3(sin(heading), 0.0, cos(heading)) * own * _speed * delta
		at.y += _climb * delta
		# It leans into the turn; no steeper than it looks in the air at the pace of the game.
		roll = lerpf(roll, clampf(-1.1 * _turn, -0.6, 0.6), 0.12)
		if row.motions.fly.has("wings"):
			var needs := Rhythm.needed(row.motions.fly.wings, own * _speed, (_speed - was) * own / delta, _climb, _turn)
			var beat := wings.shown(Rhythm.beating(who, since, needs, float(row.motions.fly.seconds)), delta)
			_show("glide", fmod(since, float(row.motions.glide.seconds)))
			_show("fly", fposmod(beat[1], 1.0) * float(row.motions.fly.seconds), beat[0])
			at.y += 0.12 * (beat[2] - _going)
			_going = beat[2]
		else:
			_show("fly", fmod(since, float(row.motions.fly.seconds)))

	## Goes and stands by turns.
	func walk(delta: float) -> void:
		since += delta
		var plan: Array = WALKS[_leg % WALKS.size()]
		var ahead := 0.0
		if tried and row.motions.has("start"):
			var pace := 1.0 if _part == "rest" else Rhythm.pace(who, since)
			var before := _gone()
			_in += delta * pace
			ahead = -before
			var long := float(row.motions[_part].seconds) if _part != "rest" else 0.6 if _leg == 0 else float(WALKS[(_leg - 1) % WALKS.size()][1])
			if _part == "rest":
				var now := 0.0
				if _leg:
					_stood += delta
					now = Turns.at(row.motions.rest, who + NEXT * _leg, _stood)
					var which := Turns.doing(row.motions.rest, now)
					# It sets off as it is through with something.
					if which == _which:
						long = INF
					_which = which
				_show("rest", now)
			if _in >= long:
				ahead += _end()
				_in -= long
				match _part:
					"rest":
						_part = "start"
						_in = 0.0
					"start":
						_part = "move"
						_cycles = plan[0]
						# It falls into the walk where its first step leads.
						var from := float(row.motions.start.then.at)
						_in += from * float(row.motions.move.seconds)
						ahead -= from * float(row.motions.move.stride_m)
					"move":
						_cycles -= 1
						if _cycles == 0:
							_part = "halt"
					"halt":
						_part = "rest"
						_leg += 1
						_stood = 0.0
						_which = -1
						_show("rest", 0.0)
			ahead += _gone()
			if _part != "rest":
				_show(_part, _in)
		else:
			_in += delta
			_faded += delta
			var steps: float = plan[0] + 1.9
			var long: float = steps * float(row.motions.move.seconds) if _part == "move" else 0.6 if _leg == 0 else float(WALKS[(_leg - 1) % WALKS.size()][1]) + 0.6
			if _in >= long:
				_left = [_part, _in]
				_leg += int(_part == "move")
				_part = "rest" if _part == "move" else "move"
				_in = 0.0
				_faded = 0.0
			var share := minf(1.0, _faded / FADE)
			_show(_left[0], _moment(_left[0], _left[1] + _faded))
			_show(_part, _moment(_part, _in), share)
			ahead = float(row.motions.move.speed_mps) * delta * (share if _part == "move" else 1.0 - share if _left[0] == "move" else 0.0)
		at += Vector3(sin(heading), 0.0, cos(heading)) * ahead

	func _moment(clip: String, now: float) -> float:
		return Turns.at(row.motions.rest, who, Turns.waits(who) + now) if clip == "rest" and row.motions.rest.has("cuts") else fmod(now, float(row.motions[clip].seconds))

	func _gone() -> float:
		match _part:
			"move":
				return _in * float(row.motions.move.speed_mps)
			"start", "halt":
				var way: Array = row.motions[_part].travel_m
				var part := clampf(_in / float(row.motions[_part].seconds), 0.0, 1.0) * (way.size() - 1)
				var i := mini(int(part), way.size() - 2)
				return lerpf(way[i], way[i + 1], part - i)
		return 0.0

	func _end() -> float:
		match _part:
			"move":
				return float(row.motions.move.stride_m)
			"start", "halt":
				return float(row.motions[_part].travel_m[-1])
		return 0.0

	func go(delta: float) -> void:
		if row.motions.has("fly") and who < 100:
			fly(delta)
		elif who >= 200:
			stand(delta)
		else:
			walk(delta)


## ``film`` is wildlife_film.gd. A bird that flies far flies; a sparrow stands; what walks walks and stands.
func film(film_: Object, wanted: Array[String], views: Array) -> void:
	for id in wanted:
		var row: Dictionary = Wildlife.kind(id).bodies[0]
		DirAccess.make_dir_recursive_absolute("%s/%s" % [film_.OUT, id])
		var frame := 0
		var size: Array = row.size_m
		var length := maxf(size[0], maxf(size[1], size[2]))
		var right: Vector3 = film_._across()
		var back := Vector3(right.z, 0, -right.x)
		for shot: String in views:
			var near := shot == "near"
			var many := 5 if _stands(id) and not near else 1
			var bodies: Array[Shown] = []
			var from: Array[Vector3] = []
			for k in many:
				var one := Shown.new(id, row, _who(id) + k, "" if k == 0 else row.coats[k % row.coats.size()])
				film_.view.add_child(one.node)
				# What flies goes out over the meadow, away from the houses.
				one.heading = atan2(right.x, right.z) - deg_to_rad(35.0 if _stands(id) else 12.0 if not _flies(id) else 190.0) if near or many == 1 else 2.4 * k
				var way := Vector3(sin(one.heading), 0.0, cos(one.heading))
				from.append(film_._spot + (Vector3.UP * 1.5 - way * 4.0 if _flies(id) else -way * 1.0 if many == 1 and not _stands(id) else Vector3.ZERO if near else (right * cos(2.4 * k) + back * sin(2.4 * k)) * (0.9 + 0.8 * length) * sqrt(k + 1.0)))
				bodies.append(one)
			film_.view.player.position = film_._on(film_._spot + back * (0.7 + length / 2.0) - right * 0.3 if near or many == 1 else film_._spot)
			if near and not _stands(id) and not _flies(id):
				for i in roundi(ONWARD * FPS):
					bodies[0].go(1.0 / FPS)
			var eye := from[0]
			film_._title.text = Wildlife.kind(id).name_ja
			for i in roundi((NEAR if near else PLAYED) * FPS):
				for k in many:
					bodies[k].go(1.0 / FPS)
					var place := from[k] + bodies[k].at
					var ground: Vector3 = film_._on(place)
					bodies[k].node.position = Vector3(place.x, ground.y + (place.y - film_._spot.y if _flies(id) else 0.0), place.z)
					bodies[k].node.rotation = Vector3(0.0, bodies[k].heading, bodies[k].roll)
				var now := from[0] + bodies[0].at
				eye = now if i == 0 else now + (eye.lerp(now, 0.12) - now).limit_length(length * 0.4)
				var middle := (float(row.low_m[1]) + float(row.high_m[1])) / 2.0
				if near:
					film_._look(Vector3(eye.x, film_._spot.y, eye.z), maxf(1.1, (3.0 if _flies(id) else 3.6) * length), -45.0, 24.0, middle + (eye.y - film_._spot.y if _flies(id) else 0.0))
				else:
					film_._look(eye if _flies(id) else film_._spot, film_.PLAY)
				frame += 1
				film_.view.terrain.run_wind(1.0 / FPS)
				await RenderingServer.frame_post_draw
				film_._save(film_.root.get_texture().get_image(), "%s/frame_%04d.png" % [id, frame])
			for one in bodies:
				one.node.free()
		print("video frames: %s %d at %d fps" % [id, frame, FPS])


## What stands, what walks and what flies in these films has numbers of its own. What walks has the first number with which it does the same
## at its first stop with the trials and without them, so that only how it does it is compared.
static func _who(id: String) -> int:
	if _stands(id) or _flies(id):
		return 203 if _stands(id) else 3
	var count: int = Wildlife.kind(id).bodies[0].motions.rest.get("cuts", [0.0]).size()
	return range(100, 1000).filter(func(who: int) -> bool: return Turns.order(count, who, 0).slice(0, 2) == Turns.order(count, who + NEXT, 0).slice(0, 2))[0]


static func _flies(id: String) -> bool:
	return "fly" in Wildlife.kind(id).bodies[0].motions and not _stands(id)


static func _stands(id: String) -> bool:
	return Wildlife.kind(id).way == "hop_fly"
