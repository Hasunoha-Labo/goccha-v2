extends SceneTree
## Whoever puts on what was never worn before does not hold up the frame (rig.gd dress(), look_work.gd): the weapon
## is in the hand at once, the armour some frames later, and till then the figure stays as it was. Whatever it is
## told meanwhile, it ends in what it was told last. A figure that waits (its `waits`) has it at once.

const Figure := preload("res://actor/protagonist_figure.gd")
const LookWork := preload("res://actor/look_work.gd")
const Runner := preload("res://explore/tests/case_runner.gd")
const WornPiece := preload("res://actor/worn_piece.gd")
const WornSamples := preload("res://actor/tests/worn_samples.gd")
const DT := 1.0 / 60.0
## How long armour may take here [ms]: a frame without a screen is no measure of time.
const PATIENCE := 20000
const ROUNDS := 40

var rng := RandomNumberGenerator.new()
var _figures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	rng.seed = 138
	WornSamples.take()
	await Runner.run(self, [_the_weapon_at_once_and_the_armour_later, _it_ends_in_what_it_was_told_last,
			_nobody_need_be_there_any_more, _one_who_waits_has_it_at_once],
			LookWork.settle, func(count: int) -> String: return "worn later: %d cases" % count)


## A figure whose looks nobody has worked out, for looks are kept by the rig's name.
func _figure(waits: bool) -> Node3D:
	var figure: Node3D = Figure.new()
	figure.auto_advance = false
	root.add_child(figure)
	_figures += 1
	figure.body().identity = "worn later %d" % _figures
	figure.body().redraw()
	figure.waits = waits
	figure.teleport(Vector3.ZERO, 0.0)
	figure.advance(DT)
	return figure


static func _look(body: String, hand := "", broken := false) -> Dictionary:
	return {"hand": hand, "body": body, "body_broken": broken}


## Whether all of the figure is that of `body`, whole or broken.
static func _is(figure: Node3D, body: String, broken := false) -> bool:
	var rig: Node3D = figure.body()
	var worn: Array = [] if body == "" else [[body, broken]]
	return rig.dressed.body == body and figure.worn().body == body and rig.worn == worn and rig.arm_room == WornPiece.room(worn) \
			and rig.body.mesh == rig._worn_meshes[rig.mesh_name("", worn)]


func _the_weapon_at_once_and_the_armour_later() -> String:
	var most := 0
	var longest := 0
	for key in WornPiece.keys():
		var figure := _figure(false)
		figure.wear(_look(key, "sword"))
		var frames := 0
		var told := Time.get_ticks_msec()
		while not _is(figure, key):
			var began := Time.get_ticks_usec()
			figure.advance(DT)
			longest = maxi(longest, Time.get_ticks_usec() - began)
			if figure.worn().hand != "sword" or figure.weapon() == null:
				return "%s: the weapon is not there after a frame" % key
			if not _is(figure, "") and not _is(figure, key):
				return "%s: half of it is there after %d frames" % [key, frames]
			if frames == 0 and _is(figure, key):
				return "%s did not go to a worker" % key
			frames += 1
			if Time.get_ticks_msec() - told > PATIENCE:
				return "%s never came" % key
			await process_frame
		most = maxi(most, Time.get_ticks_msec() - told)
		figure.free()
	print("armour came after at most %d ms; the longest frame till then took %.1f ms of the main thread" % [most, longest / 1000.0])
	return ""


func _it_ends_in_what_it_was_told_last() -> String:
	var keys := WornPiece.keys()
	for round in ROUNDS:
		var figure := _figure(false)
		var last := {}
		for change in rng.randi_range(2, 5):
			last = _look("" if rng.randf() < 0.2 else keys[rng.randi() % keys.size()], "", rng.randf() < 0.4)
			figure.wear(last)
			for frame in rng.randi_range(0, 4):
				figure.advance(DT)
				await process_frame
		var broken: bool = last.body_broken and last.body != ""
		var told := Time.get_ticks_msec()
		while not _is(figure, last.body, broken) and Time.get_ticks_msec() - told < PATIENCE:
			figure.advance(DT)
			await process_frame
		if not _is(figure, last.body, broken):
			return "told %s, it wears %s" % [last, figure.body().worn]
		figure.free()
	return ""


func _nobody_need_be_there_any_more() -> String:
	for key in WornPiece.keys():
		var figure := _figure(false)
		figure.wear(_look(key))
		figure.advance(DT)
		figure.free()
		await process_frame
	LookWork.settle()
	return "" if LookWork._begun.is_empty() else "work is left over"


func _one_who_waits_has_it_at_once() -> String:
	for key in WornPiece.keys():
		var figure := _figure(true)
		figure.wear(_look(key))
		figure.advance(DT)
		if not _is(figure, key):
			return "%s is not there" % key
		figure.free()
	return ""
