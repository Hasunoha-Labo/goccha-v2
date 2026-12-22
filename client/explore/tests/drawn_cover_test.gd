extends SceneTree
## The occlusion measure against shapes whose answer is known, the first of them one that
## sampling only an item's top face wrongly passes.

const CaseRunner := preload("res://explore/tests/case_runner.gd")
const Cover := preload("res://explore/tests/drawn_cover.gd")
## The share above which loot counts as hidden in loot_flash_test.gd.
const HIDDEN := 0.5

var stage: Node3D
var camera: Camera3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	await CaseRunner.run(self, [
		_a_clear_top_does_not_excuse_a_hidden_front, _nothing_in_the_way, _wholly_behind,
		_half_behind, _nearer_only_in_part, _only_what_is_shown,
	], func() -> void: stage.free(), func(ran: int) -> String: return "drawn cover: %d cases" % ran)


## Level at the origin from 10 m, or from `pitch` degrees above it.
func _look(pitch := 0.0, flat := false) -> void:
	if stage != null:
		stage.free()
	stage = Node3D.new()
	root.add_child(stage)
	camera = Camera3D.new()
	if flat:
		camera.set_orthogonal(4.0, 0.05, 100.0)
	else:
		camera.fov = 30.0
	stage.add_child(camera)
	camera.position = Vector3(0, 0, 10).rotated(Vector3.RIGHT, -deg_to_rad(pitch))
	camera.look_at(Vector3.ZERO)
	camera.make_current()


func _box(size: Vector3, at: Vector3) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = BoxMesh.new()
	part.mesh.size = size
	stage.add_child(part)
	part.position = at
	return part


func _share(item: Node3D, body: Node3D) -> float:
	var seen := Cover.hidden(Cover.drawn(item), Cover.drawn(body), camera)
	print("  hidden %d of %d pixels" % [seen.hidden, seen.pixels])
	return seen.share


## A breastplate standing on edge behind a lower body, seen from the game's kind of height.
func _a_clear_top_does_not_excuse_a_hidden_front() -> String:
	_look(35.0)
	var item := _box(Vector3(0.6, 0.9, 0.15), Vector3.ZERO)
	var body := _box(Vector3(1.2, 0.9, 0.3), Vector3(0, -0.05, 0.5))
	var top := _top_only(item, body, camera.global_position)
	var share := _share(item, body)
	if top > HIDDEN:
		return "the geometry no longer fools the top-only measure: %.2f" % top
	if share <= HIDDEN:
		return "a front hidden behind the body passed: top-only %.2f, whole %.2f" % [top, share]
	print("  top-only %.2f, whole %.2f" % [top, share])
	return ""


## What loot_flash_test.gd measured before: 25 points of the top of the item's box.
static func _top_only(item: MeshInstance3D, body: MeshInstance3D, eye: Vector3) -> float:
	var box: AABB = item.global_transform * item.get_aabb()
	var lost := 0
	for x in 5:
		for z in 5:
			var point := box.position + box.size * Vector3((x + 0.5) / 5.0, 1.0, (z + 0.5) / 5.0)
			var local := body.global_transform.affine_inverse()
			if body.get_aabb().intersects_segment(local * eye, local * point):
				lost += 1
	return lost / 25.0


func _nothing_in_the_way() -> String:
	_look(35.0)
	var item := _box(Vector3.ONE * 0.5, Vector3.ZERO)
	for at: Vector3 in [Vector3(0, 0, -2), Vector3(2, 0, 2)]:
		var share := _share(item, _box(Vector3.ONE, at))
		if share != 0.0:
			return "a body at %s hid %.2f" % [at, share]
	return ""


func _wholly_behind() -> String:
	_look(35.0)
	var share := _share(_box(Vector3.ONE * 0.5, Vector3.ZERO), _box(Vector3(3, 5, 0.2), Vector3(0, 0, 2)))
	return "" if share == 1.0 else "a wall hid only %.2f" % share


func _half_behind() -> String:
	for flat: bool in [false, true]:
		_look(0.0, flat)
		var share := _share(_box(Vector3(1, 1, 0.2), Vector3.ZERO), _box(Vector3(2, 2, 0.2), Vector3(-1, 0, 2)))
		if absf(share - 0.5) > 0.02:
			return "half a wall hid %.2f, orthogonal %s" % [share, flat]
	return ""


## A slanted sheet runs through the item's face: in front of it on one side only, so depth
## has to be compared at each pixel, not once for each shape or triangle.
func _nearer_only_in_part() -> String:
	_look()
	var body := _box(Vector3(4, 2, 0.01), Vector3(0, 0, 0.1))
	body.rotation.y = deg_to_rad(45.0)
	var share := _share(_box(Vector3(1, 1, 0.2), Vector3.ZERO), body)
	return "" if absf(share - 0.5) < 0.02 else "a sheet through the item hid %.2f" % share


## Parts are gathered from below the body and where they stand; hidden ones hide nothing.
func _only_what_is_shown() -> String:
	_look()
	var item := _box(Vector3.ONE * 0.5, Vector3.ZERO)
	var body := Node3D.new()
	stage.add_child(body)
	body.position.z = 2.0
	var wall := _box(Vector3(2, 2, 0.2), Vector3.ZERO)
	wall.reparent(body, false)
	if _share(item, body) != 1.0:
		return "a part of the body was not where it stands"
	wall.visible = false
	return "" if _share(item, body) == 0.0 else "a part not shown hid the item"
