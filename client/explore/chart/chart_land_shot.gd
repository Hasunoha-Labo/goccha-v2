extends SceneTree
## Holds the model of generated lands with every ground, wood and height in them against others, pixel by
## pixel, light and shade included: whatever differs only where the character has not been changes
## nothing in the picture, and paving never seen is a road. Through tools/offscreen/run.sh.
## just pixels:

const Land := preload("res://explore/chart/chart_land.gd")
const Model := preload("res://explore/chart/chart_model.gd")
const Tray := preload("res://explore/chart/chart_tray.gd")
const Blocks := preload("res://explore/v1_look/blocks.gd")
const SIZE := Vector2i(224, 192)
const WINDOW := Vector2i(900, 640)
const PAVING := ["cartway", "footway"]
## Of the cells that lie in the middle of the map, so many have to be told apart.
const LEAST := 400

var _model := Model.new()
var _drawn_kinds := {}


## Land the world would tell of, with its grounds by name and in any order of its own.
class World:
	extends RefCounted
	var names := PackedStringArray(Land.GROUNDS.keys())
	var grounds := PackedStringArray()
	var natural := PackedByteArray()
	var heights := PackedByteArray()
	var known := PackedByteArray()

	func copy() -> World:
		var other := World.new()
		for field: String in ["names", "grounds", "natural", "heights", "known"]:
			other[field] = self[field].duplicate()
		return other

	func is_below() -> bool:
		return false

	func known_features() -> Dictionary:
		return {"features": known, "cells": PackedInt32Array(range(known.size()).filter(func(i: int) -> bool: return known[i] != 0))}

	func terrain(area: Rect2i) -> Dictionary:
		area = area.intersection(Rect2i(Vector2i.ZERO, SIZE))
		var told := PackedByteArray()
		var trees := PackedByteArray()
		var steps := PackedByteArray()
		for y in range(area.position.y, area.end.y + 1):
			for x in range(area.position.x, area.end.x + 1):
				steps.append(heights[y * (SIZE.x + 1) + x])
				if y < area.end.y and x < area.end.x:
					told.append(names.find(grounds[y * SIZE.x + x]))
					trees.append(natural[y * SIZE.x + x])
		return {"ground": told, "natural": trees, "heights": steps, "origin": area.position, "size": area.size,
			"ground_names": names, "natural_names": PackedStringArray(["", "tree"])}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = WINDOW
	root.add_child(_model)
	var failure := ""
	for case in 4:
		failure = await _holds(case)
		if failure != "":
			failure = "land %d: %s" % [case, failure]
			break
	if failure == "" and _drawn_kinds.size() < Land.GROUNDS.size() * 2 - 2:
		failure = "only %s were on the map" % [_drawn_kinds.keys()]
	_model.free()
	Model.forget()
	Blocks._lit = null
	Blocks._glow = null
	for i in 2:
		await process_frame
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_CHART_LAND_SHOT_OK")
	quit()


func _holds(case: int) -> String:
	var luck := RandomNumberGenerator.new()
	luck.seed = case + 1
	var world := _world(luck, 1 + case)
	var middle := Vector2(SIZE) * 0.5 + Vector2(case * 3, 0)
	var size: float = [1.0, 0.5, 2.0, 1.0][case]
	var hero := middle if case % 2 else Vector2.INF
	var land := _learn(world)
	var first := await _picture(land, middle, size, hero)
	first.save_png("/out/%d.png" % case)
	for i in world.known.size():
		if land.shown(Vector2i(i % SIZE.x, i / SIZE.x)) and world.grounds[i] != "unknown":
			_drawn_kinds[[world.grounds[i], world.known[i] != 0]] = true
	# Anything else where nothing is known, light and heights included.
	var other := world.copy()
	var strange := _world(luck, 3)
	var changed := 0
	for y in SIZE.y + 1:
		for x in SIZE.x + 1:
			var near := false
			for by: Vector2i in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.UP, -Vector2i.ONE]:
				near = near or land.shown(Vector2i(x, y) + by)
			if not near:
				other.heights[y * (SIZE.x + 1) + x] = strange.heights[y * (SIZE.x + 1) + x]
			if x < SIZE.x and y < SIZE.y and not land.shown(Vector2i(x, y)):
				other.grounds[y * SIZE.x + x] = strange.grounds[y * SIZE.x + x]
				other.natural[y * SIZE.x + x] = strange.natural[y * SIZE.x + x]
				changed += 1
	if changed < 1000 or (await _picture(_learn(other), middle, size, hero)).get_data() != first.get_data():
		return "land nobody has been near to changes the picture (%d cells of it)" % changed
	other = world.copy()
	for i in world.known.size():
		if world.known[i] == 0 and world.grounds[i] in PAVING:
			other.grounds[i] = "road"
	if (await _picture(_learn(other), middle, size, hero)).get_data() != first.get_data():
		return "paving never seen is no road"
	other = world.copy()
	other.names.reverse()
	if (await _picture(_learn(other), middle, size, hero)).get_data() != first.get_data():
		return "another order of the grounds changes the picture"
	# And what is on the map does change it, each cell where it lies and is in sight. Trees would stand before many.
	world.natural.fill(0)
	first = await _picture(_learn(world), middle, size, hero)
	other = world.copy()
	for i in world.known.size():
		other.grounds[i] = "unknown" if (i % SIZE.x / 8 + i / SIZE.x / 8) % 2 else world.grounds[i]
	var without := await _picture(_learn(other), middle, size, hero)
	var told := 0
	var gone := 0
	var hidden := 0
	for i in world.known.size():
		var cell := Vector2i(i % SIZE.x, i / SIZE.x)
		var foot := _model.tray.foot(Vector2(cell) + Vector2(0.5, 0.5))
		if other.grounds[i] == world.grounds[i] or not land.shown(cell) or _model.tray.inside(foot) < 2.0 * size:
			continue
		var at := Vector2i(_model.tray.point(foot))
		if _behind_land(cell, foot) or _model.hero_rect().has_point(at):
			hidden += 1
			continue
		told += 1
		gone += int(first.get_pixelv(at) != without.get_pixelv(at))
	print("land %d: %d of %d cells in sight left the picture with their ground, %d are hidden" % [case, gone, told, hidden])
	return "" if told > maxi(LEAST, hidden) and gone > told * 0.97 else "%d of %d cells in sight change with their ground, %d are hidden" % [gone, told, hidden]


## Whether land that lies nearer hides the middle of a cell, by the heights the tray tells. These lands are steeper than any in the game.
func _behind_land(cell: Vector2i, foot: Vector3) -> bool:
	var tray := _model.tray
	var tilt := deg_to_rad(Tray.TILT)
	var ray := Vector3(0.0, sin(tilt), cos(tilt)) * tray.away() - foot
	ray /= ray.z
	for i in range(1, 160):
		var at := foot + ray * i * 0.25 * tray.size
		var spot := (Vector2(at.x, at.z) - tray.room.get_center()) / tray.size + tray.middle
		if Vector2i(spot.floor()) / tray.stride() != cell / tray.stride() and tray.foot(spot).y > at.y:
			return true
	return false


## Patches of `patch` cells, so that every ground meets every other. Some of the middle was seen.
func _world(luck: RandomNumberGenerator, patch: int) -> World:
	var world := World.new()
	var names := Land.GROUNDS.keys()
	var patches := {}
	for i in SIZE.x * SIZE.y:
		var at := Vector2i(i % SIZE.x, i / SIZE.x)
		if not patches.has(at / patch):
			patches[at / patch] = [names[luck.randi() % names.size()], int(luck.randf() < 0.1), int(luck.randf() < 0.5)]
		var here: Array = patches[at / patch]
		world.grounds.append(here[0])
		world.natural.append(here[1])
		world.known.append((2 if here[1] else 1) if here[2] and Rect2i(SIZE / 2 - Vector2i(20, 12), Vector2i(40, 24)).has_point(at) else 0)
	var slopes := FastNoiseLite.new()
	slopes.seed = luck.randi()
	slopes.frequency = 0.03
	for y in SIZE.y + 1:
		for x in SIZE.x + 1:
			world.heights.append(clampi(roundi(6.0 + slopes.get_noise_2d(x, y) * 9.0), 0, 16))
	return world


func _learn(world: World) -> Land:
	var land := Land.new()
	land.begin(SIZE)
	land.make(world)
	return land


func _picture(land: Land, middle: Vector2, size: float, hero: Vector2) -> Image:
	_model.lay(WINDOW)
	_model.show_land(land, middle, size, hero, 0.0)
	while _model._more:
		await process_frame
	for i in 2:
		await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()
