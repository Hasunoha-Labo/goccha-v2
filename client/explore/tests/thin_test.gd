extends SceneTree
## Whatever stands free before the player, or before an opponent, a chest or a sack in sight, is seen
## through, each thing as a whole, and no other: held against the pixels each whole thing covers of
## a body, for every kind of thing at every turn and tilt. Nothing unseen changes it, and the shadow,
## the world and the orders stay as they were. thin_glass_shot.gd holds the picture itself.

const Driver := preload("res://explore/tests/driver.gd")
const Wood := preload("res://explore/tests/wood_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Kit := preload("res://explore/v1_look/kit.gd")
const Upland := preload("res://explore/v1_look/upland.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const Plants := preload("res://plants/plants.gd")
const Exterior := preload("res://exterior/exterior.gd")
const FreeCamera := preload("res://explore/free_camera.gd")
const Foreground := preload("res://explore/foreground.gd")
const Form := preload("res://explore/see_through/form.gd")
const Things := preload("res://explore/see_through/things.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const Prepare := preload("res://explore/see_through/prepare.gd")
const OwnLook := preload("res://explore/see_through/own_look.gd")
const LandView := preload("res://explore/land_view.gd")
const Below := preload("res://explore/tests/below_world.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const HOME := Vector2(16.5, 16.5)
## The cell nearest to the player on the line to the camera at the default view, and the place
## right behind what stands there.
const PLACE := Vector2i(14, 18)
const BEHIND := Vector2(15.0, 18.0)
## Every kind that stands free on the land.
const KINDS: Array[String] = ["tree", "rock", "landmark", "entrance", "fence", "stones"]
## How high the plants of #264 are, which stay solid with the foot [m].
const FOOT := 0.3132
## A thing further off the line to a body than its reach and half the body's width stays whole. So
## may one that covers less than this share of the body: the tip of a bough beside it.
const SPARED := 1.2
const TOUCHED := 0.02

var world: Wood
var drive: Driver
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_all_that_hide_the_player_and_no_other, _every_entrance_keeps_the_body_visible, _others_in_sight_read_too, _a_horn_reads_too, _unseen_changes_nothing,
			_goes_and_comes_back_gently, _survives_a_rebuilt_chunk, _what_stands_there_changes, _pointer_meets_what_is_drawn,
			_foot_and_rest_make_up_the_whole, _a_plant_keeps_its_look, _thinning_adds_no_new_work, _all_is_drawn_as_the_land_loads, _is_made_ready_below_ground_too, _is_drawn_in_order, _nothing_is_left_from_near, _a_house_of_parts_goes_as_one, _hides_agrees_with_boxes_at_every_slope, _leaves_the_rest_alone],
			_close, func(count: int) -> String: return "thin things: %d cases%s" % [count, _summary])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


## A meadow with these kinds of things on it, by cell.
func _land(things: Dictionary[Vector2i, String], at := HOME) -> void:
	await _close()
	world = Wood.grown([], at)
	for cell in things:
		world.stand(cell, things[cell])
	world.look()
	drive = Driver.new(self, world)
	_settle()


## Long enough for all to have come to rest. How the time is cut into frames makes no difference to it.
func _settle() -> void:
	for i in 4:
		drive.frame(0.5)


## The nodes drawing things see-through, by cell.
func _thin() -> Dictionary:
	var found := {}
	for holder: Node in drive.view.terrain.get_children() + drive.view.land.get_children() + drive.view.houses.get_children():
		for node: Node in holder.get_children():
			if node.name.begins_with("Thin_"):
				found[Vector2i(floori(node.global_position.x), floori(node.global_position.z))] = node
	return found


## The whole thing in `cell` as the kit makes it, in world triangles.
func _whole(cell: Vector2i) -> PackedVector3Array:
	for record: Array in drive.view.terrain._placed(cell):
		return record[1] * (record[2] as Mesh).get_faces()
	var node: MeshInstance3D = drive.view.land.get_node_or_null("Cell_%d_%d" % [cell.x, cell.y])
	return node.global_transform * node.mesh.get_faces() if node != null else PackedVector3Array()


## How much of the whole thing in `cell` the view itself draws: all of it, or nothing.
func _drawn_whole(cell: Vector2i) -> bool:
	for record: Array in drive.view.terrain._placed(cell):
		return record[5].basis.determinant() > 0.5 and record[5].is_equal_approx(drive.view.terrain._chunks.values()[0].transform.affine_inverse() * record[1])
	return (drive.view.land.get_node("Cell_%d_%d" % [cell.x, cell.y]) as MeshInstance3D).layers == 1


## A town with something in every other cell, all of it walked before: at every turn and three tilts
## each thing that covers some of the player is thin, from however far it does; each thin thing
## stands between the player and the camera, and is high enough there to hide something.
func _all_that_hide_the_player_and_no_other() -> String:
	var hiding := {}
	# Between them every kind but the low stones comes before the player.
	for layout: int in [4, 8]:
		var wrong := await _hide_the_player(layout, hiding)
		if wrong != "":
			return "in layout %d %s" % [layout, wrong]
	return "" if hiding.size() == KINDS.size() - 1 else "the towns prove too little: only %s hid the player" % hiding


## In a town whose things lie as `layout` has it; counts in `hiding` how often each kind hid the player.
func _hide_the_player(layout: int, hiding: Dictionary) -> String:
	var things: Dictionary[Vector2i, String] = {}
	var dice := RandomNumberGenerator.new()
	dice.seed = layout
	for y in range(4, 30, 2):
		for x in range(4, 30, 2):
			things[Vector2i(x, y)] = KINDS[dice.randi() % KINDS.size()]
	await _land(things, Vector2(5.5, 5.5))
	for y in range(5, 30, 4):
		for x in range(5, 30, 4):
			world.warp(Vector2(x + 0.5, y + 0.5))
			drive.frame()
	# Two things stand right beside this place, a little before or behind it as the view turns.
	world.warp(Vector2(16.7, 15.3))
	drive.frame()
	var shapes := {}
	for cell in things:
		var faces := _whole(cell)
		var box := AABB(faces[0], Vector3.ZERO)
		for point in faces:
			box = box.expand(point)
		shapes[cell] = [faces, box]
	var most := 0
	var farthest := 0.0
	var below := 0
	for pitch: float in [12.0, 39.0, 78.0]:
		drive.view.camera.pitch = pitch
		for turn in 8:
			_settle()
			var thin := _thin()
			most = maxi(most, thin.size())
			var at: Vector3 = drive.view.player.position
			var eye: Vector3 = drive.view.camera.global_position
			var far := Vector2(eye.x - at.x, eye.z - at.z).length()
			var way := Vector2(eye.x - at.x, eye.z - at.z) / far
			var body := Cover.figure(at)
			for cell in things:
				var kind := things[cell]
				var off := Vector2(cell) + Vector2(0.5, 0.5) - Vector2(at.x, at.z)
				if off.length() > 14.0 or off.dot(way) > far - 1.5:
					continue
				var where := "at %d degrees, turn %d, the %s at %s" % [pitch, turn, kind, cell]
				if thin.has(cell) == _drawn_whole(cell):
					return "%s is drawn both ways, or not at all" % where
				var box: AABB = shapes[cell][1]
				var top := box.end.y
				var ahead := (Vector2(box.get_center().x, box.get_center().z) - Vector2(at.x, at.z)).dot(way) \
						+ (box.size.x * absf(way.x) + box.size.z * absf(way.y)) * 0.5
				var line := at.y + (eye.y - at.y) / far * (off.dot(way) - SPARED)
				if top < line or top < at.y + FOOT + 0.01:
					if thin.has(cell):
						return "%s is thin though it is too low there to hide the player" % where
					below += int(off.dot(way) > 0.0 and absf(off.cross(way)) < Foreground.HALF_WIDTH)
				elif ahead <= 0.0 or absf(off.cross(way)) > SPARED:
					if thin.has(cell):
						return "%s is thin though it is not before the player" % where
				else:
					var share: float = Cover.hidden(body, shapes[cell][0], drive.view.camera).share
					if share > TOUCHED and not thin.has(cell):
						return "%s hides %.2f of the player" % [where, share]
					if share > TOUCHED:
						hiding[kind] = hiding.get(kind, 0) + 1
						farthest = maxf(farthest, off.length())
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-45.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	if farthest < 4.0 or below < 8:
		return "the town proves too little: %s hid the player, the farthest %.1f m off, %d were too low" % [hiding, farthest, below]
	_summary += ", %s hid the player, the farthest %.1f m off, %d were too low, at most %d thin at once" % [hiding, farthest, below, most]
	return ""


## Every kind of entrance (ordinary stone stair, shaft, cave mouth) hides no more of the body than
## on main across a ring of camera directions: standing inside an entrance or shaft still thins its
## arch whenever it covers the hero, and a cave mouth stays solid only from the open front while
## thinning when the camera looks through its back rock or when the hero stands behind it.
func _every_entrance_keeps_the_body_visible() -> String:
	var cell := Vector2i(16, 16)
	var entrance_thinned := 0
	var cave_solid_front := 0
	var cave_thinned_back := 0
	for kind: String in ["entrance", "shaft", "cave_mouth"]:
		await _land({cell: kind}, Vector2(cell.x + 0.5, cell.y + 1.4))
		var faces := _whole(cell)
		if faces.is_empty():
			return "no mesh drawn for %s at %s" % [kind, cell]
		for place_name: String in ["inside", "behind"]:
			var stand := Vector2(cell.x + 0.5, cell.y + 0.65) if place_name == "inside" else Vector2(cell.x + 0.5, cell.y - 0.55)
			world.warp(stand)
			drive.frame()
			drive.view.camera.pitch = drive.view.camera.QUARTER_PITCH
			for turn in 8:
				drive.view.camera.yaw = wrapf(drive.view.camera.QUARTER_YAW + turn * 45.0, -180.0, 180.0)
				_settle()
				var thin := _thin()
				var at: Vector3 = drive.view.player.position
				var eye: Vector3 = drive.view.camera.global_position
				var share: float = Cover.hidden(Cover.figure(at), faces, drive.view.camera).share
				var is_thin := thin.has(cell)
				var thing: Things.Standing = drive.view.land.standing(cell)
				var main_thin := thing != null and thing.hides(at, eye, Foreground.HALF_WIDTH)
				if kind == "cave_mouth" and place_name == "inside":
					var front_view := (eye.z - at.z) > 0.1
					if front_view:
						if is_thin:
							return "cave_mouth thinned while hero descended from front at yaw %.0f" % drive.view.camera.yaw
						cave_solid_front += 1
					elif (share > TOUCHED or main_thin) and not is_thin:
						return "cave_mouth inside hid %.2f of hero from behind (yaw %.0f) without thinning" % [share, drive.view.camera.yaw]
					elif is_thin:
						cave_thinned_back += 1
				else:
					# Must thin whenever main's rule thins (never hiding more of the body than main).
					if main_thin and not is_thin:
						return "%s (%s) hid %.2f of hero at yaw %.0f without thinning (main thins)" % [kind, place_name, share, drive.view.camera.yaw]
					if kind != "shaft" and share > TOUCHED and not is_thin:
						return "%s (%s) hid %.2f of hero at yaw %.0f without thinning" % [kind, place_name, share, drive.view.camera.yaw]
					if kind == "entrance" and place_name == "inside" and is_thin:
						entrance_thinned += 1
					if kind == "cave_mouth" and place_name == "behind" and is_thin:
						cave_thinned_back += 1
	if entrance_thinned < 2:
		return "ordinary entrance inside only thinned at %d camera angles (expected >= 2)" % entrance_thinned
	if cave_solid_front < 2 or cave_thinned_back < 2:
		return "cave_mouth visibility coverage too narrow: front_solid=%d back_thin=%d" % [cave_solid_front, cave_thinned_back]
	return ""


## An opponent, a person, a chest, a sack and a cart in sight each thin the thing before them, which comes
## back when they are gone; an opponent the view cannot read does not.
func _others_in_sight_read_too() -> String:
	var at := Vector2i(BEHIND * UNIT)
	for thing: String in ["landmark", "rock"]:
		await _land({PLACE: thing}, BEHIND + Vector2(3.0, 0.0))
		if not _thin().is_empty():
			return "a %s with nobody behind it is thin" % thing
		for kind: String in ["opponent", "person", "chest", "sack", "cart", "unread opponent"]:
			match kind:
				"opponent":
					world.rows.append(_foe(BEHIND))
				"person":
					world.people.append(_person(BEHIND))
				"chest":
					world.chests.append({"observed_id": 31, "position": at, "visible": true, "last_seen_tick": 0, "heading": 0.0, "blocks": true, "opened": false})
				"sack":
					world.sacks.append({"observed_id": 31, "position": at, "visible": true, "last_seen_tick": 0})
				"cart":
					world.carts.append(_cart(at))
				"unread opponent":
					world.rows.append(_foe(BEHIND).merged({"phase": "?"}, true))
			_settle()
			if _thin().keys() != ([PLACE] if kind != "unread opponent" else []):
				return "the %s before the %s is %s" % [thing, kind, _thin().keys()]
			# Three metres off, and seen from further than what is near reaches.
			world.near = 2.5
			_settle()
			if not _thin().is_empty():
				return "the %s before a far %s is seen through" % [thing, kind]
			world.near = 1000.0
			world.rows.clear()
			world.people.clear()
			world.chests.clear()
			world.sacks.clear()
			world.carts.clear()
			_settle()
			if not _thin().is_empty():
				return "the %s stays thin once the %s is gone" % [thing, kind]
	return ""


## A rock before the horn of an opponent about to strike goes, though it hides nothing of the body; one it
## turns its back on stays.
func _a_horn_reads_too() -> String:
	await _land({PLACE: "rock"}, BEHIND + Vector2(3.0, 0.0))
	var eye: Vector3 = drive.view.camera.global_position - drive.view.player.position
	var aside := Vector2(eye.x, eye.z).normalized().orthogonal()
	for toward: float in [-1.0, 1.0]:
		world.rows.assign([_foe(BEHIND + aside * (Foreground.HORN + 0.45)).merged({"heading": (aside * toward).angle_to(Vector2.DOWN),
				"phase": "windup", "phase_end_tick": 60}, true)])
		_settle()
		if _thin().keys() != ([PLACE] if toward < 0.0 else []):
			return "the rock %s an opponent about to strike is %s" % ["before the horn of" if toward < 0.0 else "behind", _thin().keys()]
	return ""


func _person(at: Vector2) -> Dictionary:
	return {"observed_id": 34, "name": "ミナ", "position": Vector2i(at * UNIT), "velocity": Vector2.ZERO, "visible": true, "last_seen_tick": 0}


func _cart(at: Vector2i) -> Dictionary:
	return {"observed_id": 35, "position": at, "heading": 0.0, "pulled": false, "visible": true, "last_seen_tick": 0}


func _foe(at: Vector2) -> Dictionary:
	return {"observed_id": 31, "kind": "iron_beetle", "position": Vector2i(at * UNIT), "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}


## Whoever or whatever is not in sight right now thins nothing, and a thing never seen stays whole
## even before the player; once seen it goes, though it is only remembered by then.
func _unseen_changes_nothing() -> String:
	var at := Vector2i(BEHIND * UNIT)
	for kind: String in ["tree", "rock", "landmark"]:
		await _land({PLACE: kind}, BEHIND + Vector2(3.0, 0.0))
		world.rows.append(_foe(BEHIND).merged({"visible": false}, true))
		world.people.append(_person(BEHIND).merged({"visible": false}, true))
		world.chests.append({"observed_id": 32, "position": at, "visible": false, "last_seen_tick": 0, "heading": 0.0, "blocks": true, "opened": false})
		world.sacks.append({"observed_id": 33, "position": at, "visible": false, "last_seen_tick": 0})
		world.carts.append(_cart(at).merged({"visible": false}, true))
		_settle()
		if not _thin().is_empty():
			return "what is not in sight thinned a %s" % kind
		for row: Dictionary in [world.rows[0], world.people[0]]:
			row.visible = true
			_settle()
			if _thin().keys() != [PLACE]:
				return "%s in sight does not thin the %s" % [row, kind]
			row.visible = false
			_settle()
			if not _thin().is_empty():
				return "%s, only remembered by now, thins the %s" % [row, kind]
		var far := Vector2i(12, 20)
		await _land({far: kind}, HOME)
		drive.view.camera.pitch = 8.0
		_settle()
		if world.land(0).has(far) or not _thin().is_empty():
			return "a %s never seen is seen through" % kind
		world.warp(Vector2(14.5, 18.5))
		_settle()
		world.warp(HOME)
		drive.frame(3.0)
		_settle()
		if world.land(0)[far].visible or _thin().keys() != [far]:
			return "a remembered %s before the player is not seen through" % kind
		if kind != "landmark":
			continue
		var drawn: Node3D = _thin()[far]
		var dim: MeshInstance3D = drawn.get_node("StayingDim")
		if (drawn.get_node("Staying") as MeshInstance3D).get_instance_shader_parameter("memory") != 1.0 or not dim.visible \
				or dim.get_instance_shader_parameter("memory") != 1.0 or (drawn.get_node("Foot") as MeshInstance3D).material_overlay == null:
			return "a remembered %s looks as if in sight while it is seen through" % kind
		var tone: Color = drive.view.daylight.shown.memory
		if (dim.get_surface_override_material(0) as ShaderMaterial).get_shader_parameter("dusk") != Vector3(tone.r, tone.g, tone.b):
			return "a remembered %s fades towards another tone than %s" % [kind, tone]
	return ""


## On arrival a tree or a rock is already as it will be. Later it goes and comes back over some frames,
## also while the world is paused, and one turned back on its way does not jump.
func _goes_and_comes_back_gently() -> String:
	for kind: String in ["tree", "rock"]:
		var failure := await _goes_and_comes_back(kind)
		if failure != "":
			return failure
	return ""


func _goes_and_comes_back(kind: String) -> String:
	await _land({PLACE: kind}, BEHIND)
	await drive.dispose()
	drive = Driver.new(self, world)
	drive.frame(0.0)
	if _gone(PLACE) != 1.0:
		return "on arrival the %s before the player has gone only %.2f" % [kind, _gone(PLACE)]
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var before := 1.0
	var frames := 0
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	for i in 120:
		drive.frame(1.0 / 60.0)
		var now := _gone(PLACE)
		if now > before:
			return "coming back, the %s went from %.3f to %.3f" % [kind, before, now]
		if before - now > 0.06:
			return "coming back, one frame moved the %s by %.3f" % [kind, before - now]
		before = now
		if now == 0.0:
			break
		frames += 1
	if before != 0.0 or not _thin().is_empty():
		return "after two seconds the %s is not whole again" % kind
	if frames < 20:
		return "the %s came back in %d frames" % [kind, frames]
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	for i in 12:
		drive.frame(1.0 / 60.0)
	before = _gone(PLACE)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	if before <= 0.1 or before >= 0.9:
		return "the %s is not on its way after 0.2 s but at %.2f" % [kind, before]
	for i in 60:
		drive.frame(1.0 / 60.0)
		if absf(_gone(PLACE) - before) > 0.06:
			return "turned back, one frame moved the %s by %.3f" % [kind, absf(_gone(PLACE) - before)]
		before = _gone(PLACE)
	_summary += ", a %s back in %.2f s" % [kind, frames / 60.0]
	return ""


## How far the thing in `cell` has gone, as told to what is drawn of it.
func _gone(cell: Vector2i) -> float:
	var node: Node3D = _thin().get(cell)
	return 0.0 if node == null else (node.get_node("Staying") as MeshInstance3D).get_instance_shader_parameter("gone")


## A chunk built again shows the thin tree or rock again from the same frame.
func _survives_a_rebuilt_chunk() -> String:
	for kind: String in ["tree", "rock"]:
		await _land({PLACE: kind}, BEHIND)
		for open: bool in [true, false]:
			drive.view.terrain.open_ground(Vector2i(20, 20), open)
			drive.frame()
			if _gone(PLACE) != 1.0:
				return "after the chunk was built again the %s is at %.2f" % [kind, _gone(PLACE)]
	return ""


## A tower that is another thing when it is seen again, or none: what leaves is whole as it goes, and
## what comes goes see-through once it is there.
func _what_stands_there_changes() -> String:
	await _land({PLACE: "landmark"}, BEHIND)
	var node: MeshInstance3D = drive.view.land.get_node("Cell_%d_%d" % [PLACE.x, PLACE.y])
	for next: String in ["entrance", ""]:
		world.truth[PLACE].feature = next
		world.look()
		drive.frame(0.0)
		drive.frame(1.0 / 60.0)
		if not _thin().is_empty() or node.layers != 1:
			return "the thing that turned into \"%s\" is still seen through" % next
		if next == "":
			break
		_settle()
		if _thin().keys() != [PLACE] or (_thin()[PLACE].get_node("Shadow") as MeshInstance3D).mesh != node.mesh:
			return "the %s that came is not seen through" % next
	_settle()
	return "" if not is_instance_valid(node) and _thin().is_empty() else "something is left of the thing that is gone"


## Through what is thinned of a thing a click reaches the ground that shows there; on its foot it
## means the thing, and the way up to it is as before.
func _pointer_meets_what_is_drawn() -> String:
	for kind: String in ["tree", "rock", "landmark"]:
		await _land({PLACE: kind}, BEHIND)
		var camera: Camera3D = drive.view.camera
		var root := Vector3(PLACE.x + 0.5, drive.view.terrain.height(Vector3(PLACE.x + 0.5, 0.0, PLACE.y + 0.5)), PLACE.y + 0.5)
		var hit := DrawnHit.new(drive.view)
		var ground := 0
		var feet := 0
		for step in 24:
			for aside: float in [-0.2, 0.0, 0.2]:
				var screen := camera.unproject_position(root + camera.global_basis.x * aside + Vector3.UP * (0.02 + step * 0.06))
				var drawn := hit.thing(camera, screen)
				var place: Vector3 = drive.view.pointer.ground(screen)
				var below := DrawnHit.under(drive.view.terrain, camera, screen)
				if drawn.is_empty():
					if Vector2(place.x, place.z).distance_to(Vector2(below.point.x, below.point.z)) > 0.02:
						return "a click at %s passes the thinned %s but names %s, not %s" % [screen, kind, place, below.point]
					ground += 1
				else:
					if drawn.point.y > root.y + FOOT + 0.001:
						return "something solid of the %s is drawn at %.2f m" % [kind, drawn.point.y - root.y]
					if Vector2i(floori(place.x), floori(place.z)) != PLACE:
						return "a click on the foot of the %s names %s" % [kind, place]
					feet += 1
		if ground < 20 or feet < 3:
			return "the clicks met only %d of the ground and %d of the foot of the %s" % [ground, feet, kind]
		drive.view.terrain.thin({}, 60.0)
		drive.view.land.thin({}, 60.0)
		var crown := camera.unproject_position(root + Vector3.UP * 0.8)
		var at: Vector3 = drive.view.pointer.ground(crown)
		if Vector2i(floori(at.x), floori(at.z)) != PLACE:
			return "a click on the whole %s again names %s" % [kind, at]
	return ""


## As near as a talk brings the view nothing of what is seen through is left, and as far as anyone plays
## all that the owner chose; in between it comes evenly. near_glass_shot.gd holds the picture itself.
func _nothing_is_left_from_near() -> String:
	if ProjectSettings.get_setting("shader_globals/see_through_rest").value != SeeThrough.REST:
		return "the shaders do not begin with what stays"
	await _land({PLACE: "landmark"}, BEHIND)
	var camera: Camera3D = drive.view.camera
	var last := 0.0
	var between := 0
	for i in 75:
		camera.distance = 1.8 + i * 0.1 if i < 50 else 6.8 + (i - 50) * 1.4
		drive.frame()
		var now := SeeThrough.rest
		if camera.distance <= 5.0 and now != 0.0 or camera.distance >= FreeCamera.DISTANCE_RANGE.x and not is_equal_approx(now, SeeThrough.REST):
			return "from %.1f m %.2f of the tower is left" % [camera.distance, now]
		if now < last or now > last + 0.06:
			return "from %.1f m %.2f of the tower is left, %.2f a little nearer" % [camera.distance, now, last]
		between += int(now > 0.0 and now < SeeThrough.REST * 0.99)
		last = now
	if between < 5:
		return "it comes at once"
	return ""


## The outside of a building of the parts of #240 as one mesh, its origin where its north-west
## corner stands. `rows` as in exterior.gd, one list a storey.
static func _building(rows: Array) -> ArrayMesh:
	var outside: Node3D = Exterior.outside({"storeys": rows.map(func(storey: Array) -> Dictionary: return {"rows": storey}),
			"look": Exterior.look("house", 3)})
	var made := ArrayMesh.new()
	for body: MeshInstance3D in outside.bodies:
		for surface in body.mesh.get_surface_count():
			made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, body.mesh.surface_get_arrays(surface))
			made.surface_set_material(made.get_surface_count() - 1, body.mesh.surface_get_material(surface))
	outside.free()
	return made


## A house of the parts of #240 as house_view.gd parts it: it is hollow and has no foot.
static func _hollow(mesh: Mesh) -> Form:
	var surfaces := []
	var paints: Array[Material] = []
	for surface in mesh.get_surface_count():
		surfaces.append(mesh.surface_get_arrays(surface))
		paints.append(mesh.surface_get_material(surface))
	return Form.new(Form.parted(surfaces, 0.0, true), paints)


## Every kind and variant, on level ground and on a slope, is cut at the plants' own height: the two
## parts have the area of the whole and nothing of either is beyond the cut, and the foot is closed
## from above just where the whole is solid. The leaves of a plant that has them of one sheet are not.
## Of a hollow house all goes and nothing closes it.
func _foot_and_rest_make_up_the_whole() -> String:
	var building := _building([["#w#", "w.w", "#d#"]])
	var house := _hollow(building)
	var all := _area(building.get_faces())
	if house.foot.get_surface_count() != 0 or absf(_area(house.rest.get_faces()) - all) > 0.0005 * all:
		return "of a hollow house of %.4f m2 %.4f go" % [all, _area(house.rest.get_faces())]
	var meshes := {}
	for plant: Array in [["birch", "three"], ["sedge_tussock", "tall"]]:
		meshes[plant[0]] = [Plants.mesh(plant[0], plant[1]), 0.0]
	for variant in 3:
		meshes["rock %d" % variant] = [Upland.ridge(variant), 0.0]
	for variant in 4:
		meshes["pine %d" % variant] = [Vegetation.pine(variant), 0.0]
		for kind in KINDS.slice(2):
			for corners: Vector4i in [Vector4i.ZERO, Vector4i(3, 2, 3, 2)]:
				meshes["%s %d on %s" % [kind, variant, corners]] = [Kit.feature_mesh({"feature": kind, "corners": corners, "visible": true}, variant, 0.3),
						0.3 * mini(corners.x, corners.y)]
	var rng := RandomNumberGenerator.new()
	rng.seed = 118
	var solid := 0
	var open := 0
	for title: String in meshes:
		var mesh: Mesh = meshes[title][0]
		var level: float = meshes[title][1] + FOOT
		var form: Form = Form.of(mesh, meshes[title][1])
		var lid := PackedVector3Array()
		var area := 0.0
		var top := -INF
		var faces: PackedVector3Array = form.foot.get_faces()
		for i in range(0, faces.size(), 3):
			top = maxf(top, maxf(faces[i].y, maxf(faces[i + 1].y, faces[i + 2].y)))
			if minf(faces[i].y, minf(faces[i + 1].y, faces[i + 2].y)) > level - 0.0001:
				lid.append_array(faces.slice(i, i + 3))
		var rest: PackedVector3Array = form.rest.get_faces()
		area = _area(faces) - _area(lid) + _area(rest)
		var whole := mesh.get_faces()
		if absf(area - _area(whole)) > 0.0005 * _area(whole):
			return "the parts of %s have %.4f m2, the whole %.4f" % [title, area, _area(whole)]
		if top > level + 0.0001:
			return "the foot of %s reaches up to %.4f m" % [title, top - level + FOOT]
		for i in range(0, rest.size(), 1 + rest.size() / 2000):
			if rest[i].y < level - 0.0001:
				return "the rest of %s reaches down to %.4f m" % [title, rest[i].y - level + FOOT]
			if not form.boxes.any(func(box: AABB) -> bool: return box.grow(0.0001).has_point(rest[i])):
				return "at %s %s stands in no box of its own" % [rest[i], title]
		var box := mesh.get_aabb()
		if form.boxes.is_empty() != (box.end.y <= level) or (box.end.y > level + 0.01 and top < level - 0.0001 and not lid.is_empty()):
			return "%s is not cut" % title
		var walls := _walls(mesh)
		for i in 25:
			var at := Vector3(rng.randf_range(box.position.x, box.end.x), level, rng.randf_range(box.position.z, box.end.z))
			# Going up from inside something solid, one leaves more of it than one enters.
			var left := 0
			for t in range(0, walls.size(), 3):
				if Geometry3D.ray_intersects_triangle(at, Vector3.UP, walls[t], walls[t + 1], walls[t + 2]) != null:
					left += 1 if (walls[t + 2] - walls[t]).cross(walls[t + 1] - walls[t]).y > 0.0 else -1
			var closed := false
			for t in range(0, lid.size(), 3):
				closed = closed or Geometry3D.ray_intersects_triangle(at + Vector3.DOWN, Vector3.UP, lid[t], lid[t + 1], lid[t + 2]) != null
			if closed != (left > 0):
				return "%s is %s at %s, where the foot is %s" % [title, "solid" if left > 0 else "empty", at, "closed" if closed else "open"]
			solid += int(closed)
			open += int(not closed)
	if solid < 100 or open < 100:
		return "only %d places in and %d beside something solid were tried" % [solid, open]
	_summary += ", %d meshes cut" % meshes.size()
	return ""


## All that is laid over a plant or drawn in its place has the plant's own bark, wind and sides, and its wind
## dies down as it is remembered. What has no look of its own keeps the passes as they are.
func _a_plant_keeps_its_look() -> String:
	var mesh := Plants.mesh("birch", "three")
	var source: ShaderMaterial = mesh.surface_get_material(0)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	var made: Dictionary = Form.of(mesh).materials[0]
	var passes: Dictionary[String, ShaderMaterial] = {"grey": LandView._filter(1.0, source), "foot": OwnLook.calmed(source, 0.0, true)}
	for part: String in made:
		var step: ShaderMaterial = made[part]
		while step != null:
			passes["%s %d" % [part, step.render_priority]] = step
			step = step.next_pass
	LandView._cover(node, 0.5)
	passes["coming"] = node.get_surface_override_material(0)
	var failure := ""
	for part: String in passes:
		var told := passes[part].shader.get_shader_uniform_list().map(func(uniform: Dictionary) -> String: return uniform.name)
		for uniform: String in ["bark", "even", "wind", "toward"]:
			var wanted: Variant = source.get_shader_parameter(uniform)
			if uniform == "wind" and part == "grey":
				wanted = 0.0
			if uniform not in told or passes[part].get_shader_parameter(uniform) != wanted:
				failure = "the pass \"%s\" over a birch has %s %s" % [part, uniform, passes[part].get_shader_parameter(uniform)]
		if "cull_disabled" not in passes[part].shader.code:
			failure = "the pass \"%s\" over a birch leaves out the backs of its leaves" % part
		if part == "foot":
			if passes[part].shader != source.shader or passes[part].get_shader_parameter("cut") != true:
				failure = "the foot pass over a birch does not reuse its shader with cut=true"
		elif passes[part].get_shader_parameter("own_look") != true or passes[part].get_shader_parameter("two_sided") != true:
			failure = "the pass \"%s\" over a birch lost own_look or two_sided" % part
	var last := INF
	for memory: float in [0.0, 0.3, 1.0]:
		LandView._cover(node, 1.0, false, memory)
		var wind: float = (node.get_active_material(0) as ShaderMaterial).get_shader_parameter("wind")
		if wind >= last or (memory == 1.0 and wind != 0.0):
			failure = "remembered by %.1f a birch has %.3f of its wind" % [memory, wind]
		last = wind
	node.free()
	# Also what is out of sight when a journey is taken up again.
	await _land({})
	var land := LandView.new()
	land.terrain = drive.view.terrain
	var entry := {"feature": "fence", "visible": false, "corners": Vector4i.ZERO}
	land._meshes[land._shape(PLACE, entry)] = mesh
	land.apply({PLACE: entry})
	var resumed: MeshInstance3D = land._nodes[PLACE]
	if resumed.material_overlay != LandView._filter(1.0, source) or resumed.get_active_material(0) != OwnLook.calmed(source, 1.0):
		failure = "a birch out of sight as the land is first told is not drawn as remembered"
	land.free()
	if passes.size() < 11:
		return "only the passes %s were found" % [passes.keys()]
	for each: Array in [["birch", "three"], ["pine", "young"], ["sedge_tussock", "tall"], ["grape_vine", "laden"]]:
		failure = failure if failure != "" else _wind_after_a_cut(each[0], each[1])
	var rock: Dictionary = Form.of(Upland.ridge(0)).materials[0]
	if rock.claim.shader != Form.CLAIM or rock.staying.next_pass.shader != Form.FACES or LandView._filter(1.0).shader != LandView.MEMORY:
		return "a rock has other passes than those in the files"
	if rock.claim.get_shader_parameter("own_look") or rock.staying.next_pass.get_shader_parameter("own_look") or rock.staying.next_pass.get_shader_parameter("two_sided"):
		return "a rock turned on own_look or two_sided"
	# Drawn from both sides as it comes into view, a rock or a house would cast another shadow.
	for each: Array in [[Upland.ridge(0), false], [Plants.mesh("palm", "upright"), false], [Vegetation.pine(0), true]]:
		var source_of: Material = each[0].surface_get_material(0)
		var coming := OwnLook.reveal(source_of)
		if ("cull_disabled" in coming.code) != each[1]:
			return "what comes into view is drawn from other sides than when it is there"
		if coming.get_shader_uniform_list().any(func(uniform: Dictionary) -> bool: return uniform.name == "wind") != OwnLook.has(source_of):
			return "a plant comes into view without its own look, or something else with it"
	var pine: Dictionary = Form.of(Vegetation.pine(0)).materials[0]
	if pine.claim.shader != Form.CLAIM or pine.staying.next_pass.shader != Form.FACES:
		return "a fine pine does not share the see-through shaders"
	if pine.claim.get_shader_parameter("own_look") != true or pine.staying.next_pass.get_shader_parameter("own_look") != true or pine.staying.next_pass.get_shader_parameter("two_sided") != true:
		return "a fine pine lost its own look settings"
	var palm: Dictionary = Form.of(Plants.mesh("palm", "upright")).materials[0]
	if palm.claim.shader != Form.CLAIM or palm.staying.next_pass.shader != Form.FACES:
		return "a coarse plant does not share the see-through shaders"
	if palm.staying.next_pass.get_shader_parameter("own_look") != true or palm.staying.next_pass.get_shader_parameter("two_sided"):
		return "a coarse plant has wrong own_look or two_sided settings"
	return failure


## Whatever is seen through is drawn by the same few shaders, besides those that draw it whole, and in the same
## way as that, one by one or many at once. And the form of all that stands on the land is there once it is
## loaded. Anything else would be made the moment a thing goes, and stand the game still.
func _thinning_adds_no_new_work() -> String:
	var things: Dictionary[Vector2i, String] = {}
	for y in range(6, 26):
		for x in range(6, 26):
			things[Vector2i(x, y)] = "tree" if (x + y) % 2 == 0 else "rock"
	# The cases before this one have made them.
	for mesh in Kit.standing():
		mesh.remove_meta("form")
	await _land(things, Vector2(2.5, 2.5))
	var met := {}
	for cell in things:
		for record: Array in drive.view.terrain._placed(cell):
			met[record[2]] = drive.view.terrain.standing(cell)
	for mesh in Kit.standing():
		if not met.has(mesh):
			return "a kind that stands on the land was not looked at"
	for mesh: Mesh in met:
		if mesh not in Kit.standing() or mesh.get_meta("form")._parts != null:
			return "the form of a tree or rock is made only as it goes"
		if not met[mesh].instanced:
			return "a tree or rock goes as another kind of instance than it stands"
	var kinds := met.values()
	for plant: Array in [["birch", "three"], ["sedge_tussock", "tall"], ["palm", "upright"]]:
		var thing := Things.Standing.new()
		thing.whole = Plants.mesh(plant[0], plant[1])
		thing.form = Form.of(thing.whole)
		kinds.append(thing)
	var house := Things.Standing.new()
	house.whole = _building([["#w#", "w.w", "#d#"]])
	house.form = _hollow(house.whole)
	kinds.append(house)
	for thing: Things.Standing in kinds:
		var own := thing.whole.surface_get_material(0)
		var drawn := Things._build(thing)
		var failure := ""
		for memory: float in [0.0, 0.4, 1.0]:
			for part: String in ["Foot", "Shadow"]:
				var node: GeometryInstance3D = drawn.get_node(part)
				OwnLook.calm(node, memory, part == "Foot")
				var paint := _paint_of(node)
				if node is MultiMeshInstance3D != thing.instanced:
					failure = "%s goes as another kind of instance than it stands" % part
				if paint != null and paint != own and (own is not ShaderMaterial or paint.shader != own.shader):
					failure = "%s is drawn by a shader of its own" % part
		for node: Node in drawn.get_children():
			if node.name in [&"Foot", &"Shadow"]:
				continue
			for i in node.mesh.get_surface_count():
				var step: ShaderMaterial = node.get_surface_override_material(i)
				while step != null:
					if step.shader not in [Form.CLAIM, Form.FACES, Form.OPEN, Form.KEEP, Form.DIM]:
						failure = "%s is drawn by a shader of its own" % node.name
					step = step.next_pass
		drawn.free()
		if failure != "":
			return failure
	return ""


## All that a tree or a rock is drawn with in the game, whole, on its way and at rest, and all that a house or the
## mouth of a cave goes see-through with, is drawn once as the land loads, where the lamp reaches it and where not:
## the renderer makes a shader ready only then, and whatever is left out stands the game still on a walk.
func _all_is_drawn_as_the_land_loads() -> String:
	await _land({})
	var terrain: Node3D = drive.view.terrain
	Prepare._drawn = false
	Prepare.standing(terrain, true)
	var ready := {}
	for aside: Node in terrain.get_children(true).filter(func(node: Node) -> bool: return node is Prepare):
		var lamp: OmniLight3D = aside.find_child("Lamp", true, false)
		for node: GeometryInstance3D in aside.find_children("*", "GeometryInstance3D", true, false):
			for way: Array in _ways(node):
				ready[way + [node.global_position.distance_to(lamp.global_position) < lamp.omni_range]] = true
		aside.free()
	for mesh in Kit.standing():
		var one := MultiMeshInstance3D.new()
		one.multimesh = MultiMesh.new()
		one.multimesh.mesh = mesh
		for way: Array in _ways(one):
			if not (ready.has(way + [true]) and ready.has(way + [false])):
				one.free()
				return "a tree or rock is of a kind that is not drawn as the land loads: %s" % [way]
		one.free()
	for kind: String in ["tree", "rock", "house", "cave_mouth"]:
		if kind == "house":
			await _land({}, BEHIND)
			var sample: Dictionary = Wood.houses("house")[0]
			var wide: int = (sample.storeys[0].rows[0] as String).length()
			world.build(sample, PLACE - Vector2i(wide - 1, 0))
			world.look()
			for i in 400:
				drive.frame(0.02)
				if drive.view.houses._waiting.is_empty():
					break
				OS.delay_msec(2)
			_settle()
		else:
			await _land({PLACE: kind}, Vector2(16.1, 16.5) if kind == "cave_mouth" else BEHIND)
		var met := {}
		for turned in 2:
			for i in 8:
				var drawn: Array[Node] = []
				for record: Array in drive.view.terrain._placed(PLACE):
					drawn.append_array([record[3], record[6]].filter(func(batch: Variant) -> bool: return batch != null))
				for thin: Node in _thin().values():
					drawn.append_array(thin.get_children().filter(func(part: Node) -> bool: return kind in ["tree", "rock"] or part.name not in [&"Foot", &"Shadow"]))
				for node: GeometryInstance3D in drawn:
					for way: Array in _ways(node):
						met[way] = node.name
				drive.frame(1.0 / 60.0)
			# Turned away, it comes back.
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
		for way: Array in met:
			for lit: bool in [true, false]:
				if not ready.has(way + [lit]):
					return "the \"%s\" of a %s is not drawn%s as the land loads: %s" % [met[way], kind, " in the lamp's light" if lit else " out of the lamp's light", way]
		if not met.values().has(&"Staying") or not met.values().has(&"Keep"):
			return "only %s of a %s were looked at" % [met.values(), kind]
	return ""


## A journey that begins or is taken up again below ground comes to the land without another loading picture.
func _is_made_ready_below_ground_too() -> String:
	await _close()
	for mesh in Kit.standing():
		mesh.remove_meta("form")
	drive = Driver.new(self, Below.dug(Vector2i(32, 32), [Rect2i(2, 2, 1, 1), Rect2i(12, 12, 9, 9)], HOME))
	_settle()
	if drive.view.terrain.cave == null:
		return "the floor does not lie below ground"
	for mesh in Kit.standing():
		if not mesh.has_meta("form"):
			return "the trees and rocks are not made ready below ground"
	return ""


## What decides, for each surface of a node, which shader the renderer makes: what it is drawn with, how the mesh is
## laid out and whether it is one of many.
static func _ways(node: GeometryInstance3D) -> Array[Array]:
	var found: Array[Array] = []
	var mesh := _mesh_of(node)
	for surface in mesh.get_surface_count() if node.visible else 0:
		var own: Material = node.get_surface_override_material(surface) if node is MeshInstance3D else null
		for paint: Material in [node.material_override if node.material_override != null else own if own != null else mesh.surface_get_material(surface),
				node.material_overlay]:
			while paint != null:
				found.append([paint.shader if paint is ShaderMaterial else paint, mesh.surface_get_format(surface) & ~Mesh.ARRAY_FORMAT_INDEX, node is MultiMeshInstance3D])
				paint = paint.next_pass
	return found


## What the first surface is drawn with, or null where there is none.
static func _paint_of(node: GeometryInstance3D) -> Material:
	var mesh := _mesh_of(node)
	if mesh.get_surface_count() == 0:
		return null
	if node is MultiMeshInstance3D:
		return node.material_override if node.material_override != null else mesh.surface_get_material(0)
	return node.get_active_material(0)


static func _mesh_of(node: GeometryInstance3D) -> Mesh:
	return node.multimesh.mesh if node is MultiMeshInstance3D and node.multimesh != null else (node as MeshInstance3D).mesh


## Every corner of the foot and of the rest is told how the wind moves a plant there; one on the cut how it moves
## the two ends of the edge that was cut, or what closes the foot would part from its walls.
func _wind_after_a_cut(id: String, shape: String) -> String:
	var moves: Dictionary = Plants.row(id).shapes.filter(func(each: Dictionary) -> bool: return each.id == shape)[0]
	var form: Form = Form.of(Plants.mesh(id, shape))
	var cut := 0
	for part: ArrayMesh in [form.foot, form.rest]:
		var arrays := part.surface_get_arrays(0)
		for i in arrays[Mesh.ARRAY_VERTEX].size():
			var at: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
			var told := [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2].map(func(channel: int) -> Vector4:
				return Vector4(arrays[channel][i * 4], arrays[channel][i * 4 + 1], arrays[channel][i * 4 + 2], arrays[channel][i * 4 + 3]))
			var edge := Vector3(told[1].x, told[1].y, told[1].z)
			cut += int(edge != Vector3.ZERO)
			if edge == Vector3.ZERO and absf(at.y - FOOT) < 0.00001:
				return "a corner on the cut of a %s at %s does not say what edge it is of" % [id, at]
			# What closes the foot goes with the straight line between two corners of the cut, whatever the wind does there.
			var first: int = i - i % 3
			if range(first, first + 3).all(func(k: int) -> bool: return absf(arrays[Mesh.ARRAY_VERTEX][k].y - FOOT) < 0.00001):
				continue
			for end: Array in [[at - edge * told[1].w, told[0]]] + ([] if edge == Vector3.ZERO else [[at + edge * (1.0 - told[1].w), told[2]]]):
				var wanted := Plants.give(end[0], moves)
				if end[1].distance_to(Vector4(wanted.r, wanted.g, wanted.b, wanted.a)) > 0.002:
					return "at %s a cut %s is told %s of the wind, not %s" % [at, id, end[1], wanted]
	return "" if cut > 20 else "only %d corners of a cut %s are on the cut" % [cut, id]


## The faces of a mesh that close something in: all but those of one sheet, which have no bark.
static func _walls(mesh: Mesh) -> PackedVector3Array:
	var source := mesh.surface_get_material(0) as ShaderMaterial
	if source == null or "cull_disabled" not in source.shader.code:
		return mesh.get_faces()
	var arrays := mesh.surface_get_arrays(0)
	var found := PackedVector3Array()
	for corner: int in arrays[Mesh.ARRAY_INDEX]:
		if arrays[Mesh.ARRAY_TEX_UV2][corner].x >= 0.0:
			found.append(arrays[Mesh.ARRAY_VERTEX][corner])
	return found


static func _area(faces: PackedVector3Array) -> float:
	var sum := 0.0
	for i in range(0, faces.size(), 3):
		sum += (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i]).length() * 0.5
	return sum


## The shadow is that of the whole, the parts cast none, and the passes stand in the order that shows
## what is behind.
func _is_drawn_in_order() -> String:
	var glowing := 0
	for kind: String in ["tree", "rock", "landmark"]:
		await _land({PLACE: kind}, BEHIND)
		var node: Node3D = _thin()[PLACE]
		var whole: GeometryInstance3D = node.get_node("Shadow")
		if whole.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or _whole(PLACE) != whole.global_transform * _mesh_of(whole).get_faces():
			return "the shadow is not that of the whole %s" % kind
		var planted: float = drive.view.land.step_metres * world.truth[PLACE].corners.x
		var foot: GeometryInstance3D = node.get_node("Foot")
		if kind != "tree" and absf((foot.global_transform * _mesh_of(foot).get_aabb()).end.y - planted - FOOT) > 0.001:
			return "the foot of the %s does not end %.2f m above the ground it stands on" % [kind, FOOT]
		for part: String in ["LeavingClaim", "LeavingDim", "Leaving", "StayingDim", "Staying", "Keep"]:
			var rest: MeshInstance3D = node.get_node(part)
			if rest.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				return "%s casts a shadow of its own" % part
			if rest.visible != (part == "Staying"):
				return "at rest %s is %s" % [part, "drawn" if rest.visible else "not drawn"]
		for surface in (node.get_node("Staying") as MeshInstance3D).mesh.get_surface_count():
			var order: Array[int] = [SeeThrough.LAID_PRIORITY, (node.get_node("Leaving") as MeshInstance3D).get_surface_override_material(surface).render_priority]
			var step: Material = (node.get_node("Staying") as MeshInstance3D).get_surface_override_material(surface)
			while step != null:
				order.append(step.render_priority)
				step = step.next_pass
			var source := _source(node, surface)
			if source is StandardMaterial3D and source.emission_enabled:
				glowing += 1
				for faces: ShaderMaterial in [(node.get_node("Leaving") as MeshInstance3D).get_surface_override_material(surface),
						(node.get_node("Staying") as MeshInstance3D).get_surface_override_material(surface).next_pass]:
					if faces.get_shader_parameter("glow") != source.emission:
						return "what glows on the %s does not glow while it is seen through" % kind
			order.insert(3, (node.get_node("StayingDim") as MeshInstance3D).get_surface_override_material(surface).render_priority)
			order.insert(6, (node.get_node("Keep") as MeshInstance3D).get_surface_override_material(surface).render_priority)
			for i in range(1, order.size()):
				if order[i] <= order[i - 1]:
					return "the passes are drawn in the order %s" % [order]
			if order.size() != 8 or order[6] >= 0 or order[7] <= 0:
				return "the passes stand at %s, not before and after all else that is seen through" % [order]
	if glowing == 0:
		return "nothing that glows was tried"
	return ""


## The material of the whole that this surface of the see-through parts stands for.
static func _source(node: Node3D, surface: int) -> Material:
	return (node.get_node("Staying") as MeshInstance3D).mesh.surface_get_material(surface)


## Land on which one building stands in many cells.
class Lot:
	extends Node3D
	var thing := Things.Standing.new()
	var cells := {}

	func has_seen(_cell: Vector2i) -> bool:
		return true

	func standing(cell: Vector2i) -> Things.Standing:
		return thing if cells.has(cell) else null


## Land the character has seen nothing of, and nothing stands on it.
class Bare:
	extends Node3D

	func has_seen(_cell: Vector2i) -> bool:
		return false

	func standing(_cell: Vector2i) -> Things.Standing:
		return null


## A house of the parts of #240, two storeys high on one side and with a corner left out, goes by the
## same rule from each of its cells: wherever it hides some of a body it goes, and as one thing.
func _a_house_of_parts_goes_as_one() -> String:
	await _land({})
	var rows := [["#w##", "w..w", "#..#", "#d#_"], ["#w#", "w.w", "###"]]
	var mesh := _building(rows)
	var lot := Lot.new()
	var bare := Bare.new()
	var corner := Vector2i(14, 14)
	lot.thing.cell = corner
	lot.thing.whole = mesh
	lot.thing.form = _hollow(mesh)
	lot.thing.place = Transform3D(Basis.IDENTITY, Vector3(corner.x, 0.0, corner.y))
	lot.thing.holder = Node3D.new()
	for node: Node in [lot, bare, lot.thing.holder]:
		drive.view.add_child(node)
	lot.thing.take_out = func(_out: bool) -> void: pass
	lot.thing.meet = func(_mesh: Mesh) -> void: pass
	for y in rows[0].size():
		for x in rows[0][y].length():
			if rows[0][y][x] != "_":
				lot.cells[corner + Vector2i(x, y)] = true
	var faces: PackedVector3Array = lot.thing.place * mesh.get_faces()
	var camera: Camera3D = drive.view.camera
	var went := 0
	var clear := 0
	for i in 24:
		var pitch: float = [12.0, 39.0, 60.0][i % 3]
		var yaw := i * TAU / 24.0 + 0.1
		var toward := Vector3(sin(yaw), 0.0, cos(yaw))
		var away: float = [3.2, 4.5, 6.5][i / 3 % 3]
		var at := Vector3(corner.x + 2.0, 0.0, corner.y + 2.0) - toward * away
		camera.look_at_from_position(at + (toward * cos(deg_to_rad(pitch)) + Vector3.UP * sin(deg_to_rad(pitch))) * 15.5, at)
		var found := Foreground.things(camera.global_position, [at], bare, bare, lot)
		if found[2].keys() not in [[], [corner]] or not found[0].is_empty() or not found[1].is_empty():
			return "the house is found as %s" % [found]
		if not found[2].is_empty():
			went += 1
			continue
		clear += 1
		var share: float = Cover.hidden(Cover.figure(at), faces, camera).share
		if share > TOUCHED:
			return "from %.2f at %d degrees the house hides %.2f of a body at %s and stays whole" % [yaw, pitch, share, at]
	if went < 6 or clear < 4:
		return "the house went only %d times and was out of the way %d times" % [went, clear]
	var things := Things.new()
	things.advance({corner: true}, lot.standing, 0.0)
	if lot.thing.holder.get_child_count() != 1 or lot.thing.holder.get_child(0).get_node("Staying").mesh.get_surface_count() != lot.thing.form.materials.size():
		return "the house is not drawn see-through as one thing"
	# Nothing reaches further beyond its cells than is looked for.
	for box: AABB in lot.thing.form.boxes:
		if maxf(-box.position.x, box.end.x - 4.0) > Things.OVERHANG or maxf(-box.position.z, box.end.z - 4.0) > Things.OVERHANG:
			return "the house reaches to %s" % box
	_summary += ", a house of parts went %d times of 24" % went
	return ""


## Standing.hides() matches the direct per-box rule whether the eye is above, level with, or below
## the foot, including multi-box forms where whole_box enters earlier than the hiding box.
func _hides_agrees_with_boxes_at_every_slope() -> String:
	var direct := func(thing: Things.Standing, point: Vector3, eye: Vector3, half: float) -> bool:
		var back := thing.place.affine_inverse()
		var foot := back * point
		var to := back * eye
		var flat := Vector2(to.x - foot.x, to.z - foot.z)
		var far := flat.length()
		var way := flat / far
		var slope := (to.y - foot.y) / far
		for box in thing.form.boxes:
			var enters := Things.Standing._enters(box, foot.x, foot.z, way.x, way.y, half)
			if enters < far and box.end.y > foot.y + slope * maxf(enters, 0.0):
				return true
		return false
	var make_thing := func(boxes: Array[AABB]) -> Things.Standing:
		var parts := Form.Parts.new()
		for i in boxes.size():
			parts.tops[Vector2i(i, 0)] = boxes[i]
		var thing := Things.Standing.new()
		thing.form = Form.new(parts, [] as Array[Material])
		thing.place = Transform3D.IDENTITY
		return thing
	# Counterexample where eye is below feet and the nearer box is too low while the farther hides.
	var two: Array[AABB] = [
		AABB(Vector3(1.0, 0.0, -0.5), Vector3(1.0, 5.0, 1.0)),
		AABB(Vector3(7.0, 0.0, -0.5), Vector3(1.0, 5.0, 1.0)),
	]
	var pair: Things.Standing = make_thing.call(two)
	if not pair.hides(Vector3(0.0, 10.0, 0.0), Vector3(10.0, 0.0, 0.0), 0.3):
		return "hides() missed a hiding box when the eye is below the foot"
	var rng := RandomNumberGenerator.new()
	rng.seed = 439
	var below_hits := 0
	var above_hits := 0
	for n in 500:
		var boxes: Array[AABB] = []
		for k in rng.randi_range(2, 5):
			var pos := Vector3(rng.randf_range(-6.0, 6.0), 0.0, rng.randf_range(-6.0, 6.0))
			var size := Vector3(rng.randf_range(0.5, 2.5), rng.randf_range(0.5, 8.0), rng.randf_range(0.5, 2.5))
			boxes.append(AABB(pos, size))
		var thing: Things.Standing = make_thing.call(boxes)
		var foot := Vector3(rng.randf_range(-8.0, 8.0), rng.randf_range(0.0, 5.0), rng.randf_range(-8.0, 8.0))
		var yaw := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(2.0, 16.0)
		var dy := rng.randf_range(-8.0, 8.0)
		var eye := foot + Vector3(cos(yaw) * dist, dy, sin(yaw) * dist)
		var got := thing.hides(foot, eye, 0.3)
		var want: bool = direct.call(thing, foot, eye, 0.3)
		if got != want:
			return "case %d: hides()=%s, direct=%s (foot=%s eye=%s)" % [n, got, want, foot, eye]
		if got and dy < 0.0:
			below_hits += 1
		elif got and dy >= 0.0:
			above_hits += 1
	if below_hits < 10 or above_hits < 10:
		return "too few hits: below=%d above=%d" % [below_hits, above_hits]
	return ""


## No order is sent, the camera stays, and a tree or a rock stops the player as before.
func _leaves_the_rest_alone() -> String:
	for kind: String in ["tree", "rock"]:
		await _land({PLACE: kind}, BEHIND)
		var boxes: Array[AABB] = drive.view.land.standing_in(PLACE)
		drive.view.terrain.thin({}, 60.0)
		drive.view.land.thin({}, 60.0)
		if boxes.is_empty() or boxes != drive.view.land.standing_in(PLACE):
			return "the approach to the %s changed with how it is drawn" % kind
	if not drive.view.port.issued.is_empty():
		return "commands were sent: %s" % [drive.view.port.issued]
	var camera: Camera3D = drive.view.camera
	if camera.yaw != camera.QUARTER_YAW or camera.pitch != camera.QUARTER_PITCH or camera.distance != camera.QUARTER_DISTANCE:
		return "the camera was moved"
	return ""
