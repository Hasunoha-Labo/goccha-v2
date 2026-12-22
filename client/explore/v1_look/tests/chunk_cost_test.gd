extends SceneTree
## Diagnostic only. Timings exclude bridge transfer, tree insertion and rendering.

const Kit := preload("res://explore/v1_look/kit.gd")
const Runner := preload("res://explore/tests/case_runner.gd")


func _initialize() -> void:
	Runner.run(self, [_measure], func() -> void: pass,
			func(_n: int) -> String: return "chunk build: six samples, median of five")


func _measure() -> String:
	for side: int in [32, 64, 126]:
		var size := Vector2i.ONE * (side + 2)
		var bounds := Rect2i(Vector2i.ONE, Vector2i.ONE * side)
		var data := GocchaExplore.seeded(7, GocchaExplore.DEFAULT_RADIUS_M).terrain(Vector2i.ZERO, size)
		data.ground.fill(data.ground_names.find("grass"))
		data.heights.fill(1)
		for forest in [false, true]:
			data.natural.fill(0)
			for i in range(0, data.natural.size(), 3):
				if forest:
					data.natural[i] = 1
			var times := []
			for n in 6:
				var start := Time.get_ticks_usec()
				var chunk := Kit.chunk(data, bounds)
				if n > 0:
					times.append(Time.get_ticks_usec() - start)
				var count := chunk.get_child_count()
				chunk.free()
				if count == 0 or count > 11:
					return "unexpected batch count %d" % count
			times.sort()
			print("chunk %d forest=%s median %.3f ms" % [side, forest, times[2] / 1000.0])
	return ""
