extends SceneTree
## Every body of the list that strikes, as it is played (#265), for every number of ticks the rules may choose: from when it has set off it draws back farther
## and farther until it lets go, it stands still at no time until it strikes, and given the ticks it is drawn for it draws back no quicker than it was drawn.

const Wildlife := preload("res://wildlife/wildlife.gd")
const Rhythm := preload("res://wildlife/tests/rhythm.gd")
const Blow := preload("res://wildlife/tests/blow.gd")
const TICK := 1.0 / 64.0
const FRAME := 1.0 / 60.0
## Of the ends of trunk and head the one that goes farthest goes so far in a frame [m]. It has set off after so many frames, and from then on may go less far
## for so many on end, as it turns back to strike.
const MOVES := 0.0007
const SETS_OFF := 8
const FEW := 3
## The end of a part, so far before its joint [m].
const LONG := 0.2
const HURRY := 1.02

var _wrong: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var seen := 0
	for id: String in Wildlife.ids():
		for row: Dictionary in Wildlife.kind(id).bodies:
			if row.motions.has("blow"):
				_check("%s %s" % [id, row.stage], Wildlife.body(id, row.stage), row.motions.blow)
				seen += 1
	_expect(seen > 0, "nothing of the list strikes")
	for line in _wrong:
		push_error(line)
	if _wrong.is_empty():
		print("GOCCHA_TEST_OK")
	quit(0 if _wrong.is_empty() else 1)


func _expect(right: bool, what: String) -> void:
	if not right and _wrong.size() < 20:
		_wrong.append(what)


func _check(called: String, node: Node3D, blow: Dictionary) -> void:
	root.add_child(node)
	var player: AnimationPlayer = node.find_children("*", "AnimationPlayer", true, false)[0]
	var bones: Skeleton3D = node.find_children("*", "Skeleton3D", true, false)[0]
	player.active = false
	var shown := player.get_animation("blow")
	var own := roundi(float(blow.strikes) / TICK)
	var most := 0
	var latest := 0
	for ticks in range(int(blow.fits_ticks[0]), int(blow.fits_ticks[1]) + 1):
		var still := 0
		var off := 0
		var when := func(i: int) -> float: return Blow.at(blow, i * FRAME / TICK, ticks)
		var went := _ways(bones, shown, int(ticks * TICK / FRAME), when)
		var goes := int((ticks * TICK - float(blow.strikes) + float(blow.lets_go)) / FRAME)
		var far := _ways(bones, shown, goes, when, true)
		for i in range(SETS_OFF, goes):
			_expect(far[i] > far[i - 1], "%s: does not draw back farther at %.2f s of a blow of %d ticks" % [called, i * FRAME, ticks])
		while off < went.size() and went[off] < MOVES:
			off += 1
		latest = maxi(latest, off)
		_expect(off <= SETS_OFF, "%s: sets off after %d frames of a blow of %d ticks" % [called, off, ticks])
		for i in range(off, went.size()):
			still = still + 1 if went[i] < MOVES else 0
			most = maxi(most, still)
			_expect(still <= FEW, "%s: stands still for %d frames at %.2f s of a blow of %d ticks" % [called, still, i * FRAME, ticks])
	var until := int(float(blow.lets_go) / FRAME)
	var drawn: float = _ways(bones, shown, until, func(i: int) -> float: return i * FRAME).max()
	var played: float = _ways(bones, shown, until, func(i: int) -> float: return Blow.at(blow, i * FRAME / TICK, own)).max()
	_expect(played < drawn * HURRY, "%s: draws back by %.4f m in a frame, and is drawn to by %.4f m" % [called, played, drawn])
	print("%s: sets off after %d frames at the latest, and is then still for %d on end at the most; draws back by %.4f m in a frame, in the file by %.4f m" % [called, latest, most, played, drawn])
	node.free()


## How far the part that goes farthest goes in each of so many frames [m], or is then from where it began.
func _ways(bones: Skeleton3D, shown: Animation, frames: int, at: Callable, whole := false) -> Array[float]:
	var parts: Array = ["root", "chest", "head"].map(func(joint: String) -> int: return bones.find_bone(joint))
	var out: Array[float] = []
	var last: Array[Vector3] = []
	for i in frames + 1:
		Rhythm.show(bones, shown, at.call(i))
		var now: Array[Vector3] = []
		for part: int in parts:
			var pose := bones.get_bone_global_pose(part)
			now.append_array([pose.origin, pose * Vector3(0.0, 0.0, LONG)])
		if last:
			out.append(range(now.size()).map(func(k: int) -> float: return now[k].distance_to(last[k])).max())
		if not (whole and last):
			last = now
	return out
