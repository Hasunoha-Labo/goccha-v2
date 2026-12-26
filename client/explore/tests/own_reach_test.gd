extends SceneTree
## How far their steps are heard, as it is drawn on the floor round whoever keeps low. Either nothing of
## it is drawn, because the body covers all of it, or its edge is one closed ring round the body, which
## only what no sound goes through may cut.
## just pixels: --resolution 192x128

const OwnReach := preload("res://explore/own_reach.gd")
const GRAINS := 18
## Further than any step of theirs carries [m]: scale armour of adamant on stone comes to 9.2 (sound.rs).
const LONGEST := 11.0
## A grain is of the edge from here on; the faint ground within it stays below.
const EDGE := 0.28
const DRAWN := 0.01
## So many grains at most lie past a corner of rock beyond the edge, an eighth of a cell: how far it is there
## comes from the cells round it, and one of them may lie on the other side.
const SLIPS := 40
const HZ := 60.0
const BODY := float(GocchaExplore.BODY_RADIUS_UNITS) / GocchaExplore.UNITS_PER_TILE
## Of the edge beside the body.
const SPARE := 2.0 / GRAINS


class Level extends Node3D:
	func height_in(_cell: Vector2i, _at: Vector3) -> float:
		return 0.0


## Stands at a place and has steps that carry so far. `open` tells where a sound goes.
class Place extends RefCounted:
	var paused := false
	var at := Vector2.ZERO
	var reach := 0.0
	var open := func(_cell: Vector2i) -> bool: return true

	func player_point() -> Vector3:
		return Vector3(at.x, 0.0, at.y)

	## As sound.rs spreads it.
	func own_reach() -> Dictionary:
		var here := Vector2i(at.floor())
		var far := {here: 0.0}
		var due := [here]
		while not due.is_empty():
			var cell: Vector2i = due.pop_front()
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					var next := cell + Vector2i(x, y)
					var gone: float = far[cell] + (1.414 if x != 0 and y != 0 else 1.0)
					if gone > reach + 1.414 or gone >= far.get(next, INF) or not open.call(next):
						continue
					if x != 0 and y != 0 and not (open.call(cell + Vector2i(x, 0)) and open.call(cell + Vector2i(0, y))):
						continue
					far[next] = gone
					due.append(next)
		return {"reach": reach, "cells": PackedVector2Array(far.keys()), "away": PackedFloat32Array(far.values())}


var place := Place.new()
var level := Level.new()
var shown: MeshInstance3D
var window := SubViewport.new()
var camera := Camera3D.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.add_child(level)
	window.own_world_3d = true
	window.transparent_bg = true
	window.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(window)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.rotation.x = -PI / 2.0
	window.add_child(camera)
	var failure := _comes_and_goes_without_a_jump()
	if failure == "" and DisplayServer.get_name() != "headless":
		failure = await _nothing_or_a_ring()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_%s_OK" % ("OWN_REACH_TEST" if DisplayServer.get_name() != "headless" else "TEST"))
	quit()


func _anew() -> void:
	if shown != null:
		shown.free()
	shown = OwnReach.new()
	window.add_child(shown)


## Over reaches that wander past the body's own ground and back, what is seen of it never leaps, in no
## cell either, and it is never drawn as short as the ground the body covers.
func _comes_and_goes_without_a_jump() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4061
	_anew()
	var was := [0.0, 0.0]
	var cells: Dictionary[Vector2i, float] = {}
	var seen := {}
	for go in 200:
		place.at = Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0))
		place.reach = rng.randf_range(0.0, 2.0 * BODY if go % 2 == 0 else LONGEST)
		for i in rng.randi_range(1, 60):
			if i % 20 == 0:
				shown.step()
			shown.refresh(place, level, 1.0 / HZ)
			var paint: ShaderMaterial = shown.material_override
			var now := [paint.get_shader_parameter("strength") if shown.visible else 0.0, paint.get_shader_parameter("reach")]
			seen[shown.visible] = true
			if shown.visible and now[1] < BODY:
				return "a reach of %.3f m is drawn %.3f m far, under the body" % [place.reach, now[1]]
			if absf(now[0] - was[0]) > 0.1:
				return "it leaps from %.2f to %.2f of its strength" % [was[0], now[0]]
			if was[0] > 0.0 and now[0] > 0.0 and absf(now[1] - was[1]) > 0.1:
				return "it leaps from %.2f to %.2f m" % [was[1], now[1]]
			for cell in shown._shown:
				if was[0] > 0.0 and now[0] > 0.0 and cells.has(cell) and absf(shown._shown[cell] - cells[cell]) > 1.01 * OwnReach.FOLLOW / HZ:
					return "the cell %s leaps from %.2f to %.2f m of the way" % [cell, cells[cell], shown._shown[cell]]
			cells = shown._shown.duplicate()
			was = now
		if shown.visible and place.reach > BODY + SPARE:
			var failure := _covers_what_it_is_told()
			if failure != "":
				return failure
	return "" if seen.size() == 2 else "it was never both drawn and not drawn"


## It lies in every cell that the world names, and in others only while it shrinks out of them.
func _covers_what_it_is_told() -> String:
	var covered := {}
	var faces := shown.mesh.get_faces()
	for i in range(0, faces.size(), 3):
		var middle := (faces[i] + faces[i + 1] + faces[i + 2]) / 3.0
		covered[Vector2(floorf(middle.x), floorf(middle.z))] = true
	for cell: Vector2 in place.own_reach().cells:
		if not covered.has(cell):
			return "a reach of %.3f m leaves out the cell %s" % [place.reach, cell]
	return ""


## In the open, and in rock and passages drawn at random.
func _nothing_or_a_ring() -> String:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4062
	var failures := PackedStringArray()
	var drawn := 0
	for go in 480:
		var walls := {}
		if go % 2 == 1:
			for cell in 160:
				walls[Vector2i(rng.randi_range(-7, 7), rng.randi_range(-7, 7))] = true
			walls.erase(Vector2i.ZERO)
		place.open = func(cell: Vector2i) -> bool: return not walls.has(cell)
		# No wall stands nearer to a body than its own width.
		place.at = Vector2(rng.randf_range(BODY, 1.0 - BODY), rng.randf_range(BODY, 1.0 - BODY)) if go % 2 == 1 \
				else Vector2(rng.randf(), rng.randf())
		place.reach = LONGEST * pow(go / 479.0, 2.0)
		_anew()
		for i in 60:
			shown.refresh(place, level, 1.0 / HZ)
		var side := 2 * GRAINS * (ceili(place.reach) + 3)
		window.size = Vector2i(side, side)
		camera.size = float(side) / GRAINS
		camera.position = Vector3(0.0, 5.0, 0.0)
		await RenderingServer.frame_post_draw
		var picture := window.get_texture().get_image()
		var failure := _judge(picture, side, go % 2 == 0)
		drawn += int(shown.visible)
		if failure != "":
			failures.append("%.3f m from %.2v %s: %s" % [place.reach, place.at, "between walls" if go % 2 == 1 else "in the open", failure])
			if OS.get_cmdline_user_args().has("--capture") and failures.size() <= 6:
				picture.resize(side * 4, side * 4, Image.INTERPOLATE_NEAREST)
				picture.save_png("/out/%03d.png" % go)
	print("%d of 480 drawn, %d wrong" % [drawn, failures.size()])
	return "\n".join(failures.slice(0, 12))


func _judge(picture: Image, side: int, in_the_open: bool) -> String:
	var kinds := {}
	var edge := {}
	for y in side:
		for x in side:
			var alpha := picture.get_pixel(x, y).a
			if alpha > DRAWN:
				kinds[Vector2i(x, y)] = alpha
				if alpha > EDGE:
					edge[Vector2i(x, y)] = true
	if kinds.is_empty():
		return "" if place.reach <= BODY + SPARE else "nothing is drawn"
	if place.reach <= BODY:
		return "%d grains are drawn under the body" % kinds.size()
	var middle_of := func(at: Vector2i) -> Vector2: return (Vector2(at) + Vector2(0.5, 0.5) - Vector2.ONE * (side / 2.0)) / GRAINS
	var cell_of := func(at: Vector2i) -> Vector2: return (middle_of.call(at) as Vector2).floor()
	for at: Vector2i in edge:
		if (middle_of.call(at) as Vector2).distance_to(place.at) < BODY:
			return "its edge runs under the body"
	# All that is reached from the feet without crossing the edge or what is closed to a sound.
	var from := Vector2i((place.at * GRAINS).floor()) + Vector2i.ONE * (side / 2)
	var within := {from: true}
	var due := [from]
	while not due.is_empty():
		var at: Vector2i = due.pop_back()
		for by: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var next := at + by
			if within.has(next) or edge.has(next) or not place.open.call(Vector2i(cell_of.call(next))):
				continue
			if not kinds.has(next):
				return "its edge has a gap"
			within[next] = true
			due.append(next)
	if in_the_open:
		var pieces := _joined(edge)
		if pieces != 1:
			return "its edge is in %d pieces" % pieces
	var told := place.own_reach()
	var beyond := 0
	for at: Vector2i in kinds:
		if within.has(at) or edge.has(at) and _beside(at, within):
			continue
		# A niche that the steps just reach shows by itself.
		var niche: bool = told.away[told.cells.find(cell_of.call(at))] <= place.reach
		beyond += int(in_the_open or not niche)
	return "" if beyond <= (0 if in_the_open else SLIPS) else "%d grains beyond its edge are drawn" % beyond


func _beside(at: Vector2i, grains: Dictionary) -> bool:
	for x in [-1, 0, 1]:
		for y in [-1, 0, 1]:
			if grains.has(at + Vector2i(x, y)):
				return true
	return false


## In how many pieces these are, corners joined.
func _joined(grains: Dictionary) -> int:
	var left := grains.duplicate()
	var pieces := 0
	while not left.is_empty():
		pieces += 1
		var due := [left.keys()[0]]
		left.erase(due[0])
		while not due.is_empty():
			var at: Vector2i = due.pop_back()
			for x in [-1, 0, 1]:
				for y in [-1, 0, 1]:
					var next := at + Vector2i(x, y)
					if left.erase(next):
						due.append(next)
	return pieces
