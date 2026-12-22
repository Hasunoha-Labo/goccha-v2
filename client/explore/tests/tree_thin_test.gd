extends SceneTree
## Trees that stand before the player, or before an opponent, a chest or a sack in sight, are seen
## through, each as a whole, and no other: held against the pixels each whole tree covers of a
## body, at every turn and tilt. Nothing unseen changes them, and the shadow, the world, the
## orders and the rock stay as they were. tree_glass_shot.gd holds the picture itself.

const Driver := preload("res://explore/tests/driver.gd")
const Wood := preload("res://explore/tests/wood_world.gd")
const Cases := preload("res://explore/tests/case_runner.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
const DrawnRock := preload("res://explore/tests/drawn_rock.gd")
const DrawnHit := preload("res://explore/tests/drawn_hit.gd")
const Vegetation := preload("res://explore/v1_look/vegetation.gd")
const SeeThrough := preload("res://explore/see_through/see_through.gd")
const UNIT := GocchaExplore.UNITS_PER_TILE
const HOME := Vector2(16.5, 16.5)
## The tree nearest to the player on the line to the camera at the default view, and the place
## right behind it.
const TREE := Vector2i(14, 18)
const BEHIND := Vector2(15.0, 18.0)
## A tree further off the line to a body than its reach and half the body's width stays whole. So
## may one that covers less than this share of the body: the tip of a bough beside it.
const SPARED := 1.2
const TOUCHED := 0.02

var world: Wood
var drive: Driver
var _summary := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await Cases.run(self, [_all_that_hide_the_player_and_no_other, _others_in_sight_read_too, _unseen_changes_nothing,
			_goes_and_comes_back_gently, _survives_a_rebuilt_chunk, _pointer_meets_what_is_drawn, _is_one_tree_in_two_parts,
			_leaves_the_rest_alone], _close, func(count: int) -> String:
				return "thin trees: %d cases%s" % [count, _summary])


func _close() -> void:
	if drive != null:
		await drive.dispose()
		drive = null


func _wood(trees: Array[Vector2i], at := HOME) -> void:
	await _close()
	world = Wood.grown(trees, at)
	drive = Driver.new(self, world)
	_settle()


func _settle() -> void:
	for i in 40:
		drive.frame()


## The nodes drawing trees see-through, by cell.
func _thin() -> Dictionary:
	var found := {}
	for chunk: Node3D in drive.view.terrain.get_children():
		for node: Node in chunk.get_children():
			if node.name.begins_with("Thin_"):
				found[Vector2i(floori(node.global_position.x), floori(node.global_position.z))] = node
	return found


## The whole tree in `cell` as the kit grows it, in world triangles.
func _whole(cell: Vector2i) -> PackedVector3Array:
	for record: Array in drive.view.terrain._placed(cell):
		return record[1] * (record[2] as Mesh).get_faces()
	return PackedVector3Array()


## A wood with a tree in every other cell, all of it walked before: at every turn and three tilts
## each tree that covers some of the player is thin, from however far it does, and each thin tree
## stands between the player and the camera.
func _all_that_hide_the_player_and_no_other() -> String:
	var trees: Array[Vector2i] = []
	for y in range(4, 30, 2):
		for x in range(4, 30, 2):
			trees.append(Vector2i(x, y))
	await _wood(trees, Vector2(5.5, 5.5))
	for y in range(5, 30, 4):
		for x in range(5, 30, 4):
			world.warp(Vector2(x + 0.5, y + 0.5))
			drive.frame()
	# Two trees stand right beside this place, a little before or behind it as the view turns.
	world.warp(Vector2(16.7, 15.3))
	var hiding := 0
	var most := 0
	var farthest := 0.0
	for pitch: float in [12.0, 39.0, 78.0]:
		drive.view.camera.pitch = pitch
		for turn in 8:
			_settle()
			var thin := _thin()
			most = maxi(most, thin.size())
			var at: Vector3 = drive.view.player.position
			var eye: Vector3 = drive.view.camera.global_position
			var way := Vector2(eye.x - at.x, eye.z - at.z).normalized()
			var body := DrawnRock.figure(at)
			for cell in trees:
				var off := Vector2(cell) + Vector2(0.5, 0.5) - Vector2(at.x, at.z)
				if off.length() > 14.0 or off.dot(way) > Vector2(eye.x - at.x, eye.z - at.z).length() - 1.0:
					continue
				if thin.has(cell):
					if off.dot(way) <= 0.0 or absf(off.cross(way)) > SPARED:
						return "at %d degrees, turn %d, the tree at %s is thin though it is not before the player" % [pitch, turn, cell]
				elif off.dot(way) > 0.0 and absf(off.cross(way)) < SPARED:
					var share: float = Cover.hidden(body, _whole(cell), drive.view.camera).share
					if share > TOUCHED:
						return "at %d degrees, turn %d, the whole tree at %s hides %.2f of the player" % [pitch, turn, cell, share]
				if thin.has(cell) and Cover.hidden(body, _whole(cell), drive.view.camera).share > TOUCHED:
					hiding += 1
					farthest = maxf(farthest, off.length())
			drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-45.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	if hiding < 8 or farthest < 4.0:
		return "the wood proves too little: %d trees hid the player, the farthest %.1f m off" % [hiding, farthest]
	_summary += ", %d trees hid the player, the farthest %.1f m off, at most %d thin at once" % [hiding, farthest, most]
	return ""


## An opponent, a chest and a sack in sight each thin the tree before them, which comes back when
## they are gone.
func _others_in_sight_read_too() -> String:
	await _wood([TREE], BEHIND + Vector2(3.0, 0.0))
	if not _thin().is_empty():
		return "a tree with nobody behind it is thin"
	var at := Vector2i(BEHIND * UNIT)
	for kind: String in ["opponent", "chest", "sack"]:
		match kind:
			"opponent":
				world.rows.append(_foe(BEHIND))
			"chest":
				world.chests.append({"observed_id": 31, "position": at, "visible": true, "last_seen_tick": 0, "heading": 0.0, "opened": false})
			"sack":
				world.sacks.append({"observed_id": 31, "position": at, "visible": true, "last_seen_tick": 0})
		_settle()
		if _thin().keys() != [TREE]:
			return "the tree before the %s is not seen through" % kind
		world.rows.clear()
		world.chests.clear()
		world.sacks.clear()
		_settle()
		if not _thin().is_empty():
			return "the tree stays thin once the %s is gone" % kind
	return ""


func _foe(at: Vector2) -> Dictionary:
	return {"observed_id": 31, "kind": "iron_beetle", "position": Vector2i(at * UNIT), "heading": 0.0,
		"phase": "idle", "phase_start_tick": 0, "phase_end_tick": 0, "weapon": "", "armor": "scale_armor"}


## Whoever or whatever is not in sight right now thins nothing, and a tree never seen stays whole
## even before the player; once seen it goes, though it is only remembered by then.
func _unseen_changes_nothing() -> String:
	await _wood([TREE], BEHIND + Vector2(3.0, 0.0))
	var at := Vector2i(BEHIND * UNIT)
	world.rows.append(_foe(BEHIND).merged({"visible": false}))
	world.chests.append({"observed_id": 32, "position": at, "visible": false, "last_seen_tick": 0, "heading": 0.0, "opened": false})
	world.sacks.append({"observed_id": 33, "position": at, "visible": false, "last_seen_tick": 0})
	_settle()
	if not _thin().is_empty():
		return "what is not in sight thinned a tree"
	var far := Vector2i(12, 20)
	await _wood([far], HOME)
	drive.view.camera.pitch = 12.0
	_settle()
	if world.land(0).has(far) or not _thin().is_empty():
		return "a tree never seen is seen through"
	world.warp(Vector2(14.5, 18.5))
	_settle()
	world.warp(HOME)
	_settle()
	if world.land(0)[far].visible or _thin().keys() != [far]:
		return "a remembered tree before the player is not seen through"
	return ""


## On arrival a tree is already as it will be. Later it goes and comes back over some frames, also
## while the world is paused, and one turned back on its way does not jump.
func _goes_and_comes_back_gently() -> String:
	await _wood([TREE], BEHIND)
	await drive.dispose()
	drive = Driver.new(self, world)
	drive.frame(0.0)
	if _gone(TREE) != 1.0:
		return "on arrival the tree before the player has gone only %.2f" % _gone(TREE)
	drive.tap(KEY_SPACE)
	drive.frame(0.0)
	var before := 1.0
	var frames := 0
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	for i in 120:
		drive.frame(1.0 / 60.0)
		var now := _gone(TREE)
		if now > before:
			return "coming back, the tree went from %.3f to %.3f" % [before, now]
		if before - now > 0.06:
			return "coming back, one frame moved the tree by %.3f" % (before - now)
		before = now
		if now == 0.0:
			break
		frames += 1
	if before != 0.0 or not _thin().is_empty():
		return "after two seconds the tree is not whole again"
	if frames < 20:
		return "the tree came back in %d frames" % frames
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	for i in 12:
		drive.frame(1.0 / 60.0)
	before = _gone(TREE)
	drive.drag(MOUSE_BUTTON_RIGHT, Vector2(-180.0 / Driver.DEGREES_PER_PIXEL, 0.0))
	if before <= 0.1 or before >= 0.9:
		return "the tree is not on its way after 0.2 s but at %.2f" % before
	for i in 60:
		drive.frame(1.0 / 60.0)
		if absf(_gone(TREE) - before) > 0.06:
			return "turned back, one frame moved the tree by %.3f" % absf(_gone(TREE) - before)
		before = _gone(TREE)
	_summary += ", back in %.2f s" % (frames / 60.0)
	return ""


## How far the tree in `cell` has gone, as told to what is drawn of it.
func _gone(cell: Vector2i) -> float:
	var node: Node3D = _thin().get(cell)
	return 0.0 if node == null else (node.get_node("Staying") as MeshInstance3D).get_instance_shader_parameter("gone")


## A chunk built again shows the thin tree again from the same frame.
func _survives_a_rebuilt_chunk() -> String:
	await _wood([TREE], BEHIND)
	for open: bool in [true, false]:
		drive.view.terrain.open_ground(Vector2i(20, 20), open)
		drive.frame()
		if _gone(TREE) != 1.0:
			return "after the chunk was built again the tree is at %.2f" % _gone(TREE)
	return ""


## Through what is thinned of a tree a click reaches the ground that shows there; on its foot it
## means the tree, and the way up to it is as before.
func _pointer_meets_what_is_drawn() -> String:
	await _wood([TREE], BEHIND)
	var camera: Camera3D = drive.view.camera
	var root := Vector3(TREE.x + 0.5, drive.view.terrain.height(Vector3(TREE.x + 0.5, 0.0, TREE.y + 0.5)), TREE.y + 0.5)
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
					return "a click at %s passes the thinned tree but names %s, not %s" % [screen, place, below.point]
				ground += 1
			else:
				if drawn.point.y > root.y + Vegetation.FOOT + 0.001:
					return "something solid of the tree is drawn at %.2f m" % (drawn.point.y - root.y)
				if Vector2i(floori(place.x), floori(place.z)) != TREE:
					return "a click on the tree's foot names %s" % place
				feet += 1
	if ground < 20 or feet < 3:
		return "the clicks met only %d of the ground and %d of the foot" % [ground, feet]
	drive.view.terrain.thin({}, 60.0)
	var crown := camera.unproject_position(root + Vector3.UP * 0.8)
	var at: Vector3 = drive.view.pointer.ground(crown)
	if Vector2i(floori(at.x), floori(at.z)) != TREE:
		return "a click on the whole tree again names %s" % at
	return ""


## The foot and the rest make up the very tree, cut level at the plants' own height, and the
## passes stand in the order that shows what is behind.
func _is_one_tree_in_two_parts() -> String:
	await _wood([TREE], BEHIND)
	var node: Node3D = _thin()[TREE]
	var foot: MeshInstance3D = node.get_node("Foot")
	var whole: MeshInstance3D = node.get_node("Shadow")
	if whole.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY or _whole(TREE) != whole.global_transform * whole.mesh.get_faces():
		return "the shadow is not that of the whole tree"
	for part: String in ["LeavingClaim", "Leaving", "Staying"]:
		var rest: MeshInstance3D = node.get_node(part)
		if rest.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			return "%s casts a shadow of its own" % part
		if not is_equal_approx(rest.mesh.get_aabb().position.y, Vegetation.FOOT) or not is_equal_approx(foot.mesh.get_aabb().end.y, Vegetation.FOOT):
			return "the tree is cut at %.4f and %.4f m" % [foot.mesh.get_aabb().end.y, rest.mesh.get_aabb().position.y]
		if not foot.mesh.get_aabb().merge(rest.mesh.get_aabb()).is_equal_approx(whole.mesh.get_aabb()):
			return "the two parts do not make up the tree"
		if part != "Staying" and rest.visible:
			return "%s is still drawn at rest" % part
	var order: Array[int] = [SeeThrough.LAID_PRIORITY, (node.get_node("Leaving") as MeshInstance3D).material_override.render_priority]
	var step: Material = (node.get_node("Staying") as MeshInstance3D).material_override
	while step != null:
		order.append(step.render_priority)
		if step.get_shader_parameter("rest") != SeeThrough.REST:
			return "the pass at %d is not told how much stays" % step.render_priority
		step = step.next_pass
	for i in range(1, order.size()):
		if order[i] <= order[i - 1]:
			return "the passes are drawn in the order %s" % [order]
	if order.size() != 6 or order[4] >= 0 or order[5] <= 0:
		return "the passes stand at %s, not before and after all else that is seen through" % [order]
	return ""


## No order is sent, the camera stays, the tree stops the player as before, and rock goes low as
## it did and is never seen through.
func _leaves_the_rest_alone() -> String:
	await _wood([TREE], BEHIND)
	var boxes: Array[AABB] = drive.view.land.standing_in(TREE)
	drive.view.terrain.thin({}, 60.0)
	if boxes.is_empty() or boxes != drive.view.land.standing_in(TREE):
		return "the approach to the tree changed with how it is drawn"
	if not drive.view.port.issued.is_empty():
		return "commands were sent: %s" % [drive.view.port.issued]
	var camera: Camera3D = drive.view.camera
	if camera.yaw != camera.QUARTER_YAW or camera.pitch != camera.QUARTER_PITCH or camera.distance != camera.QUARTER_DISTANCE:
		return "the camera was moved"
	await _close()
	world = Wood.grown([], BEHIND)
	world.truth[TREE].ground = "rock"
	drive = Driver.new(self, world)
	_settle()
	if not _thin().is_empty() or DrawnRock.low_cells(drive.view.terrain) != [TREE]:
		return "the rock before the player is not low, or is seen through"
	return ""
