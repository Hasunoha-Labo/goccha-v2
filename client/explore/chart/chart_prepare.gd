extends RefCounted
## Draws the map's model once with a land of a few made-up cells, so that the first map the player opens
## does not stand still while its shaders are made. No map, journey or observation is read.

const Land := preload("res://explore/chart/chart_land.gd")
const Marks := preload("res://explore/chart/chart_marks.gd")
const Model := preload("res://explore/chart/chart_model.gd")
const SIDE := 16

static var _prepared := false


## A meadow with one tree.
class Meadow:
	extends RefCounted
	func is_below() -> bool:
		return false

	func known_features() -> Dictionary:
		var known := PackedByteArray()
		known.resize(SIDE * SIDE)
		known.fill(1)
		known[0] = Land.FEATURES.tree
		return {"features": known, "cells": PackedInt32Array(range(SIDE * SIDE))}

	func terrain(area: Rect2i) -> Dictionary:
		var ground := PackedByteArray()
		ground.resize(SIDE * SIDE)
		var natural := ground.duplicate()
		natural[0] = 1
		var heights := PackedByteArray()
		heights.resize((SIDE + 1) * (SIDE + 1))
		return {"ground": ground, "natural": natural, "heights": heights, "origin": area.position, "size": Vector2i(SIDE, SIDE),
			"ground_names": PackedStringArray(["grass"]), "natural_names": PackedStringArray(Land.NATURAL)}


## As the cave's prepare.gd does, and at the same moment.
static func once(parent: Node) -> void:
	if _prepared or not DisplayServer.window_can_draw() or not RenderingServer.render_loop_enabled:
		return
	_prepared = true
	var land := Land.new()
	land.begin(Vector2i(SIDE, SIDE))
	land.make(Meadow.new())
	var model := Model.new()
	# Drawn off the screen's edge, and small.
	model.position = Vector2(-1000.0, -1000.0)
	parent.add_child(model)
	model.lay(Vector2(320.0, 240.0))
	var middle := Vector2.ONE * SIDE * 0.5
	model.dress(null)
	model.show_land(land, middle, 1.0, middle, 0.0)
	var house: Array[Marks.Place] = [Marks.Place.new("house", middle + Vector2(5.0, 5.0))]
	model.stand(Marks.lay(house, model.tray))
	var tree := parent.get_tree()
	await tree.process_frame
	await tree.process_frame
	model.queue_free()
