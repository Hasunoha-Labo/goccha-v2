extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var failure := _compare()
	if failure != "":
		push_error(failure)
		quit(1)
		return
	print("GOCCHA_TEST_OK")
	quit()


func _same_view(a: GocchaExplore, b: GocchaExplore) -> bool:
	return a.snapshot() == b.snapshot() and a.object_snapshot() == b.object_snapshot() and a.land(0) == b.land(0)


func _compare() -> String:
	if GocchaExplore.scenario("absent") != null or GocchaExplore.scenario("../scenarios/region_walk") != null:
		return "unexpected scenario fallback"
	var start := GocchaExplore.scenario("region_start")
	if start == null or start.snapshot().tick != 0:
		return "missing initial observation"
	var items: Array = start.object_snapshot().items
	if items.size() != 1 or items[0].name != "Pebble" or not items[0].visible:
		return "wrong item visibility before the first frame"
	if items[0].position != start.snapshot().player.position or items[0].last_seen_tick != 0:
		return "wrong initial sighting"
	var replay := GocchaExplore.scenario("region_walk")
	var live := GocchaExplore.seeded(7, 64)
	if replay == null or live == null or not _same_view(live, replay):
		return "different initial region"
	var size := live.area_size()
	if size != replay.area_size() or live.terrain(Vector2i.ZERO, size) != replay.terrain(Vector2i.ZERO, size):
		return "different terrain"
	var commands := [
		live.set_move.bind(Vector2.RIGHT), live.advance.bind(50000),
		live.set_paused.bind(true), live.advance.bind(250000),
		live.set_paused.bind(false), live.advance.bind(75000),
		live.stop, live.advance.bind(15625), live.set_time_scale.bind(2, 1),
		live.pick_up.bind(999, -1, -1), live.advance.bind(15625),
	]
	for i in commands.size():
		var result: Variant = commands[i].call()
		var status: String = result if result is String else ""
		var events: Array = result if result is Array else []
		var step := replay.scenario_step()
		if step != {"status": status, "events": events} or not _same_view(live, replay):
			return "different result or observation after input %d" % i
	if not replay.scenario_step().is_empty() or not live.scenario_step().is_empty() or not _same_view(live, replay):
		return "replay continued beyond the recorded frames"
	var fixture := GocchaExplore.scenario("frontier_stop")
	if fixture == null or fixture.snapshot().tick != 3:
		return "wrong initial tick"
	var plain := GocchaExplore.frontier(13)
	plain.advance(3 * GocchaExplore.TICK_USEC)
	if not _same_view(plain, fixture):
		return "unseen definitions leaked"
	plain.move_to(Vector2i(4614, 35328))
	fixture.scenario_step()
	var reached := plain.advance(62500)
	if reached.is_empty() or fixture.scenario_step().get("events") != reached or not _same_view(plain, fixture):
		return "missing arrival or different public view"
	return ""
