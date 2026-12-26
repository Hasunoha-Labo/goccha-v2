extends RefCounted
## One body's fall (fall_body.gd) worked out ahead of its showing on a worker thread. What is
## shown is still a function of the seconds since the fall alone: a frame that asks for a step
## not worked out yet waits for that step, and none shows an older one in its place.
##
## The worker holds the fall and its poses only, never a node, so the body, the floor or the
## whole scene may go at any time. This run itself owns the worker and stops and waits for it on
## stop() or when the last reference to it is dropped (NOTIFICATION_PREDELETE), so no worker ever
## outlives its caller.

const Fall := preload("res://actor/fall_body.gd")


class Work:
	var fall: Fall
	var gate := Mutex.new()
	var ready := Semaphore.new()
	## Under `gate`: the poses so far by step, the step a frame waits for (-1 for none), whether
	## the fall is over and whether nobody wants the rest.
	var poses: Array[Fall.Pose] = []
	var wanted := -1
	var ended := false
	var stopped := false
	var landed := -1.0
	var landed_at := Vector3.ZERO


## Frames that asked for a pose, those that had to wait for it, and workers still unjoined: for tests and films.
static var asked := 0
static var waited := 0
static var active := 0

var _work := Work.new()
var _task := -1


func _init(fall: Fall) -> void:
	_work.fall = fall
	_work.poses.append(fall.start)
	active += 1
	_task = _begin(_work)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _task >= 0:
		_finish(_work, _task)
		_task = -1


## From static ground, so that the worker holds `work` and not this run.
static func _begin(work: Work) -> int:
	return WorkerThreadPool.add_task(func() -> void: _run(work), true, "a body's fall")


static func _run(work: Work) -> void:
	while true:
		work.gate.lock()
		var over := work.ended or work.stopped
		work.gate.unlock()
		if over:
			return
		var pose := work.fall.next()
		work.gate.lock()
		work.poses.append(pose)
		work.ended = work.fall.ended()
		work.landed = work.fall.landed
		work.landed_at = work.fall.landed_at
		var met := work.wanted >= 0 and (work.ended or work.poses.size() > work.wanted)
		if met:
			work.wanted = -1
		work.gate.unlock()
		if met:
			work.ready.post()


func pose_at(seconds: float) -> Fall.Pose:
	var step := Fall.step_at(seconds)
	asked += 1
	_work.gate.lock()
	if not _work.ended and not _work.stopped and _work.poses.size() <= step:
		waited += 1
		_work.wanted = step
		_work.gate.unlock()
		_work.ready.wait()
		_work.gate.lock()
	var pose := _work.poses[mini(step, _work.poses.size() - 1)]
	_work.gate.unlock()
	return pose


func is_ended() -> bool:
	_work.gate.lock()
	var over := _work.ended
	_work.gate.unlock()
	return over


## When the heaviest part of the body meets the ground [s] and over which spot, from where it
## stood: [-1.0, ...] for as long as it is not known.
func landing() -> Array:
	_work.gate.lock()
	var out := [_work.landed, _work.landed_at]
	_work.gate.unlock()
	return out


func put(skeleton: Skeleton3D, pose: Fall.Pose, from: Fall.Pose = null, share := 1.0) -> void:
	_work.fall.put(skeleton, pose, from, share)


func held_clear(skeleton: Skeleton3D, pose: Fall.Pose, from: Fall.Pose, share: float) -> Transform3D:
	return _work.fall.held_clear(skeleton, pose, from, share)


## Ends the work, done or not, and waits for the worker to leave it.
func stop() -> void:
	if _task < 0:
		return
	_finish(_work, _task)
	_task = -1


static func _finish(work: Work, task: int) -> void:
	work.gate.lock()
	work.stopped = true
	work.gate.unlock()
	WorkerThreadPool.wait_for_task_completion(task)
	active -= 1


## Once the fall has been shown to its end, only that end is kept.
func rest() -> void:
	if not is_ended():
		return
	stop()
	if _work.poses.size() > 1:
		_work.poses = [_work.poses[-1]]
