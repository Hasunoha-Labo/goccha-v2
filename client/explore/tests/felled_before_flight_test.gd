extends "felled_on_stairs_test.gd"
## The same before a longer flight, up or down, that begins past the cell one stands in to take
## it: whoever is felled there ends on the level floor, neither in the steps nor over the hole they
## go down in. A beetle's overturn heeds nothing about it, steps no more than rock, so none is
## felled here.

## As [leads, the way they lead, cells, drop in metres], and where before them one is felled, in
## the flight's own axes: aside of its middle, and towards it.
const FLIGHTS := [["up", Vector2i.UP, 2, 1.25], ["up", Vector2i.LEFT, 4, 2.5], ["down", Vector2i.RIGHT, 2, 1.25],
	["down", Vector2i.DOWN, 3, 2.0]]
const BEFORE := [Vector2(0.0, 0.17), Vector2(0.17, 0.0), Vector2(-0.17, 0.1), Vector2(0.0, -0.6)]
## How far over the edge of a flight what is drawn of a body may reach [m].
const OVER_EDGE := 0.1


func _cases() -> Array:
	return [_before_a_flight]


func _before_a_flight() -> String:
	world.stair = null
	world.truth[Vector2i(STAIR)].feature = ""
	for row: Array in FLIGHTS:
		var on: Vector2i = row[1]
		var across := Vector2i(-on.y, on.x)
		var was: Dictionary = world.truth.duplicate(true)
		world.flight = {"leads": row[0], "towards": on, "cells": row[2], "gap": row[2], "drop": row[3]}
		for i in range(1, row[2] + 2):
			for side in [-1, 0, 1]:
				var cell: Vector2i = Vector2i(STAIR) + on * i + across * side
				world.truth[cell].ground = "rock" if side != 0 or i > row[2] else "stone"
				world.truth[cell].feature = "opening" if side == 0 and i <= row[2] else ""
		for who: String in ["player", "cave_bat"]:
			for off: Vector2 in BEFORE:
				for side: Vector2 in [-Vector2(on), Vector2(across), -Vector2(across)]:
					var at := Vector2(across) * off.x + Vector2(on) * off.y
					var felled := _begin_fall(who, at, side, "spear")
					if view.land.ways().size() != 1 or not view.land.is_flight(Vector2i(STAIR) + on):
						return "there is no flight %s" % [row]
					# Only how it lies counts, and that is the same at any frame rate.
					for i in 12:
						drive.frame(DOWN * FRAME / 12)
					var over := -INF
					var low := INF
					for point in Probe.points(_skeleton(felled)):
						over = maxf(over, (Vector2(point.x, point.z) - STAIR).dot(Vector2(on)) - 0.5)
						low = minf(low, absf(point.y))
					if over > OVER_EDGE or low > AFLOAT:
						return "%s felled at %s before %s from %s: %.2f m over its edge, %.2f m off the floor" % [
								who, off, row, side, over, low]
		world.truth = was
		world.flight = {}
		drive.frame(FRAME)
	return ""
